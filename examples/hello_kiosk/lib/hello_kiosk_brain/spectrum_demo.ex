defmodule HelloKioskBrain.SpectrumDemo do
  @moduledoc """
  マイク入力を 100 Hz〜10 kHz の対数軸で 40 帯域に分け、強度とピークを表示する。
  最も強い周波数と、それに近い音名も表示する。

  読み取りプロセスが Port で `micfft` を起動する。`micfft` は `arecord` から
  PCM を受け取り、整数 FFT で解析する。音声は保存せず、解析結果の最新 1 件だけを
  ETS 経由で描画側に渡す。

  2.5 秒間結果が届かない場合は取り込みを止めてエラーを表示する。
  画面を離れるときとスタンバイに入るときは `stop/1` で終了する。
  """
  alias HelloKioskBrain.{Draw, Mixer, Recorder}

  @tab :hkb_spectrum
  @rate 44_100
  @fps 12
  @bands 40

  @w 854
  @bg 0x0A0D14
  @fg 0xF0F0F0
  @dim 0x8090A8
  @bar 0x1C2333
  @btn 0x34405A
  @warn 0xFFB060
  @peak 0xFFFFFF
  @off 0x161B26

  # 棒: 40 本、1 本は 20 段(1 段 = 3.2 dB)
  @gx 27
  @pitch 20
  @bw 16
  @segs 20
  @seg_h 13
  @seg_pitch 15
  @gy_bottom 366
  # 強さ(0〜255、1 きざみ 0.376 dB)のうち、いちばん下の段といちばん上の段にあてる値(-64 dBFS と 0 dBFS)。
  # 静かな部屋で、感度が最大のとき、低い音の側が 105〜125 になる(機体で測った)
  @v_lo 85
  # いちばん強い音の周波数を出すのは、その音がこの強さ以上のときだけ(静かなときの雑音に音名を付けない)
  @hz_min 125
  @v_hi 255
  @fall 1
  @peak_hold 8
  @info_every 5
  @quiet_ms 2500
  @bar_y 426
  @btn_h 48
  @buttons [
    {:down, "感度 -", 8, 116},
    {:up, "感度 +", 132, 116},
    {:pause, "", 560, 150},
    {:back, "戻る", 740, 106}
  ]
  @notes {"ド", "ド#", "レ", "レ#", "ミ", "ファ", "ファ#", "ソ", "ソ#", "ラ", "ラ#", "シ"}
  @ticks [
    {100, "100"},
    {200, "200"},
    {500, "500"},
    {1000, "1k"},
    {2000, "2k"},
    {5000, "5k"},
    {10_000, "10k Hz"}
  ]

  def available?, do: Recorder.available?() and File.exists?(micfft())

  def init(now) do
    s = %{
      reader: nil,
      seq: -1,
      bars: zeros(),
      peaks: zeros(),
      hold: zeros(),
      hz: 0,
      level: 0,
      n: 0,
      last: now,
      err: nil,
      paused: false,
      mic: Mixer.level(:mic)
    }

    start(s, now)
  end

  def full(s),
    do: [Draw.clear(@bg), header(), axis(), all_bars(s), info(s), buttons(s), message(s)]

  def frame(%{paused: true} = s, _now), do: {[], s, 200}
  def frame(%{err: err} = s, _now) when err != nil, do: {[], s, 200}

  def frame(s, now) do
    case latest() do
      {:frame, seq, vals} when seq != s.seq ->
        {cmds, s} = update(%{s | seq: seq, last: now, n: s.n + 1}, vals)
        {cmds, s, 30}

      {:exit, rc} ->
        fail(s, "マイクの取り込みが終わりました(#{rc})。「動かす」でやり直せます。")

      _ when now - s.last > @quiet_ms ->
        fail(s, "マイクから音が届きません。「動かす」でやり直せます。直らないときは再起動してください。")

      _ ->
        {[], s, 30}
    end
  end

  def touch(s, x, y) when y >= @bar_y do
    case Enum.find(@buttons, fn {_id, _t, bx, bw} -> x >= bx and x < bx + bw end) do
      {:down, _, _, _} -> mic(s, -1)
      {:up, _, _, _} -> mic(s, 1)
      {:pause, _, _, _} -> toggle(s)
      {:back, _, _, _} -> :exit
      nil -> {:ok, s, []}
    end
  end

  def touch(s, _x, _y), do: {:ok, s, []}

  def key(_s, code, :down) when code in [1, 158], do: :pass
  def key(s, 28, :down), do: toggle(s)
  def key(s, 105, :down), do: mic(s, -1)
  def key(s, 106, :down), do: mic(s, 1)
  def key(s, _code, _phase), do: {:ok, s, []}

  def stop(s), do: halt(s)

  # --- 取り込み(読み取り係) ---

  defp start(s, now) do
    s = halt(s)
    parent = self()
    dev = Recorder.capture_device()

    if dev && File.exists?(micfft()) do
      pid = spawn(fn -> reader(parent, dev) end)
      %{s | reader: pid, seq: -1, last: now, err: nil, paused: false}
    else
      %{s | reader: nil, err: "マイクを使用できません", paused: false}
    end
  end

  defp halt(%{reader: pid} = s) when is_pid(pid) do
    ref = Process.monitor(pid)
    send(pid, :stop)

    receive do
      {:DOWN, ^ref, :process, _, _} -> :ok
    after
      1500 -> Process.exit(pid, :kill)
    end

    Process.demonitor(ref, [:flush])
    %{s | reader: nil}
  end

  defp halt(s), do: s

  defp reader(parent, dev) do
    Process.monitor(parent)
    :ets.new(@tab, [:named_table, :protected, :set])
    Mixer.apply_saved()
    Recorder.ensure_clock(dev)

    args = [
      Integer.to_string(@rate),
      "2",
      Integer.to_string(@fps),
      Integer.to_string(@bands),
      dev
    ]

    capture(args, 1)
  end

  defp capture(args, retries) do
    port =
      Port.open({:spawn_executable, micfft()}, [:binary, {:line, 1024}, :exit_status, args: args])

    read(port, 0, args, retries)
  end

  defp read(port, seq, args, retries) do
    receive do
      {^port, {:data, {:eol, line}}} ->
        case parse(line) do
          nil ->
            read(port, seq, args, retries)

          vals ->
            :ets.insert(@tab, {:latest, {:frame, seq, vals}})
            read(port, seq + 1, args, retries)
        end

      # 起動音などでデバイスが使用中の場合、初回の取り込みだけ再試行する。
      {^port, {:exit_status, _}} when seq == 0 and retries > 0 ->
        receive do
          :stop -> :ok
          {:DOWN, _, :process, _, _} -> :ok
        after
          350 -> capture(args, retries - 1)
        end

      {^port, {:exit_status, rc}} ->
        :ets.insert(@tab, {:latest, {:exit, rc}})
        # 表を残すために、止められるまで待つ
        receive do
          _ -> :ok
        end

      :stop ->
        safe_close(port)

      {:DOWN, _, :process, _, _} ->
        safe_close(port)

      _ ->
        read(port, seq, args, retries)
    end
  end

  defp safe_close(port) do
    Port.close(port)
  rescue
    _ -> :ok
  end

  defp parse(line) do
    vals = for t <- :binary.split(line, " ", [:global, :trim_all]), do: String.to_integer(t)
    if length(vals) == @bands + 3, do: List.to_tuple(vals), else: nil
  rescue
    _ -> nil
  end

  defp latest do
    case :ets.lookup(@tab, :latest) do
      [{:latest, v}] -> v
      _ -> nil
    end
  rescue
    _ -> nil
  end

  # 試験のときだけ :micfft_path で差し替える
  defp micfft,
    do:
      Application.get_env(:hello_kiosk_brain, :micfft_path) ||
        Path.join([to_string(:code.priv_dir(:hello_kiosk_brain)), "bin", "micfft"])

  # --- 1 コマぶんの更新 ---

  # 棒は、上がるときはすぐ、下がるときは 1 コマに 1 段ずつ。山の跡は少し止まってから 1 段ずつ下がる。変わった段だけ描く
  defp update(s, vals) do
    {cmds, bars, peaks, hold} =
      Enum.reduce(0..(@bands - 1), {[], [], [], []}, fn i, {cmds, bs, ps, hs} ->
        old = elem(s.bars, i)
        new = max(seg(elem(vals, i)), old - @fall)
        op = elem(s.peaks, i)
        oh = elem(s.hold, i)

        {np, nh} =
          cond do
            new >= op -> {new, @peak_hold}
            oh > 0 -> {op, oh - 1}
            true -> {op - 1, 0}
          end

        c = if new != old or np != op, do: [bar_delta(i, old, new, op, np) | cmds], else: cmds
        {c, [new | bs], [np | ps], [nh | hs]}
      end)

    s = %{
      s
      | bars: rev_tuple(bars),
        peaks: rev_tuple(peaks),
        hold: rev_tuple(hold),
        hz: stable_hz(s.hz, elem(vals, @bands), elem(vals, @bands + 1)),
        level: elem(vals, @bands + 2)
    }

    cmds = if rem(s.n, @info_every) == 0, do: [cmds, info(s)], else: cmds
    {cmds, s}
  end

  # 閾値付近のちらつきを抑える。小さな揺れは平滑化し、大きな音程変化にはすぐ追従する。
  defp stable_hz(_, 0, _), do: 0

  defp stable_hz(old, hz, level) do
    cond do
      level < @hz_min - 6 -> 0
      level < @hz_min and (old == 0 or abs(old - hz) * 20 > old) -> 0
      abs(old - hz) * 20 <= old -> div(2 * old + hz + 1, 3)
      true -> hz
    end
  end

  defp rev_tuple(list), do: list |> Enum.reverse() |> List.to_tuple()
  defp zeros, do: Tuple.duplicate(0, @bands)

  defp seg(v) when v <= @v_lo, do: 0
  defp seg(v), do: min(div((v - @v_lo) * @segs + (@v_hi - @v_lo) - 1, @v_hi - @v_lo), @segs)

  # --- 描画 ---

  defp header do
    [
      Draw.text(16, 22, :ml, :jp24, @fg, "スペクトラム"),
      Draw.text(@w - 16, 22, :mr, :jp16, @dim, "マイク入力（音声は保存しません）")
    ]
  end

  defp axis do
    for {hz, label} <- @ticks do
      x =
        @gx + round(:math.log(hz / 100) / :math.log(100) * (@bands * @pitch)) -
          if(hz == 10_000, do: 24, else: 0)

      Draw.text(x, @gy_bottom + 16, :mc, :jp12, @dim, label)
    end
  end

  defp all_bars(s) do
    for i <- 0..(@bands - 1),
        k <- 1..@segs,
        do: seg_rect(i, k, seg_color(i, k, elem(s.bars, i), elem(s.peaks, i)))
  end

  # 1 本の棒の、変わった段だけ
  defp bar_delta(i, old, new, old_peak, new_peak) do
    lo = min(min(old, new), min(old_peak, new_peak))
    hi = max(max(old, new), max(old_peak, new_peak))

    for k <- max(lo, 1)..max(hi, 1),
        k >= 1,
        k <= @segs,
        seg_color(i, k, old, old_peak) != seg_color(i, k, new, new_peak) do
      seg_rect(i, k, seg_color(i, k, new, new_peak))
    end
  end

  defp seg_rect(i, k, color),
    do: Draw.rect(@gx + i * @pitch, @gy_bottom - k * @seg_pitch, @bw, @seg_h, color)

  defp seg_color(i, k, bar, peak) do
    cond do
      k <= bar -> hue(i)
      k == peak and peak > 0 -> @peak
      true -> @off
    end
  end

  # 低い音(青)から高い音(赤)へ
  defp hue(i) do
    t = i / (@bands - 1)

    {r, g, b} =
      cond do
        t < 0.25 -> {0.2, 0.5 + 2.0 * t, 1.0}
        t < 0.5 -> {0.2, 1.0, 1.0 - 3.2 * (t - 0.25)}
        t < 0.75 -> {0.2 + 3.2 * (t - 0.5), 1.0, 0.2}
        true -> {1.0, 1.0 - 2.8 * (t - 0.75), 0.2}
      end

    trunc(r * 255) * 65_536 + trunc(g * 255) * 256 + trunc(b * 255)
  end

  defp info(s) do
    text = if s.hz > 0, do: "いちばん強い音: #{s.hz} Hz(#{note(s.hz)})", else: "いちばん強い音: ー"
    lit = seg(s.level) |> div(2)

    [
      Draw.rect(0, 390, @w, 30, @bg),
      Draw.text(16, 405, :ml, :jp20, @fg, text),
      Draw.text(520, 405, :ml, :jp16, @dim, "大きさ"),
      for(
        k <- 0..9,
        do: Draw.rect(590 + k * 24, 396, 20, 18, if(k < lit, do: level_color(k), else: @off))
      )
    ]
  end

  defp level_color(k) when k >= 8, do: 0xFF5A5A
  defp level_color(k) when k >= 6, do: 0xFFD24A
  defp level_color(_), do: 0x6BFF8A

  defp note(hz) do
    n = round(69 + 12 * :math.log2(hz / 440))
    elem(@notes, Integer.mod(n, 12)) <> Integer.to_string(div(n, 12) - 1)
  end

  defp buttons(s) do
    [
      Draw.rect(0, @bar_y - 6, @w, 480 - @bar_y + 6, @bar),
      for {id, title, x, w} <- @buttons do
        t = if id == :pause, do: if(s.paused or s.err != nil, do: "動かす", else: "止める"), else: title

        [
          Draw.rrect(x, @bar_y, w, @btn_h, 10, @btn),
          Draw.text(x + div(w, 2), @bar_y + div(@btn_h, 2), :mc, :jp20, 0xFFFFFF, t)
        ]
      end,
      Draw.text(
        264,
        @bar_y + div(@btn_h, 2),
        :ml,
        :jp16,
        @dim,
        "マイクの感度 #{s.mic} / #{Mixer.steps()}"
      )
    ]
  end

  defp message(%{err: err}) when err != nil do
    [
      Draw.rrect(60, 150, @w - 120, 70, 10, 0x2A1E12),
      Draw.text(div(@w, 2), 185, :mc, :jp16, @warn, err)
    ]
  end

  defp message(%{paused: true}), do: Draw.text(div(@w, 2), 50, :mc, :jp16, @dim, "止めています")
  defp message(_), do: []

  # --- 操作 ---

  defp mic(s, d) do
    n = Mixer.set(:mic, s.mic + d)
    s = %{s | mic: n}
    {:ok, s, buttons(s)}
  end

  defp toggle(%{paused: false, err: nil} = s) do
    s = %{halt(s) | paused: true}
    {:ok, s, [buttons(s), message(s)]}
  end

  defp toggle(s) do
    s =
      start(
        %{s | bars: zeros(), peaks: zeros(), hold: zeros(), hz: 0, level: 0},
        System.monotonic_time(:millisecond)
      )

    {:ok, s, full(s)}
  end

  defp fail(s, text) do
    s = %{halt(s) | err: text}
    {[buttons(s), message(s)], s, 200}
  end
end

defmodule HelloKioskBrain.MidiDemo do
  @moduledoc """
  MIDI 再生のデモ。機体では WAV を再生し、WAV の開始通知を基準に音符表示を同期する。

  機体の CPU(ARM926、浮動小数点の演算回路なし)ではソフト音源を実時間で鳴らせないので、母艦で
  `scripts/build_midi_assets.sh` がパブリックドメインの楽譜から WAV と音符の一覧(`.etf`)を作る。
  任意機能として選んだ firmware だけが `assets/midi/` の素材を収録する。機体は WAV を `Audio.play_file/2` で鳴らし、
  開始の通知の時刻を基準に、**音符が上から降ってきて鍵盤に届く**表示(鳴っている鍵盤は楽器の系統色で光る)を進める。

  描画は差分だけ: 音符は一定の速さで下へ動くので、前のコマとの差(上端の消去・下端の追加)を描き、
  鍵盤は状態が変わったものだけ描き直す。素材の出典と再生成手順は NOTICE と `scripts/score_tools/` に記載する。
  """
  alias HelloKioskBrain.{Audio, Draw}

  @w 854
  @bg 0x0C1020
  @top 62
  @kb_top 392
  @kb_h 82
  @pps 150
  # 公開できる楽譜から採譜した曲のみを収録する。
  @songs ["waltz_pd"]
  @again_ms 4_000
  # 楽器の系統ごとの色(gen_midi_assets.py の FAMILIES の順: フルート/木管/金管/弦/低弦/ハープ・鍵盤/その他)
  @colors {0xFFD24A, 0x46D8E0, 0xFF8C3A, 0x5AD27A, 0x4A9CFF, 0xFF7AC0, 0xC09CFF}

  def available?, do: songs() != []

  defp dir, do: Path.join([:code.priv_dir(:hello_kiosk_brain), "audio", "midi"])
  defp wav_path(name), do: Path.join(dir(), name <> ".wav")
  defp etf_path(name), do: Path.join(dir(), name <> ".etf")
  defp term_path(name), do: Path.join(dir(), name <> ".term")

  defp songs do
    Enum.filter(@songs, fn name ->
      File.exists?(wav_path(name)) and
        (File.exists?(etf_path(name)) or File.exists?(term_path(name)))
    end)
  end

  # 再生の前に置く「前置き」: 音符が画面の上端から鍵盤まで降りてくる時間((@kb_top - @top) / @pps ≒ 2.2 秒)より少し長くする。
  # この間は時刻を負にして描くので、曲の頭の音符が鍵盤に重ならず、上から降りてきてから音が鳴る。
  @preroll_ms 2_500

  def init(now) do
    # 再生回数の記録(電池が切れるまで何回演奏できるかを数える)。回数はデモを開くたびに 1 から
    Process.put(:midi_n, 0)
    play_log("デモ開始", "")
    load(hd(songs()), now + @preroll_ms)
  end

  defp load(name, next) do
    song = read_song(name)
    notes = List.to_tuple(song.notes)
    max_dur = song.notes |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 0 end)

    %{
      name: name,
      song: song,
      notes: notes,
      n: tuple_size(notes),
      keys: layout(song.lo, song.hi),
      max_dur: max_dur,
      lo_i: 0,
      t0: nil,
      t_prev: nil,
      playing: false,
      next: next,
      lit: %{},
      sec: -1,
      switch: false
    }
  end

  # 音符の一覧: 母艦で作った .etf(binary_to_term は速い)を優先し、無ければ .term(機体では 1 万音で約 5 秒)
  defp read_song(name) do
    case File.read(Path.join(dir(), name <> ".etf")) do
      {:ok, bin} -> :erlang.binary_to_term(bin, [:safe])
      _ -> (fn {:ok, [song]} -> song end).(:file.consult(String.to_charlist(term_path(name))))
    end
  end

  # 曲が終わったら次の曲を読み込み、全面を描き直す
  defp next_song(s) do
    list = songs()
    i = Enum.find_index(list, &(&1 == s.name)) || -1
    load(Enum.at(list, rem(i + 1, length(list))), s.next)
  end

  def full(s) do
    [
      Draw.clear(@bg),
      Draw.text(16, 22, :ml, :jp24, 0xF4F6FA, s.song.title),
      Draw.text(
        16 + 26 * String.length(s.song.title) + 14,
        26,
        :ml,
        :jp16,
        0x90A8C0,
        s.song.composer
      ),
      Draw.text(16, 48, :ml, :jp12, 0x7088A0, s.song.credit <> " ・ 左右で10秒移動 ・ 戻るで終了"),
      for(k <- Map.keys(s.keys), not black?(k), do: key_cmd(s, k, nil)),
      for(k <- Map.keys(s.keys), black?(k), do: key_cmd(s, k, nil)),
      clock(s, 0)
    ]
  end

  def frame(%{offset_ms: _} = s, _now), do: {[], s, 30}

  def frame(%{switch: true} = s, _now) do
    s = next_song(s)
    {full(s), s, 15}
  end

  def frame(s, now) do
    s = if not s.playing and now >= s.next, do: play(s, now), else: s

    # 再生開始の通知が来るまでは、開始予定(s.next)までの残りを負の時刻として描く(前置き)。開始後〜通知までは 0
    t = if s.t0, do: now - s.t0, else: min(now - s.next, 0)
    t_prev = s.t_prev || t
    {lo_i, falling} = falling(s, t_prev, t)
    {lit, keys} = keyboard(s, t)
    sec = div(t, 1000)
    bar = bar_at(s, t)
    hdr = if sec != s.sec or bar != Map.get(s, :bar), do: clock(s, t), else: []

    {[falling, keys, hdr], Map.put(%{s | lo_i: lo_i, t_prev: t, lit: lit, sec: sec}, :bar, bar),
     15}
  end

  # 再生開始: 開始前は t=0 の位置に音符を描いてある。t_prev を捨てると、その残りが消されず残像になるので、
  # 前に描いた時刻(t_prev)は保ったまま基準時刻だけ替え、次のコマで「t=0 の位置 → 今の位置」を差分で描く。
  # 途中再生は WAV の開始時刻から指定位置を差し引いて鍵盤を同期する。
  def event({:audio_file_started, ms}, s),
    do: Map.delete(%{s | t0: ms - Map.get(s, :offset_ms, 0), lo_i: 0}, :offset_ms)

  def event({:audio_file_done, _}, s) do
    play_log("終了", s.name)
    # 曲が終わったら、少し置いてから次の曲(1 曲だけならもう一度)
    %{
      s
      | playing: false,
        t0: nil,
        t_prev: nil,
        lo_i: 0,
        switch: true,
        next: System.monotonic_time(:millisecond) + @again_ms
    }
  end

  def event(_, s), do: s

  # 画面を出さずに鳴らし続ける(「電池」の画面を見ている間。Kiosk が毎秒呼ぶ): 曲が終わったら次の曲を始める
  def bg(%{switch: true} = s, now), do: bg(next_song(s), now)
  def bg(s, now), do: if(not s.playing and now >= s.next, do: play(s, now), else: s)

  # 画面に戻ったとき: 全面を描き直したあとは、前のコマとの差分ではなく今の時刻から描き始める
  # (降っている途中の音符は描かれず、上から新しく降ってくる分から見える)
  def resume(s), do: %{s | t_prev: nil, lo_i: 0, lit: %{}, sec: -1}

  def seek_position(s, delta, now) do
    (now - s.t0 + delta) |> max(0) |> min(max(0, s.song.length_ms - 1000))
  end

  # FIFO の準備通知は Kiosk で非同期に受け、キー入力を妨げない。
  def seek(%{t0: t0} = s, delta) when is_integer(t0) do
    offset = seek_position(s, delta, System.monotonic_time(:millisecond))
    exe = Application.app_dir(:hello_kiosk_brain, "priv/bin/pxplay")

    port =
      Port.open({:spawn_executable, exe}, [
        :binary,
        :exit_status,
        {:line, 256},
        args: ["pcm", wav_path(s.name), Integer.to_string(offset)]
      ])

    Audio.stop_file()
    close_stream(s)
    resume(s) |> Map.merge(%{stream: port, offset_ms: offset, t0: nil, playing: true})
  rescue
    ErlangError -> s
  end

  def seek(s, _), do: s

  def stream_event({:data, {:eol, "audio " <> fifo}}, s) do
    case Audio.play_file(fifo, self()) do
      :ok ->
        s

      _ ->
        close_stream(s)
        restart(s)
    end
  end

  def stream_event({:exit_status, 0}, s), do: Map.delete(s, :stream)
  def stream_event({:exit_status, _}, s), do: restart(s)
  def stream_event(_, s), do: s

  defp restart(s) do
    s
    |> Map.drop([:stream, :offset_ms])
    |> Map.merge(%{
      playing: false,
      t0: nil,
      next: System.monotonic_time(:millisecond) + @again_ms
    })
  end

  defp close_stream(%{stream: port}), do: HelloKioskBrain.VideoDemo.stop(port)
  defp close_stream(_), do: :ok

  def stop(s) do
    close_stream(s)
    if s.playing, do: play_log("中断", s.name)
    Audio.stop_file()
    Audio.demo_mode(false)
  end

  defp play(s, now) do
    Audio.demo_mode(true)

    case Audio.play_file(wav_path(s.name), self()) do
      :ok ->
        play_log("開始", s.name)
        %{s | playing: true, t0: nil}

      _ ->
        %{s | next: now + @again_ms}
    end
  catch
    :exit, _ -> %{s | next: now + @again_ms}
  end

  # 再生の記録 /root/midi_play.log(1 行 = 開始・終了・中断。電池が急に切れても残るよう、書くたびに :file.sync)。
  # 「電池」の画面のイベントにも出す。行: 日本時間 n=回数 種類 曲 mv=電池 5v=有無 pct=残量 up=起動からの秒
  @play_log "/root/midi_play.log"
  defp play_log(what, name) do
    n = if what == "開始", do: Process.get(:midi_n, 0) + 1, else: Process.get(:midi_n, 0)
    Process.put(:midi_n, n)

    b =
      try do
        HelloKioskBrain.Battery.status()
      catch
        _, _ -> %{}
      end

    mv = HelloKioskBrain.Battery.read_mv_now()
    up = File.read!("/proc/uptime") |> String.split() |> hd()

    {{y, mo, d}, {h, mi, sec}} =
      :calendar.gregorian_seconds_to_datetime(System.os_time(:second) + 62_167_219_200 + 32_400)

    ts =
      :io_lib.format("~4..0B-~2..0B-~2..0B ~2..0B:~2..0B:~2..0B", [y, mo, d, h, mi, sec])
      |> to_string()

    # 機体のシェルには sync コマンドが無い(2026-11-29 に判明)。ファイルを開いて :file.sync で書き込みを確定させる
    {:ok, fd} = :file.open(@play_log, [:append, :raw, :binary])

    :ok =
      :file.write(
        fd,
        "#{ts} n=#{n} #{what} #{name} mv=#{mv} 5v=#{b[:on_5v]} pct=#{b[:percent]} up=#{up}\n"
      )

    :file.sync(fd)
    :file.close(fd)
    if what != "デモ開始", do: HelloKioskBrain.PowerLog.event("再生", "#{n} 回目 #{what}(#{name})")
  rescue
    _ -> :ok
  end

  # --- 降ってくる音符 ---------------------------------------------------------

  # 時刻 t での音符の縦の範囲(画面の上端・鍵盤の上端で切る)。下端 = 鳴り始め、上端 = 鳴り終わり
  defp span(start, dur, t) do
    bottom = @kb_top - div((start - t) * @pps, 1000)
    top = bottom - max(div((dur - 40) * @pps, 1000), 3)
    {max(top, @top), min(bottom, @kb_top)}
  end

  # 前のコマ(tp)から今(t)への差分: 先に「前にあって今は無い」部分を背景で消し、その後で今の音符を描く
  defp falling(s, tp, t) do
    horizon = t + div((@kb_top - @top) * 1000, @pps)
    lo_i = advance(s, s.lo_i, min(tp, t))
    idx = visible(s, lo_i, horizon, [])

    {erase, draw} =
      Enum.reduce(idx, {[], []}, fn i, {er, dr} ->
        {start, dur, note, part} = elem(s.notes, i - 1)

        case Map.fetch(s.keys, note) do
          {:ok, {x, kw}} ->
            {nx, nw} = if black?(note), do: {x, kw}, else: {x + 2, kw - 4}
            {ot, ob} = span(start, dur, tp)
            {nt, nb} = span(start, dur, t)

            er =
              for(
                {a, b} <- minus({ot, ob}, {nt, nb}),
                b > a,
                do: Draw.rect(nx, a, nw, b - a, @bg)
              ) ++ er

            dr = if nb > nt, do: [Draw.rect(nx, nt, nw, nb - nt, color(part)) | dr], else: dr
            {er, dr}

          :error ->
            {er, dr}
        end
      end)

    {lo_i, [erase, draw]}
  end

  # 前の区間 [a1, b1) から今の区間 [a2, b2) を除いた部分(最大 2 つ)
  defp minus({a1, b1}, {a2, b2}) when b2 <= a2 or b1 <= a2 or b2 <= a1, do: [{a1, b1}]
  defp minus({a1, b1}, {a2, b2}), do: [{a1, min(b1, a2)}, {max(a1, b2), b1}]

  # もう画面の上へ抜けた(鳴り終わってから表示外)音符を飛ばす。音符は開始順なので、最長の長さで判定
  defp advance(s, i, t) when i < s.n do
    {start, _, _, _} = elem(s.notes, i)
    if start + s.max_dur + 200 < t, do: advance(s, i + 1, t), else: i
  end

  defp advance(_s, i, _t), do: i

  defp visible(s, i, horizon, acc) when i < s.n do
    {start, _, _, _} = elem(s.notes, i)
    if start <= horizon, do: visible(s, i + 1, horizon, [i + 1 | acc]), else: acc
  end

  defp visible(_s, _i, _h, acc), do: acc

  # --- 鍵盤 -----------------------------------------------------------------

  # 白鍵を画面幅に等分し、黒鍵は白鍵の境目に重ねる。値 = {x, 幅}
  defp layout(lo, hi) do
    lo = if black?(lo), do: lo - 1, else: lo
    hi = if black?(hi), do: hi + 1, else: hi
    whites = Enum.filter(lo..hi, &(not black?(&1)))
    ww = div(@w - 8, length(whites))
    x0 = div(@w - ww * length(whites), 2)
    wx = whites |> Enum.with_index() |> Map.new(fn {k, i} -> {k, {x0 + i * ww, ww}} end)
    bw = max(div(ww * 3, 5), 5)

    blacks =
      for k <- lo..hi, black?(k), Map.has_key?(wx, k - 1), into: %{} do
        {x, _} = wx[k - 1]
        {k, {x + ww - div(bw, 2), bw}}
      end

    Map.merge(wx, blacks)
  end

  defp black?(k), do: rem(k, 12) in [1, 3, 6, 8, 10]

  # 今鳴っている音(鍵盤 → パート)。前のコマと変わった鍵盤だけ描き直す(白鍵を描いたら両隣の黒鍵も描き直す)
  defp keyboard(s, t) do
    lit = sounding(s, s.lo_i, t, %{})

    changed =
      for k <- Enum.uniq(Map.keys(lit) ++ Map.keys(s.lit)),
          lit[k] != s.lit[k],
          Map.has_key?(s.keys, k),
          do: k

    whites = Enum.reject(changed, &black?/1)

    blacks =
      Enum.uniq(Enum.filter(changed, &black?/1) ++ Enum.flat_map(whites, &[&1 - 1, &1 + 1]))

    blacks = Enum.filter(blacks, &(black?(&1) and Map.has_key?(s.keys, &1)))

    {lit,
     [for(k <- whites, do: key_cmd(s, k, lit[k])), for(k <- blacks, do: key_cmd(s, k, lit[k]))]}
  end

  # 開始順に見て、まだ始まっていない音符に来たら打ち切る
  defp sounding(s, i, t, acc) when i < s.n do
    {start, dur, note, part} = elem(s.notes, i)

    cond do
      start > t -> acc
      t < start + dur -> sounding(s, i + 1, t, Map.put(acc, note, part))
      true -> sounding(s, i + 1, t, acc)
    end
  end

  defp sounding(_s, _i, _t, acc), do: acc

  defp key_cmd(s, k, part) do
    {x, kw} = s.keys[k]

    if black?(k) do
      Draw.rect(x, @kb_top, kw, div(@kb_h * 3, 5), if(part, do: color(part), else: 0x1A1A1A))
    else
      [
        Draw.rect(x, @kb_top, kw - 1, @kb_h, if(part, do: color(part), else: 0xF0F0F0)),
        Draw.rect(x + kw - 1, @kb_top, 1, @kb_h, 0x606060)
      ]
    end
  end

  defp color(part), do: elem(@colors, rem(part, tuple_size(@colors)))

  defp clock(s, t) do
    [
      Draw.rect(@w - 190, 8, 180, 30, @bg),
      Draw.text(@w - 16, 22, :mr, :jp20, 0xC8D4E8, "#{mmss(t)} / #{mmss(s.song.length_ms)}"),
      bar_label(s, t)
    ]
  end

  # 採譜の校正用: 小節番号(曲データに bar_us があるときだけ)。「小節 123(p136 の 24)」= 通し番号と、採譜テキストのページ内の番号
  defp bar_at(s, t) do
    case Map.get(s.song, :bar_us) do
      us when is_integer(us) and t >= 0 -> div(t * 1000, us) + 1
      _ -> nil
    end
  end

  defp bar_label(s, t) do
    case bar_at(s, t) do
      nil ->
        []

      bar ->
        {page, in_page} = page_bar(Map.get(s.song, :pages, []), bar)
        txt = if page, do: "小節 #{bar}(p#{page} の #{in_page})", else: "小節 #{bar}"
        [Draw.rect(@w - 330, 40, 320, 21, @bg), Draw.text(@w - 16, 51, :mr, :jp20, 0xFFD24A, txt)]
    end
  end

  # pages の要素は {ページ, ページ内の開始小節, 小節数}(反復で同じページが複数回出る)。旧形式 {ページ, 小節数} も読む
  defp page_bar([], _bar), do: {nil, 0}
  defp page_bar([{page, n} | rest], bar), do: page_bar([{page, 1, n} | rest], bar)
  defp page_bar([{page, first, n} | _], bar) when bar <= n, do: {page, first + bar - 1}
  defp page_bar([{_, _, n} | rest], bar), do: page_bar(rest, bar - n)

  defp mmss(ms) do
    sec = div(max(ms, 0), 1000)
    "#{div(sec, 60)}:#{String.pad_leading("#{rem(sec, 60)}", 2, "0")}"
  end
end

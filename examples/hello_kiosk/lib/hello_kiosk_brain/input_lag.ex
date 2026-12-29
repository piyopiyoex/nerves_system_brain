defmodule HelloKioskBrain.InputLag do
  @moduledoc """
  evdev の入力時刻から Kiosk の処理終了までを計測する。
  300 ms 以上の操作は種類と画面、待ち時間・処理時間・同期描画時間を /root/input_lag.log に記録する。
  起動後 180 秒までの CPU 負荷などは /root/boot_load.log にまとめて記録する。
  """
  use GenServer

  @slow_ms 300
  @period_ms 2_000
  @until_s 180
  @lag_log "/root/input_lag.log"
  @load_log "/root/boot_load.log"
  @max_bytes 200_000
  @tab :input_lag
  @render_key {__MODULE__, :render_us}
  @paint_key {__MODULE__, :paint_us}

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "起動からの秒(小数 1 桁)"
  def uptime_s do
    with {:ok, s} <- File.read("/proc/uptime"),
         [a | _] <- String.split(s),
         {f, _} <- Float.parse(a) do
      Float.round(f, 1)
    else
      _ -> 0.0
    end
  end

  @doc """
  操作 1 回の結果を記録する。`event_us` = 入力の時刻(壁時計、マイクロ秒。分からなければ nil)、
  `start_ms` = 処理を始めたときの `System.monotonic_time(:millisecond)`。呼び出し側を待たせない(cast)。
  """
  def note(kind, event_us, start_ms, screen) do
    now_ms = System.monotonic_time(:millisecond)
    render_ms = render_ms()
    paint_ms = paint_ms()

    GenServer.cast(
      __MODULE__,
      {:note, kind, event_us, :os.system_time(:microsecond), now_ms - start_ms, paint_ms,
       render_ms, screen}
    )
  catch
    _, _ -> :ok
  end

  @doc "入力処理中に同期描画した時間を加算する"
  def begin_event do
    Process.put(@render_key, :measuring)
    Process.put(@paint_key, :measuring)
    :ok
  end

  @doc "入力処理中の画面組み立て・描画全体の計測を開始する"
  def begin_paint do
    case Process.get(@paint_key) do
      :measuring ->
        Process.put(@paint_key, {System.monotonic_time(:microsecond), 0})

      elapsed when is_integer(elapsed) ->
        Process.put(@paint_key, {System.monotonic_time(:microsecond), elapsed})

      {_, elapsed} ->
        Process.put(@paint_key, {System.monotonic_time(:microsecond), elapsed})

      _ ->
        :ok
    end

    :ok
  end

  @doc "画面組み立て・描画全体の計測を終了する"
  def painted do
    case Process.get(@paint_key) do
      {started, elapsed} when is_integer(started) and is_integer(elapsed) ->
        Process.put(@paint_key, elapsed + System.monotonic_time(:microsecond) - started)

      _ ->
        :ok
    end

    :ok
  end

  @doc false
  def rendered(duration_us) when is_integer(duration_us) and duration_us >= 0 do
    case Process.get(@render_key) do
      :measuring ->
        Process.put(@render_key, duration_us)

      accumulated when is_integer(accumulated) ->
        Process.put(@render_key, accumulated + duration_us)

      _ ->
        :ok
    end

    :ok
  end

  @doc "操作が届いた(Kiosk が呼ぶ)。先読み(Preload)が、手が止まっているかを見るのに使う"
  def input_now do
    :ets.insert(@tab, {:last_input_ms, System.monotonic_time(:millisecond)})
    :ok
  catch
    _, _ -> :ok
  end

  @doc "最後の操作の時刻(`System.monotonic_time(:millisecond)`)。まだ無ければ十分に昔"
  def last_input_ms do
    case :ets.lookup(@tab, :last_input_ms) do
      [{_, v}] -> v
      _ -> System.monotonic_time(:millisecond) - 3_600_000
    end
  catch
    _, _ -> System.monotonic_time(:millisecond) - 3_600_000
  end

  @doc """
  手が止まるまで待つ(急がない準備を、操作の最中に走らせないため)。最後の操作から `quiet_ms` たつか、
  `max_ms` 待ったら戻る。呼び出したプロセスを止めるので、専用のプロセスから呼ぶ。
  """
  def wait_idle(quiet_ms \\ 5_000, max_ms \\ 600_000) do
    t0 = System.monotonic_time(:millisecond)
    wait_idle_loop(quiet_ms, t0 + max_ms)
  end

  defp wait_idle_loop(quiet_ms, deadline) do
    now = System.monotonic_time(:millisecond)

    if now - last_input_ms() >= quiet_ms or now >= deadline do
      :ok
    else
      Process.sleep(500)
      wait_idle_loop(quiet_ms, deadline)
    end
  end

  @doc "この起動の回数と最大 `%{n:, slow:, max_ms:}`"
  def stats do
    for k <- [:n, :slow, :max_ms], into: %{}, do: {k, counter(k)}
  catch
    _, _ -> %{n: 0, slow: 0, max_ms: 0}
  end

  @doc "直近 256 件を入力種別・遷移元・遷移先・表示状態・起動時期別に集計する"
  def transitions, do: summarize_transitions(recent())

  @doc "診断画面と同じ範囲の計測モードと遷移別統計を返す。"
  def measurement_transitions do
    {mode, samples} = measurement()
    {mode, summarize_transitions(samples)}
  end

  defp summarize_transitions(samples) do
    samples
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {key, times} -> {key, summary(times)} end)
  end

  def save_status do
    :ets.lookup_element(@tab, :save_status, 2)
  rescue
    ArgumentError -> :unknown
  end

  def start_measurement, do: GenServer.cast(__MODULE__, :start_measurement)

  def measurement do
    case :ets.lookup(@tab, :recent) do
      [{_, samples, n}] when is_integer(n) -> {:measuring, Enum.take(samples, n)}
      [{_, samples, nil}] -> {:all, samples}
      [] -> {:all, []}
    end
  rescue
    ArgumentError -> {:all, []}
  end

  def recent do
    :ets.lookup_element(@tab, :recent, 2)
  rescue
    ArgumentError -> []
  end

  def summary([]), do: %{n: 0, p50: nil, p95: nil, slow: 0}

  def summary(times) do
    sorted = Enum.sort(times)
    n = length(times)

    %{
      n: n,
      p50: Enum.at(sorted, div(n - 1, 2)),
      p95: Enum.at(sorted, div(95 * n - 1, 100)),
      slow: Enum.count(times, &(&1 >= @slow_ms))
    }
  end

  @doc "全体・待ちを求める(テスト用に公開)。壁時計がずれたものは :skip"
  def split(nil, _now_us, handle_ms), do: {handle_ms, 0}

  def split(event_us, now_us, handle_ms) do
    total = div(now_us - event_us, 1000)

    cond do
      total < 0 or total > 60_000 -> :skip
      true -> {max(total, handle_ms), max(total - handle_ms, 0)}
    end
  end

  @impl true
  def init(opts) do
    :ets.new(@tab, [:named_table, :public])
    :ets.insert(@tab, [{:n, 0}, {:slow, 0}, {:max_ms, 0}])
    Process.send_after(self(), :tick, @period_ms)

    {:ok,
     %{
       history_path: Keyword.get(opts || [], :history_path),
       started: System.monotonic_time(:second),
       cpu: cpu(),
       reds: %{},
       lines: [],
       done: false
     }}
  end

  @impl true
  def handle_cast(:start_measurement, st) do
    :ets.insert(@tab, {:recent, recent(), 0})
    {:noreply, st}
  end

  def handle_cast({:frame, id, boot, ms}, st) do
    frame = {id, boot, ms}
    st = Map.put(st, :frame, frame)

    case save_history(st) do
      :ok -> {:noreply, saved(st, :saved)}
      {:error, _} -> {:noreply, schedule_save(st, :retry)}
    end
  end

  def handle_cast(
        {:note, kind, event_us, now_us, handle_ms, paint_ms, render_ms, {screen, dest, mode}},
        st
      ) do
    case split(event_us, now_us, handle_ms) do
      :skip ->
        :ok

      {total, wait} ->
        :ets.update_counter(@tab, :n, 1)
        if total > counter(:max_ms), do: :ets.insert(@tab, {:max_ms, total})

        phase = if System.monotonic_time(:second) - st.started < 180, do: :early, else: :late
        key = {kind, screen, dest, mode, phase}

        {samples, count} =
          case :ets.lookup(@tab, :recent) do
            [] -> {[], nil}
            [{_, values, nil}] -> {values, nil}
            [{_, values, n}] -> {values, min(n + 1, 256)}
          end

        :ets.insert(@tab, {:recent, [{key, total} | Enum.take(samples, 255)], count})

        if total >= @slow_ms do
          :ets.update_counter(@tab, :slow, 1)

          append(
            @lag_log,
            "#{stamp()} up=#{uptime_s()} #{kind} total=#{total} wait=#{wait} " <>
              "handle=#{handle_ms} paint=#{paint_ms || "n/a"} render=#{render_ms || "n/a"} " <>
              "screen=#{screen} dest=#{dest} mode=#{mode} phase=#{phase}\n"
          )
        end
    end

    {:noreply, schedule_save(st, :pending)}
  end

  defp save_history(%{history_path: nil, frame: frame}),
    do: HelloKioskBrain.RuntimeHistory.save(frame)

  defp save_history(st), do: HelloKioskBrain.RuntimeHistory.save(st.frame, st.history_path)

  defp saved(st, status) do
    :ets.insert(@tab, {:save_status, status})
    st
  end

  # 入力と再試行でタイマーを共有し、新しい入力があれば通常保存に戻す。
  defp schedule_save(%{saving: :pending} = st, :pending), do: st
  defp schedule_save(%{saving: _} = st, :pending), do: saved(%{st | saving: :pending}, :pending)
  defp schedule_save(%{saving: _} = st, :retry), do: st

  defp schedule_save(%{frame: _} = st, kind) do
    Process.send_after(self(), :save_history, 60_000)
    saved(Map.put(st, :saving, kind), kind)
  end

  defp schedule_save(st, _), do: st

  @impl true
  def handle_info(:save_history, st) do
    next = Map.delete(st, :saving)

    case save_history(st) do
      {:error, _} when st.saving == :pending -> {:noreply, schedule_save(next, :retry)}
      {:error, _} -> {:noreply, saved(next, :failed)}
      :ok -> {:noreply, saved(next, :saved)}
    end
  end

  def handle_info(:tick, %{done: true} = st), do: {:noreply, st}

  def handle_info(:tick, st) do
    up = uptime_s()
    c = cpu()
    r = reds()

    line =
      "#{up} #{cpu_text(st.cpu, c)} run=#{running()} mods=#{length(:code.all_loaded())} top: #{top(st.reds, r)}\n"

    st = %{st | cpu: c, reds: r, lines: [line | st.lines]}

    if up >= @until_s or length(st.lines) >= 90 do
      s = stats()

      head =
        "# boot #{stamp()} #{Application.spec(:hello_kiosk_brain, :vsn)} inputs n=#{s.n} slow=#{s.slow} max_ms=#{s.max_ms} preload=#{preload_text()}\n"

      append(@load_log, [head, Enum.reverse(st.lines)])
      {:noreply, %{st | lines: [], reds: %{}, done: true}}
    else
      Process.send_after(self(), :tick, @period_ms)
      {:noreply, st}
    end
  rescue
    _ -> {:noreply, %{st | done: true}}
  end

  def handle_info(_, st), do: {:noreply, st}

  defp preload_text do
    s = HelloKioskBrain.Preload.status()
    "#{s.loaded}+#{s.skipped} left=#{s.left} done_s=#{s.done_s}"
  catch
    _, _ -> "?"
  end

  defp counter(k) do
    case :ets.lookup(@tab, k) do
      [{_, v}] -> v
      _ -> 0
    end
  end

  defp render_ms do
    case Process.delete(@render_key) do
      us when is_integer(us) -> div(us, 1_000)
      _ -> nil
    end
  end

  defp paint_ms do
    case Process.delete(@paint_key) do
      us when is_integer(us) -> div(us, 1_000)
      _ -> nil
    end
  end

  # /proc/stat の先頭行: user nice system idle iowait irq softirq
  defp cpu do
    with {:ok, s} <- File.read("/proc/stat"), [l | _] <- String.split(s, "\n") do
      l |> String.split() |> tl() |> Enum.take(7) |> Enum.map(&String.to_integer/1)
    else
      _ -> [0, 0, 0, 0, 0, 0, 0]
    end
  end

  defp cpu_text(a, b) do
    d = Enum.zip(b, a) |> Enum.map(fn {x, y} -> x - y end)
    tot = max(Enum.sum(d), 1)
    idle = Enum.at(d, 3)
    iow = Enum.at(d, 4)
    "busy=#{div(100 * (tot - idle - iow), tot)} iow=#{div(100 * iow, tot)}"
  end

  defp running do
    with {:ok, s} <- File.read("/proc/loadavg"),
         [_, _, _, r | _] <- String.split(s),
         do: r,
         else: (_ -> "?")
  end

  defp reds do
    for p <- Process.list(),
        {:reductions, n} <- [Process.info(p, :reductions)],
        into: %{},
        do: {p, n}
  end

  defp top(prev, now) do
    now
    |> Enum.map(fn {p, n} -> {n - Map.get(prev, p, 0), p} end)
    |> Enum.sort(:desc)
    |> Enum.take(3)
    |> Enum.map(fn {n, p} -> "#{pname(p)}=#{n}" end)
    |> Enum.join(" ")
  end

  defp pname(p) do
    case Process.info(p, :registered_name) do
      {:registered_name, n} when is_atom(n) and n != [] ->
        n |> Atom.to_string() |> String.replace_prefix("Elixir.HelloKioskBrain.", "")

      _ ->
        inspect(p)
    end
  end

  defp stamp do
    DateTime.utc_now() |> DateTime.add(9 * 3600) |> Calendar.strftime("%Y-%m-%d %H:%M:%S")
  end

  # 大きくなりすぎたら、古い半分を捨ててから足す
  defp append(path, data) do
    case File.stat(path) do
      {:ok, %{size: n}} when n > @max_bytes ->
        with {:ok, old} <- File.read(path) do
          keep = binary_part(old, div(n, 2), n - div(n, 2))
          File.write(path, keep)
        end

      _ ->
        :ok
    end

    File.write(path, data, [:append])
  rescue
    _ -> :ok
  end
end

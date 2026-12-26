defmodule HelloKioskBrain.InputLag do
  @moduledoc """
  evdev の入力時刻から Kiosk の処理終了までを計測する。
  300 ms 以上の操作は種類と画面、待ち時間と処理時間を /root/input_lag.log に記録する。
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

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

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

    GenServer.cast(
      __MODULE__,
      {:note, kind, event_us, :os.system_time(:microsecond), now_ms - start_ms, screen}
    )
  catch
    _, _ -> :ok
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
  def init(_) do
    :ets.new(@tab, [:named_table, :public])
    :ets.insert(@tab, [{:n, 0}, {:slow, 0}, {:max_ms, 0}])
    Process.send_after(self(), :tick, @period_ms)
    {:ok, %{cpu: cpu(), reds: %{}, lines: [], done: false}}
  end

  @impl true
  def handle_cast({:note, kind, event_us, now_us, handle_ms, screen}, st) do
    case split(event_us, now_us, handle_ms) do
      :skip ->
        :ok

      {total, wait} ->
        :ets.update_counter(@tab, :n, 1)
        if total > counter(:max_ms), do: :ets.insert(@tab, {:max_ms, total})

        if total >= @slow_ms do
          :ets.update_counter(@tab, :slow, 1)

          append(
            @lag_log,
            "#{stamp()} up=#{uptime_s()} #{kind} total=#{total} wait=#{wait} handle=#{handle_ms} screen=#{screen}\n"
          )
        end
    end

    {:noreply, st}
  end

  @impl true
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

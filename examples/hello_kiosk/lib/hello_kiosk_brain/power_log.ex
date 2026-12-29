defmodule HelloKioskBrain.PowerLog do
  @moduledoc """
  電池の電圧・推定残量・5V 給電状態とイベントを p4 に記録する。

  充電状態や充電電流は測定していないため記録しない。時刻が 2026 年に達する前は
  起動後の記録を monotonic time と一緒に一時保持し、システム時刻が整った後に保存する。
  """
  use GenServer
  require Logger

  @history_path "/data/hello_kiosk/power_history.csv"
  @events_path "/data/hello_kiosk/power_events.csv"
  @battery_log "/data/hello_kiosk/battery.log"
  @boot_trace_path "/data/hello_kiosk/boot.log"
  @history_header "t,mv,pct,state\n"
  @events_header "t,kind,text\n"
  @history_max 4_320
  @events_max 500
  @keep_s 90_000
  @min_epoch 1_767_225_600
  @pending_max 300

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "1 分ごとの読取値を記録する。m = %{mv:, pct:, on_5v:}."
  def sample(m) when is_map(m),
    do: GenServer.cast(__MODULE__, {:sample, System.os_time(:second), mono(), m})

  @doc "給電などの状態変化を記録する。"
  def event(kind, text),
    do: GenServer.cast(__MODULE__, {:event, System.os_time(:second), mono(), kind, text})

  @doc "画面表示用の履歴とイベントを返す。timeout は省略時に2秒。"
  def snapshot(timeout \\ 2_000) do
    GenServer.call(__MODULE__, :snapshot, timeout)
  catch
    :exit, _ -> %{hist: [], events: []}
  end

  @impl true
  def init(opts) do
    st = %{
      history_path: Keyword.get(opts, :history_path, @history_path),
      events_path: Keyword.get(opts, :events_path, @events_path),
      battery_log: Keyword.get(opts, :battery_log, @battery_log),
      boot_trace_path: Keyword.get(opts, :boot_trace_path, @boot_trace_path),
      min_epoch: Keyword.get(opts, :min_epoch, @min_epoch),
      keep_s: Keyword.get(opts, :keep_s, @keep_s),
      history_max: Keyword.get(opts, :history_max, @history_max),
      events_max: Keyword.get(opts, :events_max, @events_max),
      hist: [],
      hist_n: 0,
      events: [],
      ev_n: 0,
      loaded: false,
      pending: []
    }

    previous = boot_text(st.boot_trace_path)
    st = Map.put(st, :previous_exit, previous)
    st = pend(st, {:event, mono(), "起動", previous})
    {:ok, st, {:continue, :load}}
  end

  @impl true
  def handle_continue(:load, st), do: {:noreply, try_load(st)}

  @impl true
  def handle_info(:load, st), do: {:noreply, try_load(st)}
  def handle_info(_, st), do: {:noreply, st}

  @impl true
  def handle_call(:previous_exit, _from, st), do: {:reply, st.previous_exit, st}

  def handle_call(:snapshot, _from, st) do
    st = try_load(st)
    {:reply, %{hist: Enum.reverse(st.hist), events: st.events}, st}
  end

  @impl true
  def handle_cast({:sample, t, mo, m}, st) do
    {:noreply, st |> try_load() |> put_sample(t, mo, m)}
  end

  def handle_cast({:event, t, mo, kind, text}, st) do
    {:noreply, st |> try_load() |> put_event(t, mo, kind, text)}
  end

  def handle_cast(_, st), do: {:noreply, st}

  defp try_load(%{loaded: true, pending: [_ | _]} = st),
    do: if(System.os_time(:second) >= st.min_epoch, do: flush(st), else: st)

  defp try_load(%{loaded: true} = st), do: st

  defp try_load(st) do
    if System.os_time(:second) >= st.min_epoch do
      {hist, hist_n} = load_history(st)
      {events, ev_n} = load_events(st)

      st = %{
        st
        | hist: backfill(st, hist),
          hist_n: hist_n,
          events: events,
          ev_n: ev_n,
          loaded: true
      }

      flush(st)
    else
      Process.send_after(self(), :load, 10_000)
      st
    end
  rescue
    error ->
      Logger.warning("PowerLog: load failed #{Exception.message(error)}")
      Process.send_after(self(), :load, 10_000)
      st
  end

  defp put_sample(%{loaded: true} = st, t, _mo, m) when t >= st.min_epoch do
    with mv when is_integer(mv) and mv > 0 <- m[:mv] do
      state = state(m[:on_5v])

      pct =
        if is_boolean(m[:on_5v]) and is_integer(m[:pct]) and m[:pct] in 0..100,
          do: m[:pct],
          else: nil

      row = {t, mv, pct, state}
      line = Enum.join([t, mv, pct || "", state], ",") <> "\n"

      case append(st.history_path, @history_header, line, st.hist_n, st.history_max) do
        {:ok, n} ->
          %{st | hist: keep_history([row | st.hist], t, st.keep_s), hist_n: n}

        {:error, reason} ->
          log_write_error("history", reason)
          st
      end
    else
      _ -> st
    end
  end

  defp put_sample(st, _t, mo, m), do: pend(st, {:sample, mo, m})

  defp put_event(%{loaded: true} = st, t, _mo, kind, text) when t >= st.min_epoch do
    kind = sanitize(kind, 32)
    text = sanitize(text, 120)
    line = "#{t},#{kind},#{text}\n"

    case append(st.events_path, @events_header, line, st.ev_n, st.events_max) do
      {:ok, n} ->
        %{st | events: Enum.take([{t, kind, text} | st.events], st.events_max), ev_n: n}

      {:error, reason} ->
        log_write_error("events", reason)
        st
    end
  end

  defp put_event(st, t, mo, kind, text) do
    if t < st.min_epoch, do: pend(st, {:event, mo, kind, text}), else: st
  end

  defp pend(st, item), do: %{st | pending: Enum.take([item | st.pending], @pending_max)}

  defp flush(%{pending: []} = st), do: st

  defp flush(st) do
    now = System.os_time(:second)
    mo_now = mono()

    pending = Enum.reverse(st.pending)
    st = %{st | pending: []}

    Enum.reduce(pending, st, fn
      {:sample, mo, m}, acc -> put_sample(acc, now - (mo_now - mo), mo, m)
      {:event, mo, kind, text}, acc -> put_event(acc, now - (mo_now - mo), mo, kind, text)
    end)
  end

  defp append(path, header, line, count, max) do
    with :ok <- ensure_header(path, header),
         :ok <- HelloKioskBrain.DurableFile.append_sync(path, line) do
      if count + 1 > max do
        case compact(path, header, div(max, 2)) do
          {:ok, _} = result ->
            result

          {:error, reason} ->
            log_write_error("compact", reason)
            {:ok, count + 1}
        end
      else
        {:ok, count + 1}
      end
    end
  end

  defp ensure_header(path, header) do
    case File.read(path) do
      {:ok, contents} ->
        if String.starts_with?(contents, header), do: :ok, else: {:error, :invalid_header}

      {:error, :enoent} ->
        HelloKioskBrain.DurableFile.atomic_write(path, header)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp compact(path, header, keep) do
    with {:ok, contents} <- File.read(path) do
      rows = contents |> String.split("\n", trim: true) |> Enum.drop(1) |> Enum.take(-keep)

      case HelloKioskBrain.DurableFile.atomic_write(path, header <> Enum.join(rows, "\n") <> "\n") do
        :ok -> {:ok, length(rows)}
        {:error, _} = error -> error
      end
    end
  end

  defp load_history(st) do
    now = System.os_time(:second)

    rows =
      st.history_path
      |> read_data_lines()
      |> Enum.flat_map(fn line ->
        case String.split(line, ",") do
          [t, mv, pct, state] ->
            with {t, ""} when t > now - st.keep_s and t <= now + 60 <- Integer.parse(t),
                 {mv, ""} when mv > 0 <- Integer.parse(mv),
                 {:ok, pct} <- parse_percent(pct),
                 true <- state in ["5V", "電池", "不明"] do
              [{t, mv, pct, state}]
            else
              _ -> []
            end

          _ ->
            []
        end
      end)
      |> Enum.sort_by(&elem(&1, 0), :desc)

    {rows, length(read_data_lines(st.history_path))}
  end

  defp load_events(st) do
    lines = read_data_lines(st.events_path)

    events =
      lines
      |> Enum.flat_map(fn line ->
        case String.split(line, ",", parts: 3) do
          [t, kind, text] ->
            with {t, ""} when t >= st.min_epoch <- Integer.parse(t) do
              [{t, sanitize(kind, 32), sanitize(text, 120)}]
            else
              _ -> []
            end

          _ ->
            []
        end
      end)
      |> Enum.sort_by(&elem(&1, 0), :desc)
      |> Enum.take(st.events_max)

    {events, length(lines)}
  end

  defp backfill(st, hist) do
    now = System.os_time(:second)

    first =
      case List.last(hist) do
        {t, _, _, _} -> t
        _ -> now
      end

    if first - (now - 86_400) < 600 do
      hist
    else
      old =
        st.battery_log
        |> read_data_lines()
        |> Enum.flat_map(fn line ->
          case String.split(line, ",") do
            [t, _uptime, mv, _old_pct, on_5v] ->
              with {t, ""} when t >= st.min_epoch and t > now - st.keep_s and t < first <-
                     Integer.parse(t),
                   {mv, ""} when mv > 0 <- Integer.parse(mv) do
                case on_5v do
                  "true" ->
                    pct = HelloKioskBrain.Battery.percent_for(mv, :rest)
                    [{t, mv, pct, "5V"}]

                  "false" ->
                    pct = HelloKioskBrain.Battery.percent_for(mv, :loaded)
                    [{t, mv, pct, "電池"}]

                  _ ->
                    [{t, mv, nil, "不明"}]
                end
              else
                _ -> []
              end

            _ ->
              []
          end
        end)
        |> Enum.sort_by(&elem(&1, 0), :desc)

      Enum.sort_by(hist ++ old, &elem(&1, 0), :desc)
    end
  rescue
    _ -> hist
  end

  defp read_data_lines(path) do
    case File.read(path) do
      {:ok, contents} -> contents |> String.split("\n", trim: true) |> Enum.drop(1)
      _ -> []
    end
  end

  defp parse_percent(""), do: {:ok, nil}

  defp parse_percent(value) do
    case Integer.parse(value) do
      {pct, ""} when pct in 0..100 -> {:ok, pct}
      _ -> :error
    end
  end

  defp keep_history(hist, t, keep_s),
    do: Enum.take_while(hist, fn {row_t, _, _, _} -> row_t > t - keep_s end)

  defp state(true), do: "5V"
  defp state(false), do: "電池"
  defp state(_), do: "不明"

  defp sanitize(value, max) do
    value
    |> to_string()
    |> String.replace([",", "\n", "\r"], " ")
    |> String.slice(0, max)
  end

  defp mono, do: System.monotonic_time(:second)

  defp boot_text(path) do
    with {:ok, txt} <- File.read(path),
         line when is_binary(line) <- latest_boot_line(txt),
         [_, previous] <- String.split(line, " previous_exit=", parts: 2) do
      previous = previous |> String.split(" uboot_watchdog_disable=", parts: 2) |> List.first()

      if previous == "", do: "", else: "前回: " <> previous
    else
      _ -> ""
    end
  end

  defp latest_boot_line(txt) do
    txt
    |> String.split("\n", trim: true)
    |> Enum.reverse()
    |> Enum.find(&String.contains?(&1, " application start boot_id="))
  end

  defp log_write_error(label, reason),
    do: Logger.warning("PowerLog: #{label} の保存に失敗: #{inspect(reason)}")
end

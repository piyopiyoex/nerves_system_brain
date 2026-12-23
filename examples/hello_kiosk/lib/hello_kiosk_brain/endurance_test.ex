defmodule HelloKioskBrain.EnduranceTest do
  @moduledoc """
  PW-SH6 の電池駆動 STR cycle を回数制限付きで記録する手動試験。

  IEx から `start/2` で明示開始する。再起動後に実行中だった記録は自動再開せず
  `interrupted` にし、電池と給電を確認した後に `resume/0` で続ける。
  p4 の state と CSV は既存の `StoragePowerCutTest` とは別ファイルを使う。
  """
  use GenServer
  require Logger

  alias HelloKioskBrain.{Battery, DurableFile, Kiosk, PowerLog}

  @state_path "/data/hello_kiosk/endurance.state"
  @csv_path "/data/hello_kiosk/endurance.csv"
  @csv_header "run_id,cycle,event,rtc,mv,pct,off_s,wake_src,total_off_s,uptime_s,detail\n"
  @defaults %{interval_s: 14_400, show_s: 60, min_mv: 3_500, start_mv: 4_100, max_cycles: 30}
  @max_cycles 30
  @min_interval_s 30
  @max_interval_s 86_400
  @min_show_s 5
  @max_show_s 90

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "新しいrunを明示開始する。optsはinterval_s、show_s、min_mv、start_mv、max_cycles。"
  def start(run_id, opts \\ []), do: GenServer.call(__MODULE__, {:start, run_id, opts}, :infinity)

  @doc "中断・5V待ちのrunを電池条件を再確認して再開する。"
  def resume, do: GenServer.call(__MODULE__, :resume, :infinity)

  @doc "状態を返す。実行中のrunを停止した場合、STR中なら起床後に停止する。"
  def stop, do: GenServer.call(__MODULE__, :stop, :infinity)

  @doc "現在のrun状態を返す。"
  def status, do: GenServer.call(__MODULE__, :status)

  @doc false
  def validate_config(run_id, opts) when is_binary(run_id) and is_list(opts) do
    options = Map.new(opts)
    config = Map.merge(@defaults, options)

    cond do
      Map.keys(options) -- Map.keys(@defaults) != [] ->
        {:error, :options}

      not Regex.match?(~r/^[A-Za-z0-9_-]{1,40}$/, run_id) ->
        {:error, :run_id}

      not valid_integer?(config.interval_s, @min_interval_s, @max_interval_s) ->
        {:error, :interval_s}

      not valid_integer?(config.show_s, @min_show_s, @max_show_s) ->
        {:error, :show_s}

      not valid_integer?(config.min_mv, 3_300, 3_800) ->
        {:error, :min_mv}

      not valid_integer?(config.start_mv, 0, 4_200) ->
        {:error, :start_mv}

      not valid_integer?(config.max_cycles, 1, @max_cycles) ->
        {:error, :max_cycles}

      config.start_mv > 0 and config.start_mv < config.min_mv ->
        {:error, :threshold_order}

      true ->
        {:ok, config}
    end
  rescue
    _ -> {:error, :options}
  end

  def validate_config(_, _), do: {:error, :options}

  @doc false
  def battery_gate(%{on_5v: true}, _stage, _config), do: {:error, :on_5v}

  def battery_gate(%{on_5v: false, mv: mv}, _stage, _config) when not is_integer(mv),
    do: {:error, :battery_unknown}

  def battery_gate(%{on_5v: false, mv: mv}, :start, config) when is_integer(mv) do
    if config.start_mv == 0 or mv >= config.start_mv, do: :ok, else: {:error, :start_voltage}
  end

  def battery_gate(%{on_5v: false, mv: mv}, :continue, config) when is_integer(mv) do
    if mv >= config.min_mv, do: :ok, else: {:error, :low_battery}
  end

  def battery_gate(_, _stage, _config), do: {:error, :battery_unknown}

  @doc false
  def encode_record(record) do
    fields = [
      "1",
      record.status,
      record.phase,
      record.run_id,
      record.cycles,
      record.max_cycles,
      record.interval_s,
      record.show_s,
      record.min_mv,
      record.start_mv,
      record.total_off_s,
      record.stop_requested
    ]

    body = Enum.map_join(fields, ",", &to_string/1)
    checksum = :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)
    body <> "," <> checksum <> "\n"
  end

  @doc false
  def decode_record(contents) when is_binary(contents) do
    case String.split(String.trim(contents), ",") do
      [
        "1",
        status,
        phase,
        run_id,
        cycles,
        limit,
        interval,
        show,
        min_mv,
        start_mv,
        total,
        stop,
        stored_checksum
      ]
      when status in ["running", "paused", "interrupted", "finished"] and
             phase in ["idle", "showing", "sleeping"] and stop in ["true", "false"] ->
        with true <- Regex.match?(~r/^[A-Za-z0-9_-]{1,40}$/, run_id),
             {cycles, ""} when cycles >= 0 <- Integer.parse(cycles),
             {limit, ""} when limit in 1..@max_cycles <- Integer.parse(limit),
             true <- cycles <= limit,
             {interval, ""} when interval in @min_interval_s..@max_interval_s <-
               Integer.parse(interval),
             {show, ""} when show in @min_show_s..@max_show_s <- Integer.parse(show),
             {min_mv, ""} when min_mv in 3_300..3_800 <- Integer.parse(min_mv),
             {start_mv, ""} when start_mv in 0..4_200 <- Integer.parse(start_mv),
             true <- start_mv == 0 or start_mv >= min_mv,
             {total, ""} when total >= 0 <- Integer.parse(total),
             true <-
               stored_checksum ==
                 checksum([
                   "1",
                   status,
                   phase,
                   run_id,
                   cycles,
                   limit,
                   interval,
                   show,
                   min_mv,
                   start_mv,
                   total,
                   stop
                 ]) do
          {:ok,
           %{
             status: status,
             phase: phase,
             run_id: run_id,
             cycles: cycles,
             max_cycles: limit,
             interval_s: interval,
             show_s: show,
             min_mv: min_mv,
             start_mv: start_mv,
             total_off_s: total,
             stop_requested: stop == "true"
           }}
        else
          _ -> {:error, :corrupt_record}
        end

      _ ->
        {:error, :corrupt_record}
    end
  end

  @impl true
  def init(_opts) do
    {:ok, recover_state()}
  end

  @impl true
  def handle_call(:status, _from, %{state_error: reason} = state) when not is_nil(reason),
    do: {:reply, {:error, {:state, reason}}, state}

  def handle_call(:status, _from, state), do: {:reply, public_status(state.record), state}

  def handle_call({:start, run_id, opts}, _from, %{record: record} = state) do
    with true <- is_nil(state.state_error) || {:error, {:state, state.state_error}},
         true <- (record == nil or record.status == "finished") || {:error, :existing_run},
         {:ok, config} <- validate_config(run_id, opts),
         :ok <- str_check(),
         :ok <- battery_check(:start, config),
         :ok <- Kiosk.endurance_show_battery(),
         {:ok, next} <- new_record(run_id, config),
         :ok <- append_csv(next, "start", nil, nil, ""),
         {:ok, next} <- update_record(next) do
      PowerLog.event("耐久試験", "開始 #{run_id} (上限 #{config.max_cycles} cycle)")

      start_showing(next, state, 0)
      |> reply_start()
    else
      {:error, _} = error -> {:reply, error, state}
      false -> {:reply, {:error, :already_running}, state}
    end
  end

  def handle_call(:resume, _from, %{record: record} = state) do
    cond do
      not is_nil(state.state_error) ->
        {:reply, {:error, {:state, state.state_error}}, state}

      record == nil ->
        {:reply, {:error, :not_found}, state}

      record.status not in ["paused", "interrupted"] ->
        {:reply, {:error, :not_resumable}, state}

      record.cycles == record.max_cycles ->
        finish(record, "end_limit", "cycle limit reached", state)
        |> reply_action(:resume)

      true ->
        with :ok <- battery_check(:continue, record),
             :ok <- str_check(),
             :ok <- Kiosk.endurance_show_battery(),
             :ok <- append_csv(record, "resume", nil, nil, ""),
             {:ok, next} <-
               update_record(%{
                 record
                 | status: "running",
                   phase: "showing",
                   stop_requested: false
               }) do
          PowerLog.event("耐久試験", "再開 #{next.run_id}")
          start_showing(next, state, 0) |> reply_resume()
        else
          {:error, _} = error -> {:reply, error, state}
        end
    end
  end

  def handle_call(:stop, _from, %{record: record} = state) do
    cond do
      not is_nil(state.state_error) ->
        {:reply, {:error, {:state, state.state_error}}, state}

      is_nil(record) or record.status == "finished" ->
        {:reply, {:error, :not_running}, state}

      record.status == "running" and record.phase == "sleeping" ->
        case update_record(%{record | stop_requested: true}) do
          {:ok, next} -> {:reply, {:ok, :stop_after_wake}, %{state | record: next}}
          {:error, reason} -> {:reply, {:error, reason}, state}
        end

      true ->
        finish(record, "end_manual", "manual stop", state) |> reply_stop()
    end
  end

  @impl true
  def handle_info(:enter_str, %{record: %{status: "running", phase: "showing"} = record} = state) do
    state = %{state | timer: nil}

    with :ok <- str_check(),
         :ok <- battery_check(:continue, record) do
      with {:ok, sleeping} <- update_record(%{record | phase: "sleeping"}),
           :ok <- append_csv(sleeping, "sleep", nil, nil, "") do
        ref = make_ref()

        case Kiosk.endurance_sleep(self(), ref, sleeping.interval_s) do
          {:ok, monitor} ->
            {:noreply, %{state | record: sleeping, active_ref: ref, kiosk_monitor: monitor}}

          {:error, reason} ->
            pause(sleeping, {:kiosk, reason}, state)
        end
      else
        {:error, reason} -> pause(record, reason, state)
      end
    else
      {:error, reason} ->
        stop_or_pause(record, reason, state)
    end
  end

  def handle_info(
        {:endurance_str_result, ref, result},
        %{active_ref: ref, record: record} = state
      ) do
    state = state |> clear_kiosk_monitor() |> Map.put(:active_ref, nil)

    case result do
      {:ok, off_s, _clock, wake_source} ->
        off_s = if is_integer(off_s) and off_s >= 0, do: off_s, else: 0

        next = %{
          record
          | cycles: record.cycles + 1,
            total_off_s: record.total_off_s + off_s,
            phase: "idle"
        }

        case update_record(next) do
          {:ok, next} ->
            case append_csv(next, "wake", off_s, wake_source, "") do
              :ok ->
                PowerLog.event(
                  "耐久試験",
                  "起床 #{next.cycles}/#{next.max_cycles} cycle (#{off_s} 秒、#{wake_source})"
                )

                cond do
                  next.stop_requested ->
                    finish(next, "end_manual", "manual stop", state)

                  next.cycles == next.max_cycles ->
                    finish(next, "end_limit", "cycle limit reached", state)

                  true ->
                    continue_after_wake(next, state)
                end

              {:error, reason} ->
                pause(next, {:csv, reason}, state)
            end

          {:error, reason} ->
            pause(record, {:state, reason}, state)
        end

      :no_str ->
        stop_or_pause(record, :str_unavailable, state)

      {:error, reason, _off_s, _clock, wake_source} ->
        append_csv(record, "str_error", nil, wake_source, inspect(reason))
        stop_or_pause(record, {:str, reason}, state)

      other ->
        append_csv(record, "str_error", nil, nil, inspect(other))
        stop_or_pause(record, :str_result, state)
    end
  end

  def handle_info(
        {:DOWN, monitor, :process, _pid, reason},
        %{kiosk_monitor: monitor, record: %{status: "running", phase: "sleeping"} = record} =
          state
      ) do
    pause(record, {:kiosk_down, reason}, %{state | kiosk_monitor: nil, active_ref: nil})
  end

  def handle_info({:endurance_str_result, _stale_ref, _result}, state), do: {:noreply, state}
  def handle_info(_, state), do: {:noreply, state}

  defp recover_state do
    case File.read(@state_path) do
      {:ok, contents} ->
        case decode_record(contents) do
          {:ok, %{status: "running"} = record} ->
            {event, detail, status} =
              if record.stop_requested,
                do: {"end_manual", "stop requested before reboot", "finished"},
                else: {"boot", "manual resume required", "interrupted"}

            interrupted = %{record | status: status, phase: "idle", stop_requested: false}

            with {:ok, interrupted} <- update_record(interrupted),
                 :ok <- append_csv(interrupted, event, nil, "boot", detail) do
              if status == "interrupted" do
                Logger.warning(
                  "Endurance test #{record.run_id} interrupted by reboot; resume requires IEx"
                )
              end

              recovered(interrupted)
            else
              {:error, reason} -> recovered(record, reason)
            end

          {:ok, record} ->
            recovered(record)

          {:error, reason} ->
            Logger.error("Endurance test state is invalid: #{inspect(reason)}")
            recovered(nil, reason)
        end

      {:error, :enoent} ->
        recovered(nil)

      {:error, reason} ->
        Logger.warning("Endurance test state read failed: #{inspect(reason)}")
        recovered(nil, reason)
    end
  end

  defp recovered(record, state_error \\ nil),
    do: %{
      record: record,
      timer: nil,
      active_ref: nil,
      kiosk_monitor: nil,
      state_error: state_error
    }

  defp start_showing(record, state, delay_ms) do
    with {:ok, record} <- update_record(%{record | status: "running", phase: "showing"}) do
      timer = Process.send_after(self(), :enter_str, delay_ms + record.show_s * 1_000)

      {:noreply,
       state
       |> clear_kiosk_monitor()
       |> Map.merge(%{record: record, timer: timer, active_ref: nil})}
    else
      {:error, reason} ->
        {:noreply,
         %{
           state
           | record: %{record | status: "interrupted"},
             timer: nil,
             active_ref: nil,
             kiosk_monitor: nil,
             last_error: reason
         }}
    end
  end

  defp continue_after_wake(record, state) do
    case battery_check(:continue, record) do
      :ok ->
        case Kiosk.endurance_show_battery() do
          :ok -> start_showing(record, state, 0)
          {:error, reason} -> pause(record, {:kiosk, reason}, state)
        end

      {:error, reason} ->
        stop_or_pause(record, reason, state)
    end
  end

  defp stop_or_pause(%{stop_requested: true} = record, _reason, state),
    do: finish(record, "end_manual", "manual stop", state)

  defp stop_or_pause(record, reason, state) do
    if reason == :low_battery do
      finish(record, "end_low_batt", "battery below minimum", state)
    else
      pause(record, reason, state)
    end
  end

  defp pause(record, reason, state) do
    event = if reason == :on_5v, do: "paused_5v", else: "paused"
    append_csv(record, event, nil, nil, inspect(reason))

    case update_record(%{record | status: "paused", phase: "idle", stop_requested: false}) do
      {:ok, next} ->
        PowerLog.event("耐久試験", "一時停止 #{next.run_id}: #{inspect(reason)}")

        {:noreply,
         state
         |> clear_kiosk_monitor()
         |> Map.merge(%{record: next, timer: nil, active_ref: nil})}

      {:error, write_reason} ->
        Logger.error("Endurance test could not save pause state: #{inspect(write_reason)}")

        {:noreply,
         state
         |> clear_kiosk_monitor()
         |> Map.merge(%{record: record, timer: nil, active_ref: nil})}
    end
  end

  defp finish(record, event, detail, state) do
    append_csv(record, event, nil, nil, detail)

    case update_record(%{record | status: "finished", phase: "idle", stop_requested: false}) do
      {:ok, next} ->
        if state.timer, do: Process.cancel_timer(state.timer)
        PowerLog.event("耐久試験", "終了 #{next.run_id}: #{detail}")

        {:noreply,
         state
         |> clear_kiosk_monitor()
         |> Map.merge(%{record: next, timer: nil, active_ref: nil})}

      {:error, reason} ->
        Logger.error("Endurance test could not save final state: #{inspect(reason)}")

        {:noreply,
         state
         |> clear_kiosk_monitor()
         |> Map.merge(%{record: record, timer: nil})}
    end
  end

  defp battery_check(stage, config) do
    Battery.status() |> battery_gate(stage, config)
  rescue
    _ -> {:error, :battery_unknown}
  catch
    :exit, _ -> {:error, :battery_unknown}
  end

  defp str_check do
    if HelloKioskBrain.Str.enabled?(), do: :ok, else: {:error, :str_unavailable}
  rescue
    _ -> {:error, :str_unavailable}
  end

  defp new_record(run_id, config) do
    record =
      Map.merge(config, %{
        status: "running",
        phase: "showing",
        run_id: run_id,
        cycles: 0,
        total_off_s: 0,
        stop_requested: false
      })

    {:ok, record}
  end

  defp update_record(record) do
    case DurableFile.atomic_write(@state_path, encode_record(record)) do
      :ok -> {:ok, record}
      {:error, reason} -> {:error, reason}
    end
  end

  defp append_csv(record, event, off_s, wake_source, detail) do
    with :ok <- ensure_csv_header(),
         :ok <-
           DurableFile.append_sync(@csv_path, csv_row(record, event, off_s, wake_source, detail)) do
      :ok
    end
  end

  defp ensure_csv_header do
    case File.read(@csv_path) do
      {:ok, contents} ->
        if String.starts_with?(contents, @csv_header),
          do: :ok,
          else: {:error, :invalid_csv_header}

      {:error, :enoent} ->
        DurableFile.atomic_write(@csv_path, @csv_header)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp csv_row(record, event, off_s, wake_source, detail) do
    {mv, pct} = battery_values()
    cycle = if event == "sleep", do: record.cycles + 1, else: record.cycles

    fields = [
      record.run_id,
      cycle,
      event,
      rtc_text(),
      mv || "",
      pct || "",
      off_s || "",
      wake_source || "",
      record.total_off_s,
      uptime_s(),
      sanitize(detail)
    ]

    Enum.map_join(fields, ",", &to_string/1) <> "\n"
  end

  defp battery_values do
    case Battery.status() do
      %{mv: mv, percent: percent} -> {mv, percent}
      _ -> {nil, nil}
    end
  rescue
    _ -> {nil, nil}
  end

  defp rtc_text do
    case HelloKioskBrain.BrainClock.read_rtc() do
      {:ok, epoch} when is_integer(epoch) ->
        case DateTime.from_unix(epoch, :second) do
          {:ok, datetime} -> Calendar.strftime(datetime, "%Y-%m-%dT%H:%M:%SZ")
          _ -> ""
        end

      _ ->
        ""
    end
  rescue
    _ -> ""
  end

  defp uptime_s do
    case File.read("/proc/uptime") do
      {:ok, value} -> value |> String.split() |> hd() |> String.to_float() |> trunc()
      _ -> 0
    end
  rescue
    _ -> 0
  end

  defp sanitize(value) do
    value
    |> to_string()
    |> String.replace([",", "\n", "\r"], " ")
    |> String.slice(0, 100)
  end

  defp checksum(fields) do
    fields
    |> Enum.join(",")
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp valid_integer?(value, min, max), do: is_integer(value) and value in min..max

  defp clear_kiosk_monitor(%{kiosk_monitor: monitor} = state) when is_reference(monitor) do
    Process.demonitor(monitor, [:flush])
    %{state | kiosk_monitor: nil}
  end

  defp clear_kiosk_monitor(state), do: state
  defp public_status(nil), do: {:ok, %{status: "not_started"}}

  defp public_status(record) do
    {:ok,
     Map.take(record, [
       :run_id,
       :status,
       :phase,
       :cycles,
       :max_cycles,
       :interval_s,
       :show_s,
       :min_mv,
       :start_mv,
       :total_off_s,
       :stop_requested
     ])}
  end

  defp reply_start({:noreply, state}),
    do: {:reply, {:ok, public_status_record(state.record)}, state}

  defp reply_resume({:noreply, state}),
    do: {:reply, {:ok, public_status_record(state.record)}, state}

  defp reply_stop({:noreply, state}),
    do: {:reply, {:ok, public_status_record(state.record)}, state}

  defp reply_action({:noreply, state}, _action),
    do: {:reply, {:ok, public_status_record(state.record)}, state}

  defp public_status_record(record) do
    Map.take(record, [
      :run_id,
      :status,
      :phase,
      :cycles,
      :max_cycles,
      :interval_s,
      :show_s,
      :min_mv,
      :start_mv,
      :total_off_s,
      :stop_requested
    ])
  end
end

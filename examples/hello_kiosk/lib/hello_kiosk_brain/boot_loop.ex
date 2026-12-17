defmodule HelloKioskBrain.BootLoop do
  @moduledoc """
  開発者向けの、外部給電中に限る上限付き再起動試験。

  通常起動では何もしない。IEx から `start_test/3` を明示的に呼んだ場合だけ
  `/root/bootloop-<run_id>.csv` に起動結果を記録して software reboot を繰り返す。
  `stop_test/0` または `/root/bootloop.stop` で停止できる。試験中に外部給電が
  外れた場合は、その boot の記録後に停止し、再起動を続けない。
  """
  use GenServer

  alias HelloKioskBrain.{Battery, BootTrace}

  @active "/root/bootloop.active"
  @stop "/root/bootloop.stop"
  @pending_prefix "/root/bootloop-"
  @max_count 100
  @min_delay_s 5
  @max_delay_s 60
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "外部給電中に限り、明示した回数と間隔で再起動試験を始める。"
  def start_test(run_id, count, delay_s),
    do: GenServer.call(__MODULE__, {:start_test, run_id, count, delay_s})

  @doc "実行中の試験を停止する。すでに reboot を要求した boot は完了してから停止する。"
  def stop_test, do: GenServer.call(__MODULE__, :stop_test)

  @doc false
  def validate_config(run_id, count, delay_s)
      when is_binary(run_id) and is_integer(count) and is_integer(delay_s) do
    cond do
      not Regex.match?(~r/\A[a-zA-Z0-9_-]{1,32}\z/, run_id) ->
        {:error, :run_id}

      count < 1 or count > @max_count ->
        {:error, :count}

      delay_s < @min_delay_s or delay_s > @max_delay_s ->
        {:error, :delay}

      true ->
        :ok
    end
  end

  def validate_config(_, _, _), do: {:error, :config}

  @impl true
  def init(_opts) do
    # Recover only a run that was explicitly started before the previous reboot.
    # A new run schedules its own first cycle in start_test/3.
    if File.exists?(@active), do: send(self(), :cycle)
    {:ok, %{timer: nil}}
  end

  @impl true
  def handle_call({:start_test, run_id, count, delay_s}, _from, state) do
    with :ok <- validate_config(run_id, count, delay_s),
         false <- File.exists?(@active),
         true <- external_power?(),
         false <- File.exists?(csv_path(run_id)),
         :ok <- write_synced(@active, "#{run_id}\n#{count}\n#{delay_s}\n") do
      File.rm(@stop)
      Process.send_after(self(), :cycle, 0)
      {:reply, :ok, state}
    else
      true -> {:reply, {:error, :test_running_or_power_missing}, state}
      false -> {:reply, {:error, :external_power_required_or_run_exists}, state}
      {:error, _} = error -> {:reply, error, state}
    end
  end

  def handle_call(:stop_test, _from, state) do
    if File.exists?(@active) do
      with :ok <- write_synced(@stop, "stop\n") do
        {:reply, :ok, state}
      else
        {:error, _} = error -> {:reply, error, state}
      end
    else
      {:reply, {:error, :no_test_running}, state}
    end
  end

  @impl true
  def handle_info(:cycle, state) do
    case read_config() do
      {:ok, config} ->
        cond do
          File.exists?(@stop) ->
            finish(config, :stopped)
            {:noreply, %{state | timer: nil}}

          not external_power?() ->
            finish(config, :external_power_lost)
            {:noreply, %{state | timer: nil}}

          true ->
            index = record_boot(config)

            if index + 1 >= config.count do
              finish(config, :complete)
              {:noreply, %{state | timer: nil}}
            else
              timer = Process.send_after(self(), {:reboot, config}, config.delay_s * 1_000)
              {:noreply, %{state | timer: timer}}
            end
        end

      :none ->
        {:noreply, %{state | timer: nil}}

      {:error, reason} ->
        BootTrace.log("BootLoop invalid configuration reason=#{inspect(reason)}")
        File.rename(@active, @active <> ".invalid")
        {:noreply, %{state | timer: nil}}
    end
  rescue
    error ->
      BootTrace.log("BootLoop cycle failed error=#{Exception.message(error)}")
      {:noreply, %{state | timer: nil}}
  end

  def handle_info({:reboot, config}, state) do
    cond do
      File.exists?(@stop) ->
        finish(config, :stopped)

      not external_power?() ->
        finish(config, :external_power_lost)

      true ->
        case write_synced(pending_path(config.run_id), "#{System.os_time(:second)}\n") do
          :ok ->
            BootTrace.log("BootLoop reboot run_id=#{config.run_id}")
            Nerves.Runtime.reboot()

          {:error, reason} ->
            BootTrace.log("BootLoop could not save reboot marker error=#{inspect(reason)}")
            finish(config, :write_failed)
        end
    end

    {:noreply, %{state | timer: nil}}
  rescue
    error ->
      BootTrace.log("BootLoop reboot failed error=#{Exception.message(error)}")
      finish(config, :reboot_failed)
      {:noreply, %{state | timer: nil}}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp read_config do
    case File.read(@active) do
      {:ok, content} ->
        with [run_id, count_text, delay_text] <- String.split(content, "\n", trim: true),
             {count, ""} <- Integer.parse(count_text),
             {delay_s, ""} <- Integer.parse(delay_text),
             :ok <- validate_config(run_id, count, delay_s) do
          {:ok, %{run_id: run_id, count: count, delay_s: delay_s}}
        else
          _ -> {:error, :invalid_values}
        end

      {:error, :enoent} ->
        :none

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp record_boot(config) do
    path = csv_path(config.run_id)
    rows = csv_rows(path)
    index = max(length(rows) - 1, 0)
    battery = battery_status()
    slots = safe_runtime_call(&Nerves.Runtime.firmware_slots/0, %{})

    firmware_uuid =
      case safe_runtime_call(fn -> Nerves.Runtime.KV.get_active("nerves_fw_uuid") end, "unknown") do
        value when is_binary(value) -> value
        _ -> "unknown"
      end

    validation = safe_runtime_call(&Nerves.Runtime.firmware_validation_status/0, :unknown)
    boot_trace = last_boot_trace()
    elapsed_s = consume_elapsed(config.run_id)

    header =
      "idx,elapsed_s,boot_id,uptime_s,active,next,firmware_uuid,validation,mv,on_5v,boot_trace\n"

    row =
      [
        index,
        elapsed_s,
        boot_id(),
        uptime_s(),
        Map.get(slots, :active, "unknown"),
        Map.get(slots, :next, "unknown"),
        firmware_uuid,
        validation,
        battery.mv,
        battery.on_5v,
        boot_trace
      ]
      |> Enum.map_join(",", &csv_field/1)
      |> Kernel.<>("\n")

    with :ok <- maybe_write_header(path, rows, header),
         :ok <- append_synced(path, row) do
      BootTrace.log(
        "BootLoop recorded run_id=#{config.run_id} idx=#{index} elapsed_s=#{elapsed_s}"
      )

      index
    else
      {:error, reason} -> raise "could not persist boot loop row: #{inspect(reason)}"
    end
  end

  defp maybe_write_header(_path, [_ | _], _header), do: :ok
  defp maybe_write_header(path, [], header), do: write_synced(path, header)

  defp csv_rows(path) do
    case File.read(path) do
      {:ok, content} -> String.split(content, "\n", trim: true)
      {:error, :enoent} -> []
      {:error, reason} -> raise "could not read boot loop CSV: #{inspect(reason)}"
    end
  end

  defp consume_elapsed(run_id) do
    path = pending_path(run_id)

    with {:ok, content} <- File.read(path),
         {requested_at, ""} <- Integer.parse(String.trim(content)),
         elapsed when elapsed >= 0 and elapsed <= 900 <- System.os_time(:second) - requested_at do
      File.rm(path)
      elapsed
    else
      _ -> ""
    end
  end

  defp finish(config, reason) do
    _ = File.rename(@active, @active <> ".#{reason}")
    _ = File.rm(@stop)
    BootTrace.log("BootLoop finished run_id=#{config.run_id} reason=#{reason}")
    :ok
  end

  defp external_power? do
    battery_status().on_5v == true
  end

  defp battery_status do
    Battery.status()
  catch
    _, _ -> %{mv: nil, on_5v: nil}
  end

  defp safe_runtime_call(fun, default) do
    fun.()
  catch
    _, _ -> default
  end

  defp boot_id do
    case File.read("/proc/sys/kernel/random/boot_id") do
      {:ok, value} -> String.trim(value)
      _ -> "unknown"
    end
  end

  defp uptime_s do
    case File.read("/proc/uptime") do
      {:ok, value} -> value |> String.split() |> List.first() |> parse_uptime()
      _ -> 0
    end
  end

  defp parse_uptime(nil), do: 0

  defp parse_uptime(value) do
    case Float.parse(value) do
      {seconds, _} -> trunc(seconds)
      _ -> 0
    end
  end

  defp last_boot_trace do
    case File.read("/data/hello_kiosk/boot.log") do
      {:ok, content} ->
        content
        |> String.split("\n", trim: true)
        |> Enum.reverse()
        |> Enum.find(&String.contains?(&1, " application start boot_id=")) || ""

      _ ->
        ""
    end
  end

  defp csv_field(value) when is_binary(value) do
    "\"#{String.replace(value, "\"", "\"\"")}\""
  end

  defp csv_field(value), do: to_string(value)

  defp csv_path(run_id), do: @pending_prefix <> run_id <> ".csv"
  defp pending_path(run_id), do: @pending_prefix <> run_id <> ".pending"

  defp append_synced(path, content) do
    with {:ok, :ok} <- File.open(path, [:append, :binary], &sync_write(&1, content)) do
      :ok
    end
  end

  defp write_synced(path, content) do
    with {:ok, :ok} <- File.open(path, [:write, :binary], &sync_write(&1, content)) do
      :ok
    end
  end

  defp sync_write(file, content) do
    with :ok <- IO.binwrite(file, content), do: :file.sync(file)
  end
end

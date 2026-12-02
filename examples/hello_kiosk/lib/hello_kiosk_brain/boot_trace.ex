defmodule HelloKioskBrain.BootTrace do
  @moduledoc false
  require Logger

  @dir "/data/hello_kiosk"
  @path @dir <> "/boot.log"
  @max_bytes 64 * 1024
  @crash_dump "/data/erl_crash.dump"
  @shutdown_report "/data/shutdown_report.txt"
  @saved_report @dir <> "/shutdown.previous.txt"
  @crash_slots 3

  def record_boot do
    if enabled?() do
      log(
        "application start boot_id=#{boot_id()} powerup=#{powerup_source()} previous_exit=#{previous_exit()}"
      )

      archive_crash()
    end

    :ok
  end

  def log_power(event, devmem) when event in [:poweroff, :reboot] do
    if enabled?() do
      fields =
        [
          sts: "0x800440c0",
          charge: "0x80044030",
          v5ctrl: "0x80044010",
          dcdc4p2: "0x80044080",
          reset: "0x80044100"
        ]
        |> Enum.map_join(" ", fn {name, address} -> "#{name}=#{register(devmem, address)}" end)

      log("#{event} #{fields}")
    end
  end

  def log(message) do
    if enabled?() do
      line = "#{uptime_s()} #{message}"

      IO.puts("hello_kiosk: #{message}")

      case File.stat(@path) do
        {:ok, %{size: size}} when size >= @max_bytes ->
          File.rename(@path, @path <> ".previous")

        _ ->
          :ok
      end

      File.write(@path, line <> "\n", [:append])
    end

    :ok
  rescue
    _ -> :ok
  end

  defp enabled? do
    Application.get_env(:hello_kiosk_brain, :boot_trace, false)
  end

  defp boot_id do
    case File.read("/proc/sys/kernel/random/boot_id") do
      {:ok, id} -> String.trim(id)
      _ -> "unknown"
    end
  end

  defp powerup_source do
    devmem = Application.app_dir(:hello_kiosk_brain, ["priv", "bin", "devmem"])

    case register(devmem, "0x800440c0") do
      "0x" <> hex ->
        case Integer.parse(hex, 16) do
          {value, ""} -> "0x" <> Integer.to_string(Bitwise.band(Bitwise.bsr(value, 24), 0x3F), 16)
          _ -> "unknown"
        end

      _ ->
        "unknown"
    end
  end

  # Consume a report once. A second boot with no fresh report may have lost power
  # or stopped before erlinit could record what happened.
  defp previous_exit do
    with :ok <- File.rename(@shutdown_report, @saved_report),
         {:ok, header} when is_binary(header) <- read_head(@saved_report),
         [_, action] <- Regex.run(~r/^Shutdown action: (.*)$/m, header) do
      if String.contains?(header, "Graceful shutdown succeeded: yes"),
        do: action,
        else: "ungraceful (#{action})"
    else
      _ -> "unknown"
    end
  end

  defp archive_crash do
    # Fixed generations retain order even when the RTC was reset.
    if File.regular?(@crash_dump) do
      for slot <- (@crash_slots - 1)..1//-1 do
        File.rename(crash_path(slot), crash_path(slot + 1))
      end

      case File.rename(@crash_dump, crash_path(1)) do
        :ok ->
          File.chmod(crash_path(1), 0o600)
          log("saved previous Erlang crash dump")

        {:error, reason} ->
          Logger.warning("Kiosk crash dump rotation failed: #{inspect(reason)}")
      end
    end
  end

  defp crash_path(slot), do: Path.join(@dir, "erl_crash.#{slot}.dump")
  defp read_head(path), do: File.open(path, [:read, :binary], &IO.binread(&1, 2_048))

  defp register(devmem, address) when is_binary(devmem) do
    case System.cmd(devmem, [address], stderr_to_stdout: true) do
      {output, 0} -> String.trim(output)
      _ -> "unknown"
    end
  rescue
    _ -> "unknown"
  end

  defp register(_, _), do: "unknown"

  defp uptime_s do
    case File.read("/proc/uptime") do
      {:ok, uptime} ->
        uptime
        |> String.split()
        |> List.first()
        |> case do
          nil -> "0.00"
          seconds -> seconds
        end

      _ ->
        "0.00"
    end
  end
end

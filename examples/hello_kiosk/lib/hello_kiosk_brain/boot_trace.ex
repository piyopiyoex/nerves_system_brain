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
  @rtc_ctrl_clr "0x80056008"
  @rtc_p1 "0x80056070"
  @rtc_p3 "0x80056090"
  @rtc_wdog_en "0x10"
  @app_boot_mark "0x0B000050"

  def record_boot do
    if enabled?() do
      uboot = uboot_boot_status()

      log(
        "application start boot_id=#{boot_id()} powerup=#{powerup_source()} " <>
          "#{firmware_fields()} previous_exit=#{previous_exit()}#{uboot}"
      )

      archive_crash()
    end

    :ok
  end

  # 起動途中では fwup を実行せず、Nerves が読み込んだ情報だけを参照する。
  defp firmware_fields do
    slot = Nerves.Runtime.KV.get("nerves_fw_active") || "unknown"
    uuid = Nerves.Runtime.KV.get_active("nerves_fw_uuid") || "unknown"
    "slot=#{slot} uuid=#{uuid} validation=#{Nerves.Runtime.firmware_validation_status()}"
  rescue
    _ -> "firmware=unknown"
  catch
    :exit, _ -> "firmware=unknown"
  end

  def log_launch(result) do
    if enabled?(),
      do: log("kiosk launcher start returned #{inspect(result)} #{firmware_fields()}")

    :ok
  end

  @doc "世代をまたいで直近 5 回のアプリ起動と Kiosk 起動の経過を古い順に返す。"
  def history(path \\ @path) do
    [path <> ".previous", path]
    |> Enum.flat_map(fn file ->
      case File.read(file) do
        {:ok, data} -> :binary.split(data, "\n", [:global])
        _ -> []
      end
    end)
    |> Enum.reduce([], fn line, acc ->
      case :binary.split(line, " ") do
        [_, "application start boot_id=" <> _] -> [[line] | acc]
        [_, "kiosk launcher " <> _] when acc != [] -> [[line | hd(acc)] | tl(acc)]
        _ -> acc
      end
    end)
    |> Enum.take(5)
    |> Enum.reverse()
    |> Enum.flat_map(&Enum.reverse/1)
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

      HelloKioskBrain.DurableFile.append_sync(@path, line <> "\n")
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

  # Experimental U-Boot arms this watchdog before Linux starts. Disarm it as
  # soon as the example application starts, before the slower kiosk children.
  # This is opt-in because the standard bootloader does not arm the watchdog.
  defp uboot_boot_status do
    if Application.get_env(:hello_kiosk_brain, :experimental_uboot_watchdog, false) do
      devmem = Application.app_dir(:hello_kiosk_brain, ["priv", "bin", "devmem"])
      watchdog = write_register(devmem, @rtc_ctrl_clr, @rtc_wdog_en)
      p3 = register(devmem, @rtc_p3)
      p1 = register(devmem, @rtc_p1)
      power_reset = register(devmem, "0x80044100")

      mark =
        case watchdog do
          :ok -> inspect(write_register(devmem, @rtc_p1, @app_boot_mark))
          {:error, _reason} -> "skipped"
        end

      " uboot_watchdog_disable=#{inspect(watchdog)} power_reset_register=#{power_reset} " <>
        "uboot_previous_mark=#{p3} uboot_current_mark=#{p1} app_mark_write=#{mark}"
    else
      ""
    end
  rescue
    _ -> " uboot_watchdog_status=unavailable"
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

  defp write_register(devmem, address, value) do
    case System.cmd(devmem, [address, value], stderr_to_stdout: true) do
      {_output, 0} ->
        Process.sleep(20)
        :ok

      {output, status} ->
        {:error, "exit_status=#{status} #{String.trim(output)}"}
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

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

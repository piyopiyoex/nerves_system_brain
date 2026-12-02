defmodule HelloKioskBrain.IExHelpers do
  @moduledoc "Kiosk diagnostics available from the device’s NervesSSH console."

  alias HelloKioskBrain.{Audio, BrainClock, BtSpeaker, Kiosk, KioskLauncher, SwitchBotScanner}

  @doc "Show the kiosk, network, audio, BLE, RTC, and Linux memory status."
  def status do
    IO.inspect(
      %{
        model: Kiosk.dt_model(),
        kiosk_running: is_pid(Process.whereis(Kiosk)),
        uptime_seconds: uptime_seconds(),
        ipv4: Kiosk.ip_map(),
        audio_output: Audio.output_label(),
        bluetooth: BtSpeaker.status(),
        ble_scanning: SwitchBotScanner.scanning?(),
        rtc_unix_seconds: BrainClock.read_rtc(),
        memory_kib: memory_kib()
      },
      label: "Kiosk"
    )

    :ok
  end

  @doc "Restart the kiosk process while keeping NervesSSH and the other services running."
  def restart_kiosk, do: KioskLauncher.restart()

  defp uptime_seconds do
    with {:ok, uptime} <- File.read("/proc/uptime"),
         {seconds, _} <- Integer.parse(uptime) do
      seconds
    else
      _ -> nil
    end
  end

  defp memory_kib do
    case File.read("/proc/meminfo") do
      {:ok, memory} ->
        for [_, key, kib] <- Regex.scan(~r/^(MemTotal|MemAvailable):\s+(\d+) kB$/m, memory),
            into: %{} do
          {key, String.to_integer(kib)}
        end

      {:error, _} ->
        %{}
    end
  end
end

defmodule HelloKioskBrain.Application do
  @moduledoc false
  use Application
  require Logger

  @impl true
  def start(_type, _args) do
    children =
      if Application.get_env(:hello_kiosk_brain, :target) == :brain do
        # Explicit fault injection for checking U-Boot watchdog and A/B fallback.
        # It must run before BootTrace so the early watchdog remains armed.
        if Application.get_env(:hello_kiosk_brain, :experimental_pre_app_hang, false) do
          Process.sleep(:infinity)
        end

        HelloKioskBrain.BootTrace.record_boot()
        disable_console_keyboard()
        HelloKioskBrain.Data.migrate()
        HelloKioskBrain.WifiConfig.provision()
        HelloKioskBrain.StoragePowerCutTest.maybe_resume()
        Logger.info("Str: load_module -> #{inspect(HelloKioskBrain.Str.load_module())}")
        usb_host = HelloKioskBrain.Sysfs.usb_host_possible?()

        [
          HelloKioskBrain.PowerLog,
          HelloKioskBrain.Battery,
          {HelloKioskBrain.Charger,
           hardware_control_enabled:
             Application.get_env(:hello_kiosk_brain, :charger_control_enabled, false)},
          HelloKioskBrain.TouchWatch,
          HelloKioskBrain.BrainClock,
          HelloKioskBrain.Handwrite,
          HelloKioskBrain.Kkc,
          HelloKioskBrain.InputLag,
          HelloKioskBrain.Input,
          HelloKioskBrain.SwitchBotScanner,
          HelloKioskBrain.BtSpeaker,
          HelloKioskBrain.Audio,
          {HelloKioskBrain.QrReader, hardware: usb_host},
          {HelloKioskBrain.Env4, hardware: usb_host},
          HelloKioskBrain.TimeSignal,
          HelloKioskBrain.WifiConfig,
          HelloKioskBrain.NetMode,
          HelloKioskBrain.WifiWatch,
          HelloKioskBrain.SelfUpdate,
          HelloKioskBrain.CameraMonitor,
          HelloKioskBrain.KioskLauncher,
          HelloKioskBrain.EnduranceTest,
          HelloKioskBrain.Preload,
          HelloKioskBrain.BootLoop
        ]
      else
        []
      end

    Supervisor.start_link(children, strategy: :one_for_one, name: HelloKioskBrain.Supervisor)
  end

  defp disable_console_keyboard do
    if File.exists?("/root/kbd_console") do
      Logger.info("KbdConsole: tty1 keyboard input left enabled (/root/kbd_console exists)")
    else
      executable = Application.app_dir(:hello_kiosk_brain, "priv/bin/kbdoff")

      if File.exists?(executable) do
        case System.cmd(executable, ["off"], stderr_to_stdout: true) do
          {mode, 0} ->
            Logger.info("KbdConsole: tty1 keyboard input disabled (mode #{String.trim(mode)})")

          {output, status} ->
            Logger.warning(
              "KbdConsole: failed to disable tty1 keyboard input (#{status}): #{String.trim(output)}"
            )
        end
      else
        Logger.warning("KbdConsole: helper missing; tty1 keyboard input remains enabled")
      end
    end
  rescue
    error ->
      Logger.warning(
        "KbdConsole: could not change tty1 keyboard mode: #{Exception.message(error)}"
      )
  catch
    kind, reason ->
      Logger.warning(
        "KbdConsole: could not change tty1 keyboard mode (#{kind}): #{inspect(reason)}"
      )
  end
end

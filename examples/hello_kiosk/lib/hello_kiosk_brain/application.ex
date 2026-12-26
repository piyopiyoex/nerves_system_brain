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
        HelloKioskBrain.Data.migrate()
        HelloKioskBrain.StoragePowerCutTest.maybe_resume()
        Logger.info("Str: load_module -> #{inspect(HelloKioskBrain.Str.load_module())}")

        [
          HelloKioskBrain.PowerLog,
          HelloKioskBrain.Battery,
          {HelloKioskBrain.Charger,
           hardware_control_enabled:
             Application.get_env(:hello_kiosk_brain, :charger_control_enabled, false)},
          HelloKioskBrain.TouchWatch,
          HelloKioskBrain.BrainClock,
          HelloKioskBrain.InputLag,
          HelloKioskBrain.Input,
          HelloKioskBrain.SwitchBotScanner,
          HelloKioskBrain.BtSpeaker,
          HelloKioskBrain.Audio,
          HelloKioskBrain.QrReader,
          HelloKioskBrain.Env4,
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
end

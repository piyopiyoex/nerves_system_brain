defmodule HelloKioskBrain.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    children =
      if Application.get_env(:hello_kiosk_brain, :target) == :brain do
        HelloKioskBrain.Data.migrate()
        HelloKioskBrain.BootTrace.record_boot()

        [
          HelloKioskBrain.Battery,
          HelloKioskBrain.BrainClock,
          HelloKioskBrain.Input,
          HelloKioskBrain.SwitchBotScanner,
          HelloKioskBrain.BtSpeaker,
          HelloKioskBrain.Audio,
          HelloKioskBrain.TimeSignal,
          HelloKioskBrain.WifiConfig,
          HelloKioskBrain.CameraMonitor,
          HelloKioskBrain.KioskLauncher
        ]
      else
        []
      end

    Supervisor.start_link(children, strategy: :one_for_one, name: HelloKioskBrain.Supervisor)
  end
end

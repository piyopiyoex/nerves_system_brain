defmodule HelloKioskBrain.KioskLauncher do
  @moduledoc false

  use GenServer

  alias HelloKioskBrain.{Audio, BootTrace, CameraMonitor, Kiosk, Native}

  @default_delay_ms 0
  @supervisor HelloKioskBrain.Supervisor

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def restart do
    case Process.whereis(__MODULE__) do
      nil -> {:error, :kiosk_unavailable}
      pid -> GenServer.call(pid, :restart, :infinity)
    end
  end

  @impl true
  def init(opts) do
    delay_ms = Keyword.get(opts, :delay_ms, configured_delay_ms())

    BootTrace.log("kiosk launcher init delay_ms=#{delay_ms}")
    {:ok, Process.send_after(self(), :start_kiosk, delay_ms)}
  end

  @impl true
  def handle_info(:start_kiosk, nil), do: {:noreply, nil}

  def handle_info(:start_kiosk, _timer) do
    start_kiosk()
    {:noreply, nil}
  end

  @impl true
  def handle_call(:restart, _from, timer) do
    if timer, do: Process.cancel_timer(timer)

    result =
      case Supervisor.terminate_child(@supervisor, Kiosk) do
        status when status in [:ok, {:error, :not_found}] ->
          CameraMonitor.disable()
          Native.stop_moving_icons()
          Audio.stop_file()
          start_kiosk()

        error ->
          error
      end

    {:reply, result, nil}
  end

  defp start_kiosk do
    BootTrace.log("kiosk launcher start requested")
    # A failed display startup leaves SSH and the other kiosk services available.
    child = Supervisor.child_spec(Kiosk, restart: :temporary)
    result = Supervisor.start_child(@supervisor, child)
    BootTrace.log("kiosk launcher start returned #{inspect(result)}")
    result
  end

  defp configured_delay_ms do
    Application.get_env(:hello_kiosk_brain, :kiosk_start_delay_ms, @default_delay_ms)
  end
end

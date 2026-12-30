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

    state = %{
      timer: nil,
      watching: nil,
      retries: Keyword.get(opts, :retries, [1000, 3000]),
      launch: Keyword.get(opts, :launch, &start_kiosk/0)
    }

    {:ok, schedule(state, delay_ms)}
  end

  defp schedule(state, delay) do
    %{state | timer: :erlang.start_timer(delay, self(), :start_kiosk)}
  end

  @impl true
  def handle_info({:timeout, ref, :start_kiosk}, %{timer: ref} = state) do
    {_, state} = launch(%{state | timer: nil})
    {:noreply, state}
  end

  def handle_info({:DOWN, ref, :process, pid, _reason}, %{watching: {pid, ref}} = state) do
    BootTrace.log("kiosk launcher exited before first frame")
    {:noreply, retry(%{state | watching: nil})}
  end

  def handle_info(_, state), do: {:noreply, state}

  @impl true
  def handle_cast({:first_frame, pid}, %{watching: {pid, ref}} = state) do
    Process.demonitor(ref, [:flush])
    {:noreply, %{state | watching: nil}}
  end

  def handle_cast({:first_frame, _}, state), do: {:noreply, state}

  @impl true
  def handle_call(:restart, _from, state) do
    if state.timer, do: Process.cancel_timer(state.timer)
    if state.watching, do: Process.demonitor(elem(state.watching, 1), [:flush])
    state = %{state | timer: nil, watching: nil, retries: []}

    case Supervisor.terminate_child(@supervisor, Kiosk) do
      status when status in [:ok, {:error, :not_found}] ->
        CameraMonitor.disable()
        Native.stop_moving_icons()
        Audio.stop_file()
        {result, state} = launch(state)
        {:reply, result, state}

      error ->
        {:reply, error, state}
    end
  end

  defp launch(state) do
    result = state.launch.()

    case result do
      {:ok, pid} when is_pid(pid) -> {result, %{state | watching: {pid, Process.monitor(pid)}}}
      {:error, {:already_started, _}} -> {result, state}
      _ -> {result, retry(state)}
    end
  end

  defp retry(%{retries: [delay | remaining]} = state) do
    BootTrace.log("kiosk launcher retry delay_ms=#{delay}")
    schedule(%{state | retries: remaining}, delay)
  end

  defp retry(state) do
    BootTrace.log("kiosk launcher stopped; use restart_kiosk()")
    state
  end

  defp start_kiosk do
    BootTrace.log("kiosk launcher start requested")
    # A failed display startup leaves SSH and the other kiosk services available.
    child = Supervisor.child_spec(Kiosk, restart: :temporary)
    result = Supervisor.start_child(@supervisor, child)
    BootTrace.log_launch(result)
    result
  end

  defp configured_delay_ms do
    Application.get_env(:hello_kiosk_brain, :kiosk_start_delay_ms, @default_delay_ms)
  end
end

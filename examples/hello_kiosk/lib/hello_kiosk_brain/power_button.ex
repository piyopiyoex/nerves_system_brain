defmodule HelloKioskBrain.PowerButton do
  @moduledoc """
  PSWITCH の押下時間を測り、短押し・長押しを Kiosk へ通知する。

  `pswatch` が HW_POWER_STS bit 20 を監視する。2 秒未満で離すと短押し、
  2 秒間押し続けると長押しを通知する。helper を起動できない場合は Kiosk が
  従来の PSWITCH IRQ latch にフォールバックする。
  """
  use GenServer
  require Logger

  alias HelloKioskBrain.PowerButton.State

  @helper_destination "/root/pswatch"

  def ensure_started do
    case Process.whereis(__MODULE__) do
      nil ->
        case GenServer.start(__MODULE__, [], name: __MODULE__) do
          {:error, {:already_started, pid}} -> {:ok, pid}
          result -> result
        end

      pid ->
        {:ok, pid}
    end
  end

  def alive?, do: Process.whereis(__MODULE__) != nil

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @impl true
  def init(opts) do
    case helper_path(opts) do
      nil ->
        :ignore

      path ->
        port = Port.open({:spawn_executable, path}, [:binary, {:line, 64}, :exit_status])

        {:ok,
         %{
           port: port,
           state: State.new(opts),
           notify_to: Keyword.get(opts, :notify_to, HelloKioskBrain.Kiosk)
         }}
    end
  rescue
    error ->
      Logger.warning("PowerButton: cannot start pswatch (#{Exception.message(error)})")
      :ignore
  end

  @impl true
  def handle_info({port, {:data, {:eol, line}}}, %{port: port} = st) do
    {state, actions} = State.line(st.state, line, System.monotonic_time(:millisecond))
    {:noreply, apply_actions(%{st | state: state}, actions)}
  end

  def handle_info({port, {:exit_status, status}}, %{port: port} = st) do
    Logger.warning("PowerButton: pswatch exited with status #{status}")
    {:stop, :normal, st}
  end

  def handle_info({:power_button_long, ref}, st) do
    {state, actions} = State.timeout(st.state, ref)
    {:noreply, apply_actions(%{st | state: state}, actions)}
  end

  def handle_info(_, st), do: {:noreply, st}

  defp apply_actions(st, actions) do
    Enum.reduce(actions, st, fn
      {:schedule_long, ref, delay}, acc ->
        Process.send_after(self(), {:power_button_long, ref}, delay)
        acc

      {:notify, kind}, acc ->
        notify(acc.notify_to, kind)
        acc
    end)
  end

  defp notify(pid, kind) when is_pid(pid), do: send(pid, {:pswitch, kind})

  defp notify(module, kind) when is_atom(module) do
    case Process.whereis(module) do
      nil -> :ok
      pid -> send(pid, {:pswitch, kind})
    end
  end

  defp helper_path(opts) do
    case Keyword.fetch(opts, :helper) do
      {:ok, path} -> if File.regular?(path), do: path
      :error -> install_helper()
    end
  rescue
    _ -> nil
  end

  defp install_helper do
    source = Path.join([to_string(:code.priv_dir(:hello_kiosk_brain)), "bin", "pswatch"])

    with true <- File.regular?(source),
         {:ok, bytes} <- File.read(source),
         :ok <- File.write(@helper_destination, bytes),
         :ok <- File.chmod(@helper_destination, 0o755) do
      @helper_destination
    else
      _ -> nil
    end
  end
end

defmodule HelloKioskBrain.PowerButton.State do
  @moduledoc false

  @long_ms 2_000
  @min_press_ms 60
  @short_cooldown_ms 800

  def new(opts \\ []) do
    %{
      down_at: nil,
      timer: nil,
      last_short_at: nil,
      long_ms: Keyword.get(opts, :long_ms, @long_ms),
      min_press_ms: Keyword.get(opts, :min_press_ms, @min_press_ms),
      short_cooldown_ms: Keyword.get(opts, :short_cooldown_ms, @short_cooldown_ms)
    }
  end

  def line(state, "ready down", now), do: press_down(state, now)
  def line(state, "down", now), do: press_down(state, now)

  def line(state, "up", now) do
    case state.down_at do
      nil -> {state, []}
      down_at -> release(state, now, now - down_at)
    end
  end

  def line(state, _, _now), do: {state, []}

  def timeout(%{timer: ref} = state, ref) when is_reference(ref) do
    {%{state | timer: :fired}, [{:notify, :long}]}
  end

  def timeout(state, _ref), do: {state, []}

  defp press_down(%{down_at: nil} = state, now) do
    ref = make_ref()
    {%{state | down_at: now, timer: ref}, [{:schedule_long, ref, state.long_ms}]}
  end

  defp press_down(state, _now), do: {state, []}

  defp release(state, now, duration) do
    long_already_notified = state.timer == :fired
    long_press = long_already_notified or duration >= state.long_ms

    cooldown_elapsed =
      is_nil(state.last_short_at) or now - state.last_short_at >= state.short_cooldown_ms

    notify =
      cond do
        long_press and not long_already_notified -> [{:notify, :long}]
        long_press -> []
        duration < state.min_press_ms -> []
        not cooldown_elapsed -> []
        true -> [{:notify, :short}]
      end

    last_short_at = if notify == [{:notify, :short}], do: now, else: state.last_short_at
    {%{state | down_at: nil, timer: nil, last_short_at: last_short_at}, notify}
  end
end

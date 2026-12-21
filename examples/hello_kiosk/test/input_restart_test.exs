defmodule HelloKioskBrain.InputRestartTest do
  use ExUnit.Case, async: false
  alias HelloKioskBrain.{Input, Kiosk, Standby}

  test "subscription recovers after supervised Input replacement" do
    supervisor =
      start_supervised!(%{
        id: :input_test_supervisor,
        start: {Supervisor, :start_link, [[{Input, hardware: false}], [strategy: :one_for_one]]},
        type: :supervisor
      })

    old_pid = Process.whereis(Input)

    state = %{
      input_monitor: nil,
      startup_input_ready: false,
      pswitch_ready: false,
      startup_display_pending: true,
      standby_enabled: false,
      standby: Standby.new(0),
      screen: :menu,
      swallow_touch: true,
      devmem: nil
    }

    state = Kiosk.ensure_input_subscription(state)
    ref = state.input_monitor
    assert is_reference(ref)
    assert Kiosk.ensure_input_subscription(state) == state
    state = receive_snapshot(state)
    send(old_pid, :startup_input_timeout)
    assert_receive :startup_input_ready
    assert {:noreply, state} = Kiosk.handle_info(:startup_input_ready, state)
    assert state.startup_input_ready
    refute state.pswitch_ready
    refute state.startup_display_pending

    assert :ok = Supervisor.terminate_child(supervisor, Input)
    assert_receive {:DOWN, ^ref, :process, ^old_pid, reason}
    assert {:noreply, state} = Kiosk.handle_info({:DOWN, ref, :process, old_pid, reason}, state)
    refute state.startup_input_ready
    refute state.swallow_touch
    assert state.input_monitor == nil
    assert state.standby.lid == :unknown
    assert state.standby.tablet == :unknown
    assert Kiosk.ensure_input_subscription(state) == state
    assert {:noreply, ^state} = Kiosk.handle_info({:key, 42, :down}, state)
    assert {:noreply, ^state} = Kiosk.handle_info({:touch, 10, 10}, state)
    assert {:noreply, ^state} = Kiosk.handle_info({:pen, :down, 10, 10}, state)

    assert {:ok, new_pid} = Supervisor.restart_child(supervisor, Input)
    assert new_pid != old_pid
    state = Kiosk.ensure_input_subscription(state)
    assert state.input_monitor != ref
    state = receive_snapshot(state)
    refute state.startup_input_ready
    send(new_pid, :startup_input_timeout)
    assert_receive :startup_input_ready
    assert {:noreply, state} = Kiosk.handle_info(:startup_input_ready, state)
    assert state.startup_input_ready
    refute state.pswitch_ready
    refute state.startup_display_pending

    send(new_pid, {:ev, :key, 1, 42, 1})
    assert_receive {:key, 42, :down}
  end

  defp receive_snapshot(state) do
    assert_receive {:display_switch, {:lid, :unknown}} = lid
    assert_receive {:display_switch, {:tablet, :unknown}} = tablet
    assert {:noreply, state} = Kiosk.handle_info(lid, state)
    assert {:noreply, state} = Kiosk.handle_info(tablet, state)
    state
  end
end

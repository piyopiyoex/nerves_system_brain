defmodule HelloKioskBrain.InputRecoveryTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.Input

  test "startup waits for both switch states or the timeout" do
    refute Input.startup_ready?(%{})
    refute Input.startup_ready?(%{0 => {:lid, :open}})
    assert Input.startup_ready?(%{0 => {:lid, :closed}, 1 => {:tablet, true}})

    state = %{startup_pending: true, switches: %{}, switch_present: false, posture: :unknown}
    assert {:noreply, ^state} = Input.handle_info({:ev, :key, 1, 42, 1}, state)
    assert {:noreply, ^state} = Input.handle_info({:ev, :touch, 1, 330, 1}, state)

    assert {:noreply, %{startup_pending: false, posture: :open}} =
             Input.handle_info(:startup_input_timeout, state)
  end

  test "closed lid and tablet snapshot remains blocked until normal mode is confirmed" do
    alias HelloKioskBrain.Standby

    sources = Input.replace_source(%{}, :reader, [{0, 1}, {1, 1}])
    switches = Input.aggregate_switches(sources)
    assert Input.startup_ready?(switches)

    standby =
      Enum.reduce(Map.values(switches), Standby.new(0), fn event, state ->
        Standby.event(state, event, 1)
      end)

    assert standby.mode == :standby
    assert Standby.keyboard_blocked?(standby)
    assert Standby.event(standby, :activity, 2) == standby

    standby = Standby.event(standby, {:lid, :open}, 3)
    assert standby.mode == :active
    assert Standby.keyboard_blocked?(standby)
    refute Standby.keyboard_blocked?(Standby.event(standby, {:tablet, false}, 4))
  end

  test "orphan release and repeat do not generate actions after reset" do
    empty = MapSet.new()
    assert {^empty, nil} = Input.key_transition(empty, 42, 0)
    assert {^empty, nil} = Input.key_transition(empty, 42, 2)
    assert {held, :down} = Input.key_transition(empty, 42, 1)
    assert {^held, nil} = Input.key_transition(held, 42, 1)
    assert {^held, :repeat} = Input.key_transition(held, 42, 2)
    assert {^empty, :up} = Input.key_transition(held, 42, 0)
  end

  test "successful switch snapshot replaces stale capabilities without clearing other sources" do
    sources = %{{:a, 0} => 1, {:a, 1} => 1, {:b, 0} => 0}
    assert Input.replace_source(sources, :a, [{1, 0}]) == %{{:a, 1} => 0, {:b, 0} => 0}
    assert Input.replace_source(sources, :a, []) == %{{:b, 0} => 0}
  end

  test "switch snapshot rejects malformed or duplicate records" do
    assert Input.parse_switch_snapshot("") == {:ok, []}
    assert Input.parse_switch_snapshot("0 1\n1 0\n") == {:ok, [{1, 0}, {0, 1}]}
    assert Input.parse_switch_snapshot("0 1\nerror\n") == :error
    assert Input.parse_switch_snapshot("0 1\n0 0\n") == :error
    assert Input.parse_switch_snapshot("1 2\n") == :error
  end

  test "sensor loss reports unknown lid only when the last source disappears" do
    previous = %{0 => {:lid, :closed}, 1 => {:tablet, true}}
    assert Input.lost_switch_events(previous, previous) == []
    assert Input.lost_switch_events(previous, %{0 => {:lid, :open}}) == [{:tablet, :unknown}]
    assert Input.lost_switch_events(previous, %{}) == [{:lid, :unknown}, {:tablet, :unknown}]
    assert Input.lost_switch_events(%{}, %{}) == []
  end
end

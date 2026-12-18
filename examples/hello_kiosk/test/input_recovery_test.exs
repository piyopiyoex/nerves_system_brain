defmodule HelloKioskBrain.InputRecoveryTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.Input

  test "orphan release and repeat do not generate actions after reset" do
    empty = MapSet.new()
    assert {^empty, nil} = Input.key_transition(empty, 42, 0)
    assert {^empty, nil} = Input.key_transition(empty, 42, 2)
    assert {held, :down} = Input.key_transition(empty, 42, 1)
    assert {^held, nil} = Input.key_transition(held, 42, 1)
    assert {^held, :repeat} = Input.key_transition(held, 42, 2)
    assert {^empty, :up} = Input.key_transition(held, 42, 0)
  end
end

defmodule HelloKioskBrain.PowerStateTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.PowerState

  test "classifies battery, charging circuit, full threshold, and external supply" do
    charger = %{charging: false, start_mv: 4_100}

    assert PowerState.classify(%{on_5v: false, mv: 3_800}, charger) == :battery

    assert PowerState.classify(%{on_5v: true, mv: 3_900}, %{charger | charging: true}) ==
             :charging

    assert PowerState.classify(%{on_5v: true, mv: 4_101}, charger) == :full
    assert PowerState.classify(%{on_5v: true, mv: 4_100}, charger) == :supply
    assert PowerState.classify(%{on_5v: true, mv: 4_200}, %{charging: nil}) == :unknown
  end

  test "full and charging labels distinguish a threshold from measured current" do
    assert PowerState.label(:charging) == "充電回路ON(実電流は未測定)"
    assert PowerState.label(:full) == "満充電判定(5Vあり・充電停止・電圧しきい値)"
  end

  test "low estimated battery thresholds are recorded once as they are crossed" do
    assert PowerState.crossed_low_threshold(100, 19) == [20]
    assert PowerState.crossed_low_threshold(19, 9) == [10]
    assert PowerState.crossed_low_threshold(100, 8) == [20, 10]
    assert PowerState.crossed_low_threshold(20, 20) == []
    assert PowerState.crossed_low_threshold(nil, 10) == []
  end
end

defmodule HelloKioskBrain.ChargerPolicyTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.ChargerPolicy

  test "current request is bounded and the CE special code is avoided" do
    assert ChargerPolicy.current_code(10) == 4
    assert ChargerPolicy.current_code(80) == 8
    assert ChargerPolicy.current_code(240) == 25
    assert ChargerPolicy.current_code(900) == 30
  end

  test "starts only with the control enabled, 5V present, and low battery voltage" do
    sample = %{mv: 4_100, on_5v: true}
    assert ChargerPolicy.action(false, false, sample, 8) == :idle
    assert ChargerPolicy.action(true, false, %{sample | on_5v: false}, 8) == :idle
    assert ChargerPolicy.action(true, false, sample, 8) == :start
    assert ChargerPolicy.action(true, nil, sample, 8) == :idle
    assert ChargerPolicy.action(true, false, %{sample | mv: 4_101}, 8) == :idle
  end

  test "stops on missing 5V and applies current-dependent voltage margin" do
    assert ChargerPolicy.action(true, true, %{mv: 3_900, on_5v: false}, 8) == {:stop, :no_5v}
    assert ChargerPolicy.ir_margin_mv(8) == 102

    assert ChargerPolicy.action(true, true, %{mv: 4_303, on_5v: true}, 8) ==
             {:stop, :voltage_limit}
  end

  test "uses a rest-voltage sample for full and absolute voltage decisions" do
    assert ChargerPolicy.action(true, true, %{mv: 4_100, on_5v: true}, 8) == :measure_rest
    assert ChargerPolicy.after_rest(4_150) == {:stop, :full}
    assert ChargerPolicy.after_rest(4_200) == {:stop, :voltage_limit}
    assert ChargerPolicy.after_rest(4_149) == :resume
    assert ChargerPolicy.after_rest(nil) == {:stop, :measurement_failed}
  end

  test "register sequences set the current before clearing the stop bit" do
    assert ChargerPolicy.start_writes(8) == [
             {:clear, 0xF00},
             {:set, 0x400},
             {:clear, 0x3F},
             {:set, 8},
             {:clear, 0x10000}
           ]

    assert ChargerPolicy.stop_writes() == [{:clear, 0xF00}, {:clear, 0x3F}, {:set, 0x10000}]
  end
end

defmodule HelloKioskBrain.ChargerTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.Charger

  test "default-disabled build exposes read-only status and rejects enabling without a write" do
    {:ok, writes} = Agent.start_link(fn -> [] end)

    io = %{
      read: fn _addr -> {:ok, 0x10000} end,
      write: fn addr, value -> Agent.update(writes, &[{addr, value} | &1]) end
    }

    {:ok, server} =
      Charger.start_link(
        name: nil,
        io: io,
        hardware_control_enabled: false,
        enabled: false,
        current_code: 8
      )

    assert %{enabled: false, hardware_control_enabled: false, charging: false, ma: 80} =
             Charger.status(server)

    assert {:error, :disabled_in_build} = Charger.set_enabled(true, server)
    assert Agent.get(writes, & &1) == []
  end
end

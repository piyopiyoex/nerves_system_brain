defmodule HelloKioskBrain.ChargerPolicyTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.ChargerPolicy

  test "current request uses the i.MX28 weighted bit field" do
    assert ChargerPolicy.current_code(50) == 0x04
    assert ChargerPolicy.current_code(80) == 0x07
    assert ChargerPolicy.current_code(120) == 0x0A
    assert ChargerPolicy.current_code(150) == 0x0C
    assert ChargerPolicy.current_code(200) == 0x10
    assert ChargerPolicy.current_code(10) == 0x04
    assert ChargerPolicy.current_code(240) == 0x10
    assert ChargerPolicy.current_code(250) == 0x10
    assert ChargerPolicy.current_code(900) == 0x10

    assert ChargerPolicy.current_ma(0x04) == 50
    assert ChargerPolicy.current_ma(0x07) == 80
    assert ChargerPolicy.current_ma(0x0A) == 120
    assert ChargerPolicy.current_ma(0x0C) == 150
    assert ChargerPolicy.current_ma(0x10) == 200
    assert ChargerPolicy.current_ma(0x18) == 300
    assert ChargerPolicy.current_ma(0x3F) == 780
    assert ChargerPolicy.stop_current_ma(0x04) == 50
  end

  test "SoC temperature guard stops at 75 C and resumes below 65 C" do
    assert ChargerPolicy.temperature_action(false, 74.9) == {:continue, false}
    assert ChargerPolicy.temperature_action(false, 75) == {:stop, :temperature_high, true}
    assert ChargerPolicy.temperature_action(true, 70) == {:stop, :temperature_high, true}
    assert ChargerPolicy.temperature_action(true, 65) == {:stop, :temperature_high, true}
    assert ChargerPolicy.temperature_action(true, 64.9) == {:continue, false}

    assert ChargerPolicy.temperature_action(false, nil) ==
             {:stop, :temperature_unavailable, false}

    assert ChargerPolicy.temperature_action(true, nil) == {:stop, :temperature_unavailable, true}
  end

  test "starts only with the control enabled, 5V present, and low battery voltage" do
    sample = %{mv: 4_100, on_5v: true}
    assert ChargerPolicy.action(false, false, sample, 0x07) == :idle
    assert ChargerPolicy.action(true, false, %{sample | on_5v: false}, 0x07) == :idle
    assert ChargerPolicy.action(true, false, sample, 0x07) == :start
    assert ChargerPolicy.action(true, nil, sample, 0x07) == {:stop, :charge_state_unavailable}
    assert ChargerPolicy.action(true, false, %{sample | mv: 4_101}, 0x07) == :idle
  end

  test "stops on missing 5V and applies current-dependent voltage margin" do
    assert ChargerPolicy.action(true, true, %{mv: 3_900, on_5v: false}, 0x07) == {:stop, :no_5v}
    assert ChargerPolicy.ir_margin_mv(0x07) == 102

    assert ChargerPolicy.action(true, true, %{mv: 4_303, on_5v: true}, 0x07) ==
             {:stop, :voltage_limit}
  end

  test "uses a rest-voltage sample for full and absolute voltage decisions" do
    assert ChargerPolicy.action(true, true, %{mv: 4_100, on_5v: true}, 0x07) == :measure_rest
    assert ChargerPolicy.after_rest(4_150) == {:stop, :full}
    assert ChargerPolicy.after_rest(4_200) == {:stop, :voltage_limit}
    assert ChargerPolicy.after_rest(4_149) == :resume
    assert ChargerPolicy.after_rest(nil) == {:stop, :measurement_failed}
  end

  test "register sequences set the current before clearing the stop bit" do
    assert ChargerPolicy.start_writes(0x07) == [
             {:clear, 0xF00},
             {:set, 0x400},
             {:clear, 0x3F},
             {:set, 0x07},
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
        current_code: 0x07
      )

    assert %{
             enabled: false,
             hardware_control_enabled: false,
             charging: false,
             charge_register_enabled: false,
             actual_charge_current_ma: :not_measured,
             ma: 80
           } = Charger.status(server)

    assert {:error, :disabled_in_build} = Charger.set_enabled(true, server)
    assert Agent.get(writes, & &1) == []
  end

  test "disabling charge control attempts stop even when the charge register cannot be read" do
    {:ok, writes} = Agent.start_link(fn -> [] end)

    io = %{
      read: fn _addr -> :error end,
      write: fn address, value ->
        Agent.update(writes, &[{address, value} | &1])
        :ok
      end
    }

    {:ok, server} =
      Charger.start_link(
        name: nil,
        io: io,
        hardware_control_enabled: true,
        enabled: true,
        current_code: 0x07
      )

    assert Charger.status(server).charging == nil
    assert Charger.set_enabled(false, server) == :ok

    assert Agent.get(writes, &Enum.reverse/1) == [
             {0x80044038, 0xF00},
             {0x80044038, 0x3F},
             {0x80044034, 0x10000}
           ]
  end

  test "power diagnostics read PMU registers without writing or claiming measured charge current" do
    {:ok, writes} = Agent.start_link(fn -> [] end)

    register_values = %{
      0x80044030 => 0x10000,
      0x80044010 => 0x0403F113,
      0x80044080 => 0x10C00000,
      0x80044120 => 0x80,
      0x800440C0 => 0x20078A2E
    }

    io = %{
      read: fn address -> {:ok, Map.fetch!(register_values, address)} end,
      write: fn address, value -> Agent.update(writes, &[{address, value} | &1]) end
    }

    {:ok, server} =
      Charger.start_link(
        name: nil,
        io: io,
        hardware_control_enabled: false,
        enabled: false,
        current_code: 0x07
      )

    diagnostics = Charger.diagnostics(server)

    assert diagnostics.five_v_present_now == nil

    assert diagnostics.registers == %{
             charge: 0x10000,
             v5ctrl: 0x0403F113,
             dcdc4p2: 0x10C00000,
             thermal: 0x80,
             status: 0x20078A2E
           }

    assert diagnostics.decoded.charger == %{
             raw: 0x10000,
             register_enabled: false,
             powered_down: true,
             current_request_code: 0,
             current_request_ma: 0,
             stop_current_code: 0,
             stop_current_threshold_ma: 0
           }

    assert diagnostics.decoded.power_status.chrgsts_raw_bit
    refute diagnostics.decoded.power_status.dcdc_4p2_brownout
    assert diagnostics.decoded.power_path.regulator_enabled
    assert diagnostics.decoded.power_path.dcdc_uses_4p2
    assert diagnostics.decoded.power_path.configured_target_mv == 4_200

    assert diagnostics.decoded.soc_thermal_overload == %{
             raw: 0x80,
             enabled: false,
             powered_down: true,
             configured_threshold_code: 0,
             configured_threshold_c: 115
           }

    assert diagnostics.decoded.actual_charge_current_ma == :not_measured
    assert diagnostics.decoded.actual_4p2_voltage_mv == :not_measured
    assert Agent.get(writes, & &1) == []
  end
end

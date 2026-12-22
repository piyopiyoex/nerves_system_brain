defmodule HelloKioskBrain.EnduranceHarnessTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.EnduranceTest, as: Endurance

  test "validates a bounded run configuration" do
    assert {:ok, %{interval_s: 14_400, show_s: 60, max_cycles: 30}} =
             Endurance.validate_config("sh6-endurance_1", [])

    assert {:ok, %{max_cycles: 2, start_mv: 0}} =
             Endurance.validate_config("short-run", max_cycles: 2, start_mv: 0)

    assert {:error, :run_id} = Endurance.validate_config("../unsafe", [])
    assert {:error, :options} = Endurance.validate_config("run", max_cycle: 2)
    assert {:error, :interval_s} = Endurance.validate_config("run", interval_s: 29)
    assert {:error, :show_s} = Endurance.validate_config("run", show_s: 4)
    assert {:error, :min_mv} = Endurance.validate_config("run", min_mv: 3_200)
    assert {:error, :threshold_order} = Endurance.validate_config("run", start_mv: 3_400)
    assert {:error, :max_cycles} = Endurance.validate_config("run", max_cycles: 31)
  end

  test "requires battery-only power and applies separate start and continue thresholds" do
    config = %{start_mv: 4_100, min_mv: 3_500}

    assert :ok = Endurance.battery_gate(%{on_5v: false, mv: 4_100}, :start, config)

    assert {:error, :start_voltage} =
             Endurance.battery_gate(%{on_5v: false, mv: 4_099}, :start, config)

    assert {:error, :on_5v} = Endurance.battery_gate(%{on_5v: true, mv: 4_200}, :start, config)
    assert :ok = Endurance.battery_gate(%{on_5v: false, mv: 3_500}, :continue, config)

    assert {:error, :low_battery} =
             Endurance.battery_gate(%{on_5v: false, mv: 3_499}, :continue, config)

    assert {:error, :battery_unknown} =
             Endurance.battery_gate(%{on_5v: nil, mv: 4_200}, :continue, config)
  end

  test "persists a checksum-protected bounded run record" do
    record = %{
      status: "running",
      phase: "sleeping",
      run_id: "sh6-test",
      cycles: 2,
      max_cycles: 5,
      interval_s: 180,
      show_s: 30,
      min_mv: 3_500,
      start_mv: 4_100,
      total_off_s: 360,
      stop_requested: false
    }

    encoded = Endurance.encode_record(record)
    assert {:ok, ^record} = Endurance.decode_record(encoded)
    assert {:error, :corrupt_record} = Endurance.decode_record(encoded <> "corrupt")
  end
end

defmodule HelloKioskBrain.KioskEnduranceIntegrationTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.Kiosk

  test "endurance actions require the display and input to be ready" do
    ready = %{
      standby_enabled: true,
      startup_input_ready: true,
      standby: %{lid: :open, mode: :active}
    }

    refute Kiosk.endurance_display_ready?(%{ready | standby_enabled: false})
    refute Kiosk.endurance_display_ready?(%{ready | startup_input_ready: false})
    refute Kiosk.endurance_display_ready?(%{ready | standby: %{ready.standby | lid: :closed}})
    refute Kiosk.endurance_display_ready?(%{ready | standby: %{ready.standby | lid: :unknown}})
    assert Kiosk.endurance_display_ready?(ready)

    assert :ok = Kiosk.endurance_sleep_ready?(ready, 180)

    assert {:error, :already_standby} =
             Kiosk.endurance_sleep_ready?(
               %{ready | standby: %{ready.standby | mode: :standby}},
               180
             )

    assert {:error, :wake_after_s} = Kiosk.endurance_sleep_ready?(ready, 0)
  end
end

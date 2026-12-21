defmodule HelloKioskBrain.TouchWatchTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.TouchWatch

  test "normal touch detection states do not trigger recovery" do
    assert TouchWatch.candidate_channels(0x00000000) == :normal
    assert TouchWatch.candidate_channels(0x01400000) == :normal
    assert TouchWatch.candidate_channels(0x01800000) == :normal
    assert TouchWatch.candidate_channels(0x01C00000) == :normal
  end

  test "channel IRQ enable bits are returned only while touch detect IRQ is disabled" do
    assert TouchWatch.candidate_channels(0x00400000) == {:stuck_candidate, 0x40}
    assert TouchWatch.candidate_channels(0x00C00000) == {:stuck_candidate, 0xC0}
    assert TouchWatch.candidate_channels(0x01C00000) == :normal
    assert TouchWatch.candidate_channels(0x01000000) == :normal
  end

  test "requires two identical suspicious observations before requesting a kick" do
    counts = [{"mxs-lradc-touchscreen", 2}, {"mxs-lradc-channel6", 3}, {"mxs-lradc-channel7", 4}]
    ctrl1 = 0x00C00000

    assert {:suspected, first} = TouchWatch.observe(nil, ctrl1, counts)
    assert {:kick, 0xC0, ^first} = TouchWatch.observe(first, ctrl1, counts)
  end

  test "a changed IRQ count or register state clears the earlier suspicion" do
    counts = [{"mxs-lradc-touchscreen", 2}, {"mxs-lradc-channel6", 3}, {"mxs-lradc-channel7", 4}]
    ctrl1 = 0x00C00000
    assert {:suspected, first} = TouchWatch.observe(nil, ctrl1, counts)

    changed_counts = List.update_at(counts, 1, fn {name, count} -> {name, count + 1} end)
    assert {:suspected, second} = TouchWatch.observe(first, ctrl1, changed_counts)
    assert second != first
    assert {:normal, nil} = TouchWatch.observe(second, 0x01C00000, changed_counts)
  end

  test "parses all LRADC interrupt counters across CPU columns" do
    interrupts = """
      34: 2 3 GIC-0 41 Edge mxs-lradc-touchscreen
      35: 5 7 GIC-0 42 Edge mxs-lradc-channel6
      36: 11 13 GIC-0 43 Edge mxs-lradc-channel7
      37: 99 99 GIC-0 44 Edge unrelated
    """

    assert TouchWatch.parse_irq_counts(interrupts) ==
             {:ok,
              [
                {"mxs-lradc-touchscreen", 5},
                {"mxs-lradc-channel6", 12},
                {"mxs-lradc-channel7", 24}
              ]}
  end

  test "requires all three interrupt lines and valid CPU counters" do
    assert :error == TouchWatch.parse_irq_counts("1: 0 GIC-0 1 Edge mxs-lradc-touchscreen\n")

    malformed = """
      34: 2 GIC-0 41 Edge mxs-lradc-touchscreen
      35: bad GIC-0 42 Edge mxs-lradc-channel6
      36: 3 GIC-0 43 Edge mxs-lradc-channel7
    """

    assert :error == TouchWatch.parse_irq_counts(malformed)
  end

  test "reports a disabled status without touching hardware" do
    name = String.to_atom("touch_watch_test_#{System.unique_integer([:positive])}")
    {:ok, pid} = TouchWatch.start_link(name: name, hardware: false)
    on_exit(fn -> if Process.alive?(pid), do: GenServer.stop(pid) end)

    assert %{enabled: false, mode: :disabled, kicks: 0, checks: 0, last_error: nil} =
             TouchWatch.status(name)
  end
end

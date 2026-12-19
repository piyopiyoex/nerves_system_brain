defmodule HelloKioskBrain.StandbyTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.Standby

  test "monotonic idle thresholds and wake" do
    s = Standby.new(-100, dim_ms: 10, off_ms: 20)
    assert Standby.event(s, :tick, -91).mode == :active
    assert Standby.event(s, :tick, -90).mode == :dimmed
    s = Standby.event(s, :tick, -80)
    assert s.mode == :standby
    assert Standby.event(s, :activity, 0).mode == :active
  end

  test "closed lid blocks wake until opened" do
    s = Standby.new(0) |> Standby.event({:lid, :closed}, 1)
    assert Standby.keyboard_blocked?(s)
    assert Standby.event(s, :activity, 2) == s
    assert Standby.event(s, :tick, 3) == s
    s = Standby.event(s, {:lid, :open}, 4)
    assert s.mode == :active
    assert s.last == 4
    refute Standby.keyboard_blocked?(s)
  end

  test "unknown tablet state permits keyboard fallback until a sensor confirms tablet mode" do
    s = Standby.new(0)
    assert s.tablet == :unknown
    refute Standby.keyboard_blocked?(s)
    s = Standby.event(s, {:tablet, true}, 1)
    assert Standby.keyboard_blocked?(s)
    s = Standby.event(s, {:tablet, :unknown}, 2)
    assert s.tablet == :unknown
    refute Standby.keyboard_blocked?(s)
    s = Standby.event(s, {:tablet, false}, 3)
    assert s.tablet == false
    refute Standby.keyboard_blocked?(s)
    assert s.last == 0
  end

  test "tablet mode and switch decoding" do
    s = Standby.new(0) |> Standby.event(Standby.switch(1, 1), 1)
    assert s.tablet
    refute Standby.event(s, Standby.switch(1, 0), 2).tablet
    assert Standby.switch(0, 1) == {:lid, :closed}
    assert Standby.switch(0, 0) == {:lid, :open}
    assert Standby.switch(2, 1) == nil
    assert Standby.switch(0, 2) == nil
  end

  test "closed lid retries a failed display transition on tick" do
    s = %{Standby.new(0) | lid: :closed, mode: :active}
    assert Standby.event(s, :tick, 1).mode == :standby
  end

  test "duplicate open notification does not reset idle timer" do
    s = Standby.new(0) |> Standby.event({:lid, :open}, 1)
    assert Standby.event(s, {:lid, :open}, 5).last == 0
  end

  test "losing a closed lid sensor does not wake the display" do
    s = Standby.new(0) |> Standby.event({:lid, :closed}, 1)
    s = Standby.event(s, {:lid, :unknown}, 2)
    assert s.lid == :unknown
    assert s.mode == :standby
    assert Standby.event(s, :tick, 3) == s
    assert Standby.event(s, :activity, 4).mode == :active
    assert Standby.event(s, {:lid, :open}, 4).mode == :active
    assert Standby.event(s, {:lid, :closed}, 4).lid == :closed
  end

  test "losing an open lid sensor preserves normal idle timing" do
    s = Standby.new(0, dim_ms: 10, off_ms: 20)
    s = Standby.event(s, {:lid, :open}, 1)
    s = Standby.event(s, {:lid, :unknown}, 2)
    assert s.last == 0
    assert Standby.event(s, :tick, 10).mode == :dimmed
    assert Standby.event(s, :tick, 20).mode == :standby
  end
end

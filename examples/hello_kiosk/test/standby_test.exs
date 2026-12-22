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

  test "dim can be disabled while automatic idle standby remains active" do
    s = Standby.new(0, dim_ms: 0, off_ms: 20)

    assert Standby.event(s, :tick, 9).mode == :active
    assert Standby.event(s, :tick, 19).mode == :active
    assert Standby.event(s, :tick, 20).mode == :standby
  end

  test "closed-lid standby can be disabled without disabling lid state tracking" do
    s = Standby.new(0, dim_ms: 10, off_ms: 20, lid_standby: false)
    s = Standby.event(s, {:lid, :closed}, 1)

    assert s.lid == :closed
    assert s.mode == :active
    assert Standby.keyboard_blocked?(s)
    assert Standby.event(s, :tick, 9).mode == :active
    assert Standby.event(s, :tick, 10).mode == :dimmed
    assert Standby.event(s, :tick, 20).mode == :standby
  end

  test "re-enabling closed-lid standby immediately turns the display off" do
    s = Standby.new(0, lid_standby: false) |> Standby.event({:lid, :closed}, 1)
    s = Standby.configure(s, lid_standby: true)

    assert s.mode == :standby
    assert s.lid_standby
  end

  test "touch and pen wake behavior follows the standby touch setting" do
    standby = Standby.event(Standby.new(0), :power_button, 1)
    dimmed = %{standby | mode: :dimmed}

    refute Standby.activity_wakes?(standby, :touch, false)
    assert Standby.activity_wakes?(standby, :touch, true)
    assert Standby.activity_wakes?(standby, :key, false)
    refute Standby.activity_wakes?(standby, :pen, true)
    assert Standby.activity_wakes?(dimmed, :touch, false)
  end

  test "activity event records its input kind while retaining wake behavior" do
    standby = Standby.event(Standby.new(0), :power_button, 1)
    awake = Standby.event(standby, {:activity, :touch}, 2)

    assert awake.mode == :active
    assert awake.last == 2
  end

  test "dimming and standby choices restore from the shared settings file" do
    assert HelloKioskBrain.Mixer.parse_settings("%{bl_dim: 30, stb_lid: 0, stb_touch: 1}") == %{
             bl_dim: 30,
             stb_lid: 0,
             stb_touch: 1
           }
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

  test "short power press toggles standby unless the lid is closed" do
    active = Standby.new(0)
    standby = Standby.event(active, :power_button, 10)
    assert standby.mode == :standby
    assert Standby.event(standby, :tick, 11).mode == :standby
    assert Standby.event(standby, :power_button, 20).mode == :active

    closed = Standby.event(standby, {:lid, :closed}, 30)
    assert Standby.event(closed, :power_button, 40) == closed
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

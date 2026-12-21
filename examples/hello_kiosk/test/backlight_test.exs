defmodule HelloKioskBrain.BacklightTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.Backlight

  test "accepts both legacy and current hardware brightness ranges" do
    assert Backlight.parse_max(5) == {:ok, 5}
    assert Backlight.parse_max(7) == {:ok, 7}
    assert Backlight.parse_max(0) == :error
    assert Backlight.parse_max(-1) == :error
    assert Backlight.parse_max(:error) == :error
  end

  test "preserves saved brightness and clamps to hardware limits" do
    assert Backlight.clamp(5, 7) == 5
    assert Backlight.clamp(7, 5) == 5
    assert Backlight.clamp(0, 7) == 1
    assert Backlight.clamp(nil, 7) == 7
  end

  test "drives GPIO3_4 low before changing it to GPIO" do
    assert Backlight.pad34_off_operations() == [
             {0x80018738, 0x10},
             {0x80018B34, 0x10},
             {0x80018164, 0x300}
           ]
  end

  test "restores PWM0 mux without passing through AUART1_RX" do
    assert Backlight.pad34_restore_operations(%{mux: 2, doe: 1, dout: 1}) == [
             {0x80018168, 0x100},
             {0x80018734, 0x10},
             {0x80018B34, 0x10}
           ]
  end

  test "restores a low or input GPIO state when those were captured" do
    assert Backlight.pad34_restore_operations(%{mux: 3, doe: 0, dout: 0}) == [
             {0x80018738, 0x10},
             {0x80018B38, 0x10}
           ]
  end
end

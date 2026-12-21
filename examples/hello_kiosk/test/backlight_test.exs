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
end

defmodule HelloKioskBrain.StrTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.Str

  test "STR requires an available module and a confirmed battery-only power state" do
    assert Str.allowed?(true, false)

    refute Str.allowed?(false, false)
    refute Str.allowed?(true, true)
    refute Str.allowed?(true, nil)
    refute Str.allowed?(nil, false)
  end
end

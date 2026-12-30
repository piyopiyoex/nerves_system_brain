defmodule HelloKioskBrain.BootTraceTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.BootTrace

  @moduletag :tmp_dir

  test "世代切り替えの前後で起動途中と旧形式の記録を保持する", %{tmp_dir: dir} do
    path = Path.join(dir, "boot.log")
    assert BootTrace.history(path) == []
    old = "26 application start boot_id=old powerup=0x20 previous_exit=restart"
    request = "31 kiosk launcher start requested"

    current =
      "27 application start boot_id=new powerup=0x20 slot=b uuid=id validation=unvalidated previous_exit=unknown"

    File.write!(path <> ".previous", "20 kiosk launcher start requested\n#{old}\n")
    File.write!(path, "#{request}\n34 reboot\n#{current}\n")
    assert BootTrace.history(path) == [old, request, current]
  end

  test "時刻を使わず最後の 5 回を選ぶ", %{tmp_dir: dir} do
    path = Path.join(dir, "boot.log")
    lines = for i <- 1..7, do: "30 application start boot_id=#{i}"
    File.write!(path, Enum.join(lines, "\n"))
    assert BootTrace.history(path) == Enum.drop(lines, 2)
  end
end

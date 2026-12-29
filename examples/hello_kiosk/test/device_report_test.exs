defmodule HelloKioskBrain.DeviceReportTest do
  use ExUnit.Case
  alias HelloKioskBrain.{DeviceReport, Input, TouchWatch}

  @tag :tmp_dir
  test "短い機体名だけ読み取る", %{tmp_dir: dir} do
    path = Path.join(dir, "name")
    assert DeviceReport.unit_name(path) == "未設定"

    for bad <- ["", <<255>>, "a\nb", String.duplicate("x", 65), "https://example.org"] do
      File.write!(path, bad)
      assert DeviceReport.unit_name(path) == "未設定"
    end

    File.write!(path, " 書斎-01\n")
    assert DeviceReport.unit_name(path) == "書斎-01"
  end

  test "監視停止中も取得でき、稼働時は復旧回数を含める" do
    assert %{touch: %{mode: :unavailable}, posture: %{mode: :unavailable}} =
             DeviceReport.snapshot()

    start_supervised!({TouchWatch, hardware: false})
    start_supervised!({Input, hardware: false})
    report = DeviceReport.snapshot()
    assert report.posture.resync_count == 0
    assert report.touch.cleared == 0
    refute Map.has_key?(report.touch, :last_error)
  end
end

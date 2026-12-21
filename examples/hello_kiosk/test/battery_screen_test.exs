defmodule HelloKioskBrain.BatteryScreenTest do
  use ExUnit.Case, async: false

  alias HelloKioskBrain.{BatteryScreen, PowerLog}

  test "touch selects 24-hour, 12-hour, and 6-hour ranges" do
    bat = BatteryScreen.default()

    assert bat.range == 86_400
    assert {:ok, %{range: 43_200}} = BatteryScreen.touch(bat, 710, 59)
    assert {:ok, %{range: 21_600}} = BatteryScreen.touch(bat, 790, 59)
    assert {:ok, %{range: 86_400}} = BatteryScreen.touch(%{bat | range: 21_600}, 610, 59)
  end

  test "selected event marker is drawn as separated short dashes" do
    prefix = Path.join(System.tmp_dir!(), "battery-screen-#{System.unique_integer([:positive])}")
    min_epoch = System.os_time(:second) - 1

    {:ok, pid} =
      PowerLog.start_link(
        history_path: prefix <> "-history.csv",
        events_path: prefix <> "-events.csv",
        battery_log: prefix <> "-battery.log",
        min_epoch: min_epoch
      )

    on_exit(fn ->
      if Process.alive?(pid), do: GenServer.stop(pid)
      File.rm(prefix <> "-history.csv")
      File.rm(prefix <> "-events.csv")
      File.rm(prefix <> "-battery.log")
    end)

    PowerLog.event("5V", "給電を開始")
    assert [_event | _] = PowerLog.snapshot().events

    commands =
      BatteryScreen.render(%{BatteryScreen.default() | sel: 0}, %{
        mv: 3_800,
        percent: 50,
        on_5v: true
      })
      |> List.flatten()

    dashes =
      Enum.filter(commands, fn
        {:draw_line, x, y1, x, y2, _color} -> y2 > y1 and y2 - y1 <= 3
        _ -> false
      end)

    assert length(dashes) > 10
  end
end

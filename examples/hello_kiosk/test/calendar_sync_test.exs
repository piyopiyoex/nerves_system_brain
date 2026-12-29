defmodule HelloKioskBrain.CalendarSyncTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.{CalendarSync, LocalAgenda}
  @moduletag :tmp_dir
  @ics "BEGIN:VCALENDAR\nBEGIN:VEVENT\nDTSTART:20261229\nSUMMARY:同期\nEND:VEVENT\nEND:VCALENDAR\n"
  test "失敗時は同一接続先の予定だけを再利用する", %{tmp_dir: dir} do
    path = Path.join(dir, "calendar.url")
    File.write!(path, "https://example.invalid/private")
    assert :ok = CalendarSync.sync(dir, fn _ -> {:ok, @ics} end)
    {source, label} = CalendarSync.load(dir)
    assert label =~ "最終同期"
    assert LocalAgenda.day(source, ~D[2026-12-29]) == {[{"終日", "同期"}], 0}

    for value <- [:error, {:ok, "invalid"}, {:ok, String.duplicate("x", 131_073)}] do
      assert :failed = CalendarSync.sync(dir, fn _ -> value end)
      assert CalendarSync.load(dir) == {source, label}
    end

    File.write!(path, "https://example.invalid/other")
    assert CalendarSync.load(dir) == {{[], 0}, "未同期"}
    File.rm!(path)
    assert CalendarSync.load(dir) == {{[], 0}, "日本時間"}
  end

  test "通信中の接続先変更を検出し平文通信を拒否する", %{tmp_dir: dir} do
    path = Path.join(dir, "calendar.url")
    File.write!(path, "https://example.invalid/a")

    assert :failed =
             CalendarSync.sync(dir, fn _ ->
               File.write!(path, "http://example.invalid/b")
               {:ok, @ics}
             end)

    refute File.exists?(Path.join(dir, "calendar.cache"))
    assert :failed = CalendarSync.sync(dir, fn _ -> send(self(), :called) end)
    refute_received :called
  end
end

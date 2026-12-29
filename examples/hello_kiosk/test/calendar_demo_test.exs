defmodule HelloKioskBrain.CalendarDemoTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.CalendarDemo, as: Cal

  test "日本時間の境界と時刻未設定" do
    assert Cal.today(DateTime.to_unix(~U[2026-12-31 15:00:00Z])) == ~D[2027-01-01]
    s = Cal.init(~D[2026-12-31])
    assert Cal.refresh(s, ~D[2027-01-01]).date == ~D[2027-01-01]
    assert Cal.refresh(Cal.key(s, 105), ~D[2027-01-01]).date == ~D[2026-12-30]
    assert Cal.today(0) == nil
    assert is_list(Cal.full(Cal.init(nil)))
  end

  test "有効範囲にある端末日付でも NTP 未同期を知らせる" do
    assert Cal.hint(nil, :synced) =~ "未設定"
    assert Cal.hint(~D[2026-12-23], :unsynced) =~ "NTP 未同期"
    assert Cal.hint(~D[2026-12-23], :unknown) =~ "同期不明"
    assert Cal.hint(~D[2026-12-23], :synced) =~ "今日へ"
  end

  test "時計設定と予定のタッチ領域を分け、時刻の確認方法を表示する" do
    s = Cal.init(~D[2026-12-29])
    assert Cal.touch(s, 510, 30) == :clock
    assert Cal.touch(s, 768, 30) == {:agenda, s.date}
    assert Cal.hint(s.today, :host) =~ "PC"
    assert Cal.hint(s.today, :manual) =~ "手動"
    assert Cal.hint(nil, :host) =~ "未設定"
  end

  test "月末を丸め、月境界を日・週単位で移動する" do
    s = Cal.init(~D[2024-01-31])
    assert Cal.key(s, 109).date == ~D[2024-02-29]
    assert Cal.key(s, 106).date == ~D[2024-02-01]
    assert Cal.key(s, 108).date == ~D[2024-02-07]
    assert Cal.key(Cal.key(s, 104), 28) == s
    assert Cal.touch(s, 750, 430) == :exit
    assert Cal.touch(s, 20, 95) == s
  end

  test "日曜始まりから6週目まで全日付のセルをタップできる" do
    for month <- 1..12 do
      s = Cal.init(Date.new!(2024, month, 1))

      for day <- 1..Date.days_in_month(s.date) do
        d = Date.new!(2024, month, day)
        col = rem(Date.day_of_week(d), 7)
        row = div(day - 1 + 6 - col, 7)
        assert Cal.touch(s, 73 + 118 * col, 118 + 52 * row).date == d
      end
    end
  end

  @tag :tmp_dir
  test "選んだ日だけにメモを保存し、消去しても他の日には影響しない", %{tmp_dir: dir} do
    alias HelloKioskBrain.MemoDemo
    date = ~D[2024-02-29]
    s = Cal.init(date)
    assert Cal.key(s, 15) == {:memo, date}
    assert Cal.touch(s, 580, 440) == {:memo, date}

    for d <- [date, Date.add(date, -1), Date.add(date, 1)] do
      memo = MemoDemo.dated(d, dir)
      assert memo.strokes == []
      memo |> MemoDemo.pen(:down, 10, 20) |> MemoDemo.pen(:up, 10, 20)
    end

    assert Cal.marked_days(date, dir) == MapSet.new([28, 29])
    assert {:ok, _, _} = MemoDemo.touch(MemoDemo.dated(date, dir), 620, 440)
    assert Cal.marked_days(date, dir) == MapSet.new([28])
    assert length(MemoDemo.dated(Date.add(date, 1), dir).strokes) == 1
  end

  test "起動直後の時刻復元で選択済みの別の日を動かさない" do
    s = Cal.init(nil)
    today = ~D[2026-12-28]
    assert Cal.refresh(s, today).date == today
    selected = Cal.key(s, 106)
    assert Cal.refresh(selected, today).date == ~D[2024-01-02]
    assert Cal.refresh(selected, today).today == today

    assert HelloKioskBrain.BrainClock.local_time(DateTime.to_unix(~U[2026-12-27 15:00:00Z])) ==
             {{2026, 12, 28}, {0, 0, 0}}
  end
end

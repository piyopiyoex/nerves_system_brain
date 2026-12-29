defmodule HelloKioskBrain.LocalAgendaTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.LocalAgenda, as: Agenda

  defp parse(fields) do
    Agenda.parse(
      "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\n" <> fields <> "\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
    )
  end

  test "終日の終了日は含めず、折返しを戻す" do
    a = parse("DTSTART;VALUE=DATE:20240229\r\nDTEND;VALUE=DATE:20240302\r\nSUMMARY:日\r\n 本語")
    assert Agenda.day(a, ~D[2024-03-01]) == {[{"終日", "日本語"}], 0}
    assert Agenda.day(a, ~D[2024-03-02]) == {[], 0}
  end

  test "UTCから日本時間への変換と深夜をまたぐ予定" do
    a = parse("DTSTART:20241231T143000Z\nDTEND:20241231T160000Z\nSUMMARY:夜")
    assert Agenda.day(a, ~D[2024-12-31]) == {[{"23:30", "夜"}], 0}
    assert Agenda.day(a, ~D[2025-01-01]) == {[{"継続", "夜"}], 0}
    assert Agenda.day(a, ~D[2025-01-02]) == {[], 0}
  end

  test "週ごとの回数制限、例外日と範囲外" do
    a =
      parse(
        "DTSTART;TZID=Asia/Tokyo:20240101T090000\nRRULE:FREQ=WEEKLY;COUNT=3\nEXDATE:20240108T090000\nSUMMARY:朝"
      )

    assert Agenda.day(a, ~D[2024-01-15]) == {[{"09:00", "朝"}], 0}

    for date <- [~D[2023-12-31], ~D[2024-01-08], ~D[2024-01-22], ~D[2099-12-31]],
        do: assert(Agenda.day(a, date) == {[], 0})
  end

  test "月次は同じ日を使い、存在しない日は飛ばして回数を数える" do
    a =
      parse("DTSTART;TZID=Asia/Tokyo:20240131T090000\nRRULE:FREQ=MONTHLY;COUNT=4\nSUMMARY:月末")

    assert Agenda.day(a, ~D[2024-01-31]) == {[{"09:00", "月末"}], 0}
    assert Agenda.day(a, ~D[2024-02-29]) == {[], 0}
    assert Agenda.day(a, ~D[2024-03-31]) == {[{"09:00", "月末"}], 0}
    assert Agenda.day(a, ~D[2024-04-30]) == {[], 0}
    assert Agenda.day(a, ~D[2024-05-31]) == {[{"09:00", "月末"}], 0}
    assert Agenda.day(a, ~D[2024-07-31]) == {[{"09:00", "月末"}], 0}
    assert Agenda.day(a, ~D[2024-08-31]) == {[], 0}
  end

  test "月次の隔月間隔、終了日と除外日を適用する" do
    a =
      parse(
        "DTSTART:20240130\nRRULE:FREQ=MONTHLY;INTERVAL=2;UNTIL=20240530\nEXDATE:20240330\nSUMMARY:隔月"
      )

    assert Agenda.day(a, ~D[2024-01-30]) == {[{"終日", "隔月"}], 0}
    assert Agenda.day(a, ~D[2024-03-30]) == {[], 0}
    assert Agenda.day(a, ~D[2024-05-30]) == {[{"終日", "隔月"}], 0}
    assert Agenda.day(a, ~D[2024-07-30]) == {[], 0}
  end

  test "月次の29日は非うるう年の2月を飛ばして回数を数える" do
    a = parse("DTSTART:20230129\nRRULE:FREQ=MONTHLY;COUNT=3\nSUMMARY:月末前")

    assert Agenda.day(a, ~D[2023-01-29]) == {[{"終日", "月末前"}], 0}
    assert Agenda.day(a, ~D[2023-02-28]) == {[], 0}
    assert Agenda.day(a, ~D[2023-03-29]) == {[{"終日", "月末前"}], 0}
    assert Agenda.day(a, ~D[2023-04-29]) == {[{"終日", "月末前"}], 0}
    assert Agenda.day(a, ~D[2023-05-29]) == {[], 0}
  end

  test "月次の29日はうるう年の2月に表示する" do
    a = parse("DTSTART:20240129\nRRULE:FREQ=MONTHLY;COUNT=3\nSUMMARY:月末前")

    assert Agenda.day(a, ~D[2024-01-29]) == {[{"終日", "月末前"}], 0}
    assert Agenda.day(a, ~D[2024-02-29]) == {[{"終日", "月末前"}], 0}
    assert Agenda.day(a, ~D[2024-03-29]) == {[{"終日", "月末前"}], 0}
    assert Agenda.day(a, ~D[2024-04-29]) == {[], 0}
  end

  test "月次の前回予定が翌月に続く" do
    a =
      parse(
        "DTSTART;TZID=Asia/Tokyo:20240131T230000\nDTEND;TZID=Asia/Tokyo:20240201T010000\nRRULE:FREQ=MONTHLY;COUNT=3\nSUMMARY:夜勤"
      )

    assert Agenda.day(a, ~D[2024-02-01]) == {[{"継続", "夜勤"}], 0}
    assert Agenda.day(a, ~D[2024-02-02]) == {[], 0}
  end

  test "月次の最後の金曜日と5回目の曜日を回数に含める" do
    last_friday =
      parse(
        "DTSTART;TZID=Asia/Tokyo:20240126T090000\nRRULE:FREQ=MONTHLY;BYDAY=-1FR;COUNT=4\nSUMMARY:月末金曜"
      )

    assert Agenda.day(last_friday, ~D[2024-01-26]) == {[{"09:00", "月末金曜"}], 0}
    assert Agenda.day(last_friday, ~D[2024-02-23]) == {[{"09:00", "月末金曜"}], 0}
    assert Agenda.day(last_friday, ~D[2024-03-29]) == {[{"09:00", "月末金曜"}], 0}
    assert Agenda.day(last_friday, ~D[2024-04-26]) == {[{"09:00", "月末金曜"}], 0}
    assert Agenda.day(last_friday, ~D[2024-05-31]) == {[], 0}

    fifth_monday =
      parse("DTSTART:20240129\nRRULE:FREQ=MONTHLY;BYDAY=5MO;COUNT=3\nSUMMARY:5回目")

    assert Agenda.day(fifth_monday, ~D[2024-02-26]) == {[], 0}
    assert Agenda.day(fifth_monday, ~D[2024-04-29]) == {[{"終日", "5回目"}], 0}
    assert Agenda.day(fifth_monday, ~D[2024-07-29]) == {[{"終日", "5回目"}], 0}
    assert Agenda.day(fifth_monday, ~D[2024-09-30]) == {[], 0}
  end

  test "年次はうるう日を飛ばし、存在する回数で制限する" do
    a =
      parse("DTSTART:20240229\nRRULE:FREQ=YEARLY;INTERVAL=2;COUNT=3\nSUMMARY:うるう日")

    assert Agenda.day(a, ~D[2024-02-29]) == {[{"終日", "うるう日"}], 0}
    assert Agenda.day(a, ~D[2026-02-28]) == {[], 0}
    assert Agenda.day(a, ~D[2028-02-29]) == {[{"終日", "うるう日"}], 0}
    assert Agenda.day(a, ~D[2032-02-29]) == {[{"終日", "うるう日"}], 0}
    assert Agenda.day(a, ~D[2036-02-29]) == {[], 0}
  end

  test "年次の序数曜日を月内または年内で数える" do
    thanksgiving =
      parse("DTSTART:20231123\nRRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=+4TH;COUNT=3\nSUMMARY:11月第4木曜")

    assert Agenda.day(thanksgiving, ~D[2023-11-23]) == {[{"終日", "11月第4木曜"}], 0}
    assert Agenda.day(thanksgiving, ~D[2024-11-28]) == {[{"終日", "11月第4木曜"}], 0}
    assert Agenda.day(thanksgiving, ~D[2025-11-27]) == {[{"終日", "11月第4木曜"}], 0}
    assert Agenda.day(thanksgiving, ~D[2026-11-26]) == {[], 0}

    first_monday = parse("DTSTART:20240101\nRRULE:FREQ=YEARLY;BYDAY=1MO;COUNT=3\nSUMMARY:年初月曜")

    assert Agenda.day(first_monday, ~D[2024-01-01]) == {[{"終日", "年初月曜"}], 0}
    assert Agenda.day(first_monday, ~D[2025-01-06]) == {[{"終日", "年初月曜"}], 0}
    assert Agenda.day(first_monday, ~D[2026-01-05]) == {[{"終日", "年初月曜"}], 0}
    assert Agenda.day(first_monday, ~D[2027-01-04]) == {[], 0}
  end

  test "年末から2番目の月曜と日本時間で翌月に入る最終金曜" do
    a = parse("DTSTART:20241223\nRRULE:FREQ=YEARLY;BYDAY=-2MO\nSUMMARY:A")
    assert Agenda.day(a, ~D[2025-12-22]) == {[{"終日", "A"}], 0}
    b = parse("DTSTART:20240531T160000Z\nRRULE:FREQ=MONTHLY;BYDAY=-1FR;COUNT=2\nSUMMARY:B")
    assert Agenda.day(b, ~D[2024-06-01]) == {[{"01:00", "B"}], 0}
    assert Agenda.day(b, ~D[2024-06-29]) == {[{"01:00", "B"}], 0}
    assert parse("DTSTART:20240101\nRRULE:FREQ=MONTHLY;BYMONTH=1;BYDAY=1MO") == {[], 1}
  end

  test "未対応の規則や不正な日時は予定として表示しない" do
    for fields <- [
          "DTSTART:20240101\nRRULE:FREQ=MONTHLY;BYDAY=MO",
          "DTSTART:20240101\nRRULE:FREQ=MONTHLY;BYDAY=6MO",
          "DTSTART:20240101\nRRULE:FREQ=MONTHLY;BYDAY=1MO,2TU",
          "DTSTART:20240101\nRRULE:FREQ=MONTHLY;BYDAY=2MO",
          "DTSTART:20240101\nRRULE:FREQ=YEARLY;BYMONTH=13;BYDAY=4TH",
          "DTSTART:20240101\nRRULE:FREQ=YEARLY;BYMONTH=011;BYDAY=4TH",
          "DTSTART:20240101\nRRULE:FREQ=YEARLY;BYDAY=54MO",
          "DTSTART:20240101\nRRULE:FREQ=DAILY;BYDAY=MO",
          "DTSTART:20241301",
          "DTSTART:20240101T240900",
          "DTSTART;TZID=EST:20240101T120000",
          ""
        ] do
      assert parse(fields) == {[], 1}
    end

    assert Agenda.parse(<<255>>) == {[], 1}
    assert Agenda.parse(:binary.copy("x", 131_073)) == {[], 1}
  end

  defp calendar(events) do
    body = Enum.map_join(events, fn fields -> "BEGIN:VEVENT\n#{fields}\nEND:VEVENT\n" end)
    Agenda.parse("BEGIN:VCALENDAR\n" <> body <> "END:VCALENDAR\n")
  end

  test "系列より先に変更を読んでも、同時刻の別系列を残し変更元だけ除外する" do
    series = "DTSTART;TZID=Asia/Tokyo:20280228T090000\nRRULE:FREQ=DAILY;COUNT=3"
    moved = "UID:a\nRECURRENCE-ID:20280229T000000Z\nDTSTART:20280302T103000\nSUMMARY:振替"
    cancelled = "UID:a\nRECURRENCE-ID:20280301T090000\nSTATUS:CANCELLED"
    events = [moved, "UID:a\n#{series}\nSUMMARY:朝", "UID:b\n#{series}\nSUMMARY:別", cancelled]

    for rows <- [events, Enum.reverse(events)] do
      a = calendar(rows)
      assert {items, 0} = Agenda.day(a, ~D[2028-02-28])
      assert length(items) == 2
      assert Agenda.day(a, ~D[2028-02-29]) == {[{"09:00", "別"}], 0}
      assert Agenda.day(a, ~D[2028-03-01]) == {[{"09:00", "別"}], 0}
      assert Agenda.day(a, ~D[2028-03-02]) == {[{"10:30", "振替"}], 0}
    end
  end

  test "同じ回の複数変更は SEQUENCE、DTSTAMP、ファイル順で選ぶ" do
    series =
      "UID:a\nDTSTART;TZID=Asia/Tokyo:20280228T090000\nRRULE:FREQ=DAILY;COUNT=3\nSUMMARY:朝"

    older_sequence =
      "UID:a\nRECURRENCE-ID:20280229T000000Z\nSEQUENCE:1\nDTSTAMP:20280205T000000Z\nDTSTART:20280302T100000\nSUMMARY:古い系列"

    newer_sequence =
      "UID:a\nRECURRENCE-ID:20280229T000000Z\nSEQUENCE:2\nDTSTAMP:20280201T000000Z\nDTSTART:20280302T110000\nSUMMARY:新しい系列"

    newer_stamp =
      "UID:a\nRECURRENCE-ID:20280229T000000Z\nSEQUENCE:2\nDTSTAMP:20280202T000000Z\nDTSTART:20280302T120000\nSUMMARY:新しい更新"

    same_rank_later =
      "UID:a\nRECURRENCE-ID:20280229T000000Z\nSEQUENCE:2\nDTSTAMP:20280202T000000Z\nDTSTART:20280302T130000\nSUMMARY:同順位の後発"

    for {changes, expected} <- [
          {[older_sequence, newer_stamp, newer_sequence, same_rank_later], {"13:00", "同順位の後発"}},
          {[same_rank_later, newer_sequence, older_sequence, newer_stamp], {"12:00", "新しい更新"}}
        ] do
      a = calendar([series | changes])
      assert Agenda.day(a, ~D[2028-02-29]) == {[], 0}
      assert Agenda.day(a, ~D[2028-03-02]) == {[expected], 0}
    end
  end

  test "終日の個別変更を適用し、系列不明や以降全体の変更は警告する" do
    a =
      calendar([
        "UID:x\nDTSTART:20280229\nRRULE:FREQ=DAILY;COUNT=2\nSUMMARY:元",
        "UID:x\nRECURRENCE-ID;VALUE=DATE:20280229\nDTSTART:20280229\nSUMMARY:変更",
        "RECURRENCE-ID:20280301\nSTATUS:CANCELLED",
        "UID:x\nRECURRENCE-ID;RANGE=THISANDFUTURE:20280301\nSTATUS:CANCELLED"
      ])

    assert Agenda.day(a, ~D[2028-02-29]) == {[{"終日", "変更"}], 2}
    assert Agenda.day(a, ~D[2028-03-01]) == {[{"終日", "元"}], 2}
  end

  test "隔週の曜日指定は最初の週より前を含めず、除外前の件数を数える" do
    a =
      parse(
        "DTSTART:20240103\nRRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;COUNT=4\nEXDATE:20240115\nSUMMARY:会議"
      )

    for d <- [3, 17, 29], do: assert(Agenda.day(a, Date.new!(2024, 1, d)) == {[{"終日", "会議"}], 0})
    for d <- [1, 8, 10, 15, 31], do: assert(Agenda.day(a, Date.new!(2024, 1, d)) == {[], 0})
  end

  test "UTCの曜日を維持し UNTIL と一致する開始を含める" do
    a =
      parse(
        "DTSTART:20240101T160000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO,FR;UNTIL=20240105T160000Z\nSUMMARY:夜"
      )

    assert Agenda.day(a, ~D[2024-01-02]) == {[{"01:00", "夜"}], 0}
    assert Agenda.day(a, ~D[2024-01-06]) == {[{"01:00", "夜"}], 0}
    assert Agenda.day(a, ~D[2024-01-09]) == {[], 0}
  end

  test "終了日の翌日へ続く予定と不正な規則を区別する" do
    a = parse("DTSTART:20240228\nDTEND:20240301\nRRULE:FREQ=DAILY;UNTIL=20240229\nSUMMARY:連日")
    assert Agenda.day(a, ~D[2024-03-01]) == {[{"終日", "連日"}], 0}
    assert Agenda.day(a, ~D[2024-03-02]) == {[], 0}

    for part <- ["BYDAY=XX", "COUNT=3;UNTIL=20240301", "WKST=ZZ", "INTERVAL=2;INTERVAL=1"] do
      assert parse("DTSTART:20240228\nRRULE:FREQ=WEEKLY;#{part}") == {[], 1}
    end
  end

  @tag :tmp_dir
  test "128 KiB と 256 件の境界で読込上限を守る", %{tmp_dir: dir} do
    path = Path.join(dir, "calendar.ics")
    File.write!(path, "")
    assert Agenda.load(path) == {[], 1}

    fields =
      for i <- 1..256 do
        "UID:#{i}\nDTSTART:20200101T090000\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR\nSUMMARY:予定#{i}"
      end

    date = ~D[2026-12-28]
    assert {items, 1} = calendar(fields ++ ["DTSTART:20261228"]) |> Agenda.day(date)
    assert length(items) == 256

    base =
      "BEGIN:VCALENDAR\n" <>
        Enum.map_join(fields, &"BEGIN:VEVENT\n#{&1}\nEND:VEVENT\n") <> "X-NOTE:"

    tail = "\nEND:VCALENDAR\n"
    data = base <> :binary.copy("x", 131_072 - byte_size(base) - byte_size(tail)) <> tail
    File.write!(path, data)
    assert Agenda.day(Agenda.load(path), date) == {items, 0}
    File.write!(path, "x", [:append])
    assert Agenda.load(path) == {[], 1}
  end

  test "週の開始日を日曜にすると隔週の日曜は翌周期へ移る" do
    a = parse("DTSTART:20240103\nRRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=WE,SU;WKST=SU\nSUMMARY:当番")
    assert Agenda.day(a, ~D[2024-01-07]) == {[], 0}
    assert Agenda.day(a, ~D[2024-01-14]) == {[{"終日", "当番"}], 0}
  end
end

defmodule HelloKioskBrain.CalendarDemo do
  @moduledoc "日本時間の月間カレンダー。左右で前後の日、上下で前後の週を選ぶ。"
  alias HelloKioskBrain.{BrainClock, Draw}
  @buttons [{"前の月", 104}, {"今日", 28}, {"次の月", 109}, {"メモ", 15}, {"戻る", 158}]

  @fallback ~D[2024-01-01]

  def today(epoch \\ System.os_time(:second)) do
    case BrainClock.local_time(epoch) do
      {date, _} -> Date.from_erl!(date)
      nil -> nil
    end
  end

  def init(today \\ today()), do: %{date: today || @fallback, today: today}

  def refresh(s, today) do
    if today && s.date == (s.today || @fallback), do: init(today), else: %{s | today: today}
  end

  def key(s, 110), do: {:agenda, s.date}
  def key(s, 15), do: {:memo, s.date}
  def key(_, code) when code in [1, 158], do: :exit
  def key(s, 28), do: if(s.today, do: %{s | date: s.today}, else: s)

  def key(s, code) do
    date =
      case code do
        104 -> Date.shift(s.date, month: -1)
        109 -> Date.shift(s.date, month: 1)
        105 -> Date.add(s.date, -1)
        106 -> Date.add(s.date, 1)
        103 -> Date.add(s.date, -7)
        108 -> Date.add(s.date, 7)
        _ -> s.date
      end

    if date.year in 1900..2099, do: %{s | date: date}, else: s
  end

  defp offset(date), do: rem(Date.day_of_week(Date.beginning_of_month(date)), 7)

  def touch(_, x, y) when x in 340..680 and y in 5..54, do: :clock
  def touch(s, x, y) when x in 696..839 and y in 5..54, do: key(s, 110)

  def touch(s, x, y) when x in 14..839 and y in 92..403 do
    day = div(y - 92, 52) * 7 + div(x - 14, 118) - offset(s.date) + 1
    if day in 1..Date.days_in_month(s.date), do: %{s | date: %{s.date | day: day}}, else: s
  end

  def touch(s, x, y) when x in 14..838 and y in 416..469 do
    if rem(x - 14, 165) < 157 do
      {_, code} = Enum.at(@buttons, div(x - 14, 165))
      key(s, code)
    else
      s
    end
  end

  def touch(s, _, _), do: s

  def marked_days(date, dir \\ "/data/hello_kiosk") do
    prefix = "memo-" <> String.slice(Date.to_iso8601(date), 0, 8)

    case File.ls(dir) do
      {:ok, files} ->
        for d <- 1..Date.days_in_month(date),
            (prefix <> String.pad_leading(to_string(d), 2, "0") <> ".bin") in files,
            into: MapSet.new(),
            do: d

      _ ->
        MapSet.new()
    end
  end

  def hint(nil, _), do: "時計未設定・日時を確認してください"
  def hint(_, :synced), do: "NTP 同期済み・決定で今日へ"
  def hint(_, :unsynced), do: "NTP 未同期・時計を設定"
  def hint(_, :host), do: "PC と時刻照合済み・時計設定"
  def hint(_, :manual), do: "手動設定済み・時計設定"
  def hint(_, _), do: "時刻同期不明・時計設定"

  def full(%{date: date, today: today} = s, ntp \\ :unknown) do
    first = offset(date)
    marks = Map.get_lazy(s, :marks, fn -> MapSet.new() end)

    [
      Draw.clear(0x101C2C),
      Draw.text(20, 30, :ml, :jp32, 0xFFFFFF, "#{date.year}年 #{date.month}月 #{date.day}日"),
      Draw.rrect(340, 5, 340, 50, 10, 0x203B54),
      Draw.text(
        510,
        30,
        :mc,
        :jp16,
        0xA3DCE4,
        hint(today, ntp)
      ),
      Draw.rrect(696, 5, 144, 50, 10, 0x176661),
      Draw.text(768, 30, :mc, :jp20, 0xFFFFFF, "予定"),
      for {label, i} <- Enum.with_index(~w(日 月 火 水 木 金 土)) do
        Draw.text(73 + 118 * i, 74, :mc, :jp20, color(i), label)
      end,
      for d <- 1..Date.days_in_month(date) do
        index = first + d - 1
        col = rem(index, 7)
        x = 14 + col * 118
        y = 92 + div(index, 7) * 52
        selected = d == date.day

        [
          Draw.rrect(x + 2, y + 2, 114, 48, 8, if(selected, do: 0x13796F, else: 0x203249)),
          if(%{date | day: d} == today,
            do: Draw.rframe(x + 2, y + 2, 114, 48, 8, 0xFFD566),
            else: []
          ),
          if(MapSet.member?(marks, d), do: Draw.fcircle(x + 99, y + 13, 4, 0xFFD566), else: []),
          Draw.text(
            x + 59,
            y + 26,
            :mc,
            :jp24,
            if(selected, do: 0xFFFFFF, else: color(col)),
            Integer.to_string(d)
          )
        ]
      end,
      for {{label, _}, i} <- Enum.with_index(@buttons) do
        x = 14 + 165 * i

        [
          Draw.rrect(x, 416, 157, 54, 10, 0x304969),
          Draw.text(x + 78, 443, :mc, :jp20, 0xFFFFFF, label)
        ]
      end
    ]
  end

  defp color(0), do: 0xFF9696
  defp color(6), do: 0x80CFFF
  defp color(_), do: 0xECF2FF
end

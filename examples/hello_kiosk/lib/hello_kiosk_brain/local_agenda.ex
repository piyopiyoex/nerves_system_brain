defmodule HelloKioskBrain.LocalAgenda do
  @moduledoc "端末内の小さな iCalendar ファイルを読み、選択日の予定を日本時間で返す。"
  @limit 131_072

  def load(path \\ "/data/hello_kiosk/calendar.ics") do
    case File.open(path, [:read, :binary], &IO.binread(&1, @limit + 1)) do
      {:error, :enoent} -> {[], 0}
      {:ok, data} when is_binary(data) -> parse(data)
      _ -> {[], 1}
    end
  end

  def parse(data) do
    if byte_size(data) <= @limit and String.valid?(data) do
      lines = data |> String.replace(~r/\r?\n[ \t]/, "") |> String.split(~r/\r?\n/, trim: true)

      case lines do
        ["BEGIN:VCALENDAR" | rest] ->
          if List.last(rest) == "END:VCALENDAR",
            do: resolve(events(rest, [], 0, 256)),
            else: {[], 1}

        _ ->
          {[], 1}
      end
    else
      {[], 1}
    end
  end

  defp events(["BEGIN:VEVENT" | _], acc, errors, 0), do: {acc, errors + 1}

  defp events(["BEGIN:VEVENT" | rest], acc, errors, left) do
    case Enum.split_while(rest, &(&1 != "END:VEVENT")) do
      {lines, [_ | tail]} ->
        case event(lines) do
          :skip -> events(tail, acc, errors, left - 1)
          :error -> events(tail, acc, errors + 1, left - 1)
          entry -> events(tail, [entry | acc], errors, left - 1)
        end

      _ ->
        {acc, errors + 1}
    end
  end

  defp events([_ | rest], acc, n, left), do: events(rest, acc, n, left)
  defp events([], acc, n, _), do: {acc, n}

  # ファイル内の順序にかかわらず、変更前の開始時刻を元の系列から除く。
  defp resolve({entries, errors}) do
    {base, changes} = Enum.split_with(Enum.reverse(entries), &is_nil(&1.original))

    changes =
      Enum.reduce(changes, %{}, fn e, acc ->
        Map.update(acc, {e.uid, e.original}, e, fn old ->
          if change_rank(e) >= change_rank(old), do: e, else: old
        end)
      end)

    exclusions =
      Enum.reduce(changes, %{}, fn {{uid, {at, kind}}, _}, acc ->
        Map.update(acc, {uid, kind}, MapSet.new([at]), &MapSet.put(&1, at))
      end)

    series =
      for e <- base do
        case exclusions[{e.uid, e.kind}] do
          nil -> e
          dates -> %{e | except: MapSet.union(e.except, dates)}
        end
      end

    replacements = for {_, %{start: _} = entry} <- changes, do: entry
    {series ++ replacements, errors}
  end

  defp event(lines) do
    fields =
      for line <- lines, [key, value] <- [String.split(line, ":", parts: 2)] do
        [name | params] = String.split(key, ";")
        {name, {params, value}}
      end

    get = fn name ->
      case List.keyfind(fields, name, 0) do
        nil -> nil
        {_, field} -> field
      end
    end

    uid =
      case get.("UID") do
        {_, value} when value != "" -> value
        _ -> nil
      end

    original =
      if field = get.("RECURRENCE-ID") do
        true = is_binary(uid)
        true = is_nil(get.("RRULE"))
        moment(field)
      end

    sequence = parse_sequence(get.("SEQUENCE"))
    dtstamp = parse_dtstamp(get.("DTSTAMP"))

    cond do
      get.("STATUS") == {[], "CANCELLED"} ->
        if original,
          do: %{uid: uid, original: original, sequence: sequence, dtstamp: dtstamp},
          else: :skip

      Enum.any?(~w(RDATE DURATION), &get.(&1)) ->
        :error

      true ->
        {start, kind} = moment(get.("DTSTART"))

        finish =
          case get.("DTEND") do
            nil ->
              NaiveDateTime.add(start, if(kind == :day, do: 86400, else: 1))

            field ->
              {stop, ^kind} = moment(field)
              stop
          end

        true = NaiveDateTime.after?(finish, start)
        true = NaiveDateTime.diff(finish, start) <= 31 * 86400
        {_, summary} = get.("SUMMARY") || {[], "（無題）"}

        exceptions =
          for {"EXDATE", {params, values}} <- fields, v <- String.split(values, ",") do
            {at, ^kind} = moment({params, v})
            at
          end

        %{
          uid: uid,
          original: original,
          sequence: sequence,
          dtstamp: dtstamp,
          start: start,
          finish: finish,
          kind: kind,
          title:
            summary
            |> String.replace(~r/\\[nN]|[[:cntrl:]]/u, " ")
            |> String.replace("\\,", ",")
            |> String.slice(0, 36),
          except: MapSet.new(exceptions),
          rule: rule(get.("RRULE"), get.("DTSTART"), kind)
        }
    end
  rescue
    _ in [MatchError, FunctionClauseError, ArgumentError] -> :error
  end

  defp parse_sequence(nil), do: 0

  defp parse_sequence({[], value}) do
    {sequence, ""} = Integer.parse(value)
    true = sequence >= 0
    sequence
  end

  defp parse_dtstamp(nil), do: nil

  defp parse_dtstamp({[], value}) do
    true = String.ends_with?(value, "Z")
    {stamp, :time} = moment({[], value})
    stamp
  end

  defp change_rank(e) do
    stamp =
      case e.dtstamp do
        nil -> {{-1, 0, 0}, {0, 0, 0}}
        datetime -> NaiveDateTime.to_erl(datetime)
      end

    {e.sequence, stamp}
  end

  defp date!(<<y::binary-size(4), m::binary-size(2), d::binary-size(2)>>),
    do: Date.from_iso8601!("#{y}-#{m}-#{d}")

  defp time!(<<h::binary-size(2), m::binary-size(2), s::binary-size(2)>>),
    do: Time.from_iso8601!("#{h}:#{m}:#{s}")

  defp moment({params, <<date::binary-size(8)>>}) when params in [[], ["VALUE=DATE"]] do
    {NaiveDateTime.new!(date!(date), ~T[00:00:00]), :day}
  end

  defp moment({params, <<date::binary-size(8), "T", time::binary-size(6), suffix::binary>>})
       when params in [[], ["TZID=Asia/Tokyo"], ["VALUE=DATE-TIME"]] and suffix in ["", "Z"] do
    at = NaiveDateTime.new!(date!(date), time!(time))
    {if(suffix == "Z", do: NaiveDateTime.add(at, 32400), else: at), :time}
  end

  @weekdays ~w(MO TU WE TH FR SA SU)

  defp rule(nil, _, _),
    do: %{frequency: :fixed, period: 1, offsets: [0], count: 1, until: nil}

  defp rule({[], value}, {_, raw_start}, kind) do
    true = byte_size(value) <= 120
    parts = String.split(value, ";")

    props =
      Map.new(parts, fn pair ->
        [key, val] = String.split(pair, "=", parts: 2)
        true = key in ~w(FREQ INTERVAL COUNT UNTIL BYDAY BYMONTH WKST)
        {key, val}
      end)

    true = length(parts) == map_size(props)
    false = Map.has_key?(props, "UNTIL") and Map.has_key?(props, "COUNT")

    until =
      if value = props["UNTIL"] do
        {at, ^kind} = moment({[], value})
        at
      end

    interval = String.to_integer(props["INTERVAL"] || "1")
    count = if props["COUNT"], do: String.to_integer(props["COUNT"])
    true = interval in 1..9999 and (is_nil(count) or count in 1..999_999)

    <<day::binary-size(8), _::binary>> = raw_start

    cycle(props, interval, raw_start)
    |> Map.merge(%{count: count, until: until, origin: date!(day)})
  end

  defp cycle(%{"FREQ" => "DAILY"} = props, interval, _) do
    true = is_nil(props["BYDAY"]) and is_nil(props["BYMONTH"]) and is_nil(props["WKST"])
    %{frequency: :fixed, period: interval, offsets: [0]}
  end

  # 曜日は日本時間へ変換する前の DTSTART を基準にする。
  defp cycle(%{"FREQ" => "WEEKLY"} = props, interval, <<day::binary-size(8), _::binary>>) do
    true = is_nil(props["BYMONTH"])
    start = Date.day_of_week(date!(day)) - 1
    week = weekday(props["WKST"] || "MO")

    days =
      if byday = props["BYDAY"],
        do: String.split(byday, ",") |> Enum.map(&weekday/1),
        else: [start]

    true = start in days
    period = interval * 7
    origin = Integer.mod(start - week, 7)

    offsets =
      days
      |> Enum.map(fn d -> Integer.mod(Integer.mod(d - week, 7) - origin, period) end)
      |> Enum.uniq()
      |> Enum.sort()

    %{frequency: :fixed, period: period, offsets: offsets}
  end

  defp cycle(%{"FREQ" => "MONTHLY"} = props, interval, <<day::binary-size(8), _::binary>>) do
    true = is_nil(props["WKST"]) and is_nil(props["BYMONTH"])
    start = date!(day)

    if byday = ordinal_byday(props["BYDAY"], :monthly) do
      cycle_steps =
        if Map.has_key?(props, "COUNT") and abs(elem(byday, 0)) == 5,
          do: div(4_800, Integer.gcd(interval, 4_800)),
          else: 1

      invalid_steps =
        for step <- 0..(cycle_steps - 1),
            not monthly_byday_exists?(start, interval, step, byday),
            do: step

      rule = %{
        frequency: :monthly,
        interval: interval,
        cycle_steps: cycle_steps,
        invalid_steps: List.to_tuple(invalid_steps),
        byday: byday
      }

      true = monthly_byday_date(start, interval, 0, byday) == start
      rule
    else
      true = is_nil(props["BYDAY"]) and is_nil(props["BYMONTH"])

      cycle_steps =
        if start.day == 29,
          do: div(4_800, Integer.gcd(interval, 4_800)),
          else: div(12, Integer.gcd(interval, 12))

      invalid_steps =
        if start.day <= 28 do
          []
        else
          for step <- 0..(cycle_steps - 1),
              invalid_monthly_step?(start, interval, step),
              do: step
        end

      %{
        frequency: :monthly,
        interval: interval,
        cycle_steps: cycle_steps,
        invalid_steps: List.to_tuple(invalid_steps)
      }
    end
  end

  defp cycle(%{"FREQ" => "YEARLY"} = props, interval, <<day::binary-size(8), _::binary>>) do
    true = is_nil(props["WKST"])
    start = date!(day)

    if byday = ordinal_byday(props["BYDAY"], :yearly) do
      bymonth = parse_bymonth(props["BYMONTH"])
      true = is_nil(bymonth) or elem(byday, 0) in -5..5

      limit = if bymonth, do: 5, else: 53

      cycle_steps =
        if Map.has_key?(props, "COUNT") and abs(elem(byday, 0)) == limit,
          do: div(400, Integer.gcd(interval, 400)),
          else: 1

      rule = %{
        frequency: :yearly,
        interval: interval,
        cycle_steps: cycle_steps,
        invalid_steps: {},
        byday: byday,
        bymonth: bymonth
      }

      invalid_steps =
        for step <- 0..(cycle_steps - 1),
            not yearly_byday_exists?(start, interval, step, byday, bymonth),
            do: step

      rule = %{rule | invalid_steps: List.to_tuple(invalid_steps)}
      true = yearly_byday_date(start, interval, 0, byday, bymonth) == start
      rule
    else
      true = is_nil(props["BYDAY"]) and is_nil(props["BYMONTH"])

      cycle_steps =
        if start.month == 2 and start.day == 29,
          do: div(400, Integer.gcd(interval, 400)),
          else: 1

      invalid_steps =
        if start.month == 2 and start.day == 29 do
          for step <- 0..(cycle_steps - 1),
              not leap_year?(start.year + step * interval),
              do: step
        else
          []
        end

      %{
        frequency: :yearly,
        interval: interval,
        cycle_steps: cycle_steps,
        invalid_steps: List.to_tuple(invalid_steps)
      }
    end
  end

  defp ordinal_byday(nil, _frequency), do: nil

  defp ordinal_byday(value, frequency) do
    [single] = String.split(value, ",")

    [number, day] =
      Regex.run(~r/\A([+-]?\d{1,2})(MO|TU|WE|TH|FR|SA|SU)\z/, single, capture: :all_but_first)

    ordinal = String.to_integer(number)

    valid_range =
      case frequency do
        :monthly -> -5..5
        :yearly -> -53..53
      end

    true = ordinal != 0 and ordinal in valid_range
    {ordinal, weekday(day)}
  end

  defp parse_bymonth(nil), do: nil

  defp parse_bymonth(value) do
    [month] = String.split(value, ",")
    true = Regex.match?(~r/\A\d{1,2}\z/, month)
    month = String.to_integer(month)
    true = month in 1..12
    month
  end

  defp monthly_byday_date(start, interval, index, {ordinal, weekday}) do
    month_number = start.year * 12 + start.month - 1 + index * interval
    year = div(month_number, 12)
    month = rem(month_number, 12) + 1
    nth_weekday(year, month, ordinal, weekday)
  end

  defp monthly_byday_exists?(start, interval, index, byday) do
    month_number = start.year * 12 + start.month - 1 + index * interval
    year = div(month_number, 12) |> representative_year()
    month = rem(month_number, 12) + 1
    not is_nil(nth_weekday(year, month, elem(byday, 0), elem(byday, 1)))
  end

  defp yearly_byday_date(start, interval, index, byday, bymonth) do
    year = start.year + index * interval

    if bymonth do
      nth_weekday(year, bymonth, elem(byday, 0), elem(byday, 1))
    else
      nth_weekday_of_year(year, elem(byday, 0), elem(byday, 1))
    end
  end

  defp yearly_byday_exists?(start, interval, index, byday, bymonth) do
    year = representative_year(start.year + index * interval)

    date =
      if bymonth do
        nth_weekday(year, bymonth, elem(byday, 0), elem(byday, 1))
      else
        nth_weekday_of_year(year, elem(byday, 0), elem(byday, 1))
      end

    not is_nil(date)
  end

  defp representative_year(year), do: 2000 + Integer.mod(year - 2000, 400)

  defp nth_weekday(year, month, ordinal, weekday) do
    {:ok, first} = Date.new(year, month, 1)
    days = Date.days_in_month(first)

    day =
      if ordinal > 0 do
        1 + Integer.mod(weekday - Date.day_of_week(first) + 1, 7) + (ordinal - 1) * 7
      else
        last_weekday = Date.day_of_week(Date.add(first, days - 1)) - 1
        days - Integer.mod(last_weekday - weekday, 7) + (ordinal + 1) * 7
      end

    case Date.new(year, month, day) do
      {:ok, date} -> date
      {:error, _} -> nil
    end
  end

  defp nth_weekday_of_year(year, ordinal, weekday) do
    first = Date.new!(year, 1, 1)
    days = if leap_year?(year), do: 366, else: 365

    offset =
      if ordinal > 0 do
        Integer.mod(weekday - Date.day_of_week(first) + 1, 7) + (ordinal - 1) * 7
      else
        last = Date.add(first, days - 1)
        Integer.mod(Date.day_of_week(last) - 1 - weekday, 7) - (ordinal + 1) * 7
      end

    if offset < days,
      do:
        Date.add(
          if(ordinal > 0, do: first, else: Date.add(first, days - 1)),
          if(ordinal > 0, do: offset, else: -offset)
        )
  end

  defp monthly_date(start, interval, index) do
    month_number = start.year * 12 + start.month - 1 + index * interval
    year = div(month_number, 12)
    month = rem(month_number, 12) + 1

    case Date.new(year, month, start.day) do
      {:ok, date} -> date
      {:error, _} -> nil
    end
  end

  defp yearly_date(start, interval, index) do
    case Date.new(start.year + index * interval, start.month, start.day) do
      {:ok, date} -> date
      {:error, _} -> nil
    end
  end

  defp invalid_monthly_step?(start, interval, index) do
    month_number = start.year * 12 + start.month - 1 + index * interval
    year = div(month_number, 12)
    month = rem(month_number, 12) + 1

    days =
      case month do
        2 -> if(leap_year?(year), do: 29, else: 28)
        month when month in [4, 6, 9, 11] -> 30
        _ -> 31
      end

    start.day > days
  end

  defp leap_year?(year),
    do: rem(year, 4) == 0 and (rem(year, 100) != 0 or rem(year, 400) == 0)

  defp weekday(name) when name in @weekdays, do: Enum.find_index(@weekdays, &(&1 == name))

  def day({events, errors}, date) do
    items = for e <- events, item <- occurrences(e, date), do: item
    {Enum.sort(items), errors}
  end

  # 選択日に重なる可能性のある周期だけを調べ、開始年からの全展開を避ける。
  defp occurrences(%{rule: %{frequency: :fixed} = rule} = e, date) do
    delta = Date.diff(date, NaiveDateTime.to_date(e.start))
    midnight = NaiveDateTime.new!(date, ~T[00:00:00])
    elapsed = NaiveDateTime.diff(midnight, e.finish)
    first = div(max(0, elapsed), 86400 * rule.period)
    n = length(rule.offsets)
    count_limit = if rule.count, do: div(rule.count - 1, n), else: div(delta, rule.period)
    last = min(div(delta, rule.period), count_limit)

    for cycle <- first..last//1,
        {offset, index} <- Enum.with_index(rule.offsets),
        is_nil(rule.count) or cycle * n + index < rule.count,
        days = cycle * rule.period + offset,
        days <= delta and elapsed < days * 86400,
        at = NaiveDateTime.add(e.start, days * 86400),
        is_nil(rule.until) or not NaiveDateTime.after?(at, rule.until),
        not MapSet.member?(e.except, at) do
      label =
        cond do
          e.kind == :day -> "終日"
          days < delta -> "継続"
          true -> Calendar.strftime(at, "%H:%M")
        end

      {label, e.title}
    end
  end

  defp occurrences(%{rule: %{frequency: :monthly} = rule} = e, date),
    do: calendar_occurrences(e, date, rule, :monthly)

  defp occurrences(%{rule: %{frequency: :yearly} = rule} = e, date),
    do: calendar_occurrences(e, date, rule, :yearly)

  defp calendar_occurrences(e, date, rule, frequency) do
    start_date = rule.origin
    shift = Date.diff(NaiveDateTime.to_date(e.start), start_date)

    latest_index =
      case frequency do
        :monthly ->
          months = (date.year - start_date.year) * 12 + date.month - start_date.month
          div(months, rule.interval)

        :yearly ->
          div(date.year - start_date.year, rule.interval)
      end

    if latest_index < 0 do
      []
    else
      lookback = if frequency == :monthly, do: 2, else: 1
      duration = NaiveDateTime.diff(e.finish, e.start)
      midnight = NaiveDateTime.new!(date, ~T[00:00:00])
      tomorrow = NaiveDateTime.add(midnight, 86_400)

      for index <- max(0, latest_index - lookback)..latest_index,
          occurrence_date <- [calendar_date(start_date, rule, index, frequency)],
          not is_nil(occurrence_date),
          is_nil(rule.count) or occurrence_count(rule, index) <= rule.count,
          occurrence_date = Date.add(occurrence_date, shift),
          at = NaiveDateTime.new!(occurrence_date, NaiveDateTime.to_time(e.start)),
          is_nil(rule.until) or not NaiveDateTime.after?(at, rule.until),
          not MapSet.member?(e.except, at),
          finish = NaiveDateTime.add(at, duration),
          NaiveDateTime.before?(at, tomorrow),
          NaiveDateTime.after?(finish, midnight) do
        label =
          cond do
            Date.before?(occurrence_date, date) -> "継続"
            e.kind == :day -> "終日"
            true -> Calendar.strftime(at, "%H:%M")
          end

        {label, e.title}
      end
    end
  end

  defp calendar_date(start, rule, index, :monthly) do
    if rule[:byday],
      do: monthly_byday_date(start, rule.interval, index, rule.byday),
      else: monthly_date(start, rule.interval, index)
  end

  defp calendar_date(start, rule, index, :yearly) do
    if rule[:byday],
      do: yearly_byday_date(start, rule.interval, index, rule.byday, rule[:bymonth]),
      else: yearly_date(start, rule.interval, index)
  end

  defp occurrence_count(rule, index) do
    steps = index + 1
    complete_cycles = div(steps, rule.cycle_steps)
    remaining_steps = rem(steps, rule.cycle_steps)

    invalid =
      complete_cycles * tuple_size(rule.invalid_steps) +
        count_less_than(rule.invalid_steps, remaining_steps, 0, tuple_size(rule.invalid_steps))

    steps - invalid
  end

  defp count_less_than(_values, _value, low, high) when low >= high, do: low

  defp count_less_than(values, value, low, high) do
    middle = div(low + high, 2)

    if elem(values, middle) < value,
      do: count_less_than(values, value, middle + 1, high),
      else: count_less_than(values, value, low, middle)
  end
end

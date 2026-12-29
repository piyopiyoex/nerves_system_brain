defmodule HelloKioskBrain.AgendaScreen do
  @moduledoc "選択日の予定を読み取り専用で表示する。"
  alias HelloKioskBrain.{CalendarSync, Draw, LocalAgenda}
  @size 7
  @buttons [{"前日", 103}, {"翌日", 106}, {"月表示へ", 158}]

  def start(date, load \\ &CalendarSync.load/0, timeout \\ 5_000) do
    parent = self()
    ref = make_ref()

    {:ok, pid} =
      Task.start(fn ->
        result =
          try do
            case load.() do
              {source, label} when is_binary(label) ->
                {source, LocalAgenda.day(source, date), label}

              source ->
                {source, LocalAgenda.day(source, date)}
            end
          catch
            _, _ -> {{[], 1}, {[], 1}}
          end

        send(parent, {:agenda_loaded, ref, result})
      end)

    timer = Process.send_after(parent, {:agenda_loaded, ref, :timeout}, timeout)

    %{
      ref: ref,
      worker: pid,
      timer: timer,
      date: date,
      status: "日本時間",
      page: 0,
      pages: nil,
      errors: 0,
      source: nil,
      day_cache: %{},
      day_order: []
    }
  end

  def stop(%{worker: nil}), do: :ok

  def stop(s) do
    Process.cancel_timer(s.timer)
    Process.exit(s.worker, :kill)
    :ok
  end

  def loaded(s, :timeout) do
    stop(s)
    %{s | pages: [], errors: 1, worker: nil, timer: nil, ref: nil}
  end

  def loaded(s, {source, result, status}), do: loaded(%{s | status: status}, {source, result})

  def loaded(s, {source, {items, errors}}) do
    Process.cancel_timer(s.timer)

    %{
      s
      | pages: Enum.chunk_every(items, @size),
        errors: errors,
        source: source,
        day_cache: %{s.date => {items, errors}},
        day_order: [s.date],
        worker: nil,
        timer: nil,
        ref: nil
    }
  end

  def key(_, code) when code in [1, 158], do: :exit
  def key(%{pages: nil} = s, _), do: s

  def key(s, 110) do
    start(
      s.date,
      fn ->
        result = CalendarSync.sync()
        {source, status} = CalendarSync.load()
        {source, if(result == :failed, do: "同期失敗  " <> status, else: status)}
      end,
      30000
    )
  end

  def key(%{source: nil} = s, code) when code in [103, 105, 106, 108], do: s

  def key(s, code) when code in [103, 105], do: shift(s, -1)
  def key(s, code) when code in [106, 108], do: shift(s, 1)
  def key(s, 104), do: %{s | page: max(0, s.page - 1)}

  def key(s, 109),
    do: %{s | page: min(s.page + 1, max(0, length(s.pages) - 1))}

  def key(s, _), do: s

  def shift(s, days) when is_integer(days) do
    date = Date.add(s.date, days)
    day_cache = Map.get(s, :day_cache, %{})

    {items, errors} =
      case Map.fetch(day_cache, date) do
        {:ok, result} -> result
        :error -> LocalAgenda.day(s.source, date)
      end

    day_order = [date | Enum.reject(Map.get(s, :day_order, []), &(&1 == date))] |> Enum.take(31)
    day_cache = day_cache |> Map.put(date, {items, errors}) |> Map.take(day_order)

    %{
      s
      | date: date,
        page: 0,
        pages: Enum.chunk_every(items, @size),
        errors: errors,
        day_cache: day_cache,
        day_order: day_order
    }
  end

  def touch(s, x, y) when x in 670..837 and y in 0..70, do: key(s, 110)

  def touch(s, x, y) when x in 16..837 and y in 410..467 do
    if rem(x - 16, 274) < 266 do
      {_, code} = Enum.at(@buttons, div(x - 16, 274))
      key(s, code)
    else
      s
    end
  end

  def touch(s, _, _), do: s

  def full(s) do
    [
      Draw.clear(0x101C2C),
      Draw.text(24, 34, :ml, :jp24, 0xFFFFFF, "#{s.date} の予定"),
      Draw.text(
        828,
        34,
        :mr,
        :jp16,
        0xFFD566,
        s.status
      ),
      Draw.text(24, 62, :ml, :jp12, 0xA3DCE4, "矢印で日付移動・前後キーで一覧ページ移動"),
      Draw.text(
        827,
        62,
        :mr,
        :jp12,
        0x76DFCA,
        if(s.errors > 0, do: "読込エラーあり    同期・再読込", else: "同期・再読込")
      ),
      body(s),
      for {{label, _}, i} <- Enum.with_index(@buttons) do
        x = 16 + i * 274

        [
          Draw.rrect(x, 410, 266, 58, 10, 0x304969),
          Draw.text(x + 133, 439, :mc, :jp20, 0xFFFFFF, label)
        ]
      end
    ]
  end

  defp body(%{pages: nil}), do: Draw.text(427, 215, :mc, :jp24, 0xECF2FF, "読込中")
  defp body(%{pages: []}), do: Draw.text(427, 215, :mc, :jp24, 0xECF2FF, "表示できる予定はありません")

  defp body(s) do
    [
      for {{label, title}, i} <- Enum.with_index(Enum.at(s.pages, s.page)) do
        y = 85 + i * 44

        [
          Draw.text(28, y, :ml, :jp20, 0x76DFCA, label),
          Draw.text(118, y, :ml, :jp20, 0xFFFFFF, String.slice(title, 0, 35))
        ]
      end,
      Draw.text(427, 386, :mc, :jp16, 0xA3DCE4, "#{s.page + 1} / #{length(s.pages)}")
    ]
  end
end

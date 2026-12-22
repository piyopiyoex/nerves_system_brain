defmodule HelloKioskBrain.BatteryScreen do
  @moduledoc "電池電圧・推定残量の履歴と、給電状態イベントを表示する。"
  alias HelloKioskBrain.{Draw, PowerLog}

  @fg 0xEBEBF5
  @dim 0x788CAA
  @accent 0xFFA500
  @panel 0x142038
  @grid 0x22304A
  @pct_c 0xFFA500
  @mv_c 0x5AB0FF
  @selected_c 0xA7B0C0
  @px0 56
  @px1 796
  @py0 84
  @py1 284
  @band_y 290
  @band_h 12
  @mark_y 306
  @tick_y 326
  @list_y 354
  @row_h 23
  @rows 4
  @btn24 {596, 44, 76, 30}
  @btn12 {676, 44, 76, 30}
  @btn6 {756, 44, 76, 30}
  @btn_up {800, 342, 46, 44}
  @btn_dn {800, 390, 46, 44}
  @gap_s 180
  @min_epoch 1_767_225_600
  @state_color %{"5V" => 0x2A8A98, "電池" => 0x505A6E, "不明" => 0x6B526E}

  def default, do: %{range: 86_400, off: 0, sel: nil}

  def render(bat, current) do
    render(bat, current, PowerLog.snapshot())
  end

  @doc false
  def render(bat, current, %{hist: hist, events: events}) do
    bat = bat || default()
    now = System.os_time(:second)

    if now < @min_epoch do
      [status_row(bat, current), Draw.text(14, 160, :ml, :jp20, @dim, "時刻が未同期のため、履歴を表示できません")]
    else
      t0 = now - bat.range

      [
        status_row(bat, current),
        grid(t0, now, bat.range),
        bands(hist, t0, now),
        series(hist, t0, now, fn {_, _, pct, _} -> pct end, &pct_y/1, @pct_c),
        series(hist, t0, now, fn {_, mv, _, _} -> mv end, &mv_y/1, @mv_c),
        markers(events, t0, now),
        selected(bat, events, t0, now),
        event_list(bat, events),
        if(hist == [], do: Draw.text(260, 190, :mc, :jp20, @dim, "電池の履歴を記録中です"), else: [])
      ]
    end
  end

  def touch(bat, x, y) do
    bat = bat || default()
    count = length(PowerLog.snapshot().events)

    cond do
      in_rect?(x, y, @btn24) ->
        {:ok, %{bat | range: 86_400}}

      in_rect?(x, y, @btn12) ->
        {:ok, %{bat | range: 43_200}}

      in_rect?(x, y, @btn6) ->
        {:ok, %{bat | range: 21_600}}

      in_rect?(x, y, @btn_up) ->
        {:ok, scroll(bat, -@rows, count)}

      in_rect?(x, y, @btn_dn) ->
        {:ok, scroll(bat, @rows, count)}

      y >= @list_y - div(@row_h, 2) and y < @list_y + @rows * @row_h - div(@row_h, 2) and x < 790 ->
        index = bat.off + div(y - (@list_y - div(@row_h, 2)), @row_h)

        if index < count,
          do: {:ok, %{bat | sel: if(bat.sel == index, do: nil, else: index)}},
          else: :none

      true ->
        :none
    end
  end

  def key(bat, code) do
    bat = bat || default()
    count = length(PowerLog.snapshot().events)

    case code do
      103 -> {:ok, scroll(bat, -1, count)}
      108 -> {:ok, scroll(bat, 1, count)}
      105 -> {:ok, %{bat | range: 86_400}}
      106 -> {:ok, %{bat | range: 21_600}}
      _ -> :none
    end
  end

  defp status_row(bat, current) do
    text =
      case current do
        %{mv: mv, percent: pct, on_5v: on_5v}
        when is_integer(mv) and is_integer(pct) and is_boolean(on_5v) ->
          "約#{pct}%  #{power_label(on_5v)}  #{format_mv(mv)} mV"

        %{mv: mv, on_5v: on_5v} when is_integer(mv) ->
          "#{power_label(on_5v)}  残量推定なし  #{format_mv(mv)} mV"

        _ ->
          "電池の状態を取得できません"
      end

    [
      Draw.text(12, 59, :ml, :jp20, @fg, text),
      Draw.line(430, 59, 452, 59, @pct_c),
      Draw.text(456, 59, :ml, :jp16, @dim, "推定残量"),
      Draw.line(536, 59, 558, 59, @mv_c),
      Draw.text(562, 59, :ml, :jp16, @dim, "電圧"),
      button(@btn24, "24時間", bat.range == 86_400),
      button(@btn12, "12時間", bat.range == 43_200),
      button(@btn6, "6時間", bat.range == 21_600)
    ]
  end

  defp power_label(true), do: "5V給電"
  defp power_label(false), do: "電池駆動"
  defp power_label(_), do: "給電状態不明"

  defp button({x, y, w, h}, label, selected?) do
    [
      Draw.rect(x, y, w, h, if(selected?, do: @accent, else: @panel)),
      Draw.text(
        x + div(w, 2),
        y + div(h, 2),
        :mc,
        :jp12,
        if(selected?, do: 0x081020, else: @fg),
        label
      )
    ]
  end

  defp grid(t0, now, range) do
    pct_lines =
      for pct <- [0, 25, 50, 75, 100] do
        y = pct_y(pct)
        [Draw.line(@px0, y, @px1, y, @grid), Draw.text(@px0 - 6, y, :mr, :jp16, @dim, "#{pct}")]
      end

    mv_labels =
      for mv <- [3_300, 3_600, 3_900, 4_200] do
        label = "#{div(mv, 1_000)}.#{div(rem(mv, 1_000), 100)}"
        Draw.text(@px1 + 6, mv_y(mv), :ml, :jp16, @mv_c, label)
      end

    step = if range > 21_600, do: 6 * 3_600, else: 3_600
    first = div(t0 + 32_400 + step - 1, step) * step - 32_400

    time_lines =
      for t <- Stream.iterate(first, &(&1 + step)) |> Enum.take_while(&(&1 <= now)) do
        x = t_x(t, t0, now)
        {{_, month, day}, {hour, _, _}} = jst(t)
        label = if hour == 0, do: "#{month}/#{day}", else: "#{hour}:00"
        [Draw.line(x, @py0, x, @py1, @grid), Draw.text(x, @tick_y, :mc, :jp16, @dim, label)]
      end

    [
      Draw.frame(@px0, @py0, @px1 - @px0 + 1, @py1 - @py0 + 1, @grid),
      pct_lines,
      mv_labels,
      time_lines
    ]
  end

  defp bands(hist, t0, now) do
    hist
    |> Enum.filter(fn {t, _, _, _} -> t >= t0 - 60 end)
    |> Enum.chunk_while(
      nil,
      fn {t, _, _, state}, acc ->
        case acc do
          nil -> {:cont, {state, t, t}}
          {^state, from, previous} when t - previous <= @gap_s -> {:cont, {state, from, t}}
          previous -> {:cont, previous, {state, t, t}}
        end
      end,
      fn
        nil -> {:cont, nil}
        acc -> {:cont, acc, nil}
      end
    )
    |> Enum.map(fn {state, from, to} ->
      x0 = t_x(max(from, t0), t0, now)
      x1 = t_x(to + 60, t0, now)
      Draw.rect(x0, @band_y, max(x1 - x0, 1), @band_h, Map.get(@state_color, state, @grid))
    end)
  end

  defp series(hist, t0, now, value, y_for, color) do
    points =
      for {t, _, _, _} = row <- hist, t >= t0, v <- [value.(row)], is_integer(v) do
        {t, t_x(t, t0, now), y_for.(v)}
      end
      |> Enum.dedup_by(fn {_, x, _} -> x end)

    points
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.flat_map(fn [{ta, xa, ya}, {tb, xb, yb}] ->
      if tb - ta <= @gap_s, do: [Draw.line(xa, ya, xb, yb, color)], else: []
    end)
  end

  defp markers(events, t0, now) do
    for {t, kind, _} <- events, t >= t0 and t <= now do
      x = t_x(t, t0, now)
      Draw.tri(x - 4, @mark_y + 9, x + 4, @mark_y + 9, x, @mark_y, event_color(kind))
    end
  end

  defp selected(%{sel: index}, events, t0, now) when is_integer(index) do
    case Enum.at(events, index) do
      {t, _, _} when t >= t0 ->
        x = t_x(t, t0, now)

        for y <- @py0..(@mark_y + 9)//8 do
          Draw.line(x, y, x, min(y + 3, @mark_y + 9), @selected_c)
        end

      _ ->
        []
    end
  end

  defp selected(_, _, _, _), do: []

  defp event_list(bat, events) do
    count = length(events)

    rows =
      events
      |> Enum.drop(bat.off)
      |> Enum.take(@rows)
      |> Enum.with_index()
      |> Enum.map(fn {{t, kind, text}, offset} ->
        y = @list_y + offset * @row_h
        index = bat.off + offset
        {{_, month, day}, {hour, minute, _}} = jst(t)

        highlight =
          if bat.sel == index, do: Draw.rect(8, y - div(@row_h, 2), 780, @row_h, @panel), else: []

        [
          highlight,
          Draw.text(14, y, :ml, :jp16, @dim, "#{month}/#{day} #{pad(hour)}:#{pad(minute)}"),
          Draw.text(124, y, :ml, :jp16, event_color(kind), kind),
          Draw.text(214, y, :ml, :jp16, @fg, text)
        ]
      end)

    empty = if count == 0, do: Draw.text(14, @list_y, :ml, :jp16, @dim, "イベントはまだありません"), else: []

    position =
      if count > 0,
        do:
          Draw.text(
            823,
            436,
            :mc,
            :jp12,
            @dim,
            "#{min(bat.off + 1, count)}-#{min(bat.off + @rows, count)}/#{count}"
          ),
        else: []

    [
      Draw.line(8, @list_y - 16, 790, @list_y - 16, @grid),
      rows,
      empty,
      arrow(@btn_up, :up, bat.off > 0),
      arrow(@btn_dn, :down, bat.off + @rows < count),
      position
    ]
  end

  defp arrow({x, y, w, h}, direction, enabled?) do
    color = if enabled?, do: @fg, else: @grid
    cx = x + div(w, 2)
    cy = y + div(h, 2)

    triangle =
      if direction == :up,
        do: Draw.tri(cx - 10, cy + 6, cx + 10, cy + 6, cx, cy - 8, color),
        else: Draw.tri(cx - 10, cy - 6, cx + 10, cy - 6, cx, cy + 8, color)

    [Draw.rect(x, y, w, h, @panel), triangle]
  end

  defp event_color("5V"), do: @mv_c
  defp event_color("起動"), do: @accent
  defp event_color(_), do: @fg

  defp scroll(bat, delta, count),
    do: %{bat | off: bat.off |> Kernel.+(delta) |> min(max(count - @rows, 0)) |> max(0)}

  defp t_x(t, t0, now), do: @px0 + div((t - t0) * (@px1 - @px0), max(now - t0, 1))
  defp pct_y(pct), do: @py1 - div(min(max(pct, 0), 100) * (@py1 - @py0), 100)
  defp mv_y(mv), do: @py1 - div((min(max(mv, 3_300), 4_200) - 3_300) * (@py1 - @py0), 900)
  defp jst(t), do: :calendar.gregorian_seconds_to_datetime(t + 62_167_219_200 + 32_400)
  defp pad(number), do: String.pad_leading(Integer.to_string(number), 2, "0")

  defp format_mv(mv),
    do: "#{div(mv, 1_000)},#{String.pad_leading(Integer.to_string(rem(mv, 1_000)), 3, "0")}"

  defp in_rect?(x, y, {rx, ry, rw, rh}), do: x >= rx and x < rx + rw and y >= ry and y < ry + rh
end

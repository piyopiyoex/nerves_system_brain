defmodule HelloKioskBrain.DeviceChecks do
  @moduledoc "診断画面を開いている間に届いた操作だけを表示する。"
  alias HelloKioskBrain.{Draw, PowerLog, RuntimeHistory, InputLag}

  def corner(x, y) when x in 0..99 or x in 754..853 do
    if y in 0..99 or y in 380..479, do: {x >= 754, y >= 380}
  end

  def corner(_, _), do: nil

  @keys [1, 15, 104, 109, 110, 111]
  @groups [
    [
      {"左上", {false, false}},
      {"右上", {true, false}},
      {"左下", {false, true}},
      {"右下", {true, true}}
    ],
    Enum.map(@keys, &{"キー#{&1}", &1}),
    [
      {"閉じる", {:lid, :closed}},
      {"開く", {:lid, :open}},
      {"タブレット", {:tablet, true}},
      {"通常", {:tablet, false}}
    ]
  ]

  @items for group <- @groups, {_, value} <- group, do: value

  def navigation_key?(code), do: code in @keys

  def progress(seen) do
    n = Enum.count(@items, &MapSet.member?(seen, &1))
    if n == length(@items), do: "全項目確認済み", else: "#{n}/#{length(@items)} 確認済み"
  end

  def response_lines(stats) do
    for {from, to, title} <- [{:home, :touch, "ホーム → タッチ"}, {:touch, :home, "タッチ → ホーム"}],
        {phase, period} <- [{:early, "180秒未満"}, {:late, "180秒以降"}] do
      label = "#{title}   #{period}"

      case stats[{:key, from, to, :active, phase}] do
        nil ->
          "#{label}   記録なし（あと20件）"

        s ->
          remaining = if s.n < 20, do: "あと#{20 - s.n}件", else: "20件到達"
          percent = Float.round(100 * s.slow / s.n, 1)

          "#{label}   #{s.n}件   中央値 #{s.p50} ms   P95 #{s.p95} ms   300 ms以上 #{s.slow}件 (#{percent}%)  #{remaining}"
      end
    end
  end

  defp save_label do
    case InputLag.save_status() do
      :unknown -> "記録待ち"
      :pending -> "保存待ち"
      :retry -> "再試行待ち"
      :failed -> "保存失敗"
      :saved -> "保存済み"
    end
  end

  def draw(seen, responses \\ false) do
    {heading, lines, button} =
      if responses do
        {mode, stats} = InputLag.measurement_transitions()
        range = if mode == :measuring, do: "計測開始後の直近256入力", else: "直近256入力"
        {"#{range}のキー遷移（通常点灯・計測機能の起動から）", response_lines(stats), "更新比較"}
      else
        {"更新比較   今回 / 前の版    初画面まで・入力応答（#{save_label()}）", RuntimeHistory.lines(), "キー応答"}
      end

    {top, spacing} = if responses, do: {313, 24}, else: {325, 32}

    [
      Draw.text(427, 62, :mc, :jp16, 0xEEEEEE, "#{progress(seen)}   四隅・上段キー・蓋・姿勢（灰色は未確認）"),
      for {group, row} <- Enum.with_index(@groups), {label, key} <- Enum.with_index(group) do
        {title, value} = label
        color = if MapSet.member?(seen, value), do: 0x52E897, else: 0x939BA6

        Draw.text(
          div(854 * (2 * key + 1), 2 * length(group)),
          100 + row * 37,
          :mc,
          :jp20,
          color,
          title
        )
      end,
      Draw.text(
        32,
        218,
        :ml,
        :jp16,
        0xFFFFFF,
        "#{previous()}   起動後 #{trunc(InputLag.uptime_s())} 秒"
      ),
      Draw.text(32, 250, :ml, :jp16, 0xBBBBBB, last_event()),
      Draw.text(32, 292, :ml, :jp16, 0x66CCFF, heading),
      for(
        {line, i} <- Enum.with_index(lines),
        do: Draw.text(32, top + i * spacing, :ml, :jp16, 0xFFFFFF, line)
      ),
      Draw.rrect(110, 400, 190, 66, 8, 0x234567),
      Draw.text(205, 432, :mc, :jp20, 0xFFFFFF, button),
      if(responses,
        do: [
          Draw.rrect(554, 400, 190, 66, 8, 0x234567),
          Draw.text(649, 432, :mc, :jp20, 0xFFFFFF, "新規計測 → ホーム")
        ],
        else: []
      ),
      Draw.rrect(320, 400, 214, 66, 8, 0x234567),
      Draw.text(427, 432, :mc, :jp20, 0xFFFFFF, "診断を終了")
    ]
  end

  defp previous do
    case GenServer.call(PowerLog, :previous_exit, 150) do
      text when text in ["", "前回: unknown"] -> "前回終了理由不明"
      "前回: ungraceful " <> reason -> "前回は終了処理未完了 " <> reason
      text -> text
    end
  catch
    :exit, _ -> "前回終了理由不明"
  end

  defp last_event do
    case PowerLog.snapshot(150).events |> Enum.drop_while(fn {_, kind, _} -> kind != "起動" end) do
      [_, {_, kind, text} | _] -> String.slice("前回起動中の最終記録  #{kind} #{text}", 0, 46)
      _ -> "前回の記録なし、または時計の同期待ち"
    end
  catch
    :exit, _ -> "履歴を取得できません"
  end
end

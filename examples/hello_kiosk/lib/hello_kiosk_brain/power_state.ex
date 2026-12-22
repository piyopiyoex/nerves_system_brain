defmodule HelloKioskBrain.PowerState do
  @moduledoc "電圧・5V・充電回路の読み取りから電源状態と履歴しきい値を分類する。"

  @low_thresholds [20, 10]

  @doc "電池・給電状態。満充電は実測電流でなく、5V・充電回路OFF・電圧しきい値からの判定。"
  def classify(%{on_5v: false}, _charger), do: :battery
  def classify(%{on_5v: true}, %{charging: true}), do: :charging

  def classify(%{on_5v: true, mv: mv}, %{charging: false, start_mv: start_mv})
      when is_integer(mv) and is_integer(start_mv) and mv > start_mv,
      do: :full

  def classify(%{on_5v: true}, %{charging: false}), do: :supply
  def classify(_, _), do: :unknown

  @doc "状態変化の履歴テキスト。推定・回路状態を実測値と取り違えない表現にする。"
  def label(:battery), do: "電池駆動"
  def label(:charging), do: "充電回路ON(実電流は未測定)"
  def label(:full), do: "満充電判定(5Vあり・充電停止・電圧しきい値)"
  def label(:supply), do: "5V給電・充電回路OFF"
  def label(:unknown), do: "電源状態不明"

  @doc "電池駆動中に新たに下回った推定残量しきい値を返す。"
  def crossed_low_threshold(previous_pct, pct)
      when is_integer(previous_pct) and is_integer(pct) do
    Enum.filter(@low_thresholds, &(previous_pct > &1 and pct <= &1))
  end

  def crossed_low_threshold(_, _), do: []
end

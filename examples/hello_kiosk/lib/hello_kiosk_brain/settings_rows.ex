defmodule HelloKioskBrain.SettingsRows do
  @moduledoc "設定の表示とタッチ判定で共有する行の配置。"
  @rows [:clock, :wifi, :net, :chg, :dim, :stb, :cam, :fw, :serial, :tcal]
  @visible 8
  def visible, do: @visible

  def layout(offset, charger?) do
    rows = if charger?, do: @rows, else: List.delete(@rows, :chg)
    n = length(rows)
    top = offset |> max(0) |> min(n - @visible)

    visible =
      rows
      |> Enum.slice(top, @visible)
      |> Enum.with_index(fn id, i -> {id, {196, 88 + i * 42, 600, 32}} end)

    %{top: top, count: n, rows: visible}
  end
end

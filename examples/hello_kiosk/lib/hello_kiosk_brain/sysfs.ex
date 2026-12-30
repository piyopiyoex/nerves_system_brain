defmodule HelloKioskBrain.Sysfs do
  @moduledoc false

  # 定期探索では各属性の存在確認を省き、取り外しは読み込み時に判定する。
  def entries(root, prefix) do
    case File.ls(root) do
      {:ok, names} ->
        names |> Enum.filter(&String.starts_with?(&1, prefix)) |> Enum.sort()

      {:error, _} ->
        []
    end
  end
end

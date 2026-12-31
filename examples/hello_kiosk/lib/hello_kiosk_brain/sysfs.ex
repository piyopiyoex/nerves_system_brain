defmodule HelloKioskBrain.Sysfs do
  @moduledoc false

  # USB モードは起動時の DTB で固定される。両ポートで HOST が使えないと
  # 確認できた場合だけ探索を止め、別の DTB や読み出し失敗時は探索を続ける。
  def usb_host_possible?(root \\ "/proc/device-tree/ahb@80080000") do
    not (File.read(Path.join(root, "usb@80080000/dr_mode")) == {:ok, "peripheral\0"} and
           File.read(Path.join(root, "usb@80090000/status")) == {:ok, "disabled\0"})
  end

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

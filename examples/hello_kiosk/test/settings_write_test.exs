defmodule HelloKioskBrain.SettingsWriteTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.Mixer
  @tag :tmp_dir
  test "書き込み失敗後に再保存し、破損データを除外する", %{tmp_dir: dir} do
    path = Path.join(dir, "prefs")
    File.mkdir!(path)
    assert {:error, _} = Mixer.write_settings(path, %{bl_dim: 30})
    File.rmdir!(path)
    assert :ok = Mixer.write_settings(path, %{bl_dim: 30})
    assert %{bl_dim: 30} = Mixer.parse_settings(File.read!(path))
    assert %{} == Mixer.parse_settings("%{bl_dim:")
  end
end

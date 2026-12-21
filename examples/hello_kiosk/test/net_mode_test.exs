defmodule HelloKioskBrain.NetModeTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.NetMode

  test "invalid saved mode values fall back to automatic" do
    assert NetMode.mode_for_setting(0) == :auto
    assert NetMode.mode_for_setting(1) == :wired
    assert NetMode.mode_for_setting(2) == :wifi
    assert NetMode.mode_for_setting(3) == :off
    assert NetMode.mode_for_setting(-1) == :auto
    assert NetMode.mode_for_setting(4) == :auto
    assert NetMode.mode_for_setting(:wired) == :auto
  end

  test "the settings row cycles through every mode" do
    assert NetMode.next_mode(:auto) == :wired
    assert NetMode.next_mode(:wired) == :wifi
    assert NetMode.next_mode(:wifi) == :off
    assert NetMode.next_mode(:off) == :auto
    assert NetMode.next_mode(:unknown) == :wired
  end

  test "automatic enables both supported interfaces and never treats USB NCM as managed" do
    assert NetMode.interface_enabled?(:auto, :wired)
    assert NetMode.interface_enabled?(:auto, :wifi)
    refute NetMode.interface_enabled?(:wired, :wifi)
    refute NetMode.interface_enabled?(:wifi, :wired)
    refute NetMode.interface_enabled?(:off, :wired)
    refute NetMode.interface_enabled?(:auto, :usb_ncm)
  end

  test "mode labels are localized" do
    assert NetMode.label(:auto) == "自動 (有線・Wi-Fi)"
    assert NetMode.label(:wired) == "有線のみ"
    assert NetMode.label(:wifi) == "Wi-Fi のみ"
    assert NetMode.label(:off) == "接続しない"
  end

  test "default interface configuration lookup supports VintageNet string-keyed lists" do
    config = %{type: VintageNetWiFi}
    defaults = [{"usb0", %{type: VintageNetDirect}}, {"wlan0", config}]

    assert NetMode.default_config_from("wlan0", defaults) == {:ok, config}
    assert NetMode.default_config_from("eth0", defaults) == {:error, :missing_config}
    assert NetMode.default_config_from("usb0", defaults) == {:error, :unsupported_interface}
  end

  test "default interface configuration lookup supports maps" do
    config = %{type: VintageNetEthernet}
    assert NetMode.default_config_from("eth0", %{"eth0" => config}) == {:ok, config}
  end
end

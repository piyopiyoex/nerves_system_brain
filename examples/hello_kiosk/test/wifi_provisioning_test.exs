defmodule HelloKioskBrain.WifiProvisioningTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.WifiConfig

  @kv %{"wifi_ssid" => "test network", "wifi_passphrase" => "test-password"}
  @old %{vintage_net_wifi: %{networks: [%{ssid: "saved"}]}, ipv4: %{method: :static}}

  test "初期設定では DHCP と WPA-PSK を使う" do
    assert {:ok, config} = WifiConfig.provision_config(%{ipv4: %{method: :disabled}}, @kv)
    assert config.ipv4.method == :dhcp

    assert [%{ssid: "test network", psk: "test-password", key_mgmt: :wpa_psk}] =
             config.vintage_net_wifi.networks
  end

  test "true の場合だけ保存済みの接続先を置き換える" do
    for force <- [nil, "", "false", "typo"] do
      assert :skip = WifiConfig.provision_config(@old, Map.put(@kv, "wifi_force", force))
    end

    assert {:ok, config} = WifiConfig.provision_config(@old, Map.put(@kv, "wifi_force", "true"))
    assert [%{ssid: "test network"}] = config.vintage_net_wifi.networks
    assert config.ipv4 == @old.ipv4
  end

  test "強制指定でも不正な認証情報は適用しない" do
    for password <- [nil, "", "short"] do
      kv = Map.merge(@kv, %{"wifi_force" => "true", "wifi_passphrase" => password})
      assert {:error, _} = WifiConfig.provision_config(@old, kv)
    end
  end
end

defmodule HelloKioskBrain.WifiWatchTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.WifiWatch

  test "classifies Wi-Fi states without treating disabled mode as a fault" do
    assert WifiWatch.display_for(false, false, false, false) == :off
    assert WifiWatch.display_for(false, true, true, true) == :off
    assert WifiWatch.display_for(true, false, false, false) == :no_dongle
    assert WifiWatch.display_for(true, true, false, false) == :no_link
    assert WifiWatch.display_for(true, true, true, false) == :no_ip
    assert WifiWatch.display_for(true, true, true, true) == :ok
    assert WifiWatch.display_for(true, true, false, true) == :ok
  end

  test "does not log an initial snapshot" do
    assert WifiWatch.transition_event(nil, status()) == nil
  end

  test "records dongle, association, IPv4, and VintageNet route transitions" do
    offline = status()

    assert WifiWatch.transition_event(offline, status(present?: true)) == "Wi-Fi dongleを検出"
    assert WifiWatch.transition_event(offline, status(associated?: true)) == "Wi-Fiに接続"
    assert WifiWatch.transition_event(offline, status(ipv4?: true)) == "Wi-Fi IPv4を取得"

    assert WifiWatch.transition_event(
             status(ipv4?: true, connection: :lan, display: :ok),
             status(ipv4?: true, connection: :internet, display: :ok)
           ) == "VintageNet接続状態 :lan → :internet"
  end

  defp status(overrides \\ []) do
    Map.merge(
      %{
        manager: :vintage_net,
        enabled?: true,
        present?: false,
        associated?: false,
        ipv4?: false,
        connection: :disconnected,
        display: :no_dongle
      },
      Map.new(overrides)
    )
  end
end

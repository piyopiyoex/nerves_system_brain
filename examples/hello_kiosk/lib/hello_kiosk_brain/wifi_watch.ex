defmodule HelloKioskBrain.WifiWatch do
  @moduledoc """
  VintageNetのpropertyを監視し、KioskのWi-Fi状態表示と履歴記録に使う。

  Wi-Fi設定、接続retry、interface lifecycleはVintageNetが管理する。このprocessは
  interface propertyを観測して状態変化を記録し、network daemonやUSB deviceを再起動しない。
  """
  use GenServer

  alias HelloKioskBrain.{NetMode, PowerLog, WifiConfig}

  @compile {:no_warn_undefined, [VintageNet]}

  @ifname "wlan0"
  @poll_ms 5_000
  @status_key {__MODULE__, :status}

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "Kiosk互換の `{state, retry_count}` を返す。VintageNetはretry回数を公開しないため第2値は常に0。"
  def display do
    %{display: state} = status()
    {state, 0}
  end

  @doc "認証情報を含まない最新のVintageNet / Wi-Fi状態を返す。"
  def status do
    :persistent_term.get(@status_key, %{
      manager: :vintage_net,
      enabled?: false,
      present?: false,
      associated?: false,
      ipv4?: false,
      connection: :unknown,
      display: :off
    })
  end

  @doc false
  def display_for(false, _present?, _associated?, _ipv4?), do: :off
  def display_for(true, false, _associated?, _ipv4?), do: :no_dongle
  def display_for(true, true, _associated?, true), do: :ok
  def display_for(true, true, false, false), do: :no_link
  def display_for(true, true, true, false), do: :no_ip

  @doc false
  def transition_event(nil, _current), do: nil

  def transition_event(previous, current) when is_map(previous) and is_map(current) do
    cond do
      previous.enabled? != current.enabled? ->
        if current.enabled?, do: "Wi-Fiを有効化", else: "Wi-Fiを無効化"

      previous.present? != current.present? ->
        if current.present?, do: "Wi-Fi dongleを検出", else: "Wi-Fi dongleが切断"

      previous.associated? != current.associated? ->
        if current.associated?, do: "Wi-Fiに接続", else: "Wi-Fiが切断"

      previous.ipv4? != current.ipv4? ->
        if current.ipv4?, do: "Wi-Fi IPv4を取得", else: "Wi-Fi IPv4を喪失"

      previous.connection != current.connection ->
        "VintageNet接続状態 #{inspect(previous.connection)} → #{inspect(current.connection)}"

      true ->
        nil
    end
  end

  @impl true
  def init(nil) do
    subscribe()
    send(self(), :refresh)
    Process.send_after(self(), :poll, @poll_ms)
    {:ok, %{status: nil}}
  end

  @impl true
  def handle_info(:refresh, state), do: {:noreply, refresh(state)}

  def handle_info(:poll, state) do
    Process.send_after(self(), :poll, @poll_ms)
    {:noreply, refresh(state)}
  end

  def handle_info(
        {VintageNet, ["interface", @ifname, property], _old, _new, _metadata},
        state
      )
      when property in ["present", "connection", "addresses"] do
    {:noreply, refresh(state)}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp refresh(state) do
    current = read_status()

    if event = transition_event(state.status, current) do
      PowerLog.event("Wi-Fi", event)
    end

    :persistent_term.put(@status_key, current)
    %{state | status: current}
  end

  defp read_status do
    enabled? = NetMode.enabled?(:wifi)
    present? = interface_present?()
    associated? = enabled? and present? and WifiConfig.connected_ssid() != nil
    ipv4? = enabled? and present? and has_ipv4_address?()
    connection = vintage_property(["interface", @ifname, "connection"], :unknown)

    %{
      manager: :vintage_net,
      enabled?: enabled?,
      present?: present?,
      associated?: associated?,
      ipv4?: ipv4?,
      connection: connection || :unknown,
      display: display_for(enabled?, present?, associated?, ipv4?)
    }
  rescue
    _ ->
      %{
        manager: :vintage_net,
        enabled?: false,
        present?: false,
        associated?: false,
        ipv4?: false,
        connection: :unknown,
        display: :off
      }
  end

  defp interface_present? do
    case vintage_property(["interface", @ifname, "present"], :unknown) do
      value when is_boolean(value) -> value
      _ -> File.exists?("/sys/class/net/#{@ifname}")
    end
  end

  defp has_ipv4_address? do
    vintage_property(["interface", @ifname, "addresses"], [])
    |> Enum.any?(fn
      %{family: :inet} -> true
      _ -> false
    end)
  rescue
    _ -> false
  end

  defp vintage_property(path, default) do
    VintageNet.get(path, default)
  rescue
    _ -> default
  catch
    :exit, _ -> default
  end

  defp subscribe do
    VintageNet.subscribe(["interface", @ifname])
  rescue
    _ -> :ok
  catch
    :exit, _ -> :ok
  end
end

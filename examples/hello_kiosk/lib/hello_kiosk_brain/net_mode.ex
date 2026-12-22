defmodule HelloKioskBrain.NetMode do
  @moduledoc """
  VintageNet が管理するホスト向けネットワークの接続モードを管理する。

  モードの対象は USB Ethernet (`eth0`) と USB Wi-Fi (`wlan0`) とする。
  NCM 用 `usb0` はどのモードでも変更せず、開発用の直接接続を維持する。
  interface 設定と Wi-Fi 認証情報は VintageNet の永続化 backend に保存する。
  """
  use GenServer
  require Logger

  alias HelloKioskBrain.Mixer

  @compile {:no_warn_undefined, [VintageNet, VintageNet.Persistence]}

  @modes [:auto, :wired, :wifi, :off]
  @managed_interfaces [{"eth0", :wired}, {"wlan0", :wifi}]

  def start_link(_opts \\ []), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  def modes, do: @modes

  @doc "選択中のモードを返す。保存値が不正な場合は自動モードにする。"
  def mode, do: mode_for_setting(Mixer.get_setting(:net_mode, 0))

  @doc false
  def mode_for_setting(index) when is_integer(index) and index >= 0 and index < length(@modes),
    do: Enum.at(@modes, index)

  def mode_for_setting(_), do: :auto

  @doc "ネットワークモードの画面表示名を返す。"
  def label(:auto), do: "自動 (有線・Wi-Fi)"
  def label(:wired), do: "有線のみ"
  def label(:wifi), do: "Wi-Fi のみ"
  def label(:off), do: "接続しない"
  def label(_), do: label(:auto)

  @doc false
  def interface_enabled?(:auto, kind), do: kind in [:wired, :wifi]
  def interface_enabled?(:wired, :wired), do: true
  def interface_enabled?(:wifi, :wifi), do: true
  def interface_enabled?(_mode, _kind), do: false

  @doc "設定画面で次に選択するモードを返す。"
  def next_mode(mode) do
    index = Enum.find_index(@modes, &(&1 == mode)) || 0
    Enum.at(@modes, rem(index + 1, length(@modes)))
  end

  @doc "現在のモードで interface 種別を有効にするか返す。"
  def enabled?(kind), do: interface_enabled?(mode(), kind)

  @doc "利用者が選んだモードを適用中なら `true` を返す。"
  def busy? do
    if Process.whereis(__MODULE__), do: GenServer.call(__MODULE__, :busy?), else: false
  catch
    :exit, _ -> true
  end

  @doc "管理対象 interface の保存済み設定、または firmware の既定設定を返す。"
  def interface_config(ifname) when ifname in ["eth0", "wlan0"] do
    case persisted_config(ifname) do
      {:ok, config} when is_map(config) ->
        if usable_config?(ifname, config), do: {:ok, config}, else: default_config(ifname)

      _ ->
        default_config(ifname)
    end
  end

  def interface_config(_), do: {:error, :unsupported_interface}

  @doc false
  def default_config_from(ifname, configs) when ifname in ["eth0", "wlan0"] do
    config =
      cond do
        is_list(configs) ->
          case List.keyfind(configs, ifname, 0) do
            {^ifname, config} -> config
            _ -> nil
          end

        is_map(configs) ->
          Map.get(configs, ifname)

        true ->
          nil
      end

    if is_map(config), do: {:ok, config}, else: {:error, :missing_config}
  end

  def default_config_from(_, _), do: {:error, :unsupported_interface}

  @doc "モードを非同期で適用し、進捗を `result/0` から返す。"
  def set(mode) when mode in @modes, do: GenServer.call(__MODULE__, {:set, mode})
  def set(_), do: {:error, :mode}

  @doc "直近のモード適用結果を返す。"
  def result do
    if Process.whereis(__MODULE__), do: GenServer.call(__MODULE__, :result), else: nil
  catch
    :exit, _ -> nil
  end

  @doc "設定画面のモード行に表示する状態を返す。"
  def row_text do
    case result() do
      {:pending, target} -> "#{label(target)} を変更中…"
      {:error, message} -> "変更失敗: #{message}"
      _ -> label(mode())
    end
  end

  @impl true
  def init(nil) do
    subscribe_to_presence()
    mode = mode()
    if mode != :auto, do: send(self(), :apply_saved_mode)
    {:ok, %{mode: mode, pending: nil, result: nil}}
  end

  @impl true
  def handle_call(:busy?, _from, state), do: {:reply, state.pending != nil, state}
  def handle_call(:result, _from, state), do: {:reply, state.result, state}

  def handle_call({:set, _mode}, _from, %{pending: pending} = state) when pending != nil,
    do: {:reply, {:error, :busy}, state}

  def handle_call({:set, mode}, _from, %{mode: mode} = state) do
    {:reply, :ok, %{state | result: {:ok, label(mode)}}}
  end

  def handle_call({:set, target}, _from, state) do
    send(self(), {:apply_mode, target, state.mode, true})
    {:reply, :ok, %{state | pending: target, result: {:pending, target}}}
  end

  @impl true
  def handle_info(:apply_saved_mode, state) do
    case apply_mode(state.mode) do
      :ok ->
        {:noreply, state}

      {:error, _reason} ->
        Logger.warning("NetMode: startup apply failed")
        {:noreply, %{state | result: {:error, "起動時の適用に失敗"}}}
    end
  end

  def handle_info({:apply_mode, target, previous, save?}, state) do
    case apply_mode(target) do
      :ok ->
        if save?, do: Mixer.put_setting(:net_mode, Enum.find_index(@modes, &(&1 == target)))
        {:noreply, %{state | mode: target, pending: nil, result: {:ok, label(target)}}}

      {:error, _reason} ->
        _ = apply_mode(previous)
        message = "一部の interface を切り替えられませんでした"
        Logger.warning("NetMode: #{message}")
        {:noreply, %{state | pending: nil, result: {:error, message}}}
    end
  end

  def handle_info({VintageNet, ["interface", ifname, "present"], _old, true, _metadata}, state)
      when ifname in ["eth0", "wlan0"] and state.pending == nil do
    kind = if ifname == "eth0", do: :wired, else: :wifi

    case apply_interface(ifname, interface_enabled?(state.mode, kind)) do
      :ok ->
        {:noreply, state}

      {:error, _reason} ->
        Logger.warning("NetMode: hotplug apply failed for #{ifname}")
        {:noreply, state}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp subscribe_to_presence do
    for {ifname, _kind} <- @managed_interfaces do
      VintageNet.subscribe(["interface", ifname, "present"])
    end
  rescue
    _ -> :ok
  catch
    :exit, _ -> :ok
  end

  defp apply_mode(mode) do
    Enum.reduce_while(@managed_interfaces, :ok, fn {ifname, kind}, :ok ->
      case apply_interface(ifname, interface_enabled?(mode, kind)) do
        :ok -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end)
  rescue
    exception -> {:error, {:exception, Exception.message(exception)}}
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  defp apply_interface(ifname, enabled?) do
    if present?(ifname) do
      if enabled? do
        with {:ok, config} <- interface_config(ifname),
             :ok <- VintageNet.configure(ifname, config, persist: false) do
          :ok
        else
          {:error, reason} -> {:error, {ifname, reason}}
          other -> {:error, {ifname, other}}
        end
      else
        case VintageNet.deconfigure(ifname, persist: false) do
          :ok -> :ok
          {:error, reason} -> {:error, {ifname, reason}}
          other -> {:error, {ifname, other}}
        end
      end
    else
      # VintageNet は新しく認識した interface を保存済み/既定設定で起動する。
      # hotplug 時に上の購読通知から選択中のモードを適用し直す。
      :ok
    end
  rescue
    exception -> {:error, {ifname, Exception.message(exception)}}
  catch
    :exit, reason -> {:error, {ifname, reason}}
  end

  defp present?(ifname), do: File.exists?("/sys/class/net/#{ifname}")

  defp persisted_config(ifname) do
    VintageNet.Persistence.call(:load, [ifname])
  rescue
    _ -> {:error, :persistence_unavailable}
  catch
    :exit, reason -> {:error, reason}
  end

  defp default_config(ifname) do
    configs =
      Application.get_env(:vintage_net, :default_config) ||
        Application.get_env(:vintage_net, :config, [])

    default_config_from(ifname, configs)
  end

  defp usable_config?("eth0", %{type: VintageNetEthernet}), do: true
  defp usable_config?("wlan0", %{type: VintageNetWiFi}), do: true
  defp usable_config?(_, _), do: false
end

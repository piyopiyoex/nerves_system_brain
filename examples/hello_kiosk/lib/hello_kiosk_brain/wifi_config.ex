defmodule HelloKioskBrain.WifiConfig do
  @moduledoc """
  Wi-Fi profile editor for the Nerves Kiosk, backed by VintageNet.

  Unlike the upstream standalone Kiosk, this implementation does *not* modify
  `/etc/wpa_supplicant.conf`, kill `wpa_supplicant`, or reset the USB bus.
  VintageNet owns persistence and interface life cycle.

  New configurations are applied without persistence first. If a Wi-Fi dongle
  is present, the application verifies association and an IPv4 address for up
  to 90 seconds. Only a verified configuration is persisted; failures revert
  the previous running configuration. If no Wi-Fi interface exists, the new
  profile is saved for when one is plugged in, without claiming verification.
  最後の接続先を削除するときは、空の一覧を接続確認なしで保存する。

  Passwords are never returned by `list/0` and are never logged. Leaving a
  password blank when editing a saved profile preserves the existing PSK.
  """
  use GenServer
  require Logger

  alias HelloKioskBrain.NetMode

  # nerves_pack provides these on target.
  @compile {:no_warn_undefined, [VintageNet, VintageNet.Persistence, Nerves.Runtime.KV]}

  @ifname "wlan0"
  @max_networks 6
  @verify_ms 90_000

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil), do: {:ok, %{result: nil, pending: nil}}

  @doc "Maximum number of profiles shown in the built-in UI."
  def max_networks, do: @max_networks

  @doc "List profiles with blank passwords so saved credentials are not displayed."
  def list do
    profiles()
    |> Enum.with_index()
    |> Enum.map(fn {n, idx} ->
      %{idx: idx, ssid: Map.get(n, :ssid, ""), psk: "", priority: Map.get(n, :priority, 0)}
    end)
  end

  @doc "Read the currently associated SSID, if available."
  def connected_ssid do
    case System.cmd("/usr/bin/iw", ["dev", @ifname, "link"], stderr_to_stdout: true) do
      {out, 0} ->
        case Regex.run(~r/^\s*SSID: (.+)$/m, out) do
          [_, ssid] -> String.trim(ssid)
          _ -> nil
        end

      _ ->
        nil
    end
  rescue
    _ -> nil
  end

  @doc "Last asynchronous validation result for the settings page."
  def result do
    if Process.whereis(__MODULE__), do: GenServer.call(__MODULE__, :result)
  end

  @doc "Validate WPA2-PSK SSID / passphrase for this on-device editor."
  def validate(ssid, psk) when is_binary(ssid) and is_binary(psk) do
    cond do
      not printable?(ssid) or not printable?(psk) -> {:error, :chars}
      byte_size(ssid) not in 1..32 -> {:error, :ssid}
      byte_size(psk) not in 8..63 -> {:error, :pw}
      true -> :ok
    end
  end

  def validate(_, _), do: {:error, :chars}

  @doc "Add or edit a Wi-Fi profile using VintageNet, with connection rollback."
  def save_and_apply(idx, ssid, psk), do: GenServer.call(__MODULE__, {:save, idx, ssid, psk})

  @doc "保存済みの接続先を削除する。最後の1件も削除できる。"
  def delete_and_apply(idx), do: GenServer.call(__MODULE__, {:delete, idx})

  @impl true
  def handle_call(:result, _from, state), do: {:reply, state.result, state}

  def handle_call(_edit, _from, %{pending: pending} = state) when pending != nil,
    do: {:reply, {:error, :busy}, state}

  def handle_call({:save, idx, ssid, psk}, _from, state),
    do: reply_to_edit(save(idx, ssid, psk), state)

  def handle_call({:delete, idx}, _from, state),
    do: reply_to_edit(delete(idx), state)

  defp save(idx, ssid, psk) do
    with {:ok, old} <- current_config(),
         old_profiles = networks(old),
         :ok <- check_index(idx, old_profiles),
         :ok <- check_capacity(idx, old_profiles),
         {:ok, profile} <- new_profile(idx, old_profiles, ssid, psk),
         updated = replace_profile(old_profiles, idx, profile) do
      start_update(old, updated, {:ssid, ssid})
    end
  end

  defp delete(idx) do
    with {:ok, old} <- current_config(),
         prev = networks(old),
         :ok <- check_existing_index(idx, prev),
         removed <- Enum.at(prev, idx),
         updated = List.delete_at(prev, idx) do
      start_update(old, updated, {:deleted, Map.get(removed, :ssid, "")})
    end
  end

  defp new_profile(idx, prev, ssid, psk) do
    previous = if is_integer(idx), do: Enum.at(prev, idx), else: nil

    # A blank password means "keep existing credentials". Do not downgrade
    # existing WPA3/EAP profiles or expose their secrets to the UI.
    cond do
      previous != nil and psk == "" ->
        if previous[:ssid] == ssid, do: {:ok, previous}, else: {:error, :pw}

      true ->
        with :ok <- validate(ssid, psk) do
          {:ok,
           (previous || %{})
           |> Map.put(:ssid, ssid)
           |> Map.put(:key_mgmt, :wpa_psk)
           |> Map.put(:psk, psk)
           |> Map.put(:priority, 20)
           |> Map.delete(:sae_password)}
        end
    end
  end

  defp check_index(nil, _prev), do: :ok
  defp check_index(idx, prev), do: check_existing_index(idx, prev)

  defp check_existing_index(idx, prev)
       when is_integer(idx) and idx >= 0 and idx < length(prev), do: :ok

  defp check_existing_index(_, _), do: {:error, :range}

  defp check_capacity(nil, prev) when length(prev) >= @max_networks, do: {:error, :full}
  defp check_capacity(_, _), do: :ok

  defp replace_profile(prev, nil, profile), do: prev ++ [profile]
  defp replace_profile(prev, idx, profile), do: List.replace_at(prev, idx, profile)

  defp profiles do
    case current_config() do
      {:ok, config} -> networks(config)
      _ -> []
    end
  end

  defp networks(config) do
    case Map.get(config, :vintage_net_wifi) do
      %{networks: profiles} when is_list(profiles) -> profiles
      _ -> []
    end
  end

  defp current_config do
    if NetMode.enabled?(:wifi) do
      {:ok, VintageNet.get_configuration(@ifname)}
    else
      NetMode.interface_config(@ifname)
    end
  rescue
    e -> {:error, {:vintage_net_unavailable, Exception.message(e)}}
  catch
    :exit, reason -> {:error, {:vintage_net_unavailable, reason}}
  end

  @doc "起動時に microSD 書き込み時の Wi-Fi 設定を取り込む。"
  def provision do
    kv = Nerves.Runtime.KV.get_all()

    with ssid when is_binary(ssid) and ssid != "" <- kv["wifi_ssid"],
         {:ok, old} <- NetMode.interface_config(@ifname),
         {:ok, config} <- provision_config(old, kv) do
      result =
        if NetMode.enabled?(:wifi),
          do: VintageNet.configure(@ifname, config),
          else: persist_config(config)

      if result != :ok, do: Logger.warning("Wi-Fi 初期設定の適用に失敗しました")
    else
      {:error, _} -> Logger.warning("Wi-Fi 初期設定を読み込めませんでした")
      _ -> :ok
    end
  rescue
    _ -> Logger.warning("Wi-Fi 初期設定を適用できませんでした")
  catch
    :exit, _ -> Logger.warning("Wi-Fi 初期設定を適用できませんでした")
  end

  @doc false
  def provision_config(old, kv) do
    if networks(old) == [] or kv["wifi_force"] == "true" do
      with {:ok, profile} <- new_profile(nil, [], kv["wifi_ssid"], kv["wifi_passphrase"]) do
        {:ok, with_profiles(old, [profile])}
      end
    else
      :skip
    end
  end

  defp with_profiles(old, profiles) do
    config =
      old
      |> Map.put(:type, VintageNetWiFi)
      |> Map.put_new(:ipv4, %{method: :dhcp})
      |> Map.put(
        :vintage_net_wifi,
        Map.put(Map.get(old, :vintage_net_wifi) || %{}, :networks, profiles)
      )

    case {profiles, networks(old), config.ipv4} do
      {[_ | _], [], %{method: :disabled}} -> %{config | ipv4: %{method: :dhcp}}
      _ -> config
    end
  end

  defp start_update(old, profiles, target) do
    config = with_profiles(old, profiles)

    cond do
      NetMode.busy?() ->
        {:error, :busy}

      profiles == [] and NetMode.enabled?(:wifi) ->
        delete_last_active_profile(old, config)

      NetMode.enabled?(:wifi) ->
        start_active_update(old, config, target)

      true ->
        case persist_config(config) do
          :ok -> {:saved, "Wi-Fi 設定を保存しました (現在は無効です)"}
          {:error, _} -> {:error, :save_failed}
        end
    end
  end

  defp delete_last_active_profile(old, config) do
    with :ok <- apply_config(config),
         :ok <- persist_config(config) do
      {:saved, "Wi-Fi の接続先をすべて削除しました"}
    else
      {:error, _} ->
        {:error, message} = restore(%{old: old}, "Wi-Fi の接続先を削除できませんでした")
        {:error, {:delete_failed, message}}
    end
  end

  defp start_active_update(old, config, target) do
    present? = File.exists?("/sys/class/net/#{@ifname}")

    case apply_config(config) do
      :ok ->
        label =
          case target do
            {:ssid, ssid} -> "Wi-Fi「#{ssid}」を確認しています…"
            {:deleted, ssid} -> "Wi-Fi「#{ssid}」の削除を確認しています…"
          end

        pending = %{
          old: old,
          target: target,
          present?: present?,
          deadline: System.monotonic_time(:millisecond) + @verify_ms
        }

        {:ok, pending, label}

      {:error, _} = error ->
        apply_config(old)
        error
    end
  end

  defp reply_to_edit({:ok, pending, label}, state) do
    delay = if pending.present?, do: 1_000, else: 0
    Process.send_after(self(), :verify, delay)
    {:reply, :ok, %{state | result: {:pending, label}, pending: pending}}
  end

  defp reply_to_edit({:saved, message}, state),
    do: {:reply, :ok, %{state | result: {:ok, message}, pending: nil}}

  defp reply_to_edit({:error, _} = error, state), do: {:reply, error, state}

  @impl true
  def handle_info(:verify, %{pending: pending} = state) do
    cond do
      not pending.present? and not File.exists?("/sys/class/net/#{@ifname}") ->
        finish(state, persist(pending, " (Wi-Fi 機器なし・未確認)"))

      associated?(pending.target) and has_ipv4?() ->
        finish(state, persist(pending, " (接続確認済み)"))

      System.monotonic_time(:millisecond) >= pending.deadline ->
        finish(state, restore(pending, "接続を確認できませんでした"))

      true ->
        Process.send_after(self(), :verify, 1_000)
        {:noreply, state}
    end
  end

  defp finish(state, result), do: {:noreply, %{state | pending: nil, result: result}}

  defp persist(pending, suffix) do
    # Interface.configure/3 skips unchanged configurations, including persistence.
    # Save the normalized, active configuration through VintageNet's configured backend.
    with {:ok, config} <- current_config(),
         :ok <- VintageNet.Persistence.call(:save, [@ifname, config]) do
      {:ok, "Wi-Fi の設定を保存しました" <> suffix}
    else
      _ -> restore(pending, "保存に失敗しました")
    end
  rescue
    _ -> restore(pending, "保存に失敗しました")
  catch
    :exit, _ -> restore(pending, "保存に失敗しました")
  end

  defp persist_config(config) do
    case VintageNet.Persistence.call(:save, [@ifname, config]) do
      :ok -> :ok
      _ -> {:error, :save_failed}
    end
  rescue
    _ -> {:error, :save_failed}
  catch
    :exit, _ -> {:error, :save_failed}
  end

  defp restore(pending, message) do
    case apply_config(pending.old) do
      :ok ->
        {:error, message <> "。元の設定を適用しました"}

      _ ->
        Logger.warning("WifiConfig: could not reapply the previous configuration")
        {:error, message <> "。元の設定への復旧に失敗しました"}
    end
  end

  defp apply_config(config) do
    case VintageNet.configure(@ifname, config, persist: false) do
      :ok -> :ok
      _ -> {:error, :configure_failed}
    end
  rescue
    _ -> {:error, :vintage_net_unavailable}
  catch
    :exit, _ -> {:error, :vintage_net_unavailable}
  end

  defp associated?({:ssid, ssid}), do: connected_ssid() == ssid

  defp associated?({:deleted, ssid}) do
    connected = connected_ssid()
    connected != nil and connected != ssid
  end

  defp has_ipv4? do
    case :inet.getifaddrs() do
      {:ok, ifaces} ->
        case List.keyfind(ifaces, String.to_charlist(@ifname), 0) do
          {_, options} ->
            Enum.any?(options, fn
              {:addr, {a, b, c, d}}
              when a in 1..223 and b in 0..255 and c in 0..255 and d in 0..255 ->
                {a, b} != {169, 254} and a != 127

              _ ->
                false
            end)

          nil ->
            false
        end

      _ ->
        false
    end
  end

  defp printable?(s),
    do: s |> :binary.bin_to_list() |> Enum.all?(&(&1 in 0x20..0x7E and &1 != ?"))
end

defmodule HelloKioskBrain.BrainClock do
  @moduledoc """
  PW-SH6 の時計。System の `brain-rtc` が CE/JST 起点の変換とレジスタの所有権を確認する。
  RTC 書き込みを有効にした機体では手動設定と同期が確認された NTP 更新を保存する。
  """
  use GenServer
  require Logger

  # NervesPack supplies NervesTime on the target.
  @compile {:no_warn_undefined, NervesTime}
  @rtc "/usr/bin/brain-rtc"
  @min_valid 1_704_067_200
  # ARMv5 の既存時刻復元 helper と同じ上限を使う。
  @max_valid 2_147_483_647
  @write_interval 600

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "設定可能な UNIX 秒かどうかを判定する。"
  def valid_epoch?(epoch),
    do: is_integer(epoch) and epoch >= @min_valid and epoch < @max_valid

  @doc "Linux 時計を日本時間で返す。時刻補正が BEAM に反映されるまでの遅れを避ける。"
  def local_time(epoch \\ System.os_time(:second)) do
    if valid_epoch?(epoch), do: :calendar.system_time_to_universal_time(epoch + 9 * 3600, :second)
  end

  @doc "RTC の UNIX 秒を読む。未設定とレジスタへのアクセス失敗を区別する。"
  def read_rtc do
    System.cmd(@rtc, ["read"], stderr_to_stdout: true) |> decode_rtc()
  rescue
    _ -> {:error, :unavailable}
  end

  @doc false
  def decode_rtc({output, 0}) do
    with {epoch, ""} <- Integer.parse(String.trim(output)),
         true <- valid_epoch?(epoch) do
      {:ok, epoch}
    else
      _ -> {:error, :invalid_rtc_output}
    end
  end

  def decode_rtc({output, 1}) do
    case String.trim(output) do
      "brain-rtc: clock unset" ->
        {:error, :clock_unset}

      "brain-rtc: seconds register unavailable" ->
        {:error, :register_unavailable}

      "brain-rtc: PW-SH6 with the kernel RTC disabled is required" ->
        {:error, :unsupported_target}

      "brain-rtc: lock:" <> _ ->
        {:error, :lock_failed}

      _ ->
        {:error, {:exit_status, 1}}
    end
  end

  def decode_rtc({_, status}), do: {:error, {:exit_status, status}}

  @doc "NTP の同期状態を返す。サービス停止中は不明とする。"
  def ntp_status do
    if NervesTime.synchronized?(), do: :synced, else: :unsynced
  catch
    _, _ -> :unknown
  end

  @doc "NTP 同期を優先し、未同期なら今回の起動中に時計を合わせた方法を返す。"
  def calendar_status do
    case ntp_status() do
      :unsynced -> GenServer.call(__MODULE__, :clock_source)
      status -> status
    end
  catch
    _, _ -> :unknown
  end

  @doc "SSH で受け取った PC 時刻を Linux 時計だけに反映する。"
  def sync_from_host(epoch) do
    if valid_epoch?(epoch) and Application.get_env(:hello_kiosk_brain, :target) == :brain do
      GenServer.call(__MODULE__, {:sync_from_host, epoch}, 8_000)
    else
      {:error, :invalid_host_time}
    end
  end

  @doc false
  def host_action(ntp, rtc, now, epoch) do
    cond do
      ntp == :synced -> :ntp_synced
      ntp != :unsynced -> :ntp_unknown
      rtc -> :rtc_writes_enabled
      abs(now - epoch) <= 2 -> :already_close
      true -> :adjust
    end
  end

  def diagnostics do
    %{
      linux_epoch: System.os_time(:second),
      rtc: read_rtc(),
      rtc_writes: rtc_writes_enabled?(),
      ntp: ntp_status()
    }
  end

  @doc "Linux 時計を設定する。実験用の設定を有効にすると RTC にも保存する。"
  def set_time(epoch) do
    cond do
      not valid_epoch?(epoch) ->
        {:error, :out_of_range}

      Application.get_env(:hello_kiosk_brain, :target) != :brain ->
        {:error, :unsupported_target}

      true ->
        GenServer.call(__MODULE__, {:set_time, epoch})
    end
  end

  def rtc_writes_enabled?,
    do: Application.get_env(:hello_kiosk_brain, :rtc_writes_enabled, false)

  @doc "STR に入る前に、Linux 時刻から RTC への定期書き込みを止める。"
  def suspend, do: GenServer.call(__MODULE__, :suspend, 5_000)

  @doc "STR 復帰後に RTC から Linux 時刻を復元し、RTC 更新を再開する。"
  def resume, do: GenServer.call(__MODULE__, :resume, 10_000)

  @impl true
  def init(_) do
    if rtc_writes_enabled?(), do: send(self(), :subscribe)
    {:ok, %{last_write: nil, paused?: false}}
  end

  @impl true
  def handle_call(:clock_source, _, state),
    do: {:reply, Map.get(state, :source, :unsynced), state}

  def handle_call({:sync_from_host, epoch}, _, state) do
    result =
      case host_action(ntp_status(), rtc_writes_enabled?(), System.os_time(:second), epoch) do
        :adjust -> correct_time(epoch)
        other -> other
      end

    next = if result in [:ok, :already_close], do: Map.put(state, :source, :host), else: state
    {:reply, result, next}
  end

  def handle_call({:set_time, epoch}, _from, state) do
    result =
      with :ok <- correct_time(epoch) do
        if rtc_writes_enabled?() do
          case write_rtc(epoch) do
            :ok -> :ok
            error -> {:error, {:rtc, error}}
          end
        else
          :ok
        end
      end

    last_write =
      if result == :ok and rtc_writes_enabled?(), do: monotonic(), else: state.last_write

    state = if result == :ok, do: Map.put(state, :source, :manual), else: state
    {:reply, result, %{state | last_write: last_write}}
  end

  def handle_call(:suspend, _from, state),
    do: {:reply, :ok, %{state | paused?: true}}

  def handle_call(:resume, _from, state) do
    result =
      case read_rtc() do
        {:ok, epoch} when epoch >= @min_valid and epoch < @max_valid ->
          set_linux_time(epoch)

        {:ok, _epoch} ->
          {:error, :invalid_rtc_epoch}

        error ->
          {:error, {:rtc_read, error}}
      end

    last_write =
      if result == :ok and rtc_writes_enabled?(), do: monotonic(), else: state.last_write

    {:reply, result, %{state | last_write: last_write, paused?: false}}
  end

  @impl true
  def handle_info(:subscribe, state) do
    NervesTime.subscribe()
    {:noreply, state}
  catch
    :exit, _ -> {:noreply, state}
  end

  def handle_info(
        {:nerves_time, :sync_status, %{synchronized?: true}},
        %{paused?: false} = state
      ),
      do: {:noreply, %{state | last_write: sync_rtc(state.last_write)}}

  def handle_info({:nerves_time, event, %{stratum: stratum}}, %{paused?: false} = state)
      when event in [:sync_acquired, :sync_updated] and stratum in 1..4,
      do: {:noreply, %{state | last_write: sync_rtc(state.last_write)}}

  def handle_info(_, state), do: {:noreply, state}

  defp sync_rtc(last_write) do
    now = monotonic()
    epoch = System.os_time(:second)

    with true <- rtc_writes_enabled?(),
         true <- is_nil(last_write) or now - last_write >= @write_interval,
         true <- valid_epoch?(epoch),
         true <- rtc_needs_update?(epoch, read_rtc()) do
      case write_rtc(epoch) do
        :ok ->
          now

        _ ->
          Logger.warning("BrainClock: RTC sync failed")
          last_write
      end
    else
      _ -> last_write
    end
  end

  @doc false
  def rtc_needs_update?(epoch, {:ok, rtc_epoch}), do: abs(rtc_epoch - epoch) > 2
  def rtc_needs_update?(_, {:error, :clock_unset}), do: true
  def rtc_needs_update?(_, _), do: false

  defp monotonic, do: System.monotonic_time(:second)

  # NervesTime は設定された RTC にも書き込む。FileTime 以外は従来どおり別途制御する。
  @doc false
  def correction(epoch, rtc) when rtc in [nil, NervesTime.FileTime] do
    {:file_time, epoch |> DateTime.from_unix!() |> DateTime.to_naive()}
  end

  def correction(epoch, {NervesTime.FileTime, _}), do: correction(epoch, NervesTime.FileTime)
  def correction(_, _), do: :linux_only

  defp correct_time(epoch) do
    case correction(epoch, Application.get_env(:nerves_time, :rtc)) do
      {:file_time, utc} ->
        case NervesTime.set_system_time(utc) do
          :ok -> :ok
          :error -> {:error, :date_unavailable}
        end

      :linux_only ->
        set_linux_time(epoch)
    end
  catch
    :exit, _ -> {:error, :date_unavailable}
  end

  defp set_linux_time(epoch) do
    case System.cmd("/bin/date", ["-u", "-s", "@#{epoch}"], stderr_to_stdout: true) do
      {_, 0} -> :ok
      {_, rc} -> {:error, {:date_rc, rc}}
    end
  rescue
    _ -> {:error, :date_unavailable}
  end

  defp write_rtc(epoch) do
    case System.cmd(@rtc, ["write", Integer.to_string(epoch)], stderr_to_stdout: true) do
      {_, 0} -> :ok
      {_, rc} -> {:exit_status, rc}
    end
  rescue
    _ -> :unavailable
  end
end

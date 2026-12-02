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

  @doc "Read the hardware clock as UNIX seconds."
  def read_rtc do
    case System.cmd(@rtc, ["read"], stderr_to_stdout: true) do
      {output, 0} ->
        case Integer.parse(String.trim(output)) do
          {epoch, ""} -> {:ok, epoch}
          _ -> {:error, :invalid_rtc_output}
        end

      {_, status} ->
        {:error, {:exit_status, status}}
    end
  rescue
    _ -> {:error, :unavailable}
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

  @impl true
  def init(_) do
    if rtc_writes_enabled?(), do: send(self(), :subscribe)
    {:ok, nil}
  end

  @impl true
  def handle_call({:set_time, epoch}, _from, last_write) do
    result =
      with :ok <- set_linux_time(epoch) do
        if rtc_writes_enabled?() do
          case write_rtc(epoch) do
            :ok -> :ok
            error -> {:error, {:rtc, error}}
          end
        else
          :ok
        end
      end

    now = if result == :ok and rtc_writes_enabled?(), do: monotonic(), else: last_write
    {:reply, result, now}
  end

  @impl true
  def handle_info(:subscribe, last_write) do
    NervesTime.subscribe()
    {:noreply, last_write}
  catch
    :exit, _ -> {:noreply, last_write}
  end

  def handle_info({:nerves_time, :sync_status, %{synchronized?: true}}, last_write),
    do: {:noreply, sync_rtc(last_write)}

  def handle_info({:nerves_time, event, %{stratum: stratum}}, last_write)
      when event in [:sync_acquired, :sync_updated] and stratum in 1..4,
      do: {:noreply, sync_rtc(last_write)}

  def handle_info(_, last_write), do: {:noreply, last_write}

  defp sync_rtc(last_write) do
    now = monotonic()
    epoch = System.os_time(:second)

    with true <- is_nil(last_write) or now - last_write >= @write_interval,
         true <- valid_epoch?(epoch),
         true <- rtc_needs_update?(epoch) do
      if write_rtc(epoch) != :ok, do: Logger.warning("BrainClock: RTC sync failed")
      now
    else
      _ -> last_write
    end
  end

  defp rtc_needs_update?(epoch) do
    case read_rtc() do
      {:ok, rtc_epoch} -> abs(rtc_epoch - epoch) > 2
      {:error, {:exit_status, _}} -> true
      {:error, _} -> false
    end
  end

  defp monotonic, do: System.monotonic_time(:second)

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

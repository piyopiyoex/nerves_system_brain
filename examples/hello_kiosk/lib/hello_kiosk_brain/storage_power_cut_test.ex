defmodule HelloKioskBrain.StoragePowerCutTest do
  @moduledoc """
  p4 の書込み中に物理電源を切る手動試験向けの、回数制限付き harness。

  IEx から `start("run-id", 30)` で開始し、checksum 付き record の更新中に電源を切る。
  開始済みの run は boot 後に再開し、指定した回数の再起動後に終了する。
  IEx から明示的に state file を作成しない限り、自動では開始しない。
  """

  use GenServer
  require Logger

  alias HelloKioskBrain.DurableFile

  @path "/data/hello_kiosk/storage_powercut.state"
  @max_power_cuts 30
  @max_writes_per_boot 100
  @min_interval_ms 250
  @max_interval_ms 5_000

  @doc "回数制限付き run を開始する。開始中の再起動は power cut として数える。"
  def start(run_id, power_cuts \\ @max_power_cuts, interval_ms \\ 500) do
    with :ok <- validate_config(run_id, power_cuts, interval_ms),
         :ok <- ensure_not_armed() do
      record = %{
        status: "running",
        run_id: run_id,
        power_cut_limit: power_cuts,
        power_cuts: 0,
        sequence: 0,
        boot_id: boot_id(),
        interval_ms: interval_ms
      }

      with :ok <- write_state(record) do
        GenServer.start(__MODULE__, record, name: __MODULE__)
      end
    end
  end

  @doc "実行中の run を停止し、最後の有効な record を保存する。"
  def stop do
    case Process.whereis(__MODULE__) do
      nil ->
        finish_persisted_run()

      _pid ->
        try do
          GenServer.call(__MODULE__, :stop, :infinity)
        catch
          :exit, {:noproc, _reason} -> finish_persisted_run()
          :exit, {:normal, _reason} -> finish_persisted_run()
        end
    end
  end

  @doc "最新の p4 record を読み、checksum を検証する。"
  def status do
    case File.read(@path) do
      {:ok, contents} -> decode_record(contents)
      {:error, reason} -> {:error, reason}
    end
  end

  @doc false
  def maybe_resume do
    if Process.whereis(__MODULE__) do
      :ok
    else
      resume_state()
    end
  end

  @doc false
  def validate_config(run_id, power_cuts, interval_ms) do
    cond do
      not valid_run_id?(run_id) ->
        {:error, :run_id}

      not is_integer(power_cuts) or power_cuts not in 1..@max_power_cuts ->
        {:error, :power_cuts}

      not is_integer(interval_ms) or interval_ms not in @min_interval_ms..@max_interval_ms ->
        {:error, :interval}

      true ->
        :ok
    end
  end

  @doc false
  def encode_record(record) do
    fields = [
      record.status,
      record.run_id,
      Integer.to_string(record.power_cut_limit),
      Integer.to_string(record.power_cuts),
      Integer.to_string(record.sequence),
      Integer.to_string(record.interval_ms),
      record.boot_id
    ]

    body = Enum.join(fields, ",")
    checksum = :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)
    body <> "," <> checksum <> "\n"
  end

  @doc false
  def decode_record(contents) when is_binary(contents) do
    case String.split(String.trim(contents), ",") do
      [status, run_id, limit, cuts, sequence, interval, boot_id, stored_checksum]
      when status in ["running", "finished"] ->
        with true <- valid_run_id?(run_id),
             {limit, ""} when limit in 1..@max_power_cuts <- Integer.parse(limit),
             {cuts, ""} when cuts >= 0 and cuts <= limit <- Integer.parse(cuts),
             {sequence, ""} when sequence >= 0 <- Integer.parse(sequence),
             {interval, ""} when interval in @min_interval_ms..@max_interval_ms <-
               Integer.parse(interval),
             true <-
               stored_checksum ==
                 checksum([status, run_id, limit, cuts, sequence, interval, boot_id]) do
          {:ok,
           %{
             status: status,
             run_id: run_id,
             power_cut_limit: limit,
             power_cuts: cuts,
             sequence: sequence,
             interval_ms: interval,
             boot_id: boot_id
           }}
        else
          _ -> {:error, :corrupt_record}
        end

      _ ->
        {:error, :corrupt_record}
    end
  end

  @impl GenServer
  def init(record) do
    record = Map.put(record, :writes_this_boot, 0)
    schedule_tick(record.interval_ms)
    {:ok, record}
  end

  @impl GenServer
  def handle_call(:stop, _from, record) do
    finished = %{record | status: "finished"}
    {:stop, :normal, write_state(finished), finished}
  end

  @impl GenServer
  def handle_info(:tick, record) do
    updated = %{
      record
      | sequence: record.sequence + 1,
        writes_this_boot: record.writes_this_boot + 1
    }

    case write_state(updated) do
      :ok when updated.writes_this_boot >= @max_writes_per_boot ->
        Logger.info("Storage power-cut test paused after #{@max_writes_per_boot} writes")
        {:stop, :normal, updated}

      :ok ->
        schedule_tick(updated.interval_ms)
        {:noreply, updated}

      {:error, reason} ->
        Logger.warning("Storage power-cut test stopped after write failure: #{inspect(reason)}")
        {:stop, :normal, record}
    end
  end

  defp resume_state do
    case status() do
      {:ok, %{status: "running"} = record} ->
        cuts = record.power_cuts + 1

        updated = %{
          record
          | power_cuts: cuts,
            boot_id: boot_id(),
            status: if(cuts >= record.power_cut_limit, do: "finished", else: "running")
        }

        with :ok <- write_state(updated) do
          if updated.status == "running" do
            case GenServer.start(__MODULE__, updated, name: __MODULE__) do
              {:ok, _pid} -> :ok
              {:error, reason} -> {:error, {:resume_failed, reason}}
            end
          else
            Logger.info("Storage power-cut test completed: #{updated.run_id} (#{cuts} boots)")
            :ok
          end
        end

      {:ok, _finished} ->
        :ok

      {:error, :enoent} ->
        :ok

      {:error, reason} ->
        Logger.error("Storage power-cut test record is invalid: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp ensure_not_armed do
    case status() do
      {:ok, %{status: "running"}} -> {:error, :already_armed}
      {:error, :enoent} -> :ok
      {:ok, _finished} -> :ok
      {:error, :corrupt_record} -> {:error, :corrupt_record}
      {:error, reason} -> {:error, reason}
    end
  end

  defp finish_persisted_run do
    case status() do
      {:ok, %{status: "running"} = record} ->
        write_state(%{record | status: "finished"})

      {:ok, %{status: "finished"}} ->
        :ok

      {:error, :enoent} ->
        {:error, :not_running}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp write_state(record), do: DurableFile.atomic_write(@path, encode_record(record))

  defp checksum(fields) do
    :crypto.hash(:sha256, Enum.join(fields, ",")) |> Base.encode16(case: :lower)
  end

  defp valid_run_id?(run_id) when is_binary(run_id),
    do: Regex.match?(~r/\A[a-zA-Z0-9][a-zA-Z0-9_-]{0,31}\z/, run_id)

  defp valid_run_id?(_), do: false

  defp boot_id do
    case File.read("/proc/sys/kernel/random/boot_id") do
      {:ok, value} -> String.trim(value)
      _ -> "unknown"
    end
  end

  defp schedule_tick(interval_ms), do: Process.send_after(self(), :tick, interval_ms)
end

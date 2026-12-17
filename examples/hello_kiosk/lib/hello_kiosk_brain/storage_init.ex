defmodule HelloKioskBrain.StorageInit do
  @moduledoc """
  既存 p4 の mount error を理由に Nerves.Runtime が format しないようにする。

  空の p4 は `fwup complete` が一度だけ記録する `fresh` state の場合に限り format する。
  """

  use GenServer

  require Logger

  alias Nerves.Runtime
  alias Nerves.Runtime.{KV, MountInfo}

  @state_key "brain_app_partition_state"
  @fresh "fresh"
  @ready "ready"
  @device "/dev/mmcblk1p4"
  @target "/root"
  @fstype "ext4"
  @uuid "3041e38d-615b-48d4-affb-a7787b5c4c39"

  @doc false
  def start_link(_args) do
    GenServer.start_link(__MODULE__, [])
  end

  @impl GenServer
  def init([]) do
    case initialize() do
      :ok ->
        :ignore

      {:error, reason} ->
        Logger.warning(
          "p4 storage unavailable; continuing in read-only degraded mode: #{inspect(reason)}"
        )

        :ignore
    end
  end

  @doc false
  def initialize do
    with :ok <- validate_active_partition() do
      state = KV.get(@state_key)
      mount_state = mount_state()
      initialize_partition(state, mount_state)
    end
  rescue
    error -> {:error, {:exception, Exception.message(error)}}
  end

  @doc false
  def format_decision(state, mount_state) do
    case {state, mount_state} do
      {@fresh, :unmounted} -> :format
      {state, :unmounted} when state in [nil, @ready] -> :mount
      {state, :mounted} when state in [nil, @fresh, @ready] -> :keep
      _ -> :fail_closed
    end
  end

  defp initialize_partition(state, mount_state) do
    case format_decision(state, mount_state) do
      :format -> format_then_mount()
      :mount -> mount_existing(state)
      :keep -> mark_ready(state)
      :fail_closed -> {:error, {:unexpected_storage_state, state, mount_state}}
    end
  end

  defp validate_active_partition do
    expected = %{
      "nerves_fw_application_part0_devpath" => @device,
      "nerves_fw_application_part0_fstype" => @fstype,
      "nerves_fw_application_part0_target" => @target
    }

    actual = Map.new(expected, fn {key, _value} -> {key, KV.get_active(key)} end)

    if actual == expected do
      :ok
    else
      {:error, {:unexpected_application_partition, actual}}
    end
  end

  defp mount_state do
    case MountInfo.find_by_mount_point(MountInfo.get_mounts!(), @target) do
      nil ->
        :unmounted

      %{fs_type: @fstype, mount_source: @device, mount_options: options} ->
        if Enum.member?(options, "rw") and not Enum.member?(options, "ro"),
          do: :mounted,
          else: {:error, :mounted_read_only}

      _other ->
        {:error, :mount_point_in_use}
    end
  end

  defp format_then_mount do
    case Runtime.cmd(
           "mkfs.ext4",
           ["-e", "remount-ro", "-U", @uuid, "-F", @device],
           :return
         ) do
      {_output, 0} ->
        # Persist this before mounting p4 writable. If recording the state fails,
        # no application data is exposed to the filesystem and a retry is safe.
        with :ok <- mark_ready(@fresh), do: mount_partition()

      {output, status} ->
        {:error, {:format_failed, status, String.trim(output)}}
    end
  end

  defp mount_existing(state) do
    case Runtime.cmd("mount", ["-t", @fstype, "-o", "rw", @device, @target], :return) do
      {_output, 0} ->
        with :ok <- verify_mounted(), do: mark_ready(state)

      {output, status} ->
        {:error, {:mount_failed, status, String.trim(output)}}
    end
  end

  defp mount_partition do
    case Runtime.cmd("mount", ["-t", @fstype, "-o", "rw", @device, @target], :return) do
      {_output, 0} -> verify_mounted()
      {output, status} -> {:error, {:mount_failed, status, String.trim(output)}}
    end
  end

  defp verify_mounted do
    case mount_state() do
      :mounted -> :ok
      other -> {:error, {:mount_not_writable, other}}
    end
  end

  defp mark_ready(@ready), do: :ok

  defp mark_ready(_previous_state) do
    case KV.put(@state_key, @ready) do
      :ok -> :ok
      {:error, reason} -> {:error, {:storage_state_write_failed, reason}}
    end
  end
end

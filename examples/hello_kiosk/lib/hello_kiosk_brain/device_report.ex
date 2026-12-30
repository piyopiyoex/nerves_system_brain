defmodule HelloKioskBrain.DeviceReport do
  @moduledoc "更新前後の比較用に、機体名、時計の状態と入力・復旧の集計を取得する。"
  alias HelloKioskBrain.{Input, InputLag, TouchWatch}

  @path "/root/unit_name"
  def unit_name(path \\ @path), do: custom_name(path) || "未設定"

  def custom_name(path \\ @path) do
    with {:ok, bytes} when is_binary(bytes) and byte_size(bytes) <= 97 <-
           File.open(path, [:read, :binary], &IO.binread(&1, 98)),
         true <- String.valid?(bytes),
         name = String.trim(bytes),
         true <- valid_name?(name) do
      name
    else
      _ -> nil
    end
  end

  defp valid_name?(name), do: Regex.match?(~r/\A[\p{L}\p{N} _.-]{1,24}\z/u, name)

  def save_name(text, path \\ @path) do
    name = String.trim(text)

    cond do
      name == "" ->
        case File.rm(path) do
          :ok -> HelloKioskBrain.DurableFile.sync_parent(path)
          {:error, :enoent} -> :ok
          error -> error
        end

      valid_name?(name) ->
        HelloKioskBrain.DurableFile.atomic_write(path, name <> "\n")

      true ->
        {:error, :invalid}
    end
  end

  def cpu_serial do
    with {:ok, info} <- File.read("/proc/cpuinfo"),
         [_, serial] <- Regex.run(~r/^Serial\s*:\s*([0-9a-fA-F]+)$/m, info),
         do: serial,
         else: (_ -> "未設定")
  end

  def snapshot do
    %{
      unit: unit_name(),
      firmware_uuid: firmware_uuid(),
      clock: HelloKioskBrain.BrainClock.diagnostics(),
      uptime_s: InputLag.uptime_s(),
      inputs: InputLag.stats(),
      history: InputLag.save_status(),
      posture: counters(Input, :posture_status),
      touch:
        counters(TouchWatch, :status) |> Map.take([:mode, :checks, :kicks, :cleared, :outcome])
    }
  end

  def firmware_uuid do
    Nerves.Runtime.KV.get_active("nerves_fw_uuid")
  catch
    _, _ -> nil
  end

  defp counters(server, request) do
    GenServer.call(server, request, 250)
  catch
    :exit, _ -> %{mode: :unavailable}
  end
end

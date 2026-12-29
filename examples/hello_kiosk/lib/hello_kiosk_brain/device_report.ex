defmodule HelloKioskBrain.DeviceReport do
  @moduledoc "更新前後の比較用に、機体名、時計の状態と入力・復旧の集計を取得する。"
  alias HelloKioskBrain.{Input, InputLag, TouchWatch}

  def unit_name(path \\ "/root/unit_name") do
    with {:ok, bytes} when is_binary(bytes) and byte_size(bytes) <= 64 <-
           File.open(path, [:read, :binary], &IO.binread(&1, 65)),
         true <- String.valid?(bytes),
         name = String.trim(bytes),
         true <- Regex.match?(~r/\A[\p{L}\p{N} _.-]{1,12}\z/u, name) do
      name
    else
      _ -> "未設定"
    end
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

  defp firmware_uuid do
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

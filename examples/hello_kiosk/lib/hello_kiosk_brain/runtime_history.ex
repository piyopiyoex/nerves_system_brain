defmodule HelloKioskBrain.RuntimeHistory do
  @moduledoc "直近2世代の初回描画時間と入力統計。起動ごとに最新の集計へ置き換える。"
  alias HelloKioskBrain.{DurableFile, InputLag}
  @path "/data/hello_kiosk/runtime_history.csv"

  def first_frame do
    with uuid when is_binary(uuid) and byte_size(uuid) > 0 <-
           Nerves.Runtime.KV.get_active("nerves_fw_uuid"),
         {:ok, boot} <- File.read("/proc/sys/kernel/random/boot_id") do
      GenServer.cast(
        InputLag,
        {:frame, uuid, String.trim(boot), round(InputLag.uptime_s() * 1000)}
      )
    end
  catch
    _, _ -> :ok
  end

  def load(path) do
    with {:ok, data} when byte_size(data) < 1024 <- File.read(path) do
      for line <- String.split(data, "\n", trim: true),
          [id, boot, count, ms, n, p50, p95] <- [String.split(line, ",")],
          Enum.all?([id, boot], &Regex.match?(~r/^[a-f0-9-]{1,64}$/, &1)),
          Enum.all?([count, ms, n, p50, p95], &Regex.match?(~r/^[0-9]{1,10}$/, &1)) do
        {id, boot, String.to_integer(count), String.to_integer(ms), String.to_integer(n),
         String.to_integer(p50), String.to_integer(p95)}
      end
    else
      _ -> []
    end
  end

  def update(rows, id, boot, ms, stats) do
    {count, time} =
      case List.keyfind(rows, id, 0) do
        {_, ^boot, c, t, _, _, _} -> {c, t}
        {_, _, c, _, _, _, _} -> {c + 1, ms}
        nil -> {1, ms}
      end

    [
      {id, boot, count, time, stats.n, stats.p50 || 0, stats.p95 || 0}
      | Enum.take(List.keydelete(rows, id, 0), 1)
    ]
  end

  def save({uuid, boot, ms}, path \\ @path) do
    stats = InputLag.recent() |> Enum.map(&elem(&1, 1)) |> InputLag.summary()
    rows = update(load(path), uuid, boot, ms, stats)
    data = Enum.map_join(rows, "\n", fn row -> Enum.join(Tuple.to_list(row), ",") end)
    result = DurableFile.atomic_write(path, data)
    :ets.insert(:input_lag, {:history, {rows, result}})
    result
  end

  def lines do
    {rows, status} = :ets.lookup_element(:input_lag, :history, 2)

    for {id, _, boots, ms, n, p50, p95} <- rows do
      lag = if n < 20, do: "集計中 (#{n}/20)", else: "中央値 #{p50} / P95 #{p95} ms (#{n}件)"

      "#{String.slice(id, 0, 8)}  起動#{boots}回  初画面 #{ms} ms  #{lag}" <>
        if(status == :ok, do: "", else: " 未保存")
    end
  rescue
    ArgumentError -> ["起動記録なし"]
  end
end

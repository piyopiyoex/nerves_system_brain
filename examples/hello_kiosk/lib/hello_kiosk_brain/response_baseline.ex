defmodule HelloKioskBrain.ResponseBaseline do
  @moduledoc "本体診断で開始した計測を、入力方法別に保存して比較する。"
  alias HelloKioskBrain.{DeviceReport, DurableFile, InputLag}
  @dir "/data/hello_kiosk"

  def save(method),
    do: run(:save, method, DeviceReport.firmware_uuid(), InputLag.measurement_transitions(), @dir)

  def compare(method),
    do:
      run(
        :compare,
        method,
        DeviceReport.firmware_uuid(),
        InputLag.measurement_transitions(),
        @dir
      )

  @doc false
  def run(_, _, _, {:all, _}, _), do: {:error, :not_measuring}

  def run(action, method, uuid, {:measuring, stats}, dir)
      when method in [:physical, :injected] and is_binary(uuid) and uuid != "" do
    rows =
      for {{:key, from, to, :active, phase}, %{n: n} = s} <- stats,
          {from, to} in [{:home, :touch}, {:touch, :home}],
          phase in [:early, :late],
          n >= 20,
          into: %{},
          do: {"#{from}-#{to}-active-#{phase}", [n, s.p50, s.p95, s.slow]}

    path = Path.join(dir, "response-#{method}.json")

    cond do
      rows == %{} ->
        {:error, :insufficient_samples}

      action == :save ->
        with :ok <- File.mkdir_p(dir) do
          DurableFile.atomic_write(path, JSON.encode!(%{method: method, uuid: uuid, rows: rows}))
        end

      action == :compare ->
        compare_rows(path, Atom.to_string(method), uuid, rows)
    end
  end

  def run(_, _, _, _, _), do: {:error, :unknown_conditions}

  defp compare_rows(path, method, uuid, rows) do
    with {:ok, data} when is_binary(data) <-
           File.open(path, [:read, :binary], &IO.binread(&1, 4096)),
         {:ok, %{"method" => ^method, "uuid" => old, "rows" => saved}}
         when is_map(saved) and is_binary(old) and old != "" <- JSON.decode(data) do
      matches =
        for {key, current} <- rows,
            [n, p50, p95, slow] = previous <- [saved[key]],
            is_integer(n) and n in 20..256 and is_integer(slow) and slow in 0..n and
              is_number(p50) and is_number(p95) and p95 >= p50 and p50 >= 0,
            into: %{},
            do: {key, %{baseline: previous, current: current}}

      if matches == %{},
        do: {:error, :no_matching_samples},
        else: {:ok, %{baseline: old, current: uuid, rows: matches}}
    else
      _ -> {:error, :missing_or_invalid_baseline}
    end
  end
end

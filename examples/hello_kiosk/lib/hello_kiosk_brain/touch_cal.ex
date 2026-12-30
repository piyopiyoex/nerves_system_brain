defmodule HelloKioskBrain.TouchCal do
  @moduledoc "5 点のタッチ校正。各軸の生の値と画面座標に直線を当てはめる。"
  alias HelloKioskBrain.DurableFile
  @file_path "/data/hello_kiosk/touch_cal.term"
  @default {195, 3897, 331, 3849}
  @targets [{60, 90}, {793, 90}, {793, 390}, {60, 390}, {427, 240}]
  def targets, do: @targets
  def default, do: @default

  def to_screen({left, right, bottom, top}, x, y) do
    {axis(x, left, right, 853), 479 - axis(y, bottom, top, 479)}
  end

  defp axis(v, a, b, size), do: div((v - a) * size, b - a) |> max(0) |> min(size)

  def valid?({l, r, b, t}) do
    {l0, r0, b0, t0} = @default

    Enum.all?([l, r, b, t], &(&1 in 0..4095)) and
      valid_axis?(l, r, l0, r0) and valid_axis?(b, t, b0, t0)
  end

  def valid?(_), do: false

  defp valid_axis?(a, b, lo, hi) do
    abs(a - lo) <= 400 and abs(b - hi) <= 400 and abs(b - a - (hi - lo)) * 5 <= hi - lo
  end

  def solve(raw) when length(raw) == 5 do
    pairs = Enum.zip(raw, @targets)

    with {:ok, l, r} <- fit(for({{x, _}, {u, _}} <- pairs, do: {x, u}), 853),
         {:ok, b, t} <- fit(for({{_, y}, {_, v}} <- pairs, do: {y, 479 - v}), 479),
         cal = {l, r, b, t},
         true <- valid?(cal) do
      error =
        Enum.max(
          for {{x, y}, {u, v}} <- pairs do
            {px, py} = to_screen(cal, x, y)
            max(abs(px - u), abs(py - v))
          end
        )

      if error <= 15, do: {:ok, cal, error}, else: {:error, :scatter}
    else
      _ -> {:error, :range}
    end
  end

  def solve(_), do: {:error, :few}

  defp fit(points, size) do
    {xs, ys} = Enum.unzip(points)
    n = length(points)
    mx = Enum.sum(xs) / n
    my = Enum.sum(ys) / n
    variance = Enum.sum(for x <- xs, do: (x - mx) * (x - mx))
    covariance = Enum.sum(for {x, y} <- points, do: (x - mx) * (y - my))

    if covariance > 0 and variance >= 1 do
      scale = variance / covariance
      {:ok, round(mx - my * scale), round(mx + (size - my) * scale)}
    else
      :error
    end
  end

  def info(path \\ @file_path) do
    with {:ok, <<131, 116, _::binary>> = data} when byte_size(data) <= 256 <-
           File.open(path, [:read, :binary], &IO.binread(&1, 257)),
         %{cal: cal, at: at, resid: r} = info <- :erlang.binary_to_term(data, [:safe]),
         true <- valid?(cal) and r in 0..15 and is_binary(at),
         {:ok, _} <- Date.from_iso8601(at) do
      info
    else
      _ -> nil
    end
  rescue
    ArgumentError -> nil
  end

  def load(path \\ @file_path), do: (info(path) || %{cal: @default}).cal

  def save(cal, resid, path \\ @file_path) do
    if valid?(cal) and resid in 0..15 do
      at = DateTime.utc_now() |> DateTime.add(32400) |> DateTime.to_date() |> Date.to_iso8601()
      DurableFile.atomic_write(path, :erlang.term_to_binary(%{cal: cal, at: at, resid: resid}))
    else
      {:error, :range}
    end
  end

  def reset(path \\ @file_path) do
    case File.rm(path) do
      :ok -> DurableFile.sync_parent(path)
      {:error, :enoent} -> :ok
      error -> error
    end
  end
end

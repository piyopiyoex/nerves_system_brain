defmodule HelloKioskBrain.Standby do
  @moduledoc "蓋・入力・無操作時間から表示状態を決める純粋な状態機械。"
  def new(now, opts \\ []) do
    dim = Keyword.get(opts, :dim_ms, 60_000)
    off = Keyword.get(opts, :off_ms, 120_000)
    true = is_integer(dim) and is_integer(off) and dim > 0 and off > dim
    %{mode: :active, lid: :unknown, tablet: :unknown, last: now, dim: dim, off: off}
  end

  def event(s, {:lid, :closed}, _now), do: %{s | lid: :closed, mode: :standby}

  def event(%{lid: :closed} = s, {:lid, :open}, now),
    do: %{s | lid: :open, mode: :active, last: now}

  def event(%{lid: :unknown, mode: :standby} = s, {:lid, :open}, now),
    do: %{s | lid: :open, mode: :active, last: now}

  def event(s, {:lid, :open}, _now), do: %{s | lid: :open}
  def event(s, {:lid, :unknown}, _now), do: %{s | lid: :unknown}
  def event(s, {:tablet, value}, _now), do: %{s | tablet: value}
  def event(%{lid: :closed} = s, :power_button, _now), do: s
  def event(%{mode: :standby} = s, :power_button, now), do: event(s, :activity, now)
  def event(s, :power_button, _now), do: %{s | mode: :standby}
  def event(%{lid: :closed} = s, :tick, _now), do: %{s | mode: :standby}
  def event(%{lid: :unknown, mode: :standby} = s, :tick, _now), do: s
  def event(%{lid: :closed} = s, _, _now), do: s
  def event(s, :activity, now), do: %{s | mode: :active, last: now}

  def event(s, :tick, now) do
    elapsed = now - s.last

    mode =
      cond do
        elapsed >= s.off -> :standby
        elapsed >= s.dim -> :dimmed
        true -> :active
      end

    %{s | mode: mode}
  end

  def event(s, _, _), do: s

  @doc "閉蓋中またはタブレットモード確定時にキーを抑止する。"
  def keyboard_blocked?(s), do: s.lid == :closed or s.tablet == true

  def switch(0, 0), do: {:lid, :open}
  def switch(0, 1), do: {:lid, :closed}
  def switch(1, 0), do: {:tablet, false}
  def switch(1, 1), do: {:tablet, true}
  def switch(_, _), do: nil
end

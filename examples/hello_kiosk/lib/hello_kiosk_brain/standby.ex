defmodule HelloKioskBrain.Standby do
  @moduledoc "蓋・入力・無操作時間から表示状態を決める純粋な状態機械。"

  @doc "新しい表示状態。dim_ms は 0 で減光なし、lid_standby は閉蓋時の自動 standby を制御する。"
  def new(now, opts \\ []) do
    dim = Keyword.get(opts, :dim_ms, 60_000)
    off = Keyword.get(opts, :off_ms, 120_000)
    lid_standby = Keyword.get(opts, :lid_standby, true)
    validate_settings!(dim, off, lid_standby)

    %{
      mode: :active,
      lid: :unknown,
      tablet: :unknown,
      last: now,
      dim: dim,
      off: off,
      lid_standby: lid_standby
    }
  end

  @doc "動作中に減光時間または閉蓋 standby の設定を反映する。"
  def configure(s, opts) when is_list(opts) do
    dim = Keyword.get(opts, :dim_ms, s.dim)
    off = Keyword.get(opts, :off_ms, s.off)
    lid_standby = Keyword.get(opts, :lid_standby, s.lid_standby)
    validate_settings!(dim, off, lid_standby)

    next = %{s | dim: dim, off: off, lid_standby: lid_standby}
    if next.lid == :closed and lid_standby, do: %{next | mode: :standby}, else: next
  end

  def event(s, {:lid, :closed}, _now),
    do: %{s | lid: :closed, mode: if(s.lid_standby, do: :standby, else: s.mode)}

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
  def event(s, {:activity, _input}, now), do: event(s, :activity, now)

  def event(%{lid: :closed, lid_standby: true} = s, :tick, _now),
    do: %{s | mode: :standby}

  def event(%{mode: :standby} = s, :tick, _now), do: s
  def event(%{lid: :closed, lid_standby: true} = s, _, _now), do: s
  def event(s, :activity, now), do: %{s | mode: :active, last: now}

  def event(s, :tick, now) do
    elapsed = now - s.last

    mode =
      cond do
        elapsed >= s.off -> :standby
        s.dim > 0 and elapsed >= s.dim -> :dimmed
        true -> :active
      end

    %{s | mode: mode}
  end

  def event(s, _, _), do: s

  @doc "閉蓋中またはタブレットモード確定時にキーを抑止する。"
  def keyboard_blocked?(s), do: s.lid == :closed or s.tablet == true

  @doc false
  def activity_wakes?(%{mode: :standby}, :touch, touch_wake?) when is_boolean(touch_wake?),
    do: touch_wake?

  def activity_wakes?(%{mode: :standby}, :pen, _touch_wake?), do: false
  def activity_wakes?(_s, _input, _touch_wake?), do: true

  def switch(0, 0), do: {:lid, :open}
  def switch(0, 1), do: {:lid, :closed}
  def switch(1, 0), do: {:tablet, false}
  def switch(1, 1), do: {:tablet, true}
  def switch(_, _), do: nil

  defp validate_settings!(dim, off, lid_standby) do
    true = is_integer(dim) and dim >= 0 and is_integer(off) and off > 0
    true = dim == 0 or off > dim
    true = is_boolean(lid_standby)

    :ok
  end
end

defmodule HelloKioskBrain.ChargerPolicy do
  @moduledoc """
  Pure PW-SH6 charging thresholds and HW_POWER register sequences.

  The policy is kept separate from `Charger` so its decisions can be checked
  without writing to the PMU registers.
  """

  @start_mv 4_100
  @stop_mv 4_150
  @max_mv 4_200
  @internal_ohm 0.65
  @ir_extra_mv 50
  @pwd 0x10000
  @iset_mask 0x3F
  @stop_mask 0xF00
  @stop_val 0x400

  def start_mv, do: @start_mv
  def stop_mv, do: @stop_mv
  def max_mv, do: @max_mv

  @doc "Clamp the requested charge current to 40..300 mA and return its 10 mA register code."
  def current_code(ma) when is_integer(ma) do
    code = ma |> div(10) |> max(4) |> min(30)
    if code == 24, do: 25, else: code
  end

  def current_code(_), do: 8

  def current_ma(code) when is_integer(code) and code >= 0, do: code * 10
  def current_ma(_), do: 80

  @doc "Compensate the in-charge measurement for the estimated cell internal-resistance rise."
  def ir_margin_mv(code) when is_integer(code) and code >= 0 do
    round(code * 10 * @internal_ohm) + @ir_extra_mv
  end

  @doc "Choose a register action from the configured state and latest voltage / supply sample."
  def action(enabled?, charging?, %{mv: mv, on_5v: on_5v}, code)
      when is_boolean(enabled?) and is_boolean(on_5v) and is_integer(mv) and is_integer(code) do
    cond do
      not enabled? and charging? == true -> {:stop, :disabled}
      not enabled? -> :idle
      not on_5v and charging? == true -> {:stop, :no_5v}
      not on_5v -> :idle
      charging? == true and mv >= @max_mv + ir_margin_mv(code) -> {:stop, :voltage_limit}
      charging? == true -> :measure_rest
      charging? == false and mv <= @start_mv -> :start
      true -> :idle
    end
  end

  def action(_enabled?, _charging?, _sample, _code), do: :idle

  @doc "Choose what to do after pausing charge and measuring the rest voltage."
  def after_rest(rest_mv) when is_integer(rest_mv) and rest_mv >= @max_mv,
    do: {:stop, :voltage_limit}

  def after_rest(rest_mv) when is_integer(rest_mv) and rest_mv >= @stop_mv, do: {:stop, :full}
  def after_rest(rest_mv) when is_integer(rest_mv), do: :resume
  def after_rest(_), do: {:stop, :measurement_failed}

  @doc "Ordered set/clear register writes for starting or resuming charging."
  def start_writes(code) when is_integer(code) do
    [
      {:clear, @stop_mask},
      {:set, @stop_val},
      {:clear, @iset_mask},
      {:set, code},
      {:clear, @pwd}
    ]
  end

  @doc "Ordered set/clear register writes for stopping charging."
  def stop_writes do
    [{:clear, @stop_mask}, {:clear, @iset_mask}, {:set, @pwd}]
  end
end

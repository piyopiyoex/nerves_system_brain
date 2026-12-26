defmodule HelloKioskBrain.ChargerPolicy do
  @moduledoc """
  Pure PW-SH6 charging thresholds and HW_POWER register helpers.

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

  # BATTCHRG_I is a weighted bit field, not a linear 10 mA count:
  # bits 0..5 request 10, 20, 50, 100, 200, and 400 mA respectively.
  @current_weights [{0, 10}, {1, 20}, {2, 50}, {3, 100}, {4, 200}, {5, 400}]
  @stop_current_weights [{0, 10}, {1, 20}, {2, 50}, {3, 100}]
  @current_steps [{50, 0x04}, {80, 0x07}, {120, 0x0A}, {150, 0x0C}, {200, 0x10}]

  def start_mv, do: @start_mv
  def stop_mv, do: @stop_mv
  def max_mv, do: @max_mv

  @doc "Return the nearest supported current request as its weighted BATTCHRG_I bit field. Ties round down."
  def current_code(ma) when is_integer(ma) do
    ma = ma |> max(50) |> min(200)

    {_, code} =
      Enum.min_by(@current_steps, fn {step_ma, _code} ->
        {abs(step_ma - ma), step_ma}
      end)

    code
  end

  def current_code(_), do: 0x07

  @doc "Decode the weighted BATTCHRG_I bit field into its requested current in mA."
  def current_ma(code) when is_integer(code) and code >= 0 do
    code = Bitwise.band(code, @iset_mask)

    Enum.reduce(@current_weights, 0, fn {bit, ma}, total ->
      if Bitwise.band(code, Bitwise.bsl(1, bit)) == 0, do: total, else: total + ma
    end)
  end

  def current_ma(_), do: 80

  @doc "Apply the SoC temperature stop/restart hysteresis used by the PW-SH6 experimental build."
  def temperature_action(holding?, temperature_c, hot_c \\ 75, cool_c \\ 65)

  def temperature_action(holding?, temperature_c, hot_c, cool_c)
      when is_boolean(holding?) and is_number(hot_c) and is_number(cool_c) and hot_c > cool_c do
    cond do
      not is_number(temperature_c) -> {:stop, :temperature_unavailable, holding?}
      temperature_c >= hot_c -> {:stop, :temperature_high, true}
      holding? and temperature_c >= cool_c -> {:stop, :temperature_high, true}
      true -> {:continue, false}
    end
  end

  def temperature_action(holding?, _temperature_c, _hot_c, _cool_c) when is_boolean(holding?),
    do: {:stop, :temperature_unavailable, holding?}

  @doc "Decode the weighted STOP_ILIMIT bit field into its requested threshold in mA."
  def stop_current_ma(code) when is_integer(code) and code >= 0 do
    code = Bitwise.band(code, 0xF)

    Enum.reduce(@stop_current_weights, 0, fn {bit, ma}, total ->
      if Bitwise.band(code, Bitwise.bsl(1, bit)) == 0, do: total, else: total + ma
    end)
  end

  def stop_current_ma(_), do: 0

  @doc "Compensate the in-charge measurement for the estimated cell internal-resistance rise."
  def ir_margin_mv(code) when is_integer(code) and code >= 0 do
    round(current_ma(code) * @internal_ohm) + @ir_extra_mv
  end

  @doc "Choose a register action from the configured state and latest voltage / supply sample."
  def action(enabled?, charging?, %{mv: mv, on_5v: on_5v}, code)
      when is_boolean(enabled?) and is_boolean(on_5v) and is_integer(mv) and is_integer(code) do
    cond do
      charging? == nil -> {:stop, :charge_state_unavailable}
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

defmodule HelloKioskBrain.PowerDiagnostics do
  @moduledoc """
  i.MX28 HW_POWER レジスタの読み取り専用診断値をデコードする。

  充電レジスタの設定値、電源経路の設定、SoC thermal overload 設定、PMU status bit を分けて返す。
  実際の充電電流と 4.2 V 出力電圧は、この機器から読み取れない。
  """

  alias HelloKioskBrain.ChargerPolicy

  @pwd_battchrg 0x10000
  @sts_chrgsts 0x800
  @sts_dcdc_4p2_bo 0x400
  @sts_vdd5v_fault 0x1000
  @sts_batt_bo 0x2000
  @sts_thermal_warning 0x80000
  @sts_vdd5v_droop 0x10
  @dcdc4p2_enable_4p2 0x800000
  @dcdc4p2_enable_dcdc 0x400000
  @thermal_pwd 0x80
  @thermal_threshold_mask 0x7

  @target_mv %{0 => 4_200, 1 => 4_100, 2 => 4_000, 3 => 3_900}

  @doc "既知レジスタ値を読み取り専用で解釈する。値が読めない項目は `nil`。"
  def decode(registers) when is_map(registers) do
    %{
      charger: decode_charge_register(Map.get(registers, :charge)),
      power_status: decode_status(Map.get(registers, :status)),
      power_path: decode_dcdc4p2(Map.get(registers, :dcdc4p2)),
      soc_thermal_overload: decode_thermal(Map.get(registers, :thermal)),
      actual_charge_current_ma: :not_measured,
      actual_4p2_voltage_mv: :not_measured
    }
  end

  def decode(_), do: decode(%{})

  @doc "CHARGE register の設定値をデコードする。実電流の測定値は返さない。"
  def decode_charge_register(raw) when is_integer(raw) do
    current_code = Bitwise.band(raw, 0x3F)
    stop_code = Bitwise.band(Bitwise.bsr(raw, 8), 0xF)
    powered_down = Bitwise.band(raw, @pwd_battchrg) != 0
    current_request_ma = ChargerPolicy.current_ma(current_code)

    %{
      raw: raw,
      register_enabled: not powered_down and current_request_ma > 0,
      powered_down: powered_down,
      current_request_code: current_code,
      current_request_ma: current_request_ma,
      stop_current_code: stop_code,
      stop_current_threshold_ma: ChargerPolicy.stop_current_ma(stop_code)
    }
  end

  def decode_charge_register(_), do: nil

  defp decode_status(raw) when is_integer(raw) do
    %{
      raw: raw,
      chrgsts_raw_bit: flag(raw, @sts_chrgsts),
      dcdc_4p2_brownout: flag(raw, @sts_dcdc_4p2_bo),
      vdd5v_fault: flag(raw, @sts_vdd5v_fault),
      battery_brownout: flag(raw, @sts_batt_bo),
      soc_thermal_warning: flag(raw, @sts_thermal_warning),
      vdd5v_droop: flag(raw, @sts_vdd5v_droop)
    }
  end

  defp decode_status(_), do: nil

  defp decode_dcdc4p2(raw) when is_integer(raw) do
    target_code = Bitwise.band(Bitwise.bsr(raw, 16), 0x7)

    %{
      raw: raw,
      regulator_enabled: flag(raw, @dcdc4p2_enable_4p2),
      dcdc_uses_4p2: flag(raw, @dcdc4p2_enable_dcdc),
      configured_target_code: target_code,
      configured_target_mv: Map.get(@target_mv, target_code)
    }
  end

  defp decode_dcdc4p2(_), do: nil

  defp decode_thermal(raw) when is_integer(raw) do
    threshold_code = Bitwise.band(raw, @thermal_threshold_mask)
    powered_down = flag(raw, @thermal_pwd)

    %{
      raw: raw,
      enabled: not powered_down,
      powered_down: powered_down,
      configured_threshold_code: threshold_code,
      configured_threshold_c: 115 + threshold_code * 5
    }
  end

  defp decode_thermal(_), do: nil

  defp flag(raw, mask), do: Bitwise.band(raw, mask) != 0
end

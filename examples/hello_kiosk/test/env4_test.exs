defmodule HelloKioskBrain.Env4Test do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.Env4

  test "parses valid SHT40 and BMP280 values as ENV IV" do
    assert %{model: "ENV IV", temperature: -45.0, humidity: humidity, pressure: pressure} =
             Env4.parse("sht 000081000081\n" <> bmp280_output())

    assert humidity == 0.0
    assert_in_delta pressure, 1006.5, 0.2
  end

  test "parses SHT30 humidity separately and identifies ENV II" do
    assert %{model: "ENV II", temperature: -45.0, humidity: humidity} =
             Env4.parse("sht3 000081000081\n" <> bmp280_output())

    assert humidity == 0.0
  end

  test "identifies a QMP6988 fixture as ENV III" do
    output =
      "sht3 000081000081\nqmp 5c 2ff2f7966ccddbd28f9e0343b8456f79b9f4efe716792d0008 a7125bdc0881"

    assert %{model: "ENV III", temperature: -45.0, pressure: 652.5} = Env4.parse(output)
  end

  test "rejects corrupt SHT CRC and unusable BMP280 measurements" do
    assert %{model: "ENV", temperature: nil, humidity: nil, pressure: nil} =
             Env4.parse("sht 000000000000\nbmp 58 #{bmp_calibration()} 800000800000")
  end

  test "malformed and unsupported sensor records do not crash parsing" do
    assert %{model: "ENV", temperature: nil, humidity: nil, pressure: nil} =
             Env4.parse("sht nope\nbmp 00 bad data\nqmp 5c bad data\nunknown")
  end

  test "service reports empty status when hardware polling is disabled" do
    name = String.to_atom("env4_test_#{System.unique_integer([:positive])}")
    {:ok, pid} = Env4.start_link(name: name, hardware: false)
    on_exit(fn -> if Process.alive?(pid), do: GenServer.stop(pid) end)

    assert %{driver: :none, bus: nil, found: false, latest: nil} = Env4.status(name)
    assert is_nil(Env4.get(name))
  end

  defp bmp280_output do
    "bmp 58 #{bmp_calibration()} #{Base.encode16(<<415_148::20, 0::4, 519_888::20, 0::4>>, case: :lower)}"
  end

  defp bmp_calibration do
    values = [27504, 26435, -1000, 36477, -10685, 3024, 2855, 140, -7, 15500, -14600, 6000]

    values
    |> Enum.reduce(<<>>, fn value, acc -> <<acc::binary, value::little-signed-16>> end)
    |> Base.encode16(case: :lower)
  end
end

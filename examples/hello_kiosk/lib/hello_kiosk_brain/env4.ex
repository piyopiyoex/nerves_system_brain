defmodule HelloKioskBrain.Env4 do
  @moduledoc """
  USB-I2C 変換(Silicon Labs CP2112、USB `10c4:ea90`)につないだ M5Stack の ENV ユニットから、
  温度・湿度・気圧を読む。ユニットの種類は、応答したチップの組み合わせで毎回見分ける。

  | 種類 | 温度・湿度 | 気圧 |
  |---|---|---|
  | ENV II | SHT30 (0x44) | BMP280 (0x76) |
  | ENV III | SHT30 (0x44) | QMP6988 (0x70) |
  | ENV IV | SHT40 (0x44) | BMP280 (0x76) |

  * 変換が USB に見えたら、ドライバー `priv/kmod/hid-cp2112.ko` を `ldmod` で読み込む(カーネル本体には入っていない。
    作り方は `tools/build_boot_assets.sh`)。変換をつないでいない機体では何も読み込まない。
    読み込みに失敗したら、その起動の間はやり直さない。
  * I2C のバスは `/sys/bus/i2c/devices/i2c-*/name` が「CP2112」で始まるものを探す(番号は決め打ちしない)。
  * #{10} 秒ごとに `priv/bin/env4read <バス番号>` を 1 回走らせ(約 0.1 秒)、生の値を受け取って、ここで換算する。
    `env4read` は毎回チップを探し直すので、変換を挿したままユニットをつなぎ替えても(ホットスワップ)、
    次の読み取りで新しい種類に切り替わる。
  * ユニットが応答しない間は、値をすぐに消し、#{3} 秒ごとに探す(つないでから表示までを短くする)。
  * SHT30・SHT40 は CRC を確かめる。BMP280 は ID(0x58)を確かめ、データシートの式(浮動小数点の版)で補正する。
    QMP6988 は ID(0x5C)を確かめ、M5Unit-ENV と同じ整数の式で補正する。
  * 最新値はこの GenServer が保持する。`get/0` は #{35} 秒より古い値を返さない。

  片方のチップだけ応答したときは、もう片方の値が nil になり、種類は「ENV」とだけ出す。
  """
  use GenServer
  require Logger

  @period_ms 10_000
  @search_ms 3_000
  @first_ms 15_000
  @fresh_s 35
  @usb_vid "10c4"
  @usb_pid "ea90"

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "最新の値。%{model: \"ENV IV\" など, temperature: ℃ | nil, humidity: % | nil, pressure: hPa | nil, at: 秒}、無ければ nil"
  def get(server \\ __MODULE__) do
    GenServer.call(server, :get, 1_000)
  catch
    _, _ -> nil
  end

  @doc "状態(確認用)。driver は :none | :ok | :already | {:error, _}、bus は I2C のバス番号か nil"
  def status(server \\ __MODULE__) do
    GenServer.call(server, :status, 1_000)
  catch
    _, _ ->
      %{driver: :down, bus: nil, found: false, reads: 0, errors: 0, last_error: nil, latest: nil}
  end

  @impl true
  def init(opts) do
    hardware = Keyword.get(opts, :hardware, true)
    if hardware, do: Process.send_after(self(), :tick, @first_ms)

    {:ok,
     %{
       driver: :none,
       bus: nil,
       found: false,
       reads: 0,
       errors: 0,
       last_error: nil,
       latest: nil,
       hardware: hardware
     }}
  end

  @impl true
  def handle_call(:status, _from, st),
    do: {:reply, st |> Map.delete(:hardware) |> Map.put(:latest, fresh(st.latest)), st}

  def handle_call(:get, _from, st), do: {:reply, fresh(st.latest), st}

  @impl true
  def handle_info(:tick, %{hardware: true} = st) do
    st = poll(st)
    Process.send_after(self(), :tick, if(st.found, do: @period_ms, else: @search_ms))
    {:noreply, st}
  end

  def handle_info(_, st), do: {:noreply, st}

  defp fresh(%{value: value, sampled_at: sampled_at}) do
    if System.monotonic_time(:second) - sampled_at <= @fresh_s, do: value, else: nil
  end

  defp fresh(_), do: nil

  defp poll(st) do
    st = ensure_driver(st)
    bus = find_bus()

    case bus && read(bus) do
      {:ok, v} ->
        latest = %{value: v, sampled_at: System.monotonic_time(:second)}
        %{st | bus: bus, found: true, reads: st.reads + 1, latest: latest, last_error: nil}

      other ->
        # 変換が無い・ユニットが応答しない: 古い値を残さない
        case other do
          {:error, why} ->
            %{st | bus: bus, found: false, errors: st.errors + 1, last_error: why, latest: nil}

          _ ->
            %{st | bus: nil, found: false, latest: nil}
        end
    end
  rescue
    e ->
      %{st | found: false, errors: st.errors + 1, last_error: Exception.message(e), latest: nil}
  end

  # ドライバーは、変換が USB に見えていて、まだ読み込まれていないときだけ読み込む。失敗したら繰り返さない
  defp ensure_driver(%{driver: {:error, _}} = st), do: st

  defp ensure_driver(st) do
    cond do
      loaded?() ->
        if st.driver == :none, do: %{st | driver: :already}, else: st

      not usb_present?() ->
        st

      true ->
        driver = load_driver()
        Logger.info("Env4: driver #{inspect(driver)}")
        %{st | driver: driver}
    end
  end

  defp load_driver do
    priv = to_string(:code.priv_dir(:hello_kiosk_brain))
    ko = Path.join([priv, "kmod", "hid-cp2112.ko"])
    ldmod = Path.join([priv, "bin", "ldmod"])

    cond do
      not File.exists?(ko) ->
        {:error, :no_ko}

      not File.exists?(ldmod) ->
        {:error, :no_ldmod}

      true ->
        case System.cmd(ldmod, [ko], stderr_to_stdout: true) do
          {_, 0} -> :ok
          {out, rc} -> {:error, {rc, String.trim(out)}}
        end
    end
  rescue
    e -> {:error, e}
  end

  defp loaded? do
    case File.read("/proc/modules") do
      {:ok, s} -> String.contains?(s, "hid_cp2112")
      _ -> false
    end
  end

  defp usb_present? do
    HelloKioskBrain.Sysfs.entries("/sys/bus/usb/devices", "")
    |> Enum.any?(fn device ->
      f = Path.join(["/sys/bus/usb/devices", device, "idVendor"])
      read_trim(f) == @usb_vid and read_trim(Path.join(Path.dirname(f), "idProduct")) == @usb_pid
    end)
  end

  defp find_bus do
    HelloKioskBrain.Sysfs.entries("/sys/bus/i2c/devices", "i2c-")
    |> Enum.find_value(fn adapter ->
      f = Path.join(["/sys/bus/i2c/devices", adapter, "name"])

      if String.starts_with?(read_trim(f), "CP2112") do
        case adapter
             |> String.replace_prefix("i2c-", "")
             |> Integer.parse() do
          {bus, ""} -> bus
          _ -> nil
        end
      end
    end)
  end

  defp read_trim(f) do
    case File.read(f) do
      {:ok, s} -> String.trim(s)
      _ -> ""
    end
  end

  defp read(bus) do
    exe = Path.join([to_string(:code.priv_dir(:hello_kiosk_brain)), "bin", "env4read"])

    if File.exists?(exe) do
      {out, rc} = System.cmd(exe, [Integer.to_string(bus)], stderr_to_stdout: true)

      if rc == 0 do
        case parse(out) do
          %{temperature: nil, pressure: nil} -> {:error, String.trim(out)}
          v -> {:ok, Map.put(v, :at, System.system_time(:second))}
        end
      else
        {:error, String.trim(out)}
      end
    else
      {:error, :no_env4read}
    end
  end

  @doc """
  `env4read` の出力(`sht` / `sht3` / `bmp` / `qmp` の行)を値に直す。読めなかった側は nil。
  model は応答したチップの組み合わせから決める。
  """
  def parse(out) do
    lines = String.split(out, "\n", trim: true) |> Enum.map(&String.split/1)

    {sht, {t, rh}} =
      Enum.find_value(lines, {nil, {nil, nil}}, fn
        ["sht", hex] -> with {_, _} = v <- sht(hex, :sht40), do: {:sht40, v}
        ["sht3", hex] -> with {_, _} = v <- sht(hex, :sht30), do: {:sht30, v}
        _ -> nil
      end)

    {baro, {bt, p}} =
      Enum.find_value(lines, {nil, {nil, nil}}, fn
        ["bmp", "58", calib, raw] -> with {_, _} = v <- bmp280(calib, raw), do: {:bmp280, v}
        ["qmp", "5c", calib, raw] -> with {_, _} = v <- qmp6988(calib, raw), do: {:qmp6988, v}
        _ -> nil
      end)

    model =
      case {sht, baro} do
        {:sht40, :bmp280} -> "ENV IV"
        {:sht30, :qmp6988} -> "ENV III"
        {:sht30, :bmp280} -> "ENV II"
        _ -> "ENV"
      end

    %{model: model, temperature: t, humidity: rh, pressure: p, bmp_temperature: bt}
  end

  # 温度の式は SHT30 と SHT40 で同じ。湿度は SHT40 が -6 + 125x、SHT30 が 100x
  defp sht(hex, kind) do
    with {:ok, <<t::16, tc, h::16, hc>>} <- Base.decode16(hex, case: :mixed),
         true <- crc8(<<t::16>>) == tc and crc8(<<h::16>>) == hc do
      rh = if kind == :sht40, do: -6.0 + 125.0 * h / 65535.0, else: 100.0 * h / 65535.0
      {Float.round(-45.0 + 175.0 * t / 65535.0, 1), Float.round(min(max(rh, 0.0), 100.0), 1)}
    else
      _ -> nil
    end
  end

  # CRC-8(多項式 0x31、初期値 0xFF)
  defp crc8(bin) do
    import Bitwise

    for <<b <- bin>>, reduce: 0xFF do
      crc ->
        Enum.reduce(1..8, bxor(crc, b), fn _, c ->
          if band(c, 0x80) != 0, do: band(bxor(c <<< 1, 0x31), 0xFF), else: band(c <<< 1, 0xFF)
        end)
    end
  end

  defp bmp280(calib, raw) do
    with {:ok,
          <<t1::little-16, t2::little-signed-16, t3::little-signed-16, p1::little-16,
            p2::little-signed-16, p3::little-signed-16, p4::little-signed-16,
            p5::little-signed-16, p6::little-signed-16, p7::little-signed-16,
            p8::little-signed-16, p9::little-signed-16>>} <- Base.decode16(calib, case: :mixed),
         {:ok, <<adc_p::20, _::4, adc_t::20, _::4>>} <- Base.decode16(raw, case: :mixed),
         # 0x80000 は「測っていない」ときの値
         true <- adc_p != 0x80000 and adc_t != 0x80000 do
      v1 = (adc_t / 16384.0 - t1 / 1024.0) * t2
      v2 = (adc_t / 131_072.0 - t1 / 8192.0) * (adc_t / 131_072.0 - t1 / 8192.0) * t3
      t_fine = v1 + v2

      a1 = t_fine / 2.0 - 64000.0
      a2 = a1 * a1 * p6 / 32768.0
      a2 = a2 + a1 * p5 * 2.0
      a2 = a2 / 4.0 + p4 * 65536.0
      a1 = (p3 * a1 * a1 / 524_288.0 + p2 * a1) / 524_288.0
      a1 = (1.0 + a1 / 32768.0) * p1

      if a1 == 0.0 do
        nil
      else
        p = 1_048_576.0 - adc_p
        p = (p - a2 / 4096.0) * 6250.0 / a1
        b1 = p9 * p * p / 2_147_483_648.0
        b2 = p * p8 / 32768.0
        p = p + (b1 + b2 + p7) / 16.0
        {Float.round(t_fine / 5120.0, 1), Float.round(p / 100.0, 1)}
      end
    else
      _ -> nil
    end
  end

  # QMP6988: M5Unit-ENV(QMP6988.cpp)と同じ整数の計算。温度は 1/256 ℃、気圧は 1/16 Pa で出る。
  # 300〜1100 hPa を外れた値は捨てる
  defp qmp6988(calib, raw) do
    import Bitwise

    with {:ok,
          <<b00h::16, bt1::signed-16, bt2::signed-16, bp1::signed-16, b11::signed-16,
            bp2::signed-16, b12::signed-16, b21::signed-16, bp3::signed-16, a0h::16,
            a1::signed-16, a2::signed-16, b00l::4, a0l::4>>} <- Base.decode16(calib, case: :mixed),
         {:ok, <<p_read::24, t_read::24>>} <- Base.decode16(raw, case: :mixed) do
      s20 = fn v -> if v >= 0x80000, do: v - 0x100000, else: v end
      a0 = s20.(a0h <<< 4 ||| a0l)
      b00 = s20.(b00h <<< 4 ||| b00l)
      a1 = 3608 * a1 - 1_731_677_965
      a2 = 16889 * a2 - 87_619_360
      bt1 = 2982 * bt1 + 107_370_906
      bt2 = 329_854 * bt2 + 108_083_093
      bp1 = 19923 * bp1 + 1_133_836_764
      b11 = 2406 * b11 + 118_215_883
      bp2 = 3079 * bp2 - 181_579_595
      b12 = 6846 * b12 + 85_590_281
      b21 = 13836 * b21 + 79_333_336
      bp3 = 2915 * bp3 + 157_155_561

      dt = t_read - 8_388_608
      dp = p_read - 8_388_608

      w2 = (((a2 * dt) >>> 14) * dt) >>> 10
      tx = (a0 + (div(a1 * dt + w2, 32767) >>> 19)) >>> 4

      w1 = bt1 * tx + ((bp1 * dp) >>> 5)

      w3 =
        ((((bt2 * tx) >>> 1) * tx) >>> 8) + ((((b11 * tx) >>> 4) * dp) >>> 1) +
          ((((bp2 * dp) >>> 13) * dp) >>> 1)

      w1 = w1 + (w3 >>> 14)

      w3 =
        ((((b12 * tx * tx) >>> 22) * dp) >>> 1) +
          ((((((b21 * tx) >>> 6) * dp) >>> 23) * dp) >>> 1) +
          ((((bp3 * dp) >>> 12) * dp) >>> 23) * dp

      w1 = w1 + (w3 >>> 15)
      pr = (div(w1, 32767) >>> 11) + b00
      hpa = pr / 16.0 / 100.0

      if hpa >= 300.0 and hpa <= 1100.0,
        do: {Float.round(tx / 256.0, 1), Float.round(hpa, 1)},
        else: nil
    else
      _ -> nil
    end
  end
end

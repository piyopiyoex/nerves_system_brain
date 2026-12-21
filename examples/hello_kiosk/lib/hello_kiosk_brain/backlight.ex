defmodule HelloKioskBrain.Backlight do
  @moduledoc """
  LCD バックライトの明るさ(実機の最大輝度まで + 消灯)。

  PWM0 を使用する実験用 DTB と `BRAIN_KIOSK_PWM=1` でビルドした firmware が必要。
  PW-SH6 では PWM0 が GPIO3_16 と GPIO3_4 の両方に出る。消灯時だけ GPIO3_4 を LOW にし、
  点灯時は PWM を再開してから保存しておいた GPIO 設定へ戻す。

  段階(1..max)は `/data/hello_kiosk/kiosk_settings.term` に保存し、起動時に `apply_saved/0` で反映する。
  """
  import Bitwise, only: [band: 2, bnot: 1, bsl: 2, bsr: 2]

  alias HelloKioskBrain.Mixer

  @dir "/sys/class/backlight/backlight@0"
  @fallback_levels 5

  # i.MX28 MUXSEL6 bits 9:8 select GPIO3_4. 3 = GPIO, 2 = PWM0.
  @muxsel6 0x80018160
  @dout3 0x80018730
  @doe3 0x80018B30
  @pin34_mask 0x10
  @pin34_mux_shift 8
  @saved_key {__MODULE__, :pad34_saved}
  @resync_delay_ms 10

  @doc "Brain 向け調光が設定で有効か。"
  def configured? do
    Application.get_env(:hello_kiosk_brain, :target) == :brain and
      Application.get_env(:hello_kiosk_brain, :backlight_enabled, false)
  end

  def available? do
    configured?() and match?({:ok, _}, hardware_max())
  end

  @doc "実機の最大輝度。取得できない場合は従来の 5 段階。"
  def max do
    case hardware_max() do
      {:ok, n} -> n
      :error -> @fallback_levels
    end
  end

  @doc "保存されている明るさの段階(1..max)。既定は最大。"
  def level, do: Mixer.get_setting(:bl, max()) |> clamp(max())

  @doc "段階(1..max)を設定して即反映・保存し、設定後の段階を返す。"
  def set_level(n) when is_integer(n) do
    if available?() do
      n = clamp(n, max())

      case write_raw(n) do
        :ok ->
          Mixer.put_setting(:bl, n)
          n

        _ ->
          :error
      end
    else
      :error
    end
  end

  @doc "保存済みの段階を反映する(起動時・点灯時)。"
  def apply_saved, do: if(available?(), do: write_raw(level()), else: :error)

  def on, do: apply_saved()

  @doc "減光: いちばん暗い段階(1)にする(保存値は変えない)。"
  def dim, do: if(available?(), do: write_raw(1), else: :error)

  @doc "消灯。設定値を保ったまま PWM0 の第2出力 GPIO3_4 も LOW にする。"
  def off do
    if available?() do
      with :ok <- write_sysfs(0),
           :ok <- pad34_off() do
        :ok
      end
    else
      :error
    end
  end

  @doc "sysfs の現在値(0..max_brightness)。無ければ :error"
  def get, do: read_int("brightness")

  # テスト用。GPIO3_4 を LOW にしてから GPIO に切り替える順序を固定する。
  @doc false
  def pad34_off_operations do
    [
      {@dout3 + 8, @pin34_mask},
      {@doe3 + 4, @pin34_mask},
      {@muxsel6 + 4, 0x300}
    ]
  end

  # MUX は GPIO(3) から saved_mux へ不要な bit だけを clear して戻す。
  # PWM0 の MUX(2) へ戻るとき一度 AUART1_RX(0) を通るのを避ける。
  @doc false
  def pad34_restore_operations(%{mux: mux, doe: doe, dout: dout}) do
    clear_mux_bits = band(bnot(mux), 0x3)

    mux_ops =
      if clear_mux_bits == 0 do
        []
      else
        [{@muxsel6 + 8, bsl(clear_mux_bits, @pin34_mux_shift)}]
      end

    mux_ops ++ [pin_write_operation(@dout3, dout), pin_write_operation(@doe3, doe)]
  end

  defp write_raw(value) when value > 0 do
    case :persistent_term.get(@saved_key, nil) do
      nil ->
        write_sysfs(value)

      saved ->
        with :ok <- devmem_write(@dout3 + 4, @pin34_mask),
             :ok <- Process.sleep(@resync_delay_ms),
             :ok <- write_sysfs(value),
             :ok <- Process.sleep(@resync_delay_ms),
             :ok <- run_operations(pad34_restore_operations(saved)) do
          :persistent_term.erase(@saved_key)
          :ok
        else
          error ->
            # 点灯の途中で失敗した場合は GPIO LOW に戻し、保存状態を残して再試行する。
            _ = devmem_write(@dout3 + 8, @pin34_mask)
            error
        end
    end
  end

  defp write_raw(0), do: write_sysfs(0)

  defp pad34_off do
    with {:ok, saved} <- saved_pad34() do
      :persistent_term.put(@saved_key, saved)
      run_operations(pad34_off_operations())
    end
  end

  defp saved_pad34 do
    case :persistent_term.get(@saved_key, nil) do
      nil ->
        with {:ok, muxsel6} <- devmem_read(@muxsel6),
             {:ok, dout3} <- devmem_read(@dout3),
             {:ok, doe3} <- devmem_read(@doe3) do
          {:ok,
           %{
             mux: band(bsr(muxsel6, @pin34_mux_shift), 0x3),
             dout: band(bsr(dout3, 4), 0x1),
             doe: band(bsr(doe3, 4), 0x1)
           }}
        end

      saved ->
        {:ok, saved}
    end
  end

  defp run_operations(operations) do
    Enum.reduce_while(operations, :ok, fn {address, value}, :ok ->
      case devmem_write(address, value) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp pin_write_operation(register, 1), do: {register + 4, @pin34_mask}
  defp pin_write_operation(register, 0), do: {register + 8, @pin34_mask}

  defp write_sysfs(v) do
    case File.write(Path.join(@dir, "brightness"), Integer.to_string(v)) do
      :ok -> :ok
      _ -> :error
    end
  end

  defp devmem_read(address) do
    with path when is_binary(path) <- devmem_path(),
         {output, 0} <- System.cmd(path, [hex(address)], stderr_to_stdout: true),
         "0x" <> digits <- String.trim(output),
         {value, ""} <- Integer.parse(digits, 16) do
      {:ok, value}
    else
      _ -> :error
    end
  rescue
    _ -> :error
  end

  defp devmem_write(address, value) do
    with path when is_binary(path) <- devmem_path(),
         {_output, 0} <- System.cmd(path, [hex(address), hex(value)], stderr_to_stdout: true) do
      :ok
    else
      _ -> :error
    end
  rescue
    _ -> :error
  end

  defp devmem_path, do: Application.app_dir(:hello_kiosk_brain, ["priv", "bin", "devmem"])

  defp read_int(name) do
    with {:ok, s} <- File.read(Path.join(@dir, name)),
         {v, ""} <- Integer.parse(String.trim(s)) do
      v
    else
      _ -> :error
    end
  end

  defp hardware_max, do: parse_max(read_int("max_brightness"))

  @doc false
  def parse_max(n) when is_integer(n) and n > 0, do: {:ok, n}
  def parse_max(_), do: :error

  @doc false
  def clamp(n, maximum) when is_integer(n), do: n |> Kernel.max(1) |> min(maximum)
  def clamp(_, maximum), do: maximum

  defp hex(value), do: "0x" <> Integer.to_string(value, 16)
end

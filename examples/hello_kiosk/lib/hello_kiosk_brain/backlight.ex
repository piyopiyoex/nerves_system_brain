defmodule HelloKioskBrain.Backlight do
  @moduledoc """
  LCD バックライトの明るさ(実機の最大輝度まで + 消灯)。

  PWM0 を使用する実験用 DTB と `BRAIN_KIOSK_PWM=1` でビルドした firmware が必要。

  段階(1..max)は `/data/hello_kiosk/kiosk_settings.term` に保存し、起動時に `apply_saved/0` で反映する。
  """
  alias HelloKioskBrain.Mixer

  @dir "/sys/class/backlight/backlight@0"
  @fallback_levels 5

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

        :error ->
          :error
      end
    else
      :error
    end
  end

  @doc "保存済みの段階を反映する(起動時・点灯時)。"
  def apply_saved, do: if(available?(), do: write_raw(level()), else: :error)

  def on, do: apply_saved()
  def dim, do: if(available?(), do: write_raw(1), else: :error)
  def off, do: if(available?(), do: write_raw(0), else: :error)

  @doc "sysfs の現在値(0..max_brightness)。無ければ :error"
  def get, do: read_int("brightness")

  defp write_raw(v) do
    case File.write(Path.join(@dir, "brightness"), Integer.to_string(v)) do
      :ok -> :ok
      _ -> :error
    end
  end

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
end

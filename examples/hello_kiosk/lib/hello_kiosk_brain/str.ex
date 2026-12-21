defmodule HelloKioskBrain.Str do
  @moduledoc """
  PW-SH6 suspend-to-RAM integration for the experimental `strres.ko` module.

  Loading the module and entering STR both require explicit `/root/str_enabled`
  opt-in. The Kiosk adds a second gate: a fresh battery monitor read must confirm
  that 5V input is absent. Missing power data leaves the device in shallow
  standby.
  """
  require Logger
  import Bitwise

  @flag "/root/str_enabled"
  @state "/sys/power/state"
  @mod_args ["dry_run=0", "stage=2", "ssp=1", "lradc=1", "saif=1", "pmops=1", "drm=1"]
  @rtc_p2 "0x80056080"
  @rtc_p4 "0x800560A0"
  @rtc_seconds "0x80056030"
  @rtc_alarm "0x80056040"
  @rtc_p0 "0x80056060"
  @rtc_p0_set "0x80056064"
  @rtc_p0_clr "0x80056068"
  @p0_alarm_en 0x04
  @p0_alarm_wake_en 0x02
  @p0_alarm_wake 0x80

  @doc "Machine-level opt-in flag."
  def flag?, do: File.exists?(@flag)

  @doc "Whether `strres.ko` is present in the running kernel."
  def loaded? do
    case File.read("/proc/modules") do
      {:ok, modules} -> String.contains?(modules, "strres")
      _ -> false
    end
  end

  @doc "Whether explicit opt-in, a loaded module, and `mem` suspend are all available."
  def enabled? do
    flag?() and loaded?() and
      case File.read(@state) do
        {:ok, states} -> "mem" in String.split(states)
        _ -> false
      end
  end

  @doc "Strict gate: only a confirmed absence of external 5V permits STR."
  def allowed?(module_ready?, on_5v?), do: module_ready? == true and on_5v? == false

  @doc "Load the STR module only for a machine that has explicitly opted in."
  def load_module do
    cond do
      not flag?() ->
        {:skip, :no_flag}

      loaded?() ->
        :already

      true ->
        priv = to_string(:code.priv_dir(:hello_kiosk_brain))
        ko = Path.join([priv, "kmod", "strres.ko"])
        ldmod = Path.join([priv, "bin", "ldmod"])

        cond do
          not File.exists?(ko) ->
            {:error, :no_module}

          not File.exists?(ldmod) ->
            {:error, :no_ldmod}

          true ->
            case System.cmd(ldmod, [ko | @mod_args], stderr_to_stdout: true) do
              {_, 0} ->
                Logger.info("Str: module loaded")
                :ok

              {out, rc} ->
                message = String.trim(out)
                Logger.warning("Str: module load failed rc=#{rc} #{message}")
                {:error, {rc, message}}
            end
        end
    end
  rescue
    error -> {:error, error}
  end

  @doc "Suspend until the physical wake source or an optional RTC alarm resumes Linux."
  def suspend(devmem, wake_after_s \\ 0)

  def suspend(devmem, wake_after_s) when is_binary(devmem) do
    with true <- enabled?() || {:error, :not_enabled},
         true <-
           allowed?(true, HelloKioskBrain.Battery.on_5v_now()) || {:error, :power_not_confirmed},
         true <- (is_integer(wake_after_s) and wake_after_s >= 0) || {:error, :invalid_alarm},
         :ok <- sync_filesystems(),
         :ok <- safe(fn -> HelloKioskBrain.BrainClock.suspend() end) do
      result =
        case maybe_set_alarm(devmem, wake_after_s) do
          :ok -> File.write(@state, "mem")
          {:error, reason} -> {:error, {:alarm, reason}}
        end

      # The code below runs only after the kernel has resumed, or after a failed entry.
      wake_src = if wake_after_s > 0, do: clear_alarm(devmem), else: :not_armed
      clock = safe(fn -> HelloKioskBrain.BrainClock.resume() end)
      secs = off_seconds(devmem)

      case result do
        :ok -> {:ok, secs, clock, wake_src}
        {:error, reason} -> {:error, {:suspend, reason}, secs, clock, wake_src}
      end
    else
      {:error, reason} -> {:error, reason, nil, nil, :not_started}
      false -> {:error, :not_enabled, nil, nil, :not_started}
    end
  rescue
    error -> {:error, error, nil, nil, :unknown}
  end

  def suspend(_, _), do: {:error, :no_devmem, nil, nil, :not_started}

  defp sync_filesystems do
    case System.cmd("/bin/busybox", ["sync"], stderr_to_stdout: true) do
      {_, 0} -> :ok
      {_, rc} -> {:error, {:sync_rc, rc}}
    end
  rescue
    error -> {:error, {:sync, error}}
  end

  defp maybe_set_alarm(_devmem, 0), do: :ok
  defp maybe_set_alarm(devmem, seconds), do: set_alarm(devmem, seconds)

  defp set_alarm(devmem, seconds) do
    with {:ok, now} <- reg(devmem, @rtc_seconds),
         :ok <- wr(devmem, @rtc_p0_clr, @p0_alarm_wake),
         :ok <- wr(devmem, @rtc_alarm, now + seconds),
         :ok <- wr(devmem, @rtc_p0_set, @p0_alarm_en ||| @p0_alarm_wake_en) do
      :ok
    else
      _ -> {:error, :rtc_alarm_setup}
    end
  end

  defp clear_alarm(devmem) do
    src =
      case reg(devmem, @rtc_p0) do
        {:ok, p0} when (p0 &&& @p0_alarm_wake) != 0 -> :alarm
        {:ok, _} -> :button_or_lid
        _ -> :unknown
      end

    case wr(devmem, @rtc_p0_clr, @p0_alarm_en ||| @p0_alarm_wake_en ||| @p0_alarm_wake) do
      :ok -> src
      _ -> :unknown
    end
  end

  defp wr(devmem, address, value) do
    case System.cmd(devmem, [address, "0x" <> Integer.to_string(value, 16)],
           stderr_to_stdout: true
         ) do
      {_, 0} -> :ok
      {out, rc} -> {:error, {rc, String.trim(out)}}
    end
  rescue
    error -> {:error, error}
  end

  defp reg(devmem, address) do
    case System.cmd(devmem, [address], stderr_to_stdout: true) do
      {out, 0} ->
        case out |> String.trim() |> String.replace_prefix("0x", "") |> Integer.parse(16) do
          {value, _} -> {:ok, value}
          _ -> :error
        end

      _ ->
        :error
    end
  rescue
    _ -> :error
  end

  defp safe(fun) do
    fun.()
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  @doc "Seconds recorded by `strres.ko`; returns `nil` when the values are unavailable."
  def off_seconds(devmem) when is_binary(devmem) do
    with {:ok, before} <- reg(devmem, @rtc_p2),
         {:ok, after_resume} <- reg(devmem, @rtc_p4),
         true <- after_resume >= before do
      after_resume - before
    else
      _ -> nil
    end
  end

  def off_seconds(_), do: nil
end

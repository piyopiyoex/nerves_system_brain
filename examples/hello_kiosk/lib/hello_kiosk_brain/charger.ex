defmodule HelloKioskBrain.Charger do
  @moduledoc """
  Experimental PW-SH6 charge control through the i.MX28 HW_POWER block.

  Register writes require the explicit `:charger_control_enabled` target
  configuration. It defaults to false. Read-only status remains available in
  the default build. Battery temperature and actual charge current are not
  measured by this application. Charge starts are gated by the SoC sensor with
  a 75 C stop / 65 C restart hysteresis; that is not a battery temperature
  measurement.
  """
  use GenServer
  require Logger

  alias HelloKioskBrain.{Battery, ChargerPolicy, Mixer, PowerDiagnostics}

  @charge 0x80044030
  @v5ctrl 0x80044010
  @dcdc4p2 0x80044080
  @thermal 0x80044120
  @sts 0x800440C0
  @set 0x80044034
  @clr 0x80044038
  @pwd 0x10000
  @iset_mask 0x3F
  @start_ma 80
  @poll_ms 30_000
  @rest_ms 1_500
  @log "/root/charger.log"
  @log_max 300
  @diagnostic_registers [
    charge: @charge,
    v5ctrl: @v5ctrl,
    dcdc4p2: @dcdc4p2,
    thermal: @thermal,
    status: @sts
  ]

  def start_link(opts \\ []) do
    case Keyword.get(opts, :name, __MODULE__) do
      nil -> GenServer.start_link(__MODULE__, opts)
      name -> GenServer.start_link(__MODULE__, opts, name: name)
    end
  end

  @doc "Whether the target build explicitly permits PMU register writes."
  def control_available?,
    do: Application.get_env(:hello_kiosk_brain, :charger_control_enabled, false)

  @doc "Read the control status without enabling charge control."
  def status(server \\ __MODULE__), do: GenServer.call(server, :status)

  @doc "Read a one-shot PMU and battery snapshot. This function never writes to HW_POWER registers."
  def diagnostics(server \\ __MODULE__), do: GenServer.call(server, :diagnostics)

  @doc "Set the desired charge-control state. Enabling is rejected unless the target build opted in."
  def set_enabled(on?, server \\ __MODULE__) when is_boolean(on?),
    do: GenServer.call(server, {:set_enabled, on?})

  @doc "Set the requested current to the nearest supported PMU value (50, 80, 120, 150, or 200 mA)."
  def set_current_ma(ma, server \\ __MODULE__) when is_integer(ma),
    do: GenServer.call(server, {:set_current, ma})

  def charging?(server \\ __MODULE__) do
    case status(server) do
      %{charging: charging} -> charging
      _ -> nil
    end
  catch
    _, _ -> nil
  end

  def ir_drop_mv(server \\ __MODULE__) do
    case status(server) do
      %{charging: true, current_code: code} -> round(ChargerPolicy.current_ma(code) * 0.65)
      _ -> 0
    end
  catch
    _, _ -> 0
  end

  @impl true
  def init(opts) do
    Process.send_after(self(), :poll, @poll_ms)
    enabled = Keyword.get(opts, :enabled, Mixer.get_setting(:chg, 0) == 1)
    code = configured_current_code(opts)

    state = %{
      io: Keyword.get(opts, :io),
      hardware_enabled: Keyword.get(opts, :hardware_control_enabled, control_available?()),
      enabled: enabled,
      current_code: code,
      charging: nil,
      why: "起動",
      power_state: nil,
      temperature_reader: Keyword.get(opts, :temperature_reader),
      cpu_temp_c: nil,
      thermal_hold: false
    }

    {:ok, %{state | charging: read_charging(state)}}
  end

  @impl true
  def handle_call(:status, _from, state) do
    {:reply,
     %{
       enabled: state.enabled and state.hardware_enabled,
       hardware_control_enabled: state.hardware_enabled,
       charging: state.charging,
       charge_register_enabled: state.charging,
       actual_charge_current_ma: :not_measured,
       current_code: state.current_code,
       ma: ChargerPolicy.current_ma(state.current_code),
       cpu_temp_c: state.cpu_temp_c,
       thermal_hold: state.thermal_hold,
       start_mv: ChargerPolicy.start_mv(),
       stop_mv: ChargerPolicy.stop_mv(),
       why: state.why
     }, state}
  end

  def handle_call(:diagnostics, _from, state) do
    registers = read_diagnostic_registers(state)

    {:reply,
     %{
       sampled_at: DateTime.utc_now(),
       battery: safe_battery_status(),
       five_v_present_now: safe_5v_present_now(),
       control: %{
         build_allows_register_writes: state.hardware_enabled,
         software_enabled: state.enabled
       },
       registers: registers,
       decoded: PowerDiagnostics.decode(registers)
     }, state}
  end

  def handle_call({:set_enabled, true}, _from, %{hardware_enabled: false} = state),
    do: {:reply, {:error, :disabled_in_build}, state}

  def handle_call({:set_enabled, on?}, _from, state) do
    Mixer.put_setting(:chg, if(on?, do: 1, else: 0))
    state = %{state | enabled: on?}

    state =
      if not on? and state.hardware_enabled,
        do: stop(state, :disabled),
        else: state

    if on?, do: send(self(), :poll)
    {:reply, :ok, state}
  end

  def handle_call({:set_current, ma}, _from, state) do
    code = ChargerPolicy.current_code(ma)
    selected_ma = ChargerPolicy.current_ma(code)
    Mixer.put_setting(:chg_ma, selected_ma)
    state = %{state | current_code: code}

    state =
      cond do
        not state.hardware_enabled -> state
        not state.enabled and state.charging != false -> stop(state, :disabled)
        state.enabled and state.charging == true -> resume(state)
        state.enabled and is_nil(state.charging) -> stop(state, :charge_state_unavailable)
        true -> state
      end

    {:reply, selected_ma, state}
  end

  @impl true
  def handle_info(:poll, state) do
    Process.send_after(self(), :poll, @poll_ms)
    previous_power_state = state.power_state
    state = decide(state)
    {:noreply, record_power_state(state, previous_power_state)}
  end

  def handle_info(_, state), do: {:noreply, state}

  defp record_power_state(state, previous) do
    battery = safe_battery_status()

    current =
      HelloKioskBrain.PowerState.classify(battery, %{
        charging: state.charging,
        start_mv: ChargerPolicy.start_mv()
      })

    case {previous, current} do
      {nil, _} ->
        %{state | power_state: current}

      {:unknown, next} ->
        %{state | power_state: next}

      {_previous, :unknown} ->
        state

      {same, same} ->
        state

      {previous, next} ->
        HelloKioskBrain.PowerLog.event(
          "電源",
          "#{HelloKioskBrain.PowerState.label(previous)} → #{HelloKioskBrain.PowerState.label(next)}"
        )

        %{state | power_state: next}
    end
  end

  defp safe_battery_status do
    Battery.status()
  rescue
    _ -> nil
  catch
    _, _ -> nil
  end

  defp safe_5v_present_now do
    Battery.on_5v_now()
  rescue
    _ -> nil
  catch
    _, _ -> nil
  end

  defp decide(%{hardware_enabled: false} = state), do: %{state | charging: read_charging(state)}

  defp decide(state) do
    case Battery.status() do
      %{mv: mv, on_5v: on_5v} = sample when is_integer(mv) and is_boolean(on_5v) ->
        state = %{state | charging: read_charging(state)}

        cond do
          not state.enabled and state.charging == true ->
            stop(state, :disabled, mv)

          not state.enabled ->
            state

          true ->
            case temperature_gate(state) do
              {state, {:stop, reason}} -> block_charge(state, reason, mv)
              {state, :continue} -> decide_enabled(state, sample, mv)
            end
        end

      _ ->
        state = %{state | charging: read_charging(state)}

        cond do
          state.charging == true and not state.enabled ->
            stop(state, :disabled)

          state.charging == true ->
            stop(state, :battery_read_failed)

          true ->
            state
        end
    end
  rescue
    _ -> stop_on_sample_failure(state)
  catch
    _, _ -> stop_on_sample_failure(state)
  end

  defp stop_on_sample_failure(state) do
    state = %{state | charging: read_charging(state)}

    if state.hardware_enabled and state.charging != false,
      do: stop(state, :battery_read_failed),
      else: state
  rescue
    _ -> state
  catch
    _, _ -> state
  end

  defp decide_enabled(state, sample, mv) do
    case ChargerPolicy.action(state.enabled, state.charging, sample, state.current_code) do
      {:stop, reason} -> stop(state, reason, mv)
      :start -> start_charge(state, mv)
      :measure_rest -> measure_rest(state, mv)
      :idle -> state
    end
  end

  defp temperature_gate(state) do
    temperature_c = read_temperature(state)
    hot_c = Application.get_env(:hello_kiosk_brain, :chg_hot_c, 75)
    cool_c = Application.get_env(:hello_kiosk_brain, :chg_cool_c, 65)

    case ChargerPolicy.temperature_action(state.thermal_hold, temperature_c, hot_c, cool_c) do
      {:stop, reason, holding?} ->
        {%{state | cpu_temp_c: temperature_c, thermal_hold: holding?}, {:stop, reason}}

      {:continue, holding?} ->
        {%{state | cpu_temp_c: temperature_c, thermal_hold: holding?}, :continue}
    end
  end

  defp read_temperature(%{temperature_reader: reader}) when is_function(reader, 0) do
    reader.()
  rescue
    _ -> nil
  catch
    _, _ -> nil
  end

  defp read_temperature(_state), do: Battery.cpu_temp_c()

  defp block_charge(%{charging: false} = state, reason, _mv),
    do: %{state | why: "充電開始を保留: #{temperature_reason(reason)}"}

  defp block_charge(state, reason, mv), do: stop(state, reason, mv)

  defp measure_rest(state, mv) do
    if write_ok?(write(state, @set, @pwd)) do
      case verify_powered_down(state) do
        :ok ->
          Process.sleep(@rest_ms)

          case ChargerPolicy.after_rest(Battery.read_mv_now()) do
            {:stop, reason} -> stop(state, reason, mv)
            :resume -> resume(state)
          end

        {:error, reason} ->
          stop(state, "pause_readback_failed #{inspect(reason)}", mv)
      end
    else
      stop(state, :pause_write_failed, mv)
    end
  end

  defp start_charge(state, mv) do
    case temperature_gate(state) do
      {state, {:stop, reason}} ->
        block_charge(state, reason, mv)

      {state, :continue} ->
        start_charge_if_powered(state, mv)
    end
  end

  defp start_charge_if_powered(state, mv) do
    case safe_5v_present_now() do
      true ->
        case run_start_writes(state, ChargerPolicy.start_writes(state.current_code)) do
          :ok ->
            case verify_charge_register(state, true, state.current_code, 0x4) do
              :ok ->
                finish(
                  state,
                  true,
                  "充電開始(#{ChargerPolicy.current_ma(state.current_code)} mA)",
                  mv
                )

              {:error, reason} ->
                stop(state, "start_readback_failed #{inspect(reason)}", mv)
            end

          {:error, command} ->
            stop(state, "start_write_failed #{inspect(command)}", mv)
        end

      false ->
        stop(state, :no_5v, mv)

      _ ->
        stop(state, :power_source_read_failed, mv)
    end
  end

  defp resume(%{enabled: false} = state), do: stop(state, :disabled)

  defp resume(state) do
    case temperature_gate(state) do
      {state, {:stop, reason}} ->
        block_charge(state, reason, nil)

      {state, :continue} ->
        resume_if_powered(state)
    end
  end

  defp resume_if_powered(state) do
    case safe_5v_present_now() do
      true ->
        case run_start_writes(state, ChargerPolicy.start_writes(state.current_code)) do
          :ok ->
            case verify_charge_register(state, true, state.current_code, 0x4) do
              :ok -> %{state | charging: read_charging(state)}
              {:error, reason} -> stop(state, "resume_readback_failed #{inspect(reason)}")
            end

          {:error, command} ->
            stop(state, "resume_write_failed #{inspect(command)}")
        end

      false ->
        stop(state, :no_5v)

      _ ->
        stop(state, :power_source_read_failed)
    end
  end

  defp stop(state, reason, mv \\ nil) do
    errors =
      Enum.reject(Enum.map(ChargerPolicy.stop_writes(), &run_write(state, &1)), &write_ok?/1)

    readback = verify_charge_register(state, false, 0, 0)

    if errors != [] or readback != :ok,
      do:
        Logger.error(
          "Charger: stop sequence failed writes=#{inspect(errors)} readback=#{inspect(readback)}"
        )

    finish(state, false, "充電停止: #{temperature_reason(reason)}", mv)
  end

  defp temperature_reason(:temperature_high), do: "チップ温度が高い"
  defp temperature_reason(:temperature_unavailable), do: "チップ温度を読めない"
  defp temperature_reason(reason), do: reason

  defp finish(state, wanted, why, mv) do
    actual = read_charging(state)
    log(state, "#{why} mv=#{mv} => #{inspect(actual)}")
    if actual != wanted, do: Logger.warning("Charger: expected #{wanted}, got #{inspect(actual)}")
    %{state | charging: actual, why: why}
  end

  defp run_start_writes(state, writes) do
    Enum.reduce_while(writes, :ok, fn command, :ok ->
      if write_ok?(run_write(state, command)), do: {:cont, :ok}, else: {:halt, {:error, command}}
    end)
  end

  defp run_write(state, {:set, value}), do: write(state, @set, value)
  defp run_write(state, {:clear, value}), do: write(state, @clr, value)
  defp write_ok?(:ok), do: true
  defp write_ok?({_, 0}), do: true
  defp write_ok?(_), do: false

  defp read_charging(state) do
    case read(state, @charge) do
      {:ok, value} -> Bitwise.band(value, @pwd) == 0 and Bitwise.band(value, @iset_mask) != 0
      _ -> nil
    end
  end

  defp verify_charge_register(state, enabled?, expected_code, expected_stop_code) do
    case read(state, @charge) do
      {:ok, raw} ->
        decoded = PowerDiagnostics.decode_charge_register(raw)

        if decoded.register_enabled == enabled? and
             decoded.current_request_code == expected_code and
             decoded.stop_current_code == expected_stop_code do
          :ok
        else
          {:error, {:unexpected_register, raw, decoded}}
        end

      _ ->
        {:error, :readback_failed}
    end
  end

  defp verify_powered_down(state) do
    case read(state, @charge) do
      {:ok, raw} ->
        if Bitwise.band(raw, @pwd) != 0, do: :ok, else: {:error, {:unexpected_register, raw}}

      _ ->
        {:error, :readback_failed}
    end
  end

  defp configured_current_code(opts) do
    case Keyword.fetch(opts, :current_code) do
      {:ok, code} when is_integer(code) and code >= 0 ->
        Bitwise.band(code, @iset_mask)

      _ ->
        case Mixer.get_setting(:chg_ma, nil) do
          ma when is_integer(ma) ->
            ChargerPolicy.current_code(ma)

          _ ->
            legacy_code = Mixer.get_setting(:chg_code, div(@start_ma, 10))
            ChargerPolicy.current_code(legacy_code * 10)
        end
    end
  end

  defp read_diagnostic_registers(state) do
    Map.new(@diagnostic_registers, fn {name, address} ->
      value =
        case read(state, address) do
          {:ok, value} when is_integer(value) -> value
          _ -> nil
        end

      {name, value}
    end)
  end

  defp read(%{io: %{read: fun}}, addr) when is_function(fun, 1) do
    fun.(addr)
  rescue
    _ -> :error
  catch
    _, _ -> :error
  end

  defp read(_state, addr) do
    case devmem([hex(addr)]) do
      {out, 0} -> parse_value(out)
      _ -> :error
    end
  rescue
    _ -> :error
  catch
    _, _ -> :error
  end

  defp write(%{hardware_enabled: true, io: %{write: fun}}, addr, value)
       when is_function(fun, 2) do
    fun.(addr, value)
  rescue
    _ -> :error
  catch
    _, _ -> :error
  end

  defp write(%{hardware_enabled: true}, addr, value), do: devmem([hex(addr), hex(value)])
  defp write(_state, _addr, _value), do: :ok

  defp devmem(args) do
    path =
      if File.exists?("/root/devmem"),
        do: "/root/devmem",
        else: Path.join(:code.priv_dir(:hello_kiosk_brain), "bin/devmem")

    System.cmd(path, args, stderr_to_stdout: true)
  rescue
    _ -> {"", 1}
  end

  defp parse_value(out) do
    case out |> String.trim() |> String.replace_prefix("0x", "") |> Integer.parse(16) do
      {value, _} -> {:ok, value}
      _ -> :error
    end
  end

  defp hex(value), do: "0x" <> Integer.to_string(value, 16)

  defp log(state, message) do
    if state.hardware_enabled do
      up =
        case File.read("/proc/uptime") do
          {:ok, text} -> text |> String.split() |> hd()
          _ -> "?"
        end

      line = "uptime=#{up} #{message}\n"
      File.write(@log, line, [:append])

      with {:ok, text} <- File.read(@log),
           lines = String.split(text, "\n", trim: true),
           true <- length(lines) > @log_max do
        File.write(
          @log,
          lines |> Enum.take(-div(@log_max, 2)) |> Enum.join("\n") |> Kernel.<>("\n")
        )
      end
    end

    Logger.info("Charger: " <> message)
  rescue
    _ -> :ok
  end
end

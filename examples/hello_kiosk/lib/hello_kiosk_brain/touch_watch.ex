defmodule HelloKioskBrain.TouchWatch do
  @moduledoc """
  LRADC タッチ入力が停止した兆候を監視し、同じ状態を続けて確認した場合に限り再測定を促す。

  `CTRL1` のタッチ検出割り込みが無効で、チャネル 6/7 の割り込みだけが有効な状態が
  2 回続き、対応する割り込み回数も変わらない場合に `CTRL0_SET` へ書き込む。
  復旧操作は `/data/hello_kiosk/touch_watch.log` に記録する。
  """
  use GenServer
  import Bitwise
  require Logger

  @period_ms 3_000
  @first_ms 20_000
  @ctrl0_set 0x80050004
  @ctrl1 0x80050010
  @channel_irq_enable 0x00C00000
  @touch_detect_irq_enable 0x01000000
  @irq_names ["mxs-lradc-touchscreen", "mxs-lradc-channel6", "mxs-lradc-channel7"]
  @log_path "/data/hello_kiosk/touch_watch.log"
  @max_log_bytes 64 * 1024

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "監視状態を返す。"
  def status(name \\ __MODULE__), do: GenServer.call(name, :status)

  @doc false
  def candidate_channels(ctrl1) when is_integer(ctrl1) do
    channels = (ctrl1 &&& @channel_irq_enable) >>> 16

    if channels != 0 and (ctrl1 &&& @touch_detect_irq_enable) == 0 do
      {:stuck_candidate, channels}
    else
      :normal
    end
  end

  @doc false
  def observe(previous, ctrl1, irq_counts) when is_integer(ctrl1) and is_list(irq_counts) do
    case candidate_channels(ctrl1) do
      :normal ->
        {:normal, nil}

      {:stuck_candidate, channels} ->
        signature = {channels, irq_counts}

        if previous == signature do
          {:kick, channels, signature}
        else
          {:suspected, signature}
        end
    end
  end

  @doc false
  def parse_irq_counts(text) when is_binary(text) do
    counts =
      text
      |> String.split("\n")
      |> Enum.reduce(%{}, fn line, acc ->
        case parse_irq_line(line) do
          {name, count} -> Map.put(acc, name, count)
          nil -> acc
        end
      end)

    if Enum.all?(@irq_names, &Map.has_key?(counts, &1)) do
      {:ok, Enum.map(@irq_names, &{&1, Map.fetch!(counts, &1)})}
    else
      :error
    end
  end

  @impl true
  def init(opts) do
    hardware? = Keyword.get(opts, :hardware, true)
    first_ms = Keyword.get(opts, :first_ms, @first_ms)

    if hardware? do
      Process.send_after(self(), :tick, first_ms)
    end

    {:ok,
     %{
       enabled: hardware?,
       devmem: Keyword.get(opts, :devmem, resolve_devmem()),
       irq_path: Keyword.get(opts, :irq_path, "/proc/interrupts"),
       log_path: Keyword.get(opts, :log_path, @log_path),
       period_ms: Keyword.get(opts, :period_ms, @period_ms),
       suspect: nil,
       checks: 0,
       rapid:
         Keyword.get(
           opts,
           :rapid,
           Application.get_env(:hello_kiosk_brain, :rapid_touch_recovery, false)
         ) == true,
       attempts: 0,
       cleared: 0,
       outcome: nil,
       kicks: 0,
       last_ctrl1: nil,
       last_irq_counts: nil,
       last_kick: nil,
       last_error: nil,
       mode: if(hardware?, do: :waiting, else: :disabled)
     }}
  end

  @impl true
  def handle_call(:status, _from, state),
    do: {:reply, Map.drop(state, [:devmem, :irq_path, :log_path]), state}

  @impl true
  def handle_info(:tick, %{enabled: true} = state) do
    next = check(%{state | checks: state.checks + 1})
    delay = if next.rapid and next.attempts > 0, do: 20, else: next.period_ms
    Process.send_after(self(), :tick, delay)
    {:noreply, next}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @doc false
  def check(%{enabled: true} = state) do
    with {:ok, ctrl1} <- read_register(state.devmem, @ctrl1),
         {:ok, irq_counts} <- candidate_counts(ctrl1, state.irq_path) do
      observe_status(state, ctrl1, irq_counts)
    else
      {:error, reason} ->
        %{
          finish(state, :read_error)
          | suspect: nil,
            last_ctrl1: nil,
            last_irq_counts: nil,
            mode: :error,
            last_error: reason
        }
    end
  end

  # 正常時は復旧判定に不要な /proc/interrupts の読み出しと解析を省く。
  defp candidate_counts(ctrl1, path) do
    case candidate_channels(ctrl1) do
      :normal -> {:ok, []}
      {:stuck_candidate, _} -> read_irq_counts(path)
    end
  end

  defp observe_status(state, ctrl1, irq_counts) do
    base = %{state | last_ctrl1: ctrl1, last_irq_counts: irq_counts, last_error: nil}

    case observe(state.suspect, ctrl1, irq_counts) do
      {:normal, nil} ->
        result = if (ctrl1 &&& @touch_detect_irq_enable) != 0, do: :cleared, else: :inactive
        %{finish(base, result) | suspect: nil, mode: :normal}

      {:suspected, signature} ->
        %{finish(base, :changed) | suspect: signature, mode: :suspected}

      {:kick, _, _} when state.attempts >= 48 or (state.attempts > 0 and not state.rapid) ->
        %{finish(base, :limit) | mode: :suspected}

      {:kick, channels, signature} ->
        kick(base, channels, signature)
    end
  end

  # 書き込み後の観測で停止の兆候が消えた回数。物理入力の成功とは区別する。
  defp finish(%{attempts: 0} = state, _reason), do: state

  defp finish(state, reason) do
    entry = Map.merge(state.last_kick, %{attempts: state.attempts, outcome: reason})
    error = append_kick(state.log_path, entry)

    %{
      state
      | attempts: 0,
        outcome: reason,
        last_kick: entry,
        last_error: error,
        cleared: if(reason == :cleared, do: state.cleared + 1, else: state.cleared)
    }
  end

  defp kick(state, channels, signature) do
    case write_register(state.devmem, @ctrl0_set, channels) do
      :ok ->
        entry =
          if state.attempts == 0 do
            Logger.warning(
              "TouchWatch: LRADC touch recovery requested (channels=#{hex(channels)})"
            )

            %{
              uptime_s: HelloKioskBrain.InputLag.uptime_s(),
              ctrl1: state.last_ctrl1,
              channels: channels,
              irq_counts: state.last_irq_counts
            }
          else
            state.last_kick
          end

        %{
          state
          | suspect: signature,
            kicks: state.kicks + 1,
            attempts: state.attempts + 1,
            last_kick: entry,
            outcome: :pending,
            mode: :kicked
        }

      {:error, reason} ->
        %{
          finish(state, :write_error)
          | suspect: nil,
            last_error: reason,
            outcome: :write_error,
            mode: :error
        }
    end
  end

  defp read_irq_counts(path) do
    case File.read(path) do
      {:ok, text} ->
        case parse_irq_counts(text) do
          {:ok, counts} -> {:ok, counts}
          :error -> {:error, :lradc_interrupts_unavailable}
        end

      {:error, reason} ->
        {:error, {:interrupts_read_failed, reason}}
    end
  end

  defp read_register(devmem, address) do
    case run_devmem(devmem, [hex(address)]) do
      {:ok, output} ->
        case String.trim(output) do
          "0x" <> digits ->
            case Integer.parse(digits, 16) do
              {value, ""} -> {:ok, value}
              _ -> {:error, :invalid_ctrl1_output}
            end

          _ ->
            {:error, :invalid_ctrl1_output}
        end

      {:error, reason} ->
        {:error, {:ctrl1_read_failed, reason}}
    end
  end

  defp write_register(devmem, address, value) do
    case run_devmem(devmem, [hex(address), hex(value)]) do
      {:ok, _output} -> :ok
      {:error, reason} -> {:error, {:ctrl0_write_failed, reason}}
    end
  end

  defp run_devmem(devmem, args) do
    case System.cmd(devmem, args, stderr_to_stdout: true) do
      {output, 0} -> {:ok, output}
      {output, status} -> {:error, {:exit_status, status, String.trim(output)}}
    end
  rescue
    error -> {:error, {:command_failed, Exception.message(error)}}
  end

  defp append_kick(path, entry) do
    with :ok <- File.mkdir_p(Path.dirname(path)),
         :ok <- rotate_log(path),
         :ok <- File.write(path, format_entry(entry), [:append]) do
      nil
    else
      {:error, reason} -> {:kick_log_write_failed, reason}
    end
  end

  defp rotate_log(path) do
    case File.stat(path) do
      {:ok, %{size: size}} when size >= @max_log_bytes -> File.rename(path, path <> ".previous")
      _ -> :ok
    end
  end

  defp format_entry(entry) do
    counts = Enum.map_join(entry.irq_counts, " ", fn {name, count} -> "#{name}=#{count}" end)

    "uptime_s=#{entry.uptime_s} kick ctrl1=#{hex(entry.ctrl1)} " <>
      "channels=#{hex(entry.channels)} attempts=#{entry.attempts} outcome=#{entry.outcome} irq=#{counts}\n"
  end

  defp parse_irq_line(line) do
    tokens = String.split(line)

    case Enum.find(@irq_names, &(&1 in tokens)) do
      nil ->
        nil

      name ->
        cpu_counts =
          tokens |> Enum.drop(1) |> Enum.take_while(&decimal?/1) |> Enum.map(&parse_decimal/1)

        if cpu_counts != [] and Enum.all?(cpu_counts, &is_integer/1) do
          {name, Enum.sum(cpu_counts)}
        else
          nil
        end
    end
  end

  defp parse_decimal(token) do
    case Integer.parse(token, 10) do
      {value, ""} -> value
      _ -> :error
    end
  end

  defp decimal?(token), do: is_integer(parse_decimal(token))

  defp resolve_devmem do
    Application.app_dir(:hello_kiosk_brain, ["priv", "bin", "devmem"])
  end

  defp hex(value), do: "0x" <> Integer.to_string(value, 16)
end

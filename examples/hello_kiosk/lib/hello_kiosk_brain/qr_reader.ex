defmodule HelloKioskBrain.QrReader do
  @moduledoc """
  対応する USBKey Module (6666:7777) 用の USB CDC-ACM QR リーダー。

  実行中の PW-SH6 kernel 用にビルドした module が firmware に含まれる場合だけ
  driver を読み込む。module がない場合や読み込みに失敗した場合も Kiosk は起動する。
  """
  use GenServer
  require Logger

  @usb_id {"6666", "7777"}
  @retry_ms 2_000
  @setup_ms 8_000
  @max_len 2_000
  @keep 20

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def subscribe(pid), do: subscribe(__MODULE__, pid)
  def subscribe(server, pid), do: GenServer.cast(server, {:subscribe, pid})

  def status(server \\ __MODULE__) do
    GenServer.call(server, :status, 1_000)
  catch
    _, _ -> %{driver: :down, connected: false, device: nil, history: []}
  end

  @impl true
  def init(opts) do
    hardware = Keyword.get(opts, :hardware, true)

    state = %{
      subscriber: nil,
      driver: if(hardware, do: :pending, else: :disabled),
      connected: false,
      device: nil,
      history: [],
      buffer: "",
      dropping: false,
      reader: nil,
      sys_class_tty: Keyword.get(opts, :sys_class_tty, "/sys/class/tty"),
      dev_root: Keyword.get(opts, :dev_root, "/dev"),
      hardware: hardware
    }

    if hardware, do: Process.send_after(self(), :setup, @setup_ms)
    {:ok, state}
  end

  @impl true
  def handle_call(:status, _from, state) do
    {:reply, Map.take(state, [:driver, :connected, :device, :history]), state}
  end

  @impl true
  def handle_cast({:subscribe, pid}, state) do
    send(pid, {:qr_status, state.connected})
    {:noreply, %{state | subscriber: pid}}
  end

  @impl true
  def handle_info(:setup, %{hardware: true} = state) do
    driver = load_driver()
    Logger.info("QrReader: driver #{inspect(driver)}")
    state = %{state | driver: driver}

    if driver in [:ok, :already], do: send(self(), :discover)
    {:noreply, state}
  end

  def handle_info(:discover, %{driver: driver, reader: nil} = state)
      when driver in [:ok, :already] do
    case discover_device(state.sys_class_tty, state.dev_root) do
      nil ->
        Process.send_after(self(), :discover, @retry_ms)
        {:noreply, state}

      device ->
        token = make_ref()
        parent = self()
        {pid, monitor} = spawn_monitor(fn -> reader_loop(parent, token, device) end)
        {:noreply, %{state | reader: %{pid: pid, monitor: monitor, token: token}}}
    end
  end

  def handle_info({:reader_connected, token, device}, state) do
    if current_reader?(state, token) do
      state = set_connection(state, true, device)
      {:noreply, state}
    else
      {:noreply, state}
    end
  end

  def handle_info({:reader_disconnected, token}, state) do
    if current_reader?(state, token) do
      {:noreply, set_connection(%{state | buffer: "", dropping: false}, false, nil)}
    else
      {:noreply, state}
    end
  end

  def handle_info({:reader_data, token, data}, state) do
    if current_reader?(state, token) do
      {lines, buffer, dropping} = parse_chunk(state.buffer, state.dropping, data)

      state =
        Enum.reduce(lines, %{state | buffer: buffer, dropping: dropping}, fn text, acc ->
          notify(acc, {:qr, text})
          %{acc | history: append_history(acc.history, System.os_time(:second), text)}
        end)

      {:noreply, %{state | buffer: buffer, dropping: dropping}}
    else
      {:noreply, state}
    end
  end

  def handle_info(
        {:DOWN, monitor, :process, _pid, reason},
        %{reader: %{monitor: monitor}} = state
      ) do
    Logger.debug("QrReader: reader stopped (#{inspect(reason)})")
    state = set_connection(%{state | reader: nil, buffer: "", dropping: false}, false, nil)
    Process.send_after(self(), :discover, @retry_ms)
    {:noreply, state}
  end

  def handle_info(_, state), do: {:noreply, state}

  @doc false
  def parse_chunk(buffer, dropping, chunk, max_len \\ @max_len)
      when is_binary(buffer) and is_boolean(dropping) and is_binary(chunk) and max_len > 0 do
    if dropping do
      case :binary.split(chunk, ["\r", "\n"]) do
        [_without_separator] -> {[], "", true}
        [_, rest] -> parse_buffer(rest, max_len)
      end
    else
      parse_buffer(buffer <> chunk, max_len)
    end
  end

  @doc false
  def clean_line(raw) when is_binary(raw) do
    raw
    |> replace_invalid_utf8()
    |> String.trim()
  end

  @doc false
  def append_history(history, timestamp, text) do
    Enum.take([{timestamp, text} | history], @keep)
  end

  @doc false
  def discover_device(sys_class_tty \\ "/sys/class/tty", dev_root \\ "/dev") do
    HelloKioskBrain.Sysfs.entries(sys_class_tty, "ttyACM")
    |> Enum.find_value(fn tty ->
      device_path = Path.join([sys_class_tty, tty, "device"])

      if usb_id(device_path) == @usb_id do
        Path.join(dev_root, tty)
      end
    end)
  end

  defp parse_buffer(data, max_len) do
    parts = :binary.split(data, ["\r", "\n"], [:global])

    case parts do
      [rest] when byte_size(rest) <= max_len ->
        {[], rest, false}

      [_oversized_partial] ->
        {[], "", true}

      _ ->
        {complete, [rest]} = Enum.split(parts, -1)

        lines =
          for raw <- complete,
              byte_size(raw) <= max_len,
              text = clean_line(raw),
              text != "",
              do: text

        if byte_size(rest) <= max_len, do: {lines, rest, false}, else: {lines, "", true}
    end
  end

  defp replace_invalid_utf8(value) do
    if String.valid?(value) do
      value
    else
      for <<byte <- value>>, into: "", do: if(byte < 0x80, do: <<byte>>, else: "?")
    end
  end

  defp usb_id(path) do
    path
    |> resolved_path()
    |> ancestors()
    |> Enum.find_value(fn dir ->
      with {:ok, vendor} <- File.read(Path.join(dir, "idVendor")),
           {:ok, product} <- File.read(Path.join(dir, "idProduct")) do
        {String.trim(vendor), String.trim(product)}
      else
        _ -> nil
      end
    end)
  end

  defp resolved_path(path) do
    case File.read_link(path) do
      {:ok, target} -> Path.expand(target, Path.dirname(path))
      _ -> path
    end
  end

  defp ancestors(path), do: ancestors(Path.expand(path), [])

  defp ancestors(path, acc) do
    parent = Path.dirname(path)
    acc = [path | acc]
    if parent == path, do: Enum.reverse(acc), else: ancestors(parent, acc)
  end

  defp load_driver do
    cond do
      driver_loaded?() ->
        :already

      true ->
        priv = to_string(:code.priv_dir(:hello_kiosk_brain))
        module = Path.join([priv, "kmod", "cdc-acm.ko"])
        loader = Path.join([priv, "bin", "ldmod"])

        cond do
          not File.regular?(module) ->
            {:skip, :module_not_in_firmware}

          not File.regular?(loader) ->
            {:skip, :loader_not_in_firmware}

          true ->
            case System.cmd(loader, [module], stderr_to_stdout: true) do
              {_, 0} ->
                :ok

              {output, code} ->
                if driver_loaded?(), do: :already, else: {:error, {code, String.trim(output)}}
            end
        end
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp driver_loaded? do
    File.dir?("/sys/module/cdc_acm") or
      case File.read("/proc/modules") do
        {:ok, modules} -> String.contains?(modules, "cdc_acm")
        _ -> false
      end
  end

  defp reader_loop(parent, token, device) do
    case :file.open(String.to_charlist(device), [:read, :raw, :binary]) do
      {:ok, fd} ->
        send(parent, {:reader_connected, token, device})

        try do
          read_loop(fd, parent, token)
        after
          :file.close(fd)
        end

        send(parent, {:reader_disconnected, token})

      {:error, _reason} ->
        send(parent, {:reader_disconnected, token})
    end
  end

  defp read_loop(fd, parent, token) do
    case :file.read(fd, 1) do
      {:ok, data} ->
        send(parent, {:reader_data, token, data})
        read_loop(fd, parent, token)

      _ ->
        :ok
    end
  end

  defp current_reader?(%{reader: %{token: token}}, token), do: true
  defp current_reader?(_, _), do: false

  defp set_connection(state, connected, device) do
    if state.connected != connected do
      notify(state, {:qr_status, connected})
    end

    %{state | connected: connected, device: device}
  end

  defp notify(%{subscriber: pid}, message) when is_pid(pid), do: send(pid, message)
  defp notify(_, _), do: :ok
end

defmodule HelloKioskBrain.Input do
  @moduledoc """
  evdev reader for SHARP Brain PW-SH6.

  - touch : mxs-lradc-ts, ABS_X/ABS_Y in 0..4095, BTN_TOUCH
  - keys  : brain-kbd-gpio, EV_KEY
  - posture: brain-lid EV_SW, when the DTB exposes lid and tablet switches

  Reads raw struct input_event (16 bytes on 32-bit ARM: 8-byte time + type16 +
  code16 + value32, little-endian) and forwards decoded events to a subscriber
  pid as messages:

    {:touch, x, y}                # mapped to screen pixels (854x480), on release/press
    {:pen, :down | :move | :up, x, y}  # 触れている間の座標(手書き用。サンプルごと = EV_SYN ごと)
    {:key, code, :down|:up|:repeat}  # :repeat = evdev autorepeat (val=2), 通常は無視
    {:posture, :open | :closed | :tablet | :unknown}  # 本体の状態が変わったとき
  """
  use GenServer
  import Bitwise, only: [band: 2]

  @touch_name "mxs-lradc-ts"
  @key_name "brain-kbd-gpio"
  alias HelloKioskBrain.TouchCal

  # evdev constants
  @ev_key 0x01
  @ev_abs 0x03
  @abs_x 0x00
  @abs_y 0x01
  @btn_touch 0x14A

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    sub = Keyword.get(opts, :subscriber)
    parent = self()
    # NOTE: a :raw fd can only be read by its controlling (opening) process.
    # So each reader process opens ITS OWN fd — never share/pass a raw fd
    # (doing so crashes with :not_on_controlling_process).
    fixed_readers =
      if Keyword.get(opts, :hardware, true) do
        touch = spawn_link(fn -> open_named_loop(@touch_name, parent, :touch) end)
        key = spawn_link(fn -> open_named_loop(@key_name, parent, :key) end)
        send(self(), :discover_switches)
        Process.send_after(self(), :startup_input_timeout, 2_000)
        [touch, key]
      else
        []
      end

    configured = Application.get_env(:hello_kiosk_brain, :switch_devices, [])

    {:ok,
     %{
       sub: sub,
       cal: TouchCal.load(),
       raw: nil,
       samples: [],
       startup_pending: true,
       x: 0,
       y: 0,
       down: false,
       switches: %{},
       posture: :unknown,
       switch_present: false,
       configured: Enum.map(configured, &to_string/1),
       switch_readers: %{},
       resync: nil,
       resync_count: 0,
       fixed_readers: fixed_readers,
       sources: %{},
       pressed_keys: MapSet.new()
     }}
  end

  @doc "本体の状態。蓋センサーがない環境では :open、状態取得前は :unknown を返す。"
  def posture do
    GenServer.call(__MODULE__, :posture)
  catch
    :exit, _ -> :unknown
  end

  @doc "現在のタッチ座標の換算範囲を生の ADC 値で返す。"
  def cal, do: GenServer.call(__MODULE__, :cal)

  @doc "タッチ座標の既定の換算範囲を返す。"
  def default_cal, do: TouchCal.default()

  @doc "校正中は通常のペン入力に代えて、指を離した時に各軸の中央値を返す。"
  def raw_mode(ref), do: GenServer.cast(__MODULE__, {:raw_mode, self(), ref})

  @doc "換算範囲を実行中だけ変更する。:default で既定値に戻す。"
  def set_cal(:default), do: set_cal(default_cal())

  def set_cal({x0, x1, y0, y1} = cal)
      when is_integer(x0) and is_integer(x1) and is_integer(y0) and is_integer(y1) and
             x0 >= 0 and y0 >= 0 and x1 <= 4095 and y1 <= 4095 and x1 - x0 >= 1000 and
             y1 - y0 >= 1000 do
    GenServer.call(__MODULE__, {:set_cal, cal})
  end

  def set_cal(_), do: {:error, :invalid_calibration}

  @impl true
  def handle_call(:posture, _from, state), do: {:reply, state.posture, state}

  def handle_call(:posture_status, _from, state),
    do: {:reply, %{mode: state.posture, resync_count: state.resync_count}, state}

  def handle_call(:cal, _from, state), do: {:reply, Map.get(state, :cal, default_cal()), state}
  def handle_call({:set_cal, cal}, _from, state), do: {:reply, :ok, Map.put(state, :cal, cal)}

  def subscribe_timed(server, pid), do: GenServer.cast(server, {:subscribe_timed, pid})

  def subscribe(pid), do: subscribe(__MODULE__, pid)
  def subscribe(server, pid), do: GenServer.cast(server, {:subscribe, pid})

  @impl true
  def handle_cast({mode, pid}, state) when mode in [:subscribe, :subscribe_timed] do
    for {code, fallback} <- [{0, {:lid, :unknown}}, {1, {:tablet, :unknown}}] do
      send(pid, {:display_switch, Map.get(state.switches, code, fallback)})
    end

    send(pid, {:posture, state.posture})
    unless state.startup_pending, do: send(pid, :startup_input_ready)
    state = if state.sub == pid, do: state, else: reset_raw(state, nil)
    {:noreply, Map.put(%{state | sub: pid}, :timed, mode == :subscribe_timed)}
  end

  def handle_cast({:raw_mode, pid, ref}, %{sub: pid} = state),
    do: {:noreply, reset_raw(state, ref)}

  def handle_cast({:raw_mode, _, _}, state), do: {:noreply, state}

  defp reset_raw(state, ref),
    do: Map.merge(state, %{raw: ref, down: false, pen: false, samples: []})

  @impl true
  # 触れている間は、サンプルの区切り(EV_SYN)ごとに座標を {:pen, ...} で送る(手書きメモ用)。
  # state の :pen は後から足した項目なので Map.get/put で扱う(ホットロードでも落ちない)
  def handle_info({:timed_event, us, event}, state) do
    {:noreply, next} = handle_info(event, Map.put(state, :event_us, us))
    {:noreply, Map.delete(next, :event_us)}
  end

  def handle_info(:startup_input_timeout, state) do
    state = state |> finish_startup() |> update_posture()
    {:noreply, state}
  end

  # Drop rather than replay input received before initial sensor discovery.
  def handle_info({:ev, _, _, _, _}, %{startup_pending: true} = state),
    do: {:noreply, state}

  def handle_info({:ev, :touch, 0, 0, _}, %{down: true, raw: ref} = s) when is_reference(ref) do
    samples = if length(s.samples) < 400, do: [{s.x, s.y} | s.samples], else: s.samples
    {:noreply, %{s | samples: samples}}
  end

  def handle_info({:ev, :touch, 0, 0, _}, %{down: true} = state) do
    {px, py} = screen_xy(state)
    phase = if Map.get(state, :pen, false), do: :move, else: :down
    notify(state, {:pen, phase, px, py})
    {:noreply, Map.put(state, :pen, true)}
  end

  def handle_info({:ev, :touch, type, code, value}, state) when type != 5 do
    state =
      cond do
        type == @ev_abs and code == @abs_x -> %{state | x: value}
        type == @ev_abs and code == @abs_y -> %{state | y: value}
        type == @ev_key and code == @btn_touch -> touch_btn(state, value)
        true -> state
      end

    {:noreply, state}
  end

  def handle_info({:ev, :key, @ev_key, code, value}, state) do
    # evdev key value: 0=離す, 1=押下, 2=オートリピート。
    # オートリピートを :down にすると「1回の押下」で複数発火する(バックライトトグル等が
    # チラつく)。初回押下だけ :down、リピートは :repeat(購読側で無視)に分ける。
    if state.posture != :open and value != 0 do
      {:noreply, state}
    else
      {pressed, dir} = key_transition(state.pressed_keys, code, value)
      if dir, do: notify(state, {:key, code, dir})
      {:noreply, %{state | pressed_keys: pressed}}
    end
  end

  # 復帰直後はセンサーが変化するため、同じ値を間隔を空けて確認する。
  def handle_info(:verify_posture, state) do
    ref = make_ref()
    parent = self()

    for {path, pid} <- state.switch_readers do
      Task.start(fn ->
        with {:ok, values} when length(values) == 2 <- snapshot(path),
             :ok <- Process.sleep(300),
             {:ok, ^values} <- snapshot(path) do
          send(parent, {:verified_switch, ref, path, pid, values})
        end
      end)
    end

    {:noreply, %{state | resync: ref}}
  end

  def handle_info({:verified_switch, ref, path, pid, values}, state) do
    if is_reference(ref) and ref == state.resync and state.switch_readers[path] == pid do
      sources = replace_source(state.sources, pid, values)

      if sources == state.sources do
        {:noreply, state}
      else
        {:noreply, update_sources(%{state | resync_count: state.resync_count + 1}, sources)}
      end
    else
      {:noreply, state}
    end
  end

  def handle_info({:switch_snapshot, pid, values}, state) do
    if pid in state.fixed_readers or pid in Map.values(state.switch_readers) do
      {:noreply, update_sources(state, replace_source(state.sources, pid, values))}
    else
      {:noreply, state}
    end
  end

  def handle_info({:switch_reset, pid}, state) do
    {:noreply, forget_source(state, pid)}
  end

  def handle_info(:discover_switches, state) do
    reserved = Enum.map([@touch_name, @key_name], &find_named_device/1)
    paths = (state.configured ++ discover_switch_devices()) |> Enum.uniq()
    paths = Enum.reject(paths, &(&1 in reserved))

    readers =
      Enum.reduce(paths, state.switch_readers, fn path, readers ->
        if Map.has_key?(readers, path) do
          readers
        else
          parent = self()
          pid = spawn_link(fn -> open_and_loop(String.to_charlist(path), parent, :switch) end)
          Map.put(readers, path, pid)
        end
      end)

    # Retire auto readers when the path no longer advertises a relevant switch.
    {keep, remove} = Enum.split_with(readers, fn {path, _} -> path in paths end)

    for {_, pid} <- remove do
      Process.unlink(pid)
      Process.exit(pid, :kill)
    end

    Process.send_after(self(), :discover_switches, 5_000)
    state = Enum.reduce(remove, state, fn {_, pid}, acc -> forget_source(acc, pid) end)
    state = %{state | switch_readers: Map.new(keep), switch_present: paths != []}
    {:noreply, update_posture(state)}
  end

  def handle_info({:reader_disconnected, :touch}, state) do
    notify(state, :touch_disconnected)
    {:noreply, state |> Map.put(:down, false) |> Map.put(:pen, false)}
  end

  def handle_info({:reader_disconnected, :key}, state),
    do: {:noreply, %{state | pressed_keys: MapSet.new()}}

  def handle_info({:reader_disconnected, _}, state), do: {:noreply, state}
  def handle_info({:ev, _, _, _, _}, state), do: {:noreply, state}

  @doc false
  def key_transition(pressed, code, value) do
    held = MapSet.member?(pressed, code)

    case {value, held} do
      {1, false} -> {MapSet.put(pressed, code), :down}
      {0, true} -> {MapSet.delete(pressed, code), :up}
      {2, true} -> {pressed, :repeat}
      _ -> {pressed, nil}
    end
  end

  @doc false
  def replace_source(sources, pid, values) do
    sources = Map.reject(sources, fn {{source, _}, _} -> source == pid end)

    Enum.reduce(values, sources, fn {code, value}, acc ->
      if HelloKioskBrain.Standby.switch(code, value),
        do: Map.put(acc, {pid, code}, value),
        else: acc
    end)
  end

  defp forget_source(state, pid) do
    sources = Map.reject(state.sources, fn {{source, _}, _} -> source == pid end)
    update_sources(state, sources)
  end

  @doc false
  def aggregate_switches(sources) do
    Enum.reduce([0, 1], %{}, fn code, acc ->
      values = for {{_, c}, value} <- sources, c == code, do: value

      if values == [],
        do: acc,
        else: Map.put(acc, code, HelloKioskBrain.Standby.switch(code, Enum.max(values)))
    end)
  end

  @doc false
  def lost_switch_events(previous, current) do
    for {code, event} <- [{0, {:lid, :unknown}}, {1, {:tablet, :unknown}}],
        Map.has_key?(previous, code) and not Map.has_key?(current, code),
        do: event
  end

  defp update_sources(state, sources) do
    switches = aggregate_switches(sources)

    for {code, event} <- switches, Map.get(state.switches, code) != event do
      notify(state, {:display_switch, event})
    end

    # Sensor loss is not evidence that the lid opened. Keep the UI recoverable
    # through explicit activity, but do not synthesize a physical opening.
    for event <- lost_switch_events(state.switches, switches) do
      notify(state, {:display_switch, event})
    end

    state = %{state | sources: sources, switches: switches, resync: nil}

    state =
      if startup_ready?(switches),
        do: finish_startup(state),
        else: state

    state = update_posture(state)

    if Map.get(switches, 0) == {:lid, :closed} and
         (state.down or Map.get(state, :pen, false)) do
      notify(state, :touch_disconnected)
      state |> Map.put(:down, false) |> Map.put(:pen, false)
    else
      state
    end
  end

  defp update_posture(state) do
    posture =
      posture_from_switches(
        Map.get(state, :switches, %{}),
        Map.get(state, :switch_present, false)
      )

    if posture != state.posture, do: notify(state, {:posture, posture})
    %{state | posture: posture}
  end

  @doc false
  def posture_from_switches(switches, switch_present) do
    cond do
      not switch_present ->
        :open

      Map.get(switches, 0) == {:lid, :closed} ->
        :closed

      Map.get(switches, 1) == {:tablet, true} ->
        :tablet

      Map.get(switches, 0) == {:lid, :open} and
          Map.get(switches, 1) == {:tablet, false} ->
        :open

      true ->
        :unknown
    end
  end

  defp finish_startup(%{startup_pending: true} = state) do
    notify(state, :startup_input_ready)
    %{state | startup_pending: false}
  end

  defp finish_startup(state), do: state

  @doc false
  def startup_ready?(switches),
    do: Map.has_key?(switches, 0) and Map.has_key?(switches, 1)

  @doc false
  def find_named_device(name, root \\ "/sys/class/input", dev_root \\ "/dev/input") do
    Path.wildcard(Path.join(root, "event*/device/name"))
    |> Enum.find_value(fn path ->
      case File.read(path) do
        {:ok, value} ->
          if String.trim(value) == name do
            event = path |> Path.dirname() |> Path.dirname() |> Path.basename()
            Path.join(dev_root, event)
          end

        _ ->
          nil
      end
    end)
  end

  @doc false
  def discover_switch_devices(root \\ "/sys/class/input", dev_root \\ "/dev/input") do
    Path.wildcard(Path.join(root, "event*/device/capabilities/sw"))
    |> Enum.filter(fn path ->
      case File.read(path) do
        {:ok, bits} -> switch_capable?(bits)
        _ -> false
      end
    end)
    |> Enum.map(fn path ->
      event = path |> Path.dirname() |> Path.dirname() |> Path.dirname() |> Path.basename()
      Path.join(dev_root, event)
    end)
  end

  @doc false
  def switch_capable?(bits) do
    # sysfs prints bitmap words in hexadecimal, least significant word last.
    case bits |> String.split() |> List.last() do
      nil ->
        false

      word ->
        case Integer.parse(word, 16) do
          {value, ""} -> band(value, 3) != 0
          _ -> false
        end
    end
  end

  defp touch_btn(state, 1) do
    if Map.get(state.switches, 0) == {:lid, :closed},
      do: state,
      else: %{state | down: true, samples: []}
  end

  defp touch_btn(%{down: true, raw: ref} = s, 0) when is_reference(ref) do
    n = length(s.samples)

    if n >= 3 do
      {xs, ys} = Enum.unzip(s.samples)
      median = fn values -> Enum.at(Enum.sort(values), div(n, 2)) end
      notify(s, {:touch_raw, ref, median.(xs), median.(ys)})
    end

    reset_raw(s, ref)
  end

  defp touch_btn(%{down: true} = state, 0) do
    # release: emit the last coordinate, calibrated to screen pixels
    {px, py} = screen_xy(state)
    if Map.get(state, :pen, false), do: notify(state, {:pen, :up, px, py})
    notify(state, {:touch, px, py})
    %{state | down: false} |> Map.put(:pen, false)
  end

  defp touch_btn(state, _), do: state

  defp screen_xy(state), do: TouchCal.to_screen(state.cal, state.x, state.y)

  defp notify(%{sub: pid, timed: true, event_us: us}, msg)
       when is_pid(pid) and
              (elem(msg, 0) == :touch or (elem(msg, 0) == :key and elem(msg, 2) == :down)) do
    send(pid, {:timed_input, us, msg})
  end

  defp notify(%{sub: pid}, msg) when is_pid(pid), do: send(pid, msg)
  defp notify(_, _), do: :ok

  # --- raw readers (each in its own linked process) ---

  defp open_and_loop(dev, parent, tag) do
    read_device(dev, parent, tag)
    Process.sleep(1_000)
    open_and_loop(dev, parent, tag)
  end

  defp open_named_loop(name, parent, tag) do
    if dev = find_named_device(name), do: read_device(String.to_charlist(dev), parent, tag)
    Process.sleep(1_000)
    open_named_loop(name, parent, tag)
  end

  defp read_device(dev, parent, tag) do
    case :file.open(dev, [:read, :raw, :binary]) do
      {:ok, fd} ->
        try do
          if sync_switches(dev, parent, tag) == :ok do
            read_loop(fd, parent, tag, dev, false)
          end
        after
          :file.close(fd)
        end

        send(parent, {:reader_disconnected, tag})
        send(parent, {:switch_reset, self()})

      _ ->
        :ok
    end
  end

  # Query after opening the event stream, so subsequent changes are queued.
  # Dedicated switch readers must retry a failed snapshot even if no further
  # input arrives. Keyboard/touch readers remain usable without the helper.
  defp sync_switches(dev, parent, tag) do
    case snapshot(List.to_string(dev)) do
      {:ok, values} ->
        send(parent, {:switch_snapshot, self(), values})
        :ok

      :error ->
        switch_sync_failed(parent, tag)
    end
  end

  defp snapshot(path) do
    helper = Application.app_dir(:hello_kiosk_brain, "priv/bin/input_switches")

    case System.cmd(helper, [path], stderr_to_stdout: true) do
      {output, 0} -> parse_switch_snapshot(output)
      _ -> :error
    end
  rescue
    _ in ErlangError -> :error
  end

  defp switch_sync_failed(parent, tag) do
    send(parent, {:switch_reset, self()})
    if tag == :switch, do: :error, else: :ok
  end

  @doc false
  def parse_switch_snapshot(output) do
    output
    |> String.split("\n", trim: true)
    |> Enum.reduce_while({:ok, []}, fn line, {:ok, values} ->
      case String.split(line) do
        [code, value] when code in ["0", "1"] and value in ["0", "1"] ->
          code = String.to_integer(code)

          if List.keymember?(values, code, 0) do
            {:halt, :error}
          else
            {:cont, {:ok, [{code, String.to_integer(value)} | values]}}
          end

        _ ->
          {:halt, :error}
      end
    end)
  end

  defp read_loop(fd, parent, tag, dev, dropped) do
    case :file.read(fd, 16) do
      {:ok,
       <<sec::little-32, usec::little-32, type::little-16, code::little-16,
         value::little-signed-32>>} ->
        cond do
          type == 0 and code == 3 ->
            send(parent, {:reader_disconnected, tag})
            read_loop(fd, parent, tag, dev, true)

          dropped and type == 0 and code == 0 ->
            if sync_switches(dev, parent, tag) == :ok do
              read_loop(fd, parent, tag, dev, false)
            end

          dropped ->
            read_loop(fd, parent, tag, dev, true)

          type == 5 ->
            # A queued switch value may predate the initial snapshot. Use it
            # only as a notification to query the current state again.
            if sync_switches(dev, parent, tag) == :ok do
              read_loop(fd, parent, tag, dev, false)
            end

          true ->
            event = {:ev, tag, type, code, value}

            if type == @ev_key and
                 ((tag == :touch and code == @btn_touch and value == 0) or
                    (tag == :key and value == 1)) do
              send(parent, {:timed_event, sec * 1_000_000 + usec, event})
            else
              send(parent, event)
            end

            read_loop(fd, parent, tag, dev, false)
        end

      _ ->
        :ok
    end
  end
end

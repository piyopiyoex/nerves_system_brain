defmodule HelloKioskBrain.Input do
  @moduledoc """
  evdev reader for SHARP Brain PW-SH6.

  - touch : /dev/input/event1 (mxs-lradc-ts), ABS_X/ABS_Y in 0..4095, BTN_TOUCH
  - keys  : /dev/input/event0 (brain-kbd-gpio), EV_KEY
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

  @touch_dev ~c"/dev/input/event1"
  @key_dev ~c"/dev/input/event0"
  @scr_w 854
  @scr_h 480

  # Touch calibration (measured on device 2026-09-04): the panel does not span
  # the full 0..4095 ADC range. Empirically x ~195..3897, y ~331..3849.
  @cal_x_min 195
  @cal_x_max 3897
  @cal_y_min 331
  @cal_y_max 3849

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
    touch = spawn_link(fn -> open_and_loop(@touch_dev, parent, :touch) end)
    key = spawn_link(fn -> open_and_loop(@key_dev, parent, :key) end)
    configured = Application.get_env(:hello_kiosk_brain, :switch_devices, [])
    send(self(), :discover_switches)

    {:ok,
     %{
       sub: sub,
       x: 0,
       y: 0,
       down: false,
       switches: %{},
       posture: :unknown,
       switch_present: false,
       configured: Enum.map(configured, &to_string/1),
       switch_readers: %{},
       fixed_readers: [touch, key],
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

  @impl true
  def handle_call(:posture, _from, state), do: {:reply, state.posture, state}

  def subscribe(pid), do: GenServer.cast(__MODULE__, {:subscribe, pid})

  @impl true
  def handle_cast({:subscribe, pid}, state) do
    for event <- Map.values(state.switches), do: send(pid, {:display_switch, event})
    send(pid, {:posture, state.posture})
    {:noreply, %{state | sub: pid}}
  end

  @impl true
  # 触れている間は、サンプルの区切り(EV_SYN)ごとに座標を {:pen, ...} で送る(手書きメモ用)。
  # state の :pen は後から足した項目なので Map.get/put で扱う(ホットロードでも落ちない)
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

  def handle_info({:switch, pid, code, value}, state) do
    if pid in state.fixed_readers or pid in Map.values(state.switch_readers) do
      case HelloKioskBrain.Standby.switch(code, value) do
        nil -> {:noreply, state}
        _ -> {:noreply, update_sources(state, Map.put(state.sources, {pid, code}, value))}
      end
    else
      {:noreply, state}
    end
  end

  def handle_info({:switch_reset, pid}, state) do
    {:noreply, forget_source(state, pid)}
  end

  def handle_info(:discover_switches, state) do
    reserved = Enum.map([@touch_dev, @key_dev], &List.to_string/1)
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

  defp update_sources(state, sources) do
    switches = aggregate_switches(sources)

    for {code, event} <- switches, Map.get(state.switches, code) != event do
      notify(state, {:display_switch, event})
    end

    # No remaining source: release the stale policy rather than trapping the UI.
    for {code, _} <- state.switches, not Map.has_key?(switches, code) do
      notify(state, {:display_switch, HelloKioskBrain.Standby.switch(code, 0)})
    end

    state = %{state | sources: sources, switches: switches}
    update_posture(state)
  end

  defp update_posture(state) do
    posture =
      cond do
        not state.switch_present -> :open
        Map.get(state.switches, 0) == {:lid, :closed} -> :closed
        Map.get(state.switches, 1) == {:tablet, true} -> :tablet
        Map.get(state.switches, 0) == {:lid, :open} and
            Map.get(state.switches, 1) == {:tablet, false} ->
          :open

        true ->
          :unknown
      end

    if posture != state.posture, do: notify(state, {:posture, posture})
    %{state | posture: posture}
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

  defp touch_btn(state, 1), do: %{state | down: true}

  defp touch_btn(%{down: true} = state, 0) do
    # release: emit the last coordinate, calibrated to screen pixels
    {px, py} = screen_xy(state)
    if Map.get(state, :pen, false), do: notify(state, {:pen, :up, px, py})
    notify(state, {:touch, px, py})
    %{state | down: false} |> Map.put(:pen, false)
  end

  defp touch_btn(state, _), do: state

  defp screen_xy(state) do
    px = map_axis(state.x, @cal_x_min, @cal_x_max, @scr_w - 1)
    # Y is inverted vs the screen (touching the top switched the bottom tabs).
    py = @scr_h - 1 - map_axis(state.y, @cal_y_min, @cal_y_max, @scr_h - 1)
    {px, py}
  end

  # Map a raw ADC value in [lo, hi] to [0, out], clamped.
  defp map_axis(raw, lo, hi, out) do
    v = div((raw - lo) * out, hi - lo)
    v |> max(0) |> min(out)
  end

  defp notify(%{sub: pid}, msg) when is_pid(pid), do: send(pid, msg)
  defp notify(_, _), do: :ok

  # --- raw readers (each in its own linked process) ---

  defp open_and_loop(dev, parent, tag) do
    case :file.open(dev, [:read, :raw, :binary]) do
      {:ok, fd} ->
        try do
          sync_switches(dev, parent, tag)
          read_loop(fd, parent, tag, dev, false)
        after
          :file.close(fd)
        end

        send(parent, {:reader_disconnected, tag})
        send(parent, {:switch_reset, self()})

      _ ->
        :ok
    end

    Process.sleep(1_000)
    open_and_loop(dev, parent, tag)
  end

  # Query after opening the event stream, so subsequent changes are queued.
  defp sync_switches(dev, parent, _tag) do
    helper = Application.app_dir(:hello_kiosk_brain, "priv/bin/input_switches")

    if File.exists?(helper) do
      case System.cmd(helper, [List.to_string(dev)], stderr_to_stdout: true) do
        {output, 0} ->
          for line <- String.split(output, "\n", trim: true) do
            case String.split(line) do
              [code, value] when code in ["0", "1"] and value in ["0", "1"] ->
                send(parent, {:switch, self(), String.to_integer(code), String.to_integer(value)})

              _ ->
                :ok
            end
          end

        _ ->
          :ok
      end
    end
  rescue
    _ in ErlangError -> :ok
  end

  defp read_loop(fd, parent, tag, dev, dropped) do
    case :file.read(fd, 16) do
      {:ok,
       <<_sec::little-32, _usec::little-32, type::little-16, code::little-16,
         value::little-signed-32>>} ->
        cond do
          type == 0 and code == 3 ->
            send(parent, {:reader_disconnected, tag})
            read_loop(fd, parent, tag, dev, true)

          dropped and type == 0 and code == 0 ->
            sync_switches(dev, parent, tag)
            read_loop(fd, parent, tag, dev, false)

          dropped ->
            read_loop(fd, parent, tag, dev, true)

          type == 5 ->
            send(parent, {:switch, self(), code, value})
            read_loop(fd, parent, tag, dev, false)

          true ->
            send(parent, {:ev, tag, type, code, value})
            read_loop(fd, parent, tag, dev, false)
        end

      _ ->
        :ok
    end
  end
end

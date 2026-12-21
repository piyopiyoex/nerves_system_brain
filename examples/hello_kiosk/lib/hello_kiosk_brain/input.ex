defmodule HelloKioskBrain.Input do
  @moduledoc """
  evdev reader for SHARP Brain PW-SH6.

  - touch : /dev/input/event1 (mxs-lradc-ts), ABS_X/ABS_Y in 0..4095, BTN_TOUCH
  - keys  : brain-kbd-gpio, EV_KEY
  - lid   : brain-lid, EV_SW, when the DTB exposes lid and tablet switches

  Reads raw struct input_event (16 bytes on 32-bit ARM: 8-byte time + type16 +
  code16 + value32, little-endian) and forwards decoded events to a subscriber
  pid as messages:

    {:touch, x, y}                # mapped to screen pixels (854x480), on release/press
    {:pen, :down | :move | :up, x, y}  # 触れている間の座標(手書き用。サンプルごと = EV_SYN ごと)
    {:key, code, :down|:up|:repeat}  # :repeat = evdev autorepeat (val=2), 通常は無視
    {:posture, :open | :closed | :tablet | :unknown}  # 本体の状態が変わったとき
  """
  use GenServer

  @touch_dev ~c"/dev/input/event1"
  @key_dev ~c"/dev/input/event0"
  @devices "/proc/bus/input/devices"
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
  @ev_sw 0x05
  @sw_lid 0x00
  @sw_tablet_mode 0x01

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    sub = Keyword.get(opts, :subscriber)
    parent = self()
    # NOTE: a :raw fd can only be read by its controlling (opening) process.
    # So each reader process opens ITS OWN fd — never share/pass a raw fd
    # (doing so crashes with :not_on_controlling_process).
    devices = device_map()
    touch = Map.get(devices, "mxs-lradc-ts", @touch_dev)
    key = Map.get(devices, "brain-kbd-gpio", @key_dev)
    spawn_link(fn -> open_and_loop(touch, parent, :touch) end)
    spawn_link(fn -> open_and_loop(key, parent, :key) end)

    lid = Map.get(devices, "brain-lid")
    if lid, do: spawn_link(fn -> open_and_loop(lid, parent, :lid) end)

    switches = if lid, do: %{lid: nil, tablet: nil}, else: %{lid: 0, tablet: 0}
    posture = if lid, do: :unknown, else: :open

    {:ok, %{sub: sub, x: 0, y: 0, down: false, switches: switches, posture: posture}}
  end

  @doc "本体の状態。蓋センサーがない環境では :open、状態取得前は :unknown を返す。"
  def posture do
    GenServer.call(__MODULE__, :posture)
  catch
    :exit, _ -> :unknown
  end

  @impl true
  def handle_call(:posture, _from, state), do: {:reply, state.posture, state}

  defp device_map do
    case File.read(@devices) do
      {:ok, contents} ->
        contents
        |> String.split(~r/\n\s*\n/, trim: true)
        |> Enum.flat_map(fn block ->
          name = Regex.run(~r/^N: Name="([^"]*)"/m, block, capture: :all_but_first)
          event = Regex.run(~r/^H: Handlers=.*\b(event\d+)/m, block, capture: :all_but_first)

          case {name, event} do
            {[device_name], [event_name]} ->
              [{device_name, String.to_charlist("/dev/input/" <> event_name)}]

            _ ->
              []
          end
        end)
        |> Map.new()

      _ ->
        %{}
    end
  end

  def subscribe(pid), do: GenServer.cast(__MODULE__, {:subscribe, pid})

  @impl true
  def handle_cast({:subscribe, pid}, state) do
    state = %{state | sub: pid}
    notify(state, {:posture, state.posture})
    {:noreply, state}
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

  def handle_info({:ev, :touch, type, code, value}, state) do
    state =
      cond do
        type == @ev_abs and code == @abs_x -> %{state | x: value}
        type == @ev_abs and code == @abs_y -> %{state | y: value}
        type == @ev_key and code == @btn_touch -> touch_btn(state, value)
        true -> state
      end

    {:noreply, state}
  end

  def handle_info({:ev, :lid, @ev_sw, code, value}, state)
      when code in [@sw_lid, @sw_tablet_mode] do
    switch = if code == @sw_lid, do: :lid, else: :tablet
    switches = Map.put(state.switches, switch, value)
    {:noreply, %{state | switches: switches}}
  end

  def handle_info({:switch_snapshot, switches}, state) do
    switches = Map.merge(state.switches, switches)
    {:noreply, update_posture(%{state | switches: switches})}
  end

  def handle_info({:ev, :lid, 0, 0, _value}, state) do
    {:noreply, update_posture(state)}
  end

  def handle_info({:reader_disconnected, :lid}, state) do
    switches = %{lid: nil, tablet: nil}
    {:noreply, update_posture(%{state | switches: switches})}
  end

  def handle_info({:ev, :key, @ev_key, _code, value}, %{posture: posture} = state)
      when posture != :open and value != 0 do
    {:noreply, state}
  end

  def handle_info({:ev, :key, @ev_key, code, value}, state) do
    # evdev key value: 0=離す, 1=押下, 2=オートリピート。
    # オートリピートを :down にすると「1回の押下」で複数発火する(バックライトトグル等が
    # チラつく)。初回押下だけ :down、リピートは :repeat(購読側で無視)に分ける。
    dir =
      case value do
        0 -> :up
        1 -> :down
        _ -> :repeat
      end

    notify(state, {:key, code, dir})
    {:noreply, state}
  end

  def handle_info({:ev, _, _, _, _}, state), do: {:noreply, state}

  defp touch_btn(state, 1), do: %{state | down: true}

  defp touch_btn(state, 0) do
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

  defp update_posture(state) do
    posture =
      cond do
        state.switches.lid == 1 -> :closed
        state.switches.tablet == 1 -> :tablet
        state.switches.lid == 0 and state.switches.tablet == 0 -> :open
        true -> :unknown
      end

    if posture != state.posture, do: notify(state, {:posture, posture})
    %{state | posture: posture}
  end

  # --- raw readers (each in its own linked process) ---

  defp open_and_loop(dev, parent, tag) do
    case :file.open(dev, [:read, :raw, :binary]) do
      {:ok, fd} ->
        try do
          if tag == :lid, do: sync_switches(dev, parent)
          read_loop(fd, parent, tag)
        after
          :file.close(fd)
        end

        if tag == :lid, do: send(parent, {:reader_disconnected, :lid})

      _ ->
        :ok
    end
  end

  defp sync_switches(dev, parent) do
    helper = Application.app_dir(:hello_kiosk_brain, "priv/bin/input_switches")

    case System.cmd(helper, [List.to_string(dev)], stderr_to_stdout: true) do
      {output, 0} -> send(parent, {:switch_snapshot, parse_switch_snapshot(output)})
      _ -> send(parent, {:switch_snapshot, %{}})
    end
  rescue
    _ in ErlangError -> send(parent, {:switch_snapshot, %{}})
  end

  defp parse_switch_snapshot(output) do
    output
    |> String.split("\n", trim: true)
    |> Enum.reduce(%{}, fn line, switches ->
      case String.split(line) do
        [code, value] when code in ["0", "1"] and value in ["0", "1"] ->
          switch = if code == "0", do: :lid, else: :tablet
          Map.put(switches, switch, String.to_integer(value))

        _ ->
          switches
      end
    end)
  end

  defp read_loop(fd, parent, tag) do
    case :file.read(fd, 16) do
      {:ok,
       <<_sec::little-32, _usec::little-32, type::little-16, code::little-16,
         value::little-signed-32>>} ->
        send(parent, {:ev, tag, type, code, value})
        read_loop(fd, parent, tag)

      _ ->
        :ok
    end
  end
end

defmodule HelloKioskBrain.PowerButtonTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.PowerButton.State

  test "Port helper reports a short press to its recipient" do
    dir = Path.join(System.tmp_dir!(), "power-button-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    helper = Path.join(dir, "pswatch")

    File.write!(
      helper,
      "#!/bin/sh\nprintf 'ready up\\n'\nprintf 'down\\n'\nprintf 'up\\n'\nread -r _\n"
    )

    File.chmod!(helper, 0o700)

    # Port の通知経路だけを確認する。押下時間の境界は下の State の試験で扱う。
    {:ok, pid} =
      HelloKioskBrain.PowerButton.start_link(helper: helper, notify_to: self(), min_press_ms: 0)

    assert_receive {:pswitch, :short}, 1_000
    GenServer.stop(pid)
  end

  test "reports a short press after release" do
    {state, [{:schedule_long, ref, 2_000}]} = State.line(State.new(), "down", 100)
    assert is_reference(ref)

    {_state, [{:notify, :short}]} = State.line(state, "up", 180)
  end

  test "ignores a brief noisy press" do
    {state, [{:schedule_long, _ref, 2_000}]} = State.line(State.new(), "down", 100)
    {_state, []} = State.line(state, "up", 159)
  end

  test "ignores repeated short presses inside the debounce interval" do
    {state, _} = State.line(State.new(), "down", 100)
    {state, [{:notify, :short}]} = State.line(state, "up", 180)
    {state, _} = State.line(state, "down", 400)
    {_state, []} = State.line(state, "up", 480)
  end

  test "reports a long press once, including when release races the timer" do
    {state, [{:schedule_long, ref, 2_000}]} = State.line(State.new(), "down", 100)
    {state, [{:notify, :long}]} = State.line(state, "up", 2_100)
    {_state, []} = State.timeout(state, ref)
  end

  test "timer reports a long press before release" do
    {state, [{:schedule_long, ref, 2_000}]} = State.line(State.new(), "ready down", 100)
    {state, [{:notify, :long}]} = State.timeout(state, ref)
    {_state, []} = State.line(state, "up", 2_100)
  end

  test "ignores an unmatched or stale timer" do
    {state, []} = State.timeout(State.new(), make_ref())
    {state, _} = State.line(state, "down", 100)
    {state, _} = State.line(state, "up", 180)
    {_state, []} = State.timeout(state, make_ref())
  end
end

defmodule HelloKioskBrain.StandbyDemoTest do
  use ExUnit.Case, async: true

  test "消灯中の時報デモは再描画の予約を終了する" do
    Process.put(:demo_ticking, true)
    state = %{standby: %{mode: :standby}}
    assert {:noreply, ^state} = HelloKioskBrain.Kiosk.handle_info(:demo_tick, state)
    refute Process.get(:demo_ticking)
  end
end

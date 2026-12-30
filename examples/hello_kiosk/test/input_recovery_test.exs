defmodule HelloKioskBrain.InputRecoveryTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.Input

  test "校正中は中央値を通知し短い接触は無視する。購読先が変われば通常入力へ戻る" do
    pid = start_supervised!({Input, hardware: false, subscriber: self()})
    send(pid, :startup_input_timeout)
    ref = make_ref()
    Input.raw_mode(ref)

    press = fn points ->
      send(pid, {:ev, :touch, 1, 330, 1})

      for {x, y} <- points do
        send(pid, {:ev, :touch, 3, 0, x})
        send(pid, {:ev, :touch, 3, 1, y})
        send(pid, {:ev, :touch, 0, 0, 0})
      end

      send(pid, {:ev, :touch, 1, 330, 0})
    end

    press.([{100, 400}])
    press.([{999, 20}, {10, 30}, {12, 4095}])
    assert_receive {:touch_raw, ^ref, 12, 30}
    refute_received {:touch_raw, _, _, _}
    refute_received {:touch, _, _}
    refute_received {:pen, _, _, _}

    # 購読先を別のプロセスに切り替え、通常のタッチ通知をそこで受け取る。
    subscriber =
      Task.async(fn ->
        receive do
          {:touch, x, y} -> {x, y}
        end
      end)

    Input.subscribe(pid, subscriber.pid)
    press.([{195, 3849}])
    assert Task.await(subscriber, 1_000) == {0, 0}
  end

  test "時刻付き購読では入力と時刻が一緒に届き、従来の購読に戻せる" do
    pid = start_supervised!({Input, hardware: false})
    Input.subscribe_timed(pid, self())
    send(pid, :startup_input_timeout)
    send(pid, {:timed_event, 123, {:ev, :key, 1, 42, 1}})
    assert_receive {:timed_input, 123, {:key, 42, :down}}
    send(pid, {:ev, :key, 1, 42, 0})
    assert_receive {:key, 42, :up}
    Input.subscribe(pid, self())
    send(pid, {:timed_event, 456, {:ev, :key, 1, 42, 1}})
    assert_receive {:key, 42, :down}
  end

  test "入力待ちと処理時間を分け、大幅な時計補正を除外する" do
    alias HelloKioskBrain.InputLag
    assert InputLag.split(100_000, 430_000, 20) == {330, 310}
    assert InputLag.split(100_000, 101_000, 2) == {2, 0}
    assert InputLag.split(100_000, 0, 10) == :skip
    assert InputLag.split(0, 61_000_000, 10) == :skip
  end

  test "先読み一覧にはリリース内のモジュールだけを採用する" do
    assert HelloKioskBrain.Preload.parse("Elixir.HelloKioskBrain.Input\nUnknownModule123\n") ==
             [Input]
  end

  test "タッチ座標の調整が描画とタップの両方に反映される" do
    pid = start_supervised!({Input, hardware: false})
    Input.subscribe(self())
    send(pid, :startup_input_timeout)

    assert Input.cal() == Input.default_cal()
    assert {:error, :invalid_calibration} = Input.set_cal({0, 0, 0, 4095})
    assert {:error, :invalid_calibration} = Input.set_cal({0, 4096, 0, 4095})
    assert :ok = Input.set_cal({500, 3500, 600, 3600})

    send(pid, {:ev, :touch, 3, 0, 500})
    send(pid, {:ev, :touch, 3, 1, 600})
    send(pid, {:ev, :touch, 1, 0x14A, 1})
    send(pid, {:ev, :touch, 0, 0, 0})
    send(pid, {:ev, :touch, 1, 0x14A, 0})
    assert_receive {:pen, :down, 0, 479}
    assert_receive {:touch, 0, 479}

    assert :ok = Input.set_cal(:default)
    assert Input.cal() == Input.default_cal()
  end

  test "タブレット姿勢では表示中の電源ボタン操作を無視する" do
    alias HelloKioskBrain.{Kiosk, Standby}

    standby = Standby.new(0) |> Standby.event({:tablet, true}, 1)
    state = %{startup_input_ready: true, standby: standby}

    assert {:noreply, ^state} = Kiosk.handle_info({:pswitch, :short}, state)
    assert {:noreply, ^state} = Kiosk.handle_info({:pswitch, :long}, state)
  end

  test "startup waits for both switch states or the timeout" do
    refute Input.startup_ready?(%{})
    refute Input.startup_ready?(%{0 => {:lid, :open}})
    assert Input.startup_ready?(%{0 => {:lid, :closed}, 1 => {:tablet, true}})

    state = %{startup_pending: true, switches: %{}, switch_present: false, posture: :unknown}
    assert {:noreply, ^state} = Input.handle_info({:ev, :key, 1, 42, 1}, state)
    assert {:noreply, ^state} = Input.handle_info({:ev, :touch, 1, 330, 1}, state)

    assert {:noreply, %{startup_pending: false, posture: :open}} =
             Input.handle_info(:startup_input_timeout, state)
  end

  test "closed lid and tablet snapshot remains blocked until normal mode is confirmed" do
    alias HelloKioskBrain.Standby

    sources = Input.replace_source(%{}, :reader, [{0, 1}, {1, 1}])
    switches = Input.aggregate_switches(sources)
    assert Input.startup_ready?(switches)

    standby =
      Enum.reduce(Map.values(switches), Standby.new(0), fn event, state ->
        Standby.event(state, event, 1)
      end)

    assert standby.mode == :standby
    assert Standby.keyboard_blocked?(standby)
    assert Standby.event(standby, :activity, 2) == standby

    standby = Standby.event(standby, {:lid, :open}, 3)
    assert standby.mode == :active
    assert Standby.keyboard_blocked?(standby)
    refute Standby.keyboard_blocked?(Standby.event(standby, {:tablet, false}, 4))
  end

  test "orphan release and repeat do not generate actions after reset" do
    empty = MapSet.new()
    assert {^empty, nil} = Input.key_transition(empty, 42, 0)
    assert {^empty, nil} = Input.key_transition(empty, 42, 2)
    assert {held, :down} = Input.key_transition(empty, 42, 1)
    assert {^held, nil} = Input.key_transition(held, 42, 1)
    assert {^held, :repeat} = Input.key_transition(held, 42, 2)
    assert {^empty, :up} = Input.key_transition(held, 42, 0)
  end

  test "successful switch snapshot replaces stale capabilities without clearing other sources" do
    sources = %{{:a, 0} => 1, {:a, 1} => 1, {:b, 0} => 0}
    assert Input.replace_source(sources, :a, [{1, 0}]) == %{{:a, 1} => 0, {:b, 0} => 0}
    assert Input.replace_source(sources, :a, []) == %{{:b, 0} => 0}
  end

  test "switch snapshot rejects malformed or duplicate records" do
    assert Input.parse_switch_snapshot("") == {:ok, []}
    assert Input.parse_switch_snapshot("0 1\n1 0\n") == {:ok, [{1, 0}, {0, 1}]}
    assert Input.parse_switch_snapshot("0 1\nerror\n") == :error
    assert Input.parse_switch_snapshot("0 1\n0 0\n") == :error
    assert Input.parse_switch_snapshot("1 2\n") == :error
  end

  test "sensor loss reports unknown lid only when the last source disappears" do
    previous = %{0 => {:lid, :closed}, 1 => {:tablet, true}}
    assert Input.lost_switch_events(previous, previous) == []
    assert Input.lost_switch_events(previous, %{0 => {:lid, :open}}) == [{:tablet, :unknown}]
    assert Input.lost_switch_events(previous, %{}) == [{:lid, :unknown}, {:tablet, :unknown}]
    assert Input.lost_switch_events(%{}, %{}) == []
  end

  test "復帰後の照合で通知欠落を補い、通常通知より古い結果は捨てる" do
    {:ok, s} = Input.init(hardware: false, subscriber: self())
    path = "/dev/input/example"
    pid = self()
    s = %{s | switch_readers: %{path => pid}, switch_present: true}
    open = [{0, 0}, {1, 0}]
    folded = [{0, 0}, {1, 1}]
    {:noreply, s} = Input.handle_info({:switch_snapshot, pid, folded}, s)
    assert s.posture == :tablet
    ref = make_ref()
    message = {:verified_switch, ref, path, pid, open}
    {:noreply, next} = Input.handle_info(message, %{s | resync: ref})
    assert next.posture == :open
    assert next.resync_count == 1
    assert_receive {:display_switch, {:tablet, false}}
    {:noreply, current} = Input.handle_info({:switch_snapshot, pid, folded}, %{s | resync: ref})
    assert {:noreply, ^current} = Input.handle_info(message, current)
  end
end

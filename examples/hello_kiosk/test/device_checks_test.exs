defmodule HelloKioskBrain.DeviceChecksTest do
  use ExUnit.Case
  alias HelloKioskBrain.{DeviceChecks, RuntimeHistory, CameraMonitor, InputLag}

  test "四隅を区別し中央は無視する" do
    assert nil == DeviceChecks.corner(427, 240)
    assert 4 == length(Enum.uniq(for x <- [0, 853], y <- [0, 479], do: DeviceChecks.corner(x, y)))
    assert is_list(DeviceChecks.draw(MapSet.new()))
  end

  test "診断は重複と不明な姿勢を数えない" do
    seen = MapSet.new([1, 1, {:tablet, :unknown}])
    assert DeviceChecks.progress(seen) == "1/14 確認済み"
    corners = for x <- [0, 853], y <- [0, 479], do: DeviceChecks.corner(x, y)
    keys = Enum.filter(0..255, &DeviceChecks.navigation_key?/1)
    switches = [{:lid, :open}, {:lid, :closed}, {:tablet, true}, {:tablet, false}]
    assert DeviceChecks.progress(MapSet.new(corners ++ keys ++ switches)) == "全項目確認済み"
  end

  test "目標到達後も実件数を表示する" do
    for n <- [20, 21] do
      [line | _] =
        DeviceChecks.response_lines(%{
          {:key, :home, :touch, :active, :early} => InputLag.summary(List.duplicate(120, n))
        })

      assert line =~ "#{n}件   中央値"
      assert line =~ "20件到達"
    end
  end

  test "キー応答は復帰とタッチを除き方向と起動時期別に遅い入力の割合を示す" do
    [early, late, back_early, back_late] =
      DeviceChecks.response_lines(%{
        {:key, :home, :touch, :active, :early} => InputLag.summary([100]),
        {:key, :home, :touch, :active, :late} => InputLag.summary([100, 200, 300]),
        {:key, :touch, :home, :standby, :late} => InputLag.summary([500]),
        {:touch, :touch, :home, :active, :late} => InputLag.summary([400]),
        {:key, :touch, :home, :active, :early} => InputLag.summary([350])
      })

    assert early =~ "180秒未満   1件   中央値 100 ms   P95 100 ms   300 ms以上 0件 (0.0%)"
    assert late =~ "180秒以降   3件   中央値 200 ms   P95 300 ms   300 ms以上 1件 (33.3%)"
    assert back_early =~ "タッチ → ホーム   180秒未満   1件"
    assert back_early =~ "1件 (100.0%)"
    assert back_late =~ "180秒以降   記録なし"
    assert early =~ "あと19件"
    assert late =~ "あと17件"
    assert back_late =~ "あと20件"
    assert is_list(DeviceChecks.draw(MapSet.new(), true))
  end

  test "新規計測は全体履歴を残し開始後の入力だけを表示する" do
    pid = start_supervised!(InputLag)
    note = {:note, :key, nil, 0, 15, 0, 0, {:home, :touch, :active}}
    GenServer.cast(pid, note)
    :sys.get_state(pid)
    assert {:all, all} = InputLag.measurement_transitions()
    assert all == InputLag.transitions()
    InputLag.start_measurement()
    GenServer.cast(pid, note)
    :sys.get_state(pid)
    assert {:measuring, [{key, 15}]} = InputLag.measurement()
    assert {:measuring, %{^key => %{n: 1, p95: 15}}} = InputLag.measurement_transitions()
    assert %{^key => %{n: 2}} = InputLag.transitions()
    InputLag.start_measurement()
    :sys.get_state(pid)
    assert {:measuring, []} = InputLag.measurement()
    assert InputLag.measurement_transitions() == {:measuring, %{}}
    assert length(InputLag.recent()) == 2
  end

  @tag :tmp_dir
  test "起動と再描画を区別し2世代に制限する", %{tmp_dir: dir} do
    path = Path.join(dir, "history")
    start_supervised!(InputLag)
    File.write!(path, "broken")

    for frame <- [{"a", "1", 10}, {"b", "2", 20}, {"c", "3", 30}, {"c", "3", 40}] do
      RuntimeHistory.save(frame, path)
    end

    assert [{"c", "3", 1, 30, 0, 0, 0}, {"b", "2", 1, 20, 0, 0, 0}] = RuntimeHistory.load(path)
    RuntimeHistory.save({"c", "4", 50}, path)
    assert [{"c", "4", 2, 50, 0, 0, 0} | _] = RuntimeHistory.load(path)
    assert hd(RuntimeHistory.lines()) =~ "集計中"
  end

  @tag :tmp_dir
  test "起動履歴の保存先が復旧すると未保存表示が消える", %{tmp_dir: dir} do
    start_supervised!(InputLag)
    parent = Path.join(dir, "blocked")
    path = Path.join(parent, "history")
    File.write!(parent, "")
    frame = {"a", "1", 10}
    assert {:error, :enotdir} = RuntimeHistory.save(frame, path)
    assert hd(RuntimeHistory.lines()) =~ "未保存"
    File.rm!(parent)
    assert :ok = RuntimeHistory.save(frame, path)
    refute hd(RuntimeHistory.lines()) =~ "未保存"
    assert [{"a", "1", 1, 10, 0, 0, 0}] = RuntimeHistory.load(path)
  end

  @tag :tmp_dir
  test "定期保存が失敗しても再試行は一度で止まり次の入力で再開する", %{tmp_dir: dir} do
    path = Path.join(dir, "history")
    pid = start_supervised!({InputLag, history_path: path})
    GenServer.cast(pid, {:frame, "a", "1", 30})
    assert :sys.get_state(pid).frame == {"a", "1", 30}
    assert InputLag.save_status() == :saved
    File.mkdir!(path <> ".tmp")
    note = {:note, :key, nil, 0, 20, 0, 0, {:home, :touch, :active}}
    GenServer.cast(pid, note)
    send(pid, :save_history)
    assert :sys.get_state(pid).saving == :retry
    assert InputLag.save_status() == :retry
    send(pid, :save_history)
    refute Map.has_key?(:sys.get_state(pid), :saving)
    assert InputLag.save_status() == :failed
    File.rmdir!(path <> ".tmp")
    GenServer.cast(pid, note)
    send(pid, :save_history)
    refute Map.has_key?(:sys.get_state(pid), :saving)
    assert InputLag.save_status() == :saved
    assert [{"a", "1", 1, 30, 2, 20, 20}] = RuntimeHistory.load(path)
  end

  test "カメラは初回接続と通信断を区別する" do
    assert CameraMonitor.retry_label(%{last_frame_mono: nil}) =~ "未受信"

    assert CameraMonitor.retry_label(%{
             last_frame_mono: System.monotonic_time(:millisecond) - 5000
           }) =~ "5秒"
  end
end

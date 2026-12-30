defmodule HelloKioskBrain.TouchCalTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.{TouchCal, Input, SettingsRows, DeviceReport}

  defp samples do
    for {x, y} <- TouchCal.targets() do
      {round(240 + x * 3600 / 853), round(320 + (479 - y) * 3500 / 479)}
    end
  end

  test "5 点から反転した縦軸も含めて復元し、ばらつきと異常な幅を拒否する" do
    assert {:ok, {l, r, b, t}, resid} = TouchCal.solve(samples())
    assert resid <= 1

    for {actual, expected} <- Enum.zip([l, r, b, t], [240, 3840, 320, 3820]),
        do: assert(abs(actual - expected) <= 1)

    assert {:error, :scatter} = TouchCal.solve(List.replace_at(samples(), 4, {2300, 2048}))
    assert {:error, :range} = TouchCal.solve(List.duplicate({0, 0}, 5))
    assert {:error, :few} = TouchCal.solve([])
    refute TouchCal.valid?({0, 4096, 0, 4095})
    refute TouchCal.valid?({590, 3500, 331, 3849})
  end

  @tag :tmp_dir
  test "不完全な校正記録は使わず、保存と初期値への復元を行う", %{tmp_dir: dir} do
    path = Path.join(dir, "cal")

    for bytes <- [
          <<131, 116, 1>>,
          :erlang.term_to_binary(%{cal: TouchCal.default(), at: "bad", resid: 0}),
          String.duplicate("a", 300)
        ] do
      File.write!(path, bytes)
      assert TouchCal.load(path) == Input.default_cal()
    end

    {:ok, cal, error} = TouchCal.solve(samples())
    assert :ok = TouchCal.save(cal, error, path)
    assert {:error, :range} = TouchCal.save(cal, 16, path)
    assert TouchCal.load(path) == cal
    assert :ok = TouchCal.reset(path)
    assert TouchCal.load(path) == Input.default_cal()
  end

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
    Input.subscribe(pid, pid)
    Input.subscribe(pid, self())
    press.([{195, 3849}])
    assert_receive {:touch, 0, 0}
  end

  test "充電制御の有無に合わせて先頭と末尾で止まる" do
    for charge <- [true, false] do
      assert %{top: 0, rows: [{:clock, _} | _]} = first = SettingsRows.layout(-1, charge)
      assert Keyword.has_key?(first.rows, :chg) == charge
      last = SettingsRows.layout(20, charge)
      assert last.top == if(charge, do: 2, else: 1)
      assert last.rows[:serial] == {196, 340, 600, 32}
      assert last.rows[:tcal] == {196, 382, 600, 32}
    end
  end

  @tag :tmp_dir
  test "機体名を 24 文字まで保存し、無効な入力では上書きしない", %{tmp_dir: dir} do
    path = Path.join(dir, "unit_name")
    name = String.duplicate("あ", 24)
    assert :ok = DeviceReport.save_name(name, path)

    for invalid <- [name <> "a", "a\nb", "a/b"],
        do: assert({:error, :invalid} = DeviceReport.save_name(invalid, path))

    assert DeviceReport.custom_name(path) == name
    assert :ok = DeviceReport.save_name(" ", path)
    assert DeviceReport.custom_name(path) == nil
  end
end

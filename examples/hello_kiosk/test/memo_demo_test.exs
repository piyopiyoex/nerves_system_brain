defmodule HelloKioskBrain.MemoDemoTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.MemoDemo

  test "cancel discards unfinished stroke without changing saved content" do
    state = %{
      strokes: [{0x1A1A1A, [{10, 10}]}],
      bytes: 42,
      save_error: nil,
      color: 0x1A1A1A,
      cur: nil,
      pending: []
    }

    drawing = state |> MemoDemo.pen(:down, 20, 20) |> MemoDemo.pen(:move, 30, 30)
    assert drawing.cur != nil
    cancelled = MemoDemo.cancel_pen(drawing)
    assert cancelled.cur == nil
    assert cancelled.strokes == state.strokes
    assert cancelled.bytes == state.bytes
    assert cancelled.pending == [MemoDemo.full(cancelled)]
    assert MemoDemo.pen(cancelled, :up, 30, 30) == cancelled
  end

  defp dot(s), do: s |> MemoDemo.pen(:down, 20, 30) |> MemoDemo.pen(:up, 20, 30)

  @tag :tmp_dir
  test "読取失敗後は保存と消去を止め、再読込で元の筆跡を復元する", %{tmp_dir: dir} do
    path = Path.join(dir, "memo")
    File.mkdir!(path)
    failed = MemoDemo.open(path)
    assert {:read, _} = failed.save_error
    File.rmdir!(path)
    saved = dot(MemoDemo.open(path))
    assert length(saved.strokes) == 1
    original = File.read!(path)
    assert dot(failed) == failed
    assert {:ok, restored, _} = MemoDemo.touch(failed, 620, 450)
    assert restored.strokes == saved.strokes
    assert File.read!(path) == original
    assert length(dot(restored).strokes) == 2
  end

  @tag :tmp_dir
  test "途切れた末尾だけを次の保存で修復し、不正なレコードや上限超過は保護する", %{tmp_dir: dir} do
    path = Path.join(dir, "memo")
    first = dot(MemoDemo.open(path))
    File.write!(path, <<50::32, 1, 2>>, [:append])
    assert dot(MemoDemo.open(path)).bytes == first.bytes * 2
    assert length(MemoDemo.open(path).strokes) == 2

    for bad <- [<<1::32, 0>>, <<999_999::32>>, :binary.copy("x", 131_073)] do
      File.write!(path, bad)
      assert {:read, _} = dot(MemoDemo.open(path)).save_error
      assert File.read!(path) == bad
    end
  end

  @tag :tmp_dir
  test "追記できなかった筆跡を破棄し、保存先が戻れば続きから書ける", %{tmp_dir: dir} do
    path = Path.join(dir, "memo")
    saved = dot(MemoDemo.open(path))
    File.rename!(path, path <> ".old")
    File.mkdir!(path)
    failed = dot(saved)
    assert failed.save_error != nil
    assert failed.strokes == saved.strokes
    assert failed.bytes == saved.bytes
    File.rmdir!(path)
    File.rename!(path <> ".old", path)
    assert dot(failed).save_error == nil
    assert length(MemoDemo.open(path).strokes) == 2
  end
end

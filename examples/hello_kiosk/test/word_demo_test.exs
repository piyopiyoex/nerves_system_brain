defmodule HelloKioskBrain.WordDemoTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.WordDemo, as: W
  @moduletag :tmp_dir
  defp keys(s, cs), do: Enum.reduce(cs, s, fn c, a -> W.key(a, c) end)

  test "入力と途中挿入、保存後の検索と再読込", %{tmp_dir: dir} do
    s = keys(W.init(dir), [28, 42, 30, 42, 48, 105, 28, 106, 14, 46, 158])
    assert s.edit == nil
    assert File.read!(Path.join(dir, "1.txt")) == "A\nc"
    assert keys(W.init(dir), [30, 28]).edit.left == "A\nc"
    assert W.key(s, 44).selected == nil
    assert W.touch(s, 120, 125).selected == 2
    assert is_list(W.full(s))
  end

  test "外部変更時は保存せず編集中の文字を保持する", %{tmp_dir: dir} do
    s = keys(W.init(dir), [28, 30])
    path = Path.join(dir, "1.txt")
    File.write!(path, "別の文書")
    assert W.key(s, 158).edit.dirty
    assert keys(s, [111, 111, 28]).edit.left == "別の文書"
    assert File.read!(path) == "別の文書"
  end

  test "不正な文字と上限超過を開かない", %{tmp_dir: dir} do
    for data <- [<<255>>, String.duplicate("a", 8193)] do
      File.write!(Path.join(dir, "1.txt"), data)
      assert W.key(W.init(dir), 28).edit == nil
    end
  end

  test "上下移動と折返し後の描画", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "1.txt"), "abc\nx")
    s = keys(W.init(dir), [28, 103])
    assert s.edit.left == "a"
    assert W.key(s, 108).edit.left == "abc\nx"
    assert is_list(W.full(keys(s, List.duplicate(30, 50))))
  end

  test "かな、カナ、促音、拗音と語末のんを保存して検索する", %{tmp_dir: dir} do
    s =
      keys(W.init(dir), [
        28,
        56,
        37,
        30,
        37,
        37,
        24,
        11,
        52,
        37,
        21,
        30,
        49,
        56,
        37,
        30,
        49,
        30,
        12,
        158
      ])

    assert File.read!(Path.join(dir, "1.txt")) == "かっこ0。きゃんカナー"
    assert keys(W.init(dir), [56, 37, 30]).selected == 1
    assert s.mode == :kata
  end

  test "入力途中の後退と保存", %{tmp_dir: dir} do
    s = keys(W.init(dir), [28, 56, 37, 14, 30, 49])
    assert W.save(s).edit.left == "あん"
  end

  test "新着順の先頭を二度のタッチで削除し、外部変更時は中止する", %{tmp_dir: dir} do
    path = Path.join(dir, "6.txt")
    File.write!(path, "文書")
    s = W.init(dir)
    assert s.selected == 6
    confirm = W.touch(s, 580, 440)
    assert File.exists?(path)
    assert W.key(confirm, 108).delete == nil
    File.write!(path, "更新")
    assert W.touch(confirm, 580, 440).message == "外部変更"
    assert File.read!(path) == "更新"
    W.init(dir) |> W.touch(580, 440) |> W.touch(580, 440)
    refute File.exists?(path)
  end

  test "文節の候補確定、変換取消後の遅延応答、手書き結果の挿入", %{tmp_dir: dir} do
    s = keys(W.init(dir), [28, 56, 37, 30, 49, 30])
    ref = make_ref()
    waiting = %{s | conversion: %{ref: ref, reading: "かな"}}
    result = {:ok, [%{read: "か", cands: ["蚊", "科"]}, %{read: "な", cands: ["名", "菜"]}]}
    cancelled = W.key(waiting, 14)
    assert W.converted(cancelled, ref, result) == cancelled
    converted = W.converted(waiting, ref, result)
    assert is_list(W.full(converted))
    done = keys(converted, [57, 106, 108, 28, 105])
    assert W.insert(done, "字").edit.left == "科字"
    assert done.edit.right == "菜"
  end

  test "かなの検索で半角カナの見出しも選べる", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "2.txt"), "ｶﾅ")
    assert keys(W.init(dir), [56, 37, 30, 49, 30]).selected == 2
  end
end

defmodule HelloKioskBrain.WordDocumentsTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.{WordDemo, WordStore}
  @moduletag :tmp_dir
  defp keys(s, codes), do: Enum.reduce(codes, s, &WordDemo.key(&2, &1))

  test "名前付き文書の作成、変更、検索、重複防止", %{tmp_dir: dir} do
    s = WordDemo.init(dir) |> keys([15, 30, 28, 48, 158])
    assert s.selected == "a"
    assert File.read!(Path.join(dir, "a.txt")) == "b"
    s = WordDemo.touch(s, 700, 28) |> keys([14, 46, 28])
    assert s.selected == "c"
    refute File.exists?(Path.join(dir, "a.txt"))
    assert keys(s, [46, 28]).edit.left == "b"
    assert keys(s, [15, 46, 28]).message == "同名あり"
    assert File.read!(Path.join(dir, "c.txt")) == "b"
    assert keys(s, [15, 56, 37, 30, 28]).selected == "か"
    assert WordStore.name(dir, nil, "../test", nil) == {:error, :invalid}
  end

  test "9件目以降も選択したページをタップで開く", %{tmp_dir: dir} do
    for n <- 1..12, do: File.write!(Path.join(dir, "doc#{n}.txt"), "本文#{n}")
    list = WordDemo.init(dir) |> keys(List.duplicate(108, 8))
    assert WordDemo.touch(list, 40, 80).edit.left == list.notes[list.selected]
    assert is_list(WordDemo.full(list))
  end

  test "下書き復元時に外部の更新を上書きしない", %{tmp_dir: dir} do
    s = WordDemo.init(dir) |> keys([28, 30]) |> WordDemo.checkpoint()
    assert WordDemo.key(WordDemo.init(dir), 28).edit.left == "a"
    File.write!(Path.join(dir, "1.txt"), "外部更新")
    assert WordDemo.save(s).edit.dirty
    next = WordDemo.init(dir) |> keys([28, 48, 28])
    assert next.selected == "b"
    assert File.read!(Path.join(dir, "1.txt")) == "外部更新"
    assert File.read!(Path.join(dir, "b.txt")) == "a"
    refute File.exists?(Path.join(dir, "1.txt.draft"))
  end

  test "復元した下書きの保存と破棄", %{tmp_dir: dir} do
    WordDemo.init(dir) |> keys([28, 30]) |> WordDemo.checkpoint()
    WordDemo.init(dir) |> keys([28, 158])
    assert File.read!(Path.join(dir, "1.txt")) == "a"
    WordDemo.init(dir) |> keys([28, 48]) |> WordDemo.checkpoint()
    WordDemo.init(dir) |> keys([28, 111, 111])
    assert WordDemo.init(dir) |> keys([28]) |> get_in([:edit, :left]) == "a"
  end

  test "手書きは末尾の完全な行だけを取り込む", %{tmp_dir: dir} do
    path = Path.join(dir, "history.txt")
    File.write!(path, String.duplicate("あ", 3000) <> "\n保存済み\n")
    assert WordStore.history(path) == "保存済み\n"
  end
end

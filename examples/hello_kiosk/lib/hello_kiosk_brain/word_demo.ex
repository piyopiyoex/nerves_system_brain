defmodule HelloKioskBrain.WordDemo do
  @moduledoc "独立した8冊のノート。先頭行を見出しとして検索する。"
  alias HelloKioskBrain.{Draw, DurableFile, LetterSpeaker, Romaji}
  @limit 8192
  @cols 38

  def init(dir \\ "/data/hello_kiosk/word") do
    notes = for i <- 1..8, into: %{}, do: {i, read(Path.join(dir, "#{i}.txt"))}

    order =
      Enum.sort_by(1..8, fn i ->
        case File.stat(Path.join(dir, "#{i}.txt"), time: :posix) do
          {:ok, stat} -> {0, -stat.mtime, i}
          _ -> {1, 0, i}
        end
      end)

    %{
      order: order,
      delete: nil,
      conversion: nil,
      dir: dir,
      notes: notes,
      mode: :abc,
      pending: "",
      query: "",
      selected: hd(order),
      edit: nil,
      message: ""
    }
  end

  defp read(path) do
    case File.open(path, [:read, :binary], &IO.binread(&1, @limit + 1)) do
      {:error, :enoent} ->
        nil

      {:ok, :eof} ->
        ""

      {:ok, data} when is_binary(data) and byte_size(data) <= @limit ->
        if String.valid?(data) and not String.contains?(data, <<0>>), do: data, else: :error

      _ ->
        :error
    end
  end

  defp title(nil), do: "新しい文書"
  defp title(:error), do: "読込失敗"
  defp title(text), do: text |> String.split("\n", parts: 2) |> hd() |> String.slice(0, 32)

  defp visible(s) do
    query = search_text(s.query)
    for i <- s.order, String.contains?(search_text(title(s.notes[i])), query), do: i
  end

  defp search_text(text) do
    for <<c::utf8 <- String.downcase(String.normalize(text, :nfkc))>>, into: "" do
      if c in ?ァ..?ヶ, do: <<c - 96::utf8>>, else: <<c::utf8>>
    end
  end

  @modes %{abc: :kana, kana: :kata, kata: :abc}
  @names %{abc: "英数", kana: "かな", kata: "カナ"}
  def key(%{conversion: %{parts: parts} = conv} = s, c) when c in [105, 106, 103, 108, 57, 28] do
    i = conv.index
    part = Enum.at(parts, i)

    case c do
      28 ->
        accept(s, conv)

      n when n in [105, 106] ->
        %{
          s
          | conversion: %{
              conv
              | index: Integer.mod(i + if(n == 105, do: -1, else: 1), length(parts))
            }
        }

      _ ->
        pos = Integer.mod(part.pos + if(c == 103, do: -1, else: 1), length(part.cands))
        %{s | conversion: %{conv | parts: List.replace_at(parts, i, %{part | pos: pos})}}
    end
  end

  def key(%{conversion: conv} = s, c) when not is_nil(conv) do
    next = %{s | conversion: nil, message: ""}
    if c in [14, 158, 1], do: next, else: key(next, c)
  end

  def key(%{mode: :kana, pending: "", edit: e} = s, 57) when not is_nil(e) do
    case Regex.run(~r/[ぁ-ゖー]{1,60}\z/u, e.left) do
      [reading] ->
        if HelloKioskBrain.Kkc.available?(),
          do: {:convert, reading, s},
          else: change(s, e.left <> " ")

      _ ->
        change(s, e.left <> " ")
    end
  end

  def key(%{delete: id} = s, c) when not is_nil(id), do: key(%{s | delete: nil}, c)

  def key(%{pending: p} = s, 14) when p != "",
    do: %{s | pending: binary_part(p, 0, byte_size(p) - 1)}

  def key(%{pending: p} = s, c)
      when p != "" and c in [1, 158, 28, 15, 56, 57, 103, 108, 105, 106] do
    next = compose(s, "")
    if next.pending == "", do: key(next, c), else: next
  end

  def key(s, 56), do: %{s | mode: @modes[s.mode]}

  def key(%{mode: m} = s, c) when m != :abc and c in 2..57 and c not in [14, 15, 28, 42] do
    if char(c) == "", do: s, else: compose(s, char(c))
  end

  def key(%{edit: nil} = s, c) do
    ids = visible(s)

    cond do
      c in [1, 158] ->
        :exit

      c == 28 and s.selected != nil and s.notes[s.selected] != :error ->
        %{
          s
          | edit: %{left: s.notes[s.selected] || "", right: "", upper: false, dirty: false},
            message: ""
        }

      c in [103, 108, 105, 106] and ids != [] ->
        pos = Enum.find_index(ids, &(&1 == s.selected))
        step = if c in [103, 105], do: -1, else: 1
        %{s | selected: Enum.at(ids, Integer.mod(pos + step, length(ids)))}

      true ->
        q =
          if c == 14,
            do: String.slice(s.query, 0, max(0, String.length(s.query) - 1)),
            else: String.slice(s.query <> char(c), 0, 24)

        next = %{s | query: q}
        %{next | selected: List.first(visible(next))}
    end
  end

  def key(s, c) when c in [1, 158] do
    next = save(s)
    if next.edit.dirty, do: next, else: %{next | edit: nil, query: "", message: ""}
  end

  def key(%{message: "もう一度で編集を破棄"} = s, 111), do: init(s.dir)
  def key(s, 111), do: %{s | message: "もう一度で編集を破棄"}

  def key(s, 15), do: save(s)

  def key(%{edit: e} = s, c) do
    case c do
      42 ->
        %{s | edit: %{e | upper: not e.upper}}

      103 ->
        vertical(s, -1)

      108 ->
        vertical(s, 1)

      105 ->
        move(s, -1)

      106 ->
        move(s, 1)

      14 ->
        change(s, String.slice(e.left, 0, max(0, String.length(e.left) - 1)))

      _ ->
        ch = char(c)
        change(s, e.left <> if(e.upper, do: String.upcase(ch), else: ch))
    end
  end

  def converted(%{conversion: %{ref: ref, reading: reading}} = s, ref, {:ok, [_ | _] = parts}) do
    if Enum.map_join(parts, & &1.read) == reading do
      %{s | conversion: %{index: 0, parts: Enum.map(parts, &Map.put(&1, :pos, 0))}, message: ""}
    else
      converted(s, ref, :error)
    end
  end

  def converted(%{conversion: %{ref: ref}} = s, ref, _),
    do: %{s | conversion: nil, message: "変換できません"}

  def converted(s, _, _), do: s

  defp chosen(parts), do: Enum.map_join(parts, fn p -> Enum.at(p.cands, p.pos) end)

  defp accept(s, conv) do
    read = Enum.map_join(conv.parts, & &1.read)
    prefix = binary_part(s.edit.left, 0, byte_size(s.edit.left) - byte_size(read))
    change(%{s | conversion: nil}, prefix <> chosen(conv.parts))
  end

  def insert(s, text), do: change(s, s.edit.left <> text)

  defp compose(s, c) do
    {text, pending} = Romaji.feed(s.mode, s.pending, c)

    if s.edit do
      left = s.edit.left <> text

      if byte_size(left) + byte_size(s.edit.right) +
           max(byte_size(pending), if(pending == "n", do: 3, else: 0)) > @limit do
        %{s | message: "容量上限"}
      else
        change(%{s | pending: pending, edit: %{s.edit | dirty: true}}, left)
      end
    else
      next = %{s | query: String.slice(s.query <> text, 0, 24), pending: pending}
      %{next | selected: List.first(visible(next))}
    end
  end

  defp char(c) when c in 2..11, do: Integer.to_string(rem(c - 1, 10))

  defp char(c),
    do:
      String.downcase(
        LetterSpeaker.letter_for(c) ||
          Map.get(
            %{
              26 => "[",
              27 => "]",
              40 => "\u0027",
              12 => "-",
              51 => ",",
              52 => ".",
              57 => " ",
              28 => "\n"
            },
            c,
            ""
          )
      )

  defp vertical(%{edit: e} = s, dir) do
    lines = String.split(e.left, "\n")
    col = String.length(List.last(lines))
    first = hd(String.split(e.right, "\n", parts: 2))
    rest = String.length(first)

    cond do
      dir == -1 and col >= @cols ->
        move(s, -@cols)

      dir == 1 and col + rest >= (div(col, @cols) + 1) * @cols ->
        move(s, min(rest, @cols))

      dir == -1 and length(lines) > 1 ->
        prev = String.length(Enum.at(lines, -2))
        move(s, -col - 1 - max(0, rem(prev, @cols) - col))

      dir == 1 and String.contains?(e.right, "\n") ->
        following = Enum.at(String.split(e.right, "\n", parts: 3), 1)
        move(s, rest + 1 + min(rem(col, @cols), String.length(following)))

      true ->
        s
    end
  end

  defp move(%{edit: e} = s, n) do
    text = e.left <> e.right
    {left, right} = String.split_at(text, max(0, String.length(e.left) + n))
    %{s | edit: %{e | left: left, right: right}}
  end

  defp change(%{edit: e} = s, left) do
    cond do
      left == e.left -> s
      byte_size(left) + byte_size(e.right) > @limit -> %{s | message: "容量上限"}
      true -> %{s | edit: %{e | left: left, dirty: true}, message: "未保存"}
    end
  end

  def save(%{pending: p} = s) when p != "" do
    next = compose(s, "")
    if next.pending == "", do: save(next), else: next
  end

  def save(%{edit: %{dirty: true} = e} = s) do
    path = Path.join(s.dir, "#{s.selected}.txt")
    text = e.left <> e.right

    with true <- read(path) == s.notes[s.selected],
         :ok <- DurableFile.atomic_write(path, text) do
      %{
        s
        | order: [s.selected | List.delete(s.order, s.selected)],
          notes: Map.put(s.notes, s.selected, text),
          edit: %{e | dirty: false},
          message: "保存済み"
      }
    else
      false -> %{s | message: "外部変更・保存中止"}
      _ -> %{s | message: "保存失敗・再試行"}
    end
  end

  def save(s), do: s

  def touch(%{edit: nil, selected: id} = s, x, y) when y >= 420 and x in 513..683 do
    path = Path.join(s.dir, "#{id}.txt")

    cond do
      not is_binary(s.notes[id]) ->
        s

      s.delete != id ->
        %{s | delete: id}

      read(path) != s.notes[id] ->
        %{s | delete: nil, message: "外部変更"}

      true ->
        with :ok <- File.rm(path), :ok <- DurableFile.sync_parent(path) do
          init(s.dir)
        else
          _ -> %{init(s.dir) | message: "削除要確認"}
        end
    end
  end

  def touch(%{delete: id} = s, x, y) when not is_nil(id), do: touch(%{s | delete: nil}, x, y)

  def touch(%{edit: e} = s, x, y) when x in 355..509 and y < 58 and not is_nil(e) do
    if HelloKioskBrain.Handwrite.available?(),
      do: {:handwrite, save(%{s | conversion: nil})},
      else: %{s | message: "認識未設定"}
  end

  def touch(s, x, y) when x in 510..679 and y < 58, do: key(s, 56)
  def touch(%{edit: %{}} = s, x, y) when x >= 680 and y < 58, do: key(s, 111)
  def touch(%{edit: nil} = s, x, y) when y >= 420 and x in 342..683, do: s
  def touch(s, x, y) when y >= 420, do: key(s, Enum.at([105, 106, 42, 15, 158], div(x, 171), 158))

  def touch(%{edit: nil} = s, _, y) when y in 60..411 do
    case Enum.at(visible(s), div(y - 60, 44)) do
      nil -> s
      id -> key(%{s | selected: id, pending: ""}, 28)
    end
  end

  def touch(s, _, _), do: s

  def full(s) do
    {heading, body, buttons} = content(s)

    [
      Draw.clear(0x102030),
      label(20, 28, heading, 0x79DFCA),
      label(520, 28, @names[s.mode] <> " 切替", 0xFFD078),
      body,
      for({name, i} <- Enum.with_index(buttons), do: label(20 + i * 171, 450, name, 0xFFD078))
    ]
  end

  defp content(%{edit: nil} = s) do
    rows =
      for {id, i} <- Enum.with_index(visible(s)) do
        label(
          24,
          82 + i * 44,
          "#{id}   #{title(s.notes[id])}",
          if(id == s.selected, do: 0xFFD078, else: 0xFFFFFF)
        )
      end

    {"ノート    検索  #{String.slice(s.query <> s.pending, max(0, String.length(s.query <> s.pending) - 16), 16)}",
     [rows, label(685, 28, s.message, 0xFFD078)],
     ["前へ", "次へ", "", if(s.delete, do: "削除を確定", else: "削除"), "戻る"]}
  end

  defp content(%{edit: e} = s) do
    lines =
      (e.left <> s.pending <> "┃" <> e.right)
      |> String.split("\n")
      |> Enum.flat_map(fn line ->
        line
        |> String.graphemes()
        |> Enum.chunk_every(@cols)
        |> Enum.map(&Enum.join/1)
        |> then(fn rows -> if rows == [], do: [""], else: rows end)
      end)

    cursor =
      e.left |> String.split("\n") |> Enum.map(&div(String.length(&1), @cols)) |> Enum.sum()

    cursor = cursor + length(String.split(e.left, "\n")) - 1

    rows =
      for {line, i} <- Enum.with_index(Enum.slice(lines, max(0, cursor - 10), 11)),
          do: label(20, 78 + i * 31, line, 0xFFFFFF)

    info =
      case s.conversion do
        %{parts: parts, index: i} ->
          part = Enum.at(parts, i)

          [
            Draw.rect(0, 350, 854, 65, 0x102030),
            label(20, 367, String.slice(chosen(parts), 0, 38), 0xFFFFFF),
            label(
              20,
              398,
              "文節#{i + 1}  候補#{part.pos + 1}/#{length(part.cands)}  上下で選択  左右で文節  決定で確定",
              0xFFD078
            )
          ]

        _ ->
          []
      end

    {"ノート #{s.selected}    #{s.message}",
     [rows, info, label(370, 28, "手書き", 0xFFD078), label(690, 28, "再読込", 0xFFD078)],
     ["左", "右", if(e.upper, do: "ABC", else: "abc"), "保存", "保存して戻る"]}
  end

  defp label(x, y, t, color), do: Draw.text(x, y, :ml, :jp20, color, t)
end

defmodule HelloKioskBrain.HandwriteDemo do
  @moduledoc """
  手書き入力(段階 2: 1 行に続けて書くと文章になる)。

  下の広い欄に、タッチペンで左から続けて書く。ペンを離して少し待つと、字と字のすき間で 1 文字ずつに切って
  認識し、「いまの行」に 1 番目の候補を並べる。違っている字をタッチすると、その字の候補が出て差し替えられる。
  「確定」で上の文章に足して、欄を空ける。「保存」で文章を `/root/handwriting/notes.txt` に 1 行足す。

  画面(上から):

    * 文章(確定したもの)
    * いまの行(認識した字が 1 字ずつ箱で並ぶ。タッチで選ぶ)
    * 選んだ字の候補(10 個。タッチで差し替え)
    * 書く欄
    * ボタン

  文字の切り方(`segment/1`): 画を左端の順に見て、次の画の左端が、いまの文字の右端より「行の高さの #{10} %」以上
  右にあれば、そこで切る。同じ文字の中では、書いた順を保つ(Zinnia は筆順で見分ける)。
  左右に分かれる字(川、い、に)を広く書くと 2 文字に切れる。字の間を詰めすぎるとくっつく。

  認識は `Handwrite`(VM の外の常駐プログラム)に頼む。前に認識した文字は覚えておき、書き足したときは
  新しい文字だけを頼む。**1 画ずつ離して書く**(つなげて書くと当たらない)。

  キーボード(`key/3`): 英字のキーは小文字、「シフト」を押してから(または押したまま)で大文字。
  「記号」を押したままのキーは数字と記号(カーネルが数字・記号のキーコードに直して届ける。米国配列の並びで、
  シフトを足すと上段の記号)。空白、後退(1 字消す)、決定(確定)も使える。書きかけの行があるときは、
  その行を先に確定してから、打った字を足す(認識の途中なら終わるのを待つ)。
  """
  alias HelloKioskBrain.{Draw, Handwrite}

  @w 854
  @bg 0x101622
  @panel 0x1C2333
  @paper 0xF7F5EE
  @ink 0x1A1A1A
  @guide 0xDDD8C8
  # 文章
  @text_h 50
  # いまの行(1 字ずつの箱)
  @row_y 56
  @row_h 70
  @cell_w 64
  @cell_pitch 68
  @row_max 12
  # 選んだ字の候補
  @cand_y 132
  @cand_h 58
  @cand_w 78
  @cand_pitch 84
  # 書く欄
  @area_y 196
  @area_h 224
  @bar_y 426
  @btn_h 48
  # ペンを離してから認識を頼むまで(書き足しを待つ)
  @wait_ms 800
  # 文字を切るすき間(行の高さに対する割合、%)と、行の高さの下限
  @gap_pct 10
  @min_line_h 80
  @text_max 24
  @store "/root/handwriting/notes.txt"
  # キーコード(evdev)→ {そのまま, シフトつき}。英字は LetterSpeaker の表(機種ごとの差し替えに従う)
  @keys %{
    2 => {"1", "!"},
    3 => {"2", "@"},
    4 => {"3", "#"},
    5 => {"4", "$"},
    6 => {"5", "%"},
    7 => {"6", "^"},
    8 => {"7", "&"},
    9 => {"8", "*"},
    10 => {"9", "("},
    11 => {"0", ")"},
    12 => {"-", "_"},
    13 => {"=", "+"},
    26 => {"[", "{"},
    27 => {"]", "}"},
    39 => {";", ":"},
    40 => {"'", "\""},
    41 => {"`", "~"},
    43 => {"\\", "|"},
    51 => {",", "<"},
    52 => {".", ">"},
    53 => {"/", "?"},
    57 => {" ", " "}
  }
  @shift_keys [42, 54]
  # ボタン: {左端, 幅, 色, 名前, 動作}
  @buttons [
    {8, 150, 0x2E7D4F, "確定", :commit},
    {166, 130, 0x34405A, "1 字消す", :back},
    {304, 130, 0x34405A, "書き直す", :rewrite},
    {442, 130, 0x8A2A2A, "全部消す", :clear},
    {580, 120, 0x2E62D0, "保存", :save},
    {724, 122, 0x34405A, "戻る", :exit}
  ]

  def init(_now) do
    %{
      text: "",
      strokes: [],
      cur: nil,
      pending: [],
      due: nil,
      ref: nil,
      asked: [],
      groups: [],
      cache: %{},
      picked: %{},
      sel: nil,
      ms: nil,
      note: nil,
      shift: false,
      held: false,
      keybuf: ""
    }
  end

  def full(s), do: [Draw.clear(@bg), text_line(s), row(s), cand_row(s), area(s), toolbar(s)]

  @doc "ここまでに書いた文章(確定したもの+いまの行)。ワープロ(`WordDemo`)が、カーソルの位置に入れるのに使う。"
  def result(s), do: s.text <> line_text(s) <> s.keybuf

  # 描画ループ: たまった線分を描く / 文字に切って認識を頼む / 結果を受け取る
  def frame(s, now) do
    {cmds, s} = {Enum.reverse(s.pending), %{s | pending: []}}

    cond do
      s.ref != nil ->
        case Handwrite.take(s.ref) do
          nil ->
            {cmds, s, 30}

          {:ok, lists, ms} ->
            cache =
              Enum.zip(s.asked, lists)
              |> Enum.reduce(s.cache, fn {g, c}, acc -> Map.put(acc, g, c) end)

            s = %{s | ref: nil, asked: [], cache: cache, ms: ms, note: nil}
            {[cmds, row(s), cand_row(s)], s, 30}

          {:error, :superseded} ->
            {cmds, %{s | ref: nil, asked: []}, 30}

          {:error, why} ->
            s = %{s | ref: nil, asked: [], note: "認識できません(#{inspect(why)})"}
            {[cmds, row(s), cand_row(s)], s, 30}
        end

      s.due != nil and s.cur == nil and now >= s.due ->
        groups = segment(s.strokes)
        need = Enum.reject(groups, &Map.has_key?(s.cache, &1)) |> Enum.uniq()
        s = %{s | due: nil, groups: groups, sel: nil}

        s =
          if need == [],
            do: s,
            else: %{s | ref: Handwrite.request_many(need), asked: need, note: "認識中…"}

        {[cmds, row(s), cand_row(s)], s, 30}

      # 認識が済んだ: 待たせていたキーの字を、行を確定してから足す
      s.keybuf != "" and s.due == nil and s.cur == nil ->
        s = %{
          clear_area(s)
          | text: s.text <> line_text(s) <> s.keybuf,
            shift: s.shift,
            held: s.held
        }

        {[cmds, text_line(s), row(s), cand_row(s), area(s)], s, 30}

      true ->
        {cmds, s, 30}
    end
  end

  # --- キーボード ---

  @doc """
  キー。`{:ok, 状態, 描画}` か、扱わないキーは `:pass`(ランナーの既定 = 一覧へ戻る)。
  戻る(158)とホーム(1)だけを `:pass` にして、ほかの知らないキーは無視する(押し間違いで文章を失わない)。
  """
  def key(s, code, :up) when code in @shift_keys do
    s = %{s | held: false}
    {:ok, s, [text_line(s)]}
  end

  def key(s, _code, :up), do: {:ok, s, []}

  def key(s, code, :down) when code in @shift_keys do
    # 押したままなら続けて大文字。押して離したあとは、次の 1 字だけ(もう一度押すと取り消し)
    s = %{s | held: true, shift: not s.shift}
    {:ok, s, [text_line(s)]}
  end

  def key(_s, code, :down) when code in [1, 158], do: :pass

  def key(s, 14, :down) when s.keybuf != "",
    do: {:ok, %{s | keybuf: String.slice(s.keybuf, 0..-2//1)}, []}

  def key(s, 14, :down), do: button(s, :back)
  def key(s, 28, :down), do: button(s, :commit)

  def key(s, code, :down) do
    up? = s.shift or s.held

    ch =
      case {HelloKioskBrain.LetterSpeaker.letter_for(code), Map.get(@keys, code)} do
        {l, _} when is_binary(l) -> if up?, do: l, else: String.downcase(l)
        {_, {a, b}} -> if up?, do: b, else: a
        _ -> nil
      end

    if ch, do: type(%{s | shift: false}, ch), else: {:ok, s, []}
  end

  defp type(%{strokes: [], cur: nil} = s, ch) do
    s = %{s | text: s.text <> ch}
    {:ok, s, [text_line(s)]}
  end

  # 書きかけの行がある: 認識が済んでいれば行を確定して足す。途中なら待たせる(frame/2 が足す)
  defp type(s, ch) do
    if s.ref == nil and s.due == nil and s.cur == nil do
      s = %{clear_area(s) | text: s.text <> line_text(s) <> ch, held: s.held}
      {:ok, s, [text_line(s), row(s), cand_row(s), area(s)]}
    else
      due = if s.due, do: System.monotonic_time(:millisecond), else: nil
      s = %{s | keybuf: s.keybuf <> ch, due: due}
      {:ok, s, [text_line(s)]}
    end
  end

  @doc """
  画のリスト(書いた順)を、文字ごとの画のリストに分ける。戻り値は左から順の [[画, ...], ...]。
  """
  def segment([]), do: []

  def segment(strokes) do
    boxes = for {pts, i} <- Enum.with_index(strokes), do: {i, pts, bbox(pts)}
    top = boxes |> Enum.map(fn {_, _, {_, y0, _, _}} -> y0 end) |> Enum.min()
    bottom = boxes |> Enum.map(fn {_, _, {_, _, _, y1}} -> y1 end) |> Enum.max()
    gap = div(max(bottom - top, @min_line_h) * @gap_pct, 100)

    boxes
    |> Enum.sort_by(fn {_, _, {x0, _, _, _}} -> x0 end)
    |> Enum.reduce([], fn {_, _, {x0, _, x1, _}} = b, acc ->
      case acc do
        [{right, items} | rest] when x0 - right <= gap -> [{max(right, x1), [b | items]} | rest]
        _ -> [{x1, [b]} | acc]
      end
    end)
    |> Enum.reverse()
    # 同じ文字の中は、書いた順に戻す
    |> Enum.map(fn {_, items} ->
      items |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))
    end)
  end

  defp bbox(pts) do
    {xs, ys} = Enum.unzip(pts)
    {Enum.min(xs), Enum.min(ys), Enum.max(xs), Enum.max(ys)}
  end

  # --- ペン ---

  def pen(s, :down, x, y) when y >= @area_y and y < @area_y + @area_h,
    do: %{s | cur: %{pts: [{x, y}], last: {x, y}}, due: nil}

  def pen(s, :down, _x, _y), do: s
  def pen(%{cur: nil} = s, :move, _x, _y), do: s

  def pen(%{cur: cur} = s, :move, x, y) do
    {lx, ly} = cur.last
    nx = div(lx + x, 2) |> max(1) |> min(@w - 3)
    ny = div(ly + y, 2) |> max(@area_y + 1) |> min(@area_y + @area_h - 3)

    cond do
      abs(nx - lx) + abs(ny - ly) > 90 ->
        s

      abs(nx - lx) + abs(ny - ly) < 2 ->
        s

      true ->
        %{
          s
          | cur: %{pts: [{nx, ny} | cur.pts], last: {nx, ny}},
            pending: [seg(lx, ly, nx, ny) | s.pending]
        }
    end
  end

  def pen(%{cur: nil} = s, :up, _x, _y), do: s

  def pen(%{cur: cur} = s, :up, _x, _y) do
    pts = Enum.reverse(cur.pts)

    dot =
      if length(pts) == 1,
        do: [Draw.fcircle(elem(hd(pts), 0), elem(hd(pts), 1), 2, @ink)],
        else: []

    %{
      s
      | strokes: s.strokes ++ [pts],
        cur: nil,
        due: System.monotonic_time(:millisecond) + @wait_ms,
        pending: dot ++ s.pending
    }
  end

  # --- タップ ---

  def touch(s, x, y) when y >= @bar_y do
    case Enum.find(@buttons, fn {bx, bw, _, _, _} -> x >= bx and x < bx + bw end) do
      {_, _, _, _, :exit} -> :exit
      # ワープロから呼ばれたとき(embed)は、ここでは保存しない(文書の側で保存する)
      {_, _, _, _, :save} when is_map_key(s, :embed) -> {:ok, s, []}
      {_, _, _, _, act} -> button(s, act)
      nil -> {:ok, s, []}
    end
  end

  # いまの行: 字をタッチで選ぶ(もう一度で外す)
  def touch(s, x, y) when y >= @row_y and y < @row_y + @row_h do
    i = div(x - 8, @cell_pitch)

    if x >= 8 and i < min(length(s.groups), @row_max) and rem(x - 8, @cell_pitch) < @cell_w do
      s = %{s | sel: if(s.sel == i, do: nil, else: i)}
      {:ok, s, [row(s), cand_row(s)]}
    else
      {:ok, s, []}
    end
  end

  # 候補: 選んだ字を差し替える
  def touch(%{sel: sel} = s, x, y)
      when is_integer(sel) and y >= @cand_y and y < @cand_y + @cand_h do
    g = Enum.at(s.groups, sel)
    j = div(x - 8, @cand_pitch)

    case g && Enum.at(Map.get(s.cache, g, []), j) do
      c when is_binary(c) and x >= 8 and rem(x - 8, @cand_pitch) < @cand_w ->
        s = %{s | picked: Map.put(s.picked, g, c), sel: nil}
        {:ok, s, [row(s), cand_row(s)]}

      _ ->
        {:ok, s, []}
    end
  end

  def touch(s, _x, _y), do: {:ok, s, []}

  defp button(s, :commit) do
    s = %{clear_area(s) | text: s.text <> line_text(s), note: nil}
    {:ok, s, [text_line(s), row(s), cand_row(s), area(s)]}
  end

  # 書いたものがあれば右端の 1 文字ぶんの画を消す。無ければ文章の最後の 1 字を消す
  defp button(%{strokes: []} = s, :back) do
    s = %{s | text: String.slice(s.text, 0, max(String.length(s.text) - 1, 0))}
    {:ok, s, [text_line(s)]}
  end

  defp button(s, :back) do
    last = List.last(segment(s.strokes)) || []
    strokes = Enum.reject(s.strokes, &(&1 in last))

    s = %{
      s
      | strokes: strokes,
        groups: segment(strokes),
        sel: nil,
        cur: nil,
        pending: [],
        due: nil
    }

    {:ok, s, [row(s), cand_row(s), area(s)]}
  end

  defp button(s, :rewrite) do
    s = clear_area(s)
    {:ok, s, [row(s), cand_row(s), area(s)]}
  end

  defp button(s, :clear) do
    s = %{clear_area(s) | text: ""}
    {:ok, s, [text_line(s), row(s), cand_row(s), area(s)]}
  end

  # いまの行も含めて保存する(保存したら文章は空にする)
  defp button(s, :save) do
    text = s.text <> line_text(s)

    s =
      cond do
        text == "" ->
          %{s | note: "保存する文章がありません"}

        true ->
          File.mkdir_p(Path.dirname(@store))

          case File.write(@store, [stamp(), "\t", text, "\n"], [:append]) do
            :ok -> %{clear_area(s) | text: "", note: "保存しました(#{String.length(text)} 字)"}
            {:error, why} -> %{s | note: "保存できません(#{inspect(why)})"}
          end
      end

    {:ok, s, [text_line(s), row(s), cand_row(s), area(s)]}
  end

  defp clear_area(s),
    do: %{
      s
      | strokes: [],
        cur: nil,
        pending: [],
        due: nil,
        ref: nil,
        asked: [],
        groups: [],
        cache: %{},
        picked: %{},
        sel: nil,
        ms: nil,
        note: nil,
        shift: false,
        keybuf: ""
    }

  # いまの行の文字(差し替えたものを優先、まだ認識していない字は入れない)
  defp line_text(s),
    do: s.groups |> Enum.map(&char_of(s, &1)) |> Enum.reject(&is_nil/1) |> Enum.join()

  defp char_of(s, g), do: Map.get(s.picked, g) || List.first(Map.get(s.cache, g, []))

  # 機体の時計は UTC で動いている(タイムゾーンの設定が無い)。記録は、ほかの記録と同じ日本時間で書く
  defp stamp do
    {{y, mo, d}, {h, mi, _}} =
      :calendar.gregorian_seconds_to_datetime(
        :calendar.datetime_to_gregorian_seconds(:calendar.universal_time()) + 9 * 3600
      )

    :io_lib.format("~4..0B-~2..0B-~2..0B ~2..0B:~2..0B", [y, mo, d, h, mi])
    |> IO.iodata_to_binary()
  end

  # --- 描画 ---

  defp text_line(s) do
    shown =
      if String.length(s.text) > @text_max,
        do: "…" <> String.slice(s.text, -@text_max, @text_max),
        else: s.text

    [
      Draw.rect(0, 0, @w, @text_h, @panel),
      Draw.text(10, div(@text_h, 2), :ml, :jp12, 0x9FB4D0, "文章"),
      Draw.text(48, div(@text_h, 2), :ml, :jp28, 0xFFFFFF, shown <> "_"),
      if(s.shift or s.held,
        do: [
          Draw.rrect(@w - 66, 12, 58, 26, 6, 0xC98A1A),
          Draw.text(@w - 37, 25, :mc, :jp12, 0xFFFFFF, "大文字")
        ],
        else: []
      )
    ]
  end

  defp row(s) do
    cells =
      for {g, i} <- Enum.with_index(Enum.take(s.groups, @row_max)) do
        x = 8 + i * @cell_pitch
        c = char_of(s, g)

        color =
          cond do
            i == s.sel -> 0xFFC400
            Map.has_key?(s.picked, g) -> 0x2E7D4F
            true -> 0x34405A
          end

        [
          Draw.rrect(x, @row_y + 2, @cell_w, @row_h - 6, 8, color),
          Draw.text(
            x + div(@cell_w, 2),
            @row_y + div(@row_h, 2) - 1,
            :mc,
            :jp40,
            if(i == s.sel, do: 0x101622, else: 0xFFFFFF),
            c || "…"
          )
        ]
      end

    hint =
      cond do
        s.groups == [] ->
          Draw.text(
            12,
            @row_y + div(@row_h, 2),
            :ml,
            :jp16,
            0x9FB4D0,
            "下の欄に、左から続けて書いてください(1 画ずつ離して。字と字の間は少し空ける)"
          )

        length(s.groups) > @row_max ->
          Draw.text(@w - 8, @row_y + 10, :tr, :jp12, 0xFFC400, "+#{length(s.groups) - @row_max}")

        true ->
          []
      end

    [Draw.rect(0, @row_y, @w, @row_h, @bg), cells, hint]
  end

  defp cand_row(s) do
    g = is_integer(s.sel) && Enum.at(s.groups, s.sel)

    body =
      cond do
        g ->
          for {c, j} <- Enum.with_index(Map.get(s.cache, g, [])) do
            x = 8 + j * @cand_pitch

            [
              Draw.rrect(x, @cand_y + 2, @cand_w, @cand_h - 6, 8, 0x2E62D0),
              Draw.text(
                x + div(@cand_w, 2),
                @cand_y + div(@cand_h, 2) - 1,
                :mc,
                :jp32,
                0xFFFFFF,
                c
              )
            ]
          end

        s.note ->
          Draw.text(12, @cand_y + div(@cand_h, 2), :ml, :jp20, 0xFFC400, s.note)

        s.groups != [] ->
          ms = if s.ms, do: "  認識 #{s.ms} ミリ秒", else: ""

          Draw.text(
            12,
            @cand_y + div(@cand_h, 2),
            :ml,
            :jp16,
            0x9FB4D0,
            "#{length(s.groups)} 字  違う字はタッチして候補から選ぶ ・ よければ「確定」#{ms}"
          )

        true ->
          []
      end

    [Draw.rect(0, @cand_y, @w, @cand_h, @bg), body]
  end

  defp area(s) do
    base = @area_y + @area_h - 40

    [
      Draw.rect(0, @area_y, @w, @area_h, @paper),
      Draw.line(8, base, @w - 9, base, @guide),
      Draw.line(8, @area_y + 40, @w - 9, @area_y + 40, @guide),
      Draw.text(
        @w - 12,
        @area_y + 20,
        :mr,
        :jp12,
        0xA8A290,
        "キー: 英字 / シフト = 大文字 / 記号を押したまま = 数字・記号"
      ),
      for(pts <- s.strokes, do: stroke_cmds(pts))
    ]
  end

  defp toolbar(s) do
    embed? = Map.has_key?(s, :embed)

    [
      Draw.rect(0, @bar_y - 6, @w, 480 - @bar_y + 6, @panel),
      for {x, w, color, label, act} <- @buttons, not (embed? and act == :save) do
        label = if embed? and act == :exit, do: "文書へ", else: label

        [
          Draw.rrect(x, @bar_y, w, @btn_h, 10, color),
          Draw.text(x + div(w, 2), @bar_y + div(@btn_h, 2), :mc, :jp24, 0xFFFFFF, label)
        ]
      end
    ]
  end

  defp stroke_cmds([{x, y}]), do: Draw.fcircle(x, y, 2, @ink)

  defp stroke_cmds(pts),
    do:
      for([{x1, y1}, {x2, y2}] <- Enum.chunk_every(pts, 2, 1, :discard), do: seg(x1, y1, x2, y2))

  # 太さ 3 px の線(縦横にずらした 3 本)
  defp seg(x1, y1, x2, y2),
    do: [
      Draw.line(x1, y1, x2, y2, @ink),
      Draw.line(x1 + 1, y1, x2 + 1, y2, @ink),
      Draw.line(x1, y1 + 1, x2, y2 + 1, @ink)
    ]
end

defmodule HelloKioskBrain.Romaji do
  @moduledoc "ノートのローマ字入力。変換表は hello_kiosk_brain の WordDemo（3c50c52）から移植。"
  @kana_punct %{"," => "、", "." => "。", "-" => "ー", "[" => "「", "]" => "」"}

  # --- ローマ字 → ひらがな の表 ---
  @vowels ~w(a i u e o)
  @romaji (
            rows = [
              {"", ~w(あ い う え お)},
              {"k", ~w(か き く け こ)},
              {"s", ~w(さ し す せ そ)},
              {"t", ~w(た ち つ て と)},
              {"n", ~w(な に ぬ ね の)},
              {"h", ~w(は ひ ふ へ ほ)},
              {"m", ~w(ま み む め も)},
              {"r", ~w(ら り る れ ろ)},
              {"g", ~w(が ぎ ぐ げ ご)},
              {"z", ~w(ざ じ ず ぜ ぞ)},
              {"d", ~w(だ ぢ づ で ど)},
              {"b", ~w(ば び ぶ べ ぼ)},
              {"p", ~w(ぱ ぴ ぷ ぺ ぽ)},
              {"y", ~w(や い ゆ いぇ よ)},
              {"w", ~w(わ うぃ う うぇ を)},
              {"x", ~w(ぁ ぃ ぅ ぇ ぉ)},
              {"l", ~w(ぁ ぃ ぅ ぇ ぉ)},
              {"f", ~w(ふぁ ふぃ ふ ふぇ ふぉ)},
              {"ts", ~w(つぁ つぃ つ つぇ つぉ)},
              {"th", ~w(てゃ てぃ てゅ てぇ てょ)},
              {"dh", ~w(でゃ でぃ でゅ でぇ でょ)}
            ]

            # 拗音: {つづり, もとのかな, い段をそのままにするか}
            you = [
              {"ky", "き", false},
              {"sy", "し", false},
              {"ty", "ち", false},
              {"ny", "に", false},
              {"hy", "ひ", false},
              {"my", "み", false},
              {"ry", "り", false},
              {"gy", "ぎ", false},
              {"zy", "じ", false},
              {"jy", "じ", false},
              {"dy", "ぢ", false},
              {"by", "び", false},
              {"py", "ぴ", false},
              {"sh", "し", true},
              {"ch", "ち", true},
              {"j", "じ", true}
            ]

            small = ~w(ゃ ぃ ゅ ぇ ょ)

            base = for {c, ks} <- rows, {v, k} <- Enum.zip(~w(a i u e o), ks), do: {c <> v, k}

            yo =
              for {c, k, plain_i} <- you, {v, sm} <- Enum.zip(~w(a i u e o), small) do
                {c <> v, if(plain_i and v == "i", do: k, else: k <> sm)}
              end

            extra = [
              {"nn", "ん"},
              {"n'", "ん"},
              {"xtu", "っ"},
              {"ltu", "っ"},
              {"xya", "ゃ"},
              {"xyu", "ゅ"},
              {"xyo", "ょ"},
              {"lya", "ゃ"},
              {"lyu", "ゅ"},
              {"lyo", "ょ"},
              {"xwa", "ゎ"},
              {"va", "ヴァ"},
              {"vi", "ヴィ"},
              {"vu", "ヴ"},
              {"ve", "ヴェ"},
              {"vo", "ヴォ"}
            ]

            Map.new(base ++ yo ++ extra)
          )
  # 表のつづりの、途中までの形(続きを待つかどうかの判定)
  @prefixes for {k, _} <- @romaji,
                n <- 1..(byte_size(k) - 1)//1,
                into: MapSet.new(),
                do: binary_part(k, 0, n)

  def feed(mode, pending, ""), do: {script(mode, if(pending == "n", do: "ん", else: pending)), ""}

  def feed(mode, pending, c) do
    buf = pending <> c

    {out, rest} =
      cond do
        Map.has_key?(@romaji, buf) ->
          {@romaji[buf], ""}

        MapSet.member?(@prefixes, buf) ->
          {"", buf}

        pending == c and c not in @vowels and c != "" ->
          {"っ", c}

        true ->
          prefix = if pending == "n", do: "ん", else: pending

          if MapSet.member?(@prefixes, c),
            do: {prefix, c},
            else: {prefix <> Map.get(@romaji, c, Map.get(@kana_punct, c, c)), ""}
      end

    {script(mode, out), rest}
  end

  defp script(:kata, text),
    do:
      for(<<cp::utf8 <- text>>,
        into: "",
        do: <<if(cp in 0x3041..0x3096, do: cp + 0x60, else: cp)::utf8>>
      )

  defp script(_, text), do: text
end

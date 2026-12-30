defmodule HelloKioskBrain.DemoMenu do
  @moduledoc "デモ一覧の配置とタッチ・物理キーの選択規則。"
  @demo_card_w 262
  @demo_card_h 62
  @demo_cards [
    %{id: :moving_icons, title: "Moving Icons", desc: ["LovyanGFX の動くアイコン"], color: 0x50DC78},
    %{id: :papapa, title: "パパパの二重唱", desc: ["魔笛より 男女の二重唱"], color: 0xFFA500},
    %{id: :flight, title: "フライト", desc: ["フライトシミュレータの計器"], color: 0x5AB0FF},
    %{id: :spectrum, title: "スペクトラム", desc: ["マイクの音を周波数で見る"], color: 0xFF6A8A},
    %{id: :talk, title: "おしゃべり時計", desc: ["キャラが時刻を話す"], color: 0xFFB0C8},
    %{id: :world, title: "世界時計", desc: ["昼と夜の世界地図"], color: 0x6AD0A0},
    %{id: :calendar, title: "カレンダー", desc: ["日付別メモ・予定"], color: 0x7FC8F0},
    %{id: :stars, title: "プラネタリウム", desc: ["東京の星空を早回し"], color: 0xA08CFF},
    %{id: :memo, title: "お絵描きメモ", desc: ["ペンで手書き・自動で保存"], color: 0xF0E68C},
    %{id: :handwrite, title: "手書き入力", desc: ["ペンで書いた文字を認識"], color: 0xB8E08C},
    %{id: :word, title: "ワープロ", desc: ["文章を書いて保存・読み出し"], color: 0xE8C8A0},
    %{id: :midi, title: "MIDI 再生", desc: ["花のワルツ(全曲 7 分)"], color: 0x7FD8FF},
    %{id: :video, title: "動画", desc: ["/root/video の動画を再生"], color: 0xFFD27F},
    %{id: :camera, title: "カメラ", desc: ["ネットワークカメラの静止画"], color: 0x8FD3FF},
    %{id: :touch, title: "タッチ/キー/QR", desc: ["タッチ・キー・QR リーダー"], color: 0xC0C0C0}
  ]

  def cards, do: @demo_cards
  def restore(i) when is_integer(i) and i >= 0 and i < length(@demo_cards), do: i
  def restore(_), do: 0

  def rect(i),
    do:
      {16 + rem(i, 3) * (@demo_card_w + 15), 50 + div(i, 3) * (@demo_card_h + 5), @demo_card_w,
       @demo_card_h}

  # 選択の移動(i == n は「クレジット」ボタン)。
  def move(i, code) do
    n = length(@demo_cards)
    cols = 3

    cond do
      code == 103 and i == n -> n - 1
      code == 103 and i >= cols -> i - cols
      code == 108 and i < n -> if(i + cols < n, do: i + cols, else: n)
      code == 105 and i == n -> n - 1
      code == 105 and rem(i, cols) > 0 -> i - 1
      code == 106 and i == n - 1 -> n
      code == 106 and i < n - 1 and rem(i, cols) < cols - 1 -> i + 1
      true -> i
    end
  end
end

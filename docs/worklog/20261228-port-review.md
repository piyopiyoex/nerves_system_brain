# 2026-12-28 PW-SH6 向け移植差分の再調査

[初回の棚卸し](20261222-feature-port-inventory.md)を補う。対応範囲と受入条件は[移植設計](../feature-port-design.md)にまとめた。以下はローカルのソース調査で、移植先での動作確認は含まない。

## 比較範囲

移植先は `nerves_system_brain` の `9c499b2`。移植元 `hello_kiosk_brain` で次のコマンドを実行すると、前回の基準からの変更と別ブランチの候補を確認できる。別ブランチには充電制御の変更も混在するため、機能単位で取り込む。

```sh
git log --oneline 55dffd7..071eafb -- lib
git diff --stat 071eafb...3c50c52 -- lib src
git diff --stat 071eafb...06aaeec -- lib src
git ls-tree -rl 06aaeec -- priv/handwriting priv/kkc
```

## feature/lid-tablet-mode の 3 件

- `a12eaa3` の TouchWatch は測定が 15 回残った例を記録している。移植先の `touch_watch.ex` は 3 秒ごとに監視し、同じ兆候を 2 回確認して 1 回書き込む。この状態が続けば 15 回で約 90 秒かかり得る。これは見積もりで、現機の復旧時間は未測定。移植元の 20 ms 間隔・最大 48 回は試験条件の候補とする。タイマーで毎回状態を読み直し、対象チャネルの変化、IRQ の進行、読み書き失敗、上限到達で反復を止める。終了理由と試行数を残し、入力復帰は別に確認する。
- `98e491c` の LidWatch は端子と姿勢の不一致を連続で確認する。移植先の `input.ex` と `src/input_switches.c` は既に初期化、EV_SW 通知、イベント欠落後に EVIOCGSW で再取得する。通知自体が来ない場合と、カーネルの保持値も古い場合を分けて試す。後者は同じ問い合わせだけでは判別できない。端子の照合は対象機種と DTB を確認し、まず観測に限る。電源キー抑止への影響も検証する。
- `08bab27` は機体の呼び名をホームに表示する。移植先では任意の短い名前を使い、未設定なら「未設定」とする案。診断出力は項目を明示し、CPU 番号、入力内容、接続先 URL、無線設定を含めない。

## 別ブランチからの移植単位

| 参照 | 切り出せる部分 | 後で判断する部分 |
|---|---|---|
| feature/google-calendar-demo `06aaeec` | CalDemo の日付操作と `src/calendar/icsparse.c` を分ける。ホストで小さな ICS を解析し、未対応の繰り返しや不明な時間帯の印も確認する。 | CalSync は明示設定時のみ。通信時間・取得量・展開数に上限を設ける。失敗時は最終同期日時を示し、接続先の変更や削除で旧予定を隠す。非公開 URL は端末内だけに置き、ログにも出さない。 |
| feature/handwriting-input `3c50c52` | WordDemo の編集・保存と物理キー操作を先行する。既存の MemoDemo とは保存先を分ける。 | Handwrite と Kkc は別々のビルド設定にする。Port の終了・時間切れ・画面遷移後の遅延応答を試し、変換中も操作を受け付ける。 |

`06aaeec` の Git オブジェクトでは認識モデルが 6,850,316 bytes、Anthy 辞書が 20,251,400 bytes。合計約 25.8 MiB は素材の非圧縮サイズで、firmware の増分や実行時メモリは未測定。各素材の出典、生成手順、再配布条件を確認し、機能なし・各単体・両方の構成で rootfs の空き、待機時メモリ、初回応答を比較する。無効時は最終イメージに素材と helper が含まれないことも検査する。

## 現行機能で先に補う試験

- `MemoDemo.load/0` はファイルがない場合と読み取り失敗の両方で空の状態を返す。後で書き込みだけ成功すると、先頭から書いて切り詰める可能性がある。読取エラーを注入し、再読込成功まで元ファイルの内容が変わらないことを試す。
- `RuntimeHistory` が保存する入力統計は直近 256 件全体の件数と中央値、P95。新規計測の方向・時期別統計は ETS にあり、更新をまたげない。比較用には明示操作で集計値と条件だけを保存する。物理入力と IEx 注入の区別は現在自動化されていないため、条件不明の記録は自動判定から外す。

## 2026-12-29 ノートの初版

移植元 3c50c52 の WordDemo の操作を参照し、8冊の固定枠と見出し検索を実装した。[操作と保存先](../../examples/hello_kiosk/README.md#ノート)を参照。examples/hello_kiosk で mix format --check-formatted と mix test（198件）が成功した。途中挿入、改行、上下移動、検索、再読込、外部変更、不正な文字、容量超過を確認した。既存 System で BRAIN_KIOSK_CHARGER_CONTROL=1 BRAIN_KIOSK_RTC=0 mise exec -- just kiosk-firmware と mise exec -- just kiosk-check が成功した。System の再構築、CI、実機での編集と自動保存は未確認。

### ローマ字入力と文書一覧

移植元 3c50c52 の WordDemo からローマ字変換表を移植した。入力途中の子音は別に保持し、保存や入力モード切替時に末尾の n を「ん」または「ン」にする。既存のキー設定を使い、かな・カナで見出しを検索できる。文書一覧は更新日時順とし、削除の確定時に内容を再照合する。

ホストで書式検査と全201件が成功した。本体診断の試験で非同期送信直後の集計が空になることがあったため、送信先の処理を待ってから比較するようにした。seed 219908 でも全件成功した。既存 System に BRAIN_KIOSK_CHARGER_CONTROL=1 BRAIN_KIOSK_RTC=0 を指定し、just upload による firmware ビルドと just kiosk-check が成功した。

USB NCM 接続の PW-SH6 に UUID `286690b9-3093-50b3-29f0-a9364da8a17d` を転送した。Valid、充電制御有効、RTC 書き込み無効を確認した。ノート用ディレクトリが存在しないことを確認後、SSH からキー104とタッチ (310,275) でノートを開いた。キー 28,56,37,30,49,30,56,37,30,49,30 を送り「かなカナ」を入力した。未保存から保存済みへの変化と 1.txt の内容を照合し、一覧を閉じて再度開き「か」で検索して本文を確認した。削除確認中にファイルの一致を再確認し、2回目のタッチで試験文書を削除した。空の word ディレクトリを残しホームへ戻した。物理入力、液晶の目視、保存後の再起動、給電条件、SD 型番、boot bundle revision は未確認。

## 2026-12-29 任意入力、予定同期、応答比較

移植元 `hello_kiosk_brain` の `3c50c52` にある Handwrite、HandwriteDemo、Kkc を利用した。外部実行ファイルの生成元は移植元の `scripts/build_hwrecog.sh` と `scripts/build_kkconv.sh`。実行ファイル、認識モデル、辞書は追加していない。[入力と同期の設定](../../examples/hello_kiosk/README.md#任意の日本語入力)と[応答比較の手順](../feature-port-design.md#起動直後の応答を調べる)を参照。

`examples/hello_kiosk` で `mise exec -- mix format --check-formatted` と `mise exec -- mix test`（206件）が成功した。候補の確定、表記の異なる見出し検索、取得処理を差し替えた同期失敗・接続先変更、比較対象の絞り込みを確認した。

既存 System でリポジトリ直下の `BRAIN_KIOSK_CHARGER_CONTROL=1 BRAIN_KIOSK_RTC=0 mise exec -- just kiosk-firmware` と `mise exec -- just kiosk-check` が成功した。今回の変更は外部入力ヘルパーを含めずビルドした。実サーバーとの通信、System 再構築、CI、PW-SH6 への転送と実機確認は未実施。

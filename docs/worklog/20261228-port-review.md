# PW-SH6 の移植差分と実機検証（2026-12-28〜29）

[初回の棚卸し](20261222-feature-port-inventory.md)を補う。対応範囲と受入条件は[移植設計](../feature-port-design.md)にまとめた。前半は移植元の調査、後半は移植先での検証記録。操作方法は[アプリの README](../../examples/hello_kiosk/README.md)を参照。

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

## 2026-12-29 検証した firmware

| 変更 | 転送先 | 確認結果 |
|---|---|---|
| 標準構成の再ビルド | 転送なし | CA 144件を確認 |
| 充電制御を有効にした端末用構成 | B | ノート、予定、入力計測を確認。タッチ復帰の不具合を検出 |
| タッチ復帰修正 | A | 合成入力と利用者のタップで復帰を確認 |
| 時計設定と PC 時刻照合 | B | USB 再接続後の補正と設定画面の復帰を確認 |

### ホスト試験と標準構成

対象は `66f1a99`。リポジトリ直下で `mise exec -- just app-check`、`mise exec -- tools/check.sh`、`mise exec -- tools/check_fwup.sh` が成功した。`examples/hello_kiosk` で `mise exec -- mix test --seed 0 --warnings-as-errors` も成功し、ホスト試験は両回とも206件が通った。

- 既存の `o/brain/.config` では `BR2_PACKAGE_CA_CERTIFICATES` が無効だった。`nerves_defconfig` は有効なので、`mise exec -- just local-build` で既存の出力を更新し、`mise exec -- just kiosk-firmware` と `mise exec -- just kiosk-check` を実行した。いずれも成功した。クリーンビルドは未実施。
- 標準構成の firmware UUID は `be210a44-add2-5193-04cf-72705990b77f`。`.fw` の `data/rootfs.img` から `debugfs` で取り出した `/etc/ssl/certs/ca-certificates.crt` は Buildroot の target と一致し、証明書は144件だった。
- ホストで CalendarSync のモジュール名と CA ファイルのパスだけを変更した一時コピーを使った。ローカル CA が署名した localhost 用証明書で Python の HTTPS サーバーを起動し、終日予定の取得と日別表示用データを確認した。HTTP 302、128 KiB 超、IP アドレス指定によるホスト名不一致は拒否された。外部の予定配信サービスは未確認。
- USB NCM 接続の PW-SH6 は旧版 `286690b9-3093-50b3-29f0-a9364da8a17d`（Valid）。SSH で開蓋、入力準備完了、表示要求と適用値がともに active であることを確認した。上記の CA ファイルと CalendarSync はなかった。`mise exec -- just clock-status` でホストとの差は −247 秒、NTP 未同期、RTC 未設定。時刻変更と OTA は行っていない。新版の実機動作、給電条件、SD 型番、boot bundle revision は未確認。

## 2026-12-29 PW-SH6 への転送と動作確認

同じ `66f1a99` で接続中の機体の設定を維持するため、`BRAIN_KIOSK_CHARGER_CONTROL=1 BRAIN_KIOSK_RTC=0 mise exec -- just kiosk-firmware` で再生成した。`just kiosk-check` と `just upload-preflight` が成功し、rootfs の CA 144件は System と一致した。`just local-env` の環境で `mix upload 172.31.85.213 --firmware _build/brain_dev/nerves/images/hello_kiosk_brain.fw` を実行した。USB NCM 経由で A から B に切り替わり、B の UUID は `e7f15efd-e25b-5263-a816-64a1d0c4a0bf`。両スロットの validated は 1。充電制御有効、RTC 書き込み無効、CA ファイル 216,590 bytes を確認した。

- SSH から Kiosk に合成入力を送った。カレンダーでキー110を2回使い、URL 未設定の予定画面を開いて再読込し、エラー0件を確認した。別途端末の一時ディレクトリで取得関数を差し替え、終日予定、取得失敗後の再利用、URL 変更後の非表示を確認した。
- 空のノート一覧から「カナ」を入力し、手書き未設定の案内と自動保存を確認した。開き直して「かな」で検索し、保存内容を照合した。試験文書だけを確認操作で削除し、空の一覧とホームへの復帰を確認した。
- `InputLag.start_measurement/0` の後、`{:timed_input, System.system_time(:microsecond), {:key, code, :down}}` でキー15と1を交互に送り、各回の状態取得後に次を送った。InputLag 開始から180秒未満の集計は一時ディレクトリに保存し、同じ集計で比較処理を確認した。異なる版の性能比較は行っていない。

| InputLag 開始後 | 方向 | 件数 | 中央値 ms | P95 ms | 300 ms 以上 |
|---|---|---:|---:|---:|---:|
| 180秒未満 | ホーム → タッチ | 21 | 167 | 267 | 1 |
| 180秒未満 | タッチ → ホーム | 21 | 214 | 312 | 3 |
| 180秒以降 | ホーム → タッチ | 21 | 112 | 278 | 1 |
| 180秒以降 | タッチ → ホーム | 21 | 251 | 304 | 2 |

再起動後の時計はホストより279秒遅れ、NTP 未同期、RTC 未設定。時刻は変更していない。物理入力、液晶表示、外部 HTTPS 通信、認識モデルと辞書を使う入力、実際の充電電流、給電条件、SD 型番、boot bundle revision は未確認。

## 2026-12-29 物理操作と任意機能の追加試験

上記と同じ PW-SH6、slot B、USB NCM 接続で実施。Linux は `6.1.70-pwsh6-port`、SD のデバイス名は `ASTC`（30,535,680 セクター）。`/` は ext4 ro、`/root` は p4 ext4 rw。浅い standby 中も SSH が応答し、表示の要求と適用はともに standby だった。TouchWatch は観測時点で203回確認し、復旧要求0回、エラーなし。異常からの復旧は未確認。

- 利用者が物理キーでホームとタッチ画面を往復し、四隅のタッチ、閉蓋時の消灯と開蓋時の復帰を確認した。ノートも概ね良好との報告。ノート画面での計測結果は下記を参照。
- 端末の一時ディレクトリに CalendarSync のモジュール名と CA パスを変更した試験用コピーを置いた。USB NCM のホスト側アドレスを SAN とする試験証明書で ICS を配信した。試験 CA で終日予定を取得し、HTTP 302 と128 KiB 超の応答を拒否した。同じサーバーへの接続は標準 CA で失敗し、試験 CA では再度成功した。外部インターネットへの経路はなかった。
- 移植元 `3c50c52` の hwrecog、kkconv、handwriting-ja.hwq、anthy.dic を一時転送し、両端で SHA-256 を照合した。モジュール名と参照先を変えた Handwrite と Kkc で、横線と十字の合成座標をまとめて渡すと第1候補は順に「一」「十」（合計636 ms）。「かな」の候補に「仮名」を確認した。ホストでは `MIX_APP_PATH` を一時ディレクトリに設定し、`make input-helpers` の指定なし、片方ずつ、両方の4構成で実行権限、ファイル一致、無効時の除去を確認した。
- 試験用モジュールを停止・削除し、端末の一時ファイルとディレクトリを削除した。通常 firmware は両ヘルパーを含まない。実際のペン入力から候補を確定する一連の操作は未確認。

### ノートの応答と消灯後の入力

- タブレット姿勢でタッチが動作し、物理キー入力が抑止されることを利用者が確認した。
- 通常表示中のノート内の物理キー操作35件は中央値137 ms、P95 は642 ms。300 ms 以上の3件は全体が642、721、538 ms、待ちが498、586、391 ms。ファイル転送などと同じ時間帯を含む。入力内容は収集していない。
- 一時ファイルに16バイトの行を512行書き、8 KiB の上限で追記が拒否されることと、1文字削除後の同じ長さの編集を保存して再読み込めることを確認した。`WordDemo.full/1` は250、237、315 ms。描画処理を含めず、長文の画面構築だけで時間がかかる。試験ファイルは削除した。
- 消灯後にタッチで復帰しないと利用者から報告があった。端末は開蓋、タッチ復帰有効、表示要求と適用値が standby で、タッチ通知が繰り返し届いていた。消灯中のペン通知で立てた `swallow_touch` が、復帰判定に必要な最後のタッチ通知まで破棄していた。
- `test/input_restart_test.exs` にペン押下・移動・解放・タッチの順で通知する試験を追加した。修正前は standby のままで失敗した。復帰を判定してから画面操作を抑止するように変更し、`examples/hello_kiosk` で `mise exec -- mix format --check-formatted` と `mise exec -- mix test --warnings-as-errors`（207件）が成功した。

### タッチ復帰修正版の実機確認

`66f1a99` に上記の修正と試験を加え、充電制御有効・RTC 書き込み無効で再ビルドした。`just kiosk-check` と `just upload-preflight` の成功後に USB NCM 経由で転送した。slot A の UUID は `26d40ede-fa5d-59bd-f28d-149e0ce2165c`。A、B ともに validated。開蓋、充電制御有効、RTC 書き込み無効、STR 無効を確認した。

1. 合成入力でデモ一覧を開き、電源短押し相当の通知で消灯した。座標 (100, 275) でペン押下・移動・解放・タッチを送ると、一覧のまま表示が active に戻った。表示適用エラーなし。同じ操作をもう一度送るとカレンダーが開いた。ホームへ戻した。
2. 利用者が消灯後の実際のタップで画面が復帰することを確認した。端末の計測でも standby 中のタッチでホームから別画面に移動せず、表示は active になった。この1件は645 ms で、通常表示中の応答とは区別する。
3. 利用者もデモ一覧で電源を短押しし、カレンダーの位置を1回タップすると一覧に復帰し、2回目にカレンダーが開くことを確認した。予定とメモの画面遷移についても報告があり、集計で予定との往復2回、メモとの往復4回を確認した。本文や選択日の目視結果は未確認。

## 2026-12-29 USB での時計合わせ

GitHub Actions [run 52414664429](https://github.com/piyopiyoex/nerves_system_brain/actions/runs/52414664429) は全5項目が成功し、System ビルドは55分29秒だった。対象は `66f1a99` で、タッチ復帰と時計の追加修正は含まない。

- USB NCM だけの端末は外部 NTP サーバーへの経路がなく、PC は同期済みだった。[時計合わせ](../getting-started.md)の監視コマンドと、カレンダーから時計設定を開く操作を追加した。ホストで `mise exec -- mix test --warnings-as-errors`（209件）、リポジトリ直下で `mise exec -- tools/check.sh` に成功した。Just 1.40.0 の `just --unstable --fmt --check` は変更前と同じ既存箇所で差分が出た。
- タッチ復帰修正と同じビルド設定・検査手順で再転送した。PW-SH6 の slot B は UUID `38ca2cef-4f0b-5feb-e89b-a3bba60f5739`、両スロットとも validated。充電制御有効、RTC 書き込み無効。
- 再起動中に `timeout 85s mise exec -- just clock-watch` を開始した。初回 SSH 接続はタイムアウトし、再試行で PC との時刻差は0秒になった。合成入力で12月30日を選び、時計設定をキャンセルして選択日が変わらないことと、PC 照合済みの状態を確認した。手動設定を適用し、手動設定済みに変わることを確認した。最後に `just clock-sync-linux` で再度差を0秒にした。NTP は未同期、RTC は未設定のまま。監視コマンドは終了した。

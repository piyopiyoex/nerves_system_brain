# tty1 への本体キー入力を止める

## 目的

移植元 `hello_kiosk_brain` の `b7081de` に合わせ、Kiosk のキー操作が Linux 仮想コンソール上の IEx にも届くことで、
IEx の行編集や補完が走る状況を解消する。Kiosk が読む `/dev/input` は変更しない。

## 実装

- `kbdoff` は `KDSKBMODE` で `/dev/tty1` のキー入力を止める。`on` は `K_UNICODE`、`get` は現在の mode を表示する。
- Kiosk の Brain target 起動時に `kbdoff off` を呼ぶ。helper の失敗はログに記録し、アプリ起動は続ける。
- `/root/kbd_console` が存在する場合は自動無効化を省略する。既に起動した Kiosk では SSH/IEx から helper の `on` を実行できる。
- `off` の適用対象は `tty1` だけ。再起動では kernel の初期 mode に戻るため、次の Kiosk 起動でもキーを IEx に渡す場合は marker を置く。

## 確認状況

コードと Buildroot/Nerves target 用の Makefile 配線を追加した。CI run #207 は全5 job が成功し、host test、clean System build、model-specific boot bundle、firmware package checks を確認した。

2026-12-26、既存の local System artifact と `nerves-env-helper.sh` を使い、充電 opt-in と backlight を有効にした target firmware を作成した。標準 `just kiosk-firmware` wrapper は `Mix` の TCP filesystem lock が `:eperm` となり `local-env` 内で失敗したため、同じ env helper を source して `mix firmware` を直接実行した。ARM helper を含む firmware build は成功した。

その firmware を PW-SH6 へ OTA し、SSH 再接続後に firmware の検証済み状態、Kiosk process、charging opt-in と80 mA要求を確認した。`/root/kbd_console` がない起動では `kbdoff get` が `4` (K_OFF) を返した。SSH/IEx から `on` を実行すると mode `3` (K_UNICODE)、続けて `off` を実行すると mode `4` に戻った。

marker の両経路も再起動して確認した。`/root/kbd_console` を作成して `on` にした後の起動では marker が残り、mode `3` のまま、`KbdConsole: tty1 keyboard input left enabled` が記録された。marker を削除して `off` に戻した後の起動では mode `4` となり、`KbdConsole: tty1 keyboard input disabled (mode 4)` が記録された。最後は marker なし、mode `4`。

SelfUpdate の HTTP library preload は RingLogger の `SelfUpdate: HTTP libraries ready` で確認した。ユーザーは mode 4 で物理ナビゲーションキーが Kiosk で動作したと報告した。IEx に文字が混入しないことは別途観測していない。

## ユーザーの物理操作後の入力・先読み状態

ユーザー報告でナビゲーションキーは Kiosk で動作し、電源キー、蓋、タブレット姿勢、通常姿勢の操作も上記のとおり機能した。IEx readback の `InputLag.stats/0` は `%{n: 14, slow: 7, max_ms: 665}`。最新起動の `/root/input_lag.log` には7件の300 ms以上の遅延があり、キー処理は計360〜663 ms（wait 1〜2 ms）、タッチ処理は計175〜341 ms（wait 36〜180 ms）。起動後約180秒の `boot_load.log` header は `n=0, slow=0` で、その後の操作で記録された。キー遅延は Kiosk handler の処理時間が大半だが、描画は同期 `Native.render/1` を通るため候補に留め、原因は未特定。画面操作は成功したが、入力応答の改善は確認できていないため、原因を特定するまでは遅延解消済みと扱わない。

追試のため、遅い入力を処理している間に `Native.render/1` が使った累積時間を `/root/input_lag.log` の `render=` 項目へ記録するよう変更した（コマンド flatten を含む）。今回の実機ログは変更前のため、描画が主因かどうかはまだ分からない。新しいfirmwareで同じ画面操作を測定する必要がある。

## 2026-12-27: 描画時間の実機計測

`mise exec elixir -- env BRAIN_KIOSK_CHARGER_CONTROL=1 just upload` でPW-SH6向けfirmwareをbuildしてOTAした。生成releaseで `charger_control_enabled: true` と `backlight_enabled: true` を確認。再起動後、Nerves SSH/IEx、Kiosk、`kbdoff get` mode 4、charge-control opt-inをread-onlyで確認した。実充電電流は引き続き未測定で、この試験ではPMU registerを追加操作していない。

OTA後の `InputLag.stats/0` は n=7、slow=5、max=872 ms。slow logの `render=` は96〜282 ms、handler時間は257〜832 ms、waitは2〜83 msだった。uptime 52.5秒のinput-reader touchは total=686、wait=15、handle=671、render=282 ms。続くkey遷移はアプリ内から `:timed_input` を送って計測経路を試したもので、物理操作とは分けて扱う。描画は遅延に寄与しているが、handler時間全体を説明していない。同じ画面遷移の物理入力を複数回測り、操作応答も確認する。

commit `8bbb34e` で `paint=` 計測を加えた firmware をbuild / OTAした。再起動後に SSH/IEx、Kiosk、`InputLag.begin_paint/0` / `painted/0` のロード、charge-control availability をread-onlyで確認した。USB NCM deviceは再列挙後に接続が戻った。

IExからの合成 wake 入力では `InputLag.stats/0` が n=1、slow=1、max=526 ms。ログは `total=526 wait=2 handle=524 paint=416 render=182 screen=home`。この入力は dimmed から active へ戻すアプリ内注入であり、物理操作の応答測定には数えない。`paint - render` は234 msだが、paint経路内の状態確認なども含むため、コマンド準備だけの時間ではない。新 firmwareでの物理入力の値を別に測る。

同じ readback で `Preload.status/0` は73件loaded、419件skipped、left 0、40.2秒で完了、一覧保存515件だった。SelfUpdateのHTTP準備完了も確認した。次回起動で一覧が再利用されるかは未確認。

前回の read-only charging status は build opt-in / software enabled が true、要求値80 mA、5V検出あり、電池4,137 mV、charge register OFF だった。実充電電流は未測定。ここでは PMU の追加 write を行っていない。

検証時は先に NCM/SSH の復旧経路を確保する。firmware 起動後、IEx から次を実行し mode `4` (K_OFF) を確認する。

```elixir
kbdoff = Application.app_dir(:hello_kiosk_brain, "priv/bin/kbdoff")
System.cmd(kbdoff, ["get"])
System.cmd(kbdoff, ["on"])
File.write!("/root/kbd_console", "")
```

最後の2行は現在の起動でキー入力を戻し、次回起動でも自動無効化しない marker を置く。

## 2026-12-27 本体診断と応答比較

- 「タッチ/キー」→「本体診断」で開始。四隅の各 100 × 100 px、上段 6 キー、蓋の開閉、タブレット姿勢への移行と復帰を操作する。全 14 項目の確認数を表示する。灰色は未確認、緑はイベント受信済み。診断中は上段キーで遷移しない。「診断を終了」または上段以外の通常キーで戻る。再入場で確認欄をリセットする。
- 「キー応答」で直近 256 件のうち通常点灯中のホームとタッチ/キー間のキー操作を方向別に表示する。起動直後と IEx 注入も含む。タッチ操作と待機復帰は除く。「新規計測 → ホーム」を押すと、以降の直近 256 入力に対象を絞る。再び診断の「キー応答」を開いて確認する。計測位置は InputLag の再起動で解除され、全体集計と保存履歴には影響しない。「更新比較」で戻る。
- 前回終了理由は BootTrace、前回の最終記録は PowerLog の起動行直前の履歴を使う。時計の同期前や記録欠落時は原因を断定しない。
- 更新比較は本機能を含む版から記録する。起動から初回描画までの時間、同一 firmware の起動回数、直近 256 件の入力統計を 2 世代分保持する。見出しに保存待ち・再試行待ち・保存失敗・保存済みを表示する。初回保存または定期保存に失敗すると操作がなくても 1 分後に一度再試行する。通常は入力から約 1 分後に集計を保存するため、直前の操作は再起動で失われる場合がある。20 件未満は集計中。全体集計には待機復帰や合成入力も含むため、操作別の比較には IEx の `HelloKioskBrain.InputLag.transitions()` を使う。
- NCM 試験は母艦で Elixir、ImageMagick、DejaVu Sans を用意し、`mise exec -- elixir tools/ncm_camera.exs <母艦のNCMアドレス>` を実行する。設定で `http://<母艦のNCMアドレス>:8088/snapshot.jpg` を指定してカメラを開く。3 枚の青い連番画像、5 回の HTTP 503、緑の連番画像の順で、再接続表示と復帰を確認する。終了後は元の URL に戻し、母艦で Ctrl+C を押す。

### 検証結果

- ホストで `MIX_TARGET=host mix test` 149 件成功（計測範囲の切り替えと保存状態を含む）。開発中の初回に 1 件失敗したが、最終版で `--repeat-until-failure 80` を完走し、原因は未特定。ETS の空一覧・期限切れ・並行参照・再起動、入力集計上限、設定書き込み失敗と再保存、四隅判定、2 世代の記録、カメラ未受信時の表示を含む。
- `d71d966` を既存のローカル System でビルドし PW-SH6 に OTA。slot B は Valid、充電制御は有効。IEx でキー 15 → 診断 → キー応答 → 新規計測 → キー 15 → キー 1 を注入。ホームからタッチへの遷移は全体 2 件、新規計測 1 件。ホーム復帰後に `:pending` から `:saved` へ変わり、履歴に全 6 入力を反映した。画面の目視は未実施。
- `f5f6d14` を既存のローカル System で充電制御付きでビルドし、PW-SH6 に OTA。firmware 検証済み、充電制御有効。IEx の合成入力でホームとタッチ間を各方向 2 件集計し、診断内の表示切り替えとホーム復帰をプロセスの状態で確認した。画面の目視と保存失敗の再現は実機では未実施。
- `e674794` を既存のローカル System と充電制御有効の設定でビルドし、PW-SH6 に OTA。IEx で充電制御有効、初画面の記録 2 世代（今回 39.2 秒、前版 38.7 秒）、キー 1 と 15 を渡した `DeviceChecks.progress/1` の表示 `2/14` を確認した。姿勢変更時の目視と実機での保存失敗は未確認。
- `623573e` を既存のローカル System で充電 opt-in 付きでビルドし、PW-SH6 へ USB NCM で OTA。起動後に制御有効を確認。初画面まで 38.5 秒（/proc/uptime に基づく）。本体診断に IEx から左上とキー 111 を送り、両方の受信と画面維持、終了ボタンでタッチ画面へ戻ることを確認した。
- NCM で試験画像を 3 枚描画し、HTTP 503 を 5 回返した後、描画数が計 16 枚まで増えた。再試行状態、ホーム復帰、URL の削除と保存ファイルへの反映を確認。物理的なケーブル切断と画面の目視は未実施。
- 減光設定の保存確認に使った `bl_dim: 30` は `Mixer.delete_setting/1` で削除してから再起動した。再起動後、設定取得は未設定、保存エラーは `nil`、Kiosk はホーム画面、減光時間は既定の 60 秒、standby は 120 秒だった。
- IEx でキー 15 と 1 を交互に注入し、処理後に 450 ms 待った。区分は InputLag 開始から 180 秒未満とそれ以降。起動時に同プロセスが始まったのは Linux 起動から約 32 秒後。下表は同じ起動の active 時の集計で、物理操作や旧版との比較ではない。

| 区分 | 遷移 | 件数 | 中央値 ms | P95 ms | 300 ms 以上 |
|---|---|---:|---:|---:|---:|
| early | ホーム → タッチ | 22 | 171 | 249 | 1 |
| early | タッチ → ホーム | 21 | 262 | 388 | 6 |
| late | ホーム → タッチ | 21 | 161 | 219 | 0 |
| late | タッチ → ホーム | 21 | 252 | 302 | 3 |

standby 中に SSH から 30 秒間隔で `/proc/stat` の cpu 行を読み、user・system・softirq の差分合計を全体の差分で割った。更新前は 118/2877（4.1%）、更新後は 172/2925（5.9%）。各 1 区間で、更新後は入力統計の保存もあり得る。CPU 負荷の低下は確認できず、ETS 単体の効果は未確定。消費電力は測定していない。

### 2026-12-28 キー応答の時期別表示

[計測手順](../feature-port-design.md#起動直後の応答を調べる)に沿って、方向と起動時期ごとに遅い入力の割合を表示するよう変更した。Elixir 1.20.2 / OTP 29 の examples/hello_kiosk で MIX_TARGET=host の `mix format --check-formatted` と `mix test`（149 件）が成功。既存のローカル System でリポジトリ直下の `just kiosk-firmware` が成功した。System の再ビルド、CI、PW-SH6 への転送、4 行表示の目視と物理キーでの計測は未実施。

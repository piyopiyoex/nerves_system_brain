# PW-SH6 機能移植ロードマップ

更新日 2026-12-26。現行 `main` を基準に、`hello_kiosk_brain` の主要機能をPW-SH6へ移植・調整する。初回比較と機能担当一覧は[棚卸し worklog](worklog/20261222-feature-port-inventory.md)、実装方針は[基本設計](feature-port-design.md)を参照。

「実装済」はコードが `main` にあること、「確認済」は記録した環境で受入条件を満たしたことを指す。OTA や IEx で状態・描画 command を確認した場合、物理操作や目視の確認と区別する。

## 作業範囲

当面の機能追加、磨き込み、実機確認はPW-SH6を対象に進める。P19 のモデル別 boot bundle は `main` に保持する。PW-SH1 / SH5 / SH7 の実機確認と機種別機能の追加は、対象機器を利用できるまで保留する。

## 残作業

| 段階 | 状態 | 残っている作業 | 記録 |
|---|---|---|---|
| P11 保存・電源断耐性 | 実装済み。host、System build と A/B 更新を確認 | p4 mount failure 時の保存不可表示を確認・整備する。予備 SD で物理電源断を最大30回行い、各回の checksum と cut count を照合する。 | [storage worklog](worklog/20261217-storage-powercut.md) |
| P12 電池観測・接続回復 | 電池推定・履歴、4モード選択を実装。PR #80 merge 済み、CI run #149 成功 | 実画面でタッチと表示を確認する。mode 切替と hotplug を実機確認し、5V 復帰処理、RTL8822BU の source/config/firmware 整合を進める。 | [battery worklog](worklog/20261222-p12-battery-history.md)、[接続モード worklog](worklog/20261222-p12-network-mode.md)、[電池履歴 worklog](worklog/20261218-battery-history.md) |
| P13 蓋・タッチ・表示・浅い standby | 蓋、TouchWatch、バックライト、PSWITCH を実装。CI / firmware build / OTA 起動を確認。PW-SH6で短押し後のstandby維持、再短押しwake、約2秒長押しの確認画面とキャンセル復帰を確認済み | TouchWatch の固着注入・復旧、バックライト完全消灯の目視、蓋・タッチ・物理キー・音声・BT/BLE・5V 条件での回帰、アイドル時の CPU 負荷と操作応答を確認する。 | [P13 worklog 索引](worklog/README.md)、[今回のOTA/runtime確認](worklog/20261222-sh6-ota-runtime-verification.md)、[PSWITCH確認 PR #86](https://github.com/piyopiyoex/nerves_system_brain/pull/86) |
| P14 USB 周辺機器・センサー | QR reader と CP2112 / ENV II・III・IV を実装。CI / firmware build / OTA 起動を確認 | scanner と ENV 機器が手元にないため、read / hotplug / 実測と機種判別は未確認のまま記録する。 | [QR worklog](worklog/20261221-p14-qr-reader.md)、[ENV worklog](worklog/20261221-env-sensors.md) |
| P15 充電制御 | PR #78 済み。Issue #96 で電流 bit field、200 mA上限、SoC温度ガードを反映。host test 133件。接続中のPW-SH6へ明示 opt-in firmware を OTA し、80 mA設定で有効化 | 当該機での長時間推移と充電電流の実測は未確認。通常 firmware と他機種は read-only のまま。 | [P15 worklog](worklog/20261222-charging-control.md)、[Issue #96 診断・実機記録](worklog/20261226-issue-96-power-diagnostics.md)、[ADR 0016](adr/0016-charge-controlは明示opt-inにする.md) |
| P16 STR / RTC 起床 | PR #81 merge 済み、CI run #153 成功。host test 済み。通常OTAではSTR flag/moduleがなく、5V検出中は浅い standby を維持することを確認 | standby 前の動画・音声付きデモ停止、復帰後の demo menu、手動・RTC起床、時刻復元、表示・入力・USB・音声・networkの復帰を、必要な給電条件が整った場合に確認する。 | [STR worklog](worklog/20261222-str-integration.md)、[今回のOTA/runtime確認](worklog/20261222-sh6-ota-runtime-verification.md) |
| P17 署名付き遠隔更新 | 実装・CI・PW-SH6 OTA 確認済み。PR #76 を merge | 本番鍵による配布、通信断・容量不足・起動失敗の故障注入を行う。 | [P17 worklog](worklog/20261222-in-app-firmware-update.md) |
| P18 動画・MIDI | 実装・CI・PW-SH6 OTA 確認済み。PR #74 / #75 を merge | 物理 UI 操作、実際の音声・表示・同期を確認する。任意素材を使う試験では権利と容量を確認し、通常 firmware に素材が入らないことを保つ。 | [video worklog](worklog/20261222-video-playback.md)、[MIDI worklog](worklog/20261222-midi-playback.md) |
| P19 対応機種拡大 | model別 boot bundle は実装済みだが、現行作業範囲外 | SH5 / SH7 / SH1 の機種別機能と実機確認は、その機種を作業対象に戻すまで保留。既存コードと記録は保持する。 | [model boot bundle worklog](worklog/20261222-multibrain-boot-bundles.md)、[PW-SH7 worklog](worklog/20261222-pwsh7-device-support.md)、[PW-SH5 worklog](worklog/20261222-pwsh5-device-support.md)、[feature inventory](worklog/20261222-feature-port-inventory.md) |

## 追加機能候補（PW-SH6）

2026-12-22時点の移植元・移植先 snapshot の静的比較で、P11〜P18に加えて以下の機能差が見つかった。新しい実装候補として記録する。ここに記した静的調査結果は実機確認ではない。

| 段階 | 機能 | 対象と受入条件 |
|---|---|---|
| P20 設定 parity | camera URL はPR #90 merge済み、CI run #185全5 job成功。auto/USB audio outputはPR #91 merge済み、CI run #187全5 job成功。減光・蓋連動・touch wakeはPR #92 merge済み、CI run #189全5 job成功。host test 119件成功 | PW-SH6へOTAし、全設定の画面操作・保存・再起動後の復元と、減光・閉蓋・touch wakeの切替動作を確認する。 | [P20 camera URL worklog](worklog/20261222-p20-camera-url-settings.md)、[P20 audio output mode worklog](worklog/20261222-p20-audio-output-mode.md)、[P20 dim / standby settings worklog](worklog/20261223-p20-dim-standby-settings.md) |
| P21 電池履歴・起動診断 | BootTrace → PowerLog連携はPR #89 merge済み、CI run #183成功。電源状態変化・standby出入り・推定残量しきい値を追加したPR #93もmerge済み、CI run #191全5 job成功、host test 123件成功 | PW-SH6で前回終了理由と各イベントの画面表示を確認する。充電回路ONはPMUレジスタ状態、満充電は5V・充電停止・電圧しきい値による推定として記録し、実電流・充電完了の実測と区別する。 | [BootTrace / PowerLog worklog](worklog/20261222-boot-history-integration.md)、[P21 event history worklog](worklog/20261223-p21-power-history-events.md) |
| P22 VintageNet Wi-Fi状態・復旧診断 | 実装済み。PR #94 merge、CI run #195全5 job成功、host test 126件成功。VintageNet propertyを監視し、Wi-Fi状態表示とPowerLog記録を行う。 | PW-SH6でUSB Wi-Fi切断・再接続、mode切替、5V interruption後のVintageNet stateと画面表示・履歴を確認する。 | [P22 VintageNet Wi-Fi worklog](worklog/20261223-p22-vintage-net-wifi-recovery.md) |
| P23 endurance / storage test | 実装済み。IExからの明示開始・停止、battery-only gate、checksum付き進捗、最大30 cycle、同期CSVを追加。既存のStoragePowerCutTestとは別のSTR耐久試験。host test 130件成功。P23 CI待ち | 実験用STRが有効なPW-SH6へOTAし、短い間隔で開始・停止・cycle上限・再起動後の中断/resume・CSVを確認する。電池電圧しきい値と5V pauseも実機で確認する。 | [P23 endurance worklog](worklog/20261223-p23-endurance-test-harness.md) |
| P24 standby電力 | 減速とwake latency | まずidle/standby時の負荷と消費を測定する。その後CPU frequency policyの要否を判断し、復帰遅延と通常動作も確認する。 |

### P20 / P21 の静的調査メモ

- P20はcamera URL (PR #90 / CI #185)、audio output mode (PR #91 / CI #187)、減光・standby設定 (PR #92 / CI #189)を実装済み。画面操作、永続化と実機の遷移はPW-SH6で未確認。
- P21はBootTraceの前回終了理由連携 (PR #89 / CI #183)と、電源・standby・低残量イベント (PR #93 / CI #191)を実装済み。イベントの画面表示はPW-SH6で未確認。
- P22は移植元のWifiWatchによるnetwork process再起動やUSB resetを持ち込まず、VintageNet propertyの監視とPowerLog記録に置き換えた。NetModeがinterface再出現時に選択中modeを適用し、接続retryはVintageNetに任せる。VintageNetはretry回数を公開していないため、Kiosk互換tupleのcountは回数を示さない。
- P23は移植元の設定ファイルによる自動開始をIExの明示開始へ変更し、cycle数を30以下に制限する。再起動でrun中だった場合は勝手に続行せず、中断記録から明示resumeを要求する。STR実験module/flagがないbuildでは開始できない。

### 移植元の追加変更

比較対象は `hello_kiosk_brain` の `feature/lid-tablet-mode`、HEAD `55dffd7`。

| 移植元 | PW-SH6 での対応と確認項目 |
|---|---|
| `2cbbc70` 最後の Wi-Fi 接続先を削除 | 最後の1件を削除したときは VintageNet で空の一覧を保存する。接続先が残る場合は既存の接続確認を行う。実機では削除後の切断、再起動後に一覧が空のままであること、再登録後の接続を確認する。 |
| `1efeb5d` タブレット姿勢の電源ボタン | 短押しでの standby 開始と長押しでの電源オフ確認を抑止する。実機ではタブレット姿勢での短押し・長押しによる復帰と、通常姿勢での従来動作を確認する。 |
| `6f682f5` タッチ座標の調整 | IEx の `HelloKioskBrain.Input.cal/0` と `set_cal/1` で実行中の換算範囲を確認・変更できる。引数は `{x_min, x_max, y_min, y_max}` の ADC 値。 `:default` で既定値に戻る。実機では四隅と手書きの座標を確認する。 |
| `7567544`、`6ca2e34`、`ba99ab5` 起動直後の応答 | 入力遅延と起動負荷の記録、操作中の先読み休止、時報用 WAV の生成延期を実装。実機での比較手順は下記を参照。 |
| `b7081de` 仮想コンソールへのキー入力 | 本 System の `erlinit.config` は保守用のローカル IEx に `tty1` を使用する。Kiosk 稼働中のキー伝播を実機で確認し、保守時にコンソールへ戻れる条件と合わせて対策を評価する。 |
| `b150bff` 低残量時の 4.2 V 電源経路の復旧 | [Issue #96 の実機記録](worklog/20261226-issue-96-power-diagnostics.md)を参照。電源経路の書き換えを検討する前に、PW-SH6 の電池と保護回路を確認し、USB 再接続時の状態を観測する。 |

この変更の host 確認は `mise exec -- just app-check` で 135 件成功。充電制御を明示 opt-in にした firmware を既存のローカル System artifact で生成し、USB 経由の OTA 後に PW-SH6 の起動、firmware の検証済み状態、Kiosk と Wi-Fi 設定プロセスの稼働を確認した。IEx でタッチ座標の設定・不正値の拒否・元の設定への復元と、模擬タブレット状態でのボタン操作の抑止を確認した。充電制御は有効で、要求電流設定は 80 mA だった。Wi-Fi アダプターは検出されておらず、接続先の実際の削除・再登録、物理ボタン、画面四隅の操作は未確認。

### 起動直後の応答を調べる

PW-SH6 を再起動し、ホーム画面から設定と電池履歴を開く。同じ操作を起動直後と 180 秒経過後に行い、各区間の前後で IEx から `HelloKioskBrain.InputLag.stats()` と `HelloKioskBrain.Preload.status()` を読む。操作数と 300 ms 以上の件数は起動後の累計、最大値も起動後の全操作が対象。初回起動と一覧保存後の起動を比較する際は、電源、USB 構成、画面遷移の順序をそろえる。

- `/root/input_lag.log` に 300 ms 以上のタッチ解放・キー押下を記録する。`total` は evdev の時刻から Kiosk の処理終了まで、`handle` は Kiosk の処理時間、`wait` は差分。単位は ms。時計補正をまたぐと差分がずれるため、負の値と 60 秒超を除外する。
- `/root/boot_load.log` に起動後 180 秒までの CPU 使用率、I/O 待ち、読み込み済みモジュール数、プロセスごとの reductions 上位を約 2 秒間隔で採取し、最後にまとめて書く。
- `/root/preload_mods.txt` は先読み開始後 180 秒で初回保存する。操作後 1.5 秒は先読みを休止する。時報用 WAV の準備は低優先度の別プロセスで最後の操作から 5 秒待つ。待ち時間の上限は 10 分。

2026-12-26 に `mise exec -- just app-check` で 138 件成功。既存の System artifact と `BRAIN_KIOSK_CHARGER_CONTROL=1 mise exec -- just upload` で PW-SH6 を更新した。USB 給電・NCM 接続で起動後 39.7 秒に 31 モジュールの先読みが完了し、33 件をスキップした。負荷ログに 70 サンプル（最終 181.9 秒）、先読み一覧に 501 件を保存した。時報用 WAV の生成と充電制御の有効状態（80 mA 設定）も確認した。入力は 0 件で、実操作の遅延比較と次回起動での一覧再利用は未確認。端末時計とホストの日付にずれがあったため、経過時間は uptime を使用した。

## 次の作業順

1. P23を実験用STR buildのPW-SH6へOTAし、短縮cycleとcycle上限、CSV、停止/resumeを確認する。
2. P20〜P22の設定・履歴・Wi-Fi状態をPW-SH6で確認する。Wi-Fi用USB adapterが利用できない場合は、画面・保存状態とネットワーク実機試験を分けて記録する。
3. P16の浅いstandbyでdemo停止・復帰画面を確認する。STR / RTCは外部5Vを外す安全手順と復旧経路が揃ってから試験する。
4. P24はidle / standby電力とwake latencyの測定後にCPU frequency policyを判断する。
5. P11〜P18の物理確認を続ける。TouchWatch固着注入、p4/SD電源断、P12 network切替、P17/P18の物理UI、P14実機機器は各条件が揃った範囲で進める。P15は opt-in PW-SH6 の充電ログを継続して確認する。

## 共通の受入基準

- formatter、host test、System check/build、firmware build、CI の結果を記録する。
- kernel / boot bundle 変更では HOST と NCM の両方を検査し、shared p1 の復旧手順を用意する。
- 実機確認は機種、給電、USB mode、SD、firmware UUID、boot bundle revision、実施操作と結果を記録する。
- 物理操作、画面の目視、音の聴取、実測電流など未実施の項目を、OTA やソフトウェア状態の確認で代替しない。

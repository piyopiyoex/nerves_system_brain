# PW-SH6 機能移植ロードマップ

更新日 2026-12-23。現行 `main` を基準に、`hello_kiosk_brain` の主要機能をPW-SH6へ移植・調整する。初回比較と機能担当一覧は[棚卸し worklog](worklog/20261222-feature-port-inventory.md)、実装方針は[基本設計](feature-port-design.md)を参照。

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
| P15 充電制御 | 実装、host test、CI 済み。PR #78 を merge | 実験制御 build の PMU 書き込みと充電動作は未試験。電池・回路仕様、温度保護、実電流計測、異常時停止、復旧方法を確認するまで実際の充電制御は有効化しない。 | [P15 worklog](worklog/20261222-charging-control.md)、[ADR 0016](adr/0016-charge-controlは明示opt-inにする.md) |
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
| P22 VintageNet Wi-Fi状態・復旧診断 | VintageNet propertyを監視し、Wi-Fi無効・dongle不在・未接続・IPv4待ち・接続状態を表示。状態変化をPowerLogへ記録。host test 126件成功。CIとPW-SH6確認は未実施。USB/Wi-Fi再接続とmode適用はVintageNet / NetModeが担当 | PW-SH6でUSB Wi-Fi切断・再接続、mode切替、5V interruption後のVintageNet stateと画面表示・履歴を確認する。アプリ側のUSB reset、daemon kill、host rebootは実装しない。 | [P22 VintageNet Wi-Fi worklog](worklog/20261223-p22-vintage-net-wifi-recovery.md) |
| P23 endurance / storage test | PW-SH6向けの反復試験ツール | 明示的な開始・停止、電池駆動の前提、永続進捗、cycle上限、CSV結果を持つ。既存のStoragePowerCutTestのchecksum検査と重複させない。 |
| P24 standby電力 | 減速とwake latency | まずidle/standby時の負荷と消費を測定する。その後CPU frequency policyの要否を判断し、復帰遅延と通常動作も確認する。 |

### P20 / P21 の静的調査メモ

- cameraはCameraMonitorに取得・再試行処理がある。target configのsnapshot_urlはnil。P20ブランチでは設定画面の画面キーボードからHTTP URLを編集・保存し、共有設定ファイルに永続化する。host testは108件成功（1 doctest、107 tests）。P20 CIとPW-SH6でのUI・再起動後復元は未確認。
- Mixerは本体のspeaker/headphone routeを保存・適用する。移植元にあるautomatic/USB output modeの選択は現行コードに見当たらない。減光時間や蓋・touchに関するStandby設定も、設定画面での利用者変更項目になっていない。
- BootTraceは/data/hello_kiosk/boot.logへprevious_exit=...を記録する。PowerLogを同じpathとformatに合わせ、最新のapplication start行から前回終了理由を取り込むようにした。同期済み時計で起動イベントを読み込み前に捨てないよう、初期イベントをload後にflushする。host test で通常ログ、ungraceful (reboot)、後続のU-Boot情報を確認した。PW-SH6 OTA/runtime確認は未実施。
- P22では移植元のWifiWatchの直接的なnetwork process再起動やUSB resetを持ち込まず、VintageNet propertyの監視とPowerLog記録に置き換える。NetModeがinterface再出現時に選択中modeを適用し、接続retryはVintageNetに任せる。VintageNetはretry回数を公開していないため、Kiosk互換tupleのcountは回数を示さない。

## 次の作業順

1. P20のcamera URL、audio output、減光・standby設定をPW-SH6へOTAし、画面操作・保存・再起動後の復元を確認する。ネットワークカメラが使える場合に映像取得も確認する。
2. P21 の実装をPW-SH6へOTAし、前回終了理由と各イベントを画面で確認する。推定値と実測値の境界が履歴表示で明確であることも確認する。
3. P22をPW-SH6へOTAし、VintageNet管理下でUSB Wi-Fi切断・hotplug・mode切替・5V復帰時の状態表示と履歴を確認する。
4. P16の浅いstandbyでdemo停止・復帰画面を確認する。STR / RTCは外部5Vを外す安全手順と復旧経路が揃ってから試験する。
5. P23 endurance toolingを、既存のStoragePowerCutTestと役割を分けて実装する。
6. P24は電力とwake latencyの測定後にCPU frequency policyを判断する。
7. P11〜P18の物理確認を続ける。TouchWatch固着注入、p4/SD電源断、P12 network切替、P17/P18の物理UI、P14実機機器は各条件が揃った範囲で進める。P15の充電制御は安全条件が揃うまで有効化しない。

## 共通の受入基準

- formatter、host test、System check/build、firmware build、CI の結果を記録する。
- kernel / boot bundle 変更では HOST と NCM の両方を検査し、shared p1 の復旧手順を用意する。
- 実機確認は機種、給電、USB mode、SD、firmware UUID、boot bundle revision、実施操作と結果を記録する。
- 物理操作、画面の目視、音の聴取、実測電流など未実施の項目を、OTA やソフトウェア状態の確認で代替しない。

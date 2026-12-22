# PW-SH6 機能移植ロードマップ

更新日 2026-12-22。現行 `main` を基準に、`hello_kiosk_brain` の主要機能をPW-SH6へ移植・調整する。初回比較と機能担当一覧は[棚卸し worklog](worklog/20261222-feature-port-inventory.md)、実装方針は[基本設計](feature-port-design.md)を参照。

「実装済」はコードが `main` にあること、「確認済」は記録した環境で受入条件を満たしたことを指す。OTA や IEx で状態・描画 command を確認した場合、物理操作や目視の確認と区別する。

## 作業範囲

当面の機能追加、磨き込み、実機確認はPW-SH6を対象に進める。P19 のモデル別 boot bundle は `main` に保持する。PW-SH1 / SH5 / SH7 の実機確認と機種別機能の追加は、対象機器を利用できるまで保留する。

## 残作業

| 段階 | 状態 | 残っている作業 | 記録 |
|---|---|---|---|
| P11 保存・電源断耐性 | 実装済み。host、System build と A/B 更新を確認 | p4 mount failure 時の保存不可表示を確認・整備する。予備 SD で物理電源断を最大30回行い、各回の checksum と cut count を照合する。 | [storage worklog](worklog/20261217-storage-powercut.md) |
| P12 電池観測・接続回復 | 電池推定・履歴、4モード選択を実装。PR #80 merge 済み、CI run #149 成功 | 実画面でタッチと表示を確認する。mode 切替と hotplug を実機確認し、5V 復帰処理、RTL8822BU の source/config/firmware 整合を進める。 | [battery worklog](worklog/20261222-p12-battery-history.md)、[接続モード worklog](worklog/20261222-p12-network-mode.md)、[電池履歴 worklog](worklog/20261218-battery-history.md) |
| P13 蓋・タッチ・表示・浅い standby | 蓋、TouchWatch、バックライト、PSWITCH を実装。CI / firmware build / OTA 起動を確認。2026-12-22 のOTAでは入力準備完了、開蓋、standby 状態とIEx activityによる復帰を確認 | PSWITCH の物理短押し・約2秒長押しは確認済み。TouchWatch の固着復旧、画面の完全消灯と物理復帰、入力・音声・BT/BLE・5V 条件での回帰、アイドル時の CPU 負荷と操作応答を確認する。 | [P13 worklog 索引](worklog/README.md)、[今回のOTA/runtime確認](worklog/20261222-sh6-ota-runtime-verification.md) |
| P14 USB 周辺機器・センサー | QR reader と CP2112 / ENV II・III・IV を実装。CI / firmware build / OTA 起動を確認 | scanner と ENV 機器が手元にないため、read / hotplug / 実測と機種判別は未確認のまま記録する。 | [QR worklog](worklog/20261221-p14-qr-reader.md)、[ENV worklog](worklog/20261221-env-sensors.md) |
| P15 充電制御 | 実装、host test、CI 済み。PR #78 を merge | 実験制御 build の PMU 書き込みと充電動作は未試験。電池・回路仕様、温度保護、実電流計測、異常時停止、復旧方法を確認するまで実際の充電制御は有効化しない。 | [P15 worklog](worklog/20261222-charging-control.md)、[ADR 0016](adr/0016-charge-controlは明示opt-inにする.md) |
| P16 STR / RTC 起床 | PR #81 merge 済み、CI run #153 成功。host test 済み。通常OTAではSTR flag/moduleがなく、5V検出中は浅い standby を維持することを確認 | standby 前の動画・音声付きデモ停止、復帰後の demo menu、手動・RTC起床、時刻復元、表示・入力・USB・音声・networkの復帰を、必要な給電条件が整った場合に確認する。 | [STR worklog](worklog/20261222-str-integration.md)、[今回のOTA/runtime確認](worklog/20261222-sh6-ota-runtime-verification.md) |
| P17 署名付き遠隔更新 | 実装・CI・PW-SH6 OTA 確認済み。PR #76 を merge | 本番鍵による配布、通信断・容量不足・起動失敗の故障注入を行う。 | [P17 worklog](worklog/20261222-in-app-firmware-update.md) |
| P18 動画・MIDI | 実装・CI・PW-SH6 OTA 確認済み。PR #74 / #75 を merge | 物理 UI 操作、実際の音声・表示・同期を確認する。任意素材を使う試験では権利と容量を確認し、通常 firmware に素材が入らないことを保つ。 | [video worklog](worklog/20261222-video-playback.md)、[MIDI worklog](worklog/20261222-midi-playback.md) |
| P19 対応機種拡大 | SH1/5/6/7 の通常 boot bundle と SH5/SH7 実験 bundle を実装。PR #84 CI run #166 成功 | SH1/5/7 の実機 boot、lid / reset wiring、STR resume、復旧は対象機器が利用できるまで保留。 | [model boot bundle worklog](worklog/20261222-multibrain-boot-bundles.md)、[PW-SH7 worklog](worklog/20261222-pwsh7-device-support.md)、[PW-SH5 worklog](worklog/20261222-pwsh5-device-support.md)、[feature inventory](worklog/20261222-feature-port-inventory.md) |

## 次の作業順

1. PW-SH6 の P13 物理確認を続ける。PSWITCH 短押し・約2秒長押しは確認済み。TouchWatch、画面消灯と物理復帰、各入力・音声・BT/BLE・5V 条件での回帰を記録する。
2. P16 の shallow standby とデモ停止・復帰を確認する。STR / RTC は外部電源を外した安全な試験手順と復旧経路が揃った場合に確認する。
3. P11 の p4 mount-failure 表示と予備 SD 電源断試験、P12 の NCM / HOST 切替・hotplug、P17 / P18 の物理 UI をPW-SH6上で追試する。
4. P14 は対象機器が利用可能になるまで未確認として管理する。P15 は安全性の根拠が揃うまで充電制御を有効化しない。

## 共通の受入基準

- formatter、host test、System check/build、firmware build、CI の結果を記録する。
- kernel / boot bundle 変更では HOST と NCM の両方を検査し、shared p1 の復旧手順を用意する。
- 実機確認は機種、給電、USB mode、SD、firmware UUID、boot bundle revision、実施操作と結果を記録する。
- 物理操作、画面の目視、音の聴取、実測電流など未実施の項目を、OTA やソフトウェア状態の確認で代替しない。

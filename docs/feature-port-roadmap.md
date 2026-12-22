# PW-SH6 機能移植ロードマップ

更新日 2026-12-22。現行 `main` を基準に、`hello_kiosk_brain` の主要機能を移植する。初期比較と機能担当一覧は[棚卸し worklog](worklog/20261222-feature-port-inventory.md)、実装方針は[基本設計](feature-port-design.md)を参照。

「実装済」はコードが `main` にあること、「確認済」は記録した環境で受入条件を満たしたことを指す。OTA や IEx で状態・描画 command を確認した場合、物理操作や目視の確認と区別する。

## 残作業

| 段階 | 状態 | 残っている作業 | 記録 |
|---|---|---|---|
| P11 保存・電源断耐性 | 実装済み。host、System build と A/B 更新を確認 | p4 mount failure 時の保存不可表示を確認・整備する。予備 SD で物理電源断を最大30回行い、各回の checksum と cut count を照合する。 | [storage worklog](worklog/20261217-storage-powercut.md) |
| P12 電池観測・接続回復 | 電池推定・履歴を実装済み。4モード選択を実装し host test 済み、CI 待ち | 実画面でタッチと表示を確認する。mode 切替と hotplug を実機確認し、5V 復帰処理、RTL8822BU の source/config/firmware 整合を進める。 | [battery worklog](worklog/20261222-p12-battery-history.md)、[接続モード worklog](worklog/20261222-p12-network-mode.md)、[電池履歴 worklog](worklog/20261218-battery-history.md) |
| P13 蓋・タッチ・表示・浅い standby | 蓋、TouchWatch、バックライト、PSWITCH を実装。CI / firmware build と複数回の OTA 確認あり | PSWITCH の物理短押し・長押し、TouchWatch の固着復旧、画面の完全消灯、物理復帰と回帰（入力・音声・BT/BLE・5V 条件）、アイドル時の CPU 負荷と操作応答を確認する。 | [P13 worklog 索引](worklog/README.md) |
| P14 USB 周辺機器・センサー | QR reader と CP2112 / ENV II・III・IV を実装。CI / firmware build / OTA 起動を確認 | 実 scanner の read / hotplug、ENV の実測・機種判別・hotplug を確認する。対象機器がない間は未検証のまま記録する。 | [QR worklog](worklog/20261221-p14-qr-reader.md)、[ENV worklog](worklog/20261221-env-sensors.md) |
| P15 充電制御 | 実装、host test、CI 済み。PR #78 を merge | 実験制御 build の PMU 書き込みと充電動作は未試験。電池・回路仕様、温度保護、実電流計測、異常時停止、復旧方法を確認するまで実際の充電制御は有効化しない。 | [P15 worklog](worklog/20261222-charging-control.md)、[ADR 0016](adr/0016-charge-controlは明示opt-inにする.md) |
| P16 STR / RTC 起床 | 未着手 | pinned kernel と `strres` module の source/config/toolchain 整合を固め、明示 opt-in の実験 bundle を作る。まず CI と firmware build、次に予備 SD で手動・RTC 起床、時刻復元、画面・入力・USB・音声・network 復帰を確認する。MIDI の再生位置復帰と動画の再開仕様を決め、復帰後の消費電流・失敗率を測ってから耐久試験へ進む。 | [feature inventory](worklog/20261222-feature-port-inventory.md) |
| P17 署名付き遠隔更新 | 実装・CI・PW-SH6 OTA 確認済み。PR #76 を merge | 本番鍵による配布、通信断・容量不足・起動失敗の故障注入を行う。 | [P17 worklog](worklog/20261222-in-app-firmware-update.md) |
| P18 動画・MIDI | 実装・CI・PW-SH6 OTA 確認済み。PR #74 / #75 を merge | 物理 UI 操作、実際の音声・表示・同期を確認する。任意素材を使う試験では権利と容量を確認し、通常 firmware に素材が入らないことを保つ。 | [video worklog](worklog/20261222-video-playback.md)、[MIDI worklog](worklog/20261222-midi-playback.md) |
| P19 対応機種拡大 | 未着手 | PW-SH5・PW-SH7 の DTB / key / lid / USB / audio、PW-SH1 の boot / DTB / audio を機種ごとに調査し、別 bundle で起動と復旧を確認する。 | [feature inventory](worklog/20261222-feature-port-inventory.md) |

## 次の作業順

1. P12 の4モード切り替えを CI で確認する。VintageNet hotplug の実機確認、5V後の再接続、RTL8822BU driver work は別の変更として扱う。
2. P16 の `strres` を固定 kernel に対して再現 build し、通常構成では無効なまま CI 対象にする。MIDI / video helper の suspend/resume 境界も合わせて設計する。
3. P19 の対応機種を調査する。PW-SH6 の機能と復旧手順を保ち、機種ごとの bundle を分ける。
4. P11〜P15、P17〜P18 の実機未確認項目を、対象機器が使える範囲で追試する。充電制御は安全性の根拠が揃うまで有効化しない。

## 共通の受入基準

- formatter、host test、System check/build、firmware build、CI の結果を記録する。
- kernel / boot bundle 変更では HOST と NCM の両方を検査し、shared p1 の復旧手順を用意する。
- 実機確認は機種、給電、USB mode、SD、firmware UUID、boot bundle revision、実施操作と結果を記録する。
- 物理操作、画面の目視、音の聴取、実測電流など未実施の項目を、OTA やソフトウェア状態の確認で代替しない。

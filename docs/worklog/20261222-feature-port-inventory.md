# 2026-12-22: 実験機能の移植対象一覧

## 比較基準と範囲

- 初回 snapshot 比較は `docs/worklog/20261217-experimental-feature-baseline.md` の記録に従う。移植元は `hello_kiosk_brain` の `origin/feature/lid-tablet-mode` (`016d220`)、その後のローカル参照は `9ebaac7`。移植先の初回 snapshot は `59aa59f`。
- 現行 `main` は `e284765`。ここに示す表は初期候補と担当段階の索引であり、現在の実装・検証状態は [ロードマップ](../feature-port-roadmap.md) と機能別 worklog を基準にする。
- 移植元の実験記録、kernel fork の説明、生成素材は移植先で再現した結果を意味しない。

## 候補と担当

| ID | 機能 | 主な範囲 | 段階 |
|---|---|---|---|
| F01 | 起動印、早期 watchdog、起動停止対策 | U-Boot / System | P10 |
| F02 | BootLoop / PowerCutTest / Endurance | 開発者向け試験 | P10 / P11 / P16 |
| F03 | read-only rootfs、degraded boot、fsync | System / storage | P11 |
| F04 | 電源・RTC・異常終了ログ | System / example | P11 / P12 / P16 |
| F05 | 追加キー、BU26154、PWM、Bluetooth、音声出力選択 | System / example | P10 / P13 |
| F06 | 給電切替、USB/Wi-Fi 復旧、回線選択 | VintageNet / example | P12 |
| F07 | 蓋・タブレット、電源ボタン、減光・消灯 | System / example | P13 |
| F08 | 電池推定・状態・履歴グラフ | example / hardware API | P12 / P15 |
| F09 | 充電制御、4.2 V 系統、熱保護 | hardware / System | P15 |
| F10 | STR / RTC 起床 / 復帰 | kernel / hardware API | P16 |
| F11 | CPU 低負荷・低消費電力 | example / System | P13 / P16 |
| F12 | USB QR reader (CDC ACM) | System / example | P14 |
| F13 | CP2112 / ENV II・III・IV | System / example | P14 |
| F14 | RTL8822BU / rtw88 USB 修正 | kernel / firmware | P12 |
| F15 | MIDI、動画、音声同期、カメラ UI | example | P18 |
| F16 | 遠隔更新・配布 SD image | Nerves / fwup | P17 |
| F17 | PW-SH7 | 機種対応 | P19 |
| F18 | PW-SH1 | 機種対応 | P19 |
| F19 | LRADC タッチ停止対策 | kernel / example | P13 |
| F20 | PW-SH5 | 機種対応 | P19 |

## 設計上の移植境界

- Kiosk UI と周辺機器利用例は `examples/hello_kiosk`、driver・DTB・boot assets は System に置く。
- SSH、network、USB mode、A/B firmware update は既存 Nerves / VintageNet / NervesSSH / fwup 機構を使う。
- 比較時点の未確認項目は P9 の baseline worklog、後続の検証は各 P-stage worklog に分けて記録する。

## 主な作業記録

- P0〜P8 の再移植と初期検証: [2026-11-30 feature-port worklog](20261130-feature-port.md)
- P9 比較・実機 baseline: [2026-12-17 baseline worklog](20261217-experimental-feature-baseline.md)
- P10 起動信頼性: [boot reliability worklog](20261217-boot-reliability.md)
- P11 保存・電源断: [storage worklog](20261217-storage-powercut.md)
- P12 電池・履歴: [battery worklog](20261218-battery-history.md)、[12時間表示の追記](20261222-p12-battery-history.md)
- P13 / P14: [worklog 索引](README.md)
- P17 / P18: [遠隔更新](20261222-in-app-firmware-update.md)、[動画](20261222-video-playback.md)、[MIDI](20261222-midi-playback.md)
- P19: [model 別 boot bundle](20261222-multibrain-boot-bundles.md)、[PW-SH7 keymap と patched kernel](20261222-pwsh7-device-support.md)

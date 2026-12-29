# 作業記録

ここには調査・実装・検証の経緯と、その時点での未確認事項を記録する。現行の方針は ADR と通常の設計文書、feature-port の残作業は[ロードマップ](../feature-port-roadmap.md)を参照する。

## 実験機能移植

- [入力復旧と日付別手書きメモ](20261228-kiosk-calendar.md)
- [12月28日の移植差分と採用判断](20261228-port-review.md)
- [移植対象一覧と担当段階](20261222-feature-port-inventory.md)
- [移植元との初回比較・PW-SH6 baseline (P9)](20261217-experimental-feature-baseline.md)
- [P10 起動信頼性と boot bundle](20261217-boot-reliability.md)
- [P11 read-only rootfs と p4 電源断試験](20261217-storage-powercut.md)
- [電池推定曲線](20261218-battery-estimate-curves.md)、[電池履歴](20261218-battery-history.md)、[12時間表示と選択イベント](20261222-p12-battery-history.md)
- [P12 VintageNet 接続モード](20261222-p12-network-mode.md)
- [蓋・タブレット移植](20261219-p13-lid-tablet-port.md)、[蓋・タブレット mode の後続確認](20261221-lid-tablet-mode.md)、[バックライト・浅い standby の実機確認](20261219-p13-hardware-validation.md)、[P13 統合 OTA](20261221-p13-ota-validation.md)、[2026-12-22 PW-SH6 OTA/runtime確認](20261222-sh6-ota-runtime-verification.md)
- [PSWITCH後のstandby維持](20261222-p13-pswitch-standby-tick.md)
- P13 の細かな調査: [統合](20261219-p13-consolidation.md)、[最終レビュー](20261219-p13-final-review.md)、[検証計画](20261219-p13-validation-plan.md)、[入力発見](20261218-p13-input-discovery.md)、[入力復旧](20261218-p13-input-recovery.md)、[OTP 購読復旧試験](20261219-p13-otp-recovery-test.md)、[起動入力](20261219-p13-startup-input.md)、[入力再起動](20261219-p13-input-restart.md)、[switch 同期](20261218-p13-switch-sync.md)、[switch 順序](20261219-p13-switch-ordering.md)、[switch retry](20261219-p13-switch-retry.md)、[PSWITCH 起動](20261219-p13-pswitch-startup.md)、[pen cancel](20261219-p13-pen-cancel.md)、[sensor loss](20261219-p13-sensor-loss.md)、[tablet unknown](20261219-p13-tablet-unknown.md)、[静的レビュー](20261219-p13-static-review.md)、[native review](20261219-p13-native-review.md)、[display recovery](20261218-p13-display-recovery.md)、[hardening](20261218-p13-hardening.md)、[standby](20261218-p13-standby.md)、[startup backlight](20261219-p13-startup-backlight.md)
- [TouchWatch](20261221-touch-watch.md)、[backlight 消灯・復帰](20261221-backlight-off-restore.md)、[PSWITCH 短押し・長押し](20261221-p13-power-button.md)
- P14: [USB QR reader](20261221-p14-qr-reader.md)、[CP2112 / ENV センサー](20261221-env-sensors.md)
- P15: [充電制御と通常 build での既定無効化](20261222-charging-control.md)
- [Issue #96: PW-SH6 充電・電源経路の読み取り専用診断](20261226-issue-96-power-diagnostics.md)
- [tty1 への本体キー入力を止める](20261226-kbd-console-keyboard.md)
- [P24 CPU frequency policy の読み取り確認](20261226-p24-cpufreq-readonly.md)
- P16: [STR / RTC 復帰](20261222-str-integration.md)
- P17: [署名付き Nerves firmware の HTTPS 更新](20261222-in-app-firmware-update.md)
- P18: [動画](20261222-video-playback.md)、[MIDI](20261222-midi-playback.md)
- P19: [model 別 boot bundle と USB mode](20261222-multibrain-boot-bundles.md)、[PW-SH7 keymap と実験 boot bundle](20261222-pwsh7-device-support.md)、[PW-SH5 keymap と実験 boot bundle](20261222-pwsh5-device-support.md)
- P21: [BootTrace と PowerLog の起動履歴連携](20261222-boot-history-integration.md)
- [P21 電池状態・standby・低残量イベント](20261223-p21-power-history-events.md)
- [P22 VintageNet Wi-Fi状態・復旧診断](20261223-p22-vintage-net-wifi-recovery.md)
- [P23 endurance / STR cycle test](20261223-p23-endurance-test-harness.md)
- [P20 camera URL の画面設定](20261222-p20-camera-url-settings.md)
- [P20 音声出力先の自動 / USB 選択](20261222-p20-audio-output-mode.md)
- [P20 減光・スタンバイ設定](20261223-p20-dim-standby-settings.md)
- [移植初期の再適用・総合記録](20261130-feature-port.md)

## Nerves System と開発フロー

- [Nerves 標準フロー調査](20260920-nerves-standard-flow-investigation.md)
- [USB NCM / VintageNetDirect / NervesSSH 実機確認](20260922-usb-ncm-real-device-verification.md)
- [USB HOST / NCM 切り替えの単純化](20260923-usb-mode-switch-simplification.md)
- [mix upload の A/B 更新・永続データ確認](20260924-mix-upload-real-device-verification.md)、[automatic rollback 実機確認](20260924-automatic-rollback-real-device-verification.md)
- [Nerves 2 互換](20261216-nerves2-compatibility.md)、[local build workflow](20261216-local-build-workflow.md)、[clean System build CI](20261216-clean-system-build-ci.md)、[package metadata と tool versions](20261216-package-metadata-tool-versions.md)
- [標準 Nerves build への復帰](20261219-restore-standard-nerves-build.md)、[Nerves artifact build](20261220-nerves-artifact-build.md)

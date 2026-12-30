# 作業記録

各記録の結果は記載した版と条件に限る。現行の手順は[ガイド](../README.md)、設計判断は [ADR](../adr/README.md)、移植範囲は[基本設計](../feature-port-design.md)を参照。

## System の構築と CI

- [Nerves 標準フロー調査](20260920-nerves-standard-flow-investigation.md)
- [Nerves 2 移行と配布条件](20261216-nerves2-compatibility.md)、[クリーンビルド](20261216-clean-system-build-ci.md)、[CI の重複削減](20261228-ci-review.md)
- [標準 Nerves build への復帰](20261219-restore-standard-nerves-build.md)、[Nerves artifact build](20261220-nerves-artifact-build.md)

## 起動・配布・復旧

- [起動信頼性と boot bundle](20261217-boot-reliability.md)
- [read-only rootfs と p4 電源断試験](20261217-storage-powercut.md)
- [mix upload の A/B 更新・永続データ確認](20260924-mix-upload-real-device-verification.md)、[automatic rollback 実機確認](20260924-automatic-rollback-real-device-verification.md)
- [署名付き Nerves firmware の HTTPS 更新](20261222-in-app-firmware-update.md)
- [model 別 boot bundle と USB mode](20261222-multibrain-boot-bundles.md)、[PW-SH7 keymap と実験 boot bundle](20261222-pwsh7-device-support.md)、[PW-SH5 keymap と実験 boot bundle](20261222-pwsh5-device-support.md)

## 入力・表示・待機

- [蓋・表示・浅い standby の回帰試験と障害の切り分け](20261219-p13-validation-plan.md)
- [蓋・タブレット移植](20261219-p13-lid-tablet-port.md)、[蓋・タブレット mode の後続確認](20261221-lid-tablet-mode.md)、[バックライト・浅い standby の実機確認](20261219-p13-hardware-validation.md)、[統合 OTA](20261221-p13-ota-validation.md)、[2026-12-22 PW-SH6 OTA/runtime確認](20261222-sh6-ota-runtime-verification.md)
- [PSWITCH後のstandby維持](20261222-p13-pswitch-standby-tick.md)
- [TouchWatch](20261221-touch-watch.md)、[backlight 消灯・復帰](20261221-backlight-off-restore.md)、[PSWITCH 短押し・長押し](20261221-p13-power-button.md)
- [tty1 への本体キー入力を止める](20261226-kbd-console-keyboard.md)
- [減光・スタンバイ設定](20261223-p20-dim-standby-settings.md)
- [STR / RTC 復帰](20261222-str-integration.md)
- [endurance / STR cycle test](20261223-p23-endurance-test-harness.md)

## 電源・電池

- [充電制御と通常 build での既定無効化](20261222-charging-control.md)
- [Issue #96: PW-SH6 充電・電源経路の読み取り専用診断](20261226-issue-96-power-diagnostics.md)
- [CPU frequency policy の読み取り確認](20261226-p24-cpufreq-readonly.md)
- [電池推定曲線](20261218-battery-estimate-curves.md)、[電池履歴](20261218-battery-history.md)、[12時間表示と選択イベント](20261222-p12-battery-history.md)
- [BootTrace と PowerLog の起動履歴連携](20261222-boot-history-integration.md)
- [電池状態・standby・低残量イベント](20261223-p21-power-history-events.md)

## 通信・周辺機器・設定

- [USB NCM / VintageNetDirect / NervesSSH 実機確認](20260922-usb-ncm-real-device-verification.md)
- [USB HOST / NCM 切り替えの単純化](20260923-usb-mode-switch-simplification.md)
- [VintageNet 接続モード](20261222-p12-network-mode.md)
- [VintageNet Wi-Fi状態・復旧診断](20261223-p22-vintage-net-wifi-recovery.md)
- [USB QR reader](20261221-p14-qr-reader.md)、[CP2112 / ENV センサー](20261221-env-sensors.md)
- [camera URL の画面設定](20261222-p20-camera-url-settings.md)
- [音声出力先の自動 / USB 選択](20261222-p20-audio-output-mode.md)

## アプリと移植調査

- [デモ 15 項目の照合とスペクトラムの実機試験](20261229-mic-spectrum.md)
- [デモの操作と保存、更新後の連続試験](20261230-demo-polish.md)
- [移植元との差分、ノートと予定同期の検証](20261228-port-review.md)
- [カレンダー・予定・入力復旧](20261228-kiosk-calendar.md)
- [動画](20261222-video-playback.md)、[MIDI](20261222-midi-playback.md)
- [移植対象一覧と担当段階](20261222-feature-port-inventory.md)
- [移植元との初回比較・PW-SH6 baseline (P9)](20261217-experimental-feature-baseline.md)
- [移植初期の再適用・総合記録](20261130-feature-port.md)

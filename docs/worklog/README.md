# 作業記録

このディレクトリには、ADR に含めるには詳細すぎる調査メモや実装・実機検証の記録を残す。
作業記録は作成時点の経緯を保存するものであり、現在の設計判断は ADR と通常のドキュメントを優先する。

| 日付 | テーマ |
| --- | --- |
| [2026-12-20](20261220-nerves-artifact-build.md) | Nerves 2 の System ビルドと PW-SH6 の SD 起動 |
| [2026-12-22](20261222-charging-control.md) | P15 充電制御の移植と既定無効化 |
| [2026-12-19](20261219-restore-standard-nerves-build.md) | System build の分離 |
| [2026-12-16](20261216-local-build-workflow.md) | ローカル System 開発ワークフローの整備 |
| [2026-09-20](20260920-nerves-standard-flow-investigation.md) | Nerves 標準開発フローへの移行可能性調査 |
| [2026-09-22](20260922-usb-ncm-real-device-verification.md) | USB NCM / VintageNetDirect / NervesSSH の実機検証 |
| [2026-09-23](20260923-usb-mode-switch-simplification.md) | USB HOST / NCM 切り替え経路の単純化と実機回帰確認 |
| [2026-09-24](20260924-mix-upload-real-device-verification.md) | `mix upload` A/B 更新と persistent data / SSH identity の実機検証 |
| [2026-09-24](20260924-automatic-rollback-real-device-verification.md) | one-shot boot state と automatic rollback の実装・実機検証 |
| [2026-11-30](20261130-feature-port.md) | upstream 実験機能の再移植・検証課題 |
| [2026-12-17](20261217-storage-powercut.md) | read-only rootfs、p4 mount policy、同期書き込み、電源断試験 harness |

| [2026-12-19](20261219-p13-lid-tablet-port.md) | P13 蓋・タブレットモード移植 |
| [2026-12-19](20261219-p13-consolidation.md) | P13 総合レビューと検証準備 |
| [2026-12-19](20261219-p13-startup-backlight.md) | P13 起動時のバックライト制御 |
| [2026-12-19](20261219-p13-otp-recovery-test.md) | P13 Input 購読復旧のホストテスト |
| [2026-12-19](20261219-p13-final-review.md) | P13 統合レビュー・PSWITCH 同期境界 |
| [2026-12-19](20261219-p13-validation-plan.md) | P13 設計・検証手順の集約 |
| [2026-12-21](20261221-p13-ota-validation.md) | P13 統合 firmware build と OTA 検証 |
| [2026-12-21](20261221-touch-watch.md) | LRADC タッチ停止監視の移植と OTA 試行 |
| [2026-12-21](20261221-backlight-off-restore.md) | PWM0 バックライトの消灯と復帰 |

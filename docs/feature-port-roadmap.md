# PW-SH6 機能移植ロードマップ

更新: 2026-12-02。対象は `hello_kiosk_brain` の実験成果をコミュニティ System に取り込む作業。
移植元の比較基準は `hello_kiosk_brain` の `4a28d18`。
設計判断は [ADR 0013](adr/0013-feature-port-boundaries.md)、今回の作業内容は
[2026-11-30 作業記録](worklog/20261130-feature-port.md) を参照。

「実装済」はコードが存在すること、「検証済」は指定した環境で受入条件を満たすことを意味する。
実機の結果と使用した構成は作業記録に記載する。

| 段階 | 状態 | 受入条件 |
|---|---|---|
| P0: アプリ機能移植 | 標準 `mix burn` で A 起動と初回 p4 初期化、Ethernet SSH、B 起動/確定、失敗時 A 復帰を実機確認 | host format/test、Brain firmware build、既存 SSH/NCM/HOST/rollback の回帰確認 |
| P1: UI/デモ/永続化 | 実機で画面遷移、再起動後のメモ保持、A/B 更新時の旧メモ移行、二重唱の完走を確認 | 各画面を往復、メモ保存・再起動・A/B 更新後の保持、描画負荷測定 |
| P2: Wi-Fi・USB audio・BLE | USB 音声・録音を実機確認。Wi-Fi 設定と Bluetooth/BLE を移植し、実験用 kernel をビルド済み | 正常/誤 PSK/機器なし/切断、再起動後保存、BLE と BT 排他 |
| P3: Kernel/DTB ビルド基盤 | 実験用 bundle ビルド・fwup テスト済 | 正確な source revision/config/toolchain、再現手順、HOST/NCM の同一性、別 SD で復旧可能 |
| P4: キーボード | patch 適用・ビルド済 | 音量−・戻る・記号キーの evdev event、組合せキーの回帰 |
| P5: PWM 調光 | patch 適用・ビルド済。明示的に有効化 | I2C1 との pinmux 競合確認、全段階と起動時復元、表示/入力/音声回帰 |
| P6: BU26154 | 組み込み driver ビルド済 | 内蔵スピーカー、ヘッドフォン、マイク、出力切替、USB audio 回帰 |
| P7: RTC・素材・診断 | 実機で RTC 書き込みと再起動後の復元を確認。起動診断と公開素材の生成手順を追加 | RTC の電源断後の保持と NTP 整合、音声素材の再生成と欠損時動作、ログ容量 |
| P8: 遠隔更新 | 提案段階 | 既存 A/B 更新を基盤とした認証・署名・復旧設計 |

## 移植元との動作の対応

- 最新のデモ 8 種、矢印キーでのデモ選択、手書きメモ、再起動メニュー、Wi-Fi 設定と接続失敗時の切り戻し、音声・録音、BLE センサー表示を取り込んだ。移植元で取り下げたメーターとスタンバイは対象外。
- SSH 接続・ファイル転送、USB の役割切り替え、Wi-Fi 接続の管理と再接続は NervesSSH、System の USB 切り替え、VintageNet を使用する。デバッグ用の状態表示と Kiosk の再起動は IEx から実行できる。
- 機体の再起動と通常の終了レポートは PR #49・#50 で導入した設定を使う。Kiosk は前回の終了レポートとクラッシュダンプをデータ領域に保存する。実機では異常終了後に物理リセットが必要だった例がある。 [実機検証記録](worklog/20261130-feature-port.md#予備-sd-での実機追試)
- 機体の外部給電と電池の状態を表示する。充電電流を直接設定する機能は、下記の安全性確認が残るため対象外。

## 実機検証の順序

- 予備 SD で既存 firmware を保存。`mix burn` は p4 を初期化するためバックアップする。
- host: `cd examples/hello_kiosk && mix deps.get && mix format && mix test`。
- root: `scripts/fetch_boot_assets.sh`、`scripts/check.sh`、`scripts/check_fwup.sh`、`mix brain.system.build`。
- example: `MIX_TARGET=brain mix deps.get`、`MIX_TARGET=brain mix firmware`。
- blank SD の `mix burn` → boot → SSH/IEx → Kiosk → USB mode → `mix upload` → rollback。
- P1/P2 は機能ごとに結果を worklog へ記録。RAM 128 MiB 機で長時間のメモリ、描画、音声遅延も計測する。

## System 側の保留項目

[実験用 bundle の作成手順](../boot/README.md#実験用カーネルと-dtb) で、キーマップ 2 本、BU26154 3 本、PWM DT 1 本を固定 kernel の source に適用する。
DRM debugfs の生 DCS コマンドは調査用。
`mix upload` は rootfs だけを更新する。shared p1 の kernel/DTB を変更する際は A/B rollback が boot assets を戻さないことを前提に、別 SD で検証する。

実験元のスタンバイは `4dad589` で取り下げられた。遠隔更新は実験元でも提案段階。
RTC 書き込みは明示的に有効化した firmware で実機確認する。
充電制御の検証には電池温度と実電流の監視、異常時停止、回路確認が必要。

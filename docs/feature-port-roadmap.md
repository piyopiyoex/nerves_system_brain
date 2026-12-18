# PW-SH6 機能移植ロードマップ

更新: 2026-12-17。対象は `hello_kiosk_brain` の実験成果をコミュニティ System に取り込む作業。
移植元の比較基準は `hello_kiosk_brain` の `4a28d18`。
設計判断は [ADR 0013](adr/0013-feature-port-boundaries.md)、今回の作業内容は
[2026-11-30 作業記録](worklog/20261130-feature-port.md) を参照。

「実装済」はコードが存在すること、「検証済」は指定した環境で受入条件を満たすことを意味する。
P0〜P8 は従来の移植記録を保持し、新しい実験成果の比較・移植は P9 以降で管理する。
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
- root: `tools/fetch_boot_assets.sh`、`tools/check.sh`、`tools/check_fwup.sh`、`mix brain.system.build`。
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

## 2026-12-17 追補: feature branch と次段階

### 比較基準

- 移植先: `nerves_system_brain` `59aa59fed604c95f80ff342c5671e440c77d2d1f`。snapshot は `.git`、`deps`、`_build` を除いた比較で調査開始時の worktree と一致。
- 移植元 main: `hello_kiosk_brain` `4a28d181a4d62d3f4826c243f6f0d6d9f1a989b9`。snapshot は `.git`、`deps`、`_build` を除いた比較で main worktree と一致。
- 移植元の feature 比較対象: ローカル参照 `origin/feature/lid-tablet-mode`、commit `016d220`。feature branch のソースは参照可能。
- Linux/U-Boot fork の完全な source、patch series、feature branch と対応する実機記録は別途確認する。feature branch にある成果物や記録は移植先の検証実績ではない。

### 追加機能の候補

| ID | 項目 | 主な範囲 | 優先度・扱い |
|---|---|---|---|
| F01 | 起動印、早期 watchdog、起動停止対策 | U-Boot / System | A。one-shot boot state と統合し、別の実験 bundle で比較 |
| F02 | BootLoop / PowerCutTest / Endurance | 開発者向け試験 harness | A。明示 opt-in、回数上限、停止・復旧記録が必要 |
| F03 | read-only rootfs、degraded boot、fsync | System / storage | A。既存 A/B+p4 を維持して設計 |
| F04 | 電源・RTC・異常終了ログ | System / example | A。既存 BootTrace、Battery、BrainClock と差分比較 |
| F05 | 追加キー、BU26154、PWM、Bluetooth | kernel / DTB | A。未確認 bundle を安定版にしない |
| F06 | 給電切替、USB/Wi-Fi 復旧、network mode | VintageNet / example | A/B。独自ネットワーク管理は採用しない |
| F07 | 蓋・タブレット、電源ボタン、減光・消灯 | System / example | B。低レベル input と UI policy を分離 |
| F08 | 電池推定・状態・履歴グラフ | example / hardware API | B。実測値・推定値・不明を区別 |
| F09 | 充電制御、4.2 V 系統、熱保護 | hardware / safety | A（安全性）。回路・温度・実電流を確認するまで既定無効 |
| F10 | STR / RTC wake / 復帰 | kernel / hardware API | B（高リスク）。対応 kernel と `strres` を別 bundle で検証 |
| F11 | CPU 低負荷・低消費電力 | example / System | B。UI・監視頻度の最適化を先行 |
| F12 | USB QR reader (CDC ACM) | System / example | B。識別・hotplug・入力上限を設計 |
| F13 | CP2112 / ENV II・III・IV | System / example | B。driver/API と sensor adapter を調査 |
| F14 | RTL8822BU / rtw88 USB 修正 | kernel / firmware | B。patch/config/firmware の実体を確認 |
| F15 | MIDI、動画、音声同期、カメラ UI | optional example | C。ライセンスと 128 MiB 機の負荷を確認 |
| F16 | 遠隔更新・配布 SD image | Nerves/fwup | B。標準 A/B と署名・復旧に統合 |
| F17 | PW-SH7 | model support | C。SH6 安定化後に独立 bundle として調査 |
| F18 | PW-SH1 | model support | C。SH6 とは別の調査・検証対象 |

### P9: baseline と差分台帳

- [x] 比較対象の main/feature commit を記録し、feature branch のアプリ・資材差分を確認する。
- [x] 両 snapshot とローカル参照のファイル単位の同一性を確認する。
- [x] 現行 Nerves 2 firmware を A/B 両 slot に標準 upload して起動し、p4 保持、HOST/NCM 往復、各経路の SSH/IEx、Kiosk process/NIF 起動を確認する。
- [x] 予備 SD と復旧 copy を用意し、意図的な app startup failure から StartupGuard/heart timeout、B への automatic fallback、p4 保持、A slot の修復まで確認する。
- [x] 再生成可能な `key.wav` を checkout/firmware に含め、spare SD の B slot で WAV の存在と `Audio.key() == :ok` を確認する。
- [x] cue-enabled B firmware で物理 key press と USB audio output の key tone を確認する。
- [x] ユーザーが cue-enabled B firmware の Kiosk 表示/touch と USB audio output/headphone での key tone を確認する。
- [x] 上段 6 navigation key (`1/15/104/109/110/111`) を個別に押し、期待どおり表示ページが切り替わることをユーザーが実機確認した。
- [x] Wi-Fi/BT/BLE、追加キー、BU26154、PWM、RTC の試験表を作り、host/CI/build/target の結果を分けて記録する。未実施項目は明示する。
- [x] 実機の機種、SD 情報、給電状態、実機 boot asset hash、firmware UUID、結果を記録する。SD の型番/個体 ID は未採取。

P9 の調査記録は [2026-12-17 baseline worklog](worklog/20261217-experimental-feature-baseline.md)。静的比較、Nerves 2 build、実機 A/B upload/fallback/修復、p4 保持、HOST/NCM 往復、Kiosk process/NIF、表示/touch、headphone の key tone、上段 6 navigation key の実機確認を記録した。Wi-Fi/BT/BLE、BU26154、PWM、RTC は test matrix に実施不能/未試験理由を記録する。P9 の完了条件は満たした。

### P10: 起動信頼性・再現可能な boot bundle

- [x] 固定 U-Boot source revision、buildbrain release、U-Boot environment size、A/B に必要な command を記録する。
- [x] `early-wdog` と `reliable-boot` を別の出力先へ再現 build し、固定 kernel/DTB と manifest を含める。`boot/` の stable assets は変更しない。
- [x] B000FF loader packaging を stock release と byte 単位で照合する。
- [x] early watchdog を example から明示 opt-in で解除・記録する実装を追加する。
- [x] 明示開始・最大100回・停止 file・外部5V gate・CSV 記録を持つ BootLoop harness と、pre-application hang の fault-injection option を追加する。通常設定は無効。
- [x] host test 21 件、clean Nerves System build、watchdog opt-in firmware build を確認し、標準 `mix upload` で予備 SD の A/B 両 slot に配置・validation する。
- [x] p1 の raw stock backup と loader copy を保持し、reliable-boot bundle を spare SD に配置して実機起動を確認する。
- [x] 外部給電下で stock baseline 30 boot、reliable-boot 30 boot 以上を確認する。candidate は停止転送のタイミングにより33件を記録した。
- [x] pre-application hang の fault injection 後に validated slot へ戻ること、RTC persistent mark、p4 data 保持、normal firmware への修復を確認する。StartupGuard/heart の app failure fallback は P9 で確認済み。

進捗と測定結果は [P10 boot reliability worklog](worklog/20261217-boot-reliability.md)。実機確認は外部給電の spare SD のみで進める。
100/300 boot の長時間 endurance、電池のみの watchdog reset、物理電源断は、この段階の確認範囲から外し、追加の安全確認後に行う。

### P11〜P19: 進捗

| 段階 | 主対象 | 実施内容と完了条件 |
|---|---|---|
| P10 起動信頼性・boot bundle | F01/F02/F05 | 上記の P10 checklist と worklog を参照。300 回は安定候補の目標であり、移植先の実績ではない。 |
| P11 read-only・電源断耐性 | F02/F03/F04 | 実装と host/build/実機 A/B 確認済み。物理電源断試験は未完了。layout を維持し、rootfs runtime write、p4 mount policy、同期書き込みを定義。 |
| P12 電池観測・接続回復 | F04/F06/F08/F14 | 読取専用の残量推定曲線、p4 への電池履歴・イベント記録、Kiosk 履歴画面を実装。host test 済み、実機未更新。実機再校正、給電切替、VintageNet 接続回復は未完了。誤 PSK、dongle 不在、5V 抜差し、USB 再列挙も確認する。 |
| P13 蓋・表示・浅い standby | F07/F11 | アプリ側の初期実装・堅牢化・switch 初期状態取得・sysfs 自動検出あり（[再同期](worklog/20261218-p13-switch-sync.md)）（[追加記録](worklog/20261218-p13-hardening.md)）。表示障害回復を追加（[記録](worklog/20261218-p13-display-recovery.md)）。host/build/実機未検証。[source 整合性](worklog/20261218-p13-source-consistency.md)。詳細は [worklog](worklog/20261218-p13-standby.md)。 lid/key policy と input event を分離。電源操作、減光、消灯、復帰を状態機械で扱い、PWM/pinmux、電源別動作、USB/音声/network 回帰を確認する。 |
| P14 USB 周辺機器・センサー | F12/F13 | CDC ACM と CP2112 の config/API を調査。再起動なしの抜差し、機器識別、sensor 値・単位・失敗表示を確認する。 |
| P15 充電制御の安全性 | F09 | 電池仕様、温度、実電流、回路、異常時のハードウェア挙動を確認する。根拠が十分でなければ read-only 観測に留める。通常 firmware の有効化は別 ADR とする。 |
| P16 STR と電池耐久 | F02/F04/F10/F11 | kernel fork と `strres` source、kernel/DTB/modules の整合を確認。alarm/manual wake、給電条件、USB/音声/network 復帰、電流と失敗率を測定する。 |
| P17 Nerves 方式の遠隔更新 | F16 | NervesHub/NervesCloud と管理 HTTPS + fwup を比較。署名、鍵、対象 version、停電・容量不足・通信断・rollback を検証する。共有 p1 の更新は復旧設計ができるまで対象外。 |
| P18 デモ拡充 | F15 | MIDI/動画等を選択導入。source、素材権利、依存、CPU/RAM/firmware 容量、低負荷時の応答を確認する。 |
| P19 対応機種拡大 | F17/F18 | SH7/SH1 の snapshot、DTB、boot、機種差を個別に調査し、別機種の build/boot/recovery を実機検証する。 |

### ストレージ・電源断耐性の進捗

- [x] p1 の4 selector を `ro` にし、既存カード向け task が選択 slot と p1 だけを更新すること、p2/p3/p4 を変更しないことを仮想ディスクで確認。
- [x] `hello_kiosk` の p4 initializer を明示 provisioning state に基づく format とし、existing p4 の mount failure では自動 format しない。
- [x] 小さな永続 record に file sync、atomic rename、directory fsync を導入。target 用 ARM helper を実機で実行。
- [x] Nerves 2 firmware UUID `8a5f2c1f-44be-5bb7-2ef0-3e9eda268098` を予備 SD の A/B 両 slot に標準 `mix upload` し、両方で validation、rootfs `ro`、p4 `rw`、`ready` state、データ sentinel を確認。
- [ ] 予備 SD の物理電源断を30回実施し、各回の有効 checksum と増加した cut count を確認する。external 5V を外すだけでは internal battery が残るため、電源を完全に切る手段を確認する。

実装・検証記録は [read-only rootfs と p4 の電源断耐性](worklog/20261217-storage-powercut.md)。

実装順の提案は P9 → P10 → P11 → P17。P12/P14/P18 は baseline と kernel bundle の共通化後に並行できる。充電制御は安全性確認まで無効、STR は浅い standby と分ける。

### 共通の移植・検証条件

- `mix firmware` / `mix burn` / `mix upload`、Nerves.Runtime、VintageNet、NervesSSH、LovyanGFX を維持し、独自の release/SSH/network manager を併設しない。
- 実験 bundle と安定 bundle を分ける。source revision、patch、toolchain、config、hash、license を記録する。
- 予備 SD と復旧経路を用意する。共有 p1 の kernel/DTB は A/B rollback の対象外。
- host test、System build、firmware build、実機結果を個別に記載し、未実施を成功扱いしない。
- 充電・STR・bootloader の変更は安全性、安定性、復旧性をそれぞれ確認する。

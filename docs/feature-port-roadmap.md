# PW-SH6 機能移植ロードマップ

更新日 2026-12-22。`hello_kiosk_brain` の実験成果をコミュニティ System に取り込む。
現行の比較基準は、移植元の `origin/feature/lid-tablet-mode` の `9ebaac7` と、移植先 `main` の `4db3474`。
全候補を移植対象とし、動画・MIDI はビルド時に選択できるデモとして実装する。
構成と責務は [基本設計](feature-port-design.md)、従来の移植記録は [2026-11-30 作業記録](worklog/20261130-feature-port.md) を参照。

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

- main 基準でデモ 8 種、矢印キーでのデモ選択、手書きメモ、再起動メニュー、Wi-Fi 設定と接続失敗時の切り戻し、音声・録音、BLE センサー表示を取り込んだ。feature branch の待機機能は P13・P16 で扱う。
- SSH 接続・ファイル転送、USB の役割切り替え、Wi-Fi 接続の管理と再接続は NervesSSH、System の USB 切り替え、VintageNet を使用する。デバッグ用の状態表示と Kiosk の再起動は IEx から実行できる。
- 機体の再起動と通常の終了レポートは PR #49・#50 で導入した設定を使う。Kiosk は前回の終了レポートとクラッシュダンプをデータ領域に保存する。実機では異常終了後に物理リセットが必要だった例がある。 [実機検証記録](worklog/20261130-feature-port.md#予備-sd-での実機追試)
- 機体の外部給電と電池の状態を表示する。P15 の充電制御コードと設定画面は実験 build に限って有効とし、通常 build は読み取り専用にする ([ADR 0016](adr/0016-charge-controlは明示opt-inにする.md))。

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

実験元 main では初期のスタンバイが `4dad589` で取り下げられた。feature branch にある待機と遠隔更新の実装を、それぞれ P13・P16 と P17 の起点にする。
RTC 書き込みは明示的に有効化した firmware で実機確認する。
充電制御の検証には電池温度と実電流の監視、異常時停止、回路確認が必要。

## feature branch の比較と移植対象

### 比較基準

- 2026-12-17 の調査は移植先 `59aa59f`、移植元 main `4a28d18`、feature `016d220` を使用した。snapshot の照合結果は [baseline 作業記録](worklog/20261217-experimental-feature-baseline.md) にある。
- 現行のローカル参照 `9ebaac7` は移植元 main `4a28d18` から178コミット先、`016d220` から14コミット先。後者のコード変更は `TouchWatch` の追加 `042d8c2`。
- PW-SH5・PW-SH7 の蓋センサーは移植元の引き継ぎ書にある別 kernel fork の変更を参照する。Linux/U-Boot fork や外部成果物は対応 source・patch・config を確認し、移植先の実機実績は別途記録する。

### 機能と担当段階

| ID | 項目 | 主な範囲 | 担当段階・現在地 |
|---|---|---|---|
| F01 | 起動印、早期 watchdog、起動停止対策 | U-Boot / System | P10。実験 bundle と A/B の試験済み |
| F02 | BootLoop / PowerCutTest / Endurance | 開発者向け試験 | P10/P11/P16。BootLoop とストレージ試験を実装済み、物理電源断と STR 耐久は残作業 |
| F03 | read-only rootfs、degraded boot、fsync | System / storage | P11。実装済み、p4 障害時の実機確認と表示が残作業 |
| F04 | 電源・RTC・異常終了ログ | System / example | P11/P12/P16。既存 `BootTrace`、`Battery`、`BrainClock` を拡張 |
| F05 | 追加キー、BU26154、PWM、Bluetooth、音声出力選択 | System / example | P10/P13。既存実験 bundle の実機確認と出力設定 |
| F06 | 給電切替、USB/Wi-Fi 復旧、回線選択 | VintageNet / example | P12。VintageNet に統合 |
| F07 | 蓋・タブレット、電源ボタン、減光・消灯 | System / example | P13。蓋検出とキー抑止から着手 |
| F08 | 電池推定・状態・履歴グラフ | example / hardware API | P12/P15。基礎を実装済み、実機追試と表示の追加 |
| F09 | 充電制御、4.2 V 系統、熱保護 | hardware / System | P15 の制御ロジックを実装。温度・電流・回路の確認後に実験機で有効化 |
| F10 | STR / RTC 起床 / 復帰 | kernel / hardware API | P16。対応 kernel と `strres` を確認 |
| F11 | CPU 低負荷・低消費電力 | example / System | P13/P16。描画・監視頻度の最適化から着手 |
| F12 | USB QR reader (CDC ACM) | System / example | P14。機器識別と hotplug を追加 |
| F13 | CP2112 / ENV II・III・IV | System / example | P14。driver と sensor adapter を追加 |
| F14 | RTL8822BU / rtw88 USB 修正 | kernel / firmware | P12。patch/config/firmware の実体を確認 |
| F15 | MIDI、動画、音声同期、カメラ UI | example | P18。動画・MIDI を実装し、カメラは既存機能を拡張 |
| F16 | 遠隔更新・配布 SD image | Nerves/fwup | P17。標準 A/B と配信・復旧を統合 |
| F17 | PW-SH7 | 機種対応 | P19。キー定義を整合し、機種別 bundle を検証 |
| F18 | PW-SH1 | 機種対応 | P19。起動、DTB、音声を個別に調査 |
| F19 | LRADC タッチ停止対策 | kernel / example | P13。移植先での競合確認と driver 修正を先行 |
| F20 | PW-SH5 | 機種対応 | P19。キーと蓋の DTS、起動・周辺機能を検証 |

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
| P11 read-only・電源断耐性 | F02/F03/F04 | 実装と host/build/実機 A/B 確認済み。p4 mount failure 時に自動 format せず保存不可を表示することと、物理電源断後の checksum・p4 保持を確認する。動作中リセットの結果は別に記録する。 |
| P12 電池観測・接続回復 | F04/F06/F08/F14 | 残量推定・履歴画面と battery history の24/12/6時間レンジ・選択イベント点線を実装。host test と OTA 起動を確認し、IEx で時間範囲の選択値と点線描画 command を確認した。物理タッチと表示の目視、予備 SD の時刻同期前後・5V event・再起動後履歴は未確認。回線4モード、誤 PSK、ドングルなし、5V 抜き差し、USB 再列挙と RTL8822BU の復旧も引き続き検証待ち。 [worklog](worklog/20261222-p12-battery-history.md) |
| P13 蓋・タッチ・表示・浅い待機 | F05/F07/F11/F19 | 蓋・タブレット状態取得とキー抑止は PR #67 で実装・実機確認済み。TouchWatch は host test / CI / firmware build を確認し、後続 OTA で slot A 起動・validation と `mode: :normal`, `kicks: 0` を確認した。固着注入と物理復旧は未確認。PWM0 の完全消灯・復帰順序は PR #72 で main に統合し、OTA で slot A 起動と sysfs / GPIO register の遷移を確認済み。画面が目視で完全消灯することは未確認。PSWITCH 短押し standby 切替・2 秒長押し確認画面を実装し host test / Brain firmware build / OTA を確認済み。slot B / Valid、PowerButton 起動、Kiosk の状態遷移を IEx 通知模擬で確認した。物理ボタン操作と fallback は未確認。次は PSWITCH の物理操作、既存キーマップ・音声・BT/BLE、5V 有無別復帰を確認する。 [TouchWatch](worklog/20261221-touch-watch.md)、[Backlight](worklog/20261221-backlight-off-restore.md)、[PSWITCH](worklog/20261221-p13-power-button.md) |
| P14 USB 周辺機器・センサー | F12/F13 | QR reader は独立 PR で実装、CI、OTA 起動を確認済み。scanner がないため実読み取りは未確認。ENV II/III/IV は parser、kernel module、firmware と no-adapter OTA 起動を確認済み。ENV hardware がないため、実読み値、機種判別と hot-swap は実機確認待ちとする。 [QR worklog](worklog/20261221-p14-qr-reader.md)、[ENV worklog](worklog/20261221-env-sensors.md) |
| P15 充電制御 | F08/F09 | `ChargerPolicy`、HW_POWER adapter、50 / 80 / 120 / 200 / 300 mA の設定画面を実装。`BRAIN_KIOSK_CHARGER_CONTROL=1` の明示 opt-in build 以外は読み取り専用。host test 98 件成功。PW-SH6 で電池 3512 mV、5V あり、charge register `0x00010000` を読み取り、PMU 書き込みなし。電池温度・実電流・回路の確認と充電動作の実機試験は未実施。 [worklog](worklog/20261222-charging-control.md) |
| P16 STR と電池耐久 | F02/F04/F10/F11 | P13 の後、kernel/DTB/modules の整合を確認する。手動・アラーム起床、RTC の順序、給電別動作、画面・入力・USB・音声・回線復帰を通してから反復試験を行い、電流と失敗率を記録する。 |
| P17 Nerves 方式の遠隔更新 | F16 | 署名済み manifest と HTTPS 配信を選択。設定画面、Ed25519 / 機種 / metadata / SHA-256 検証、A/B inactive slot 適用、手動 rollback、配布スクリプトを実装。PW-SH6 で bounded streaming、サイズ超過の拒否、署名済み seq 2 の適用・再起動・確定を確認し、CI 全件成功後 PR #76 を main に統合済み。production signing key による配信、通信断・容量不足・起動失敗の注入は未確認。 [worklog](worklog/20261222-in-app-firmware-update.md) |
| P18 デモ拡充 | F15 | 動画 PR #74 と MIDI PR #75 は main に統合済み。PW-SH6 OTA で MP4/MJPEG/WAV、停止、standby 復帰、MIDI の Kiosk 状態遷移・再生 Port・停止・履歴を確認済み。MIDI の入力は IEx 模擬で、聴感・物理操作は未確認。 |
| P19 対応機種拡大 | F17/F18/F20 | PW-SH6 の機能を基準に PW-SH5・PW-SH7 の boot、キー、蓋、音声・USB、復旧を機種別に確認する。PW-SH1 は起動・DTB・音声を先に調査し、個別 bundle で検証する。 |

### ストレージ・電源断耐性の進捗

- [x] p1 の4 selector を `ro` にし、既存カード向け task が選択 slot と p1 だけを更新すること、p2/p3/p4 を変更しないことを仮想ディスクで確認。
- [x] `hello_kiosk` の p4 initializer を明示 provisioning state に基づく format とし、existing p4 の mount failure では自動 format しない。
- [x] 小さな永続 record に file sync、atomic rename、directory fsync を導入。target 用 ARM helper を実機で実行。
- [x] Nerves 2 firmware UUID `8a5f2c1f-44be-5bb7-2ef0-3e9eda268098` を予備 SD の A/B 両 slot に標準 `mix upload` し、両方で validation、rootfs `ro`、p4 `rw`、`ready` state、データ sentinel を確認。
- [ ] 予備 SD の物理電源断を30回実施し、各回の有効 checksum と増加した cut count を確認する。external 5V を外すだけでは internal battery が残るため、電源を完全に切る手段を確認する。

実装・検証記録は [read-only rootfs と p4 の電源断耐性](worklog/20261217-storage-powercut.md)。

### 次の実装順

1. 蓋・タブレット検出とキー抑止は PR #67 で完了。TouchWatch は後続 firmware の slot A 起動と service status を確認したが固着時の復旧は未確認。PWM0 GPIO3_4 の完全消灯・復帰は PR #72 で main に統合済み。PSWITCH は firmware build / OTA と IEx 通知模擬まで確認済み。物理短押し・長押しと fallback を確認する。P11 の保存不可表示は別のアプリ変更とする。
2. P13 のタッチ・音声・表示と P14 の USB 周辺機器を候補 kernel で進める。P12 の電池表示と VintageNet の変更は実装を独立させ、RTL8822BU の復旧は対象アダプタの識別と patch の確認後に実機試験する。
3. P17 は署名付き HTTPS 配信と既存 A/B slot を使う。P18 の動画 PR #74 と MIDI PR #75 は main に統合済み。P15 の制御コードは既定無効で実装した。充電の実機試験と P11 の物理電源断試験は計測・復旧の準備が揃ってから行う。
4. P16 の STR と途中再開は浅い待機と通常再生の検証後に進める。P19 の機種別検証は PW-SH6 の候補 bundle が再生成でき、復旧手順を確認できた段階で始める。

ユーザーから共有された初回の実機情報は、PW-SH6、NCM の `usb0` 経由で SSH 接続可能、firmware `c4886733-0f26-5aac-d3e9-c1bfe6ba5b43`、slot A が Valid、時計未同期。設計時点では対象の起動情報として扱い、給電条件、SD、boot assets、各機能の状態は最初の実機確認で記録する。

### 共通の移植・検証条件

- `mix firmware` / `mix burn` / `mix upload`、Nerves.Runtime、VintageNet、NervesSSH、LovyanGFX を維持し、独自の release/SSH/network manager を併設しない。
- 実験 bundle と安定 bundle を分ける。source revision、patch、toolchain、config、hash、license を記録する。
- 予備 SD と復旧経路を用意する。共有 p1 の kernel/DTB は A/B rollback の対象外。
- host test、System build、firmware build、実機結果を個別に記載し、未実施を成功扱いしない。
- 充電・STR・bootloader の変更は安全性、安定性、復旧性をそれぞれ確認する。

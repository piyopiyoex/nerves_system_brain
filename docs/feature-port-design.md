# Brain 実験機能移植の基本設計

更新日 2026-12-22。対象と実装順は [機能移植ロードマップ](feature-port-roadmap.md) を参照。

## 目的と対象

`hello_kiosk_brain` の実験成果を Nerves System と `examples/hello_kiosk` に取り込む。PW-SH6 から着手し、動画・MIDI を含むデモ、周辺機器、電源管理、遠隔更新、対応機種の追加までを対象にする。デモを含めるかは firmware のビルド時に選べるようにする。

比較基準は移植元のローカル参照 `origin/feature/lid-tablet-mode` の `9ebaac7` と移植先 `main` の `4db3474`。移植元の kernel fork や機種別 DTB は別の成果物として出典を追う。比較と実装・検証の進捗はロードマップに記録する。

## 構成と責務

| 層 | 担当 |
|---|---|
| System | U-Boot、kernel、DTB、driver、firmware、機種ごとの設定と boot bundle、ハードウェアへの低レベル操作。必要なモジュールは対象 kernel と同じ source・config・toolchain で生成する。 |
| `examples/hello_kiosk` | 入力・画面状態、周辺機器の利用例、電池・診断の表示、音声・動画・MIDI、更新の操作。機能の利用可否は実際のデバイスや設定から判断する。 |
| Nerves | `mix firmware`、初回の `just burn`、`mix upload`、Nerves.Runtime の validation、VintageNet、NervesSSH を継続利用する。 |
| 開発・検証 | build manifest、試験の明示開始・停止、予備 SD での回帰試験と復旧。試験結果は `docs/worklog/` に残す。 |

実験用 boot bundle は [既存のビルド手順](../boot/README.md#実験用カーネルと-dtb) に沿って個別に生成する。manifest には source revision、patch、config、toolchain、成果物のハッシュ、機種と USB モードを記録する。PW-SH6 の HOST/NCM は同じ DTS を起点にし、機能追加後も両方を検証する。shared p1 の boot assets は A/B rollback の対象外のため、候補ごとに予備 SD と復旧用の copy を用意する。 [移植方針 ADR](adr/0013-feature-port-boundaries.md)

## 入力・表示・省電力

- **蓋・タブレット**　System が `gpio-keys` の `brain-lid` を提供する。Kiosk は起動時に evdev の現在値を取得し、`SW_LID` と `SW_TABLET_MODE` から開・閉・タブレットを判定する。閉・タブレット時は物理キーを抑止し、開いた後に保留中のキー状態を持ち越さない。デバイスが無ければ従来どおり入力を受け付ける。移植元は `47fd65b` と `priv/dtb/README.md`。
- **画面・電源ボタン**　通常表示、無操作減光、浅い待機、電源オフ操作を Kiosk の状態遷移として扱う。電源ボタンの短押し・長押し、蓋開閉、5V の変化を入力にする。PWM/pinmux と消灯・復帰は System 側で検証し、アプリは復帰時に保存した明るさを戻す。既存のキー・タッチ・USB・音声も併せて確認する。
- **タッチ停止**　移植先の LRADC ドライバで ADC とタッチの割り込み処理を照合し、同じ競合が確認できた場合は driver を修正する。移植元 `042d8c2` の `TouchWatch` は診断と実験用復旧の参考にする。復旧処理を試す構成は対象 kernel を限定し、試行と結果を個別に記録する。
- **CPU 負荷**　描画更新・ポーリングの頻度を見直し、操作応答とアイドル負荷を測る。クロック・電圧変更は独立した実験として、給電状態ごとの動作を確認する。
- **STR と RTC 起床**　浅い待機の検証後、`strres` と対応 kernel を組み合わせた実験 bundle で検証する。RTC 書き込みを止めてから suspend し、復帰時に RTC から時刻を復元してから定期処理を戻す。手動・アラーム起床、USB・ネットワーク・音声・表示・タッチの復帰を個別に検証する。移植元は `46fa2c2`、`3a93bf3`、`bc46486` と `src/str_test/`。

## 電源・ストレージ・接続

- **電池と診断**　`Battery`、`PowerLog`、`BatteryScreen`、`BootTrace`、`BrainClock` を拡張する。実測電圧・外部給電、推定残量、取得できない充電状態を区別する。履歴の時刻同期と既存ログの読み込みを保ち、12時間表示と選択イベントの灰色点線を追加する。充電制御が提供するデータも、実測か推定かを区別して表示する。
- **充電制御**　電池・回路仕様、温度の取得元、実電流、5V 再接続時の挙動、異常時の停止条件を確認する。充電電流設定、4.2 V 系統の復帰、温度保護はこの確認を前提に実験用構成へ入れる。通常 firmware の有効化は検証結果を基に別 ADR で判断する。
- **保存と耐久**　p2/p3 は `ro`、p4 は永続データ用とし、既存 `StorageInit` と `DurableFile` を使う。p4 が利用できない状態を Kiosk に表示し、必要な一時データは `/tmp` を使う。`BootLoop` と `StoragePowerCutTest` を土台に、動作中リセットと物理電源断を別の試験として記録する。`Endurance` は STR/RTC 起床が個別に通ってから追加する。各試験に回数上限・停止条件と結果の記録を持たせる。 [保存仕様](storage.md)
- **ネットワーク**　自動・有線のみ・Wi-Fi のみ・接続しない、の選択を VintageNet の構成に反映する。5V 再接続や USB デバイスの再列挙後は、アダプタの存在とリンク状態を観測して復旧する。RTL8822BU は rtw88 の source・patch・config・firmware を照合し、ドングルなしの有線機や共有 USB ハブ上の周辺機器への影響も確認する。移植元は `2054145`、`f6568a5`、`b39d938`。

## 周辺機器とデモ

| 機能 | 構成と動作 |
|---|---|
| 追加キー・音声・Bluetooth | 既存実験 kernel のキーマップ、BU26154、PWM、Bluetooth を検証する。Kiosk の音声出力に「自動（内蔵優先）」「USB」を加え、既存の USB 録音・BT スピーカー・BLE の動作を確認する。 |
| QR リーダー | 外付け USBKey Module (VID:PID `6666:7777`) が CDC ACM で送る読み取り結果を Kiosk が受け取る。固定の `ttyACM0` への依存を解消し、機器識別・再接続・長さ上限・不正 UTF-8 を扱う。タッチ/キー画面に接続状態と直近4件を表示し、service 内の履歴は20件に制限する。読み取り値から別の操作を起動する機能ではない。移植元は `98ad282`。進捗と実機確認範囲は [P14 QR worklog](worklog/20261221-p14-qr-reader.md) を参照。 |
| ENV II / III / IV | System の `hid-cp2112` が公開する I2C bus を識別し、Kiosk が機種判別と温度・湿度・気圧の表示を行う。アダプタとセンサーの抜き差しに追従し、取得不能時は古い値を現在値として表示しない。移植元は `56846b6` と `0641ab3`。 |
| 動画 | `BRAIN_DEMO_VIDEO=1` のビルドで有効にする。`/root/video` の MP4 (MPEG-4 Part 2/MP3、480×320) と MJPEG/WAV を再生し、停止・場面遷移を実装する。i.MX28 PXP とデコーダの依存は native helper として構築し、再生と画面の制御は Kiosk 側に置く。ユーザーが用意する媒体は firmware に含めない。移植元は `3b37b44`、`a701049`、`6da6891`。進捗と実機確認範囲は [動画 worklog](worklog/20261222-video-playback.md) を参照。 |
| MIDI・音声同期 | `BRAIN_DEMO_MIDI=1` のビルドに花のワルツの WAV と時刻付きノート列を収録し、再生開始通知に合わせて鍵盤表示を動かす。電池画面では再生を続け、デモへ戻った際は表示を再開する。停止時は音声を閉じ、再生履歴を永続ログと `PowerLog` に記録する。STR からの再生位置復帰は P16 で扱う。楽譜・音源の再生成手順と出典は `examples/hello_kiosk/scripts/score_tools/` と NOTICE に記録する。移植元は `515d508`、`197f8b6`、`8fa5adb`、`854aee1`。進捗は [MIDI worklog](worklog/20261222-midi-playback.md) を参照。 |
| カメラ | 既存 `CameraMonitor` を使い、移植元の設定・表示に欠けている機能があれば加える。同じカメラ接続処理を共有し、取得失敗や回線復旧時の画面を確認する。移植元は `1312e3e`。 |

媒体・ネイティブツールは出典、再生成手順、ライセンス、配布条件を記録する。MIDI の同梱 WAV は 22.05 kHz モノラル PCM とし、通常 firmware から外す。動画・MIDI ともに、再生中の入力応答、音ずれ、画面を離れたときのリソース解放を記録する。待機からの途中再開は通常の再生・停止を確認してから扱う。

## 遠隔更新・対応機種

- 移植元の `SelfUpdate` から、設定画面での更新確認、版・対象機種・進捗・失敗理由の表示を引き継ぐ。配信は署名済み manifest と標準 Nerves `.fw` の HTTPS とする。公開鍵、対象機種、platform、architecture、firmware UUID と SHA-256 を確認した後、既存 `fwup` `upgrade` task で inactive slot に書き、StartupGuard の validation に接続する。通信前に時計・回線、取得・適用前に給電または残量と保存領域を確認する。HTTPS の証明書検証には Buildroot の CA bundle を使う。配信先は `/root/fw_url` で変更できる。実装と検証範囲は [P17 worklog](worklog/20261222-in-app-firmware-update.md)、A/B 更新仕様は [mix-upload](mix-upload.md) を参照。
- PW-SH5・PW-SH7 は DTB、キー、蓋、USB 役割、音声と初回起動を機種ごとに記録する。PW-SH7 は移植元の実機 DTB と kernel source のキー定義の差を解消してから bundle を生成する。PW-SH1 は専用の起動・音声調査から始める。機種追加は既存の PW-SH6 用成果物と識別できる形で配布する。

## 検証記録

各機能の完了条件は [ロードマップ](feature-port-roadmap.md) に置く。worklog ではホスト試験、System build、firmware build、実機を別々に記録する。実機では機種、給電、USB モード、SD、firmware UUID、boot bundle の revision、操作と結果を残す。共有 boot assets を変更した場合は予備 SD で起動・復旧を確認し、永続化や更新を変更した場合は A/B 両 slot と p4 の保持を確認する。

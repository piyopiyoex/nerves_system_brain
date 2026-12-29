# PW-SH6 の蓋・表示・浅い standby の回帰試験

[ADR 0015](../adr/0015-shallow-standby.md) の動作を確認する。STR と充電制御は対象外。
過去の結果は[基本動作](20261219-p13-hardware-validation.md)、[統合版の起動](20261221-p13-ota-validation.md)、[姿勢の確認](20261221-lid-tablet-mode.md)を参照。以下は試験条件であり、各版の合格記録とは区別する。

## 準備と切り分け

- [アプリ](../../examples/hello_kiosk/README.md)の変更はホスト試験と firmware ビルドで確認する。共有 p1 の kernel と DTB は A/B 更新でも復元されない。変更時は HOST と NCM 両方の DTB を検査し、生成先で `sha256sum -c SHA256SUMS` を実行する。[初回セットアップ](../getting-started.md)に沿って予備 SD で試し、起動不能時は電源を切って正常なカードに戻す。
- [配線と DTB](20261219-p13-lid-tablet-port.md)を確認する。閉蓋時もタブレット信号が立つため、蓋の状態を優先する。入力が見つからない場合は端末で [p13-diagnostics.sh](../../examples/hello_kiosk/scripts/p13-diagnostics.sh) を実行し、デバイス名と sysfs の `capabilities/sw` を確認する。
- 古いイベントで姿勢が戻る場合は、初期同期、EV_SW、SYN_DROPPED の各経路で EVIOCGSW を再取得しているか確認する。取得と通知は別の fd なので短時間の変化は集約され得る。複数の reader では有効な信号を優先し、終了した PID の遅延通知は無視する。取得失敗時は該当 reader の状態を無効化し、専用 reader の再接続を確認する。
- 復帰しない場合は表示の要求値と適用値を分けて確認する。PSWITCH だけが効かない場合は同期後のラッチ消去と再試行を調べる。消去成功までの押下は破棄される。

## 実機の観測

NCM 経由で IEx に接続し、操作の前後で次を確認する。

```elixir
HelloKioskBrain.Kiosk.display_status()
{HelloKioskBrain.Backlight.level(), HelloKioskBrain.Backlight.get()}
Nerves.Runtime.KV.get_active("nerves_fw_uuid")
File.read!("/proc/bus/input/devices")
File.read!("/proc/uptime")
```

`brain-lid` と switch capability、実際の event 番号を確認する。固定 event 番号を仮定しない。`desired` と `recovery.applied`、`recovery.error`、`lid`、`tablet`、`startup_input_ready`、`startup_display_pending` を記録する。

## 合格条件

| ID | 操作 | 期待結果 |
| --- | --- | --- |
| V01 | 開蓋起動 | 同期後に保存輝度、通常操作可能 |
| V02 | 閉蓋起動 | Kiosk 初期化後は消灯維持、開蓋で復帰 |
| V03 | 通常開蓋・閉蓋・タブレットへ順に変更 | lid/tablet が実際の姿勢と一致 |
| V04 | 閉蓋中のキー・タッチ・短押し | 消灯維持、画面操作なし |
| V05 | タブレットモードでキー・タッチ | キー抑止、タッチ操作可能 |
| V06 | 無操作で減光・消灯 | 設定 timeout に従い desired/applied が一致 |
| V07 | 消灯中のキー・タッチ・短押しを個別に試す | 復帰のみ、最初の操作でメニュー等を実行しない |
| V08 | 輝度を 4 に設定し減光・復帰・再起動 | 保存値 4 を維持 |
| V09 | 手書き途中で閉蓋 | 未確定 stroke を破棄、確定済みデータ維持 |
| V10 | Input の異常終了（予備 SD・SSH 接続下） | 新 PID への再購読、操作復帰、Kiosk の状態維持 |
| V11 | 蓋センサーのない旧 bundle で起動 | timeout 後に操作可能、検出継続 |
| V12 | 開閉・姿勢変更・復帰を繰り返す | 入力固着・意図しない操作・再起動なし |
| V13 | 電池・外部給電それぞれで standby | 通信維持を確認し、消費電力は別途測定 |

V10 は通常動作確認後に実施する。IEx で `Process.whereis(HelloKioskBrain.Input)` を確認し、PID が得られた場合に限り `Process.exit(pid, :kill)` で障害を注入する。再起動後の PID と表示状態を記録する。復旧しない場合は追加の kill を繰り返さずログを保存する。V11 は別カードで実施し、実機のセンサー配線を変更しない。

## 記録と完了判定

各 ID に日時、commit（dirty 差分も記録）、firmware UUID、bundle checksum、給電条件、操作回数、期待値、観測値、PASS/FAIL/未実施を記録する。初回は各操作を個別に確認し、その後 V12 を暫定 30 サイクル実施する。30 回は今回の提案値であり、耐久性保証ではない。

失敗時はログを保存し、原因を切り分けてから修正する。bootloader・kernel 初期化中の点灯は別課題。消灯は SoC suspend や電力削減の証明ではない。全必須動作の確認まで安定 bundle に昇格しない。

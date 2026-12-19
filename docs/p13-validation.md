# P13 総合検証ガイド

対象: PW-SH6 の蓋・タブレット・表示・浅い standby。STR、充電制御、共有 boot 領域の遠隔更新は対象外。
設計判断は [ADR 0015](adr/0015-shallow-standby.md) を参照する。

## 1. 現在の証拠

- 基本 standby、キー・タッチ・短押しによる復帰、保存輝度 4 の再起動後の復元は旧 firmware で実機確認済み。[実機記録](worklog/20261219-p13-hardware-validation.md) を参照。
- 実験用 `o/pwsh6-p13-lid-v2` の生成成功ログあり。checksum 照合結果は未取得。
- 最新の統合実装の formatter、ExUnit、firmware build、実機試験は未確認。旧 firmware の成功を引き継いで合格扱いしない。

## 2. ホスト側の検証（後日実施）

リポジトリ root から実行する。各段階が失敗したら次へ進まない。

```sh
git status --short
git diff --check
just app-check
```

formatter の差分があれば `just app-format` 後に内容を確認して再試験する。Input restart test は実 Supervisor と Input を使うが、Kiosk callback は直接呼び出す。自動クラッシュ復旧全体を保証するものではない。

既存の実験 bundle を確認する（再生成する場合は未使用の出力先を指定する）。

```sh
bash -c 'cd o/pwsh6-p13-lid-v2 && sha256sum -c SHA256SUMS'
```

4 ファイルの OK を確認する。checksum は転送・保存時の整合性確認であり、GPIO の実機適合性を証明しない。

```sh
env BRAIN_BOOT_DIR="$PWD/o/pwsh6-p13-lid-v2" just firmware
```

ARM helper の build と firmware 生成結果を記録する。build した firmware に実験用 bundle が含まれることを確認してから書き込む。

## 3. 予備 microSD への導入

[初回セットアップ](getting-started.md) の microSD 書き込み・USB モード手順に従う。既存の正常起動カードを保管し、データをバックアップする。書き込み対象は予備 microSD のみとし、eMMC や PC のディスクを選ばない。上記で生成した firmware を使用し、通常 bundle で再生成しない。

共有 p1 の kernel/DTB は通常の A/B upload では置換できない。実験用 bundle を導入する目的で `just upload` を使わない。起動不能時は電源を切り、正常起動カードに戻す。

## 4. 実機の観測

NCM 接続時は `just console` で IEx に接続する。

```elixir
HelloKioskBrain.Kiosk.display_status()
{HelloKioskBrain.Backlight.level(), HelloKioskBrain.Backlight.get()}
Nerves.Runtime.KV.get_all()
File.read!("/proc/bus/input/devices")
File.read!("/proc/uptime")
```

`brain-lid` と switch capability、実際の event 番号を確認する。固定 event 番号を仮定しない。`desired` と `recovery.applied`、`recovery.error`、`lid`、`tablet`、`startup_input_ready`、`startup_display_pending` を記録する。

## 5. 合格条件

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

## 6. 記録と完了判定

各 ID に日時、commit（dirty 差分も記録）、firmware UUID、bundle checksum、給電条件、操作回数、期待値、観測値、PASS/FAIL/未実施を記録する。初回は各操作を個別に確認し、その後 V12 を暫定 30 サイクル実施する。30 回は今回の提案値であり、耐久性保証ではない。

失敗時はログを保存し、原因を切り分けてから修正する。bootloader・kernel 初期化中の点灯は別課題。消灯は SoC suspend や電力削減の証明ではない。全必須動作の確認まで安定 bundle に昇格しない。

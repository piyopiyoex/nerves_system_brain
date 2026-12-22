# Brain 実験機能移植の基本設計

更新日 2026-12-22。現時点の残作業と着手順は[機能移植ロードマップ](feature-port-roadmap.md)、実装・検証の経緯は [worklog](worklog/README.md) を参照。

## 目的

`hello_kiosk_brain` の主要機能を PW-SH6 向け Nerves System と `examples/hello_kiosk` に段階的に移植する。動画・MIDI など容量の大きい任意デモは firmware のビルド時に選べるようにし、通常構成に不要な素材や helper を含めない。

## 責務

| 層 | 責務 |
|---|---|
| Nerves System | U-Boot、Linux、DTB、driver、firmware、機種固有設定と boot bundle。必要な kernel module は対象 kernel の source・config・toolchain と一致させる。 |
| `examples/hello_kiosk` | 画面・入力状態、周辺機器の利用例、電池・診断表示、任意デモ、更新操作。機能の利用可否は検出した機器と明示設定から判断する。 |
| Nerves 標準機構 | firmware build、`mix burn`、`mix upload`、A/B validation、VintageNet、NervesSSH を継続利用する。 |
| 検証 | host test、System build、firmware build、実機確認を分ける。各結果と未確認事項は `docs/worklog/` に記録する。 |

## 実装・配布の境界

- 固定 boot assets と実験用 bundle を分ける。bundle には source revision、patch、config、toolchain、対象機種、USB モード、成果物 hash を記録する。
- HOST と NCM は同じ DTS を起点にする。shared p1 の boot assets は A/B rootfs rollback の対象外なので、変更時は予備 SD と復旧 copy を使う。
- 実験的な kernel、充電、RTC、待機機能は明示 opt-in とする。未確認の機能を通常 firmware で有効にしない。
- 既存の入力、表示、音声、network、storage と A/B 更新の回帰を確認してから、機能固有の受入条件を追う。
- 回線選択は VintageNet で `eth0` / `wlan0` を設定する。開発接続用 `usb0` は全モードで維持し、interface を直接 kill したり USB port の給電を操作したりしない。
- 素材、native helper、kernel patch は出典、生成手順、license と配布条件を記録する。

詳細な移植元比較は [baseline worklog](worklog/20261217-experimental-feature-baseline.md)、機能別の実装と確認範囲は [worklog 索引](worklog/README.md) を参照。

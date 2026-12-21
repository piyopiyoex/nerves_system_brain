# P13 総合レビューと検証準備

## 今回の変更

閉蓋とタブレットモードのキー抑止条件を Standby.keyboard_blocked?/1 に集約した。Input の snapshot 集約から Standby の状態遷移までを組み合わせた回帰テストを追加した。ADR 0015 に同期・障害時の方針を集約した。

## 後日の検証順序

1. `just app-format`、`just app-check`、`just check-license`。
2. 実験用 boot bundle を生成し、予備 SD で起動する。
3. 開蓋・閉蓋・タブレットの各姿勢で起動時状態を確認する。
4. 閉蓋中のキー・タッチ・PSWITCH、復帰直後の誤操作、手書き中断を確認する。
5. センサー喪失・復旧、連続開閉、既存の減光・消灯・輝度保持を確認する。
6. USB/SSH 維持、電池駆動時の消費電力と耐久性を確認する。

## 検証範囲

今回の変更は静的レビューのみ。Elixir コンパイル、ExUnit、kernel/DTB ビルド、実機試験は未実施。以前の基本 standby の実機結果を新しい firmware の検証結果とはみなさない。

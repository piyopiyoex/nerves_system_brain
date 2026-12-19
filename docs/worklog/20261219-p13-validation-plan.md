# P13 設計・検証手順の集約

20261219-093135 snapshot に consolidation-rebased から final-review までの7パッチを適用し、ADR と総合検証ガイドを更新した。機能追加は凍結し、以降は検証で判明した不具合の修正を優先する。

- 実装と検証結果を区別し、旧 firmware の実績を最新実装の合格としない。
- 実験用 boot bundle の生成成功ログを反映。checksum の確認は未実施。
- host test、予備 SD、実機試験、復旧の順序を [総合検証ガイド](../p13-validation.md) に集約。
- アプリ、kernel、DTB のコードは変更しない。実機試験と Elixir test は今回実施しない。

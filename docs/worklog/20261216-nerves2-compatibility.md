# Nerves 2 系との依存関係互換性

- 日付: 2026-12-16
- 対象: `nerves_system_brain`、`nerves_toolchain_brain`、`examples/hello_kiosk`
- 状態: 依存バージョン制約を更新。Nerves 2 系での実ビルドは未検証。

## 変更内容

- System、toolchain、サンプルアプリの `nerves` 依存制約を Nerves 1 系と 2 系の両方を許容する範囲に変更。
- Justfile、CI、ローカルビルド手順書の `nerves_bootstrap` archive を 1.17.4 に統一。
- `mix.lock` は既存の Nerves 1 系依存を維持し、更新していない。

## 確認結果

- Nerves `v2.0.0-pre.10`（commit `2e354ff6fbc894f106d62baeec4f485241074b6c`）に残る
  `Nerves.Package.Platform` と `Nerves.Artifact.BuildRunner` の callback 定義を確認した。
- `NervesSystemBrain.Platform` が実装する callback 名と引数は、確認した Nerves 2 系の定義と一致する。
- 依存関係の lockfile 検証では、既存の Nerves 1 系依存が維持された。未公開の Brain System / toolchain artifact は
  v0.1.0 release がないため取得できず、artifact 取得時に 404 となった。
- `mix format --check-formatted` と `git diff --check` は成功。

Nerves 2 系を使った System artifact build、downstream firmware build、実機確認は実施していない。
この変更は依存制約の互換範囲と bootstrap の整合を行うもので、Nerves 2 系での完全な動作確認を意味しない。

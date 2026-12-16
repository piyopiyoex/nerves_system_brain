# ローカル System 開発ワークフローの整備

- 日付: 2026-12-16
- 対象: `nerves_system_brain`
- 状態: Just の導入と手順書を追加。Buildroot の実ビルドは未実施。

## 方針

ローカル System build の唯一の入口を Just task とする。Just は `mix.exs` で pin した
`nerves_system_br` を使い、現在のリポジトリの作業ツリーから `create-build.sh` と `make` を直接実行する。
upstream `nerves_systems` の clone / `ns.clone` / `ns.build` は使わず、出力のみを
`$HOME/nerves_systems/o/brain` に分離して永続化する。

## 変更内容

- ルート `Justfile` に `local-setup`、`local-info`、`local-build`、`local-shell`、`local-env`、`local-clean` を追加。
- `mix brain.system.build` custom alias とその実装を削除。Mix の `loadconfig` bootstrap alias は維持。
- `local-clean` は Buildroot marker を確認し、空の `o/brain` または `.config` / `Makefile` のある output だけを削除する。
- CI の System project job と README、初回セットアップ、ADR、worklog を Just task に合わせて更新。CI は `just` 1.40.0 を導入する。

## 確認結果

- `just --list` で task 一覧を確認。
- `just --unstable --fmt --check` 成功。
- `just --dry-run local-build`、`local-clean`、`local-env` のレシピ展開を確認。
- `just local-info` で選択 output と `nerves_system_br` 1.34.3 pin を確認。
- `mise exec -- just local-setup` 成功し、固定された dependency を取得。
- 初回 setup 中、未公開の System / toolchain artifact の取得は v0.1.0 release がないため 404 となったが、Mix dependency setup は成功。
- `mise exec -- mix format --check-formatted` 成功。
- `git diff --check` 成功。

Buildroot の clean / incremental build、downstream firmware build、PW-SH6 実機確認はこの変更では実施していない。

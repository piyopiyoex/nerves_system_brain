# CI でのクリーン System build

- 日付: 2026-12-16
- 対象: `nerves_system_brain`
- 状態: PR CI run 82 で `system-build`、`system-project`、`hello-kiosk-host` が成功。既存 `check` job は fwup release API の HTTP 403 で失敗したため、API 参照を外す修正を追加。修正版の CI は未確認。

## 変更内容

- GitHub Actions に独立した `system-build` job を追加。
- Buildroot が要求する Linux host dependencies を導入する。
- Erlang/Elixir はルートの `.tool-versions` から strict mode で設定する。
- `RUNNER_TEMP` を `$GITHUB_ENV` 経由で `NERVES_SYSTEMS_DIR` に設定する。Buildroot の source download cache のみを復元し、Buildroot output は `$RUNNER_TEMP/nerves_systems/o/brain` に毎回新規作成する。
- `just local-setup`、`just local-clean`、`just local-build` を実行し、`images/rootfs.ext4` の生成を確認する。

既存の Just task と `nerves_system_br` の pin を使う。release artifact の作成・upload、downstream firmware build、実機検証はこの job の範囲に含めない。

初回の workflow run は runner context を job-level `env` 内で参照していたため、job が作られる前に失敗した。GitHub Actions では `runner` context は job-level `env` では使用できないため、step 内で `$RUNNER_TEMP` を `$GITHUB_ENV` に書き込む方式に変更した。

PR CI run 82 ではクリーン Buildroot build と system project checks が成功した。一方、既存 `check` job の fwup installer は GitHub Releases API の取得で HTTP 403 となった。固定した `FWUP_VERSION` から release asset URL を組み立てて直接取得する方式へ変更し、API メタデータ取得への依存をなくした。使用する asset 名は [fwup v1.16.0 Linux amd64 release asset](https://github.com/fwup-home/fwup/releases/download/v1.16.0/fwup_1.16.0_amd64.deb) で確認した。

# CI でのクリーン System build

- 日付: 2026-12-16
- 対象: `nerves_system_brain`
- 状態: fwup の取得方法を修正した後、PR CI run 85 と main CI run 87 で全 job が成功。run 86 の clean Buildroot build は GNU mirror の一時的な接続失敗で停止したが、次の run 87 では別 mirror から取得して成功した。

## 変更内容

- GitHub Actions に独立した `system-build` job を追加。
- Buildroot が要求する Linux host dependencies を導入する。
- Erlang/Elixir はルートの `.tool-versions` から strict mode で設定する。
- `RUNNER_TEMP` を `$GITHUB_ENV` 経由で `NERVES_SYSTEMS_DIR` に設定する。Buildroot の source download cache のみを復元し、Buildroot output は `$RUNNER_TEMP/nerves_systems/o/brain` に毎回新規作成する。
- `just local-setup`、`just local-clean`、`just local-build` を実行し、`images/rootfs.ext4` の生成を確認する。

既存の Just task と `nerves_system_br` の pin を使う。release artifact の作成・upload、downstream firmware build、実機検証はこの job の範囲に含めない。

初回の workflow run は runner context を job-level `env` 内で参照していたため、job が作られる前に失敗した。GitHub Actions では `runner` context は job-level `env` では使用できないため、step 内で `$RUNNER_TEMP` を `$GITHUB_ENV` に書き込む方式に変更した。

PR CI run 82 ではクリーン Buildroot build と system project checks が成功した。一方、既存 `check` job の fwup installer は GitHub Releases API の取得で HTTP 403 となった。固定した `FWUP_VERSION` から release asset URL を組み立てて直接取得する方式へ変更し、API メタデータ取得への依存をなくした。使用する asset 名は [fwup v1.16.0 Linux amd64 release asset](https://github.com/fwup-home/fwup/releases/download/v1.16.0/fwup_1.16.0_amd64.deb) で確認した。

## 修正版の CI 結果

- [CI run 85](https://github.com/piyopiyoex/nerves_system_brain/actions/runs/49758311564): PR #56 の変更後、`system-build` を含む全 job が成功。
- [CI run 86](https://github.com/piyopiyoex/nerves_system_brain/actions/runs/49758524996): `readline-8.3.tar.gz` の取得時、GNU mirror の TLS 証明書検証に失敗し、Nerves mirror も HTTP 403 を返したため `system-build` が失敗。
- [CI run 87](https://github.com/piyopiyoex/nerves_system_brain/actions/runs/49760089991): 同じ main commit の clean build が成功。Readline は別の GNU mirror から取得できた。

run 86 と 87 の結果から、今回の失敗はソース取得先の一時的な問題で、変更後の clean build が継続して失敗する問題ではないと判断した。

## 2026-12-27 文書 PR の扱い

`system-project` の checkout で親コミットも取得し、PR の base SHA とマージ結果を比較する。base SHA が浅い checkout に含まれない場合は追加取得し、取得に失敗した場合は `system-build` を省略しない。差分が `docs/` 配下の Markdown とルートの `README.md` に限られるときだけ `system-build` を省略する。リンク検査、ライセンス、System 設定検査、ホスト試験は継続する。コードを含む PR の末尾が文書更新の場合と main への push では全ビルドを行う。判定不能時も全ビルド側に倒す。

ローカルで YAML を読み込み、判定用のシェルを文書のみ（`fca388a..2917120`）、コードのみ（`2917120..623573e`）、混在（`edfbac4..2917120`）で実行した。文書のみで省略判定になった。base SHA が見つからない条件と取得失敗時に省略判定を出さないことも確認する。

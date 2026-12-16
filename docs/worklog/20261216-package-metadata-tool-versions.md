# Package metadata とツールバージョンの整合

- 日付: 2026-12-16
- 対象: `nerves_system_brain`
- 状態: package metadata、REUSE metadata、CI の version source を更新。PR #57 の GitHub Actions（run 80）は全 job 成功。Hex package build / publish は未実施。

## 変更内容

- Hex package metadata に、含まれるコード・設定・ドキュメントに対応する SPDX license identifiers を記載。
- package files に `LICENSES/*`、`NOTICE`、ルート `.tool-versions` を追加。
- `reuse lint` で見つかった未注釈ファイルを REUSE metadata に追加し、Atheros / Realtek firmware のライセンス文を同梱。
- `just check-license` と再利用可能な GitHub Actions workflow を追加。
- CI の `erlef/setup-beam` がルートまたは `hello_kiosk` の `.tool-versions` を読むようにし、workflow 内の重複 pin をなくす。
- REUSE metadata にルート `.tool-versions` の CC0-1.0 annotation を追加。

## 確認結果

- ルートと `examples/hello_kiosk` の `.tool-versions` は現時点で Erlang/OTP 29.0.5、Elixir 1.20.2-otp-29 に揃っている。
- Atheros / Realtek firmware の識別子とライセンス文は [linux-firmware の `WHENCE`](https://kernel.googlesource.com/pub/scm/linux/kernel/git/firmware/linux-firmware/+/refs/heads/main/WHENCE) に基づいて整理した。
- package metadata のライセンス識別子は package に含まれるソースとファイル単位の REUSE annotation に基づいて整理した。
- `reuse lint` 成功（215/215 files に copyright / license metadata あり）。
- `mix format --check-formatted`、`just --unstable --fmt --check`、`git diff --check` 成功。
- Hex package の build / publish は実施していない。

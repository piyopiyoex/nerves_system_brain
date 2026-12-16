# ローカル System 開発

このリポジトリでは System の開発コマンドを Just に統一する。`just local-build` は
`mix.exs` で固定した `nerves_system_br` の `create-build.sh` と Buildroot の `make` を直接呼び出し、
現在の作業ツリーからビルドする。変更をコミットする前でも、その作業ツリーの内容がビルド対象になる。

[Nerves System Builder (`nerves_systems`)](https://github.com/nerves-project/nerves_systems) と同様に
Buildroot の出力を永続化しつつ、このプロジェクト固有の `nerves_system_br` pin と作業ツリーを保つ。
`nerves_systems` の clone / `ns.clone` / `ns.build` は使わない。別 checkout や別バージョンの
Buildroot が選ばれるのを避けるためである。

## 前提

- Linux `x86_64` または `aarch64` ホスト
- Buildroot の依存パッケージ、`git`、`make`
- `.tool-versions` に記載した Erlang/OTP と Elixir
- [`just`](https://just.systems/man/en/installation.html)（System 開発コマンドの入口）

既定の共有領域は `$HOME/nerves_systems`。`NERVES_SYSTEMS_DIR` で変更できる。
Buildroot の出力は `$NERVES_SYSTEMS_DIR/o/brain` に置き、Nerves の download cache は既定の
`$HOME/.nerves/dl` を使う。`NERVES_SYSTEM_BRAIN_BUILD_DIR` を設定すると出力先だけを上書きできる。上書き先も
`.../o/brain` という専用ディレクトリにする。

```sh
export NERVES_SYSTEMS_DIR="$HOME/nerves_systems"
# 任意: 別ディスクへ出力する場合（専用の o/brain ディレクトリを使う）
# export NERVES_SYSTEM_BRAIN_BUILD_DIR="/mnt/build/o/brain"
```

## 通常の開発

初期セットアップと増分ビルドはリポジトリルートから実行する。

```sh
just local-setup
just local-info
just local-build
```

`local-setup` は出力ディレクトリを作り、CI と同じ `nerves_bootstrap` archive 1.17.4 を用意してから、
リポジトリに pin された Mix dependency を取得する。セットアップは再実行できる。
`local-build` は `deps/nerves_system_br/create-build.sh` で defconfig を同期したあと、出力ディレクトリで
`make` を実行する。同じ出力先を
繰り返し利用するため、変更がない Buildroot package のビルド結果を再利用する。

既存のビルド出力を破棄して最初から作り直す場合は、対象パスを確認してから実行する。
Clean task は既定の `o/brain` という空の出力ディレクトリ、または `.config` と `Makefile` がある Buildroot output だけを削除する。

```sh
just local-clean
just local-build
```

## Buildroot の直接操作

調査や package 単位の作業では Buildroot の標準コマンドを利用できる。

```sh
just local-shell

make menuconfig
make linux-menuconfig
make linux-rebuild
make linux-dirclean
make
```

設定を永続化するときは Buildroot output だけでなく、リポジトリ内の `nerves_defconfig`、
`busybox.fragment`、overlay、または該当する設定ファイルへ反映する。パッチ変更や依存関係の変更は
通常の incremental `make` だけで反映されない場合がある。挙動が不明な場合は対象 package を clean して
再ビルドし、最終確認では `just local-clean` 後のビルドを使う。

## 下流アプリケーション

System build 後、`hello_kiosk` など下流 Nerves application の terminal で環境設定を読み込む。

```sh
# nerves_system_brain リポジトリのルートで設定を表示
just local-env

# 出力されたコマンドを application 側の shell で実行する
cd examples/hello_kiosk
eval "$(just local-env)"
mix deps.get
mix firmware
mix nerves.info
```

`mix nerves.info` で `nerves_system_brain` が選ばれていることを確認する。Buildroot output の再利用は
ローカル開発用であり、リリース検証は引き続き CI のクリーンビルドで行う。

## 問題の切り分け

- **Mix が見つからない:** `.tool-versions` を使う mise / asdf environment を有効にして再実行する。
- **依存バージョンが違う:** `mix.exs` と `mix.lock` を確認し、共用の `nerves_system_br` checkout を手動更新しない。
- **変更が反映されない:** 対象 Buildroot package の `-rebuild` または `-dirclean` を使う。Buildroot shell 内で `make help` から有効な target を確認する。
- **出力を作り直す:** `just local-clean` は選択された Brain の出力だけを削除する。`$HOME/.nerves/dl` や他システムの出力は保持する。

System build の入口は Just task とする。依存取得後の `create-build.sh` / `make` は Buildroot output 内で直接調査できる。

## CI

GitHub Actions の `system-build` job は `$RUNNER_TEMP/nerves_systems/o/brain` を使い、空の Buildroot output から
`just local-build` を実行する。Buildroot の download cache は再利用するが、ビルド中間生成物は再利用しない。
ビルド後に `images/rootfs.ext4` の生成を確認する。この job は System package の release artifact 生成や実機確認は行わない。

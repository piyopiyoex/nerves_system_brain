# ローカル System 開発

このページは、PW-SH6 用の OS（Nerves System）を変更して、PC 上で作り直す人向けのガイドです。
アプリのコードだけを変更する場合は、通常 `mix firmware` を実行すればよく、ここで説明する System build は不要です。

このリポジトリでは、よく使う System build の操作を `just` にまとめています。たとえば `just local-build` は、
この checkout にある設定を使って Buildroot にビルドを頼みます。作業中の未コミット変更もそのまま対象になります。
Buildroot の出力を保存して再利用するため、毎回 Linux 環境を最初から作る必要がありません。

このプロジェクトは Nerves `2.0.0-pre.14` を使います。アプリ側で旧式の
`nerves: [compile: true]` は指定せず、ローカル Buildroot の成果物を Nerves 2 の
`NERVES_SYSTEM` / `NERVES_TOOLCHAIN` 設定から参照します。

出力先の既定値は `$HOME/nerves_systems/o/brain` です。ここでの `$HOME/nerves_systems` はビルドファイルを置く場所の名前です。
公式 `nerves_systems` リポジトリを clone したり、`ns.clone` / `ns.build` を実行したりする必要はありません。
ビルドには、このプロジェクトが `mix.exs` で pin している `nerves_system_br` を使います。

## 前提

- Linux `x86_64` または `aarch64` の PC
- `.tool-versions` に記載した Erlang/OTP と Elixir
- [`just`](https://just.systems/man/en/installation.html)（開発コマンドを実行するツール）
- Buildroot が必要とする PC 側の開発ツール

Ubuntu / Debian 系の Linux では、次のコマンドで Buildroot の開発ツールを準備できます。
この一覧は GitHub Actions の System build でも使用しています。

```sh
sudo apt-get update
sudo apt-get install --yes \
  bc binutils build-essential bzip2 cpio diffutils file findutils flex \
  gawk git gzip libmnl-dev libncurses-dev make patch perl python3 rsync sed tar unzip wget which
```

`libmnl-dev` は `hello_kiosk` の PC 側ビルドにも使います。リポジトリの `.tool-versions` と同じ Erlang / Elixir を mise で入れる場合は、clone 後にリポジトリのルートで実行します。

```sh
mise install
```

`mix firmware` と `mix burn` には、Nerves が使う `fwup` も必要です。対応 OS ごとの導入方法は
[Nerves のインストールガイド](https://nerves.hexdocs.pm/installation.html)を参照してください。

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

`just local-env` は Buildroot output から Nerves 2 用の local System artifact directory を用意し、
`NERVES_SYSTEM` と `NERVES_TOOLCHAIN` を設定する。`mix nerves.info` で
`nerves_system_brain` とローカルの `NERVES_SYSTEM` が選ばれていることを確認する。Buildroot output の再利用は
ローカル開発用であり、リリース検証は CI のクリーンビルドで行う。

## 問題の切り分け

- **Mix が見つからない:** `.tool-versions` を使う mise / asdf environment を有効にして再実行する。
- **依存バージョンが違う:** `mix.exs` と `mix.lock` を確認し、共用の `nerves_system_br` checkout を手動更新しない。
- **変更が反映されない:** 対象 Buildroot package の `-rebuild` または `-dirclean` を使う。Buildroot shell 内で `make help` から有効な target を確認する。
- **出力を作り直す:** `just local-clean` は選択された Brain の出力だけを削除する。`$HOME/.nerves/dl` や他システムの出力は保持する。

System build の入口は Just task とする。依存取得後の `create-build.sh` / `make` は Buildroot output 内で直接調査できる。

## CI

GitHub Actions の `system-build` job は `$RUNNER_TEMP/nerves_systems/o/brain` を使い、空の Buildroot output から
`just local-build` を実行する。Buildroot の download cache は再利用するが、ビルド中間生成物は再利用しない。
ビルド後に `images/rootfs.tar` / `images/rootfs.ext4` を確認し、同じ local System と toolchain で
`hello_kiosk` の firmware を Nerves 2 により生成する。実機確認は CI の対象外。

## System artifact を確認する（保守者向け）

通常のアプリ開発では不要です。System を他のアプリから利用する形や、配布用ファイルを調べる場合に使います。
先に `just local-setup` と `just local-build` を完了してください。

```sh
scripts/fetch_boot_assets.sh
MIX_TARGET=brain mix nerves.artifact.build nerves_system_brain
```

Nerves 2 の標準コマンドは portable System artifact を `$HOME/.nerves/dl` に生成します。
Nerves 2 での独立 toolchain artifact の生成・GitHub Releases への配布手順は、既存の旧式 adapter に依存するため、
この移行では扱いません。下流 firmware の Nerves 2 build は、前節のとおり local Buildroot output を使って確認します。

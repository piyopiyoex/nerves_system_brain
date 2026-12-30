# ローカル System 開発

このページは、PW-SH6 用の OS（Nerves System）を変更して、PC 上で作り直す人向けのガイドです。
アプリのコードだけを変更する場合は、通常 `mix firmware` を実行すればよく、ここで説明する System build は不要です。

このリポジトリでは、よく使う System build の操作を `just` にまとめています。たとえば `just local-build` は、
この checkout にある設定を使って Buildroot にビルドを頼みます。作業中の未コミット変更もそのまま対象になります。
Buildroot の出力を保存して再利用するため、毎回 Linux 環境を最初から作る必要がありません。

このプロジェクトは Nerves `2.0.0-pre.14` を使います。アプリ側で旧式の
`nerves: [compile: true]` は指定せず、ローカル Buildroot の成果物を Nerves 2 の
`NERVES_SYSTEM` / `NERVES_TOOLCHAIN` 設定から参照します。

出力先は checkout 内の `o/brain` に固定する。外部の共有 Buildroot output は参照しない。
`nerves_system_br` は `mix.exs` で固定した依存を使用する。
現段階では ARMv5 toolchain と ext4 firmware 用の adapter を維持する。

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
  bc binutils build-essential bzip2 cpio curl diffutils e2fsprogs file findutils flex \
  gawk git gzip libmnl-dev libncurses-dev make patch perl python3 rsync sed tar unzip util-linux wget which
```

`libmnl-dev` は `hello_kiosk` の PC 側ビルドにも使います。リポジトリの `.tool-versions` と同じ Erlang / Elixir を mise で入れる場合は、clone 後にリポジトリのルートで実行します。

```sh
mise install
```

`mix firmware` と `just burn` には、Nerves が使う `fwup` も必要です。対応 OS ごとの導入方法は
[Nerves のインストールガイド](https://nerves.hexdocs.pm/installation.html)を参照してください。

Buildroot の source download cache (`$HOME/.nerves/dl`) は引き続き利用できる。
ビルド済み output は checkout 間で共有しない。

## 通常の開発

初期セットアップと増分ビルドはリポジトリルートから実行する。

```sh
just local-setup
just local-info
just local-build
```

`local-setup` は CI と同じ `nerves_bootstrap` archive 1.17.4 を用意してから、
リポジトリに pin された Mix dependency を取得する。セットアップは再実行できる。
`nerves_bootstrap` のインストール版は Justfile の `bootstrap_version` で管理します。CI も同じ `just bootstrap` を呼び出します。Erlang と Elixir は `.tool-versions`、Mix の依存は `mix.lock` を参照します。
`local-build` は起動ファイルを照合し、不足や不一致がある場合は固定版を取得します。`deps/nerves_system_br/create-build.sh` で defconfig を同期したあと、出力ディレクトリで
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

付属の `hello_kiosk` では、リポジトリのルートで `just kiosk-firmware` を実行します。`just kiosk-check` は生成した firmware を一時イメージに書いて検証します。別の Nerves アプリをビルドする場合は、そのアプリのシェルでローカル System を選択します。

```sh
# nerves_system_brain リポジトリのルートで設定を表示
just local-env

# 出力されたコマンドを application 側の shell で実行する
cd examples/hello_kiosk
brain_env="$(just local-env)" && eval "$brain_env"
mix deps.get
mix firmware
mix nerves.info
```

`just local-env` は Buildroot output から Nerves 2 用の local System artifact directory を用意し、
`NERVES_SYSTEM` と `NERVES_TOOLCHAIN` を設定する。`mix nerves.info` でツールの版を確認し、
`printf '%s\n' "$NERVES_SYSTEM" "$NERVES_TOOLCHAIN"` で参照先を確認する。Buildroot output の再利用は
ローカル開発用であり、リリース検証は CI のクリーンビルドで行う。

## 問題の切り分け

- **Mix が見つからない:** `.tool-versions` を使う mise / asdf environment を有効にして再実行する。
- **依存バージョンが違う:** `mix.exs` と `mix.lock` を確認し、共用の `nerves_system_br` checkout を手動更新しない。
- **変更が反映されない:** 対象 Buildroot package の `-rebuild` または `-dirclean` を使う。Buildroot shell 内で `make help` から有効な target を確認する。
- **出力を作り直す:** `just local-clean` は選択された Brain の出力だけを削除する。`$HOME/.nerves/dl` や他システムの出力は保持する。

System build の入口は Just task とする。依存取得後の `create-build.sh` / `make` は Buildroot output 内で直接調査できる。

## CI

GitHub Actions の `system-build` job は checkout 内の `o/brain` を使い、空の Buildroot output から
`just local-build` を実行する。Buildroot の download cache は再利用するが、ビルド中間生成物は再利用しない。
ビルド後に `images/rootfs.tar` と `images/rootfs.ext4` を確認し、開発者と同じ `just kiosk-firmware` で firmware を作成します。`just kiosk-check` で、一時イメージへの書き込み、PW-SH6 用 MBR の補正と読み戻し、slot A のファイルシステムを確認します。実機起動は手元の PW-SH6 で確認します。

PR の差分が `examples/hello_kiosk/lib/**/*.ex`、同アプリの `test/**/*.exs` と README、リポジトリ直下の README、`docs/` の Markdown に収まる場合、実験 kernel と機種別・STR firmware のビルドを省略する。標準 firmware の検証は維持する。従来どおり、直下の README と `docs/` の Markdown だけを変更した PR は System ビルドも省く。`main` への push と、差分を判定できない場合は全構成を検査する。

## System artifact を確認する（保守者向け）

通常のアプリ開発では不要です。Nerves の標準フローで System artifact をビルドする場合は、依存取得後に次を実行します。

```sh
mix deps.get
tools/fetch_boot_assets.sh
MIX_TARGET=brain mix nerves.artifact.build nerves_system_brain --full
```

2026-12-20 時点で Nerves 2 の pre-release `2.0.0-pre.14` を使い、`--full` による artifact build の成功を確認しています。使用した Nerves、
`nerves_system_br`、Buildroot、toolchain の情報は[作業記録](worklog/20261220-nerves-artifact-build.md)を参照してください。
System build は `images/fwup.conf` と `images/brain-boot/` を archive に含めます。
手元の System archive がこれらを含まない場合は作り直してください。

### 配布前の確認

PW-SH6 用の System（portable）と開発 PC 用の toolchain（Linux x86_64）は別々のアーカイブです。
端末に直接書き込む `.fw` は、これらを使ってアプリ側で作成します。公開前は通常の開発に前節の `just local-env` を使ってください。

Linux x86_64 で `just local-build`、`just kiosk-firmware` を済ませたら、
リポジトリのルートで次を実行します。ローカルビルドの環境変数を設定していないシェルを使います。

```sh
tools/check_prebuilt.sh
```

既存の Buildroot 出力から 2 本のアーカイブを一時ディレクトリに作り、追跡ファイルだけの作業コピーで
Nerves に展開させます。Mix の依存ソースは再利用し、コンパイル先と Nerves のキャッシュは分離します。
展開先の ARM コンパイラで C と C++ のプログラムをリンクし、kiosk の firmware を一時イメージで検証します。
終了時に一時ファイルを削除します。GitHub への公開や実機への書き込みは行いません。

`bubblewrap` が使える Linux では `tools/check_prebuilt.sh --isolated` で、元の作業コピーを隠して
ネットワークを切った状態で `mix firmware` を実行できます。依存ソースは一時ディレクトリにコピーし、
ホストの Erlang、Elixir、Mix archive とシステムツールは引き続き使用します。

### 検査したアーカイブを保存する

変更のない作業コピーで対象コミットの System をビルドし、`tools/check_prebuilt.sh --stage` を実行します。
System と toolchain の版、PW-SH6 の起動ファイル、オフラインでのビルドと一時イメージを確認します。
無線用 firmware 4 ファイルと配布物の NOTICE、関連ライセンスをリポジトリの内容と照合します。
成功すると `.nerves/candidate.<短縮コミットID>.<乱数>/` に両アーカイブ、`SHA256SUMS` と
検査時のコミットを記録した `revision` を保存します。下書き作成時はこの記録と HEAD の一致が必要です。
この記録は検査前のビルド環境を保証しません。公開用には個人名がパスに含まれない場所で
対象コミットをクリーンビルドしてください。
既存の Buildroot 出力を再利用するため、リリース用にはクリーンビルドが必要です。
この操作はタグや GitHub Release を作成しません。配布確認用の資料は別途収集してください。

手動で調べる場合は、ビルド用の作業コピーと、追跡対象のファイルだけを置いた利用者用の作業コピーで
次を実行し、両方のアーカイブ名が一致することを確認します。取得した起動ファイルの有無で名前は変わりません。

```sh
cd examples/hello_kiosk
unset NERVES_SYSTEM NERVES_TOOLCHAIN NERVES_SDK_IMAGES NERVES_SDK_SYSROOT CROSSCOMPILE
export MIX_TARGET=brain
mix deps.get
mix nerves.artifact.details
```

利用者側では空の作業ディレクトリを作り、`NERVES_DL_DIR`、`NERVES_ARTIFACTS_DIR`、`MIX_BUILD_ROOT` を
それぞれその下の `dl`、`artifacts`、`build` に設定します。配布候補を `$NERVES_DL_DIR/<パッケージ名>-<版>/` に置き、
`mix nerves.artifact.details` で両方が `downloaded` になったら `mix firmware` を実行します。
生成物は `../../tools/burn_brain_sd.sh --check-image "$MIX_BUILD_ROOT/brain_dev/nerves/images/hello_kiosk_brain.fw"` で確認できます。

別アプリでも PW-SH6 では `config :nerves, :firmware, rootfs_type: :ext4` を指定し、System の `fwup.conf` を使います。
機種や起動ファイルを変更する場合は、従来どおりローカル System と機種別の検証スクリプトを使います。
初回書き込みには [MBR 補正を含む手順](getting-started.md) が必要です。

### 配布前のソースとライセンスの確認

対象のコミットで `just local-build` を実行した後、`tools/prepare_release_review.sh` を実行します。
出力先は毎回新しい `.nerves/review.XXXXXXXX` です。そこで `sha256sum --quiet --check SHA256SUMS` を実行し、
`revision` と `worktree` で対象のコミットと作業中の差分を確認します。記録するのは検査時点の Git の状態です。

- `legal-info/README` の警告と、ホスト用・ターゲット用の両方の manifest を確認します。
  Buildroot 自身のソースは `buildroot/` に取得済みアーカイブ、適用パッチと版の記録を別途保存します。
- Bootlin のバイナリアーカイブだけではソースとライセンス本文の収集状況を確認できません。
  `bootlin/summary.csv` の版とファイル名を [Bootlin のソース一覧](https://toolchains.bootlin.com/downloads/releases/sources/)、
  [ライセンス一覧](https://toolchains.bootlin.com/downloads/releases/licenses/) と照合し、不足分を別途用意します。
- Buildroot の外から取り込む [起動ファイル](../boot/README.md) と無線用 firmware は、取得元、対応ソース、
  `NOTICE` と `LICENSES/` を個別に確認します。

`tools/prepare_release_review.sh --with-sources` は [取得リスト](release-sources.tsv) のファイルを
初回に HTTPS で取得し、以降は `.nerves/upstream-review/` のキャッシュを再利用します。
出力先の `upstream/` にコピーしたファイルの SHA256 を毎回検査します。破損した場合は該当する
キャッシュファイルを退避して再実行します。SDK や起動ファイルの版を変える際はリストも見直してください。

取得リストの列は SHA256、相対パス、URL です。Bootlin の `summary.csv` にあるソースアーカイブと
ライセンスファイルに加え、該当版のパッチと series、ツールチェーンのビルド設定を含みます。
PW-SH6 用には buildbrain と、そのリビジョンが参照する linux-brain、u-boot-brain、nkbin_maker を収集します。
取得時の照合値はファイルの変化を調べるためのもので、配布条件やバイナリとの一致は別途確認します。

このディレクトリは内部確認用です。パスや作業中のファイル名を含むため、そのまま公開しないでください。

### GitHub Release の準備と取得試験

以下はリポジトリのルートで実行します。`candidate` と `review` は同じコミットで
`tools/check_prebuilt.sh --stage` と `tools/prepare_release_review.sh --with-sources` が
それぞれ表示したディレクトリに設定してください。

```sh
release/verify.sh "$candidate"
release/sources.sh "$review"
```

最初のコマンドは配布候補のハッシュを照合し、ループバック上の一時 HTTP サーバーに
GitHub Releases と同じパスで配置します。Nerves の取得先だけをこのサーバーに変更し、
空のキャッシュで取得した両ファイルを元の候補と比較します。サーバーの停止後に
`mix firmware` と一時イメージ検査を実行します。GitHub への書き込みはありません。

次のコマンドは確認資料と現在のコミットを照合し、対応ソース候補と `sources.SHA256SUMS` を作ります。
System のビルド用ファイル、Buildroot のソースとパッチ、依存ソースとライセンス、
起動ファイルのソース、Open ATH9K HTC 1.4.0 と nerves_system_br の取得物を含みます。
生成した Buildroot 設定の絶対パス、作業コピーの差分一覧、Bootlin SDK のバイナリ一式は含めません。
[Buildroot のマニュアル](https://buildroot.org/downloads/manual/manual.html) を参照し、
警告、収録物と実際のビルドの対応、ファームウェアの再配布条件、同梱すべき表示を公開前に確認します。

配布物の確認が済み、対象のコミットに `v<VERSION>` タグが GitHub 上で作成済みの場合に限り、
下書き作成担当者が `sources` に対応ソース候補のディレクトリを設定して次を実行します。
この操作は GitHub に下書きを作成し、3 本のアーカイブと 2 本の照合ファイルを送信します。

```sh
release/verify.sh "$candidate" --draft "$sources"
```

下書きはプレリリース扱いです。タグ作成と公開は自動化していません。
公開後は `release/verify.sh "$candidate" --published` で実際の GitHub Releases から
`mix nerves.artifact.get` で取得し、手元の候補との一致と firmware の生成を確認します。

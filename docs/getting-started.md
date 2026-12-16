# はじめて PW-SH6 で Nerves を動かす

このガイドでは、PW-SH6 を microSD から起動し、付属の `hello_kiosk` アプリを表示します。
作業は大きく4つです。

1. PW-SH6 用の OS（Nerves System）を作る。
2. サンプルアプリを firmware にまとめる。
3. firmware を microSD に書き込む。
4. PW-SH6 を起動し、PC から接続する。

「System」「アプリ」「firmware」の違いが分からなくても大丈夫です。[全体像の説明](README.md)に短い説明があります。

> **重要:** `mix burn` は選択した microSD の内容を消して書き直します。書き込み対象を必ず確認してください。本体の eMMC には書き込まないでください。
>
> 本プロジェクトは開発中です。以下の手順は特定の PW-SH6 個体・周辺機器で確認したものです。改造や作業は自己責任で行ってください。

## 用意するもの

- Linux PC。`sudo` が使える環境。
- SHARP Brain PW-SH6。
- microSD カードとカードリーダー。
- データ通信に対応した microUSB ケーブル（USB 直結で接続する場合）。
- USB Ethernet adapter と powered USB hub（有線 LAN で接続する場合）。
- `git`、[`just`](https://just.systems/man/en/installation.html)、Erlang / Elixir のバージョンを管理する `mise` または `asdf`。
- Nerves firmware の作成・書き込みに使う `fwup`。導入方法は[Nerves のインストールガイド](https://nerves.hexdocs.pm/installation.html)を参照してください。

System の初回ビルドは長時間かかることがあります。Linux のビルド用パッケージや空き容量が必要です。詳細は[ローカル System 開発](local-build.md)を参照してください。

## 1. System（OS）を作る

作業したい場所でリポジトリを clone します。

```sh
git clone https://github.com/piyopiyoex/nerves_system_brain.git
cd nerves_system_brain
```

続けて開発環境を準備し、PW-SH6 用の System をビルドします。

```sh
just local-setup
just local-build
```

Ubuntu / Debian 系で必要な開発ツールの一覧と、Erlang / Elixir の準備方法は[ローカル開発ガイド](local-build.md)の「前提」を参照してください。
`.tool-versions` に指定された Erlang / Elixir を mise で入れる場合は、リポジトリのルートで実行します。

```sh
mise install
```

続いて System の依存関係を取得し、Buildroot で OS を作ります。
初回は OTP 29 など、端末用の実行環境を PC 上でクロスコンパイルするため時間がかかります。
`just local-build` は生成した Buildroot の中間ファイルを保存するので、次のビルドでは変更のない部分を再利用します。

このリポジトリは Linux カーネルや U-Boot を一からコンパイルせず、PW-SH6 用に配布されている起動ファイルを利用します。必要なファイルは firmware 作成時に取得し、チェックサムで確認します。

## 2. サンプルアプリの firmware を作る

```sh
cd examples/hello_kiosk
eval "$(just local-env)"
mix deps.get
mix firmware
```

`MIX_TARGET=brain` は「Brain 用の firmware を作る」という指定です。`mix firmware` はアプリと System をまとめ、microSD に書ける firmware ファイルを作ります。

時刻の読み上げや効果音など一部のデモ素材を使う場合は、firmware 作成前に素材を生成します。最初に KIOSK を起動するだけなら不要です。手順は [`hello_kiosk` の説明](../examples/hello_kiosk/README.md#デモの音声素材)を参照してください。

## 3. firmware を microSD に書き込む

カードリーダーに microSD を挿し、PC がどのデバイスとして認識したか確認します。

```sh
lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS,MODEL
```

容量や機器名を見て、対象が microSD だと確かめてください。分からないときは `mix burn` を進めず、カードリーダーを抜き差しして表示の変化を確認してください。

次に、アプリのディレクトリ（`examples/hello_kiosk`）から書き込みを開始します。

```sh
mix burn
```

表示された候補から microSD を選びます。間違ったディスクを選ぶと、その中のデータが消えます。

初回書き込みでは microSD の起動領域、Linux、アプリ、データ保存領域が作られます。USB モードは **HOST** で起動します。microSD を安全に取り外してください。

## 4. PC との接続方法を選ぶ

USB 端子は **HOST** または **NCM** のどちらか一方で使います。

### USB ケーブルで PC に直結する（NCM）

通常の `mix burn` の後、microSD をカードリーダーに戻して NCM モードを設定します。`/dev/sdX` は実際の microSD のデバイス名に置き換えてください。パーティションではなく、カード全体のデバイスを指定します。

```sh
mix burn --device /dev/sdX --task usb_ncm
```

この設定は USB の役割だけを変え、アプリやデータ領域を書き換えません。USB 直結にはデータ通信対応ケーブルが必要です。

### USB 周辺機器から有線 LAN に接続する（HOST）

初回書き込み直後は HOST なので、追加設定は不要です。powered USB hub に Ethernet adapter を接続し、LAN につなぎます。

HOST / NCM の違いや、起動後に切り替える方法は[USB モードのガイド](usb-mode.md)を参照してください。

## 5. PW-SH6 を起動する

1. PW-SH6 の電源を切り、書き込み済み microSD を挿します。
2. 選んだ接続方法に合わせて USB ケーブルや周辺機器を接続します。
3. リセットボタンを押し、microSD から起動します。必要なら[Brainux の直接起動手順](https://wiki.brainux.org/beginners/get-started/)も参照してください。
4. LCD に `hello_kiosk` の画面が出るまで待ちます。

## 6. PC から接続する

USB 直結（NCM）または有線 LAN（HOST）でネットワークにつながると、通常は次のコマンドで PW-SH6 に接続できます。

```sh
ping nerves.local
ssh "$NERVES_DEVICE_USER@nerves.local"
```

接続前に `NERVES_DEVICE_USER` を firmware に設定した SSH ユーザー名に置き換えてください。認証方法は firmware の設定に従います。共有ネットワークでは公開鍵認証を使用し、認証情報はリポジトリに保存しないでください。SSH の対話画面が開けば接続できています。接続後は Elixir の IEx を使って端末の状態を調べられます。

`nerves.local` が見つからない場合は、PC と PW-SH6 が同じネットワークにつながっていることを確認し、KIOSK 画面や PC のネットワーク情報から IP アドレスを調べてください。USB 直結なら、ケーブルがデータ通信対応か、NCM を設定したかも確認します。

## 2回目以降: アプリを更新する

最初に `mix burn` した後は、アプリの変更をネットワーク経由で送れます。

```sh
cd examples/hello_kiosk
eval "$(just local-env)"
mix firmware
mix upload nerves.local
```

`mix upload` は新しいアプリを microSD のもう一方の起動領域に送り、再起動します。新しいアプリが起動できないときは、前の領域に戻る仕組みがあります。データ保存領域は通常そのまま残ります。

Linux、System、カーネル、Device Tree、U-Boot など端末の土台を変更した場合は、`mix upload` ではなく System を作り直して `mix firmware`、`mix burn` を実行してください。`mix burn` はデータ保存領域も作り直すため、保存したデータが消えます。

更新の詳しい説明と復旧方法は[`mix upload` のガイド](mix-upload.md)を参照してください。

## ことばの簡単な説明

- **Buildroot**: Linux の中身を選び、端末用にまとめる仕組み。
- **クロスコンパイル**: PC 上で、Brain の CPU で動くプログラムを作ること。
- **HOST**: Brain に USB 周辺機器をつなぐモード。
- **NCM**: USB ケーブルをネットワーク接続として使い、Brain と PC を直結するモード。
- **A/B**: 起動領域を2つ用意し、片方を動かしながらもう片方に更新を書き込む方法。

## まだ動かないとき

- **System のビルドで止まる:** `just local-info` を実行し、Erlang / Elixir の版が `.tool-versions` と合っているか確認します。[ローカル開発ガイド](local-build.md)も参照してください。
- **PC が PW-SH6 を見つけない:** USB モード、ケーブル、USB Ethernet adapter、PC のネットワークアドレスを確認します。
- **`mix upload` が失敗する:** PW-SH6 が起動していて、設定したユーザー名で `ssh "$NERVES_DEVICE_USER@nerves.local"` に接続できるか先に確認します。
- **USB mode task が失敗する:** その microSD に一度通常の `mix burn` をして、現在の firmware を書き込んでから再実行します。
- **画面が出ない・起動しない:** 電源を切ってカードを差し直し、microSD の書き込み先と起動手順を確認します。

## さらに詳しく

- [全体像](README.md) — System、アプリ、firmware の関係。
- [ローカル System 開発](local-build.md) — 増分ビルドや Buildroot の操作。
- [USB モード](usb-mode.md) — HOST / NCM の詳細。
- [`mix upload` による更新](mix-upload.md) — 更新の仕組みと手動復旧。

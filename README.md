# nerves_system_brain

<img width="500" src="https://github.com/user-attachments/assets/79d09845-98a6-45fc-9da7-69e0bbc3db88" alt="SHARP Brain PW-SH6">

SHARP Brain PW-SH6 は、辞書や学習機能を備えた電子辞書です。このプロジェクトでは、その PW-SH6 で Nerves と Elixir のプログラムを動かせるようにします。

このリポジトリは **端末の土台となる OS（Nerves System）** を作ります。画面に表示するプログラムの例として、`examples/hello_kiosk/` に KIOSK アプリを置いています。

## まず読むページ

- 初めて動かす人は [初回セットアップガイド](docs/getting-started.md) から始めてください。
- 「System」「アプリ」「firmware」の違いは[全体像](docs/README.md)で説明しています。
- System のビルドを繰り返す開発者は[ローカル開発ガイド](docs/local-build.md)を参照してください。
- USB モードや firmware 更新で困ったときは、[USB モード](docs/usb-mode.md)と[`mix upload` による更新](docs/mix-upload.md)を参照してください。
- Brain 向け機能の移植状況は[機能移植ロードマップ](docs/feature-port-roadmap.md)を参照してください。

## できること

- PW-SH6 を microSD から起動し、Nerves / Elixir アプリを実行する。
- 同梱の `hello_kiosk` を使って、画面・キー・タッチなどを試す。
- USB の動作を切り替える。**HOST** は USB 周辺機器用、**NCM** は PC と USB ケーブルで通信する開発用モード。
- 最初は microSD に firmware を書き込み、その後は対応するアプリの更新をネットワーク経由で行う。

PW-SH6 はメモリや CPU の性能が限られた機器です。PC 向けのアプリがそのまま動くわけではありません。

## 動かす前に

> **注意:** `mix burn` は選んだ microSD の内容を消して、新しい firmware を書き込みます。書き込み先が microSD であることを確認してください。本体の eMMC には書き込まないでください。
>
> 本プロジェクトは開発・検証中です。手順と動作結果は、特定の PW-SH6 個体や周辺機器で確認したものです。動作を保証するものではありません。電子辞書の改造は自己責任で行ってください。

## まず動かす

System とアプリを順にビルドしてから、アプリの firmware を microSD に書き込みます。詳しい手順と接続方法は[初回セットアップガイド](docs/getting-started.md)にあります。

```sh
# System 用の依存を準備して、OS をビルドする
just local-setup
just local-build

# サンプルアプリの firmware を作る
cd examples/hello_kiosk
eval "$(just --justfile ../../Justfile local-env)"
export MIX_TARGET=brain
mix deps.get
mix firmware

# microSD を接続して、書き込み先を確認してから実行する
mix burn
```

初回の System build には時間がかかります。普段アプリだけを変更するときは、アプリの `mix firmware` と `mix upload` を使います。System や起動ファイルを変更した場合は、手順が異なるため[更新ガイド](docs/mix-upload.md)を確認してください。

## この System の特徴

この System は、PW-SH6 のための土台を用意します。Linux カーネルや U-Boot はこのリポジトリで一から作らず、[brain-hackers](https://github.com/brain-hackers) が公開する PW-SH6 向け成果物を使います。Elixir / Erlang と、アプリを動かすための Linux 環境は Nerves と Buildroot で準備します。

| 項目 | 内容 |
|---|---|
| 対象機器 | SHARP Brain PW-SH6 |
| CPU | NXP i.MX283、ARMv5TEJ、soft-float |
| メモリ | 128 MiB |
| 画面 | 854 × 480 |
| 起動・保存先 | microSD |
| root filesystem | ext4 |
| クロスコンパイラー | Bootlin ARMv5 glibc toolchain |

この構成にした理由や仕組みは[全体像](docs/README.md)と[ADR](docs/adr/)にまとめています。

## `hello_kiosk` について

`examples/hello_kiosk/` はこの System 上で動くサンプルアプリです。Nerves System とアプリは別のものですが、このリポジトリでは両方を一緒に試せるようにしています。System をビルドするときにサンプルアプリは必要ありません。

アプリの画面や操作、アプリ自体の開発手順は [`examples/hello_kiosk/README.md`](examples/hello_kiosk/README.md) を参照してください。

## ライセンスとクレジット

本リポジトリで作成したプログラムは主に Apache License 2.0、文書や画像は主に CC-BY-4.0、設定ファイルは主に CC0-1.0 で管理しています。ファイルごとの情報は [`REUSE.toml`](REUSE.toml) と [`LICENSES/`](LICENSES/) を参照してください。

カーネル、U-Boot、配布イメージなど他プロジェクト由来の資産については、本リポジトリに再配布用バイナリを含めず、由来とライセンスを [`NOTICE`](NOTICE) に記録しています。

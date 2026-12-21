# 全体像: Brain で Nerves アプリを動かす

このページでは、初めて読む人向けに、このリポジトリと `hello_kiosk` の関係を説明します。
設定や設計を詳しく確認したい場合は、末尾の関連ページを参照してください。

## まず、3つの言葉

| 言葉 | かんたんな説明 |
|---|---|
| **Nerves System** | 端末の中で動く Linux と Erlang/OTP。PC でいえば OS と実行環境の組み合わせ。 |
| **Nerves アプリ** | 端末で実際に動かす Elixir プログラム。画面やネットワークの処理などを書く。 |
| **firmware** | System とアプリをまとめ、端末に書き込める形にしたもの。 |

このリポジトリ `nerves_system_brain` は、PW-SH6 用の System を作ります。`examples/hello_kiosk/` はその上で動くアプリの例です。アプリの画面を変えるだけなら、通常は System を作り直す必要はありません。

すべての Nerves System を同じ形にすることが目的ではありません。共通で使える Nerves の仕組みを使い、PW-SH6 固有の制約がある部分だけを設定しています。その理由は[設計判断（ADR）](adr/README.md)に記録しています。

## 電源を入れてからアプリが動くまで

```text
PW-SH6 の電源を入れる
        │
        ▼
microSD の起動ファイルを読む
        │
        ▼
Linux と Nerves System が起動する
        │
        ▼
Elixir アプリ（例: hello_kiosk）が動く
```

通常の開発では、アプリをビルドして firmware を作り、最初に microSD へ書き込みます。2回目以降のアプリ更新では、ネットワーク経由の `mix upload` を使えます。System や起動ファイル自体を変えた場合は、microSD への書き込み直しが必要です。

## この機器ならではの構成

PW-SH6 は一般的な Raspberry Pi のように、標準の Linux カーネルをそのまま組み合わせられる機器ではありません。このプロジェクトでは、PW-SH6 で使われてきた起動用ファイル（U-Boot、Linux カーネル、Device Tree）を利用し、その上に Nerves の System とアプリを載せます。

System が担当するもの:

- Buildroot を使った Linux の root filesystem と Erlang/OTP。
- PW-SH6 で起動するための設定と、USB HOST / NCM の切り替え。
- `mix firmware`、`mix burn`、`mix upload` につなぐ Nerves の仕組み。

アプリが担当するもの:

- 画面、入力、ネットワーク上の機能など、製品やデモごとの動作。
- `hello_kiosk` の画面と操作。

## どの操作を使うか

| やりたいこと | 使うもの |
|---|---|
| OS/System を初回に作る、Buildroot の設定を変える | リポジトリの `just local-*` コマンド |
| アプリのコードを変えて firmware を作る | `mix firmware` |
| 初めて microSD を準備する、System を更新する | `just burn` |
| 起動済み端末へアプリを更新する | `mix upload` |
| USB を PC 直結用または周辺機器用に切り替える | `brain-usb-mode`、または `mix burn --task` |

`just` は開発者向けの操作をまとめるコマンドです。Buildroot や Mix の代わりになるものではありません。

## USB の2つのモード

PW-SH6 の USB 端子は、次のどちらか一方の役割で使います。

- **HOST**: USB ハブ、Ethernet adapter などの周辺機器をつなぐ。
- **NCM**: USB ケーブルで Linux PC と直結し、ネットワーク経由で接続する。主に開発向け。

通常の初回書き込み直後は HOST です。USB 直結で使う場合は NCM を選びます。モード変更は再起動後に反映されます。操作手順は[USB モードのガイド](usb-mode.md)を参照してください。

## 更新の考え方

最初の `just burn` は firmware を作成してから microSD に起動領域、OS、アプリ、データ領域を書き込みます。カード上のデータは消去されます。

起動後にアプリだけを変更した場合は `mix upload` で非稼働側の領域へ転送します。起動に失敗した場合に備え、前のアプリへ戻れる仕組みがあります。詳しくは[`mix upload` による更新](mix-upload.md)を参照してください。

## 関連ページ

- [初回セットアップガイド](getting-started.md) — 必要なもの、System とアプリのビルド、microSD 起動、接続。
- [ローカル System 開発](local-build.md) — checkout 内の Buildroot 出力を使う System 開発。
- [rootfs と永続データ](storage.md) — 読み取り専用 rootfs、p4 の初期化、電源断に備えた保存。
- [USB モード](usb-mode.md) — HOST / NCM の切り替え。
- [`mix upload` による更新](mix-upload.md) — アプリ更新と復旧の手順。
- [erlinit の設定](erlinit.md) — Linux 起動後の Erlang/Elixir 起動設定。
- [実験機能移植の基本設計](feature-port-design.md) — System と Kiosk の責務、機能ごとの構成。
- [機能移植ロードマップ](feature-port-roadmap.md) — 移植対象、実装順、検証状況。
- [蓋・タブレット入力の作業記録](worklog/20261221-lid-tablet-mode.md) — P13 の実装と PW-SH6 検証状況。
- [P13 OTA 検証記録](worklog/20261221-p13-ota-validation.md) — 統合 firmware の build と slot B 起動確認。
- [P13 PSWITCH 検証記録](worklog/20261221-p13-power-button.md) — 短押し standby、2 秒長押し、実機確認範囲。
- [有線 ENV センサーの移植記録](worklog/20261221-env-sensors.md) — CP2112 driver、ENV II/III/IV の検出と検証範囲。
- [設計判断（ADR）](adr/README.md) — 採用した構成と理由。
- [`hello_kiosk` の説明](../examples/hello_kiosk/README.md) — サンプルアプリの使い方。
- [P13 総合検証ガイド](p13-validation.md) — 蓋・表示・浅い standby の検証と復旧。
- [動画再生 worklog](worklog/20261222-video-playback.md) — ビルド時に選べる MP4/MJPEG 再生の実装・確認状況。

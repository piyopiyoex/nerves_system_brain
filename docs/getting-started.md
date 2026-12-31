# はじめて PW-SH6 で Nerves を動かす

このガイドでは、PW-SH6 を microSD から起動し、付属の `hello_kiosk` アプリを表示します。
System は Brain 上で動く OS です。firmware はその System とアプリをまとめた `.fw` ファイルです。まず PC 上で firmware を作り、microSD に書き込んで Brain を起動します。

> **重要:** `just burn` と `just burn-sd` は microSD の内容を消去します。書き込み対象を確認してください。

## 用意するもの

- Linux PC。`sudo` が使える環境。
- SHARP Brain PW-SH6。
- microSD カードとカードリーダー。
- データ通信に対応した microUSB ケーブル（USB 直結で接続する場合）。
- USB Ethernet adapter と powered USB hub（有線 LAN で接続する場合）。
- `git`、[`just`](https://just.systems/man/en/installation.html)、Erlang / Elixir のバージョンを管理する `mise` または `asdf`。
- Nerves firmware の作成・書き込みに使う `fwup`。導入方法は[Nerves のインストールガイド](https://nerves.hexdocs.pm/installation.html)を参照してください。

## 1. 開発環境と System を選ぶ

Linux x86_64 でアプリを試す場合は **配布版** を使えます。System の変更や未公開のコミットを試す場合は **ローカル版** を選びます。以降、選んだ方の手順だけを実行してください。

配布版は [v0.1.0](https://github.com/piyopiyoex/nerves_system_brain/releases/tag/v0.1.0) と同じタグを取得します。ローカル版で main を使う場合は `--branch v0.1.0` を省略します。

```sh
git clone --branch v0.1.0 https://github.com/piyopiyoex/nerves_system_brain.git
cd nerves_system_brain
```

先に[ローカル System 開発の前提](local-build.md#前提)に沿って、PC 側の開発ツールと `.tool-versions` に指定された Erlang / Elixir を用意します。mise の場合はリポジトリのルートで `mise install` を実行します。

Nerves のインストールガイドに沿って Hex と `nerves_bootstrap` を用意してください。SSH 接続用の公開鍵も firmware 作成前に用意します。

## 2. サンプルアプリの firmware を作る

### 配布版

ローカル版の環境変数を設定していないシェルで実行します。初回は GitHub から System、ツールチェーン、LovyanGFX を取得します。`BRAIN_KIOSK_PWM=1` はバックライト制御用です。

```sh
cd examples/hello_kiosk
export MIX_TARGET=brain BRAIN_KIOSK_PWM=1
mix deps.get
mix firmware
cd ../..
tools/burn_brain_sd.sh --check-image examples/hello_kiosk/_build/brain_dev/nerves/images/hello_kiosk_brain.fw
```

`PW-SH6 firmware image verified` と表示されたら手順 3 に進みます。ここまでの検査は一時ファイルを使うため、microSD は不要です。

### ローカル版

リポジトリのルートで System をビルドします。

```sh
just local-setup
just local-build
```

`just local-build` は固定版の起動ファイルを取得・検証し、System に含めます。次回以降は Buildroot の中間ファイルを再利用します。

firmware だけを作る場合は次を実行します。microSD への書き込みは次の `just burn` にも含まれます。

```sh
just kiosk-firmware
```

リポジトリのルートで実行します。このコマンドは、先ほど作った System を選び、アプリの依存関係を取得して `mix firmware` を実行します。成功すると `examples/hello_kiosk/_build/brain_dev/nerves/images/hello_kiosk_brain.fw` に出力されます。

時刻の読み上げや効果音など一部のデモ素材を使う場合は、firmware 作成前に素材を生成します。最初に KIOSK を起動するだけなら不要です。手順は [`hello_kiosk` の説明](../examples/hello_kiosk/README.md#デモの音声素材)を参照してください。

## 3. firmware を microSD に書き込む

カードリーダーに microSD を挿します。

```sh
lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS,MODEL
```

容量や機器名で対象の microSD を確認してください。分からないときはカードリーダーを抜き差しして表示の変化を確認します。

**配布版** はリポジトリのルートで、手順 2 で検査した firmware を指定します。`/dev/sdX` は確認したカード全体のデバイス名に置き換えてください。

```sh
just burn-sd /dev/sdX examples/hello_kiosk/_build/brain_dev/nerves/images/hello_kiosk_brain.fw
```

**ローカル版** はリポジトリのルートで実行します。

```sh
just burn
```

`just burn` は `hello_kiosk` の firmware を作成し、USB またはリムーバブルディスクを候補として表示します。カードが複数ある場合は番号を選び、表示された対象と容量を確認して `y` を入力します。1枚だけのときも書き込み前に確認します。カードを明示する場合は `just burn /dev/sdX` を使います。選んだカードのパーティションは書き込み前に自動でアンマウントされます。`PW-SH6 MBR verified` と表示されたら取り外せます。

Nerves 標準の `mix firmware.burn` は一般的な System で使えますが、PW-SH6 では起動に必要な MBR 補正と読み戻し確認を行うため、このリポジトリでは `just burn` を使います。別のアプリの firmware を書く場合は `just burn-sd /dev/sdX ファイル名.fw` を使います。補正の経緯は [Issue #64 の記録](worklog/20261220-nerves-artifact-build.md#p4-の終了-chs-の比較)を参照してください。

初回書き込みで microSD の起動領域と slot A の rootfs を作ります。slot B は firmware upload が成功した後に有効になり、データ保存領域は初回起動時に初期化されます。USB モードは **HOST** です。書き込みと検証が完了したら、microSD を安全に取り外してください。

## 4. PC との接続方法を選ぶ

USB 端子は **HOST** または **NCM** のどちらか一方で使います。

### USB ケーブルで PC に直結する（NCM）

初回書き込みの後、microSD をカードリーダーに接続した状態で NCM モードを設定します。`/dev/sdX` は実際の microSD のデバイス名に置き換えてください。カード全体のデバイスを指定します。

```sh
cd examples/hello_kiosk
brain_env="$(just local-env)" && eval "$brain_env"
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

### USB 直結で時刻を確認する

USB NCM だけで使う場合、端末から NTP サーバーに接続できず、時計が遅れていることがあります。SSH のホスト鍵を確認して接続できるようにした後、リポジトリ直下で `just clock-status` を実行します。既定の接続先は `172.31.85.213` です。別の接続先は `just clock-status user@nerves.local` のように指定します。

PC の時計が正しいことを確認し、次の方法を選んでください。

- 1回だけ合わせるには `just clock-sync-linux` を実行します。
- 再起動や USB の抜き差しが多いときは、Linux PC で `just clock-watch` を起動したままにします。約1分ごとに SSH 接続を試み、`timedatectl` が PC の同期を確認できた場合だけ照合します。終了は Ctrl+C です。端末で手動設定した時刻も次回の照合で補正されるので、手動で使うときは先に終了してください。

どちらも端末の NTP が未同期で RTC 書き込みが無効の場合に、差が2秒を超えると Linux 時計を補正します。ハードウェア RTC は変更しません。時計の変更はログや予定に影響します。端末の NTP 設定はそのままです。

標準設定では PC からの補正や画面での手動設定時に、NervesTime の FileTime にも時刻を保存します。
`just clock-status` の FileTime は次回起動時の目安です。電源を切っていた時間は加算されません。
PC で補正した後も、端末自身が NTP サーバーと同期するまでは NTP 非同期と表示されます。

カレンダー上部の時計表示をタップすると、日本時間の日時を手動設定できます。キャンセルすると選択日に戻ります。「PC と時刻照合済み」「手動設定済み」は今回の起動中の操作を示します。NTP が同期するとその表示を優先します。カレンダーを開いている間は約30秒ごとに同期状態を確認します。詳しくは[実機での確認結果](worklog/20261228-port-review.md#2026-12-29-usb-での時計合わせ)を参照してください。

## 2回目以降: アプリを更新する

初回書き込みの後は、アプリの変更をネットワーク経由で送れます。ローカル版では下記の `export` の代わりに `brain_env="$(just local-env)" && eval "$brain_env"` を実行してください。

```sh
cd examples/hello_kiosk
export MIX_TARGET=brain BRAIN_KIOSK_PWM=1
mix firmware
mix upload nerves.local
```

`mix upload` は新しいアプリを microSD のもう一方の起動領域に送り、再起動します。新しいアプリが起動できないときは、前の領域に戻る仕組みがあります。データ保存領域は通常そのまま残ります。

Linux、System、カーネル、Device Tree、U-Boot など端末の土台を変更した場合は、System を作り直して `just burn` を実行してください。初回書き込みと同じ処理を行うため、必要なデータは事前に退避してください。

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
- **USB mode task が失敗する:** その microSD に `just burn` で firmware を書き直してから再実行します。
- **純正 Brain が起動する:** 書き込み時に `PW-SH6 MBR verified` が表示されたことを確認し、電源を切ってカードを差し直してから Reset を押します。
- **SD を作り直した後に SSH のホスト鍵が変わった:** 保存領域を初期化すると新しい鍵が作られます。接続先が自分の端末であることと、新しいホスト鍵を信頼できる経路で確認してから、PC 側の登録を更新してください。

## さらに詳しく

- [全体像](README.md) — System、アプリ、firmware の関係。
- [ローカル System 開発](local-build.md) — 増分ビルドや Buildroot の操作。
- [USB モード](usb-mode.md) — HOST / NCM の詳細。
- [`mix upload` による更新](mix-upload.md) — 更新の仕組みと手動復旧。

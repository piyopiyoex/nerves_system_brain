# hello_kiosk

`nerves_system_brain` 用の、SHARP **Brain PW-SH6** で動作確認済み Elixir KIOSK 例。
Mix アプリ名と release 名は既存環境との互換性のため `hello_kiosk_brain` のまま維持する。

- SoC: NXP i.MX283（ARM926EJ-S / ARMv5TEJ soft-float / RAM 128MiB）
- LCD: 5.5インチ 854×480（RGB565 LE, /dev/fb0 直描画）
- ネットワーク: NervesPack / VintageNet（USB-NCM direct、USB Ethernet、WiFi）
- ランタイム: OTP 29 + Elixir 1.20（ERTS 同梱 Nerves release）
- システム: [nerves_system_brain](../..)（nerves_system_br ベース、
  カーネル/U-Boot は brain-hackers 資産を流用）

PW-SH6 では固定 kernel での `mix burn`、USB 音声の再生・録音、メモの再起動後の保持と A/B 更新時の移行を確認した。
初回の試験条件は [作業記録](../../docs/worklog/20261130-feature-port.md) を参照。

## 機能

- ホーム、タッチ・キー、デモ、BLE・有線 ENV センサー、音声、設定、電源メニュー。
- 下部バーの「カメラ」はネットワークカメラの JPEG snapshot を表示する。設定と動作は [カメラモニタの作業記録](docs/worklog/20260926_ネットワークカメラモニタ基本設計.md) を参照。
- デモは移植元と同じ 3 列 × 5 行。最後に開いた項目を記憶する。使えない項目を選ぶと必要な設定や素材を表示する。[移植元との比較](../../docs/worklog/20261229-mic-spectrum.md)と[追加検証](../../docs/worklog/20261230-demo-polish.md) を参照。
- スペクトラムはマイクの音を 100 Hz〜10 kHz の 40 帯域で表示する。決定で一時停止・再開、左右でマイク音量を調整する。音声は保存しない。
- 「パパパの二重唱」の再生中は左右キーで口と字幕の表示を 20 ms ずつ調整する。右で遅らせ、左で早める（±500 ms）。決定で補正を 0 に戻す。
- デモのカレンダーでは `/data/hello_kiosk/calendar.ics` のローカル予定を表示する。日次・週次・月次・年次の繰り返しに対応し、月次・年次では単一の序数付き曜日（例: `BYDAY=-1FR`）も指定できる。詳しい制限は[カレンダー作業記録](../../docs/worklog/20261228-kiosk-calendar.md)を参照。
- Wi-Fi 設定は VintageNet を使用する。USB HOST / NCM 切替は既存 System helper に委譲する。
- USB audio は固定 kernel で実機確認済み。Bluetooth speaker と SwitchBot BLE は実験用 kernel での実機確認が残る。Bluetooth speaker と HCI USER scan は排他的。
- メモ・設定は `/data/hello_kiosk/` に保存する。旧版の `/data/` 直下のファイルは初回にコピーする。
- 起動時に内蔵 RTC が設定済みなら時計を復元する。`BRAIN_KIOSK_RTC=1` は手動設定と NTP 同期から RTC への保存を有効にする。
- バックライト調光は [実験用 boot bundle](../../boot/README.md#実験用カーネルと-dtb) と `BRAIN_KIOSK_PWM=1` を指定した firmware で有効になる。
- [デモの音声素材](#デモの音声素材) を生成すると、時刻・文字の読み上げ、時報、パパパの二重唱も楽しめる。

従来のスクリーンショットは [作業記録](docs/worklog/README.md) に残している。
移植範囲と確認手順は [機能移植の基本設計](../../docs/feature-port-design.md) を参照。

## 設定画面

右端の上下ボタンか物理キーの ↑ ↓ で 1 行ずつ移動する。表示は 8 行で、充電制御が無効な構成では充電の行を省く。

- **シリアル**　画面キーボードまたは物理キーで機体の呼び名を入力し、「保存」か決定キーで確定する。文字・数字・半角空白・`_`・`.`・`-` を 24 文字まで使える。保存先は既存の `/root/unit_name`。空で保存すると呼び名を削除し、画面には CPU の番号を表示する。Nerves のシリアル番号やホスト名は変更しない。
- **タッチ**　設定で T キーを押しても校正画面を開ける。「校正を始める」か決定キーで開始し、ペンで四隅と中央の十字を順に少し長めに押して離す。確認画面で 10 秒以内に「これで決定」を押した場合だけ `/data/hello_kiosk/touch_cal.term` に保存する。途中のキー入力、消灯、時間切れで取り消す。校正画面の入口で「初期値に戻す」か削除キーを押すと保存値を消して既定値に戻す。

## セットアップ（クローン後）

初回の System build、microSD 作成、USB-NCM 接続は
[初回セットアップガイド](../../docs/getting-started.md) を参照。

Linux x86_64 で公開版を使う場合は[初回セットアップガイド](../../docs/getting-started.md)の配布版の手順に従う。
以下の `just burn` と `just kiosk-firmware` はローカル開発用。先にリポジトリルートで
`just local-setup` と `just local-build` を実行し、Buildroot の出力を用意する。

Erlang / Elixir のバージョンは `.tool-versions` で固定している。mise / asdf など任意の
バージョンマネージャーで事前にインストールし、以降は通常の Mix task として実行する。

```sh
# キー操作音を再生成するときだけ実行
python3 scripts/gen_demo_audio.py --key-only

# firmware の作成と microSD 書き込み
just burn
```

firmware の作成だけを行う場合は、`just kiosk-firmware` を実行する。

### 動画と MIDI

動画再生を有効にした firmware は `BRAIN_DEMO_VIDEO=1 just kiosk-firmware` で作る。動画ファイルは firmware に入れず、PW-SH6 の `/root/video/` に置く。MP4 と MJPEG の作成手順・対応形式は [動画再生 worklog](../../docs/worklog/20261222-video-playback.md) を参照。

試験用の無音動画はこのディレクトリで `bash scripts/make_test_clips.sh tmp/brain-video` を実行して生成する。FFmpeg（drawtext 対応）、ffprobe、DejaVu Sans、Python 3 が必要。出力した 5 ファイルをまとめて `/root/video/` に置く。「動画」を開くたびに次の素材に切り替わる。題名の表示中に左右キーで選べる。最後の選択から 3 秒後に再生する。各 12 秒で、色帯・動く点・コマ番号を確認できる。生成動画は CC0 1.0。

MIDI の再生中は左右キーで 10 秒ずつ移動する。MIDI を含める firmware は `BRAIN_DEMO_MIDI=1 just kiosk-firmware` で作る。楽譜からの WAV/ETF 再生成手順、音源の出典と確認状況は [MIDI 再生 worklog](../../docs/worklog/20261222-midi-playback.md) を参照。動画と MIDI は独立して有効化でき、両方を指定することもできる。

書き込み先の選び方は[初回セットアップガイド](../../docs/getting-started.md#3-firmware-を-microsd-に書き込む)を参照。

### デモの音声素材

移植元と同じ歌声・口の動き・字幕で確認する場合は、手元の信頼できる `hello_kiosk_brain` のルートを指定する。リポジトリのルートで次を実行する。

```sh
src=/path/to/hello_kiosk_brain
BRAIN_DEMO_SOURCE="$src" BRAIN_DEMO_MIDI=1 BRAIN_DEMO_VIDEO=1 \
  BRAIN_HWRECOG="$src/priv/bin/hwrecog" BRAIN_KKCONV="$src/priv/bin/kkconv" \
  just kiosk-firmware
```

`BRAIN_DEMO_SOURCE` は二重唱の WAV・タイムライン・NOTICE と時刻・文字の WAV を release にコピーする。手書き・かな漢字変換の実行ファイルも指定すると、対応するモデル・辞書も同梱する。公開・再配布の前に各素材の利用条件を確認する。指定しない場合は従来どおり手元の `priv/audio` を使う。

### 音声素材を自分で生成する場合

Debian 系の開発ホストでは Open JTalk、辞書、Nitech の音声モデルを用意する。Debian では音声モデルのパッケージが `contrib` にある。

```sh
sudo apt install open-jtalk open-jtalk-mecab-naist-jdic hts-voice-nitech-jp-atr503-m001
python3 scripts/gen_demo_audio.py
```

キー操作音 `priv/audio/key.wav` は checkout に含まれ、通常の firmware build に取り込まれる。再生成する場合は `python3 scripts/gen_demo_audio.py --key-only` を実行する。
完全な音声 pack を生成する場合は `python3 scripts/gen_demo_audio.py` を実行する。生成先は `priv/audio/`。日本語の文字・時刻読み上げ、時報、操作音、花火、モーツァルトの抜粋をもとにした合成二重唱を生成する。
二重唱は左右の旋律と伴奏を合成し、字幕と口の動きを合わせるタイムラインも同時に作る。
別の場所にある音声モデルや辞書は `--voice` と `--dictionary` で指定できる。既存の音源を保持して試す場合は `--output` で別の生成先を選ぶ。
世界地図と星表は checkout に含まれる。譜面と音声モデルの出典・利用条件は [NOTICE.original-demos](NOTICE.original-demos) を参照。生成した音源にもこのクレジットが入る。
USB オーディオを使う場合は、接続後に音声画面で出力先を確認する。

`lovyangfx_elixir` は upstream の公開 tag `v0.2.0` に固定している。この tag は LovyanGFX `1.3.1` を使い、
Nerves 2 の firmware build と PW-SH6 上での NIF load、framebuffer 情報の取得を確認した。
画面の見た目や長時間動作は別途実機確認する。

`NervesSSH` は Nerves の application ordering で KIOSK application より先に起動する。firmware build 時に
`~/.ssh/id_{rsa,ecdsa,ed25519}.pub` が見つかれば authorized key として取り込む。
NervesSSH 2.x では、組み込んだ鍵を端末の `authorized_keys` にコピーしない。
鍵を失効させるには、ビルド対象からその鍵を外して firmware を更新し、
1.x が端末に保存した同じ鍵があれば、そちらも削除する。

application の rootfs overlay は `/etc/iex.exs` を配置し、`NervesMOTD.print/0` と `use Toolshed` により
通常の Nerves に近い IEx 環境を提供する。OTP 29 の persistent shell history は PW-SH6 で interactive IEx の
開始を止める現象を実機確認したため、`rel/vm.args.eex` では `-kernel shell_history disabled` を明示する。

IEx の `status()` は Kiosk、ネットワーク、音声、BLE、RTC、メモリの状態を表示する。
`restart_kiosk()` は SSH 接続と他のサービスを保ったまま Kiosk の画面プロセスを起動し直す。
IEx を閉じるには `exit` を入力する。機体を再起動するには Kiosk の電源メニューを使うか、IEx で `reboot()` を実行する。
Erlang VM が予期せず終了したときは、Kiosk firmware が機体に再起動を要求する。
終了レポートと System の立ち上げ用設定は [erlinit の設定](../../docs/erlinit.md#kiosk-firmware-の終了設定) を参照。

PW-SH6 では OTP `:ssh` の `user_passwords` が PBKDF2 で非常に重かった実測があるため、
移行中は `NervesSSH` の `daemon_option_overrides` で軽量な `pwdfun` を残している。
パスワード認証は開発用途に限り、共有ネットワークでは公開鍵認証を使用する。

networking は `NervesPack` / `VintageNet` に任せる。USB peripheral では `VintageNetDirect` が `usb0` と
peer DHCP を管理し、USB host では `VintageNetEthernet` が `eth0` を DHCP で設定する。WiFi は
`VintageNetWiFi` を使用し、credential は rootfs の `wpa_supplicant.conf` ではなく VintageNet configuration として設定する。
接続確認時は IEx から `VintageNet.info()`、WiFi の簡易設定は
`VintageNetWiFi.quick_configure("SSID", "passphrase")` を利用できる。

生成される `.fw` は、FAT p1 + ext4 p2(A) / p3(B) + p4(persistent data) の layout に合わせた firmware である。
`complete` task は pinned buildbrain release の boot assets と、ERTS 同梱の Nerves release を
blank SD にまとめて配置できる。p4 は初回起動時に `/root` へ mount され、`/data -> root` を通して
NervesSSH host key と application data を A/B slot から独立して保持する。

一度 `just burn` で書き込んだ後は、application の更新に `mix upload` を使える。

```sh
mix firmware
mix upload nerves.local
```

`mix upload` は inactive rootfs slot だけを更新し、shared boot partition の USB mode と p4 の data は維持する。
新 slot は one-shot で起動し、StartupGuard が全 OTP application の起動後に validate する。startup が完了しなければ
Erlang heart の再起動後に旧 slot へ戻る。
`just burn` は p4 も再初期化する。kernel / DTB / boot loader を変更した場合は `just burn` を使用する。詳細は
[`docs/mix-upload.md`](../../docs/mix-upload.md) を参照する。

実験用 U-Boot の早期 watchdog を使う firmware は、build 時に `BRAIN_KIOSK_UBOOT_WDOG=1` を明示する。
これは example 起動時に RTC watchdog を解除し、`HW_POWER_RESET` register の値と boot mark を記録する設定で、既定は無効。この値を reset 原因の status として解釈しない。
bootloader と firmware の組み合わせ、予備 SD への配置、復旧条件は [boot bundle 手順](../../boot/README.md#実験用-u-boot-bundle) を参照する。

再起動耐久試験は IEx から `HelloKioskBrain.BootLoop.start_test("p10-base-30", 30, 5)` のように明示して開始する。
回数は最大100、間隔は5〜60秒で、外部給電が外れると停止する。`HelloKioskBrain.BootLoop.stop_test()` で停止し、結果は
`/root/bootloop-<run_id>.csv` に残る。Battery API が `on_5v: true` を返さない場合は開始・継続できない。
これは software reboot の試験で、物理電源断の検証にはならない。

U-Boot watchdog の fallback を実機で確認するときだけ、`BRAIN_KIOSK_TEST_PRE_APP_HANG=1` を設定して fault-injection
firmware を作る。この option は `BootTrace` より前に application startup を止め、150 秒 watchdog と旧 slot への復帰を
試すためのもの。実験用 U-Boot、復元できる予備 SD、validated な旧 slot、外部給電を確認してから使い、通常 firmware では有効にしない。

この example app は同じ repository の `nerves_system_brain` を local path dependency として参照する。
System / toolchain package の公開後は version dependency へ置き換え、通常の Nerves application と同じ
`MIX_TARGET=brain` / `mix firmware` の使い方を維持する。

> **SSH / crng**: 初期実装では独自 `SshDaemon` の crypto 初期化が UI を長時間
> ブロックした。現在は `NervesSSH` へ移行し、既知の PBKDF2 問題だけを
> `HelloKioskBrain.SshAuth` の軽量 `pwdfun` として残している。現在の firmware で NervesSSH / IEx / SFTP
> 接続は実機確認済み。過去の調査経緯は
> [SSH 起動不能の調査記録](docs/worklog/20260903_SSH起動不能_セカンドオピニオン質問書.md) を参照。

## microSD 書き込み時の初期設定

同じ firmware を複数の端末で使う場合、端末ごとに次の環境変数を指定できる。
システムの既定の `fwup_include/provisioning.conf` を更新した場合は、システム成果物も更新してから firmware を作る。

| 環境変数 | Nerves.Runtime.KV のキー | 用途 |
| --- | --- | --- |
| NERVES_SERIAL_NUMBER | nerves_serial_number | 端末のシリアル番号 |
| NERVES_WIFI_SSID | wifi_ssid | WPA2-PSK の接続先 |
| NERVES_WIFI_PASSPHRASE | wifi_passphrase | パスフレーズ（8〜63 バイト） |
| NERVES_WIFI_FORCE | wifi_force | `true` の場合、起動のたびに保存済みの接続先を指定の1件に置き換える |

以下はこのディレクトリでの実行例。書き込み先のデータは消えるので、対象の microSD を確認する。

```sh
sudo NERVES_SERIAL_NUMBER=brain01 \
  NERVES_WIFI_SSID='test network' \
  NERVES_WIFI_PASSPHRASE='test-password' \
  fwup _build/brain_dev/nerves/images/hello_kiosk_brain.fw
```

通常は起動時に保存済みの接続先がない場合だけ取り込む。最後の接続先を削除すると次回起動時に再び取り込む。
SSID が空の場合や認証情報が設定画面と同じ形式チェックを通らない場合は変更しない。
接続確認は行わない。「有線のみ」「接続しない」では設定を保存するだけで Wi-Fi を有効にしない。

認証情報は `.fw` には含まれず、microSD の U-Boot 環境に平文で残る。
設定画面で削除してもこの値は消えない。シェル履歴や `Nerves.Runtime.KV.get_all()` の出力の取り扱いにも注意する。

## 実機デバッグ補助

System を書き直す場合は `just local-build` と `just burn` を使う。実機の状態確認には次の helper を利用できる。

```sh
./scripts/screenshot.sh        # 実機 LCD をリモートで PNG 取得
```

### 時計を合わせる

カレンダー上部の時計表示をタップすると、日本時間で日時を設定できる。USB 直結時はリポジトリ直下で `just clock-sync-linux` を実行すると、PC の時刻に合わせられる。再起動を繰り返す場合は `just clock-watch` を使う。[動作条件と停止方法](../../docs/getting-started.md#usb-直結で時刻を確認する)を参照。

## モジュール構成

| モジュール | 役割 |
|---|---|
| `HelloKioskBrain.Native` | `LovyanGFX` / MovingIcons に委譲する薄い adapter（init_display / render / start / stop） |
| `HelloKioskBrain.Draw` | 既存 KIOSK API を LovyanGFX command tuple に変換する純粋関数（clear/rect/line/circle/text…、日本語 jp8〜jp40） |
| `HelloKioskBrain.Kiosk` | Kiosk の下部バー、物理キー、デモ、設定を管理する。カメラ画面では framebuffer の描画を `CameraMonitor` に委譲する |
| `HelloKioskBrain.Backlight` | LCD バックライト sysfs ラッパ（既定無効。[調査結論](docs/adr/0003-バックライト制御線_調査結論.md)参照） |
| `HelloKioskBrain.Fb` | 旧・シャドウフレーム描画（フォールバックとして残置） |
| `HelloKioskBrain.Font` | 旧・5×7 ビットマップフォント（Fb 用、残置） |
| `HelloKioskBrain.Input` | evdev 読取り（タッチ event1 / キー event0）。タッチは実機校正 + Y 反転済み |
| `HelloKioskBrain.Battery` | i.MX28 HW_POWER から電池電圧/5V 給電（devmem 経由） |
| `HelloKioskBrain.Audio` / `Mixer` / `Recorder` | 音声再生・音量設定・録音 |
| `HelloKioskBrain.SwitchBotScanner` / `BtSpeaker` | BLE scan・Bluetooth speaker |
| `HelloKioskBrain.WifiConfig` / `WifiWatch` | VintageNet 設定と状態表示 |
| `HelloKioskBrain.BrainClock` | Linux 時計の手動設定、明示的に有効化した場合は RTC 保存 |
| `HelloKioskBrain.*Demo` | 各デモの描画・入力・状態 |
| `HelloKioskBrain.CameraMonitor` | Atom Cam 2 の `/snapshot.jpg` を `:httpc` で取得し、persistent Erlang Port の `camera_viewer` へ 1 frame ずつ渡す。ACK 後に次 frame を取得して backpressure / retry / timing metrics を管理 |
| `HelloKioskBrain.VideoDemo` | `BRAIN_DEMO_VIDEO=1` のとき `/root/video/` の MP4/MJPEG を helper Port で再生し、音声を `Audio` へ渡す |
| `HelloKioskBrain.MidiDemo` | `BRAIN_DEMO_MIDI=1` のとき花のワルツを再生し、時刻付きノート列から鍵盤を描く |
| `HelloKioskBrain.Display` | 旧・最小 KIOSK 画面（Kiosk に置換、参考として残置） |
| `HelloKioskBrain.SshAuth` | NervesSSH 用の PW-SH6 固有 lightweight password callback（公開鍵認証 / IEx / exec / SFTP 自体は NervesSSH が担当） |

補助バイナリ `devmem`（`/dev/mem` mmap R/W）は `src/devmem.c` から KIOSK の `Makefile` / `elixir_make` で ARMv5 向けに生成する。
ホスト試験と実機向けビルドは同じ `priv/` を使うため、同一の作業コピーでは順番に実行する。Makefile は C ヘルパーを再コンパイルし、無効にした機能の生成物を取り除く。生成物をまとめて消すにはリポジトリ直下で `just app-clean` を実行する。構成切り替えの試験はこのディレクトリで `bash scripts/test_build_switch.sh` を実行する。

動画の `vplay` と `ffmpeg` は `BRAIN_DEMO_VIDEO=1`、`pxplay` は動画か MIDI を有効にした場合に生成する。起動した release の `priv/bin` から直接実行する。動画再生は PXP と `/dev/fb0` を使うため、PW-SH6 以外での動作は対象外。
MIDI の WAV/ETF も `BRAIN_DEMO_MIDI=1` の target build だけで `priv/audio/midi/` に staging する。
ネットワークカメラ用の `camera_viewer` は `src/camera_viewer.c` から target build 時だけ生成する。CLI の local JPEG benchmark mode に加え、`{:packet, 4}` の persistent Erlang Port mode を持ち、libjpeg-turbo で JPEG を縮小 decode して RGB565 framebuffer へ一括転送する。
LovyanGFX の取得・build・NIF は `lovyangfx_elixir` が担当する。

## ドキュメント

設計判断・調査記録の一覧は [`docs/README.md`](docs/README.md) を参照。

- `docs/adr/`: 実装や今後の方針に影響する決定・確定した技術的結論
- `docs/worklog/`: 提案、調査過程、実装報告、手順、質問書、引き継ぎなどの時系列記録

## ノート

デモ一覧から「ワープロ」を開く。文書は `/data/hello_kiosk/word/` の UTF-8 テキスト（各 8 KiB 以内）。既存の `1.txt`〜`8.txt` もそのまま開ける。

- **作成・管理**　一覧で「新規」をタッチし、文書名を 32 文字以内で入力して決定する。空の番号を選んでも作成できる。選択中の文書は右上の「名前変更」で改名し、「削除」→「削除を確定」で削除する。
- **検索**　文書名と先頭行の冒頭 32 文字を検索する。ひらがな・カタカナ、全角・半角を区別しない。上下キーでページをまたいで選択できる。決定または行のタッチで開く。
- **入力**　矢印で移動、決定で改行、後退で削除する。「切替」またはキー 56 で英数・かな・カナを切り替える。かなとカナはローマ字で入力する。
- **保存・復元**　編集が止まって 1.5 秒後に下書き、20 秒後に本文を保存する。「保存」や一覧へ戻る操作でも本文を保存する。中断後は一覧上部の「下書き」を開く。元の文書に外部変更があれば別名で保存する。右上の「再読込」を 2 回押すと未保存の編集を破棄する。
- **手書き履歴**　単独の手書き入力で保存した履歴は「手書き履歴」から別名の文書に複製できる。末尾の 8 KiB に収まる行が対象。元の履歴は変更しない。

### 任意の日本語入力

firmware のビルド時に、使う機能の環境変数に ARM 用実行ファイルの絶対パスを指定する。`BRAIN_DEMO_SOURCE` を使わない場合は対応するデータを端末に別途配置する。標準構成には含めない。

| 環境変数 | 実行ファイル | 端末上のデータ |
|---|---|---|
| `BRAIN_HWRECOG` | `hwrecog` | `/root/handwriting/handwriting-ja.hwq` |
| `BRAIN_KKCONV` | `kkconv` | `/root/kkc/anthy.dic` |

編集中に「手書き」をタッチすると手書き入力へ移る。かな入力では読みの直後にスペースで変換を開始する。左右で文節、上下またはスペースで候補を選び、決定で確定、後退で取り消す。

## 予定の手動同期

通常は `/data/hello_kiosk/calendar.ics` を読む。同期する場合は同じディレクトリの `calendar.url` に ICS を直接返す HTTPS URL を1行で保存する。非公開 URL と予定を含むためディレクトリは所有者だけがアクセスできるようにする。予定画面の「同期・再読込」で取得する。上限は128 KiB。リダイレクトには追従しない。

失敗時は同じ URL の前回の予定と最終同期日時（UTC）を表示する。設定を変更したら画面を開き直す。設定ファイルを削除するとローカル表示に戻る。保存済みの予定も消す場合は `calendar.cache` を削除する。

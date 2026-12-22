# PW-SH 系のブート用ファイル

`mix firmware` で blank SD カードを既存の direct-SD boot path から起動可能にするには、
通常の PW-SH6 boot loader、kernel、Device Tree はこのディレクトリに置く。
PW-SH1 / PW-SH5 / PW-SH7 用の bundle は別ディレクトリへ生成し、誤った機種の loader や DTB を同じ場所で混在させない。

## upstream から取得する固定 asset

次の3ファイルは固定して使用している
[brain-hackers/buildbrain 2026-03-25-024518 release](https://github.com/brain-hackers/buildbrain/releases/tag/2026-03-25-024518)
の成果物を利用する。

この release は buildbrain `3fb1dea6f15ac35023a285814c0e161b17e77f3d` と
[u-boot-brain `e8fc0d0cf39d9cd06245ef1777d1cf54258e5cb6`](https://github.com/brain-hackers/u-boot-brain/tree/e8fc0d0cf39d9cd06245ef1777d1cf54258e5cb6)
に対応する。PW-SH6 defconfig の `CONFIG_ENV_SIZE=0x4000` と、同 build の `env import/export`、raw MMC command を
one-shot boot state に利用する。

- `edsh6exe.bin`: PW-SH6 NK/U-Boot loader
- `zImage`: Linux kernel
- `imx28-pwsh6.dtb`: PW-SH6 の HOST 用 Device Tree

バイナリ自体は source repository に commit せず、次の script で取得する。

```sh
tools/fetch_boot_assets.sh
```

取得時には upstream archive の SHA-256 を検証してから展開し、管理している NCM 用 DTB も同じディレクトリに配置する。
既定以外の配置先を使う場合は script の第1引数に path を渡し、`mix firmware` 実行時にも同じ path を
`BRAIN_BOOT_DIR` に設定する。

## NCM 用 Device Tree

USB NCM 用の Device Tree は本リポジトリで管理する。

- `imx28-pwsh6-peripheral.dts`: USB0 を `dr_mode = "peripheral"` にした派生 DTS
- `imx28-pwsh6-peripheral.dtb`: 上記 DTS から生成した DTB

再生成方法と検査方法は [`../docs/usb-mode.md`](../docs/usb-mode.md) を参照する。

## PW-SH1 / PW-SH5 / PW-SH7 の bundle

固定 buildbrain release には各 PW-SH 用の NK/U-Boot loader と、Linux kernel archive 内のモデル別 DTB がある。
`tools/fetch_model_boot_assets.sh` は release archive 全体の SHA-256 を確認した後、loader、`zImage`、モデル別 DTB を抽出する。
DTB の `model` と `compatible`、HOST の `dr_mode` を確認し、HOST DTB の `dr_mode` だけを `peripheral` に変えた NCM DTB を作る。
生成先は新規ディレクトリである。

```sh
tools/fetch_model_boot_assets.sh sh1 "$PWD/o/boot-sh1"
tools/fetch_model_boot_assets.sh sh5 "$PWD/o/boot-sh5"
tools/fetch_model_boot_assets.sh sh7 "$PWD/o/boot-sh7"
```

生成した bundle を使って各モデル向けの初回 firmware image を作る例:

```sh
BRAIN_MODEL=sh5 BRAIN_BOOT_DIR="$PWD/o/boot-sh5" \
  MIX_TARGET=brain mix firmware
```

`BRAIN_MODEL` は `sh1`, `sh5`, `sh6`, `sh7` を受け付ける。`BRAIN_BOOT_DIR` には同じモデルの loader / kernel / DTB bundle を指定する。
新規 SD にはそのモデルの実行ファイル名と DTB 名を記録する。A/B OTA は共有 boot partition を書き換えないため、OTA ではモデル変更や boot bundle 更新を行わない。
既定の PW-SH6 build は従来どおり `boot/` の固定 assets を使う。

この fetcher は buildbrain の通常 Linux / U-Boot release を使い、experimental kernel patch や STR module を含めない。
別の `tools/build_boot_assets.sh sh5 ...` と `sh7 ...` は、モデル別 keymap と BU26154 driver を含む pinned kernel bundle を構築する。
PW-SH5 は `KEY_BACK` と `KEY_COMPOSE` を追加する。音量−キーに使える位置は upstream keymap で文字キーとして使われるため、割り当てを変えない。
SH5 の reset GPIO / class-D 設定と蓋 wiring、SH7 の蓋 wiring / STR resume、PW-SH1 の audio / 800×480 UI は未対応である。
各機種の実機 boot、USB HOST/NCM、音声、復旧手順は未確認である。

## 実験用カーネルと DTB

固定リリースの Linux は [linux-brain a9f534c7f53e7ee6bb2cb3581fd471cc964f1601](https://github.com/brain-hackers/linux-brain/tree/a9f534c7f53e7ee6bb2cb3581fd471cc964f1601)。
上流は `brain_defconfig` と Ubuntu 24.04 の `arm-linux-gnueabi-gcc 13.3.0` でビルドしている。
実験用ビルドでは同じ source revision と defconfig を使用し、System の Bootlin ARMv5 GCC 14.3.0 でクロスコンパイルする。
[patches](patches) の順に SH6 の音量−・戻る・記号キー、BU26154、PWM0 調光、SH7 の戻る・音量−・記号キー、SH5 の戻る・記号キーを適用する。
BU26154 と USB Bluetooth（Classic、LE、Realtek RTL8761BU）を組み込みにする。
RTL8761BU の firmware は System の rootfs に含まれる。
音声 codec は I2C0 を使い、PWM0 とピンを共有する I2C1 は PW-SH6 の DTB で無効にする。
NCM 用 DTB は同一の HOST 用 DTB から生成し、USB0 の `dr_mode` だけを変更する。
PW-SH6 の実験 DTB には、確認済みの蓋スイッチ GPIO0_6 (`SW_LID`) と GPIO0_7 (`SW_TABLET_MODE`) を追加する。
PW-SH7 の実験 DTB には3つのキー割り当てを追加する。SH7 の基板で GPIO0_6 / GPIO0_7 が同じ蓋センサーにつながる根拠がないため、SH7 用 DTB には蓋ノードを追加しない。
実験用 build script は `CONFIG_KEYBOARD_GPIO=y` を確認し、固定 Linux source から指定モデルの HOST DTB を作る。
NCM DTB はその結果を複製して USB0 の `dr_mode` だけを変更する。GPIO controller は DT alias から解決する。
CDC ACM は `CONFIG_USB_ACM=m` として同じ kernel build で `cdc-acm.ko` を生成し、bundle の `kmod/` に含める。
STR の `strres.ko` は PW-SH6 だけで `CONFIG_SUSPEND=y` を確認して構築し、vermagic を照合する。PW-SH7 の resume path は未確認のため、この model bundle に STR module を含めない。
module は同じ bundle に含まれる model-specific kernel 専用で、別 kernel へ流用しない。通常の boot bundle には適用されず、対応する app firmware を作る場合だけ `BRAIN_KMOD_DIR` に bundle の `kmod` directory を指定して app 内へ梱包する。
PW-SH6 の STR helper はさらに `BRAIN_STR=1` が必要である。実行時には `/root/str_enabled` がある場合にだけ module を読み込み、電池駆動を新しく確認できた場合だけ STR に入る。
`BRAIN_KERNEL_GIT_DIR` には pinned revision を含む既存 Linux checkout、`BRAIN_KERNEL_ARCHIVE` には検証対象の source archive を指定できる。
既定では checksum 検証済み archive をユーザー cache に保存する。

System のローカルビルド後に、リポジトリのルートから次のコマンドを実行する。
ビルドには GCC、make、bison、flex、OpenSSL の開発ヘッダ、dtc、curl、unzip が必要。
通常と異なる System ビルド先を使う場合は `CROSS_COMPILE` に Bootlin の絶対パスとコンパイラの接頭辞を指定する。

```sh
mix brain.system.build
tools/build_boot_assets.sh "$PWD/o/pwsh6-port-boot"
BRAIN_BOOT_DIR="$PWD/o/pwsh6-port-boot" tools/check_fwup.sh

# PW-SH5 用の kernel、キーを含む DTB、HOST/NCM DTB、module をまとめる
tools/build_boot_assets.sh sh5 "$PWD/o/pwsh5-port-boot"
BRAIN_MODEL=sh5 BRAIN_BOOT_DIR="$PWD/o/pwsh5-port-boot" tools/check_fwup.sh

# PW-SH7 用の kernel、キーを含む DTB、HOST/NCM DTB、module をまとめる
tools/build_boot_assets.sh sh7 "$PWD/o/pwsh7-port-boot"
BRAIN_MODEL=sh7 BRAIN_BOOT_DIR="$PWD/o/pwsh7-port-boot" tools/check_fwup.sh
```

PW-SH5 は pinned DTS の「戻る」(`<4 4>`) と「記号」(`<4 6>`) を `KEY_BACK` / `KEY_COMPOSE` として公開する。SH5 の `<3 4>` は N キーなので音量−には割り当てない。BU26154 driver は SH5 を対象 compatible として I2C client を作成するが、reset GPIO / class-D のモデル固有設定は追加しない。PW-SH5 の実機動作は未検証である。
PW-SH7 は PW-SH6 と同じ BU26154 codec と GPIO keyboard driver を使う。実験 DTB には codec reset GPIO0_28 と class-D speaker mode を記述する。keymap の `KEY_BACK`、`KEY_VOLUMEDOWN`、`KEY_COMPOSE` は移植元の SH7 実機調査で確認された位置を使うが、この repository の PW-SH7 実機は未検証である。
PW-SH7 のフタ・タブレット状態は、GPIO 配線が確認できるまで公開しない。
SH5 / SH6 / SH7 の出力 kernel version は `6.1.70-pwsh5-port` / `6.1.70-pwsh6-port` / `6.1.70-pwsh7-port` とし、それぞれの kernel 用 module を同じ bundle に置く。

QR reader 用 module は、上の build が作成した bundle を使って app firmware のみに追加する。
A/B OTA は共有 boot partition を変更しないため、device の kernel version と module vermagic が一致することを先に確認する。

```sh
BRAIN_KMOD_DIR="$PWD/o/pwsh6-port-boot/kmod" just upload
# STR を含める実験 firmware (rootfs の package flag だけでは STR は有効にならない)
BRAIN_KMOD_DIR="$PWD/o/pwsh6-port-boot/kmod" BRAIN_STR=1 just firmware
```

`BRAIN_BOOT_DIR` を生成先の絶対パスに設定して `examples/hello_kiosk` で `MIX_TARGET=brain mix firmware` を実行する。
調光も確認する場合は同じコマンドに `BRAIN_KIOSK_PWM=1` を指定する。
RTC への手動保存と NTP 同期も試す場合は `BRAIN_KIOSK_RTC=1` を指定する。
焼き込み先には予備 SD を使用する。本番 SD に戻すことで kernel、DTB、ユーザーデータをまとめて復旧できる。
A/B 更新で切り替わるのは rootfs で、両 slot が共有する kernel・DTB は別 SD から起動して確認する。

## 実験用 U-Boot bundle

安定版 `edsh6exe.bin` は buildbrain release の固定 asset のまま保つ。早期 RTC watchdog と、eMMC を boot order
から外して LCDIF DMA を穏やかに停止する実験版は、別の出力先にだけ生成する。

- source: `brain-hackers/u-boot-brain` `e8fc0d0cf39d9cd06245ef1777d1cf54258e5cb6`
- source archive SHA-256: `f54d7aba5db1d1a41b4c607643f302e9f902699129f68b02c9048d31f036ce46`
- variants: `early-wdog` は早期 watchdog のみ、`sd-first` は watchdog を使わず SD boot と DMA 停止を変更、
  `reliable-boot` は早期 watchdog と eMMC/DMA 対策の patch series
- output: packed loader、raw `u-boot.bin`、U-Boot defconfig / resolved config、固定 buildbrain release の Linux kernel/DTB、source/toolchain/patch/asset hash を記した `boot-manifest.txt`

事前に `just local-build` で Buildroot toolchain を作り、`CROSS_COMPILE` に GCC 14.3.0 の prefix を設定する。
出力先は新規かつ `boot/` の外にする。既定では固定 release の asset を hash 確認して取得する。既に取得した同じ asset を使う場合は
`BRAIN_BOOT_ASSET_DIR` で入力先を指定でき、script が kernel / DTB hash を再検査する。生成 script は既存ファイルを上書きせず、実機や SD を変更しない。

```sh
CROSS_COMPILE="$PWD/o/brain/host/opt/ext-toolchain/bin/arm-buildroot-linux-gnueabi-" \
  tools/build_experimental_boot_assets.sh sd-first "$PWD/o/pwsh6-sd-first"

CROSS_COMPILE="$PWD/o/brain/host/opt/ext-toolchain/bin/arm-buildroot-linux-gnueabi-" \
  tools/build_experimental_boot_assets.sh reliable-boot "$PWD/o/pwsh6-reliable-boot"
```

同じ Buildroot toolchain と source archive で再 build して hash を比べる場合は、既存 asset を指定する。

```sh
BRAIN_UBOOT_ARCHIVE=/tmp/u-boot-brain-e8fc0d0.tar.gz \
BRAIN_BOOT_ASSET_DIR="$PWD/.nerves/reusable-system-artifact/boot" \
CROSS_COMPILE="$PWD/o/brain/host/opt/ext-toolchain/bin/arm-buildroot-linux-gnueabi-" \
  tools/build_experimental_boot_assets.sh reliable-boot "$PWD/o/pwsh6-reliable-boot-rebuild"
```

実機確認は予備 SD だけで行い、現在の `edsh6exe.bin` を戻せる copy を保存する。early watchdog は 150 秒で SoC を
reset する。移植元では電池のみの watchdog reset 後に自動起動しない例があったため、電池駆動での reset を含む試験は
独立した安全確認が終わるまで行わない。Nerves firmware の upload だけでは共有 p1 の U-Boot は更新されない。
生成 bundle の使用方法と検証範囲は [`../docs/worklog/20261217-boot-reliability.md`](../docs/worklog/20261217-boot-reliability.md) を参照。

## rootfs slot selector

A/B rootfs では p1 の `uEnv.txt` と sector 32-63 の one-shot boot state が次回 boot する rootfs を選ぶ。
repository では次の template を管理する。

```text
uEnv.auto-a.txt  # boot state が読めない場合の fallback は A
uEnv.auto-b.txt  # boot state が読めない場合の fallback は B
uEnv.a.txt       # boot state を無視して A を強制する manual recovery 用
uEnv.b.txt       # boot state を無視して B を強制する manual recovery 用
```

`mix burn` は4つを p1 に置き、`uEnv.txt` は `uEnv.auto-a.txt` で初期化する。`mix upload` は inactive rootfs を
one-shot 候補として予約し、候補を起動する前に U-Boot が旧 slot を次回 boot として永続化する。application が
候補を validate すると、その slot の automatic selector が確定済み `uEnv.txt` になる。automatic fallback でも
起動不能な場合は、Linux PC で forced selector を `uEnv.txt` にコピーして manual recovery できる。

4つの selector は kernel に `ro` を渡し、A/B の ext4 rootfs を読み取り専用で mount する。永続データは p4 (`/root`)
に書く。初回 `mix burn` は p4 を未初期化状態にし、firmware metadata の `brain_app_partition_state=fresh` を記録する。
`hello_kiosk` の storage initializer はこの印があるときだけ p4 を format し、format 後は `ready` を先に記録してから
書き込み可能で mount する。既存 p4 の mount failure では自動 format せず、rootfs を読み取り専用の degraded boot とする。
この fail-closed policy を使うアプリは、[永続ストレージの設計](../docs/storage.md)のとおり Nerves.Runtime の
`init_module` を安全な initializer に置き換える必要がある。

fresh `mix burn` は `ro` selector を配置する。既存カードの p1 selector は `mix upload` では変わらないため、
read-only 対応 firmware を A/B 両方で確認した後、カードを unmount して
`mix burn --device /dev/sdX --task set-rootfs-ro.a` または `set-rootfs-ro.b` を実行する。
この migration task は p1 と one-shot state だけを書き、rootfs と p4 は保持する。詳細は
[移行手順](../docs/storage.md)を参照。

## firmware の boot partition

`mix burn` の `complete` task は p1 に slot selector と次の3つの DTB を配置する。

```text
imx28-pwsh6.dtb             # U-Boot が実際に読む active DTB
imx28-pwsh6-host.dtb        # HOST 用の参照コピー
imx28-pwsh6-peripheral.dtb  # NCM 用の参照コピー
```

fresh burn では `imx28-pwsh6.dtb` に HOST 用 DTB を入れるため、既定の USB モードは **HOST** になる。
HOST / NCM の切り替えは active DTB だけを選択した mode の DTB で置き換え、再起動して反映する。
PW-SH6 上の helper は boot partition の参照コピーを使い、Linux PC 側の `fwup` task は firmware に
含まれる同じ System 管理 DTB を使う。

- Linux PC で SD を操作する場合: `mix burn --task usb_host` / `mix burn --task usb_ncm`
- PW-SH6 上で操作する場合: `/usr/bin/brain-usb-mode`
- KIOSK の「USB」画面: `brain-usb-mode` を呼ぶ薄い UI

System artifact を公開する場合は、`mix nerves.artifact` より先に upstream asset の取得 script を実行する。
custom artifact platform が取得済み bundle と NCM 用 DTB を artifact に含めるため、その artifact の利用者は
firmware build 時に upstream archive を再取得する必要がない。

boot loader と kernel は upstream の third-party work である。ライセンスと対応する source については
`NOTICE`、`REUSE.toml`、upstream source repository を参照する。

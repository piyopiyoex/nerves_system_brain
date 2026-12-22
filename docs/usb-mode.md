# PW-SH 系の USB モード

PW-SH1 / PW-SH5 / PW-SH6 / PW-SH7 の USB0 は **HOST** と **NCM** のどちらか一方で使用する。
ユーザー向けの呼び方はこの2つに統一する。

| モード | Device Tree の `dr_mode` | 主な用途 |
|---|---|---|
| HOST | `host` | USB Ethernet、USB Audio、USB 接続の WiFi / BLE など |
| NCM | `peripheral` | Linux PC と USB 直結する開発用通信 |

`peripheral` は Device Tree 上の実装名であり、通常の操作や UI では **NCM** と呼ぶ。
HOST と NCM は同時には使用できず、切り替えは **DTB を選択して再起動するだけ**である。

## PW-SH6 の Device Tree

HOST は buildbrain 2026-03-25 release の PW-SH6 用 DTB をそのまま利用する。

```text
boot/imx28-pwsh6.dtb
```

NCM は同じ Device Tree を基に USB0 の `dr_mode` だけを `peripheral` にした派生として管理する。

```text
boot/imx28-pwsh6-peripheral.dts
boot/imx28-pwsh6-peripheral.dtb
```

application 側には DTB のコピーを持たない。USB モードの資産と切り替え処理は System 側に置く。

他の対象モデルは `tools/fetch_model_boot_assets.sh` がモデル別 HOST / NCM DTB を bundle に生成する。
ファイル名と初回 firmware build の指定は [`../boot/README.md`](../boot/README.md) に記載する。

## boot partition の構成

`mix burn` の `complete` task は p1 に次の DTB を配置する。

```text
imx28-pwsh6.dtb             # active: U-Boot が読む
imx28-pwsh6-host.dtb        # HOST 用の参照コピー
imx28-pwsh6-peripheral.dtb  # NCM 用の参照コピー
```

初回書き込みでは active DTB に HOST 用を配置する。
モード切り替えはモデル別 active DTB だけを置き換え、rootfs や firmware metadata は
書き換えない。

## Linux PC から切り替える

Linux PC に microSD を接続している場合は、application directory から `fwup.conf` の USB mode task を
通常の Nerves `mix burn` 経由で適用する。先に `mix firmware` で現在の firmware を生成しておく。

```sh
cd examples/hello_kiosk
export MIX_TARGET=brain
mix firmware

mix burn --device /dev/sdX --task usb_host
mix burn --device /dev/sdX --task usb_ncm
```

`/dev/sdX` は実際の microSD デバイスに読み替える。`usb_host` / `usb_ncm` は既存の Brain boot
partition を確認した上で、firmware に含まれる HOST / NCM DTB をその機種の active DTB に書く。
`complete` task と違い、partition table、rootfs、firmware metadata は更新しない。

`mix upload` による A/B rootfs 更新も active DTB は変更しない。そのため NCM / HOST の選択は remote update 後も維持される。

対象の microSD に HOST / NCM の参照 DTB がない場合は task が失敗する。その場合は先に
`just burn-sd` で current firmware を書き込む。

## PW-SH 系上で切り替える

System は `/usr/bin/brain-usb-mode` を提供する。

```sh
brain-usb-mode status
brain-usb-mode host
brain-usb-mode ncm
```

`status` は現在起動中の Device Tree の `dr_mode` を読み、`host` / `ncm` / `unknown` のいずれかを返す。
切り替え helper は Device Tree の `model` から SH1 / SH5 / SH6 / SH7 の active DTB 名を選ぶ。
`host` / `ncm` は **次回起動用**の active DTB を boot partition 上の参照コピーで置き換えるだけで、
自動では再起動しない。

```sh
brain-usb-mode ncm
reboot
```

KIOSK の「USB」画面はこの command を呼び出し、成功後に再起動する。application 自身は boot partition の
mount や DTB のコピーを実装しない。

## NCM 用 DTB の再生成

`dtc` が `PATH` にある環境で次を実行する。

```sh
dtc -q -I dts -O dtb \
  -o boot/imx28-pwsh6-peripheral.dtb \
  boot/imx28-pwsh6-peripheral.dts
```

`./tools/check.sh` は DTS から一時 DTB を生成し、コミット済みの
`boot/imx28-pwsh6-peripheral.dtb` と Device Tree の内容が一致することを確認する。さらに HOST / NCM の
DTB を逆コンパイルして比較し、USB0 (`usb@80080000`) の `dr_mode` 以外に差分がないことも検査する。
DTS / DTB を変更した場合は、対象モデルの実機で HOST / NCM の両方を再確認する。

## 過去の buzzer variant について

過去には内蔵 buzzer の調査用として `buzzer` / `buzzer_cold` を有効にした DTB を試していたが、現在の
USB モード切り替えには使用しない。KIOSK にも独自 DTB を保持せず、System が管理する HOST / NCM の2種類だけを使う。
調査経緯は `examples/hello_kiosk/docs/` の ADR と worklog に残している。

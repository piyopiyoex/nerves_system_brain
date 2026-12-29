# 2026-09-20〜21 PW-SH6 での Nerves 初期移行

当時の単一 rootfs で得た結果を記す。現行の構築方法は[ローカル System 開発](../local-build.md)、配布方針は [ADR 0010](../adr/0010-legacy-deployment-pathを廃止する.md) を参照。

## 起動しない場合の切り分け

| 症状 | 原因と当時の対処 |
|---|---|
| Erlang 起動時に heart が動く | `-heart false` でも有効になるため、初期検証ではフラグ自体を外した。 |
| VM が画面の初期化前に終了する | CLI 起動後に停止していた。Kiosk を遅延起動して切り分け、`-extra` 以降に `--no-halt` を渡した。 |
| `erlinit.config` の実行対象がない | System の overlay が欠けていた。System、アプリの順に重ね、展開した ext4 内で当時の `/usr/bin/enable_net` を確認した。 |
| `nerves_uevent` が `libmnl/libmnl.h` を見つけられない | `BR2_PACKAGE_LIBMNL=y` で System を再構築し、sysroot のヘッダーと target の共有ライブラリを揃えた。 |

## 確認範囲

- ホストで当時の System と toolchain のアーカイブを展開し、`MIX_TARGET=brain mix compile` と ARMv5 のネイティブ依存のビルドに成功した。Nerves 2 の成果物については[別の検証記録](20261220-nerves-artifact-build.md)を参照。
- PW-SH6 で firmware UUID `c0e67534-715b-587d-a855-d481d89678b2` はホームまで起動した。`fc70a5d0-7b40-5649-ae66-3565d1bfadb2`（SHA-256 `fddc6db63e92a9021561a0cf54759a15eb82f10d9e2289e0c12689ff25397342`）では画面と USB HOST の通信を確認した。SSH から VM の起動引数を取得し、OTP 29、Shoehorn 0.9.3、`/srv/erlang/releases/0.1.0/shoehorn` の使用を確認した。

## 初期 SD の起動資産

固定して使用する buildbrain release は `2026-03-25-024518` とした。direct-SD boot path には release の
小さい asset だけで十分であり、685 MiB の base SD image を download する必要はない。必要な file は次のとおり。

| ファイル | アーカイブ | SHA-256 確認済みアーカイブ |
| --- | --- | --- |
| `edsh6exe.bin` | `uboot-sh6-2026-03-25-024518.zip` | `a07b43ade594b566ed189bcfc5e49212006679600ca30e2fb7468961ef664f95` |
| `zImage` | `linux-2026-03-25-024518.zip` | `da7a8f87c6daf982085c2f7042d874654645a28a6318558d3c6ea0e6a2851f69` |
| `imx28-pwsh6.dtb` | `linux-2026-03-25-024518.zip` | 同上 |

`tools/fetch_boot_assets.sh` でこれらを検証して展開する。`fwup.conf` は p1 を FAT32 で format し、label を
`boot` に設定して3ファイルを書き込み、p2 に生成済み ext4 release image を書くようにした。
complete firmware を raw image に展開して physical media を使わず確認した。

```text
p1: FAT32 BOOT, edsh6exe.bin, zImage, imx28-pwsh6.dtb
p2: ext4, /srv/erlang/releases/0.1.0/shoehorn.boot
```

固定 U-Boot source revision は `e8fc0d0cf39d9cd06245ef1777d1cf54258e5cb6`。
`brain_mx28_common.h` は p1 から `uEnv.txt` を読み込み、`bootcmd` より前に import するため、`sdroot` で
`/dev/mmcblk1p2` または p3 を選択できる。一方で bootcount、slot validation、rollback、inactive-slot updater は
提供されていない。単に p3 partition を追加するだけでは remote update はむしろ安全でなくなる。
その後の検証は [A/B 更新](20260924-mix-upload-real-device-verification.md)と[自動ロールバック](20260924-automatic-rollback-real-device-verification.md)を参照。

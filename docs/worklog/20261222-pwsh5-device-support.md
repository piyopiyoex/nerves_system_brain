# 2026-12-22: PW-SH5 実験 boot bundle

## 対応範囲

PW-SH5 向けに pinned Linux kernel、HOST / NCM DTB、CDC ACM と CP2112 module を別 bundle にまとめる。
初回 SD 用の model 別 boot asset path は PR #82 で対応済み。ここでは kiosk が必要とするキーと BU26154 driver を追加する。

- pinned Linux revision: [`a9f534c7f53e7ee6bb2cb3581fd471cc964f1601` の PW-SH5 DTS](https://github.com/brain-hackers/linux-brain/blob/a9f534c7f53e7ee6bb2cb3581fd471cc964f1601/arch/arm/boot/dts/imx28-pwsh5.dts)
- loader / stock DTB は SH5 指定で取得した固定 release asset を使用する。
- PW-SH5 DTS の「戻る」matrix `<4 4>` を `KEY_BACK`、「記号」matrix `<4 6>` を `KEY_COMPOSE` にする。
- generic `brain-kbd-gpio` patch を適用し、記号キー自身も key event として通知する。
- upstream SH5 DTS の `<3 4>` は N キーのため、音量−へ割り当て直さない。
- BU26154 driver と Bluetooth / USB support は共通 kernel patch/config で有効にする。SH5 reset GPIO と class-D 設定は根拠がないため DTB に追加しない。driver の SH5 machine-compatible path は I2C client fallback を使う。
- SH5 の lid wiring と STR resume は未確認のため、lid node / `strres.ko` を追加しない。
- HOST / NCM DTB は同じ SH5 DTB から生成し、USB0 の `dr_mode` のみ切り替える。

## 検証

PW-SH5 の実機はこの作業環境にないため、物理キー、音声、USB HOST/NCM、lid、電源復帰は未確認とする。
PW-SH6 の NCM 到達性は確認できるが、SH5 の実機検証の代替にはしない。

この branch の CI で次を確認する:

- shell / formatter / host tests
- clean Buildroot System build と pinned Linux kernel build
- SH5 keymap / HOST-NCM DTB / bundle checksums
- `tools/check_fwup.sh` と SH5 model firmware packaging
- 通常 firmware から STR module を除いた状態と SD image MBR

実機起動と復旧確認は対象の PW-SH5 を入手できた時点で別途行う。

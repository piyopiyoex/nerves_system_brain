# 2026-12-22: PW-SH7 のキーと実験 boot bundle

## 対象

P19 の次段階として、PW-SH7 に戻る・音量−・記号キーを追加した実験 kernel / DTB bundle を用意する。PW-SH7 の実機にある SH6 と同じ GPIO keyboard と BU26154 を使う。蓋センサー GPIO は同じ配線と確認できていないため、この変更では追加しない。

参照した移植元は `hello_kiosk_brain` の `feature/pwsh7-support` と 2026-11-25 の SH7/SH6 差異調査、pinned Linux `a9f534c7f53e7ee6bb2cb3581fd471cc964f1601` の `imx28-pwsh7.dts`。移植元の調査では SH7 にも BU26154 があると報告され、SH6 と同じ reset GPIO0_28 を使う案が推奨されている。GPIO0_28 の対応はこの repository の PW-SH7 実機では未確認。

## 実装

- SH7 の GPIO keyboard matrix `<0 3>` に `KEY_BACK`、`<3 4>` に `KEY_VOLUMEDOWN`、`<2 4>` に `KEY_COMPOSE` を割り当てる patch を追加。
- SH7 DTB に BU26154 の reset GPIO0_28 と class-D speaker mode を追加し、driver が DT 設定を使うようにする。
- `tools/build_boot_assets.sh` は従来の1引数を PW-SH6 として保ち、`sh7 OUTPUT_DIR` を受け付ける。SH7 用 loader と kernel DTB をまとめ、kernel release を `6.1.70-pwsh7-port` とする。
- `cdc-acm.ko` と `hid-cp2112.ko` を同じ model-specific kernel build から作る。PW-SH6 だけで検証済みの `strres.ko` は SH7 bundle に含めない。HOST DTB から USB0 `dr_mode` だけを変えた NCM DTB を作る。
- SH6 の GPIO0_6 / GPIO0_7 蓋ノードは SH6 のみへ追加し、SH7 bundle には追加しない。
- CI で SH7 kernel build、bundle checksum、`complete` / `usb_host` / `usb_ncm` firmware tasks を確認する。

## 確認状況

- pinned Linux source に対して SH6 / SH7 の model 別 patch set が clean に適用できることを確認。
- SH7 `imx28-pwsh7.dts` の keymap / codec patch は pin / I2C alias を含めて適用できることを確認。
- PW-SH7 codec patch は pinned DTS の `&pinctrl` / `&i2c0` label を使う。
- pinned kernel と `cdc-acm.ko` / `hid-cp2112.ko` のローカル compile は成功。bundle assembly は release ZIP が local cache にないため fetcher まで進み、既定 cache path が read-only で停止した。CI で pinned release asset fetch と bundle packaging を確認する。
- branch CI では SH7 kernel build、bundle checksum、`complete` / `usb_host` / `usb_ncm` firmware tasks、hello_kiosk packaging を確認する予定。
- 移植元の SH7 調査報告では3キーの割り当てと実機入力が確認されている。これは移植元での確認であり、この Nerves System bundle の実機検証ではない。

## 未確認

- この repository の PW-SH7 実機 boot、HOST / NCM 切り替え、3キー、音声、Bluetooth、復旧。
- SH7 の蓋・タブレット sensor が GPIO0_6 / GPIO0_7 に接続されているか。
- PW-SH5 と PW-SH1 の model-specific kernel / DTB / app 差分。

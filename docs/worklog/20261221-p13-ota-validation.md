# P13 統合 firmware の build と OTA 検証

## 環境

- 日付: 2026-12-21（ホスト日付、JST）
- checkout: `feat/p13`、commit `70935c4`
- 対象: SHARP Brain PW-SH6、NCM `172.31.85.213`、シリアル `d459321de09c20f2`
- OTA 前の active slot: A、端末 UUID `86bdf2a7-8960-5ee1-8db9-27d694b6e7f5`

## ホスト側

- `mise exec -- just app-check`: 成功、ExUnit 56 件
- `mise exec -- just check-license`: 成功、REUSE 3.3 違反なし
- `mise exec -- just firmware`: 成功。ARM native helper と `hello_kiosk_brain.fw` を生成
- firmware: 54,970,878 bytes、SHA-256 `0edffd05e5d5e04b517ccd1eecfaf069fb984ffa5319df51e796581acec2ac67`

## OTA と起動後の状態

- `mise exec -- just upload 172.31.85.213`: 成功。fwup は inactive slot B に書き込み、転送完了後に再起動
- 起動 banner: `hello_kiosk_brain 0.1.0 - blanket-glad`、UUID `225105f7-87be-5354-fc39-f0078e08d06c`
- firmware: Valid (B)、38 applications started、NCM/SSH 再接続成功
- `Nerves.Runtime.KV.get_all()`: `nerves_fw_active` は `b`、partition state は `ready`、slot B validated は `1`
- `HelloKioskBrain.Kiosk.display_status()`: enabled、開蓋、tablet false、input ready、startup display pending false、要求/適用状態 dimmed、回復エラー nil
- `HelloKioskBrain.Input.posture()`: `:open`
- `HelloKioskBrain.Backlight.level()` / `get()`: `5` / `1`。無操作で dimmed になった時点の値

OTA 後の今回の確認は、更新先の識別、slot B 起動、Nerves アプリ起動、および開蓋時の Input / Kiosk / Backlight 統合状態まで。物理キー・タッチ・電源ボタンによる復帰、閉蓋・tablet 遷移、長時間連続運転は今回未実施。旧 firmware での基本 standby と復帰操作は[以前の実機記録](20261219-p13-hardware-validation.md)に分けて記録している。

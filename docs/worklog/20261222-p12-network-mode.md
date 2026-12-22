# P12 VintageNet 接続モード

更新日 2026-12-22。移植元 `hello_kiosk_brain` の `NetMode` を、Nerves / VintageNet の管理境界に合わせて移植する。

## 実装

- 設定画面から `auto`、`wired`、`wifi`、`off` を選択できる。
- `eth0` と `wlan0` は VintageNet の configure / deconfigure で切り替える。保存済み設定を読み、mode の変更自体では VintageNet の保存内容を上書きしない。
- Wi-Fi を無効にしている間も、登録先の追加・編集・削除を VintageNet の persistence backend に保存できる。
- 設定値は既存の `kiosk_settings.term` に整数で保存する。未設定時は `auto` とする。
- VintageNet の interface `present` event を受け、hotplug 時に現在の mode を適用し直す。
- NCM 用 `usb0` は操作対象に含めない。`wpa_supplicant` / `udhcpc` を直接停止したり、USB の `authorized` 属性を書き換えたりしない。

## 確認

- host `mix format --check-formatted`: 成功。
- host `mix test`: 106 passed (1 doctest, 105 tests)。mode の値・遷移、各 interface の選択、VintageNet の string-keyed default config、設定値 parser を含む。
- `mise exec -- just check-license`: REUSE 343 / 343 files compliant。
- `git diff --check`: 成功。
- docs cleanup PR #79 の CI は System build、firmware build、MBR check を含め成功し、main に統合済み。Network Mode 自体の CI は次の PR で実行する。

## 未確認

- この変更を PW-SH6 に OTA していない。NCM の維持、USB Ethernet / Wi-Fi adapter の切り替え、hotplug と再接続は実機未確認。
- 5V 抜き差し後の有線再接続と RTL8822BU driver / firmware の整合は別作業として残る。
- host tests と CI は実機の接続・画面表示を検証しない。

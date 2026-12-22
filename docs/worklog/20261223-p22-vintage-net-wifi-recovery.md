# P22 VintageNet Wi-Fi状態・復旧診断

更新日 2026-12-23。移植元 `hello_kiosk_brain` の `WifiWatch` を、PW-SH6のNerves / VintageNet管理境界に合わせる。

## 実装

- `WifiWatch` はVintageNetの `wlan0` propertyを購読し、5秒ごとにも状態を読み直す。Wi-Fiの有効/無効、dongleの有無、association、IPv4アドレス、VintageNet connection状態を保持する。
- Kiosk表示用に `:off`、`:no_dongle`、`:no_link`、`:no_ip`、`:ok` を分類する。VintageNetはretry回数を公開していないため、互換tupleの第2値はretry回数を表さない。
- 初回snapshotは履歴に書かず、dongle、Wi-Fi association、IPv4、VintageNet route状態の変化だけをPowerLogへ記録する。SSIDや認証情報はstatus / eventに含めない。
- `NetMode` は既存どおり `eth0` / `wlan0` の再出現時に選択中modeを再適用する。NCM用 `usb0` は管理対象外。
- USB bus reset、daemon kill、Wi-Fi設定の強制再起動、host rebootは行わない。retryとinterface lifecycleはVintageNetに任せる。

## 確認

- `mise exec -- just app-format`: 成功。
- `mise exec -- just app-check`: 126件成功（1 doctest、125 tests）。
- `mise exec -- just check-license`: 成功。
- `mise exec -- elixir tools/check_markdown_links.exs`: 成功。
- PR #94 は `1b084be` でsquash merge済み。CI run #195の全5 jobが成功し、clean Buildroot System build、PW-SH5 / SH7 bundle、firmware / STR packaging、MBR検査を含む。
- PW-SH6 OTA、USB Wi-Fi切断・hotplug、mode切替、5V interruption後の表示と履歴: 未確認。前回確認時はNCM先 `172.31.85.213` に接続できなかった。

## 残作業

- PW-SH6で各status表示とPowerLog遷移を確認する。
- 実USB Wi-Fi adapterで切断・再接続、mode切替、5V interruption後のVintageNet retryを確認する。
- NCM `usb0` が維持されることを実機で確認する。

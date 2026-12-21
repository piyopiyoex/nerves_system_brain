# P12 battery history UI

2026-12-22 の作業記録。移植元は
`/home/mnishiguchi/Projects/kurokouji/hello_kiosk_brain` の
`feature/lid-tablet-mode`。移植先は PW-SH6 用 `hello_kiosk`。

## 変更

- battery history の表示範囲に 12時間を追加し、24時間・12時間・6時間をタッチで選択できるようにする。
- 選択イベントの縦線を短い点線にし、残量の線やイベント位置と見分けやすくする。
- Wi-Fi 復旧処理は VintageNet が所有する現行設計を維持する。移植元の wpa_supplicant 強制終了や USB port reset は Nerves/VintageNet の管理と衝突するため、この変更には含めない。

## 確認

- `mise exec -- just app-format` が成功。
- `mise exec -- just app-check` が成功: 89 件 (doctest 1 件、test 88 件)。追加 test で3つの時間範囲切替と選択イベントの短い点線描画を確認。
- OTA firmware UUID `bf1ac795-c9ab-54fa-d5a9-4c19ebf89798` を PW-SH6 の inactive slot B に適用。起動後に slot B / valid、Kiosk と SelfUpdate の起動を確認した。
- 実機 IEx から BatteryScreen の touch handler を呼び、24/12/6時間の range `86400` / `43200` / `21600` を確認。描画 command に選択イベントの短い縦線29本と PowerLog の event snapshot 6件があることを確認した。

## 未確認

- PW-SH6 画面での物理タッチ、文字の収まり、点線の視認性。
- battery history の時刻同期前後、5V イベント、再起動後の履歴。
- この P12 branch の GitHub Actions CI。

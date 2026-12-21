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

## 未確認

- PW-SH6 OTA 後のタッチ位置、文字の収まり、点線の視認性。
- battery history の時刻同期前後、5V イベント、再起動後の履歴。
- GitHub Actions CI と clean firmware build。

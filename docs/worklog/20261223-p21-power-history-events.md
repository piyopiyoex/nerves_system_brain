# P21 電池状態・standby・低残量イベント

更新日 2026-12-23。PW-SH6 の既存電池履歴へ、電源状態の変化とstandby出入り、低残量しきい値を記録する。

## 実装

- Charger が定期的にBattery状態と読み取り専用の充電回路状態を分類し、電池駆動・充電回路ON・満充電判定・5V給電の状態変化をPowerLogへ記録する。
- 充電回路ONは実電流を測定した状態ではないため、その旨をイベント文に含める。満充電判定も、5Vあり・充電回路OFF・電圧が開始しきい値を超えた条件による判定と明記する。
- Batteryは電池駆動中に推定残量が20% / 10%へ下がったイベントを記録する。5V給電に変わると、次の電池駆動でしきい値を再記録できる。
- Kioskは実際にstandbyへ入った時と復帰した時だけ、電源ボタン・無操作・蓋・タッチ・キーなどの理由を記録する。
- ChargerからBatteryを同期呼び出しする一方向にし、BatteryからChargerを呼び返す構成を避けた。
- 新規PMU書き込みは追加していない。

## 確認

- `mise exec -- just app-format`: 成功
- `mise exec -- just app-check`: 123件成功（1 doctest、122 tests）
- `mise exec -- just check-license`: 成功（371/371）
- PR #93 はsquash merge済み（`fc4fa8a`）。CI run #191 の全5 jobが成功し、clean Buildroot System build、PW-SH5 / SH7 boot bundle、firmware build、MBR検証を含む。
- PW-SH6での履歴表示と各しきい値・電源状態変化: 未確認。2026-12-23の確認時は `172.31.85.213` がping応答せず、SSH port 22にも接続できずOTA未実施。

## 残作業

- PW-SH6で前回終了理由、充電回路状態・5V給電・standby・低残量イベントの一覧表示を確認する。
- 充電制御を実験buildで有効にした状態の試験は、通常buildでの読み取りと分けて扱う。

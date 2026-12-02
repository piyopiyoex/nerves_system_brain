# 2026-11-30: Kiosk 機能拡張の実装記録

移植の基準、機能一覧、採用しなかった機能、検証状態は [System 作業記録](../../../../docs/worklog/20261130-feature-port.md) に集約する。

## 検証手順

1. host `mix format` / `mix test`。描画 command の正規化・時刻範囲・host hardware 非起動を確認。
2. PW-SH6 起動後にホーム、タッチ・キー、全描画デモ、設定、電源メニューの遷移を確認。
3. 手書きメモを作り、再起動・`mix upload` 後の保持を確認。消去も確認。
4. USB HOST で Wi-Fi profile 登録、誤 PSK、切断、保存と再接続を確認。NCM 開発経路も保持する。
5. USB audio / BT speaker / BLE を別々に確認。音声素材が無い場合は音声が鳴らないことを許容し、クラッシュしないことを確認。
6. 現行 DTB で調光が無効、RTC と充電の直接書き込みがないことを確認。

ホストと firmware build の結果、実機で確認できた範囲は [System 作業記録](../../../../docs/worklog/20261130-feature-port.md) の追記を参照。

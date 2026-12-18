# P13 表示障害回復

要求状態と書き込み成功状態を分離。失敗時は適用状態を unknown とし、次の tick で再試行する。復帰未確認中の操作は消費する。PWM 設定の有無と sysfs の一時的な利用可否を分離した。適用状態は物理的な点灯の保証ではない。

## 実機前の確認

- `mix format --check-formatted`、host の `mix test`、対象 firmware の build を実行する。
- `HelloKioskBrain.Kiosk.display_status()` で要求状態と適用状態を確認する。
- PWM 有効・無効の両構成、閉蓋起動、開蓋復帰、無操作減光、消灯、入力切断・再接続を確認する。
- USB、音声、ネットワークの回帰を確認する。
- GPIO/DTB の実機整合性、ioctl とイベントキューの厳密な同期は未確認。

Elixir/OTP が作業環境にないためコンパイル・ExUnit・firmware build は未実施。障害注入テストは追加のみ。

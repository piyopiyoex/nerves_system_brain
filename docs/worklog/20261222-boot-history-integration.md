# 2026-12-22: BootTrace と PowerLog の起動履歴連携

## 問題

`HelloKioskBrain.Application.start/2` は `PowerLog` の起動前に `BootTrace.record_boot/0` を呼ぶ。BootTrace は `/data/hello_kiosk/boot.log` に `previous_exit=...` を記録するが、PowerLog は `/root/boot_history.log` の `prev=...` を読んでいた。そのため、起動トレースにある終了理由が電池履歴の「前回」表示へ届かなかった。

さらに、時計が `min_epoch` 以降に同期済みの場合、PowerLog の初期化中はまだ永続イベントの読み込みが終わっていない。既存の `put_event/5` はこの状態で起動イベントを捨てていた。

## 実装

- PowerLog が BootTrace と同じ `/data/hello_kiosk/boot.log` を読む。
- 最新の `application start boot_id=...` 行から `previous_exit=` を抽出する。実験 U-Boot 情報が後ろにある場合は `uboot_watchdog_disable=` の手前で区切り、`ungraceful (reboot)` のような空白を含む値も保持する。
- BootTrace がない場合や対象 field がない場合は、これまでどおり前回終了理由を空表示にする。
- PowerLog の初期「起動」イベントを pending queue に入れ、永続履歴の読み込み後に flush する。時計がすでに同期済みでもイベントが欠落しない。
- host test で複数の起動行から最新の値を選び、後続のpower eventと U-Boot fieldを無視して値を抽出することを確認する。

## 確認

- `mise exec -- just app-format`: 成功。
- `mise exec -- just app-check`: 108件成功（1 doctest、107 tests）。
- firmware build / CI / PW-SH6 OTA は未実施。

## 未確認

- PW-SH6 に OTA 後、電池履歴画面で前回終了理由を表示する。
- graceful shutdown / unexpected shutdown の各実機ログと再起動後の表示を確認する。
- charge/full/supply、standby、低電池しきい値の追加履歴項目はこの変更に含めない。

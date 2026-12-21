# 2026-12-21: PWM0 バックライトの消灯と復帰

## 対象

PW-SH6 の PWM0 調光で、sysfs の `brightness=0` に加えて GPIO3_4 を LOW にし、復帰時に調光可能な状態へ戻す。
バックライト機能は既存の実験用 DTB と `BRAIN_KIOSK_PWM=1` の gate 内に置く。

## 移植元で確認された動作

移植元 `hello_kiosk_brain` の `feature/lid-tablet-mode` には、次の修正がある。

- `bee920b`: 消灯時に PWM0 の第2出力 GPIO3_4 を GPIO LOW にし、完全消灯する。
- `ae8ea64`: 復帰時に GPIO3_4 を HIGH にして PWM を再開してから元の MUX / DOE / DOUT を戻す。
- 移植元の PW-SH6 実機記録では、GPIO3_4 の復帰順序を変えると調光が無効になること、MUX を 0 経由で戻すと瞬間的に消えることが報告されている。

移植先は `boot/patches/0006-pwsh6-pwm-backlight.patch` で PWM0 を GPIO3_16 に出す実験 DTB を管理する。
GPIO3_4 は消灯時だけ操作し、設定が有効で sysfs が利用可能な場合に限ってレジスタへ書く。

## 実装

- `off/0` は sysfs brightness を 0 にし、GPIO3_4 の MUX / DOE / DOUT を一度だけ保存して LOW にする。
- `on/0`、`apply_saved/0`、`dim/0` は、保存状態がある場合に GPIO3_4 を HIGH にして 10 ms 待ち、PWM brightness を書いて 10 ms 待ってから元の状態を戻す。
- PWM0 MUX(2) へ戻すときは GPIO MUX(3) の不要な bit だけを clear し、AUART1_RX MUX(0) を経由しない。
- `devmem` の失敗は `:error` とし、保存状態を残して `DisplayRecovery` の再試行に渡す。明るさの保存値は PWM 書き込み成功後にだけ更新する。
- host test では GPIO3_4 の off / restore のレジスタ操作順と、保存した出力値・方向を保つことを確認する。

## 確認結果

- `mise exec -- just app-format`: 成功。
- `mise exec -- just app-check`: 成功。doctest 1件を含む77件。
- `mise exec -- just check-license`: REUSE 3.3 準拠。
- `BRAIN_KMOD_DIR=/tmp/brain-env-sensors-20261221/kmod BRAIN_KIOSK_PWM=1 mise exec -- just upload 172.31.85.213`: fwup 成功、slot A へ rootfs を書き込み。firmware UUID `bf1cc652-6abc-50b3-739e-3dab3ad7859b`。
- 再起動後は slot A / `Valid`、`Nerves.Runtime.firmware_slots()` は `%{active: "a", next: "a"}`、`firmware_validation_status()` は `:validated`、NCM / SSH は復帰した。38 applications started。
- `HelloKioskBrain.TouchWatch.status()` は `enabled: true`、`mode: :normal`、`checks: 21`、`kicks: 0`、`last_error: nil`。これは正常状態の監視であり、固着状態を意図的に作った試験ではない。
- `Backlight.configured?()` と `available?()` は true、`max()` は 5。IEx で off / on / dim を実行し、各 API は `:ok` を返した。
- `off` 後は sysfs brightness 0、GPIO3_4 MUX 3 (GPIO)、DOUT 0、DOE 1。`on` 後は brightness 5 と MUX 2 (PWM0)、`dim` 後は brightness 1 と MUX 2 を確認した。最後に standby を維持するため `off` を再実行し、brightness 0 / MUX 3 / DOUT 0 / DOE 1 に戻した。`Kiosk.display_status()` は desired / applied とも `:standby`、回復エラー nil。
- 検証後は IEx から Kiosk に activity 通知を送り、desired / applied を `:active`、brightness を 5 に戻した。回復エラーは nil。実機を standby のまま残していない。

IEx で sysfs と GPIO register の状態遷移を確認した。画面を目視した完全消灯確認は別途必要であり、移植元の目視結果を移植先の実績として扱わない。TouchWatch の固着復旧も未確認。

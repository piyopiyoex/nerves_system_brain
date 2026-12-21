# 2026-12-21: P13 PSWITCH 短押し・長押し

## 対象

移植元 `feature/lid-tablet-mode` の `afde8ba` にある電源ボタン操作を、PW-SH6 の現在の `Standby` / Kiosk 状態遷移へ移植する。短押しで浅い standby と復帰を切り替え、2 秒の長押しで電源オフ確認画面を開く。

## 実装

- `pswatch` が `HW_POWER_STS` bit 20 を 50 ms 間隔で読み、押下開始・解放を Port へ通知する。
- `PowerButton.State` で押下時間を判定する。60 ms 未満のノイズを無視し、短押し通知後 800 ms は再通知しない。解放がタイマー通知と競合しても、2 秒以上なら長押しを一度だけ通知する。
- helper が起動できない場合は既存の PSWITCH IRQ latch を短押し入力として利用する。
- standby 対応 firmware では短押しで表示状態を切り替え、長押しで確認画面を開く。閉蓋中の誤入力と、蓋状態の変化後 1.5 秒以内の PSWITCH 誤検出は無視する。
- 起動時の Input 同期が完了する前のボタン通知は破棄する。

## 確認済み

- `mise exec -- just app-format`: 成功
- `mise exec -- just app-check`: 85 件成功 (doctest 1 件を含む。PR #72 を rebase した後に再実行)
- `mise exec -- just check-license`: REUSE 3.3 準拠
- `git diff --check`: 成功
- `pswatch.c` は host と Brain の `arm-linux-gcc -static` でコンパイル済み。生成物は ARM EABI5 の静的 ELF。
- `BRAIN_KMOD_DIR=/tmp/brain-env-sensors-20261221/kmod BRAIN_KIOSK_PWM=1 mise exec -- just firmware`: 成功
- 同じ `BRAIN_KMOD_DIR` を使った `mise exec -- just upload 172.31.85.213`: fwup 成功。UUID `64389427-8f76-503a-ba64-440c4aec92a6` (`fox-east`)
- 実機は slot B / Valid、`firmware_slots()` は B/B、38 applications started。
- `PowerButton.alive?()` は `true`。Kiosk は Input 同期済み、lid open、active、display recovery error nil。
- IEx で `{:pswitch, :short}` を模擬し、active → standby → active を確認。`{:pswitch, :long}` で `:confirm_off` を開き、キャンセル入力を模擬して `:home` / active に戻した。

## 未確認

- 物理 PSWITCH の短押し・2 秒長押しによる実入力と、押下時刻判定
- helper 起動失敗時の実機 latch fallback
- 蓋状態変化後 1.5 秒の抑止を含む物理蓋との同時操作

IEx での通知模擬は Kiosk 状態遷移の確認であり、HW_POWER_STS と PSWITCH の物理応答確認とは区別する。

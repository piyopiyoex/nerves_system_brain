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
- `mise exec -- just app-check`: 82 件成功 (doctest 1 件を含む)
- `mise exec -- just check-license`: REUSE 3.3 準拠
- `git diff --check`: 成功
- `pswatch.c` は host の `cc -static` でコンパイル済み。

## 未確認

- Brain 向け firmware build と OTA upload
- 実機での短押し standby / 復帰、2 秒長押しによる確認画面
- helper 起動失敗時の実機 latch fallback

実機試験では、firmware slot と UUID、`PowerButton.alive?/0`、Kiosk の要求・適用表示状態を記録する。

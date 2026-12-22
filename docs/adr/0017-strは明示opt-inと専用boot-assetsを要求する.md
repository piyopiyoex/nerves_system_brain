# 0017: STR は明示 opt-in と専用 boot assets を要求する

## 状態

採用

## 背景

PW-SH6 の STR は通常の Linux suspend だけでは成立せず、SHARP bootloader の復帰手順を利用する
`strres.ko` と対応 kernel が必要になる。module は kernel revision と設定に依存し、誤った組合せでは読み込みに失敗するか、復帰後の周辺機器が使えなくなる。

`mix upload` は A/B rootfs を更新するが、両 slot で共有する kernel と DTB は更新しない。STR 対応 module だけを OTA で追加しても機能は有効にならない。また、実機で STR に入ると、復帰操作が成功するまで端末を利用できない可能性がある。

## 決定

- `strres.ko` は固定 Linux source revision、同一 kernel build、同一 toolchain で作り、他の module と vermagic が一致することを確認する。
- 通常 firmware には module を含めない。STR 対応 firmware では `BRAIN_STR=1` と一致する `BRAIN_KMOD_DIR` の両方を要求する。
- 起動時の module load と standby 時の STR は `/root/str_enabled` がある場合に限る。
- Kiosk は standby に入る直前に VDD5V を再測定する。外部 5V が無いと確認できたときだけ STR を実行し、給電中または測定不能の場合は浅い standby を維持する。
- standby への移行時に動画・音声付きデモ・camera を止め、復帰後はデモ選択画面を表示する。動画や MIDI の再生位置は自動復元しない。
- kernel / DTB を含む実験 boot bundle は A/B OTA と分けて管理し、対応する SD image から起動した機体でだけ module を使う。
- CI では pinned kernel build、STR module build、module 同梱 firmware build を行う。CI は実機 suspend/resume の成功を意味しない。

## 理由

kernel と DTB の共有関係を明示し、誤った module の OTA だけで端末を suspend させない。電源状態が不明な場合は STR を見送り、既存の standby を使えるようにする。machine flag は実機ごとの最終 opt-in として残す。

## 影響

`BRAIN_STR=1` は module を firmware に梱包する build option であり、実機で STR を有効にする flag ではない。実機側の `/root/str_enabled` がない場合、module はロードされず、Kiosk も STR に入らない。

この決定で確認するのは host test、pinned kernel / module build、firmware packaging までとする。5V 条件別の復帰、RTC alarm、画面・タッチ・USB・音声・network の復帰と電池耐久試験は別途実機で確認する。

## 再評価条件

PW-SH6 の予備 SD と確実な復旧手順を用意し、電池駆動時の手動 wake と周辺機器復帰を段階的に確認できる場合に再評価する。

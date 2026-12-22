# 2026-12-22: PW-SH6 STR 移植

## 対象と設計

移植元 `origin/feature/lid-tablet-mode` の `HelloKioskBrain.Str` と `src/str_test/strres_*` を参照し、P16 の STR 経路を移植する。kernel source は `brain-hackers/linux-brain` revision `a9f534c7f53e7ee6bb2cb3581fd471cc964f1601`、kernel release は `6.1.70-pwsh6-port`。

STR module と app の両方を明示 opt-in にする。firmware build では `BRAIN_STR=1` と一致する `BRAIN_KMOD_DIR` が必要で、実機ではさらに `/root/str_enabled` が必要。Kiosk と `Str.suspend/2` は VDD5V を直前に読み、外部 5V が無いと確認できない場合は浅い standby のままにする。A/B OTA で kernel / DTB は更新されない。

## 実装

- `strres.ko` を同じ pinned kernel build と Bootlin ARMv5 GCC 14.3.0 で作り、他の module と vermagic が同じことを検査して実験 bundle に含める。
- `BRAIN_STR=1` の app build だけが `strres.ko` を `priv/kmod/` に梱包する。通常 firmware には含めない。
- 起動時に flag がある場合だけ module をロードする。Kiosk が standby に入る際、module が使え、VDD5V が無い場合だけ `mem` suspend を呼ぶ。
- standby 前に動画・音声付きデモと camera を止め、復帰後は demo menu に戻す。動画・MIDI の再生位置は自動復元しない。
- STR 前後の RTC 読み書きを `BrainClock` 内で直列化し、復帰後に RTC 時刻を Linux に設定する。optional RTC alarm は `Str.suspend/2` に用意するが、Kiosk は alarm を指定しない。
- STR 復帰後の PSWITCH 短押し・長押しを3秒間無視し、復帰ボタンを次の standby 要求として扱わない。

## 確認済み

- `mise exec -- just app-format`
- `mise exec -- just app-check` — 107 件成功（1 doctest、106 tests）。電池駆動が確認できない場合に STR gate を閉じる host test を含む。
- `mise exec -- just check-license` — REUSE 353/353 compliant。
- `bash -n tools/build_boot_assets.sh`
- `shellcheck --severity=warning -x tools/build_boot_assets.sh`
- `mise exec -- just --list`
- `mise exec -- elixir tools/check_markdown_links.exs`
- `git diff --check`

CI では pinned kernel / STR module build、STR module 同梱 firmware build、続けて通常 firmware から module が除去されることを確認する。

## 未確認と制約

- local `tools/build_boot_assets.sh` は pinned archive を `codeload.github.com` から取得しようとしたが、sandbox の DNS が解決できず停止した。kernel / module build の結果は CI で確認する。
- `tools/check.sh` は shell / Markdown / DTS check が通過したが、HOST/NCM invariant 用の固定 HOST DTB が無く停止した。`tools/fetch_boot_assets.sh` も sandbox の DNS 制限で取得できなかった。
- この作業中、実機は低電池のため利用できないとの連絡があった。STR suspend/resume、RTC alarm、表示・入力・USB・音声・network 復帰は未実施。実機の `/root/str_enabled` も作成していない。
- CI が成功しても実機 wake path、kernel module の runtime compatibility、給電別動作、電池耐久は未確認のままとする。

## 次の確認

P12 PR #80 は CI run #149 の全 job 成功後に squash merge された（merge commit `4246716`）。この branch はその `main` を基点にしている。host test は完了し、P16 PR #81 を作成した。CI run #152 は host / checks / System project が成功し、Buildroot の clean build も完了した。pinned Linux archive の codeload が HTTP 429 を返して `boot-build` が失敗したため、download retry を延長して再実行する。実機試験の安全な電源条件と別 SD 復旧手順が用意できるまでは `/root/str_enabled` を作らない。

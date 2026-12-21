# 2026-12-21: LRADC タッチ停止監視

## 対象

移植元 `hello_kiosk_brain` の `TouchWatch` を `feat/touch-watch` に移植する。
LRADC の `CTRL1` と `/proc/interrupts` を3秒間隔で監視し、タッチ検出 IRQ が無効で ch6/7 IRQ が有効な状態と、
関連 IRQ count の不変が続けて観測されたときだけ `CTRL0_SET` に再測定要求を書き込む。
write の成功を確認してから復旧要求を数え、`/data/hello_kiosk/touch_watch.log` に記録する。

## カーネルコードの確認

固定 Linux source `a9f534c7f53e7ee6bb2cb3581fd471cc964f1601` の
`drivers/iio/adc/mxs-lradc-adc.c` は IRQ handler で `CTRL1` の読み取り値と
`mxs_lradc_irq_mask()` を合わせ、LRADC の IRQ status を clear する。i.MX28 用 mask は `0x1fff`。
一方、`drivers/input/touchscreen/mxs-lradc-ts.c` はタッチ handler 自身の clear mask から
チャネル6/7を除外し、「次の conversion の interrupt を clear しない」処理を持つ。
このため ADC とタッチの IRQ status が共有される競合の経路はコード上にある。

これは PW-SH6 で停止現象を再現した結果ではない。移植元では PW-SH5 で確認したと記されている。
この branch では既存 pinned kernel を変更せず、上流の監視・復旧処理を保守可能な app fallback として移植した。

## 確認済み

- `mise exec -- just app-format` と `git diff --check`: 成功。
- `mise exec -- just app-check`: 成功。doctest 1件を含む74件。候補判定、同一状態を2回要求する条件、IRQ count の変化による解除、CPU 列の合算、必要な IRQ line が欠けた場合を確認した。
- `BRAIN_KMOD_DIR=/tmp/brain-env-sensors-20261221/kmod mise exec -- just firmware`: 成功。firmware UUID は `9fc139c5-02ba-5dab-14c2-07a170d070c9` (`observe-resist`)。
- 同 firmware の `mix upload` は `172.31.85.213` に対して fwup の `Success!` まで完了し、出力は `Upgrading rootfs slot A`。
- upload 完了後、既存の `PowerLog` 永続化テストが2秒の `snapshot/0` timeout で CI 上のみ失敗した。`snapshot/0` の既定 timeout は保ち、sync write の完了を待つ test では `snapshot(10_000)` を使うようにした。ローカル `app-check` は再度74件成功。

## 実機で未確認

- upload 直後は host に USB network interface が現れず、SSH に再接続できなかった。ユーザーが Brain を reset した後に NCM と SSH が戻った。
- reset 後の banner は旧 firmware UUID `be8698f1-fb26-5a4b-2dfc-4f8bb17019ce`、slot B Valid、38 applications started。`Nerves.Runtime.firmware_slots()` は `%{active: "b", next: "b"}` で、`HelloKioskBrain.TouchWatch` はロードされていなかった。slot A に書いた候補 firmware が現在動作していないことは確認したが、原因 (candidate boot failure か slot 選択状態か) は未特定。
- そのため TouchWatch を含む firmware の起動、service status、画面・物理キー・タッチ動作は未確認。fwup 書き込み成功を app 起動成功とは扱わない。
- 固着状態を意図的に作る試験は行っていない。復旧 write が物理タッチを復帰させることと、実機での偽陽性率も未確認。
- driver source の競合経路を確認したが、PW-SH6 上で ADC read とタッチ IRQ の競合・停止を再現してはいない。

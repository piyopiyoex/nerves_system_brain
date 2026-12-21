# 2026-12-21: 有線 ENV センサー

## 対象

`hello_kiosk_brain` の ENV II/III/IV 対応を `feat/env-sensors` に移植する。
USB-I2C 変換には Silicon Labs CP2112 (USB `10c4:ea90`) を使う。

| ユニット | 温湿度 | 気圧 |
|---|---|---|
| ENV II | SHT30 (`0x44`) | BMP280 (`0x76`) |
| ENV III | SHT30 (`0x44`) | QMP6988 (`0x70`, alternate `0x56`) |
| ENV IV | SHT40 (`0x44`) | BMP280 (`0x76`) |

`env4read` が I2C を読み、Elixir の `HelloKioskBrain.Env4` が CRC、補正、種類判別を行う。
USB-I2C adapter を検出した場合だけ `hid-cp2112.ko` を読み込む。I2C バス番号は sysfs から探し、
センサーが未接続または応答しないときは値を消して再探索する。画面は SwitchBot センサーと合わせた
4 列 × 2 行とし、空の枠も維持する。
値の鮮度は wall clock の同期・補正に影響されないよう monotonic clock で判定する。

## module と firmware

`tools/build_boot_assets.sh` は固定 Linux revision `a9f534c7f53e7ee6bb2cb3581fd471cc964f1601` から、
`cdc-acm.ko` と `hid-cp2112.ko` をビルドする。CP2112 module は kernel config で使えない HIDRAW と
GPIO IRQ 部分を patch し、同じ kernel build output と `Module.symvers` に対して外部 module として作る。
両 module の vermagic が一致した場合だけ boot bundle に格納する。

`BRAIN_KMOD_DIR` を指定した app firmware は両 module と ARM 用 static `env4read` を含む。
OTA は app/rootfs slot を更新し、shared boot partition の kernel と DTB は更新しない。

## 確認状況

### 確認済み

- `mise exec -- just app-check`: 成功。host test 67 件 (doctest 1 件を含む)。ENV II/III/IV の分類、SHT CRC、BMP280 換算、未接続状態を確認した。QMP6988 の fixture は parser 分岐確認用の合成値。
- `mise exec -- just check-license`, `bash -n tools/build_boot_assets.sh`, `git diff --check`: 成功。
- Bootlin ARMv5 GCC 14.3.0 で `env4read` を静的リンクし、ARM EABI5 binary を生成した。
- `BRAIN_KERNEL_GIT_DIR=/tmp/nerves-system-brain-linux-p14 BRAIN_KERNEL_JOBS=6 mise exec -- just boot-build /tmp/brain-env-sensors-20261221`: 成功。Linux revision `a9f534c7f53e7ee6bb2cb3581fd471cc964f1601`、kernel `6.1.70-pwsh6-port`。`cdc-acm.ko` と `hid-cp2112.ko` は ARM EABI5 で、両方の vermagic は `6.1.70-pwsh6-port preempt mod_unload modversions ARMv5 p2v8`。boot bundle の6ファイルは `SHA256SUMS` と一致した。
- `BRAIN_KMOD_DIR=/tmp/brain-env-sensors-20261221/kmod mise exec -- just kiosk-firmware`: 成功。最終 firmware UUID `be8698f1-fb26-5a4b-2dfc-4f8bb17019ce` (`raw-lecture`)。static `env4read` と CP2112 module が firmware build output に入った。
- 同 firmware を `mix upload` で `172.31.85.213` に OTA。起動 banner で slot B が `Valid`、kernel `6.1.70-pwsh6-port`、38 applications started を確認した。
- IEx の `HelloKioskBrain.Env4.status()` は `%{driver: :none, bus: nil, found: false, reads: 0, errors: 0, latest: nil, last_error: nil}`。`env4read` と `hid-cp2112.ko` は `priv` に存在した。CP2112 がない状態で ENV 値を `nil` のまま Kiosk を起動できた。

### 未確認

- 現在 ENV II/III/IV 実機と CP2112 adapter が手元にない。
- 実際の読み値、種類判別、センサー単体の故障時表示、ユニット hot-swap は未確認。
- CP2112 adapter が未接続なら module load は行われない。adapter を接続し ENV unit が未接続の場合は、driver load 後に値を空にして再探索する設計。実機での driver load と I2C bus discovery は別途確認する。

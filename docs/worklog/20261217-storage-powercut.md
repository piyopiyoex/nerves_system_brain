# 2026-12-17: read-only rootfs と p4 の電源断耐性

## 目的

A/B ext4 rootfs を read-only で起動し、p4 の既存データを保護する。小さな永続ファイルの同期方法と、実験用の電源断試験 harness を追加する。実機試験には予備 SD を使い、内蔵 eMMC は変更しない。

## 実装

- 4つの p1 selector から kernel に `ro` を渡す。既存カード向け `set-rootfs-ro.a` / `.b` task は selector と one-shot boot state だけを変更する。
- fresh burn は p4 filesystem signature を消して `brain_app_partition_state=fresh` を記録する。
- `hello_kiosk` は `Nerves.Runtime.Init` を `HelloKioskBrain.StorageInit` に差し替える。`fresh` の場合だけ format し、それ以外は mount-only として失敗時に p4 を初期化しない。
- 設定・ログを file sync、atomic rename、親 directory fsync に対応させる。target の `brain-fsync-dir` は C で実装し、host の Python 依存は追加しない。
- p4 mount 前に動く helper log は `/tmp` に置く。BlueZ pairing data は `/data/bluetooth` に保存する。
- `StoragePowerCutTest` は IEx から明示開始する。最大30 power cuts、boot ごとに最大100 record write で停止する。
- `.github/workflows/ci.yml` の旧 `scripts/` 参照を現在の `tools/` に更新する。

## host 検証

- `mise exec -- mix format --check-formatted` (root / example): 成功。
- `mise exec -- mix test` (`examples/hello_kiosk`): 24 passed (1 doctest, 23 tests)。
- `tools/check.sh`: shell syntax、ShellCheck、Markdown links、DTS/DTB、HOST/NCM invariant が成功。
- `tools/check_fwup.sh`: `complete` と `set-rootfs-ro.a` / `.b`、USB HOST/NCM、runtime guard task が成功。read-only migration task は仮想ディスク上で両 slot を選び、p2/p3/p4 の各256 MiB hash が変わらないことを確認。
- `mise exec -- just check-license`: REUSE 3.3 準拠。
- `mise exec -- just local-build`: Buildroot build 成功。`brain-fsync-dir` は ARM EABI5 ELF として生成され、`/var/lib/bluetooth -> /data/bluetooth` symlink を確認。
- `MIX_TARGET=brain mix firmware`: Nerves 2 firmware build 成功。実機候補 UUID `8a5f2c1f-44be-5bb7-2ef0-3e9eda268098`。
- stop race fix と日本語の moduledoc を含む最終 host build は成功。UUID `d6529760-377b-5a7b-d83c-0062e574dd15`、SHA-256 `8de1d82f96b6d260a89d09989df9a9dcc995b5378bfd5ed2965487d894d4ac6e`。この UUID はまだ実機に upload していない。

## 実機 baseline

- PW-SH6、予備 SD、Ethernet 接続。開始時は slot B、firmware UUID `cb449292-08ba-5261-3143-8cba7a046ee7`。
- `mix upload` 前の読み取り確認で `/` は ext4 `ro`、p4 `/root` は ext4 `rw`。`/root/persistence-test` は `survives-ab-update`。
- 最初の候補 UUID `74b45139-261b-5c7a-c291-4cd329dd96a3` は A に書かれたが application start に到達せず、B に戻った。p4 の state marker は未作成で BootTrace に candidate start は残らなかった。
- 調査で `StorageInit` が Nerves Runtime の Supervisor child として必要な `child_spec/1` を持たない問題を見つけた。`use GenServer` と `init/1` を追加し、child spec の回帰テストを加えた。最初の起動失敗は child spec が原因と推定するが、失敗時の serial console capture はない。

## 実機候補確認

- 修正版 UUID `8a5f2c1f-44be-5bb7-2ef0-3e9eda268098` は A で起動し、`Valid (A)`、38 applications started、`firmware_slots() == %{active: "a", next: "a"}` を確認。
- `/proc/cmdline` は `root=/dev/mmcblk1p2 ro`、`mount` は `/` ext4 `ro` と p4 `/root` ext4 `rw`。`brain_app_partition_state` は `ready`、既存 sentinel は `survives-ab-update`。
- target の `/usr/bin/brain-fsync-dir /root` は exit status 0。`DurableFile.atomic_write/2`、`append_sync/2`、`sync_parent/1`、一時検証 record の削除も成功。
- 同 firmware を A から B へ `mix upload` し fwup `Success!` を確認。B は `Valid (B)`、38 applications started、`firmware_slots() == %{active: "b", next: "b"}` で起動。A/B 両方の UUID は同一で、`nerves_fw_validated=1`。
- B の `/proc/cmdline` は `root=/dev/mmcblk1p3 ro`。`/` は ext4 `ro`、p4 `/root` は ext4 `rw`、p4 state は `ready`、既存 sentinel は保持された。

## 未完了の確認

- 途中候補 UUID `f20af490-11b9-572c-7241-02a93be28ab1` の予備 SD A への `mix upload` は、転送表示が約10%で停滞し、SSH の応答も断続的になったため中断した。中断前の読み取りでは active/next は B/B、A/B の UUID はともに `8a5f2c1f-44be-5bb7-2ef0-3e9eda268098`。
- 最終候補 UUID `d6529760-377b-5a7b-d83c-0062e574dd15` の `mix upload` は約45%で SSH connection reset となり、fwup の `Success!` は得られなかった。再起動後の読み取りでは active/next は B/B、A の UUID は未設定、B は `8a5f2c1f-44be-5bb7-2ef0-3e9eda268098`、state は `ready`、`/root/persistence-test` は保持。boot log の直近2回は `previous_exit=unknown` だった。reset 原因は特定できず、A slot の更新は未完了として扱う。最終候補の実機起動確認は未完了。
- `StoragePowerCutTest` を明示開始して、予備 SD で物理電源断を30回行う。USB/5V を外すだけでは internal battery が残るため、全電源を切れる方法を確認してから実施する。各回は物理電源断と reboot/reset を区別して記録し、最終 record checksum、sequence、power-cut 数を照合する。
- p4 mount failure の degraded boot は現在 target で意図的に破損を起こさず、host の decision tests と code review までを確認範囲とする。

# PW-SH6 の rootfs と永続データ

PW-SH6 の firmware は、A/B の ext4 rootfs と独立した p4 を使う。p2/p3 の rootfs は読み取り専用で mount し、アプリの永続データは p4 (`/root`) に保存する。p4 が mount できないときは rootfs 上へ書き込まず、p4 の内容を自動 format しない。

## 保存先

| 保存先 | 用途 | 再起動後 |
|---|---|---|
| `/` (p2 または p3) | System と firmware に含めたファイル | 維持。実行時は `ro` |
| `/root` (p4) | Nerves application data | 維持。p4 が正常なとき `rw` |
| `/data` | `/root` への symlink | `/root` と同じ |
| `/tmp`, `/run` | 一時ファイル、実行時 lock | 再起動で消える |
| `/proc`, `/sys`, `/dev` | kernel interface、デバイス | 永続データ用ではない |

`hello_kiosk` は `/data/hello_kiosk` に設定・メモ・上限付きログを保存し、NervesSSH の host key も Nerves Runtime の設定により p4 へ置く。音声生成や p4 mount 前に動く hardware helper の診断ログなど、再作成できる一時データは `/tmp` を使う。BlueZ の `/var/lib/bluetooth` は `/data/bluetooth` への symlink として作り、pairing key を p4 に置く。

## 既存カードを read-only rootfs へ移行する

`mix upload` は共有 p1 を更新しない。既存カードの p1 に `rw` selector が残っている場合、次の手順で `ro` selector に移行する。

1. `StorageInit` を含む firmware を `mix upload` し、A/B 両 slot で起動・validation できることを確認する。rollback 先も p4 を自動 format しない firmware にしておく。
2. PW-SH6 を停止し、microSD を host に接続して自動 mount された partition を unmount する。
3. `hello_kiosk` の firmware archive を指定して、現在利用する slot に応じた task を実行する。

```sh
cd examples/hello_kiosk
MIX_TARGET=brain mix burn --device /dev/sdX --task set-rootfs-ro.b
# A を選ぶ場合は `set-rootfs-ro.a`
```

この task は p1 の4 selector と `uEnv.txt`、sector 32-63 の one-shot boot state だけを更新する。p2/p3 rootfs と p4 のデータは書き換えない。`mix burn` の既定 `complete` task はカード全体を再初期化するため、この移行には使わない。task 実行後は SD を安全に取り外して boot し、`/proc/cmdline` と mount 状態を確認する。

新規カードには [`just burn-sd`](getting-started.md#3-firmware-を-microsd-に書き込む) を使う。内部の `fwup complete` が `ro` selector と `fresh` provisioning state を設定する。

## p4 の初期化と mount failure

標準の `Nerves.Runtime.Init` は application partition を mount できないと format する。破損や I/O error の p4 も初期化してしまう可能性があるため、`hello_kiosk` は `HelloKioskBrain.StorageInit` を `:nerves_runtime, :init_module` に設定する。

- `mix burn` の `complete` task は p4 の古い filesystem signature を消し、firmware metadata に `brain_app_partition_state=fresh` を記録する。
- `StorageInit` は `fresh` のときだけ p4 を format する。format 成功後、p4 を writable mount する前に state を `ready` に記録する。
- 既存 media の state が未設定なら、mount が成功した場合に限って `ready` と記録する。mount failure は format せず、警告を出してアプリの degraded boot を続ける。
- `ready` または未知の state で mount に失敗した場合も format しない。p4 の修復はカードを取り外して backup 後に行う。

mount failure 中は `/root` の mount がなく、`/data` は読み取り専用 rootfs 上を指す。書き込みは `EROFS` で失敗し、ファームウェア・設定・メモを rootfs に保存しない。画面と揮発性の動作は継続できるが、永続化できない。p4 の状態が回復するまでデータ依存の操作を避ける。

この保護は Nerves System がすべてのアプリへ強制できるものではない。p4 を使うアプリが自動 format を避けるには、自身の `:nerves_runtime, :init_module` に mount-only / 明示 provisioning の initializer を設定する必要がある。System の default Nerves Runtime initializer は変更していない。

## 書き込み耐性

設定の置き換えは同じ p4 上の temporary file に書き、file sync、atomic rename、親 directory の fsync の順に行う。`brain-fsync-dir` は target 上で `open(O_DIRECTORY)` と `fsync` を行う。ホスト試験では Linux の `sync -f` を使う。

手書きメモは長さ付きレコードで追記し、truncate の後に file sync する。読み込みは末尾に残った不完全レコードを無視し、有効な prefix を保つ。起動ログは 64 KiB、電池ログは行数上限を持つ。ログ類は状態の一次保存先ではない。

これらの対策でも SD カード故障、p1 / raw boot state の書き込み、rootfs image 更新途中のカード取り外しは防げない。A/B update は非稼働 slot へ全体を書いてから切り替える。shared p1 は A/B rollback の対象外なので、kernel / DTB / loader の変更は別 SD と復旧 copy を使う。

## 確認手順

まず実機で mount 状態を読み取る。

```elixir
File.read!("/proc/cmdline")
File.read!("/proc/mounts")
```

正常時は kernel command line に `ro` があり、`/` が `ro`、p4 `/root` が ext4 `rw` であることを確認する。p4 failure 試験では予備 SD を使い、`ready` state の p4 mount failure が再 format されず、rootfs が `ro` のままアプリが起動することを確認する。reset、正常 reboot、物理電源断は別の試験として記録する。

host checks:

```sh
tools/check_fwup.sh
cd examples/hello_kiosk && mix test
```

物理電源断の予備 SD 試験では、起動後に IEx から harness を明示開始する。

```elixir
HelloKioskBrain.StoragePowerCutTest.start("spare-30", 30, 500)
HelloKioskBrain.StoragePowerCutTest.status()
```

run は 30 回を上限にし、各 boot で最大100回の同期済み record 更新後に一時停止する。試験中だけ予備 SD の給電を
物理的に切り、再接続後に `status/0` が有効な checksum と増えた power-cut 数を返すことを確認する。試験中の software
reboot も boot count として数えるため、物理電源断だけを行う。停止・中断は `stop/0` を使い、最終 state を保存する。

実機試験の結果と未確認範囲は [ストレージ・電源断作業記録](worklog/20261217-storage-powercut.md) に残す。

# 0007: blank SD provisioning と A/B update を分離する

## 状態

採用

## 背景

ADR 0006 の firmware PoC は既存 SD の FAT p1 に brain-hackers の boot files があることを
前提としていた。そのため `mix firmware.burn` は MBR と p2 rootfs を生成できても、blank SD を
単独では起動可能にできなかった。

一方、`mix upload` に必要な安全な update は別の問題である。現行機は p2 を writable rootfs として
起動しており、その p2 を実行中に全体上書きすることはできない。

固定 buildbrain 2026-03-25-024518 の PW-SH6 U-Boot source を確認した結果、p1 の `uEnv.txt` を
import して `sdroot` を上書きできる。従って p2/p3 の選択は将来可能だが、bootcount、rollback、
slot health confirmation は提供されていない。

## 決定

blank SD の初回 provisioning と A/B update を別段階で扱う。

- `complete` task は fixed buildbrain release から検証済み checksum で取得する
  `edsh6exe.bin`、`zImage`、`imx28-pwsh6.dtb` を FAT p1 に書く。
- これらの third-party binary は source repository に commit しない。取得スクリプトと source URL、
  release tag、SHA-256 を管理する。
- p2 の ext4 rootfs/release を含む single-root layout は、初回 flash 用として維持する。
- p1 より前の未使用領域の sector 16-31（8 KiB）を、`Nerves.Runtime` が読む標準的な
  U-Boot-format firmware metadata store として使う。これは PW-SH6 の bootloader environment
  とは独立しており、boot selection には使わない。
- A/B rootfs、p1 の boot selector、health confirmation、rollback、remote updater は一体として
  別設計・別実機検証にする。現時点で `mix upload` を有効化しない。
- `sd/populate_sd.sh` と `sd/deploy_release.sh` は legacy/recovery path として当面残す。blank SD
  firmware の実機 boot が確認され、復旧手順を文書化するまで削除しない。

## 理由

- initial provisioning は `fwup` の `fat_mkfs` / `fat_write` と ext4 image write だけで完結し、
  current boot path の安全な拡張である。
- A/B を単に p3 として追加しても、起動失敗時に戻す仕組みがなければ remote update の安全性は得られない。
- 上流の boot assets を repository に再配布せず、固定された検証済み source から取得することで、
  provenance とライセンス境界を明示できる。

## 影響

- source checkout からの `mix firmware` の初回実行には `curl`、`unzip`、`sha256sum` が必要になる。
  取得済み assets は System の `boot/` directory に再利用される。fetch 後に作った portable
  System artifact には bundle が含まれるため、その consumer は再取得しない。
- `complete` は firmware metadata store に product/version/UUID/platform/architecture/validation status を
  記録するため、`Nerves.Runtime.KV` と `NervesMOTD` から通常の Nerves firmware 情報を取得できる。
- metadata store を持たない既存 SD は引き続き起動できるが、標準 firmware 情報は `complete` で
  再作成するまで取得できない。
- `complete` は p1 を作り直すため、既存 p1 の任意ファイルは保持しない。p1 には HOST / NCM の
  参照 DTB を両方配置し、fresh burn では HOST を active にする。切り替えは Linux PC では
  `sd/set_usb_mode.sh`、PW-SH6 上では System の `brain-usb-mode` を使う。application は後者を呼ぶだけにする。
- manual deployment scripts は標準 workflow の必須要素ではなくなるが、移行期間の保険として残る。

## 再評価条件

- blank SD からの実機 boot が、host / peripheral DTB の双方で確認できた場合。
- U-Boot の `uEnv.txt` 読み込みを使った p2/p3 slot selection と、power-loss 時の挙動を実機で
  評価できた場合。
- bootcount/rollback を導入する boot manager または recovery updater の責務と実装が固まった場合。
- standard `mix upload` protocol と安全な inactive-slot writer を結合できた場合。

実 firmware を用いた初回 provisioning の検証手順は [fresh-sd-provisioning.md](../fresh-sd-provisioning.md) を参照。

## 2026-12-19 追記

初期 image は firmware の complete task から生成し、既存 SD の複製を前提にしない。容量と checksum を記録する。通常 provisioning と全領域の媒体診断を分離する。既知の FAT 差異を理由とした production 設定変更は行わない。後続の A/B 設計は ADR 0011、0012、0014 を参照する。

実 firmware の `fsck.fat -n` で確認した BOOT label の不整合のみを警告として扱う。終了コードと診断全文の組み合わせを検査し、その他の異常は拒否する。production の FAT は変更しない。

追記: 通常の予備 SD 初期化は fwup complete と重要領域の読み戻しを組み合わせる。
全容量 dd/cmp は独立した診断用途に残す。実機起動の合否とは分離する。

### 初期プロビジョニングの安全性強化

論理セクタサイズを再確認し、書き込み前の未完了記録と読み戻し後の完了記録を分離する。raw image は検証後に排他的に公開する。実 firmware と実機での追加検証は未実施。

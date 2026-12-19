# 新規 SD カードの初期 provisioning

## 目的と前提

P13 とは独立して、既存 SD に依存しない初回起動を検証する。正常起動する SD は書き込み対象にしない。実験には予備 SD のみを使う。

## ホスト側の検証

Linux で fwup、Python 3、mtools、dosfstools、e2fsprogs、u-boot-tools、unzip を用意する。CI の fwup は 1.16.0。通常の System / application ビルド手順は [local-build.md](local-build.md) を参照する。

```bash
just local-setup
just local-build
# local-env の出力を Bash で評価してから application をビルドする。
eval "$(just local-env)"
(cd examples/hello_kiosk && mix deps.get && mix firmware)
find examples/hello_kiosk/_build -name '*.fw'
# 上で確認した実際の firmware パスを指定する。
just image /path/to/hello_kiosk.fw /tmp/brain-fresh.img
just inspect-sd /tmp/brain-fresh.img
```

`image` は新規の通常ファイルに complete を適用する。既存出力を拒否し、MBR、FAT、ext4、boot asset、初期 slot、p4 の fresh 状態を検査する。成功時だけ出力の作成に進む。イメージ容量は最小構成の 833 MiB。実機容量への p4 拡張は別途 `mix burn` で検証する。バイト単位で同一の再ビルドを保証するものではない。ハッシュと fwup バージョンを記録する。

## 実機切り分け

1. 予備 SD の現状を読み取り専用で記録する。`lsblk` で対象を確認し、自動マウントを解除する。
2. [buildbrain](https://github.com/brain-hackers/buildbrain) の固定リリースのイメージと手順を確認し、予備 SD で upstream 単独起動を試す。直接起動に必要な操作も記録する。
3. upstream image、Nerves image、予備 SD の `tools/inspect_sd.sh` 出力を比較する。正常 SD の参照は必要時のみ、読み取り専用で行う。
4. 同じ予備 SD に標準の `mix burn` を実行し、起動を試す。書き込み前に対象を再確認する。
5. 差分を一つずつ切り分ける。FAT 種別は BPB のクラスタ数から判定し、MBR の type と区別する。差異だけでは原因と断定しない。
6. 初回起動成功後に A/B 更新、rollback、p4 の初期化とデータ保持を確認する。

ホスト検証の成功は PW-SH6 の起動成功を意味しない。upstream の起動要件と実機結果は未確認であり、現時点では production の fwup 設定を変更しない。

## 容量一致 image の実機比較（予備 SD のみ）

2026-12-19 の比較では、15,978,201,088 bytes の image A と B の全領域を比較し、p4 の ending CHS の 3 bytes だけが異なることを確認した。A は fwup の出力、B は正常 SD と同じ CHS を持つ実験用 image。production の設定は変更しない。

正常 SD を物理的に取り外し、自動マウントを無効にする。予備 SD のデータは全消去される。USB カードリーダーの永続名を確認し、全 partition をアンマウントする。

```bash
lsblk -o NAME,SIZE,TYPE,TRAN,MODEL,SERIAL,RO,MOUNTPOINTS
ls -l /dev/disk/by-id/usb-*
sudo tools/test_sd_provisioning.sh "$WORK/capacity-matched.img" /dev/disk/by-id/usb-REPLACE_ME
```

容量が一致する USB whole disk のみを受け付ける。確認文字列を入力した後、全領域を書き込み、flush 後に全 bytes を比較する。ログは `/tmp/brain-sd-provisioning.*.log` に保存する。PASS は書き込みの検証結果であり、起動成功ではない。自動マウントやデバイス交換を完全に防ぐ仕組みではないため、実行中に抜き差ししない。

A の cold boot が失敗した場合に限り、同じ予備 SD で B を同様に試す。両方失敗した場合は upstream Brainux の起動を確認する。起動結果は別途 worklog に記録する。

## 基本設計と段階的な実装

- Phase 1: `complete` を唯一の初期 image 生成経路とし、容量と SHA-256 を JSON に記録する。既存 SD は入力にしない。
- Phase 2: 実 firmware の rootfs payload、boot assets、MBR、初期 metadata、p3/p4 marker を検証する。FAT の label/hidden sectors の差は原因と断定しない。`fsck.fat -n` の終了コード 1 は、BOOT label の既知の診断だけが出た場合に限り許容する。未知の診断は失敗とする。
- Phase 3: USB whole disk の識別と明示確認を維持する。通常経路は `fwup complete` と必要領域の読み戻しに移行する予定。現時点の全領域比較ツールは診断専用とする。
- Phase 4: 予備 SD、reader、host を交換して容量と読み戻しを比較する。正常 SD は取り外す。
- Phase 5: fresh cold boot、p4 初期化、再起動、A/B update、rollback、電源断を実機で確認する。

容量指定と manifest の例:

```bash
just image-capacity /path/to/hello_kiosk.fw /tmp/brain-fresh.img 15978201088
cat /tmp/brain-fresh.img.json
```

manifest は firmware、image、boot asset の SHA-256 と fwup version を記録する。実機起動を保証しない。生成途中で失敗した出力は再利用せず、削除して再生成する。容量指定時の fwup の拡張動作は実環境で確認が必要。

`just check` は既存の静的検査、fwup 回帰試験、引数検査、FAT 診断分類を実行する。manifest schema 2 の `warnings` に `fat_boot_volume_label_mismatch` を記録する。診断は C locale の観測済み出力に限定し、未知の書式も拒否する。FAT の修復は行わない。

## Phase 3: 実 SD への直接書き込み（実機検証前）

予備 SD のみを接続し、自動マウントを無効化する。既知の起動可能な SD は取り外す。
`ls -l /dev/disk/by-id/` で USB のディスク全体の永続名を確認する。
`just provision-sd FIRMWARE DEVICE NEW_REPORT.json` は firmware のコピーを事前検証し、
容量・識別情報・マウント・swap・holders を確認した後、明示的な ERASE 入力を要求する。
書き込みは `fwup complete` を使用する。全容量の dd は通常手順に含めない。
flush 後、MBR、FAT、boot ファイル、rootfs、初期環境、p3/p4 初期マーカーを読み戻して検証する。
全領域の一致や実機起動は保証しない。USB の抜き差しや他プロセスの操作は禁止する。
ロックは協調的であり、自動マウントや他の書き込みを完全には防げない。
現段階では serial は検証用の provisioning-test 固定であり、量産用途ではない。
物理結果の JSON 化と出力の原子性改善は後続課題とする。

### 安全性強化と完了記録

書き込み前と読み戻し後に論理セクタサイズも再確認する。書き込み後は udev の処理完了を待つ。自動マウントの無効化と正常な参照 SD の取り外しは引き続き必須であり、デバイス交換との競合を完全には防止できない。

報告先は既存ファイルのないパスを指定する。書き込み前に `incomplete` の JSON を作成し、読み戻し成功時のみ `.verified.json` を追加する。両者は実機起動を保証しない。直接スクリプトを実行する場合は環境変数 `NERVES_SERIAL_NUMBER` を指定できる（sudo の環境変数引き継ぎに注意）。未指定時は従来の `provisioning-test` を使う。

raw image は出力先と同じファイルシステム上で検証してから上書きなしで公開する。JSON を完了印とし、強制終了などで image のみ残った場合は未完了として扱う。ハードリンク対応の出力先が必要となる。

### 安全性の回帰テスト

`just check` と CI では、デバイス情報を模擬した安全性判定と、一時ファイルによる image 公開処理を検証する。実ブロックデバイスへのアクセスや sudo は不要。既存 image / manifest の保護、manifest 公開失敗時の image の取り消し、マウント確認コマンドの異常終了を検証する。実機でのデバイス交換や自動マウントとの競合、電源断耐性は保証しない。

## Phase 4A: 読み取り専用のメディア診断

`just diagnose-sd SOURCE REFERENCE` は既存の `inspect_sd.sh` と重要領域の SHA-256 比較を組み合わせる。REFERENCE は検証済みの通常ファイルとし、実 SD の場合は USB の whole-disk by-id を指定する。必要な読み取り権限を事前に確保し、自動マウントを無効にする。正常な SD は接続しない。

JSON は標準出力に出す。終了コード 0 は全対象領域の一致と MBR/BPB 検査成功、1 は差異または読み取りエラーを示す。引数・環境の異常では JSON が出ない場合もある。実 SD は direct I/O、通常ファイルは buffered I/O で各領域を 3 回読む。固定レイアウトの MBR、metadata、p1、p2、p3/p4 の先頭 128 KiB を比較する。追加の範囲は `python3 tools/diagnose_sd.py SOURCE REFERENCE --region OFFSET LENGTH` でバイト単位（512 バイト境界）に指定する。

容量が異なる場合の MBR 差異や、起動済み SD の metadata・初期化領域の差異は正常な場合がある。stable_difference は故障を意味しない。unstable や read_error も SD とリーダーのどちらが原因かは確定しない。比較元の manifest 検証、カーネルログ収集、実機試験は別途必要。診断中の外部書き込みやデバイス交換は避ける。全領域検査や起動検証ではない。

## Phase 4B: 比較元の検証と診断結果の補足

比較元には `just image` が生成した隣接 JSON manifest (schema 2) が必要となる。容量と image 全体の SHA-256 を照合する。これは署名検証ではない。通常ファイルの試験に限り `--allow-unverified-reference` で manifest がない場合を許容する。不正な manifest は許容しない。

診断 JSON は schema 2 とし、領域別の状態集計を追加する。容量に対応した p4 の終端 CHS・セクタ数のみの差異は `capacity_difference_candidate` として補足する。追加の buffered read による参考情報であり、元の stable_difference と終了コード 1 は維持する。未使用領域の差異を自動的に正常とは判定しない。

読み取り前後にパスと開いたファイルの識別情報を確認し、実 SD では容量も再確認する。実 SD の診断前後に dmesg の末尾 200 行を記録する。ログ取得権限がない場合も診断は続行する。ログは対象デバイスに限定されないため、共有前に確認する。デバイス交換との競合や外部書き込みを完全には検出できない。

## Phase 4C: 実 SD の読み取り専用診断

正常起動する SD は取り外し、問題のある SD のみ接続する。`lsblk -o NAME,SIZE,MODEL,TRAN,RO,MOUNTPOINTS` と `ls -l /dev/disk/by-id/` で対象を確認する。自動マウントを停止し、対象の全パーティションが未マウントであることを確認する。診断は RO の媒体も許容し、マウント、swap、holders がある場合は拒否する。診断中も識別情報と利用状態を再確認するが、外部書き込みとの競合を完全には防げない。

`just diagnose-device` は USB whole disk の by-id パスと manifest 付きの参照 image を引数に取る。`just diagnose-device-region` はさらにバイト単位の offset と length を取る（512 バイト境界）。過去の 32 KiB 差異の正確な offset は当時の記録から確認し、推測しない。比較元の容量を超える領域は検査できない。

標準出力を新規の JSON ファイルへ、標準エラーを別ファイルへ保存し、終了コードも記録する。終了コード 1 は差異または読み取り失敗を示す。事前検査失敗時は JSON が生成されない場合がある。ログには他のデバイスの情報も含まれる。共有前に確認する。direct I/O は OS のページキャッシュを回避するが、リーダーや SD 内部のキャッシュまでは保証しない。実機での動作は未確認。

### 内容単位の比較（Phase 4D）

`just diagnose-semantic SOURCE REFERENCE FIRMWARE` は検証済み image と元の firmware を使い、boot ファイル、rootfs payload、U-Boot 環境変数を比較する。実 SD は `diagnose-device-semantic` を使用する。firmware の SHA256 は manifest と照合する。容量の異なる reference も利用できる。既存の direct I/O 診断は維持し、追加の比較は buffered read と一時ファイルを使用する。作業領域は約 650 MiB 必要。fsck は修復せず終了コードと出力を記録する。環境変数には機器固有情報が含まれる可能性があるため、報告の共有前に確認する。差異は故障判定ではなく、終了コードも従来の領域比較を維持する。実機起動の保証はしない。

## 物理 provisioning 用 fwup の準備

`just provision-sd` は sudo の secure PATH に依存する。ユーザーの mise や Buildroot の PATH を root に引き継がない。物理書き込みには、信頼する fwup 1.16.0 を root 管理領域へコピーして使用する。

```bash
# Nerves Buildroot 版を選ぶ場合
just install-provisioning-fwup "$HOME/nerves_systems/o/brain/host/bin/fwup"

# または、mise 版を明示的に選ぶ場合（version が 1.16.0 の場合のみ受け付ける）
just install-provisioning-fwup "$(mise which fwup)"

sudo /usr/local/libexec/nerves-system-brain/fwup --version
```

インストール時に選択した実行ファイルは root 所有・group/world non-writable として配置する。特権 provisioning はこの固定パスの所有者・権限・version を確認し、他の `fwup` や PATH 上の実行ファイルへフォールバックしない。バイナリの出所を確認して信頼できるものだけを指定すること。現行の実機実験では 1.16.0 を固定し、1.17.2 への変更は別途検証する。

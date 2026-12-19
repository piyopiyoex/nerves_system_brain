# 2026-12-19 新規 SD provisioning の検証基盤

## 確認事項

- 基準は d489fba。P13 の d6c0fdb とは fwup.conf、fwup-ops.conf、check_fwup.sh の差分がない。
- 9f54027 の populate_sd.sh は既存 p1 と p2 を要求し、p1 の FAT を作成しない。
- ad1bbb3 から p1 の type 0x0c、64 MiB、fat_mkfs が使われている。
- 過去の fresh burn 成功記録があるため、現行方式が常に失敗するとは断定できない。

## 変更

実 firmware の検証タスク、読み取り専用 MBR/BPB 診断、CI の検証ステップを追加。既存の synthetic firmware 検証に loader の比較を追加。production の partition / boot state / update 設定は変更しない。

## 未確認

fwup、FAT 検査ツール、実機を利用した一連の試験は未実施。upstream の FAT 作成条件、予備 SD の互換性、根本原因は未確定。

## 追加のホスト検証

- 正常 SD と新規 image の FAT32 主要パラメータ、予約領域、Brain boot state は一致。FAT label の不整合と hidden sectors=0 は正常 SD にも存在した。
- edsh6exe.bin と zImage の内容および連続 cluster chain は一致。active DTB の差は USB host/peripheral の選択と整合する。
- Nerves metadata の表示値の差は UUID、slot B、p4 fresh/ready。CRC は未検証。
- 容量一致 image の MBR の差は p4 ending CHS の 3 bytes のみ。CHS を合わせた実験用 image と元 image の全 15,978,201,088 bytes の比較でも差は同じ 3 bytes のみ。
- 予備 SD への書き込み・読み戻し用スクリプトを追加。実デバイスでの検証と cold boot は未実施。原因は未確定。

## 追加実装（部分実装）

容量指定、JSON manifest、rootfs payload 比較、初期 metadata の検査を追加した。全領域診断の固定容量制限を解除した。通常の物理 provisioning、FAT 警告の厳密な分類、依存バージョンの完全な記録は未実装。production fwup 設定は変更していない。

ホスト環境では Bash 構文と引数拒否のみ確認する。fwup 等の依存ツールと実機がないため、実 firmware による動作確認は未実施。32 KiB の読み戻し不一致と起動失敗の因果関係は未確定。

## FAT 診断分類

開発機で fwup 1.16.0 による実 firmware の complete と MBR 検査が成功した。fsck.fat 4.2 は BOOT label の不整合を報告し終了コード 1 となった。既知の出力だけを許容する分類器、回帰試験、manifest の警告、just check を追加した。分類器の fixture 試験と引数試験を実施した。実 firmware の再検証、全ホスト検査、実機起動は未実施。

### Phase 3 初期実装

既存の USB 安全確認とオフライン検証を共通化し、fwup complete による直接書き込みと
重要領域の読み戻しを追加した。boot ファイル抽出の対話を除去した。
実 firmware / 実 SD での新経路の確認は未実施。起動失敗の原因は未確定。

### 初期プロビジョニングの安全性強化

論理セクタサイズを再確認し、書き込み前の未完了記録と読み戻し後の完了記録を分離する。raw image は検証後に排他的に公開する。実 firmware と実機での追加検証は未実施。

### Phase 3 異常系回帰テスト

実 firmware の最小容量と 1 GiB の image 生成に成功。1 GiB では p4 が 915456 セクタに拡張され、boot asset の SHA-256 は不変だった。安全性判定の模擬テストと公開処理の異常系テストを追加した。物理 SD への書き込みと起動は未検証。

### Phase 4A

読み取り専用の領域比較と JSON 出力を追加。通常ファイルによる一致・p4 差異の回帰試験を実施。実 SD の direct I/O、カーネルログ、起動失敗との因果関係は未検証。

### Phase 4B: 比較元と読み取りの信頼性

manifest の容量・SHA-256 照合、読み取り前後の識別情報確認、容量差異候補の補足、状態集計、実 SD の dmesg 採取を追加した。通常ファイルでの回帰試験と判定関数の試験は成功。実 SD の direct I/O、ログ取得、デバイス交換試験は未実施。

### Phase 4C

実 SD の利用状態を読み取り前後に確認し、マウント・swap・holders のある媒体を拒否する。実 SD 用の Just recipe と任意領域の診断手順を追加した。実メディアでの検証は今後実施する。

### Phase 4D

物理診断で MBR の容量差候補、metadata・boot・rootfs の安定した差異を観測した。内容単位の比較を追加した。元 firmware の SHA256 を照合し、boot ファイル、rootfs payload、環境変数、読み取り専用 fsck の結果を記録する。実 SD での追加検証は未実施。

### Phase 5A.1: 物理 provisioning の fwup 実行環境

sudo の secure PATH にユーザーの mise / Nerves Buildroot `fwup` が含まれず、root 実行時に `fwup` が見つからないことを確認した。物理書き込み用には、開発者が明示した fwup 1.16.0 を `/usr/local/libexec/nerves-system-brain/fwup` へ root 所有・非書き込み可能で配置する方針を採用。特権スクリプトは固定パス、所有者、mode、version を確認し、ユーザー PATH は継承しない。ホスト回帰試験を追加。実機へのインストール・SD 書き込み・cold boot は未実施。

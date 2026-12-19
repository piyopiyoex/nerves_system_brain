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

# P20 減光・スタンバイ設定

更新日 2026-12-23。対象はPW-SH6の `examples/hello_kiosk`。利用者が設定画面から減光時間、閉蓋時の自動standby、standby中のタッチ復帰を切り替えられるようにする。

## 実装

- 設定画面に「減光」「スタンバイ」の行と専用ダイアログを追加した。
- 減光時間は 0 / 30 / 60 秒から選び、既定値は既存動作に合わせて60秒とする。減光を0秒にしても、既存の120秒後の自動standbyは続く。
- 蓋の自動standbyとタッチ復帰は個別に切替できる。既定は現在の動作を保つため両方ONとする。閉蓋時は自動standbyをOFFにしても、蓋状態の追跡と物理キー抑止は維持する。
- 設定は `:bl_dim`、`:stb_lid`、`:stb_touch` として、既存の `/data/hello_kiosk/kiosk_settings.term` に保存する。
- `Standby` に実行中設定の反映を追加した。タッチwakeがOFFの場合はstandby中のタッチを消費し、キーによる復帰は維持する。
- 設定行を追加するため、画面下部の通知を1行表示にまとめた。

## 確認

- `mise exec -- just app-format`: 成功
- `mise exec -- just app-check`: 119件成功（1 doctest、118 tests）
- 新しいhost testで減光無効時の120秒standby、閉蓋自動standbyのON/OFF、タッチ・ペン・キーの復帰条件、共有設定ファイルからの復元を確認した。
- PR #92 はmerge済み。CI run #189の全5 jobが成功し、System buildとfirmware buildもCIで確認した。
- PW-SH6での設定画面・物理操作・再起動後の復元は未確認。
- 2026-12-23の確認時は `172.31.85.213` からping応答がなく、SSH port 22にも接続できなかったためOTAしていない。

## 残作業

- PR CIを通す。
- PW-SH6で設定行とダイアログの配置、各値の保存、減光、閉蓋自動standby、タッチ復帰ON/OFF、再起動後の復元を確認する。

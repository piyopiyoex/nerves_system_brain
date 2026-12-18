# P13: switch source の整合性

- reader PID ごとに switch 状態を保持し、複数 source の asserted 状態を優先する。
- 切断・自動 reader 廃止時に source を除去する。最後の source 消失時は UI の永久ロックを避けるため開蓋・通常モード相当へ戻す（物理状態の確認ではない）。
- 廃止 reader の遅延イベントは無視する。
- 設定された device path を文字列に正規化する。
- 集約の host test を追加。読み取り専用診断スクリプトを追加。

## 実機確認

診断スクリプトを端末に転送し `sh p13-diagnostics.sh` で実行する。蓋開閉・タブレット切替・消灯復帰・USB/ネットワーク継続を確認する。センサーが存在しない場合は DTB/driver を確認する。

## 未検証・制約

Elixir/OTP、ARM build、実機は未検証。別 fd の ioctl とイベントキューの順序保証は未解決。SYN_DROPPED 後のキー・タッチの完全な状態復元も未実装。GPIO/DTB は変更しない。

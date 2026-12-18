# P13 switch 初期状態取得・再同期

- native helper `input_switches` を既存 Makefile に追加。EVIOCGBIT と EVIOCGSW で対応 switch のみ取得する。
- evdev open 後および再接続時に取得。SYN_DROPPED 後は次の SYN_REPORT まで破棄し、switch を再取得する。タッチの押下状態も破棄する。
- helper が失敗した場合は従来のイベント待ちに戻る。デバイスパスは従来どおり設定する。
- helper は別 fd で状態を取得するため、キュー内の古いイベントとの厳密な順序保証はない。キー・ABS の完全な再同期も未実装。
- host C build 成功（-Wall -Wextra）。/dev/null は終了コード 1、引数なしは 2。実 evdev、ARM build、Elixir compile、ExUnit は未検証。
- 実機では閉蓋起動、tablet 起動、再接続、連続開閉、未対応デバイスを確認する。GPIO/DTB は未変更。

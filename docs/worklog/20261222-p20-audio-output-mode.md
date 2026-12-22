# P20 音声出力先の自動 / USB 選択

更新日 2026-12-22。対象はPW-SH6の `examples/hello_kiosk`。音量・マイク画面から本体codec優先とUSBオーディオ優先を選ぶ。

## 実装

- `audio_out` 設定値（0 = 自動、1 = USB）を既存の `/data/hello_kiosk/kiosk_settings.term` に保存する。
- 自動は本体 `BrainBU26154` を優先し、USBはUSBオーディオカードを優先する。選んだ種類がない場合はもう一方へフォールバックし、どちらもない場合は最初の再生PCMカードを使う。
- 明示的な `audio_prefer` 設定がある場合は、従来どおりその優先順を保つ。接続済みのBTスピーカーは両モードに優先する。
- 音量・マイク画面に選択ボタンを追加し、切替時に新しい出力先へ保存済みのMixer設定を適用してタッチ音を鳴らす。

## 確認

- `mise exec -- just app-format`: 成功
- `mise exec -- just app-check`: 114件成功（1 doctest、113 tests）
- 新しいhost testで自動 / USBの優先順位、各カードがない場合のfallback、明示設定の優先、設定ファイルからの復元を確認した。
- `mise exec -- just check-license`: REUSE 366 / 366 files compliant
- `mise exec -- elixir tools/check_markdown_links.exs`: 成功
- `git diff --check`: 成功
- PR #91 は merge 済み。CI run #187 の5 jobがすべて成功し、System build と firmware build もCI上で確認した。
- PW-SH6の画面操作、実際の出力切替、再起動後の復元は未確認。確認時は `172.31.85.213` からping応答がなかった。

## 残作業

- PW-SH6で本体codec / USBオーディオの切替と保存を確認する。BTスピーカー接続時はBT出力が優先されることも回帰確認する。
- P20の減光・蓋連動・touch wakeは[後続worklog](20261223-p20-dim-standby-settings.md)に記録する。

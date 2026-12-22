# P20 camera URL の画面設定

更新日 2026-12-22。対象はPW-SH6の `examples/hello_kiosk`。設定画面からネットワークカメラの snapshot URL を編集し、再起動後も使えるようにする。

## 実装

- 設定画面にカメラ行を追加し、画面キーボードで snapshot URL を入力・編集できるようにした。記号レイヤーで `:` と `/` を入力でき、物理キー入力にも対応する。
- `http://` の URL を最大512 byteで受け付ける。HTTPS は既存の `CameraMonitor` と同じく未対応とし、画面に理由を表示する。
- URL は既存の `/data/hello_kiosk/kiosk_settings.term` に保存する。URLを空にして保存するか「設定を削除」を選ぶと、保存値を削除してカメラ監視を停止する。
- `CameraMonitor` は保存値を起動時に読み、形式が無効な値は使用しない。カメラ画面の未設定案内を設定画面へ誘導する文言に変更した。
- 充電設定の有無に応じてカメラとfirmwareの行を配置し、既存の時計・Wi-Fi・ネットワーク・充電設定を残す。

## 確認

- `mise exec -- just app-format`: 成功
- `mise exec -- just app-check`: 108件成功（1 doctest、107 tests）
- `git diff --check`: 成功
- `Mixer.parse_settings/1` でcamera URLの復元、未知の文字列設定の除外、512 byte上限を確認した。
- PR #90 は merge 済み。CI run #185 の5 jobがすべて成功し、System build と firmware build もCI上で確認した。
- PW-SH6での設定画面・再起動後の復元・カメラ映像表示は未確認。確認時はホストから `172.31.85.213` に ping 応答がなく、SSHもtimeoutした。

## 残作業

- PW-SH6で設定画面の配置、記号入力、保存・削除、再起動後の表示を確認する。
- ネットワークカメラが利用できる場合に映像取得と再接続を確認する。
- P20のaudio output modeは[別worklog](20261222-p20-audio-output-mode.md)に記録した。減光・蓋連動・touch wakeは[後続worklog](20261223-p20-dim-standby-settings.md)に記録する。

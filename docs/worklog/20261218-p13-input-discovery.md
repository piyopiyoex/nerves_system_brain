# P13: switch デバイス自動検出

- sysfs の capabilities/sw の下位ビットから SW_LID / SW_TABLET_MODE を検出する。
- 5 秒ごとに再探索し、既存の touch/key パスとの重複を避ける。明示設定は維持する。
- 消失した自動検出 reader は終了する。明示設定 reader は再接続を継続する。
- bitmap と仮想 sysfs の ExUnit テストを追加した。

## 検証と制約

C helper はホスト cc の -Wall -Wextra -Werror でビルド成功、/dev/null は終了コード 1。Elixir/OTP がないため ExUnit と firmware build は未実施。
実機の switch driver、event 番号、複数 switch source の競合、消失時の状態保持、別 fd による ioctl とイベントの順序は未検証。既存の key/touch パスは変更しない。GPIO/DTB は変更しない。

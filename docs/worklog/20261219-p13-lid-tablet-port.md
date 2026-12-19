# P13 蓋・タブレットモード移植

## 根拠と実装

参照: kurokouji/hello_kiosk_brain の feature/lid-tablet-mode snapshot、`priv/dtb/README.md` および 20261122 作業報告書。GPIO0_6 は ACTIVE_HIGH の SW_LID、GPIO0_7 は ACTIVE_LOW の SW_TABLET_MODE。後者は閉蓋時にも 1 になる。既存のピン設定を維持し、50 ms の debounce を使用する。

実験用 boot bundle の kernel に CONFIG_KEYBOARD_GPIO=y を追加し、生成した HOST DTB に gpio-keys を追加してから NCM DTB を派生させる。GPIO controller の phandle は alias から取得する。既存の PWM パッチと固定配布 asset は維持する。キーボード・タッチは sysfs の名前で検索し、再接続時にも再検索する。既存の EV_SW 同期・状態機械を再利用する。

## 実機確認手順

```sh
just app-format
just app-check
just check-license
just boot-build "$PWD/o/pwsh6-p13-lid"
BRAIN_BOOT_DIR="$PWD/o/pwsh6-p13-lid" just firmware
```

予備 SD に新しい firmware を complete burn する。既存 SD は保存する。通常の upload は共有 kernel/DTB を更新しない。fresh burn は HOST が既定なので、同じ firmware の usb_ncm task で NCM に変更する（[USB 手順](../usb-mode.md)）。

起動後に IEx で `File.read!("/proc/bus/input/devices")` と `HelloKioskBrain.Kiosk.display_status()` を確認する。brain-lid の EV_SW と、開蓋・閉蓋・折り返しの状態を確認する。閉蓋時は消灯し、キー・タッチ・電源短押しで復帰しないこと、開蓋で保存輝度に戻ること、折り返し時はキーを無視してタッチが使えることを確認する。各姿勢で起動し、初期状態も確認する。通常の無操作減光・消灯・復帰、初回入力の消費、USB/SSH 維持、繰り返し動作も回帰確認する。

## 検証範囲

移植元の測定結果を根拠とした変更。移植先での kernel ビルド、DTB 生成、Elixir テスト、実機試験は未実施。消費電力、電池駆動、長時間耐久性は未測定。STR は対象外。

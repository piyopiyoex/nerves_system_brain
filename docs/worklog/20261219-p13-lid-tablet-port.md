# P13 蓋・タブレットモード移植

## 根拠と実装

参照: kurokouji/hello_kiosk_brain の feature/lid-tablet-mode snapshot、`priv/dtb/README.md` および 20261122 作業報告書。GPIO0_6 は ACTIVE_HIGH の SW_LID、GPIO0_7 は ACTIVE_LOW の SW_TABLET_MODE。後者は閉蓋時にも 1 になる。既存のピン設定を維持し、50 ms の debounce を使用する。

実験用 boot bundle の kernel に CONFIG_KEYBOARD_GPIO=y を追加し、生成した HOST DTB に gpio-keys を追加してから NCM DTB を派生させる。GPIO controller の phandle は alias から取得する。既存の PWM パッチと固定配布 asset は維持する。キーボード・タッチは sysfs の名前で検索し、再接続時にも再検索する。既存の EV_SW 同期・状態機械を再利用する。

## 検証範囲

移植元の測定結果を根拠とした。移植時点ではホスト試験、kernel ビルド、DTB 生成、実機試験は未実施。[回帰試験](20261219-p13-validation-plan.md)と[後続の実機記録](20261221-lid-tablet-mode.md)を参照。

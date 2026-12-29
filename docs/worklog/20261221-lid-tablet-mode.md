# 2026-12-21: PW-SH6 蓋・タブレット入力

## 対象

- 移植先 `nerves_system_brain` の `feature/pwsh6-lid-tablet-mode`
- 移植先の既存 `origin/feat/p13` (`d6c0fdb`) に同じ領域の過去実装がある。蓋・タブレット以外の standby / backlight 変更はこの小さな PR に混ぜず、DTB の生成方法と入力状態取得を参考にする。
- 移植元 `hello_kiosk_brain` の `origin/feature/lid-tablet-mode`、`9ebaac7`
- 対象機種 PW-SH6。ユーザー共有情報では firmware UUID `c4886733-0f26-5aac-d3e9-c1bfe6ba5b43`、slot A が Valid、USB NCM の `172.31.85.213` に SSH 接続中。

## 実装

- `Input` が `/proc/bus/input/devices` の名前からタッチ、キーボード、`brain-lid` の event device を見つける。追加デバイスで event 番号が動いても既存入力を開ける。
- evdev を開いた直後に native helper で `EVIOCGSW` を読み、起動時の蓋・タブレット状態を反映する。状態を取得できるまでキー押下を抑止し、センサーのない旧 DTB は従来どおり操作できる。
- `brain-lid` の `SW_LID` と `SW_TABLET_MODE` を姿勢 `:open`、`:closed`、`:tablet` にまとめ、`Input.posture/0` と購読者への状態通知を提供する。
- 蓋が閉じているかタブレット形状の間はキー押下と repeat を捨て、キー release は通知する。蓋センサーのない旧 DTB は従来どおりキーを受け付ける。
- 実験用 boot build が GPIO0_6 / GPIO0_7 を `gpio-keys` として生成済み HOST DTB に追加し、そこから NCM DTB を作る。GPIO controller phandle は DT alias から解決する。再現可能な kernel build は `CONFIG_KEYBOARD_GPIO=y` を要求する。
- pinned Linux source archive を checksum 検証して user cache に保存する。既存 checkout を使う場合は `BRAIN_KERNEL_GIT_DIR`、既存 archive を使う場合は `BRAIN_KERNEL_ARCHIVE` を指定できる。

## 確認状況

- pinned Linux commit `a9f534c7f53e7ee6bb2cb3581fd471cc964f1601` を Git fetch し、`BRAIN_KERNEL_GIT_DIR` 経由の kernel build が成功した。`CONFIG_KEYBOARD_GPIO=y` は script で確認した。
- 実験用 boot bundle `o/pwsh6-lid-tablet-mode-boot` を生成し、4ファイルの SHA-256 を照合した。HOST/NCM 両 DTB の node、GPIO、switch code、debounce を script で検証し、NCM の USB0 mode が peripheral であることを確認した。
- ARM 向け `input_switches` helper と LovyanGFX NIF を確認し、`BRAIN_BOOT_DIR` を指定した `just kiosk-firmware` が成功した。NIF は ARM EABI5、firmware は `hello_kiosk_brain.fw` 53 MiB。
- host test はローカルでは実行していない。PR CI の `hello-kiosk-host` と `system-build` を含む全 job が成功。
- 2026-12-21 JST に NCM SSH/IEx から読み取り確認。firmware UUID `c4886733-0f26-5aac-d3e9-c1bfe6ba5b43`、active slot A / Valid、root は `/dev/mmcblk1p2`。入力は `brain-kbd-gpio` event0 と `mxs-lradc-ts` event1 のみで、`brain-lid` / EV_SW はない。
- 元の稼働 SD では p1 の boot assets が A/B rollback の対象外だったため、candidate boot bundle は予備 SD で確認した。
- 予備 SD に `examples/hello_kiosk/_build/brain_dev/nerves/images/hello_kiosk_brain.fw` を `just burn-sd /dev/sda ...` で書き込み、ユーザー側で `Success!` と `PW-SH6 MBR verified` を確認した。
- 予備 SD で起動後、NCM SSH/IEx から読み取り確認。firmware UUID `86bdf2a7-8960-5ee1-8db9-27d694b6e7f5`、active slot A / Valid。`brain-lid` が event2、`EV=21` / `SW=3` として見え、`HelloKioskBrain.Input.posture()` は `:open` を返した。
- 実機で tablet switch (EV_SW code 1) の 0→1 を確認し、姿勢が `:tablet` へ変化した。tablet 中も event0 にキーイベントは届くが、Kiosk は反応せず、物理キー抑止を確認した。
- 蓋閉じでは lid / tablet の両 switch が 1、姿勢が `:closed` になった。開くと tablet 0、lid 0 の順に戻り、姿勢も `:open` へ復帰した。
- ユーザーが通常姿勢で物理キーの動作を再確認した。Kiosk 側の `last_key` 更新も確認した。閉蓋中は物理キーを直接試していないが、`:closed` も `:tablet` と同じ抑止分岐を通る。

## 未確認事項

- host test はローカルでは実行していない。CI の `hello-kiosk-host` / `system-build` は成功している。

上記以外の実機確認結果を PR #67 に反映済み。

## 2026-12-26: PW-SH6 の後続確認

PR #98 の firmware を使った物理操作について、ユーザーから次の報告があった。

- ナビゲーションキーは問題なく動作する。
- 電源キーを押すとバックライトが切り替わる。
- 蓋を閉じるとバックライトが消え、開くと戻る。
- タブレット姿勢では電源キー短押しでstandbyに入らず、約2秒長押しでも電源オフ確認は出ない。通常姿勢では短押しstandby後の再押下wakeと、長押し確認画面からcancelして復帰する動作を確認した。
- touch/key タブで画面四隅をタップし、期待位置に印が表示された。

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
- host test はローカルでは実行していない。PR CI の `hello-kiosk-host` は成功。
- 2026-12-21 JST に NCM SSH/IEx から読み取り確認。firmware UUID `c4886733-0f26-5aac-d3e9-c1bfe6ba5b43`、active slot A / Valid、root は `/dev/mmcblk1p2`。入力は `brain-kbd-gpio` event0 と `mxs-lradc-ts` event1 のみで、`brain-lid` / EV_SW はない。
- 元の稼働 SD では p1 の boot assets が A/B rollback の対象外だったため、candidate boot bundle は予備 SD で確認した。
- 予備 SD に `examples/hello_kiosk/_build/brain_dev/nerves/images/hello_kiosk_brain.fw` を `just burn-sd /dev/sda ...` で書き込み、ユーザー側で `Success!` と `PW-SH6 MBR verified` を確認した。
- 予備 SD で起動後、NCM SSH/IEx から読み取り確認。firmware UUID `86bdf2a7-8960-5ee1-8db9-27d694b6e7f5`、active slot A / Valid。`brain-lid` が event2、`EV=21` / `SW=3` として見え、`HelloKioskBrain.Input.posture()` は `:open` を返した。
- `Input.subscribe/1` で姿勢通知を 90 秒待ったが、操作による状態変化はなく timeout した。tablet / closed の遷移、キー抑止、開蓋後の復帰は未確認。

## 残り

1. PW-SH6 をタブレット姿勢と蓋閉じ姿勢にし、switch 通知、キー抑止、開蓋後の復帰を確認する。
2. 可能であれば host test をローカルでも実行し、既存入力と Kiosk 操作への回帰がないことを確認する。

残りの姿勢遷移とキー抑止を確認したら、この記録と PR #67 を更新する。

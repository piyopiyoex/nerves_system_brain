# PW-SH6 STR module

`strres.ko` は suspend-to-RAM 後に SHARP bootloader から復帰した PW-SH6 の
Linux を復元する。機種と kernel version に依存するため、repository が固定する
Linux revision と同じ compiler を使う `tools/build_boot_assets.sh` 経由でのみ構築する。

module の既定値は `dry_run=1`。Kiosk は `/root/str_enabled` がある場合に限って
`dry_run=0` でロードする。Kiosk が STR に入る前に LRADC を読み、外部 5V が無いと
確認した場合だけ suspend する。電源状態を読めない場合は浅い standby を維持する。

別 kernel の機体へこの module をコピーしない。A/B firmware upload は共有 kernel と
DTB を更新しないため、SD card に対応する実験用 boot bundle が必要になる。host build
だけでは実機の suspend/resume は確認できない。

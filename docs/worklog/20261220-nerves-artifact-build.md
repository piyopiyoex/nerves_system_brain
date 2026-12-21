# 2026-12-20 Nerves 2 の System ビルドと PW-SH6 の SD 起動

対象は [Issue #64](https://github.com/piyopiyoex/nerves_system_brain/issues/64)。PW-SH6 は、新規に書き込んだ予備 SD で Reset すると純正 Brain が起動する一方、既知の正常 SD では Nerves が起動した。

## Nerves 2 の System artifact

| 項目 | 使用した構成 |
| --- | --- |
| Nerves | 2.0.0-pre.14 |
| `nerves_system_br` | 1.34.3 |
| Buildroot | 2026.05.2 |
| toolchain | Bootlin ARMv5 EABI glibc、GCC 14.3.0 |

`mix deps.get` と `mix nerves.artifact.build nerves_system_brain --full` で System artifact を生成できた。当初の archive には `images/fwup.conf` と Brain の起動ファイルがなかったため、`post-build.sh` で `images/brain-boot/` とともに収録するようにした。更新後のファイルを追加した既存 artifact とローカル toolchain で `mix firmware` が通った。更新後のソースからのクリーンな System artifact ビルドと、独立 toolchain artifact の生成は未確認。通常のビルド手順は[ローカル System 開発](../local-build.md)を参照。

## p4 の終了 CHS の比較

| 同じ PW-SH6 での Reset 試験 | 結果 |
| --- | --- |
| `fwup complete` で新規書き込みし、読み戻しを検証した予備 SD | 純正 Brain |
| 同じ予備 SD に正常カードの起動ファイル、環境領域、p2/p3 を複製し、p4 を空の ext4 に初期化 | 純正 Brain |
| 上の予備 SD で、MBR の p4 終了 CHS の 3 バイトだけを `00 00 00` から `23 fc 7f` に変更し、読み戻しを検証 | Nerves 起動。USB NCM の SSH で `hello_kiosk_brain 0.1.0`、`Valid (A)`、firmware UUID `950fb7e5-914c-52bb-cd5b-e305529f0e9e` を確認 |

変更前の実カードを読み戻し、セクタ 1 から p3 の末尾までが正常 SD と一致することを確認した。両カードの MBR の差は、p4 の終了 CHS とカード容量に応じた p4 の長さだけだった。試験で変更したのは MBR のオフセット 499〜501（0 始まり）。p4 の LBA 開始位置と長さは予備 SD の値を維持した。

p3 に空の ext4 を入れる試験、p4 を事前に初期化する試験でも純正 Brain が起動した。空の ext4 を p3 に収録する変更は取り下げた。`f18078c` の `ro` selector は正常 SD の `uEnv.txt` と一致し、同じ症状は[このコミットより前の記録](20261130-feature-port.md#予備-sd-の初回起動)にもある。

## 書き込み手順と検証範囲

`just burn` は Linux ホストで `fwup complete --verify-writes` を実行してから、Brain の MBR と各パーティションの LBA を確認し、p4 の終了 CHS を補正して読み戻す。使い方は[初回セットアップガイド](../getting-started.md#3-firmware-を-microsd-に書き込む)を参照。別の firmware を書く場合は `just burn-sd` を使う。

- ホスト試験では、既存 System artifact と Nerves 2.0.0-pre.14 で作った新しい firmware（UUID `78823c86-7284-5149-0e47-146790b4b5c9`）を予備 SD と同容量のイメージに書き込んだ。fwup の検証が通り、補正後の MBR は CHS の 3 バイトだけが異なり、p3 は未フォーマットのままだった。`tools/check_fwup.sh` は fwup 1.16.0 と 1.17.2 で通過した。
- 同じ firmware を `just burn-sd` で別の予備 SD に書き込んだ。`fwup` の書き込み検証と `PW-SH6 MBR verified` を確認した。ホストでは p2 が ext4、p3 と p4 が未フォーマットだった。このカードを PW-SH6 に挿して Reset すると Nerves が起動した。正常 SD の内容を複製せず、firmware の新規書き込みから起動までを確認できた。
- 書き込み処理を Bash に整理した後も、上記 firmware の一時イメージへの書き込み、MBR の補正と読み戻し、slot A のファイルシステムをホスト上で確認した。
- `just burn` で firmware を作成し、正常 SD の内容を複製していない新しい予備 SD に書き込んだ。`fwup` の書き込み検証と `PW-SH6 MBR verified` を確認し、ホストから p1 が FAT32、p2 が ext4、p3 と p4 が未フォーマットであることを確認した。PW-SH6 に挿して Reset すると Nerves が起動し、NCM mode への切替後の再起動でも SSH 接続できた。`Firmware: Valid (A)`、`hello_kiosk_brain 0.1.0 - slot-mind`、firmware UUID `c4886733-0f26-5aac-d3e9-c1bfe6ba5b43` を確認した。

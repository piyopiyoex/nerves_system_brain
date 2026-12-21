# P18 動画再生の移植

2026-12-22 時点の移植と確認状況。実験元は
`/home/mnishiguchi/Projects/kurokouji/hello_kiosk_brain` の
`origin/feature/lid-tablet-mode` (`9ebaac7`)。

## 対象

- `BRAIN_DEMO_VIDEO=1` を指定した firmware で「デモ」に動画を追加する。通常 firmware では helper を含めず、デモも表示しない。
- `examples/hello_kiosk/scripts/make_mp4.sh` で作った 480×320 の MP4 (MPEG-4 Part 2、音声は MP3) と、`make_video.sh` で作った MJPEG/WAV を `/root/video/` から再生する。
- 動画は firmware に同梱しない。大容量素材と利用条件を各ユーザーが管理できるようにし、再生停止時は helper Port と音声 Port を閉じる。
- MP4 の decode は FFmpeg 6.1.3、色変換・拡大は i.MX28 PXP を使う。MJPEG は既存の LovyanGFX dependency が持つ TJpgDec を使う。FFmpeg の取得 checksum と設定、TJpgDec の帰属は [root NOTICE](../../NOTICE) に記録した。

## 実装上の制約

- MP4 は 480×320、1〜30 fps に固定し、生成スクリプトも同じ条件にする。実験元と同じく PXP レジスターを `/dev/mem` で操作し、framebuffer の DRM modeset は行わない。
- FFmpeg の静的 target binary は firmware build 時に pinned 6.1.3 source archive から生成する。通常の host test は FFmpeg source を取得しない。
- MP4 に音声がある場合は helper が WAV FIFO を作り、既存の `Audio` 経由で再生する。外部 WAV がある場合は外部 WAV を優先する。
- 動画ファイル自体は移植・検証用にリポジトリへ加えない。試験素材を実機へ送る場合は権利と容量を確認し、実機の `/root/video/` だけに置く。

## 確認状況

- [x] `mise exec -- just app-format`、`mise exec -- just app-check` (87 件: doctest 1 件・test 86 件)、`mise exec -- just check-license`、script の `bash -n`、`git diff --check`。
- [x] `BRAIN_DEMO_VIDEO=1` の ARMv5 helper build と firmware build。FFmpeg は 6.1.3 static executable (2,868,912 bytes)、firmware は 35,777,833 bytes。
- [x] 通常 firmware build (34,420,149 bytes) の app `priv/bin` に `pxplay` / `vplay` / `ffmpeg` が無いことを確認。通常設定では動画カードも無効。
- [x] `BRAIN_DEMO_VIDEO=1` firmware を NCM 経由で PW-SH6 (serial `d459321de09c20f2`) に OTA。UUID `bc4a5343-7b88-54e9-7b5b-910cd3e7f477`、slot B、Valid、38 applications started、Kiosk 起動を確認。firmware upload は 1 分 02 秒。
- [x] 試験用の合成動画を `/root/video/` に置き、Kiosk のデモ選択・再生経路で MP4 と MJPEG/WAV を実行。MP4 は 180/180 frames、15.1 fps、drop 0、PXP `axi_err=0 timeout=0 kick_err=0`、音声 helper `audio=1`。MJPEG は 144 frames 中 142 shown / 2 dropped、11.8 fps、平均 decode 62 ms。
- [x] MP4 の途中停止と自然終了、MJPEG/WAV の自然終了後に Kiosk がデモ選択へ戻ることを確認。MJPEG/WAV 中に既存 `Audio` Port が動作し、完了後は停止した。PW-SH6 は `BrainBU26154` を再生カードとして列挙。
- [x] IEx から `{:display_switch, {:lid, :closed}}` を送り、MP4 再生中に standby へ移ると video Port と Audio Port が閉じることを確認。Kiosk は `:demo_menu` へ戻り、`pxplay` / `ffmpeg` / `vplay` / `tinyplay` process は残らず、lid open event 後は standby から復帰した。

## 検証範囲

- 蓋イベントは IEx から Kiosk に送った。実機の蓋スイッチと PSWITCH を再生中に操作する試験は未実施。
- 再生統計は PW-SH6 上の helper が記録した framebuffer/PXP 経路の値。画面を撮影して目視確認した記録はない。Audio Port と出力カードの起動は確認したが、音質・聴感は評価していない。
- 試験動画は host FFmpeg で生成した testsrc2 と 660 Hz tone。媒体は repository に追加していない。端末 clock は unsynchronized で 2020-07-25 を示していたため、`play.log` の時刻は実日時として扱わない。
- `video_demo` は runtime config から参照する。これにより、同一 build tree で通常 firmware と `BRAIN_DEMO_VIDEO=1` firmware を切り替えた際の Mix compile-time/runtime config 不一致を避ける。

#!/bin/bash
# MPEG-4 動画の素材を作る(提案書 docs/20261201_MPEG-4動画再生_提案書.md)。
#   usage: scripts/make_mp4.sh <入力の動画> <出力名(例 out/bbb)> [fps=15] [映像のビットレート=250k] [音のビットレート=128k]
# 出力: <名>.mp4(映像 MPEG-4 Part 2・B フレームなし、音 MP3 44.1 kHz・ステレオ。入力に音が無ければ映像だけ)、
#       <名>.txt(1 行目に題名、残りにクレジットを手で書く。fps= の行はこのスクリプトが入れる)
# 音を MP3 にするのは、本体の CPU に浮動小数点の演算回路が無く、ffmpeg の MP3 デコーダーが整数演算で軽いため
# (AAC の標準デコーダーは浮動小数点)。UAC の USB オーディオは 2 ch 固定なのでステレオにする。
# 本体の /root/video/ に置く。Wi-Fi で送るときは 8 MB ずつに分けて sftp -l 3000。
# .txt の題名・クレジットは画面のフォント(LovyanGFX の IPA ゴシック)で描くので、あまり使わない漢字(例: 梱)は豆腐になる。
# 本体では pxplay が ffmpeg にデコードさせ、PXP(ハードウェア)で 1.5 倍(480×320 → 720×480)に拡大・色変換して描く。
# 音は 2 つ目の ffmpeg が WAV にして名前付きパイプへ流し、Audio が鳴らす。
# 寸法は 480×320(PXP の実機検証済み設定)に固定する。
set -euo pipefail
in=$1; out=$2; fps=${3:-15}; br=${4:-250k}; abr=${5:-128k}
if ! [[ "$fps" =~ ^[1-9][0-9]?$ ]] || (( fps > 30 )); then
  echo "fps must be an integer between 1 and 30" >&2
  exit 2
fi
w=480; h=320
mkdir -p "$(dirname "$out")"
audio=(-c:a libmp3lame -b:a "$abr" -ar 44100 -ac 2)
if ! ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 "$in" | grep -q .; then audio=(-an); fi
ffmpeg -v error -y -i "$in" \
  -vf "fps=$fps,scale=$w:$h:force_original_aspect_ratio=decrease,pad=$w:$h:(ow-iw)/2:(oh-ih)/2,format=yuv420p" \
  -c:v mpeg4 -b:v "$br" -maxrate "$br" -bufsize "$br" -bf 0 -g $((fps * 2)) "${audio[@]}" -movflags +faststart "$out.mp4"
[ -f "$out.txt" ] || printf '%s\nfps=%s\nsize=%sx%s\n' "$(basename "$out")" "$fps" "$w" "$h" > "$out.txt"
ls -l "$out".*

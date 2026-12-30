#!/bin/bash
# 動画デモ用の素材を作る(提案書 docs/20261123_動画再生_提案書.md)。
#   usage: scripts/make_video.sh <入力の動画> <出力名(例 out/bbb)> [fps=12] [幅=428] [高さ=240]
# 出力: <名>.mjpeg(JPEG を連結)、<名>.idx(各コマの先頭位置 uint32 LE、コマ数 + 1 個)、<名>.wav(44.1 kHz・ステレオ)、
#       <名>.txt(1 行目に題名、残りにクレジットを手で書く。fps= の行はこのスクリプトが入れる)
# 本体の /root/video/ に置く。Wi-Fi で送るときは 8 MB ずつに分けて sftp -l 3000(全速で送ると .61 で USB ハブが落ちた)。
# 注意: 母艦の ffmpeg が H.264 を読めない場合は、読める ffmpeg で先に変換する。
set -euo pipefail
in=$1; out=$2; fps=${3:-12}; w=${4:-428}; h=${5:-240}
mkdir -p "$(dirname "$out")"
ffmpeg -v error -y -i "$in" -an -vf "fps=$fps,scale=$w:$h:force_original_aspect_ratio=decrease,pad=$w:$h:(ow-iw)/2:(oh-ih)/2" -q:v 5 -f mjpeg "$out.mjpeg"
if ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 "$in" | grep -q .; then
  ffmpeg -v error -y -i "$in" -vn -ac 2 -ar 44100 -c:a pcm_s16le "$out.wav"
fi
python3 -I - "$out.mjpeg" "$out.idx" <<'PY'
import struct, sys
d = open(sys.argv[1], 'rb').read()
offs, i = [], 0
while (j := d.find(b'\xff\xd8\xff', i)) >= 0:   # JPEG の先頭(SOI)。符号化データ中には現れない
    offs.append(j); i = j + 3
offs.append(len(d))
open(sys.argv[2], 'wb').write(struct.pack('<%dI' % len(offs), *offs))
print('frames', len(offs) - 1, 'avg bytes', len(d) // max(1, len(offs) - 1))
PY
[ -f "$out.txt" ] || printf '%s\nfps=%s\n' "$(basename "$out")" "$fps" > "$out.txt"
ls -l "$out".*

#!/usr/bin/env bash
# 外部素材を使わずに、色・動き・コマ落ちを確認する無音動画を作る。
set -euo pipefail
out=${1:-tmp/video}
scripts=$(dirname "$0")
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/source.mkv"; rmdir "$tmp"' EXIT

make_clip() {
  local name=$1 width=$2 height=$3 rate=$4 title=$5
  local base="$out/$name" filters="" x=0 step=$(( (width-36)/7 ))
  if compgen -G "$base.*" >/dev/null; then
    echo "同名のファイルがあります: $base" >&2
    exit 1
  fi
  for color in f5f7fa ffc857 43dbde 54cf87 cf75fa ff5668 508aff; do
    filters+="drawbox=x=$((18+x*step)):y=62:w=$((step-2)):h=$((height-160)):color=0x$color:t=fill,"
    x=$((x+1))
  done
  ffmpeg -v error -y -f lavfi -i "color=c=0x101b30:s=${width}x${height}:r=$rate:d=12" \
    -vf "${filters}drawtext=text='BRAIN   /   $title':fontsize=21:x=18:y=21:fontcolor=white,
         drawtext=text='$rate FPS':fontsize=17:x=w-tw-18:y=24:fontcolor=0x43dbde,
         drawtext=text='FRAME  %{n}':fontsize=18:x=18:y=h-38:fontcolor=white,
         drawtext=text='12 SEC':fontsize=18:x=w-tw-18:y=h-38:fontcolor=white,
         drawtext=font='DejaVu Sans':text='●':fontsize=28:x=18+(w-tw-36)*abs(1-mod(t\,4)/2):y=h-84:fontcolor=0xffc857" \
    -c:v ffv1 "$tmp/source.mkv"
  if [[ $name == brain-bars ]]; then
    bash "$scripts/make_mp4.sh" "$tmp/source.mkv" "$base" "$rate"
  else
    bash "$scripts/make_video.sh" "$tmp/source.mkv" "$base" "$rate" "$width" "$height"
  fi
  printf '%s\n%s\nfps=%s\nsize=%sx%s\n' "Brain / $title" "CC0 1.0" "$rate" "$width" "$height" > "$base.txt"
}

make_clip brain-bars 480 320 15 MPEG-4
make_clip brain-motion 428 240 12 MJPEG

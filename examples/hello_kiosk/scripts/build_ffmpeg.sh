#!/usr/bin/env bash
set -euo pipefail

version=6.1.3
sha256=bc5f1e4a4d283a6492354684ee1124129c52293bcfc6a9169193539fbece3487
app_dir=${MIX_APP_PATH:?MIX_APP_PATH is required}
sysroot=${NERVES_SDK_SYSROOT:?NERVES_SDK_SYSROOT is required}
cc=${CC:?CC is required}
cross=${CROSSCOMPILE:-}
out=${1:?output path is required}

cache_dir="$app_dir/.cache/ffmpeg-$version"
src_dir="$cache_dir/ffmpeg-$version"
archive="$cache_dir/ffmpeg-$version.tar.xz"
mkdir -p "$cache_dir"

if [[ ! -f "$archive" ]]; then
  curl --fail --location --retry 3 --output "$archive.tmp" \
    "https://ffmpeg.org/releases/ffmpeg-$version.tar.xz"
  mv "$archive.tmp" "$archive"
fi

actual_sha=$(sha256sum "$archive" | awk '{print $1}')
if [[ "$actual_sha" != "$sha256" ]]; then
  echo "FFmpeg $version checksum mismatch: $actual_sha" >&2
  exit 1
fi

if [[ ! -f "$src_dir/configure" ]]; then
  rm -rf "$src_dir"
  tar -xJf "$archive" -C "$cache_dir"
fi

ar=${AR:-${cross:+$cross-ar}}
ranlib=${RANLIB:-${cross:+$cross-ranlib}}
nm=${NM:-${cross:+$cross-nm}}
configure_args=("--cc=$cc" "--arch=arm" "--cpu=arm926ej-s" "--target-os=linux" "--sysroot=$sysroot")
if [[ -n "$cross" ]]; then
  configure_args+=("--cross-prefix=$cross-")
fi
[[ -z "$ar" ]] || configure_args+=("--ar=$ar")
[[ -z "$ranlib" ]] || configure_args+=("--ranlib=$ranlib")
[[ -z "$nm" ]] || configure_args+=("--nm=$nm")

cd "$src_dir"
./configure \
  --enable-cross-compile \
  "${configure_args[@]}" \
  --disable-armv6 \
  --disable-armv6t2 \
  --disable-vfp \
  --disable-neon \
  --disable-vfpv3 \
  --enable-static \
  --disable-shared \
  --extra-cflags="-Os --sysroot=$sysroot" \
  --extra-ldflags="-static -s --sysroot=$sysroot" \
  --pkg-config=false \
  --disable-everything \
  --disable-network \
  --disable-doc \
  --disable-ffplay \
  --disable-ffprobe \
  --disable-xlib \
  --disable-libxcb \
  --disable-sdl2 \
  --disable-vaapi \
  --disable-vdpau \
  --disable-iconv \
  --disable-zlib \
  --disable-bzlib \
  --disable-lzma \
  --disable-alsa \
  --enable-decoder=mpeg4,mp3 \
  --enable-demuxer=mov \
  --enable-parser=mpeg4video,mpegaudio \
  --enable-muxer=rawvideo,wav \
  --enable-encoder=rawvideo,pcm_s16le \
  --enable-filter=scale,format,aresample \
  --enable-protocol=file,pipe \
  --enable-swscale \
  --enable-swresample

make -j"${FFMPEG_BUILD_JOBS:-2}" ffmpeg
install -m 0755 ffmpeg "$out"

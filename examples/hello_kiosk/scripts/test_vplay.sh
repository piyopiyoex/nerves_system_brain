#!/usr/bin/env bash
# 16×16 の赤い JPEG をメモリー上の画面に復号し、RGB565 と中央配置を検査する。
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -f "$tmp"/{fb,red.idx,red.mjpeg,vplay}; rmdir "$tmp"' EXIT
t=deps/lovyangfx_elixir/c_src/vendor/lovyangfx/src/lgfx/utility
cc -Os -Wall -Wextra -I"$t" -DFB_PATH="\"$tmp/fb\"" src/vplay.c "$t/lgfx_tjpgd.c" -o "$tmp/vplay"
python3 -I - "$tmp" <<'PY'
import base64, pathlib, struct, subprocess, sys
root = pathlib.Path(sys.argv[1])
fb = root / "fb"
fb.write_bytes(bytes(854 * 480 * 2))
# ffmpeg -f lavfi -i color=red:s=16x16 -frames:v 1 -f mjpeg -
jpeg = base64.b64decode("/9j/4AAQSkZJRgABAgAAAQABAAD//gAQTGF2YzYxLjE5LjEwMQD/2wBDAAgEBAQEBAUFBQUFBQYGBgYGBgYGBgYGBgYHBwcICAgHBwcGBgcHCAgICAkJCQgICAgJCQoKCgwMCwsODg4RERT/xABMAAEBAAAAAAAAAAAAAAAAAAAABgEBAQAAAAAAAAAAAAAAAAAABgcQAQAAAAAAAAAAAAAAAAAAAAARAQAAAAAAAAAAAAAAAAAAAAD/wAARCAAQABADASIAAhEAAxEA/9oADAMBAAIRAxEAPwCLAFF/f//Z")
clip, index = root / "red.mjpeg", root / "red.idx"
clip.write_bytes(jpeg)
index.write_bytes(struct.pack("<II", 0, len(jpeg)))
with subprocess.Popen([root / "vplay", clip, index, "12"], stdin=subprocess.PIPE) as player:
    assert player.wait(timeout=3) == 0
pixels = struct.unpack("<409920H", fb.read_bytes())
assert all((p & 0xf800) >= 0xf000 and p & 0x7ff < 0x42 if 411 <= i % 854 < 443 and 224 <= i // 854 < 256 else p == 0 for i,p in enumerate(pixels))
PY

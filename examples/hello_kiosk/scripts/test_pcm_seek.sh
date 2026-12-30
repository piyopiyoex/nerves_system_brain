#!/usr/bin/env bash
# 無音の試験。連番の PCM を途中から読み、ヘッダー、先頭サンプル、終了時の後始末を確認する。
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -f "$tmp"/{pxplay,samples.wav,drm}; rmdir "$tmp"' EXIT
if [[ ! -e /usr/include/drm/drm.h ]]; then
  ln -s /usr/include/libdrm "$tmp/drm"
fi
cc -Wall -Wextra -Os -I"$tmp" src/pxplay.c -o "$tmp/pxplay" -lm
python3 -I - "$tmp" <<'PY'
import pathlib, struct, subprocess, sys, wave
root = pathlib.Path(sys.argv[1])
src = root / "samples.wav"
samples = b"".join(struct.pack("<hh", n, -n) for n in range(16000))
with wave.open(str(src), "wb") as f:
    f.setparams((2, 2, 8000, 0, "NONE", "not compressed"))
    f.writeframes(samples)
for ms in [0, 250, 1500, 2500, None]:
    with subprocess.Popen([root / "pxplay", "pcm", src, str(ms or 0)],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
        fifo = pathlib.Path(proc.stdout.readline().decode().split()[1])
        if ms is None:
            proc.stdin.close()
        else:
            with wave.open(str(fifo), "rb") as f:
                expected = samples[ms * 8 * 4:]
                assert f.getnframes() == len(expected) // 4
                assert f.readframes(16000) == expected
        assert proc.wait(timeout=4) == (1 if ms is None else 0)
        assert not fifo.exists()
PY

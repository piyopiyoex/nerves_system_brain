#!/usr/bin/env python3
"""micfft の出力を、合成の音で確かめる(母艦用)。
  python3 scripts/test_micfft.py
見るもの: いちばん強い音の周波数、強さ(dBFS)、その音が入る帯、全体の大きさ、無音のときの値。
強さは、音が FFT の線と線の間に落ちると最大で 1.4 dB 低く出る(ハン窓の性質)ので、1.8 dB まで許す。
"""
import math, os, struct, subprocess, sys

import tempfile

tmp = tempfile.TemporaryDirectory()
BIN = os.path.join(tmp.name, "micfft")
src = os.path.join(os.path.dirname(__file__), "..", "src", "micfft.c")
subprocess.run(["cc", "-Wall", "-Wextra", "-Werror", "-O2", src, "-lm", "-o", BIN], check=True)
RATE, BANDS = 44100, 40
LO, HI = 100.0, 10000.0

def run(samples_l, ch=2):
    if ch == 2:
        raw = b"".join(struct.pack("<hh", s, -12345) for s in samples_l)  # 右は使われないはず
    else:
        raw = b"".join(struct.pack("<h", s) for s in samples_l)
    out = subprocess.run([BIN, str(RATE), str(ch), "15", str(BANDS)], input=raw, capture_output=True, timeout=5, check=True).stdout.decode()
    return [list(map(int, l.split())) for l in out.strip().split("\n") if l]

def tone(freqs, secs=1.0):
    n = int(RATE * secs)
    return [int(sum(a * math.sin(2 * math.pi * f * i / RATE) for f, a in freqs)) for i in range(n)]

def db(v): return (v - 255) * 96.0 / 255
def band_of(f): return int(math.log(f / LO) / math.log(HI / LO) * BANDS)

bad = 0
def check(name, ok, detail):
    global bad
    bad += not ok
    print(("OK  " if ok else "NG  ") + name + "  " + detail)

for f, amp in [(110, 16000), (440, 16000), (1000, 32767), (1000, 3276), (1000, 327), (2500, 8000), (4800, 16000)]:
    rows = run(tone([(f, amp)]))
    r = rows[-1]
    bands, hz, pk, rms = r[:BANDS], r[BANDS], r[BANDS + 1], r[BANDS + 2]
    want_db = 20 * math.log10(amp / 32767)
    top = max(range(BANDS), key=lambda i: bands[i])
    check(f"{f} Hz 振幅 {amp}", abs(hz - f) <= max(2, f * 0.01) and abs(db(pk) - want_db) < 1.8 and abs(top - band_of(f)) <= 1 and abs(db(rms) - want_db) < 1.5 and len(rows) >= 12,
          f"周波数 {hz} 強さ {db(pk):.1f} dB(期待 {want_db:.1f}) 帯 {top}(期待 {band_of(f)}) 大きさ {db(rms):.1f} dB コマ {len(rows)}")

rows = run(tone([(300, 10000), (3000, 5000)]))
b = rows[-1][:BANDS]
order = sorted(range(BANDS), key=lambda i: -b[i])
check("2 つの音(300 Hz と 3 kHz)", abs(order[0] - band_of(300)) <= 1 and any(abs(i - band_of(3000)) <= 1 for i in order[1:5]) and rows[-1][BANDS] in range(295, 306),
      f"強い帯 {order[:5]}(期待 {band_of(300)} と {band_of(3000)}) 周波数 {rows[-1][BANDS]}")

rows = run([0] * RATE)
check("無音", max(rows[-1][:BANDS]) == 0 and rows[-1][BANDS] == 0 and rows[-1][BANDS + 2] == 0, f"{rows[-1][:6]}… 周波数 {rows[-1][BANDS]}")

rows = run([5000] * RATE)
check("一定の値(直流)だけ", max(rows[-1][:BANDS]) < 40 and rows[-1][BANDS] == 0, f"最大 {max(rows[-1][:BANDS])}")

rows = run(tone([(1000, 16000)]), ch=1)
check("モノラルの入力", abs(rows[-1][BANDS] - 1000) <= 10, f"周波数 {rows[-1][BANDS]}")

print("NG", bad)
sys.exit(1 if bad else 0)

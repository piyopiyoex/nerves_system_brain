"""採譜テキスト(mxl2txt.py の書式。和音は A4+E4+C#4 のように + でつなげる)から標準 MIDI ファイルを作る。

使い方: build_midi.py OUT.mid TXT [TXT ...] [--tempo 170] [--program 0]
  rh と lh を別トラック(チャンネル 0/1)に入れる。小節からはみ出す音は標準出力に !! で出す。
  TXT を複数渡すとページ単位で順に連結する(各ファイルの小節番号は 1 から。小節数は `bars = N` か、最大の小節番号)。
  反復は各ファイルの `order = 1-32,17-32,33-46`(演奏順の小節範囲)で展開する。最後に gen_midi_assets.py 用の --pages を出す。
"""
import argparse
import re
from pathlib import Path

import mido

NOTE = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
TPQ = 480


def midi_of(name):
    m = re.fullmatch(r"([A-G])(#|##|b|bb)?(-?\d)", name)
    if not m:
        raise ValueError(f"音名が読めません: {name}")
    return 12 * (int(m.group(3)) + 1) + NOTE[m.group(1)] + {"#": 1, "##": 2, "b": -1, "bb": -2, None: 0}[m.group(2)]


def parse(path):
    meta, notes = {}, []
    for ln, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = re.split(r"(?:^|\s)#", raw, maxsplit=1)[0].strip()
        if not line:
            continue
        if "=" in line and line.split("=", 1)[0].strip() in ("meter", "offset", "tempo", "title", "bars", "order"):
            k, v = (x.strip() for x in line.split("=", 1))
            meta[k] = v
            continue
        f = line.split()
        if len(f) < 5 or f[0] not in ("rh", "lh"):
            raise ValueError(f"{path}:{ln}: 行が読めません: {raw}")
        for nm in f[3].split("+"):  # 和音は A4+E4+C#4 のように + でつなぐ
            notes.append((f[0], int(f[1]), float(f[2]), nm, float(f[4]), ln))
    return meta, notes


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("txt", nargs="+")
    ap.add_argument("--tempo", type=float, default=None, help="4 分音符の BPM(テキストの tempo より優先)")
    ap.add_argument("--program", type=int, default=0)
    a = ap.parse_args()
    meta, notes = {}, []
    offset = 0  # 複数ファイルはページ単位(各ファイルの小節番号は 1 から)。順に連結し、小節番号をずらす
    page_map = []  # 小節番号表示用: (ファイル名の数字, ページ内の開始小節, 小節数)
    for p in a.txt:
        m, n = parse(Path(p))
        count = int(m["bars"]) if "bars" in m else (max(x[1] for x in n) if n else 0)
        # order = 1-32,17-32,33-46 … 反復の展開(演奏する順にページ内の小節範囲を並べる)。無ければ 1〜bars を 1 回
        segs = [tuple(int(v) for v in seg.split("-")) for seg in m["order"].replace(" ", "").split(",")] if "order" in m else [(1, count)]
        tag = re.sub(r"\D", "", Path(p).stem) or Path(p).stem
        first = offset + 1
        for lo, hi in segs:
            notes += [(part, bar - lo + offset + 1, pos, name, dur, ln) for part, bar, pos, name, dur, ln in n if lo <= bar <= hi]
            page_map.append((tag, lo, hi - lo + 1))
            offset += hi - lo + 1
        print(f"{p}: 小節 {first}〜{offset}" + (f"  (order {m['order']})" if "order" in m else ""))
        meta.update({k: v for k, v in m.items() if k not in ("bars", "order")})
    print("--pages " + ",".join(f"{t}:{lo}-{lo + c - 1}" for t, lo, c in page_map))
    num, den = (int(x) for x in meta.get("meter", "3/4").split("/"))
    bpb = num * 4 / den
    tempo = a.tempo or float(meta.get("tempo", 170))
    mid = mido.MidiFile(ticks_per_beat=TPQ)
    tracks = {}
    for i, part in enumerate(("rh", "lh")):
        t = mido.MidiTrack()
        t.append(mido.MetaMessage("track_name", name=part, time=0))
        if i == 0:
            t.append(mido.MetaMessage("set_tempo", tempo=mido.bpm2tempo(tempo), time=0))
            t.append(mido.MetaMessage("time_signature", numerator=num, denominator=den, time=0))
        t.append(mido.Message("program_change", channel=i, program=a.program, time=0))
        tracks[part] = (t, i, [])
    for part, bar, pos, name, dur, ln in notes:
        if pos < 1 or pos > bpb + 1 - 1e-6:
            print(f"!! {part} 小節 {bar} 拍 {pos} 音価 {dur}: 小節からはみ出す(行 {ln})")
        start = int(round(((bar - 1) * bpb + pos - 1) * TPQ))
        end = int(round(((bar - 1) * bpb + pos - 1 + dur) * TPQ))
        ev = tracks[part][2]
        ev.append((start, 1, midi_of(name)))
        ev.append((end, 0, midi_of(name)))
    for part, (t, ch, ev) in tracks.items():
        ev.sort(key=lambda e: (e[0], e[1]))
        now = 0
        for tick, on, n in ev:
            t.append(mido.Message("note_on" if on else "note_off", channel=ch, note=n, velocity=80 if on else 0, time=tick - now))
            now = tick
        t.append(mido.MetaMessage("end_of_track", time=0))
        mid.tracks.append(t)
    mid.save(a.out)
    bars = max(n[1] for n in notes)
    print(f"{a.out}: {len(notes)} 音、{bars} 小節、{bars * bpb * 60 / tempo:.0f} 秒 @ {tempo:g} BPM")


if __name__ == "__main__":
    main()

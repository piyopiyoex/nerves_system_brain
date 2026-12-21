#!/usr/bin/env python3
"""MIDI 再生デモの WAV と音符データをホストで作る。

  song.mid --(SoundFont で演奏)--> <workdir>/<name>.wav         48 kHz ステレオ 16 bit
  song.mid --(音符の抽出)-------> <workdir>/<name>.term        Erlang の項(MidiDemo が読む)

機体の CPU には浮動小数点の演算回路が無く、ソフト音源を実時間で鳴らせないため、母艦で WAV にしておく。
公開用の出力は scripts/build_midi_assets.sh が 22.05 kHz モノラルに変換して assets/midi/ に置く。

依存と公開用の生成手順: scripts/score_tools/waltz_of_flowers/README.md
例:   scripts/build_midi_assets.sh
"""
import argparse
import os
import subprocess
import wave

import mido
import numpy as np
import tinysoundfont

RATE = 48000


def decode_text(s):
    """MIDI のメタ文字列(多くは Shift-JIS を latin-1 として読んだもの)を戻す。"""
    try:
        return s.encode("latin-1").decode("cp932").strip()
    except (UnicodeEncodeError, UnicodeDecodeError):
        return s.strip()


def events(mid):
    """(絶対秒, msg) を時刻順に。mido のテンポ処理を使う。"""
    t = 0.0
    for msg in mid:  # MidiFile の反復は delta を秒で返す
        t += msg.time
        yield t, msg


def render(mid, sf_path, gain_db):
    synth = tinysoundfont.Synth(samplerate=RATE, gain=gain_db)
    sfid = synth.sfload(sf_path)
    for ch in range(16):
        synth.program_select(ch, sfid, 0, 0, is_drums=(ch == 9))
    chunks, now = [], 0
    for t, msg in events(mid):
        target = int(round(t * RATE))
        if target > now:
            chunks.append(np.frombuffer(synth.generate(target - now), dtype=np.float32).copy())
            now = target
        if msg.is_meta:
            continue
        if msg.type == "note_on" and msg.velocity > 0:
            synth.noteon(msg.channel, msg.note, msg.velocity)
        elif msg.type in ("note_off", "note_on"):
            synth.noteoff(msg.channel, msg.note)
        elif msg.type == "program_change":
            synth.program_select(msg.channel, sfid, 128 if msg.channel == 9 else 0, msg.program,
                                 is_drums=(msg.channel == 9))
        elif msg.type == "control_change":
            synth.control_change(msg.channel, msg.control, msg.value)
        elif msg.type == "pitchwheel":
            synth.pitchbend(msg.channel, msg.pitch + 8192)
    chunks.append(np.frombuffer(synth.generate(int(2.5 * RATE)), dtype=np.float32).copy())  # 余韻
    pcm = np.concatenate(chunks).reshape(-1, 2)
    peak = float(np.max(np.abs(pcm))) or 1.0
    pcm = pcm * (0.89 / peak)  # -1 dBFS に正規化
    return (np.clip(pcm, -1, 1) * 32767).astype("<i2")


# 色分けは楽器の系統(パート数が多い曲でも見分けやすいように)。MidiDemo の色の並びと同じ順
FAMILIES = ["フルート", "木管", "金管", "弦", "低弦", "ハープ・鍵盤", "その他"]


def family(program, name):
    name = name.lower()
    if program in (72, 73) or "flute" in name or "piccolo" in name or "melody" in name:
        return 0
    if 64 <= program <= 79:
        return 1
    if 56 <= program <= 63:
        return 2
    if program == 46 or program <= 15 or "harp" in name:
        return 5
    if any(w in name for w in ("bass", "cello", "contra")) or program in (32, 33, 34, 35, 36, 37, 38, 39, 43):
        return 4
    if 40 <= program <= 51:
        return 3
    return 6


def notes(mid):
    """[{開始 ms, 長さ ms, 音の高さ, 系統}](打楽器のチャンネル 10 は除く)と系統名の一覧。"""
    ch_fam = {}
    for track in mid.tracks:
        name = next((decode_text(m.name) for m in track if m.type == "track_name"), "")
        prog = next((m.program for m in track if m.type == "program_change"), 0)
        for m in track:
            if hasattr(m, "channel"):
                ch_fam.setdefault(m.channel, family(prog, name))
                break
    out, open_notes = [], {}
    # 絶対時刻はテンポが全トラックに効くので、マージ済みの列で計算し、トラックは channel で区別する
    for t, msg in events(mid):
        if getattr(msg, "channel", None) == 9:
            continue
        if msg.type == "note_on" and msg.velocity > 0:
            open_notes[(msg.channel, msg.note)] = t
        elif msg.type in ("note_off", "note_on") and (msg.channel, msg.note) in open_notes:
            st = open_notes.pop((msg.channel, msg.note))
            out.append((int(st * 1000), max(30, int((t - st) * 1000)), msg.note, ch_fam.get(msg.channel, 6)))
    out.sort()
    return FAMILIES, out


def erl_str(s):
    """Elixir で読める UTF-8 バイナリ <<"...">>。"""
    return '<<"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"/utf8>>'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("midi")
    ap.add_argument("--name", required=True)
    ap.add_argument("--sf", required=True)
    ap.add_argument("--title")
    ap.add_argument("--composer", default="")
    ap.add_argument("--credit", default="")
    ap.add_argument("--gain", type=float, default=-6.0)
    ap.add_argument("--pages", default="", help="採譜の校正用: 小節番号の表示に使う「ページ:小節数」の並び(例 134:21,135:32)。MIDI の拍子とテンポ(一定)から小節の長さを出す")
    ap.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "..", "assets", "midi"))
    a = ap.parse_args()

    mid = mido.MidiFile(a.midi)
    title = a.title or next((decode_text(m.name) for m in mid.tracks[0] if m.type == "track_name"), a.name)
    os.makedirs(a.out, exist_ok=True)

    pcm = render(mid, a.sf, a.gain)
    wav = os.path.join(a.out, a.name + ".wav")
    with wave.open(wav, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())

    parts, ns = notes(mid)
    lo = min(n[2] for n in ns)
    hi = max(n[2] for n in ns)
    length_ms = int(len(pcm) * 1000 / RATE)
    term = os.path.join(a.out, a.name + ".term")
    with open(term, "w", encoding="utf-8") as f:
        f.write("#{title => %s, composer => %s, credit => %s, length_ms => %d, lo => %d, hi => %d,\n"
                % (erl_str(title), erl_str(a.composer), erl_str(a.credit), length_ms, lo, hi))
        f.write("  parts => [%s],\n" % ", ".join(erl_str(p) for p in parts))
        if a.pages:
            num = next((m.numerator for t in mid.tracks for m in t if m.type == "time_signature"), 4)
            den = next((m.denominator for t in mid.tracks for m in t if m.type == "time_signature"), 4)
            tempo = next((m.tempo for t in mid.tracks for m in t if m.type == "set_tempo"), 500000)
            bar_us = int(round(tempo * num * 4 / den))  # 1 小節のマイクロ秒(4 分音符 = tempo us)
            # 「ページ:小節数」または「ページ:開始-終了」(反復で同じページが複数回出る)。{ページ, 開始小節, 小節数} で書く
            pages = []
            for pp in a.pages.split(","):
                pg, rng = pp.split(":")
                b0, b1 = (int(v) for v in rng.split("-")) if "-" in rng else (1, int(rng))
                pages.append((int(pg), b0, b1 - b0 + 1))
            f.write("  bar_us => %d, pages => [%s],\n" % (bar_us, ", ".join("{%d,%d,%d}" % pg for pg in pages)))
        f.write("  notes => [\n")
        f.write(",\n".join("    {%d,%d,%d,%d}" % n for n in ns))
        f.write("\n  ]}.\n")
    # 機体では file:consult が遅い(1 万音で約 5 秒)ので、読み込みの速い Erlang の外部形式(.etf)も作る
    etf = os.path.join(a.out, a.name + ".etf")
    subprocess.run(["erl", "-noshell", "-eval",
                    '{ok,[T]}=file:consult("%s"), ok=file:write_file("%s", term_to_binary(T, [compressed])), halt().' % (term, etf)],
                   check=True)
    print(f"{wav}: {length_ms / 1000:.1f} s, {os.path.getsize(wav) / 1e6:.1f} MB")
    print(f"{term}: {len(ns)} notes, parts={parts}, range={lo}..{hi}")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Generate the kiosk's complete demo audio pack from local Open JTalk tools."""

import argparse
from array import array
import math
from pathlib import Path
import random
import shutil
import subprocess
import sys
import tempfile
import wave


RATE = 48_000
SCRIPTS = Path(__file__).resolve().parent
HOURS = "れい いち に さん よ ご ろく しち はち く".split()
NUMBERS = "れい いち に さん よん ご ろく なな はち きゅう".split()
MINUTES = "れいふん いっぷん にふん さんぷん よんぷん ごふん ろっぷん ななふん はっぷん きゅうふん".split()
LETTERS = (
    "えー びー しー でぃー いー えふ じー えいち あい じぇー けー える えむ "
    "えぬ おー ぴー きゅー あーる えす てぃー ゆー ぶい だぶりゅー えっくす わい ぜっと"
).split()

# Papageno and Papagena's opening phrases, transcribed from the Royal Edition
# of Il Flauto Magico, printed page 186. See NOTICE.original-demos.
# Entries give measure, quarter-note beat, and MIDI pitch. The intro is abridged
# and the accompaniment and closing cadence are arranged for this demo.
PAPAGENO = [
    (0, 2, 55), (1, 2, 55), (2, 0, 57), (4, 2, 55),
    (5, 0, 59), (5, 2, 62), (6, 0, 52),
    (8, 1, 55), (8, 2, 55), (8, 3, 55),
    (9, 0, 55), (9, 1, 55), (9, 2, 55), (9, 3, 55), (10, 0, 57),
    (12, 1, 55), (12, 1.5, 55), (12, 2, 55), (12, 3, 55), (13, 0, 62),
]
PAPAGENA = [
    (2, 2, 69), (3, 2, 69), (4, 0, 71), (6, 2, 72),
    (7, 0, 69), (7, 2, 74), (8, 0, 67),
    (10, 1, 69), (10, 2, 69), (10, 3, 69),
    (11, 0, 69), (11, 1, 69), (11, 2, 69), (11, 3, 69), (12, 0, 71),
    (13, 1, 74), (13, 1.5, 74), (13, 2, 74), (13, 3, 74), (14, 0, 64),
]


def japanese_number(value, digits):
    tens, ones = divmod(value, 10)
    if not tens:
        return digits[ones]
    prefix = (digits[tens] if tens > 1 else "") + "じゅう"
    return prefix + (digits[ones] if ones else "")


def minute_phrase(value):
    tens, ones = divmod(value, 10)
    if not tens:
        return MINUTES[ones]
    prefix = NUMBERS[tens] if tens > 1 else ""
    return prefix + ("じゅっぷん" if ones == 0 else "じゅう" + MINUTES[ones])


def speech_clips(output, command, dictionary, voice):
    def speak(path, phrase):
        subprocess.run(
            [command, "-x", dictionary, "-m", voice, "-s", str(RATE), "-ow", str(path)],
            input=phrase + "\n", text=True, encoding="utf-8", check=True,
        )
        with wave.open(str(path), "rb") as wav:
            layout = (wav.getnchannels(), wav.getsampwidth(), wav.getframerate())
            if layout != (1, 2, RATE) or not wav.getnframes():
                raise ValueError(f"Unexpected Open JTalk WAV format: {path.name}")

    for letter, name in zip("ABCDEFGHIJKLMNOPQRSTUVWXYZ", LETTERS):
        speak(output / "alpha" / f"{letter}.wav", name)
    for hour in range(24):
        name = japanese_number(hour, HOURS)
        speak(output / "time" / f"h{hour:02}.wav", f"ただいま、{name}じ、")
        speak(output / "time" / f"jihou{hour:02}.wav", f"ただいまより、{name}じをおしらせします。")
    for minute in range(60):
        speak(output / "time" / f"m{minute:02}.wav", minute_phrase(minute) + "です。")


def mix_note(tracks, start, length, pitch, gain, pan=0.0, vocal=False):
    first = round(start * RATE)
    count = round(length * RATE)
    frequency = 440 * 2 ** ((pitch - 69) / 12)
    left, right = tracks
    left_gain = gain * (1 - max(pan, 0))
    right_gain = gain * (1 + min(pan, 0))
    for offset in range(count):
        t = offset / RATE
        attack = min(t / 0.025, 1)
        release = min((length - t) / 0.07, 1)
        phase = math.tau * frequency * t
        if vocal:
            phase += 0.12 * math.sin(math.tau * 5.2 * t)
        overtone = 0.32 if vocal else 0.17
        wave_sample = math.sin(phase) + overtone * math.sin(2 * phase) + 0.1 * math.sin(3 * phase)
        amplitude = wave_sample * attack * release * math.exp(-t * (1.1 if vocal else 4))
        left[first + offset] += amplitude * left_gain
        right[first + offset] += amplitude * right_gain


def blank_tracks(seconds):
    return [array("f", [0]) * round(seconds * RATE) for _ in range(2)]


def write_wave(path, tracks):
    pcm = array("h", (
        round(max(-1.0, min(1.0, sample)) * 32767)
        for frame in zip(*tracks)
        for sample in frame
    ))
    if sys.byteorder != "little":
        pcm.byteswap()
    with wave.open(str(path), "wb") as wav:
        wav.setparams((2, 2, RATE, 0, "NONE", "not compressed"))
        wav.writeframes(pcm.tobytes())


def effects(output):
    for name, time, notes in [
        ("touch", 0.12, [(0.0, 0.09, 74)]),
        ("startup", 0.8, [(0.0, 0.27, 67), (0.15, 0.28, 71), (0.3, 0.42, 74)]),
        ("time/beep_short", 0.15, [(0.0, 0.13, 69)]),
        ("time/chime_long", 2.0, [(0.0, 1.95, 81)]),
    ]:
        tracks = blank_tracks(time)
        for start, duration, pitch in notes:
            mix_note(tracks, start, duration, pitch, 0.20)
        write_wave(output / f"{name}.wav", tracks)

    key_sound(output)
    fireworks(output / "fireworks")


def key_sound(output):
    tracks = blank_tracks(0.09)
    mix_note(tracks, 0.0, 0.07, 81, 0.20)
    write_wave(output / "key.wav", tracks)


def fireworks(output):
    whistle = array("f")
    for sample in range(round(RATE * 0.72)):
        t = sample / RATE
        envelope = min(t / 0.04, 1, (0.72 - t) / 0.17)
        phase = math.tau * (840 * t + 670 * t * t + 0.15 * math.sin(40 * t))
        whistle.append(0.26 * envelope * math.sin(phase))
    write_wave(output / "whistle.wav", (whistle, whistle))

    rng = random.Random(922)
    for number, pitch in enumerate((47, 55, 64), 1):
        mono = array("f")
        rumble = 0.0
        crackle = 0.0
        for sample in range(round(RATE * 1.35)):
            t = sample / RATE
            noise = rng.uniform(-1, 1)
            rumble = 0.94 * rumble + 0.06 * noise
            if t > 0.13 and rng.random() < 0.002:
                crackle = rng.uniform(0.15, 0.65)
            crackle *= 0.96
            thump = math.sin(math.tau * pitch * t * (1 - t / 6))
            signal = (0.48 * thump + 0.9 * rumble) * math.exp(-5 * t)
            signal += noise * crackle * math.exp(-1.8 * t)
            mono.append(signal * min(t / 0.004, 1, (1.35 - t) / 0.08))
        write_wave(output / f"boom{number}.wav", (mono, mono))


def duet(output):
    beat = 0.50
    intro = 8
    last_beat = intro + 15 * 4
    tracks = blank_tracks((last_beat + 4) * beat)
    progression = [(43, 55, 59), (38, 54, 57), (43, 55, 59), (48, 55, 60)]
    for index in range(last_beat):
        bass, center, upper = progression[index // 4 % len(progression)]
        pitch = (bass, upper, center, upper)[index % 4]
        mix_note(tracks, index * beat, 0.38, pitch, 0.13)

    events = []
    for part, notes, pan, eighth_measure in [
        ("male", PAPAGENO, -0.43, 12),
        ("female", PAPAGENA, 0.43, 13),
    ]:
        for measure, offset, pitch in notes:
            start = (intro + measure * 4 + offset) * beat
            eighth_note = measure == eighth_measure and offset in (1, 1.5)
            duration = 0.19 if eighth_note else 0.36
            mix_note(tracks, start, duration, pitch, 0.34, pan, vocal=True)
            events.append((round(start * 1000), round(duration * 1000), part, "pa"))
        start = last_beat * beat
        pitch = 55 if part == "male" else 71
        mix_note(tracks, start, 0.75, pitch, 0.34, pan, vocal=True)
        events.append((round(start * 1000), 750, part, "papagena" if part == "male" else "papageno"))
    for pitch in (43, 55, 62, 67):
        mix_note(tracks, last_beat * beat, 1.8, pitch, 0.10)

    write_wave(output / "duet.wav", tracks)
    entries = ",\n  ".join(
        f'#{{t => {time}, dur => {duration}, part => {part}, vocab => <<"{word}">>}}'
        for time, duration, part, word in sorted(events)
    )
    duration_ms = round(len(tracks[0]) * 1000 / RATE)
    (output / "duet_timeline.term").write_text(
        f"#{{duration_ms => {duration_ms}, source => generated, events => [\n  {entries}\n]}}.\n",
        encoding="utf-8",
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=SCRIPTS.parent / "priv" / "audio")
    parser.add_argument(
        "--key-only", action="store_true", help="Generate only the short Kiosk key sound."
    )
    parser.add_argument("--dictionary", type=Path,
                        default=Path("/var/lib/mecab/dic/open-jtalk/naist-jdic"))
    parser.add_argument("--voice", type=Path, default=Path(
        "/usr/share/hts-voice/nitech-jp-atr503-m001/nitech_jp_atr503_m001.htsvoice"
    ))
    args = parser.parse_args()

    output = args.output.resolve()
    if args.key_only:
        output.mkdir(parents=True, exist_ok=True)
        key_sound(output)
        print(f"Generated the Kiosk key sound in {output / 'key.wav'}")
        return

    command = shutil.which("open_jtalk")
    if not command or not (args.dictionary / "sys.dic").is_file() or not args.voice.is_file():
        parser.error("Install Open JTalk, its NAIST dictionary, and the Nitech voice (see README).")
    keep_existing_key = output.is_dir() and all(
        child.name == "key.wav" for child in output.iterdir()
    )
    if output.exists() and not keep_existing_key:
        parser.error(f"{output} already exists. Use --output or move the existing pack first.")

    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".kiosk-audio-", dir=output.parent) as work:
        pack = Path(work) / "audio"
        for path in ("alpha", "fireworks", "time", "papapa"):
            (pack / path).mkdir(parents=True)
        speech_clips(pack, command, args.dictionary, args.voice)
        effects(pack)
        duet(pack / "papapa")
        shutil.copyfile(SCRIPTS.parent / "NOTICE.original-demos", pack / "NOTICE")
        if keep_existing_key:
            shutil.copytree(pack, output, dirs_exist_ok=True)
        else:
            pack.rename(output)

    print(f"Generated the kiosk demo audio pack in {output}")


if __name__ == "__main__":
    main()

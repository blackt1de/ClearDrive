#!/usr/bin/env python3
"""Makes every ClearDrive interface sound. Python standard library only, no samples.

    python3 Tools/make_sounds.py                rebuild and check the app's sounds
    python3 Tools/make_sounds.py --review DIR   the same, then render all three palettes into DIR
                                                (masters, page audio, whole scans, measurements)
    python3 Tools/make_sounds.py --check        fail if the app's files are not this script's output

To ship another palette change USE, run the first command, and build. Nothing else changes: the
haptics follow `marks`, which are the same in every palette.

    sounds/score.py      what is played and when
    sounds/palettes.py   the three families of voices
    sounds/dsp.py        tones, air, the room, the bus
    sounds/measure.py    numbers in place of ears

Everything is rendered at 48 kHz in floating point. The master is 24 bit; the app gets the same
audio as 16 bit dithered Apple Lossless (made with macOS's own afconvert).
"""

import hashlib
import json
import math
import random
import subprocess
import sys
import tempfile
import wave
from multiprocessing import Pool
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from sounds import measure, score  # noqa: E402
from sounds.dsp import RATE, db  # noqa: E402
from sounds.palettes import PALETTES  # noqa: E402

USE = "A"  # A Glass, B Air, C Deep

OUT = Path(__file__).resolve().parent.parent / "ClearDrive" / "Resources" / "Sounds"
BUDGET = 2_000_000


def file_name(name, take):
    return name if take == 0 else f"{name}-take{take + 1}"


def jobs(key):
    return [(key, name, take) for name, s in score.SOUNDS.items() for take in range(s["takes"])]


def pcm(out, bits, seed):
    """Whole numbers, with triangular dither that stops short of both ends, so those are silence."""
    rng, top, n = random.Random(seed), 2 ** (bits - 1) - 1, len(out[0])
    frames = bytearray()
    for i in range(n):
        for side in out:
            v = side[i] * top
            if bits == 16 and 480 < i < n - 480:
                v += rng.random() - rng.random()
            frames += max(-top - 1, min(top, round(v))).to_bytes(bits // 8, "little", signed=True)
    return bytes(frames)


def write_wav(path, frames, bits):
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(bits // 8)
        w.setframerate(RATE)
        w.writeframes(frames)


def convert(source, target, *options):
    subprocess.run(["/usr/bin/afconvert", *options, str(source), str(target)], check=True)


def rise(out, mark):
    """How much louder it is just after a mark than just before, in dB."""
    e = measure.envelope(out, 0.002)
    at = round(mark / 0.002)
    before = max(e[max(at - 10, 0):at], default=0.0)
    return db(max(e[at:at + 45])) - db(max(before, 1e-5))


def faults(label, out, marks, quality):
    """What would be wrong with shipping this sound."""
    found = []

    def unless(good, text):
        if not good:
            found.append(f"{label}: {text}")

    unless(quality["true_peak"] <= -6.5, "too loud")
    unless(quality["ends"][0] < -40, "clicks at the start")
    unless(quality["ends"][1] < -60, "cut off at the end")
    unless(quality["step"] < 0.25, "a click inside")
    unless(abs(sum(out[0]) / len(out[0])) < 0.0005, "DC offset")
    unless(quality["over16k"] < -80, "aliasing or fizz")
    unless(quality["correlation"] >= 0.5 and quality["mono_loss"] > -1.5, "too wide for one speaker")
    unless(quality["lufs"] - quality["phone250"] < 6, "lost on a phone")
    for mark in marks:
        unless(rise(out, mark) > 1.5, f"nothing starts at {mark} s ({rise(out, mark):.1f} dB)")
    return found


def make(job):
    key, name, take = job
    out, marks = score.render(key, name, take), score.SOUNDS[name]["marks"]
    quality = measure.report(out, marks)
    quality["rise"] = [round(rise(out, m), 1) for m in marks]
    frames = {bits: pcm(out, bits, f"{job}") for bits in (16, 24)}
    return job, out, frames, quality, faults(f"{key} {file_name(name, take)}", out, marks, quality)


def render_all(keys):
    with Pool(4) as pool:
        return list(pool.imap(make, [job for key in keys for job in jobs(key)]))


def manifest(made):
    return {
        "origin": "Generated for ClearDrive. No recordings, samples or third party audio.",
        "source": "ios/ClearDrive/Tools/make_sounds.py",
        "verified_by": "make_sounds.py --check (the audio in each file is this script's output, sample for sample)",
        "verified_at": "2026-12-01",
        "palette": f"{USE} {PALETTES[USE].title}",
        "format": "48 kHz stereo 16 bit Apple Lossless, from a 24 bit master",
        "sounds": [{
            "file": file_name(name, take) + ".caf", "seconds": round(len(out[0]) / RATE, 4),
            "peak_dbfs": round(db(max(abs(int.from_bytes(frames[16][i:i + 2], "little", signed=True))
                                      for i in range(0, len(frames[16]), 2)) / 32768), 1),
            "marks": score.SOUNDS[name]["marks"], "master_sha256": hashlib.sha256(frames[24]).hexdigest(),
        } for (_, name, take), out, frames, _, _ in made],
    }


def install(made):
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as folder:
        for (_, name, take), _, frames, _, _ in made:
            wav = Path(folder) / "a.wav"
            write_wav(wav, frames[16], 16)
            convert(wav, OUT / (file_name(name, take) + ".caf"), "-f", "caff", "-d", "alac")
    (OUT / "fb-sounds.json").write_text(json.dumps(manifest(made), indent=2) + "\n")


def check(made):
    names = {file_name(name, take) + ".caf" for (_, name, take), *_ in made} | {"fb-sounds.json"}
    bad = [p.name for p in OUT.iterdir() if p.name not in names]
    with tempfile.TemporaryDirectory() as folder:
        for (_, name, take), _, frames, _, _ in made:
            path, wav = OUT / (file_name(name, take) + ".caf"), Path(folder) / "a.wav"
            if not path.exists():
                bad.append(path.name)
                continue
            convert(path, wav, "-f", "WAVE", "-d", "LEI16@48000")
            # afconvert's header is one the wave module does not read; the audio is the last chunk.
            if not wav.read_bytes().endswith(frames[16]):
                bad.append(path.name)
    if json.loads((OUT / "fb-sounds.json").read_text()) != manifest(made):
        bad.append("fb-sounds.json")
    return bad


def main(args):
    reviewing = args[:1] == ["--review"]
    made = render_all(PALETTES if reviewing else [USE])
    mine = [m for m in made if m[0][0] == USE]
    wrong = [f for m in made for f in m[4]]
    if args[:1] == ["--check"]:
        bad = check(mine)
        print("differs: " + ", ".join(bad) if bad else "all files match")
        return 1 if bad or wrong else 0
    for fault in wrong:
        print("WRONG " + fault)
    if [f for m in mine for f in m[4]]:
        return 1
    install(mine)
    total = sum(p.stat().st_size for p in OUT.iterdir())
    print(f"{USE} {PALETTES[USE].title}: {len(mine)} files, {total} bytes")
    if total > BUDGET:
        wrong.append("over budget")
    if reviewing:
        from sounds import review
        review.write(Path(args[1]), made, file_name, write_wav, convert)
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

"""What is played, for every palette. One key, one phrase.

The scan climbs D E A D, a chord with no third in it. OK puts the third in. Caution holds the E and
the fourth over it and leaves it there. Stop leaves the chord for two low notes.
"""

import random

from . import dsp
from .palettes import PALETTES

# Pure ratios on D, so notes that sound together do not beat. A is 440.
D = 880 / 3
NOTE = {"D2": D / 4, "A2": D * 3 / 8, "D3": D / 2, "A3": D * 3 / 4, "D4": D, "E4": D * 9 / 8, "F4": D * 6 / 5,
        "F#4": D * 5 / 4, "A4": D * 3 / 2, "D5": D * 2, "E5": D * 9 / 4}

# Seconds. `marks` are what the hand feels; the app's haptics are held to them by a test.
# `loud` is the loudest 400 ms through a phone speaker, in LUFS, the same for all three palettes.
SOUNDS = {
    "fb-opening":         dict(length=1.8, marks=[0.24, 0.30, 0.66], loud=-25.5, takes=1),
    "fb-scan-start":      dict(length=1.9, marks=[0.0], loud=-30.0, takes=2),
    "fb-stage-1":         dict(length=1.7, marks=[0.0], loud=-30.0, takes=2),
    "fb-stage-2":         dict(length=1.7, marks=[0.0], loud=-29.6, takes=2),
    "fb-stage-3":         dict(length=1.7, marks=[0.0], loud=-29.2, takes=2),
    "fb-stage-4":         dict(length=1.8, marks=[0.0], loud=-28.8, takes=2),
    "fb-needle-ok":       dict(length=2.6, marks=[0.0], loud=-26.4, takes=2),
    "fb-needle-caution":  dict(length=2.5, marks=[0.0, 0.16], loud=-25.6, takes=2),
    "fb-needle-stop":     dict(length=2.6, marks=[0.0, 0.28], loud=-24.8, takes=2),
    "fb-scan-failed":     dict(length=1.7, marks=[0.0], loud=-29.0, takes=2),
    "fb-added-to-garage": dict(length=2.2, marks=[0.0, 0.14], loud=-27.0, takes=2),
}

# The low palette climbs A D E A, the same chord from its fifth.
STAGES = {"A": ("D4", "E4", "A4", "D5"), "B": ("D4", "E4", "A4", "D5"), "C": ("A3", "D4", "E4", "A4")}


class Player:
    def __init__(self, palette, name, take):
        self.p, self.rng = palette, random.Random(f"{palette.key} {name} {take}")
        self.out = dsp.bus(SOUNDS[name]["length"])

    def hz(self, note):
        return NOTE[note] * 2 ** (self.rng.uniform(-0.9, 0.9) / 1200)

    def voice(self, at, note, velocity, ring=1.0):
        # Nobody plays the same note twice alike, and no two fingers land together.
        late = 0.0 if at == 0 else self.rng.uniform(0, 0.003)
        self.p.voice(self.out, self.rng, at + late, self.hz(note), velocity * self.rng.uniform(0.95, 1.05), ring)

    def sub(self, at, note, velocity, ring=1.0):
        self.p.sub(self.out, self.rng, at, self.hz(note), velocity, ring)

    def pad(self, at, note, velocity, swell, fall):
        self.p.pad(self.out, self.rng, at, self.hz(note), velocity, swell, fall)

    def air(self, at, rise, fall, velocity):
        self.p.air(self.out, self.rng, at, rise, fall, velocity)

    @property
    def sparse(self):
        return self.p.key == "C"


def opening(x):
    # The marks draw themselves: the chord's overtones come up one by one, nothing is struck.
    x.air(0.0, 0.42, 0.22, 0.8)
    for k, note in enumerate(("D4", "A4") if x.sparse else ("D4", "A4", "D5", "E5")):
        x.pad(0.04 * k, note, 0.15 - 0.03 * k, 0.40 - 0.03 * k, 0.24)
    x.voice(0.24, "A4", 0.40, 0.6)                   # the needle
    x.voice(0.30, "D4", 0.42, 0.6)                   # the light
    x.pad(0.30, "F#4", 0.22, 0.13, 0.30)
    x.pad(0.32, "A4", 0.14, 0.14, 0.30)
    x.sub(0.66, "D3", 1.00, 0.62)                    # the car's weight
    x.voice(0.66, "A3", 0.62, 0.65)
    x.voice(0.662, "D4", 0.34, 0.65)
    if not x.sparse:
        x.voice(0.67, "D5", 0.26, 0.8)


def scan_start(x):
    x.voice(0.0, "A3", 0.20, 0.5)
    x.air(0.0, 0.52, 0.24, 1.0)
    x.pad(0.0, "D4", 0.62, 0.46, 0.24)
    x.pad(0.02, "A3", 0.26, 0.42, 0.26)
    x.pad(0.08, "A4", 0.42, 0.44, 0.22)
    x.pad(0.0, "D3", 0.20, 0.40, 0.26)


def stage(index):
    def play(x):
        note, velocity = STAGES[x.p.key][index], 0.50 + 0.03 * index
        x.voice(0.0, note, velocity, 0.85)
        # The same string an octave under, hardly there, so it has a chest on a phone.
        x.p.sub(x.out, x.rng, 0.004, x.hz(note) / 2, velocity * 0.24, 0.7)
        x.pad(0.01, note, 0.09, 0.16, 0.28)
    return play


def needle_ok(x):
    x.sub(0.0, "D3", 0.80)
    x.voice(0.0, "D4", 0.52)
    x.voice(0.012, "F#4", 0.56)
    x.voice(0.095, "A4", 0.48)
    if not x.sparse:
        x.voice(0.19, "D5", 0.38, 1.1)
    x.pad(0.02, "F#4", 0.22, 0.28, 0.52)
    x.pad(0.04, "A4", 0.17, 0.34, 0.50)
    x.pad(0.0, "A3", 0.20, 0.30, 0.50)


def needle_caution(x):
    x.sub(0.0, "A2", 0.55, 0.8)
    x.voice(0.0, "E4", 0.50, 0.9)
    x.voice(0.16, "A4", 0.58, 1.1)
    x.voice(0.16, "A3", 0.56)
    x.sub(0.16, "A3", 0.40)
    x.pad(0.05, "E4", 0.34, 0.22, 0.75)
    x.pad(0.10, "A4", 0.22, 0.30, 0.75)
    x.pad(0.14, "D5", 0.20, 0.34, 0.70)


def needle_stop(x):
    x.voice(0.0, "A3", 0.62, 0.9)
    x.sub(0.0, "A2", 0.34, 0.7)
    x.voice(0.28, "D3", 0.80, 1.1)
    x.sub(0.28, "D3", 0.84, 1.1)
    x.voice(0.285, "A3", 0.30)
    if not x.sparse:
        x.voice(0.29, "F4", 0.13)
    x.pad(0.30, "D3", 0.46, 0.18, 0.60)
    x.pad(0.30, "A3", 0.22, 0.22, 0.54)


def scan_failed(x):
    # A hand laid on it.
    x.voice(0.0, "E4", 0.40, 0.32)
    x.voice(0.015, "A3", 0.40, 0.36)
    x.sub(0.0, "A2", 0.40, 0.35)
    x.pad(0.0, "E4", 0.16, 0.10, 0.18)


def added(x):
    x.voice(0.0, "A4", 0.42, 0.8)
    x.sub(0.14, "D3", 0.90, 0.9)
    x.voice(0.14, "D4", 0.54)
    x.voice(0.145, "A3", 0.40)
    x.pad(0.16, "D4", 0.22, 0.20, 0.46)
    x.pad(0.16, "A4", 0.14, 0.26, 0.46)
    if not x.sparse:
        x.voice(0.22, "D5", 0.24)


PLAY = {"fb-opening": opening, "fb-scan-start": scan_start, "fb-needle-ok": needle_ok, "fb-needle-caution": needle_caution,
        "fb-needle-stop": needle_stop, "fb-scan-failed": scan_failed, "fb-added-to-garage": added,
        **{f"fb-stage-{k + 1}": stage(k) for k in range(4)}}

CEILING = -7.5  # dB true peak


def render(key, name, take=0):
    """One finished sound, [left, right], before it is rounded to bits."""
    from .measure import loudness, phone
    palette = PALETTES[key]
    x = Player(palette, name, take)
    PLAY[name](x)
    dry = x.out
    dsp.warm(dry, palette.drive)
    r, rng = palette.reverb, random.Random(f"{key} room")
    wet = dsp.bus(SOUNDS[name]["length"])
    dsp.early(dry, wet, r["early"], r["bright"], rng)
    dsp.hall(dry, wet, r["rt"], r["damp"], rng)
    dsp.mix(dry, wet, r["wet"])
    dsp.narrow(dry)
    dsp.glue(dry)
    dsp.close(dry, 0.40)
    gain = 10 ** ((SOUNDS[name]["loud"] - loudness(phone(dry, 250))) / 20)
    for side in dry:
        side[:] = [v * gain for v in side]
    dsp.limit(dry, 10 ** (CEILING / 20))
    return dry

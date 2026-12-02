"""Three families of voices. Every voice takes (bus, rng, time, hertz, velocity 0 to 1, ring)."""

import math

from .dsp import breath, felt, partial


def spread(rng, cents):
    return 2 ** (rng.uniform(-cents, cents) / 1200)


def layer(out, rng, at, hertz, velocity, ring, table, bright, width, drift, pair=1.1):
    """A struck body. Each partial has its own rise, fall and place, and a slower, quieter twin a
    few cents away, so the note thickens and turns as it dies. Softer notes are darker."""
    for index, (ratio, level, decay, attack) in enumerate(table):
        level *= velocity * (0.35 + 0.65 * velocity) ** (bright * math.log2(max(ratio, 1)))
        level *= 10 ** (rng.uniform(-1.2, 1.2) / 20)
        hz = hertz * ratio * spread(rng, drift * (0.6 if index == 0 else 1.2))
        # Low notes ring longer.
        decay *= ring * (293 / hertz) ** 0.25 * rng.uniform(0.92, 1.08)
        attack *= rng.uniform(0.85, 1.2) * (1.25 - 0.35 * velocity)
        place = width * (0.25 if index == 0 else 0.9) * (1 if index % 2 else -1) * rng.uniform(0.6, 1)
        phase = rng.uniform(-0.5, 0.5)
        fall = rng.uniform(1.0, 2.6) * velocity
        partial(out, at, hz, level * 0.72, decay, attack, place, fall, drift * 0.7, phase, rng.uniform(0.2, 0.5))
        twin = hz * 2 ** (pair * rng.uniform(0.8, 1.3) * (1 if index % 2 else -1) / 1200)
        partial(out, at, twin, level * 0.34, decay * 1.7, attack * 1.7, -place * 0.8, 0, drift, phase + 0.6,
                rng.uniform(0.15, 0.4))


class Glass:
    """A felt mallet on thick glass. Warm, close, with a little light on top."""
    key, title = "A", "Glass"
    says = "Felt on thick glass"
    reverb = dict(rt=1.75, damp=3900, wet=-9.0, early=0.16, bright=4200)
    drive = 0.55
    attack_ms = (5, 32)
    body = ((1, 1.0, 0.36, 0.011), (2, 0.62, 0.30, 0.018), (3, 0.34, 0.24, 0.026), (4.01, 0.22, 0.20, 0.024),
            (5.03, 0.12, 0.15, 0.018), (6.31, 0.085, 0.12, 0.011), (9.42, 0.040, 0.075, 0.007), (13.1, 0.014, 0.045, 0.006))

    def voice(self, out, rng, at, hertz, velocity, ring=1.0):
        layer(out, rng, at, hertz, velocity, ring, self.body, 0.42, 0.75, 1.6)
        # The mallet's head, and the bench under the glass.
        felt(out, rng, at, 520 * spread(rng, 60), 0.8, 0.004, 0.013, 0.22 * velocity ** 1.4)
        partial(out, at, 205 * spread(rng, 40), 0.10 * velocity, 0.045, 0.006)

    def sub(self, out, rng, at, hertz, velocity, ring=1.0):
        layer(out, rng, at, hertz, velocity, ring,
              ((1, 0.30, 0.34, 0.016), (2, 0.50, 0.36, 0.022), (3, 0.34, 0.28, 0.028), (4, 0.20, 0.22, 0.032), (5, 0.08, 0.16, 0.03)), 0.4, 0.35, 1.0)

    def pad(self, out, rng, at, hertz, velocity, swell, fall):
        for k, level in ((1, 1.0), (2, 0.42), (3, 0.20), (4, 0.09)):
            for side in (-1, 1):
                partial(out, at, hertz * k * 2 ** (side * 2.2 / 1200) * spread(rng, 1), 0.34 * level * velocity,
                        fall, swell * (0.85 + 0.25 * k), side * 0.75, 0, 2.0, rng.uniform(-0.6, 0.6), rng.uniform(0.2, 0.5))

    def air(self, out, rng, at, rise, fall, velocity):
        breath(out, rng, at, rise, fall, 900, 0.8, 0.10 * velocity)


class Air:
    """A pad that breathes. No strike at all: a fingertip of tone, then the swell behind it."""
    key, title = "B", "Air"
    says = "Soft pads that breathe"
    reverb = dict(rt=2.3, damp=3200, wet=-6.0, early=0.11, bright=3400)
    drive = 0.50
    attack_ms = (18, 70)

    def voice(self, out, rng, at, hertz, velocity, ring=1.0):
        # What the hand lines up with.
        layer(out, rng, at, hertz, 0.62 * velocity, 0.75 * ring,
              ((1, 1.0, 0.34, 0.026), (2, 0.58, 0.28, 0.034), (3, 0.20, 0.22, 0.042), (4, 0.10, 0.16, 0.042)), 0.6, 0.5, 0.7)
        for k in range(1, 9):
            for cents, pan in ((-2.6, -0.8), (0.2, 0.1), (2.8, 0.8)):
                level = (0.50 if pan == 0.1 else 0.19) * velocity / k ** 0.8 * (0.35 + 0.65 * velocity) ** (0.4 * math.log2(k))
                partial(out, at, hertz * k * 2 ** (cents * rng.uniform(0.8, 1.2) / 1200) * spread(rng, 0.4), level,
                        ring * 0.46 / k ** 0.3, 0.055 + 0.026 * k, pan * (0.4 + 0.1 * k), 0, 0.9,
                        rng.uniform(-0.6, 0.6), rng.uniform(0.15, 0.45))
        breath(out, rng, at, 0.07, 0.11 * ring, min(hertz * 2.5, 1300), 0.9, 0.075 * velocity)

    def sub(self, out, rng, at, hertz, velocity, ring=1.0):
        layer(out, rng, at, hertz, velocity, ring,
              ((1, 0.34, 0.40, 0.030), (2, 0.66, 0.40, 0.036), (3, 0.46, 0.32, 0.046), (4, 0.18, 0.26, 0.070), (5, 0.07, 0.18, 0.07)), 0.4, 0.4, 1.0)

    def pad(self, out, rng, at, hertz, velocity, swell, fall):
        for k, level in ((1, 1.0), (2, 0.46), (3, 0.26), (4, 0.14), (5, 0.07), (6, 0.04)):
            for cents, side in ((-3.4, -0.85), (0.4, 0), (3.6, 0.85)):
                partial(out, at, hertz * k * 2 ** (cents / 1200) * spread(rng, 1), (0.17 if side else 0.32) * level * velocity,
                        fall * 1.15, swell * (0.8 + 0.3 * k), side, 0, 1.0, rng.uniform(-0.6, 0.6), rng.uniform(0.15, 0.4))

    def air(self, out, rng, at, rise, fall, velocity):
        breath(out, rng, at, rise, fall, 760, 0.7, 0.17 * velocity)


class Deep:
    """Round and low, like the edge of a heavy turned part. Fewer notes."""
    key, title = "C", "Deep"
    says = "Low, round, turned metal"
    reverb = dict(rt=1.35, damp=2400, wet=-10.5, early=0.17, bright=2600)
    drive = 0.75
    attack_ms = (5, 36)
    body = ((0.5, 0.10, 0.34, 0.024), (1, 0.85, 0.34, 0.013), (2, 0.72, 0.29, 0.019), (3, 0.46, 0.22, 0.025),
            (4.02, 0.24, 0.17, 0.024), (5.41, 0.11, 0.12, 0.014), (8.93, 0.030, 0.07, 0.008))

    def voice(self, out, rng, at, hertz, velocity, ring=1.0):
        layer(out, rng, at, hertz, velocity, ring, self.body, 0.45, 0.55, 1.2, pair=0.8)
        felt(out, rng, at, 290 * spread(rng, 60), 0.8, 0.005, 0.018, 0.26 * velocity ** 1.3)
        partial(out, at, 168 * spread(rng, 40), 0.16 * velocity, 0.05, 0.007)

    def sub(self, out, rng, at, hertz, velocity, ring=1.0):
        layer(out, rng, at, hertz, velocity, ring,
              ((0.5, 0.12, 0.34, 0.026), (1, 0.36, 0.38, 0.020), (2, 0.58, 0.36, 0.024), (3, 0.42, 0.28, 0.030),
               (4, 0.22, 0.20, 0.034), (5, 0.09, 0.15, 0.03)), 0.4, 0.3, 0.9)

    def pad(self, out, rng, at, hertz, velocity, swell, fall):
        for k, level in ((1, 1.0), (2, 0.55), (3, 0.28), (4, 0.10)):
            for side in (-1, 1):
                partial(out, at, hertz * k * 2 ** (side * 1.6 / 1200) * spread(rng, 0.8), 0.30 * level * velocity,
                        fall * 0.9, swell * (0.85 + 0.25 * k), side * 0.6, 0, 1.4, rng.uniform(-0.6, 0.6), rng.uniform(0.2, 0.4))

    def air(self, out, rng, at, rise, fall, velocity):
        breath(out, rng, at, rise, fall, 480, 0.8, 0.09 * velocity)


PALETTES = {p.key: p for p in (Glass(), Air(), Deep())}

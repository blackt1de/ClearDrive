"""Numbers in place of ears."""

import cmath
import math

from .dsp import RATE, TAU, biquad, db, true_peak


def phone(out, hertz):
    """A small speaker: fourth order roll off under `hertz`."""
    return [biquad(biquad(side, "high", hertz, 0.54), "high", hertz, 1.31) for side in out]


def k_weighted(out):
    return [biquad(biquad(side, "shelf", 1500, 0.707, 4.0), "high", 38, 0.5) for side in out]


def momentary(out):
    """BS.1770 loudness over 400 ms, every 50 ms. The file is padded, so short sounds count."""
    sides = k_weighted(out)
    step, n = round(0.05 * RATE), len(out[0])
    power = [sum(v * v for side in sides for v in side[i:i + step]) for i in range(0, n, step)]
    power = [0.0] * 7 + power
    return [-0.691 + 10 * math.log10(max(sum(power[i:i + 8]) / (8 * step), 1e-12)) for i in range(len(power) - 7)]


def loudness(out):
    return max(momentary(out))


def fft(x):
    n = len(x)
    if n == 1:
        return x
    even, odd = fft(x[::2]), fft(x[1::2])
    half = [cmath.exp(-1j * TAU * k / n) * odd[k] for k in range(n // 2)]
    return [e + o for e, o in zip(even, half)] + [e - o for e, o in zip(even, half)]


def spectrum(mono, at, size=4096):
    start = max(min(round(at * RATE), len(mono) - size), 0)
    block = [mono[start + i] * (0.5 - 0.5 * math.cos(TAU * i / size)) for i in range(size)]
    return [abs(v) ** 2 for v in fft(block)[:size // 2]]


def centroid(mono, at):
    s = spectrum(mono, at)
    total = sum(s)
    return sum(k * RATE / 4096 * v for k, v in enumerate(s)) / total if total > 1e-9 else 0.0


BANDS = (60, 125, 250, 500, 1000, 2000, 4000, 8000, 24000)


def bands(mono, at):
    s = spectrum(mono, at)
    total = sum(s) or 1
    return [round(10 * math.log10(max(sum(v for k, v in enumerate(s) if lo <= k * RATE / 4096 < hi) / total, 1e-9)))
            for lo, hi in zip(BANDS, BANDS[1:])]


def envelope(out, window=0.005):
    n = round(window * RATE)
    return [math.sqrt(sum(a * a + b * b for a, b in zip(out[0][i:i + n], out[1][i:i + n])) / n / 2)
            for i in range(0, len(out[0]) - n, n)]


def attack_ms(out, mark=0.0):
    """10 to 90% of the first peak after a mark, on a 2 ms envelope."""
    e = envelope(out, 0.002)[round(mark / 0.002):]
    e = e[:60]
    top = max(e)
    first = next(i for i, v in enumerate(e) if v > 0.1 * top)
    last = next(i for i, v in enumerate(e) if v > 0.9 * top)
    return 2 * (last - first)


def decay_seconds(out, drop):
    """From the loudest moment until everything after it is `drop` dB down."""
    e = envelope(out, 0.02)
    top = max(range(len(e)), key=lambda i: e[i])
    floor = e[top] * 10 ** (-drop / 20)
    last = max(i for i, v in enumerate(e) if v > floor)
    return 0.02 * (last - top + 1)


def tail_smoothness(out):
    """Standard deviation, in dB, of the tail about a straight fall, 0.4 to 1.0 s. Low is dense and even."""
    e = envelope(out, 0.02)
    pts = [(0.02 * i, db(v)) for i, v in enumerate(e) if 0.4 <= 0.02 * i <= 1.0]
    mx, my = sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts)
    slope = sum((a - mx) * (b - my) for a, b in pts) / sum((a - mx) ** 2 for a, _ in pts)
    return math.sqrt(sum((b - my - slope * (a - mx)) ** 2 for a, b in pts) / len(pts))


def correlation(out):
    l, r = out
    return sum(a * b for a, b in zip(l, r)) / math.sqrt(sum(a * a for a in l) * sum(b * b for b in r))


def mono_loss(out):
    both = sum((a + b) ** 2 / 2 for a, b in zip(*out))
    return 10 * math.log10(both / sum(a * a + b * b for a, b in zip(*out)))


def crest(out):
    top = max(max(map(abs, s)) for s in out)
    e = envelope(out, 0.4)
    return db(top) - db(max(e))


def tone(mono, at, hertz, seconds=0.25):
    """Level of one frequency and how far off it the energy really is, in cents."""
    start, n = round(at * RATE), round(seconds * RATE)
    n = min(n, len(mono) - start)

    def probe(f):
        w, z, total = cmath.exp(-1j * TAU * f / RATE), 1 + 0j, 0j
        for i in range(n):
            total += mono[start + i] * z * (0.5 - 0.5 * math.cos(TAU * i / n))
            z *= w
        return abs(total) * 4 / n

    step = hertz * (2 ** (6 / 1200) - 1)
    a, b, c = probe(hertz - step), probe(hertz), probe(hertz + step)
    bend = a - 2 * b + c
    shift = 0.5 * (a - c) / bend if bend < 0 else 0.0
    return db(b), 6 * max(min(shift, 3), -3)


def roughness(partials):
    """Plomp and Levelt, with Sethares' numbers. Partials are (hertz, level). 0 is perfectly smooth."""
    total = 0.0
    for i, (f1, a1) in enumerate(partials):
        for f2, a2 in partials[i + 1:]:
            s = 0.24 / (0.0207 * min(f1, f2) + 18.96)
            d = abs(f2 - f1) * s
            total += min(a1, a2) * (math.exp(-3.51 * d) - math.exp(-5.75 * d))
    return total / sum(a for _, a in partials)


def ends(out):
    """Largest of the first 0.1 ms and the last 2 ms, against the peak, in dB."""
    top = max(max(map(abs, s)) for s in out)
    return (db(max(abs(v) for s in out for v in s[:5]) / top), db(max(abs(v) for s in out for v in s[-96:]) / top))


def step(out):
    """Largest jump between neighbours against the peak: a click anywhere would show."""
    top = max(max(map(abs, s)) for s in out)
    return max(abs(b - a) for s in out for a, b in zip(s, s[1:])) / top


def report(out, marks):
    mono = [(a + b) / 2 for a, b in zip(*out)]
    full, p250, p500 = loudness(out), loudness(phone(out, 250)), loudness(phone(out, 500))
    at = marks[0]
    small = [(a + b) / 2 for a, b in zip(*phone(out, 250))]
    return dict(
        seconds=round(len(mono) / RATE, 2), lufs=round(full, 1), phone250=round(p250, 1), phone500=round(p500, 1),
        true_peak=round(max(db(true_peak(s)) for s in out), 1), crest=round(crest(out), 1),
        attack=[attack_ms(out, m) for m in marks],
        centroid=[round(centroid(mono, at + t)) for t in (0.0, 0.1, 0.3, 0.7)],
        bands=bands(mono, at + 0.05), bands_phone=bands(small, at + 0.05),
        t20=round(decay_seconds(out, 20), 2), t40=round(decay_seconds(out, 40), 2),
        ripple=round(tail_smoothness(out), 1), correlation=round(correlation(out), 2),
        mono_loss=round(mono_loss(out), 1), ends=[round(v) for v in ends(out)], step=round(step(out), 3),
        over16k=round(10 * math.log10(max(sum(spectrum(mono, at + 0.02)[1365:]) / max(sum(spectrum(mono, at + 0.02)), 1e-12), 1e-12))),
    )

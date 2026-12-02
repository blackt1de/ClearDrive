"""Signal building blocks. Standard library only. A bus is [left, right], two lists of floats."""

import cmath
import math

RATE = 48_000
TAU = 2 * math.pi


def bus(seconds):
    n = round(seconds * RATE)
    return [[0.0] * n, [0.0] * n]


def db(value):
    return 20 * math.log10(max(value, 1e-9))


def partial(out, at, hertz, level, decay, attack, pan=0.0, fall=0.0, wander=0.0, phase=0.0, rate=0.3):
    """One damped sine that drifts. `fall`: cents above pitch at the start, gone in about 0.2 s.
    `wander`: cents either side, `rate` times a second. Pan is equal power, -1 to 1. Under 250 Hz, where a phone plays little and
    headphones a lot, it is held back, so the two hear nearly the same balance."""
    level *= min(1.0, (hertz / 250) ** 1.2)
    left, right = out
    start = round(at * RATE)
    n = min(len(left) - start, round((attack + decay * 10) * RATE))
    if n <= 0 or hertz > 12_000:
        return
    angle = (pan + 1) * math.pi / 4
    gl, gr = math.cos(angle) * level, math.sin(angle) * level
    z = cmath.exp(1j * phase)
    shrink = math.exp(-1 / (decay * RATE))
    soft = max(round(attack * RATE), 1)
    for block in range(0, n, 240):
        t = block / RATE
        cents = fall * math.exp(-t / 0.08) + wander * math.sin(TAU * rate * t + phase)
        # A swell does not start to die until it is up.
        w = (1.0 if attack > 0.1 and block < soft else shrink) * cmath.exp(1j * TAU * hertz * 2 ** (cents / 1200) / RATE)
        for i in range(start + block, start + min(block + 240, n)):
            v = z.imag
            z *= w
            if i - start < soft:
                v *= 0.5 - 0.5 * math.cos(math.pi * (i - start) / soft)
            left[i] += gl * v
            right[i] += gr * v


def biquad(x, kind, hertz, q=0.707, gain=0.0):
    w = TAU * hertz / RATE
    c, s = math.cos(w), math.sin(w)
    alpha = s / (2 * q)
    if kind == "low":
        b, a = ((1 - c) / 2, 1 - c, (1 - c) / 2), (1 + alpha, -2 * c, 1 - alpha)
    elif kind == "high":
        b, a = ((1 + c) / 2, -(1 + c), (1 + c) / 2), (1 + alpha, -2 * c, 1 - alpha)
    elif kind == "band":
        b, a = (alpha, 0.0, -alpha), (1 + alpha, -2 * c, 1 - alpha)
    elif kind == "shelf":  # high shelf
        g = 10 ** (gain / 40)
        r = 2 * math.sqrt(g) * alpha
        b = (g * (g + 1 + (g - 1) * c + r), -2 * g * (g - 1 + (g + 1) * c), g * (g + 1 + (g - 1) * c - r))
        a = (g + 1 - (g - 1) * c + r, 2 * (g - 1 - (g + 1) * c), g + 1 - (g - 1) * c - r)
    b0, b1, b2 = (v / a[0] for v in b)
    a1, a2 = a[1] / a[0], a[2] / a[0]
    out, x1, x2, y1, y2 = [], 0.0, 0.0, 0.0, 0.0
    for v in x:
        y = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2, x1, y2, y1 = x1, v, y1, y
        out.append(y)
    return out


def breath(out, rng, at, rise, fall, hertz, q, level):
    """Filtered air that swells and goes: two separate noises, so it is wide, opening as it rises."""
    start = round(at * RATE)
    n = min(len(out[0]) - start, round((rise + fall * 6) * RATE))
    for side in out:
        x = [rng.uniform(-1, 1) for _ in range(n)]
        low = biquad(biquad(x, "band", hertz, q), "low", hertz * 2.2)
        high = biquad(biquad(x, "band", hertz * 2.1, q), "low", hertz * 3)
        for i in range(n):
            t = i / RATE
            e = 0.5 - 0.5 * math.cos(math.pi * t / rise) if t < rise else math.exp(-((t - rise) / fall))
            side[start + i] += level * e * (low[i] + 0.35 * e * e * high[i])


def felt(out, rng, at, hertz, q, attack, decay, level):
    """The soft thing that does the striking: a few milliseconds of dull noise, a little wide."""
    start = round(at * RATE)
    n = min(len(out[0]) - start, round((attack + decay * 8) * RATE))
    middle = [rng.uniform(-1, 1) for _ in range(n)]
    for side in out:
        x = [0.8 * m + 0.45 * rng.uniform(-1, 1) for m in middle]
        x = biquad(biquad(x, "band", hertz, q), "low", hertz * 1.8)
        for i in range(n):
            t = i / RATE
            e = 0.5 - 0.5 * math.cos(math.pi * t / attack) if t < attack else math.exp(-(t - attack) / decay)
            side[start + i] += level * e * x[i]


def early(dry, wet, level, bright, rng):
    """First reflections: different times on each side, each one duller."""
    for side in (0, 1):
        source = biquad(dry[side], "low", bright)
        other = biquad(dry[1 - side], "low", bright * 0.8)
        n = len(source)
        for k in range(7):
            delay = round((0.0071 + 0.0062 * k ** 1.18 + rng.uniform(-0.0012, 0.0012)) * RATE)
            g = level * (0.82 ** k) * (1 if rng.random() < 0.5 else -1)
            x = source if k % 2 else other
            into = wet[side]
            for i in range(delay, n):
                into[i] += g * x[i - delay]


def allpass(x, delay, g):
    buffer, out, p = [0.0] * delay, [], 0
    for v in x:
        d = buffer[p]
        y = d - g * v
        buffer[p] = v + g * y
        p = p + 1 if p + 1 < delay else 0
        out.append(y)
    return out


LINES = (1187, 1361, 1543, 1693, 1871, 2053, 2237, 2399, 2593, 2767, 2963, 3167, 3343, 3539, 3761, 3989)


def hall(dry, wet, rt, damp, rng, predelay=0.011):
    """Sixteen delays feeding each other, each one damped and gently modulated."""
    n = len(dry[0])
    pre = round(predelay * RATE)
    sides = []
    for side in (0, 1):
        x = biquad(biquad(dry[side], "high", 140), "low", damp * 1.6)
        for delay, g in ((149 + 11 * side, 0.62), (337 + 17 * side, 0.62), (563 - 13 * side, 0.55), (811 + 23 * side, 0.5)):
            x = allpass(x, delay, g)
        sides.append(x)
    count = len(LINES)
    size = [v + 16 for v in LINES]
    buffers = [[0.0] * s for s in size]
    gain = [10 ** (-3 * v / RATE / rt) for v in LINES]
    coef = 1 - math.exp(-TAU * damp / RATE)
    state = [0.0] * count
    phases = [rng.uniform(0, TAU) for _ in LINES]
    speeds = [rng.uniform(0.35, 0.9) for _ in LINES]
    write = [0] * count
    ends_l = [1 if k % 4 in (0, 3) else -1 for k in range(count)]
    ends_r = [1 if k % 4 in (0, 1) else -1 for k in range(count)]
    xl, xr = sides
    wl, wr = wet
    lines = range(count)
    taps = [0.0] * count
    whole, part = [0] * count, [0.0] * count
    for i in range(n):
        if i % 64 == 0:
            t = i / RATE
            for k in lines:
                d = LINES[k] + 5.0 + 4.5 * math.sin(TAU * speeds[k] * t + phases[k])
                whole[k] = int(d)
                part[k] = d - whole[k]
        total = 0.0
        for k in lines:
            b, s = buffers[k], size[k]
            p = write[k] - whole[k]
            if p < 0:
                p += s
            f = part[k]
            v = b[p] * (1 - f) + b[p - 1] * f
            st = state[k] + coef * (v * gain[k] - state[k])
            state[k] = st
            taps[k] = st
            total += st
        total *= -2 / count
        l = r = 0.0
        a, c = (xl[i - pre], xr[i - pre]) if i >= pre else (0.0, 0.0)
        for k in lines:
            v = taps[k]
            l += v * ends_l[k]
            r += v * ends_r[k]
            w = write[k]
            buffers[k][w] = v + total + (a if k & 1 else c)
            w += 1
            write[k] = w if w < size[k] else 0
        wl[i] += 0.1 * l
        wr[i] += 0.1 * r


def glue(out, threshold=-22.0, ratio=1.6):
    """One slow, gentle level for both sides, so layers move as one thing."""
    env, up, down = 0.0, 1 - math.exp(-1 / (0.012 * RATE)), 1 - math.exp(-1 / (0.16 * RATE))
    left, right = out
    ref = max(max(map(abs, left)), max(map(abs, right)), 1e-9)
    scale = 10 ** (-10 / 20) / ref
    smooth = 1.0
    for i in range(len(left)):
        p = max(abs(left[i]), abs(right[i])) * scale
        env += (up if p > env else down) * (p - env)
        over = db(env) - threshold
        want = 10 ** (-(1 - 1 / ratio) * over / 20) if over > 0 else 1.0
        smooth += 0.002 * (want - smooth)
        left[i] *= smooth * scale
        right[i] *= smooth * scale


def warm(out, drive):
    """Soft saturation, a little uneven so it adds the octave as well as the fifth above it."""
    for side in out:
        for i, v in enumerate(side):
            d = v * drive
            side[i] = (d + 0.10 * d * d - 0.16 * d * d * d) / drive


# Four times oversampling for the true peak, 12 taps a phase.
def _phases():
    table = []
    for p in (1, 2, 3):
        row = []
        for k in range(-6, 6):
            t = k + 1 - p / 4
            row.append((math.sin(math.pi * t) / (math.pi * t)) * (0.5 + 0.5 * math.cos(math.pi * t / 7)))
        table.append(row)
    return table


PHASES = _phases()


def true_peak(side, near=0.7):
    top = max(map(abs, side))
    best = top
    for i, v in enumerate(side):
        # Only samples close to the top can hide a higher peak between them.
        if abs(v) < top * near or i < 6 or i + 6 >= len(side):
            continue
        for row in PHASES:
            # row[j] weights side[i - 5 + j] for a point after i
            best = max(best, abs(sum(c * side[i - 5 + j] for j, c in enumerate(row))))
    return best


def limit(out, ceiling):
    """Look-ahead limiting, 3 ms either side, then held to the true peak."""
    left, right = out
    n, ahead = len(left), round(0.003 * RATE)
    want = [1.0] * n
    for i in range(n):
        p = max(abs(left[i]), abs(right[i]))
        if p > ceiling:
            g = ceiling / p
            for j in range(max(i - ahead, 0), min(i + ahead, n)):
                if g < want[j]:
                    want[j] = g
    g, release = 1.0, 1 - math.exp(-1 / (0.09 * RATE))
    for i in range(n):
        target = want[i]
        g += (0.03 if target < g else release) * (target - g)
        left[i] *= g
        right[i] *= g
    top = max(true_peak(left), true_peak(right))
    if top > ceiling:
        for side in out:
            side[:] = [v * ceiling / top for v in side]


def close(out, share):
    """An end that arrives: a long smooth fade, squared, over the last `share` of the file."""
    for side in out:
        side[:] = biquad(side, "high", 42)
        n = len(side)
        f = round(n * share)
        for i in range(f):
            g = 0.5 - 0.5 * math.cos(math.pi * i / f)
            side[n - 1 - i] *= g * g
        for i in range(96):
            side[i] *= i / 96


def energy(out):
    return sum(v * v for side in out for v in side)


def mix(dry, wet, ratio):
    """The room at a set level under the note, whichever of its own tones the note happens to find."""
    g = 10 ** (ratio / 20) * math.sqrt(energy(dry) / energy(wet))
    for side in (0, 1):
        dry[side] = [a + g * b for a, b in zip(dry[side], wet[side])]


def narrow(out, most=0.26):
    """Wide, but whole when a phone folds it to one speaker: the sides stay under the middle."""
    middle = [(a + b) / 2 for a, b in zip(*out)]
    sides = [(a - b) / 2 for a, b in zip(*out)]
    share = sum(v * v for v in sides) / sum(v * v for v in middle)
    g = min(1.0, math.sqrt(most / share)) if share else 1.0
    out[0] = [m + g * s for m, s in zip(middle, sides)]
    out[1] = [m - g * s for m, s in zip(middle, sides)]

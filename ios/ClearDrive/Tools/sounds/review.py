"""What the review page and the report are made from."""

import json

from . import measure, score
from .dsp import RATE, bus, db
from .palettes import PALETTES

# Times in a real scan are the car's. These are only for listening.
SCAN = (("fb-scan-start", 0.0), ("fb-stage-1", 1.5), ("fb-stage-2", 2.6), ("fb-stage-3", 3.7), ("fb-stage-4", 4.8))
VERDICTS = {"ok": "fb-needle-ok", "caution": "fb-needle-caution", "stop": "fb-needle-stop"}
VERDICT_AT = 6.1


def whole_scan(sounds, key, verdict):
    out = bus(VERDICT_AT + 2.7)
    for name, at in SCAN + ((VERDICTS[verdict], VERDICT_AT),):
        for side, source in zip(out, sounds[key, name, 0]):
            start = round(at * RATE)
            for i, v in enumerate(source):
                side[start + i] += v
    return out


def peaks(out, at, count=24):
    """The loudest partials sounding at a time, in hertz."""
    mono = [(a + b) / 2 for a, b in zip(*out)]
    size = 16384
    s = [v ** 0.5 for v in measure.spectrum(mono, at, size)]
    found = []
    for k in range(2, len(s) - 2):
        if s[k] > s[k - 1] and s[k] >= s[k + 1]:
            bend = s[k - 1] - 2 * s[k] + s[k + 1]
            found.append(((k + 0.5 * (s[k - 1] - s[k + 1]) / bend) * RATE / size if bend else k * RATE / size, s[k]))
    found.sort(key=lambda p: -p[1])
    return found[:count]


def harmonic(notes):
    return [(f * k, 0.6 ** (k - 1)) for f in notes for k in range(1, 7)]


CHORDS = {"fb-needle-ok": ("D4", "F#4", "A4"), "fb-needle-caution": ("E4", "A4"), "fb-needle-stop": ("D3", "A3"),
          "fb-added-to-garage": ("D4", "A4"), "fb-opening": ("D4", "A4", "F#4")}


def studies(sounds):
    """Things that need more than one sound, or a known note."""
    out = {"roughness_references": {
        "equal tempered major triad, six harmonics": round(measure.roughness(harmonic([293.66, 369.99, 440.0])), 3),
        "minor second, six harmonics": round(measure.roughness(harmonic([293.66, 311.13])), 3)}}
    for key in PALETTES:
        one = out[key] = {"roughness": {}, "cents": {}, "partials": {}, "takes": {}}
        for name, notes in CHORDS.items():
            at = score.SOUNDS[name]["marks"][-1] + 0.08
            s = sounds[key, name, 0]
            one["roughness"][name] = round(measure.roughness(peaks(s, at)), 3)
            mono = [(a + b) / 2 for a, b in zip(*s)]
            one["cents"][name] = {n: round(measure.tone(mono, at + 0.05, score.NOTE[n], 0.6)[1], 1) for n in notes}
        for k, note in enumerate(score.STAGES[key]):
            mono = [(a + b) / 2 for a, b in zip(*sounds[key, f"fb-stage-{k + 1}", 0])]
            f = score.NOTE[note]
            one["cents"][f"fb-stage-{k + 1}"] = {note: round(measure.tone(mono, 0.05, f, 0.6)[1], 1)}
            levels = [measure.tone(mono, 0.03, f * h, 0.15)[0] for h in (1, 2, 3, 4, 5)]
            one["partials"][f"fb-stage-{k + 1}"] = [round(v - levels[0]) for v in levels]
            # The same partials later: the top must go first.
            later = [measure.tone(mono, 0.40, f * h, 0.15)[0] for h in (1, 2, 3, 4, 5)]
            one["partials"][f"fb-stage-{k + 1} fall in 0.37 s"] = [round(b - a) for a, b in zip(levels, later)]
        for name, s in score.SOUNDS.items():
            if s["takes"] > 1:
                a, b = sounds[key, name, 0], sounds[key, name, 1]
                dot = sum(x * y for x, y in zip(a[0], b[0]))
                norm = (sum(x * x for x in a[0]) * sum(y * y for y in b[0])) ** 0.5
                one["takes"][name] = round(dot / norm, 2)
    return out


def write(folder, made, file_name, write_wav, convert):
    for part in ("masters", "page", "scans"):
        (folder / part).mkdir(parents=True, exist_ok=True)
    sounds, table = {}, {}
    for (key, name, take), out, frames, quality, _ in made:
        sounds[key, name, take] = out
        label = f"{key}-{file_name(name, take)}"
        table[label] = quality
        master = folder / "masters" / (label + ".wav")
        write_wav(master, frames[24], 24)
        convert(master, folder / "page" / (label + ".m4a"), "-f", "m4af", "-d", "aac", "-b", "256000")
    for key in PALETTES:
        for verdict in VERDICTS:
            out = whole_scan(sounds, key, verdict)
            frames = b"".join(max(-8388608, min(8388607, round(v * 8388607))).to_bytes(3, "little", signed=True)
                              for pair in zip(*out) for v in pair)
            write_wav(folder / "scans" / f"{key}-scan-{verdict}.wav", frames, 24)
            table[f"{key}-scan-{verdict}"] = {"peak": round(db(max(abs(v) for s in out for v in s)), 1)}
    more = studies(sounds)
    (folder / "analysis.json").write_text(json.dumps({"sounds": table, "studies": more}, indent=1) + "\n")
    lines = ["ClearDrive sounds, measured. Nobody has listened to these.",
             "lufs: loudest 400 ms. phone250, phone500: the same after a fourth order high pass. attack: 10 to 90%, ms.",
             "centroid: Hz at 0, 0.1, 0.3, 0.7 s after the first mark. t20, t40: seconds to fall. rise: dB at each mark.", ""]
    for label, q in table.items():
        if "lufs" in q:
            lines.append(f"{label:28} {q['seconds']:4} s  lufs {q['lufs']:6} phone250 {q['phone250']:6} phone500 {q['phone500']:6} "
                         f"tp {q['true_peak']:6} crest {q['crest']:5} attack {q['attack']} centroid {q['centroid']} "
                         f"t20 {q['t20']} t40 {q['t40']} ripple {q['ripple']} corr {q['correlation']} mono {q['mono_loss']} "
                         f"rise {q['rise']} ends {q['ends']}")
    (folder / "index.txt").write_text("\n".join(lines) + "\n")

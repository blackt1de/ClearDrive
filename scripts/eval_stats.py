#!/usr/bin/env python3
"""Paired statistics and secondary splits for the frozen eval, as pre-registered
2026-11-05 (notes/decisions.md, "Results plan for 2026-11-09", rules 1-3).

Per-case results are recomputed with eval_score.py's own functions (predicted_labels,
rule_based_labels, prf, h4_text, h4_hit), so the scoring logic cannot drift, and the
recompute is checked against each run's committed scores.json before anything is reported.

Primary: H1 macro-F1 on all 102 cases, fine-tuned against each baseline; H4 hit rate on
the 30 codeless profiles, fine-tuned against each base run.
Statistics: exact McNemar on paired top-1; paired bootstrap 95% CIs (10,000 resamples).
Secondary (labeled as such): H1 by case_type (reconstructed / synthetic) and by whether
the case's make+model appears in data/train/train.jsonl (seen / unseen).

Run:
    python scripts/eval_stats.py --ft RUN --base-on RUN --base-off RUN \
        --rule-based rulebased-2026-09-26 --out results
"""

from __future__ import annotations

import argparse
import json
import math
import random
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
sys.path.insert(0, str(ROOT))

import eval_score  # noqa: E402

EVAL = ROOT / "eval"
ITERS = 10_000
SEED = 20261105
VEHICLE_RE = re.compile(r"^VEHICLE: (\d{4}) (\S+) (.+)$", re.M)


def mcnemar_exact(b: int, c: int) -> float:
    """Two-sided exact McNemar p-value from the discordant counts b and c."""
    n = b + c
    if n == 0:
        return 1.0
    k = min(b, c)
    tail = sum(math.comb(n, i) for i in range(k + 1)) / 2 ** n
    return min(1.0, 2 * tail)


def discordant(a: list[bool], b: list[bool]) -> tuple[int, int]:
    """(a right and b wrong, a wrong and b right) over paired cases."""
    return (sum(x and not y for x, y in zip(a, b)), sum(y and not x for x, y in zip(a, b)))


def bootstrap_ci(n: int, stat, iters: int = ITERS, seed: int = SEED) -> tuple[float, float]:
    """Percentile 95% CI of stat(indices) over case resamples with replacement."""
    rng = random.Random(seed)
    vals = sorted(stat([rng.randrange(n) for _ in range(n)]) for _ in range(iters))
    return (round(vals[int(0.025 * iters)], 4), round(vals[int(0.975 * iters) - 1], 4))


def macro_f1(truth, pred, labels, idx) -> float:
    idx = list(idx)
    _, macro = eval_score.prf([truth[i] for i in idx], [pred[i] for i in idx], labels)
    return macro


def seen_platforms(prompts) -> set[tuple[str, str]]:
    out = set()
    for p in prompts:
        m = VEHICLE_RE.search(p)
        if m:
            out.add((m.group(2).lower(), m.group(3).strip().lower()))
    return out


def load_arm(run_id: str, rule_based: bool = False) -> dict:
    """Per-case H1 and H4 results for one run, scored exactly as eval_score.score() does."""
    cases = json.loads((EVAL / "eval_set.json").read_text(encoding="utf-8"))["cases"]
    profiles = json.loads((EVAL / "codeless_set.json").read_text(encoding="utf-8"))["profiles"]
    labels = [lb["label"] for lb in json.loads((EVAL / "taxonomy.json").read_text(encoding="utf-8"))["labels"]]
    run_dir = EVAL / "runs" / run_id
    responses = {}
    if not rule_based:
        eval_score.check_gate(json.loads((run_dir / "run_meta.json").read_text(encoding="utf-8")))
        for item in cases + profiles:
            f = run_dir / f"{item['case_id']}.json"
            if f.exists():
                responses[item["case_id"]] = json.loads(f.read_text(encoding="utf-8"))
    arm = {"run_id": run_id, "labels": labels, "case_ids": [], "case_type": [], "platform": [],
           "truth": [], "pred": [], "top1": [], "h4_ids": [], "h4": []}
    for c in cases:
        gt = c["ground_truth"]
        if rule_based:
            pred = eval_score.rule_based_labels([d["code"] for d in c["payload"]["snapshot"]["dtc_codes"]])
        else:
            pred = eval_score.predicted_labels((responses.get(c["case_id"]) or {}).get("likely_causes", ""))
        v = c["vehicle"]
        arm["case_ids"].append(c["case_id"])
        arm["case_type"].append(c["case_type"])
        arm["platform"].append((str(v["make"]).lower().strip(), str(v["model"]).lower().strip()))
        arm["truth"].append(set(gt["fault_labels"]))
        arm["pred"].append(set(pred))
        arm["top1"].append(bool(pred) and pred[0] == gt["primary_label"])
    for p in profiles:
        resp = {} if rule_based else (responses.get(p["case_id"]) or {})
        arm["h4_ids"].append(p["case_id"])
        arm["h4"].append(eval_score.h4_hit(eval_score.h4_text(resp), p["ground_truth"]["documented_issues"]))
    return arm


def check_against_committed(arm: dict) -> None:
    """Refuse to report if the recompute does not reproduce the run's committed scores.json."""
    s = json.loads((EVAL / "runs" / arm["run_id"] / "scores.json").read_text(encoding="utf-8"))
    n = len(arm["truth"])
    got = (macro_f1(arm["truth"], arm["pred"], arm["labels"], range(n)),
           round(sum(arm["top1"]) / n, 4), round(sum(arm["h4"]) / len(arm["h4"]), 4))
    want = (s["h1"]["macro_f1"], s["h1"]["top1_accuracy"], s["h4"]["hit_rate"])
    if any(abs(g - w) > 1e-4 for g, w in zip(got, want)):
        raise SystemExit(f"{arm['run_id']}: recompute {got} != committed scores.json {want}")


def compare_h1(ft: dict, other: dict, idx: list[int]) -> dict:
    labels = ft["labels"]
    f_ft = macro_f1(ft["truth"], ft["pred"], labels, idx)
    f_ot = macro_f1(other["truth"], other["pred"], labels, idx)
    b, c = discordant([ft["top1"][i] for i in idx], [other["top1"][i] for i in idx])
    n = len(idx)

    def diff(sample):
        chosen = [idx[j] for j in sample]
        return (macro_f1(ft["truth"], ft["pred"], labels, chosen)
                - macro_f1(other["truth"], other["pred"], labels, chosen))

    return {"n": n, "macro_f1_ft": f_ft, "macro_f1_other": f_ot,
            "macro_f1_diff": round(f_ft - f_ot, 4),
            "macro_f1_diff_ci95": bootstrap_ci(n, diff),
            "macro_f1_ft_ci95": bootstrap_ci(n, lambda s: macro_f1(ft["truth"], ft["pred"], labels, [idx[j] for j in s])),
            "macro_f1_other_ci95": bootstrap_ci(n, lambda s: macro_f1(other["truth"], other["pred"], labels, [idx[j] for j in s])),
            "top1_ft": round(sum(ft["top1"][i] for i in idx) / n, 4),
            "top1_other": round(sum(other["top1"][i] for i in idx) / n, 4),
            "mcnemar": {"ft_right_other_wrong": b, "ft_wrong_other_right": c,
                        "p_value": round(mcnemar_exact(b, c), 4)}}


def compare_h4(ft: dict, other: dict) -> dict:
    n = len(ft["h4"])
    b, c = discordant(ft["h4"], other["h4"])
    rate = lambda arm, s: sum(arm["h4"][i] for i in s) / len(s)  # noqa: E731
    return {"n": n, "hit_rate_ft": round(rate(ft, range(n)), 4),
            "hit_rate_other": round(rate(other, range(n)), 4),
            "hit_rate_ft_ci95": bootstrap_ci(n, lambda s: rate(ft, s)),
            "hit_rate_other_ci95": bootstrap_ci(n, lambda s: rate(other, s)),
            "diff_ci95": bootstrap_ci(n, lambda s: rate(ft, s) - rate(other, s)),
            "mcnemar": {"ft_hit_other_miss": b, "ft_miss_other_hit": c,
                        "p_value": round(mcnemar_exact(b, c), 4)}}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--ft", required=True)
    ap.add_argument("--base-on", required=True)
    ap.add_argument("--base-off", required=True)
    ap.add_argument("--rule-based", required=True)
    ap.add_argument("--out", type=Path, default=ROOT / "results")
    args = ap.parse_args()

    arms = {"ft": load_arm(args.ft), "base_on": load_arm(args.base_on),
            "base_off": load_arm(args.base_off), "rule_based": load_arm(args.rule_based, rule_based=True)}
    for arm in arms.values():
        check_against_committed(arm)
    ft = arms["ft"]
    n = len(ft["truth"])
    with open(ROOT / "data/train/train.jsonl", encoding="utf-8") as f:
        seen = seen_platforms(json.loads(line)["messages"][1]["content"] for line in f)
    splits = {
        "all": list(range(n)),
        "reconstructed": [i for i in range(n) if ft["case_type"][i] == "reconstructed"],
        "synthetic": [i for i in range(n) if ft["case_type"][i] == "synthetic"],
        "platform_seen": [i for i in range(n) if ft["platform"][i] in seen],
        "platform_unseen": [i for i in range(n) if ft["platform"][i] not in seen],
    }
    out = {"pre_registration": "notes/decisions.md, Results plan for 2026-11-09 (2026-11-05)",
           "runs": {k: a["run_id"] for k, a in arms.items()},
           "bootstrap": {"iters": ITERS, "seed": SEED},
           "h1_primary": {o: compare_h1(ft, arms[o], splits["all"]) for o in ("base_on", "base_off", "rule_based")},
           "h1_secondary": {s: {o: compare_h1(ft, arms[o], splits[s]) for o in ("base_on", "base_off", "rule_based")}
                            for s in ("reconstructed", "synthetic", "platform_seen", "platform_unseen")},
           "h4_primary": {o: compare_h4(ft, arms[o]) for o in ("base_on", "base_off")},
           "h4_null_baselines": {k: eval_score.h4_null_rate(
               json.loads((EVAL / "codeless_set.json").read_text(encoding="utf-8"))["profiles"], t)
               for k, t in eval_score.H4_NULL_RESPONSES.items()}}
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "stats.json").write_text(json.dumps(out, indent=1), encoding="utf-8")
    print(json.dumps(out["h1_primary"], indent=1))
    print(json.dumps(out["h4_primary"], indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""H2 vehicle-specificity judging: blind, judge, unblind and aggregate.

Pre-registered 2026-11-05 in notes/decisions.md ("Results plan for 2026-11-09": H2 rubric,
H2 judging, H2 analysis). The judge reads eval/h2/rubric.md verbatim. The judge model is
claude-opus-5, which did not write the fine-tune's training targets (claude-opus-5-5 did).
No temperature is sent. No server-side fallback model is used, because a fallback would
put a second judge into the scores. A refused or unparseable item is retried once, then
recorded as failed.

Run, in order:
    python scripts/h2_judge.py blind --ft RUN --base-on RUN --base-off RUN --rule-based RUN
    python scripts/h2_judge.py judge [--limit N]
    python scripts/h2_judge.py results
"""

from __future__ import annotations

import argparse
import asyncio
import json
import random
import re
import secrets
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EVAL = ROOT / "eval"
H2 = EVAL / "h2"
JUDGE_MODEL = "claude-opus-5"
EFFORT = "medium"
MAX_TOKENS = 8000
CONCURRENCY = 8
PRICE = {"input": 5.0, "output": 25.0}  # USD per million tokens, claude-opus-5
COMPARISONS = [("ft", "rule_based"), ("base_on", "rule_based"), ("base_off", "rule_based"),
               ("ft", "base_on"), ("ft", "base_off")]
ITEM3 = 2  # index of rubric item 3 (sourced known issue)


def _vehicle(item: dict) -> dict:
    v = (item.get("payload") or {}).get("vehicle") or item.get("vehicle") or {}
    return {k: v[k] for k in v if v[k] not in (None, "", [])}


def build_items(cases, profiles, arms, rng):
    """arms: name -> (pending_by_case_id, data_sources_by_case_id). Returns (items, key).

    Blinded items carry only what the judge needs; the key maps item_id to arm and case.
    The code-only arm writes nothing for a codeless profile, so those are not judged.
    """
    sets = {c["case_id"]: ("coded", c) for c in cases}
    sets.update({p["case_id"]: ("codeless", p) for p in profiles})
    items, key = [], {}
    for arm, (pending, sources) in sorted(arms.items()):
        for cid, row in sorted(pending.items()):
            kind, item = sets[cid]
            if arm == "rule_based" and kind == "codeless":
                continue
            iid = f"{rng.getrandbits(48):012x}"
            items.append({"item_id": iid, "set": kind, "vehicle": _vehicle(item),
                          "expected_specificity": row["h2_expected_specificity"],
                          "response_text": row["response_text"],
                          "retrieval_hit": bool(sources.get(cid))})
            key[iid] = {"arm": arm, "case_id": cid}
    rng.shuffle(items)
    return items, key


def build_prompt(item: dict, rubric: str) -> str:
    vehicle = "\n".join(f"{k}: {v}" for k, v in item["vehicle"].items()) or "(none given)"
    facts = "\n".join(f"- {f}" for f in item["expected_specificity"]) or "- (none)"
    return (
        "You are scoring one answer written by a car-diagnosis system, using the rubric "
        "below. Score each of the five rubric items 1 if the answer meets it and 0 if it "
        "does not. Judge only what the answer itself says.\n\n"
        f"RUBRIC:\n{rubric.strip()}\n\n"
        f"VEHICLE THE ANSWER IS ABOUT (as given to the system):\n{vehicle}\n\n"
        f"EXPECTED SPECIFICITY FACTS (for item 5):\n{facts}\n\n"
        f"ANSWER:\n<<<\n{item['response_text']}\n>>>\n\n"
        'Reply with only a JSON object: {"scores": [s1, s2, s3, s4, s5], '
        '"reasons": ["...", "...", "...", "...", "..."]} where each score is 0 or 1.'
    )


def parse_judgment(text: str):
    """The five 0/1 scores from the judge's reply, or None if it is not exactly that."""
    for m in re.finditer(r"\{.*\}", text or "", re.S):
        try:
            obj = json.loads(m.group(0))
        except json.JSONDecodeError:
            continue
        s = obj.get("scores") if isinstance(obj, dict) else None
        if isinstance(s, list) and len(s) == 5 and all(x in (0, 1) and not isinstance(x, bool) for x in s):
            return list(s)
    return None


def final_scores(scores: list[int], retrieval_hit: bool) -> list[int]:
    """Item 3 counts only if the system retrieved something for this answer."""
    out = list(scores)
    if not retrieval_hit:
        out[ITEM3] = 0
    return out


def _boot(n, stat, iters, seed=20261105):
    rng = random.Random(seed)
    vals = sorted(stat([rng.randrange(n) for _ in range(n)]) for _ in range(iters))
    return (round(vals[int(0.025 * iters)], 4), round(vals[int(0.975 * iters) - 1], 4))


def aggregate(judged, key, sets, comparisons=COMPARISONS, iters=10_000) -> dict:
    """Per-arm means with bootstrap CIs, and paired differences on shared cases, per set."""
    totals, failed = {}, {}
    for j in judged:
        k = key[j["item_id"]]
        if not j["ok"]:
            failed[k["arm"]] = failed.get(k["arm"], 0) + 1
            continue
        totals.setdefault(sets[j["item_id"]], {}).setdefault(k["arm"], {})[k["case_id"]] = sum(j["final"])
    means, paired = {}, {}
    for s, by_arm in totals.items():
        means[s] = {}
        for arm, vals in by_arm.items():
            xs = list(vals.values())
            means[s][arm] = {"n": len(xs), "mean": round(sum(xs) / len(xs), 4),
                             "ci95": _boot(len(xs), lambda idx: sum(xs[i] for i in idx) / len(idx), iters)}
        paired[s] = {}
        for a, b in comparisons:
            if a not in by_arm or b not in by_arm:
                continue
            shared = sorted(set(by_arm[a]) & set(by_arm[b]))
            if not shared:
                continue
            d = [by_arm[a][c] - by_arm[b][c] for c in shared]
            paired[s][f"{a}_vs_{b}"] = {"n_pairs": len(d), "mean_diff": round(sum(d) / len(d), 4),
                                        "ci95": _boot(len(d), lambda idx: sum(d[i] for i in idx) / len(idx), iters)}
    return {"means": means, "paired": paired, "failed": failed}


# ---------------------------------------------------------------- CLI


def _jsonl(path: Path):
    with open(path, encoding="utf-8") as f:
        return [json.loads(line) for line in f if line.strip()]


def cmd_blind(args) -> int:
    cases = json.loads((EVAL / "eval_set.json").read_text(encoding="utf-8"))["cases"]
    profiles = json.loads((EVAL / "codeless_set.json").read_text(encoding="utf-8"))["profiles"]
    runs = {"ft": args.ft, "base_on": args.base_on, "base_off": args.base_off, "rule_based": args.rule_based}
    arms = {}
    for arm, run in runs.items():
        rd = EVAL / "runs" / run
        pending = {r["case_id"]: r for r in _jsonl(rd / "h2_pending.jsonl")}
        sources = {}
        if arm != "rule_based":
            for cid in pending:
                f = rd / f"{cid}.json"
                sources[cid] = json.loads(f.read_text(encoding="utf-8")).get("data_sources", []) if f.exists() else []
        arms[arm] = (pending, sources)
    if (H2 / "key.json").exists():
        sys.exit("eval/h2/key.json exists; blinding is done once. Remove it deliberately to redo.")
    items, key = build_items(cases, profiles, arms, random.Random(secrets.randbits(64)))
    H2.mkdir(parents=True, exist_ok=True)
    with open(H2 / "blinded.jsonl", "w", encoding="utf-8") as f:
        for it in items:
            f.write(json.dumps(it) + "\n")
    (H2 / "key.json").write_text(json.dumps({"runs": runs, "items": key}, indent=1), encoding="utf-8")
    print(f"blinded {len(items)} items from {runs}")
    return 0


async def _judge_one(client, sem, item, rubric, raw_dir):
    prompt = build_prompt(item, rubric)
    last = None
    for attempt in (1, 2):
        async with sem:
            msg = await client.messages.create(
                model=JUDGE_MODEL, max_tokens=MAX_TOKENS, output_config={"effort": EFFORT},
                messages=[{"role": "user", "content": prompt}])
        text = "".join(b.text for b in msg.content if b.type == "text")
        (raw_dir / f"{item['item_id']}-{attempt}.json").write_text(msg.to_json(), encoding="utf-8")
        usage = {"input": msg.usage.input_tokens, "output": msg.usage.output_tokens}
        scores = parse_judgment(text) if msg.stop_reason != "refusal" else None
        last = {"item_id": item["item_id"], "attempts": attempt, "stop_reason": msg.stop_reason,
                "usage": usage}
        if scores is not None:
            return {**last, "ok": True, "judge": scores,
                    "final": final_scores(scores, item["retrieval_hit"])}
    return {**last, "ok": False, "judge": None, "final": None}


async def _judge_all(items, rubric, raw_dir):
    import anthropic
    client = anthropic.AsyncAnthropic(max_retries=2)
    sem = asyncio.Semaphore(CONCURRENCY)
    out = []
    for coro in asyncio.as_completed([_judge_one(client, sem, it, rubric, raw_dir) for it in items]):
        r = await coro
        out.append(r)
        print(f"[{len(out)}/{len(items)}] {r['item_id']} ok={r['ok']} final={r['final']}", flush=True)
    return out


def cmd_judge(args) -> int:
    rubric = (H2 / "rubric.md").read_text(encoding="utf-8")
    items = _jsonl(H2 / "blinded.jsonl")
    done_path = H2 / "judged.jsonl"
    done = {r["item_id"] for r in _jsonl(done_path)} if done_path.exists() else set()
    todo = [it for it in items if it["item_id"] not in done]
    empty = [it for it in todo if not it["response_text"].strip()]
    todo = [it for it in todo if it["response_text"].strip()]
    if args.limit:
        todo = todo[: args.limit]
    raw_dir = H2 / "raw"
    raw_dir.mkdir(parents=True, exist_ok=True)
    results = [{"item_id": it["item_id"], "ok": True, "judge": None, "final": [0, 0, 0, 0, 0],
                "note": "empty answer: scored 0 without a judge call"} for it in empty]
    results += asyncio.run(_judge_all(todo, rubric, raw_dir))
    with open(done_path, "a", encoding="utf-8") as f:
        for r in results:
            f.write(json.dumps(r) + "\n")
    usd = sum(r.get("usage", {}).get("input", 0) * PRICE["input"] + r.get("usage", {}).get("output", 0)
              * PRICE["output"] for r in results) / 1e6
    print(f"judged {len(results)} items ({len(empty)} empty); failed {sum(not r['ok'] for r in results)}; "
          f"approx ${usd:.2f} this call (first attempts only counted in usage)")
    return 0


def cmd_results(args) -> int:
    key = json.loads((H2 / "key.json").read_text(encoding="utf-8"))
    items = {it["item_id"]: it for it in _jsonl(H2 / "blinded.jsonl")}
    judged = _jsonl(H2 / "judged.jsonl")
    missing = set(items) - {j["item_id"] for j in judged}
    if missing:
        sys.exit(f"{len(missing)} blinded items not judged yet")
    sets = {iid: it["set"] for iid, it in items.items()}
    r = aggregate(judged, key["items"], sets)
    r["runs"] = key["runs"]
    r["judge"] = {"model": JUDGE_MODEL, "effort": EFFORT, "rubric": "eval/h2/rubric.md"}
    (H2 / "results.json").write_text(json.dumps(r, indent=1), encoding="utf-8")
    print(json.dumps(r, indent=1))
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("blind")
    for flag in ("--ft", "--base-on", "--base-off", "--rule-based"):
        b.add_argument(flag, required=True)
    j = sub.add_parser("judge")
    j.add_argument("--limit", type=int, default=None)
    sub.add_parser("results")
    args = ap.parse_args()
    return {"blind": cmd_blind, "judge": cmd_judge, "results": cmd_results}[args.cmd](args)


if __name__ == "__main__":
    sys.exit(main())

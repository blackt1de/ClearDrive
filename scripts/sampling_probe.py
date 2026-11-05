#!/usr/bin/env python3
"""Non-eval check of the 2026-11-05 sampling settings (notes/decisions.md, "Results plan
for 2026-11-09", rule 4). Runs before any official eval run.

Inputs are production prompts from the training data (built by the backend's own
/interpret code), never eval items: clean scans (no codes, where the base thinking-on
run truncated) and a smaller coded sample (where degeneracy would show as missing
sections). Each prompt goes to Ollama with exactly ollama_client.build_chat_body(),
so the check uses the request production sends. Thinking text is saved.

Run (one thinking mode per process; CLEARDRIVE_THINK selects it):
    (.env overrides a shell OLLAMA_HOST; on the 5090 run through scripts/local_ollama.py)
    CLEARDRIVE_THINK=default OLLAMA_HOST=127.0.0.1 python scripts/sampling_probe.py --out DIR
    CLEARDRIVE_THINK=off     OLLAMA_HOST=127.0.0.1 python scripts/sampling_probe.py --out DIR
"""

from __future__ import annotations

import argparse
import json
import random
import statistics
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CLEAN_HEADERS = ("SUMMARY:", "SERVICE RECOMMENDATIONS:", "KNOWN ISSUES")
MIN_CODED_SECTIONS = 11  # of 12, the degeneracy line in the pre-registration


def is_clean_scan(target: str) -> bool:
    """Clean-scan targets use the short no-codes format, which has no SAFETY LEVEL line."""
    return not target.lstrip().startswith("SAFETY LEVEL")


def select(pairs: list[dict], n_clean: int, n_coded: int, seed: int) -> list[dict]:
    """Deterministic sample of production prompts, n_clean clean scans and n_coded coded."""
    pools = {"clean": [], "coded": []}
    for i, p in enumerate(pairs):
        msgs = p["messages"]
        kind = "clean" if is_clean_scan(msgs[2]["content"]) else "coded"
        pools[kind].append({"id": f"pair-{i:05d}", "kind": kind, "prompt": msgs[1]["content"]})
    rng = random.Random(seed)
    out = []
    for kind, n in (("clean", n_clean), ("coded", n_coded)):
        if len(pools[kind]) < n:
            raise ValueError(f"only {len(pools[kind])} {kind} prompts, need {n}")
        out.extend(rng.sample(pools[kind], n))
    return out


def sections_ok(kind: str, content: str) -> bool:
    """Clean scans need all three headers; coded answers need 11 of 12 parsed sections."""
    if kind == "clean":
        return all(h in content for h in CLEAN_HEADERS)
    import main  # the app's own parser, the one iOS output depends on
    parsed = main.parse_guidance(content)
    filled = sum(1 for k, v in parsed.items() if k != "safety_level" and str(v).strip())
    has_level = any(line.strip().upper().startswith("SAFETY LEVEL")
                    for line in content.splitlines())
    return filled + int(has_level) >= MIN_CODED_SECTIONS


def summarize(rows: list[dict]) -> dict:
    out = {}
    for kind in sorted({r["kind"] for r in rows}):
        rs = [r for r in rows if r["kind"] == kind]
        trunc = sum(r["done_reason"] == "length" for r in rs)
        out[kind] = {
            "n": len(rs),
            "truncated": trunc,
            "truncated_rate": trunc / len(rs),
            "sections_ok_rate": sum(bool(r["sections_ok"]) for r in rs) / len(rs),
            "median_eval_count": statistics.median(r["eval_count"] for r in rs),
            "max_eval_count": max(r["eval_count"] for r in rs),
            "median_thinking_chars": statistics.median(r["thinking_chars"] for r in rs),
        }
    return out


def main_cli() -> int:
    import httpx
    import ollama_client

    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True, type=Path)
    ap.add_argument("--n-clean", type=int, default=30)
    ap.add_argument("--n-coded", type=int, default=20)
    ap.add_argument("--seed", type=int, default=42)
    args = ap.parse_args()

    pairs = []
    for split in ("train", "val"):
        with open(ROOT / f"data/train/{split}.jsonl", encoding="utf-8") as f:
            pairs.extend(json.loads(line) for line in f)
    items = select(pairs, args.n_clean, args.n_coded, args.seed)
    mode = ollama_client.THINK_MODE
    out_dir = args.out / f"think-{mode}"
    out_dir.mkdir(parents=True, exist_ok=True)

    rows = []
    with httpx.Client(timeout=ollama_client.MODEL_TIMEOUT_S + 30) as client:
        for n, it in enumerate(items, 1):
            body = ollama_client.build_chat_body(it["prompt"])
            t0 = time.time()
            data = client.post(ollama_client.OLLAMA_CHAT_URL, json=body).json()
            msg = data.get("message", {})
            content, thinking = msg.get("content", ""), msg.get("thinking", "") or ""
            row = {"id": it["id"], "kind": it["kind"], "mode": mode,
                   "done_reason": data.get("done_reason"),
                   "eval_count": data.get("eval_count", 0),
                   "seconds": round(time.time() - t0, 1),
                   "thinking_chars": len(thinking),
                   "sections_ok": sections_ok(it["kind"], content)}
            rows.append(row)
            (out_dir / f"{it['id']}.json").write_text(json.dumps(
                {**row, "options": body["options"], "model": body["model"],
                 "content": content, "thinking": thinking}, indent=1), encoding="utf-8")
            print(f"[{n}/{len(items)}] {it['kind']} {row['done_reason']} "
                  f"{row['eval_count']} tok {row['seconds']} s sections_ok={row['sections_ok']}",
                  flush=True)
    summary = {"mode": mode, "model": ollama_client.DEFAULT_MODEL,
               "options": ollama_client.SAMPLING[mode], "seed": args.seed,
               "by_kind": summarize(rows)}
    (out_dir / "summary.json").write_text(json.dumps(summary, indent=1), encoding="utf-8")
    print(json.dumps(summary, indent=1))
    return 0


if __name__ == "__main__":
    sys.path.insert(0, str(ROOT))
    sys.exit(main_cli())

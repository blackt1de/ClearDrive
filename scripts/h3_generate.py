#!/usr/bin/env python3
"""Generate the fine-tuned model's answers for the three H3 quiz scenarios.

Reads eval/h3/scenarios.json, posts each as an eval_case to a live /interpret (so no
research_scans rows are written), and saves raw responses to eval/h3/answers/<run-id>/.
Same serving checks as scripts/eval_run.py. A run id is used once.

    python scripts/local_ollama.py -m uvicorn main:app --host 127.0.0.1 --port 8000
    python scripts/h3_generate.py --run-id h3-ft-2026-11-08
"""
import argparse
import json
import sys
from pathlib import Path

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parent))
import eval_run  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
H3 = ROOT / "eval" / "h3"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--run-id", required=True)
    ap.add_argument("--base-url", default="http://localhost:8000")
    ap.add_argument("--expect-model", default="cleardrive-qwen-ft")
    ap.add_argument("--expect-think", default="off", choices=["default", "off"])
    args = ap.parse_args()
    out = H3 / "answers" / args.run_id
    if out.exists():
        sys.exit(f"{out} exists; a run id is used once")
    items = json.loads((H3 / "scenarios.json").read_text(encoding="utf-8"))["items"]
    with httpx.Client() as client:
        serving, health = eval_run.serving_condition(client, args.base_url)
        problems = eval_run.check_condition(serving, args.expect_model, args.expect_think)
        if problems:
            sys.exit("REFUSING TO RUN: " + "; ".join(problems))
        out.mkdir(parents=True)
        calls = []
        for w in [eval_run.WARMUP] + items:
            body_in = w if "scenario" in w else eval_run.request_body(w)
            status, body, err, secs = eval_run.post_with_retry(client, f"{args.base_url}/interpret", body_in,
                                                               eval_run.DEFAULT_TIMEOUT_S)
            err = eval_run.call_error(status, body, err)
            cid = w.get("case_id", "warmup")
            if body is not None and cid != "warmup":
                (out / f"{cid}.json").write_text(json.dumps(body, indent=1), encoding="utf-8")
            calls.append({"case_id": cid, "status": status, "error": err, "seconds": round(secs or 0, 1),
                          "finish_reason": (body or {}).get("finish_reason")})
            print(calls[-1], flush=True)
    (out / "run_meta.json").write_text(json.dumps({"serving": serving, "health": health, "calls": calls}, indent=1),
                                       encoding="utf-8")
    bad = [c for c in calls if c["error"] or c["finish_reason"] not in ("stop", None)]
    sys.exit(f"PROBLEM CALLS: {bad}" if bad else 0)


if __name__ == "__main__":
    main()

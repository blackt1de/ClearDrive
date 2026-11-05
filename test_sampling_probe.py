"""Offline tests for scripts/sampling_probe.py: the non-eval check of the 2026-11-05
sampling settings (notes/decisions.md, "Results plan for 2026-11-09", rule 4)."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "scripts"))

import sampling_probe as sp  # noqa: E402

CLEAN_TARGET = ("SUMMARY:\nGood news.\n\nSERVICE RECOMMENDATIONS:\nSee the manual.\n\n"
                "KNOWN ISSUES:\nNo verified issue history was available for this vehicle.")
CODED_TARGET = "SAFETY LEVEL: CAUTION\n\nWHAT'S HAPPENING:\nA code."


def _pair(i, target):
    return {"messages": [{"role": "system", "content": "s"},
                         {"role": "user", "content": f"prompt {i}"},
                         {"role": "assistant", "content": target}]}


def test_clean_scan_is_recognised_by_its_target():
    assert sp.is_clean_scan(CLEAN_TARGET)
    assert not sp.is_clean_scan(CODED_TARGET)
    assert not sp.is_clean_scan("  SAFETY LEVEL: UNKNOWN\n...")


def test_select_is_deterministic_and_counts_each_kind():
    pairs = [_pair(i, CLEAN_TARGET if i % 3 == 0 else CODED_TARGET) for i in range(60)]
    a = sp.select(pairs, n_clean=5, n_coded=4, seed=42)
    b = sp.select(pairs, n_clean=5, n_coded=4, seed=42)
    assert a == b
    assert sum(x["kind"] == "clean" for x in a) == 5
    assert sum(x["kind"] == "coded" for x in a) == 4
    assert all(x["prompt"].startswith("prompt ") for x in a)
    assert len({x["id"] for x in a}) == 9


def test_select_refuses_when_pool_too_small():
    pairs = [_pair(0, CLEAN_TARGET), _pair(1, CODED_TARGET)]
    try:
        sp.select(pairs, n_clean=2, n_coded=1, seed=1)
    except ValueError:
        return
    raise AssertionError("expected ValueError")


def test_clean_sections_need_all_three_headers():
    assert sp.sections_ok("clean", CLEAN_TARGET)
    assert not sp.sections_ok("clean", "SUMMARY:\nfine\n\nKNOWN ISSUES:\nnone")
    assert not sp.sections_ok("clean", "")


def test_coded_sections_need_eleven_of_twelve():
    full = "\n\n".join([
        "SAFETY LEVEL: CAUTION", "WHAT'S HAPPENING:\na", "LIKELY CAUSES:\nb",
        "WHAT YOU MIGHT NOTICE:\nc", "IF YOU IGNORE THIS:\nd", "QUICK CHECKS:\ne",
        "DIY FIX:\nf", "WHEN TO SEE A MECHANIC:\ng", "ESTIMATED REPAIR COST:\nh",
        "SERVICE RECOMMENDATIONS:\ni", "KNOWN ISSUES FOR THIS ENGINE:\nj",
        "OTHER OWNERS REPORT:\nk"])
    assert sp.sections_ok("coded", full)
    one_missing = full.replace("OTHER OWNERS REPORT:\nk", "")
    assert sp.sections_ok("coded", one_missing)
    two_missing = one_missing.replace("DIY FIX:\nf", "")
    assert not sp.sections_ok("coded", two_missing)
    assert not sp.sections_ok("coded", "SAFETY LEVEL: CAUTION\n" + "CAUTION\n" * 50)


def test_summarize_counts_truncation_and_sections_per_kind():
    rows = [
        {"kind": "clean", "done_reason": "stop", "sections_ok": True, "eval_count": 400,
         "thinking_chars": 900},
        {"kind": "clean", "done_reason": "length", "sections_ok": False, "eval_count": 8192,
         "thinking_chars": 30000},
        {"kind": "coded", "done_reason": "stop", "sections_ok": True, "eval_count": 700,
         "thinking_chars": 0},
    ]
    s = sp.summarize(rows)
    assert s["clean"]["n"] == 2 and s["clean"]["truncated"] == 1
    assert s["clean"]["truncated_rate"] == 0.5
    assert s["clean"]["sections_ok_rate"] == 0.5
    assert s["clean"]["max_eval_count"] == 8192
    assert s["coded"]["n"] == 1 and s["coded"]["truncated"] == 0
    assert s["coded"]["sections_ok_rate"] == 1.0

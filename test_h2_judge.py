"""Offline tests for scripts/h2_judge.py (blinding, judge prompt, parsing, the item-3 rule,
aggregation), as pre-registered 2026-11-05 in notes/decisions.md ("H2 analysis")."""

import json
import random
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "scripts"))

import h2_judge as hj  # noqa: E402

CASES = [{"case_id": "EV-001", "vehicle": {"year": 2004, "make": "Nissan", "model": "SENTRA",
                                           "engine": None},
          "payload": {"vehicle": {"year": "2004", "make": "Nissan", "model": "SENTRA",
                                  "engine": None, "displacement": "1.8", "turbocharged": None}}}]
PROFILES = [{"case_id": "CL-001", "vehicle": {"year": 2015, "make": "Ford", "model": "F-150",
                                              "engine": None},
             "payload": {"vehicle": {"year": "2015", "make": "Ford", "model": "F-150"}}}]


def _pending(text_by_case):
    return {cid: {"case_id": cid, "response_text": t, "h2_expected_specificity": [f"fact {cid}"]}
            for cid, t in text_by_case.items()}


def _arms():
    return {
        "ft": (_pending({"EV-001": "FT answer about the 2004 Nissan SENTRA", "CL-001": "FT clean"}),
               {"EV-001": ["NHTSA Recalls Database"], "CL-001": []}),
        "rule_based": (_pending({"EV-001": "P0171: System Too Lean (Bank 1)", "CL-001": ""}), {}),
    }


def test_blinded_items_carry_no_arm_or_run_or_case():
    items, key = hj.build_items(CASES, PROFILES, _arms(), random.Random(1))
    for it in items:
        blob = json.dumps(it)
        for leak in ("ft", "rule_based", "EV-001", "CL-001"):
            assert f'"{leak}"' not in blob
        assert set(it) == {"item_id", "set", "vehicle", "expected_specificity",
                           "response_text", "retrieval_hit"}
    assert {k["arm"] for k in key.values()} == {"ft", "rule_based"}


def test_rule_based_codeless_profiles_are_not_judged():
    items, key = hj.build_items(CASES, PROFILES, _arms(), random.Random(1))
    pairs = {(k["arm"], k["case_id"]) for k in key.values()}
    assert pairs == {("ft", "EV-001"), ("ft", "CL-001"), ("rule_based", "EV-001")}
    assert {it["set"] for it in items} == {"coded", "codeless"}


def test_retrieval_hit_comes_from_data_sources():
    items, key = hj.build_items(CASES, PROFILES, _arms(), random.Random(1))
    by = {(key[it["item_id"]]["arm"], key[it["item_id"]]["case_id"]): it for it in items}
    assert by[("ft", "EV-001")]["retrieval_hit"] is True
    assert by[("ft", "CL-001")]["retrieval_hit"] is False
    assert by[("rule_based", "EV-001")]["retrieval_hit"] is False


def test_vehicle_context_drops_nulls():
    items, _ = hj.build_items(CASES, PROFILES, _arms(), random.Random(1))
    v = next(it["vehicle"] for it in items if it["set"] == "coded")
    assert v == {"year": "2004", "make": "Nissan", "model": "SENTRA", "displacement": "1.8"}


def test_prompt_contains_rubric_verbatim_and_the_answer():
    rubric = (ROOT / "eval/h2/rubric.md").read_text(encoding="utf-8")
    item = {"item_id": "x", "set": "coded", "vehicle": {"year": "2004", "make": "Nissan"},
            "expected_specificity": ["2004 Nissan SENTRA"], "response_text": "ANSWER TEXT",
            "retrieval_hit": True}
    p = hj.build_prompt(item, rubric)
    assert rubric.strip() in p
    assert "ANSWER TEXT" in p and "2004 Nissan SENTRA" in p and "make: Nissan" in p


@pytest.mark.parametrize("text,expected", [
    ('{"scores": [1, 0, 1, 1, 0], "reasons": ["a","b","c","d","e"]}', [1, 0, 1, 1, 0]),
    ('Here you go:\n```json\n{"scores": [0,0,0,0,1], "reasons": []}\n```', [0, 0, 0, 0, 1]),
    ('{"scores": [1, 0, 1, 1]}', None),
    ('{"scores": [1, 0, 2, 1, 0]}', None),
    ("no json at all", None),
])
def test_parse_judgment(text, expected):
    assert hj.parse_judgment(text) == expected


def test_item_three_is_zero_without_retrieval():
    assert hj.final_scores([1, 1, 1, 1, 1], retrieval_hit=False) == [1, 1, 0, 1, 1]
    assert hj.final_scores([1, 1, 1, 1, 1], retrieval_hit=True) == [1, 1, 1, 1, 1]


def test_aggregate_means_pairs_and_failures():
    key = {"a": {"arm": "ft", "case_id": "EV-1"}, "b": {"arm": "rule_based", "case_id": "EV-1"},
           "c": {"arm": "ft", "case_id": "EV-2"}, "d": {"arm": "rule_based", "case_id": "EV-2"},
           "e": {"arm": "ft", "case_id": "CL-1"}}
    sets = {"a": "coded", "b": "coded", "c": "coded", "d": "coded", "e": "codeless"}
    judged = [{"item_id": "a", "ok": True, "final": [1, 1, 1, 1, 1]},
              {"item_id": "b", "ok": True, "final": [0, 0, 0, 0, 0]},
              {"item_id": "c", "ok": True, "final": [1, 0, 0, 0, 1]},
              {"item_id": "d", "ok": True, "final": [1, 0, 0, 0, 0]},
              {"item_id": "e", "ok": False, "final": None}]
    r = hj.aggregate(judged, key, sets, comparisons=[("ft", "rule_based")], iters=500)
    assert r["means"]["coded"]["ft"]["mean"] == 3.5
    assert r["means"]["coded"]["rule_based"]["mean"] == 0.5
    assert r["paired"]["coded"]["ft_vs_rule_based"]["n_pairs"] == 2
    assert r["paired"]["coded"]["ft_vs_rule_based"]["mean_diff"] == 3.0
    assert r["failed"] == {"ft": 1}

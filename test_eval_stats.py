"""Offline tests for scripts/eval_stats.py: paired statistics and pre-registered secondary
splits (notes/decisions.md, "Results plan for 2026-11-09", rules 2 and 3)."""

import json
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "scripts"))

import eval_stats as es  # noqa: E402


def test_mcnemar_exact_known_values():
    assert es.mcnemar_exact(0, 0) == 1.0
    assert es.mcnemar_exact(10, 0) == pytest.approx(2 * 0.5 ** 10)
    assert es.mcnemar_exact(0, 10) == pytest.approx(2 * 0.5 ** 10)
    # b=3, c=5: two-sided exact binomial, n=8, k=min=3 -> 2 * P(X<=3) = 2 * 93/256
    assert es.mcnemar_exact(3, 5) == pytest.approx(2 * 93 / 256)
    assert es.mcnemar_exact(4, 4) == 1.0


def test_discordant_counts():
    a = [True, True, False, False, True]
    b = [True, False, True, False, False]
    assert es.discordant(a, b) == (2, 1)


def test_bootstrap_is_deterministic_and_brackets_the_mean():
    xs = [1.0] * 30 + [0.0] * 70
    stat = lambda idx: sum(xs[i] for i in idx) / len(idx)  # noqa: E731
    lo1, hi1 = es.bootstrap_ci(len(xs), stat, iters=2000, seed=7)
    lo2, hi2 = es.bootstrap_ci(len(xs), stat, iters=2000, seed=7)
    assert (lo1, hi1) == (lo2, hi2)
    assert lo1 < 0.30 < hi1
    assert 0.15 < lo1 and hi1 < 0.45


def test_macro_f1_matches_eval_score_prf():
    import eval_score
    labels = ["a", "b", "c"]
    truth = [{"a"}, {"b"}, {"c"}, {"a", "b"}]
    pred = [{"a"}, {"c"}, set(), {"b"}]
    _, macro = eval_score.prf(truth, pred, labels)
    assert es.macro_f1(truth, pred, labels, range(4)) == pytest.approx(macro, abs=1e-4)


def test_seen_platforms_come_from_vehicle_lines():
    prompts = ["[VEHICLE INFO]\nVEHICLE: 2017 Acura MDX\n...",
               "x\nVEHICLE: 2012 Ford F-150\n", "no vehicle line"]
    assert es.seen_platforms(prompts) == {("acura", "mdx"), ("ford", "f-150")}


def test_rule_based_recompute_matches_committed_scores():
    """Per-case recompute must reproduce the committed scorer's macro-F1 and H4 exactly."""
    arm = es.load_arm("rulebased-2026-09-26", rule_based=True)
    committed = json.loads((ROOT / "eval/runs/rulebased-2026-09-26/scores.json").read_text())
    assert es.macro_f1(arm["truth"], arm["pred"], arm["labels"], range(len(arm["truth"]))) \
        == pytest.approx(committed["h1"]["macro_f1"], abs=1e-4)
    assert sum(arm["top1"]) / len(arm["top1"]) == pytest.approx(committed["h1"]["top1_accuracy"], abs=1e-4)
    assert sum(arm["h4"]) / len(arm["h4"]) == pytest.approx(committed["h4"]["hit_rate"], abs=1e-4)
    assert len(arm["case_ids"]) == 102 and len(arm["h4"]) == 30
    assert set(arm["case_type"]) == {"reconstructed", "synthetic"}

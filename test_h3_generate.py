"""Offline tests for scripts/h3_generate.py: run-id reuse refused, wrong serving refused,
answers and run_meta written, bad calls reported. No network: eval_run helpers are stubbed."""

import json
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "scripts"))

import h3_generate as h3  # noqa: E402

ITEMS = [{"case_id": "H3-1", "payload": {"vehicle": {"year": "2004"}}},
         {"case_id": "H3-2", "payload": {"vehicle": {"year": "2011"}}}]


@pytest.fixture
def h3dir(tmp_path, monkeypatch):
    (tmp_path / "scenarios.json").write_text(json.dumps({"items": ITEMS}), encoding="utf-8")
    monkeypatch.setattr(h3, "H3", tmp_path)
    er = h3.eval_run
    monkeypatch.setattr(er, "serving_condition", lambda c, u: ({"model": "cleardrive-qwen-ft"}, {"ok": True}))
    monkeypatch.setattr(er, "check_condition", lambda s, m, t: [])
    monkeypatch.setattr(er, "request_body", lambda item: item["payload"])
    monkeypatch.setattr(er, "post_with_retry",
                        lambda client, url, body, timeout: (200, {"finish_reason": "stop", "echo": body}, None, 1.0))
    monkeypatch.setattr(sys, "argv", ["h3_generate.py", "--run-id", "r1"])
    return tmp_path


def test_writes_one_answer_per_scenario_and_meta(h3dir):
    with pytest.raises(SystemExit) as e:
        h3.main()
    assert e.value.code == 0
    out = h3dir / "answers" / "r1"
    assert sorted(p.name for p in out.iterdir()) == ["H3-1.json", "H3-2.json", "run_meta.json"]
    meta = json.loads((out / "run_meta.json").read_text(encoding="utf-8"))
    assert [c["case_id"] for c in meta["calls"]] == ["warmup", "H3-1", "H3-2"]
    assert json.loads((out / "H3-1.json").read_text(encoding="utf-8"))["echo"] == ITEMS[0]["payload"]


def test_refuses_a_used_run_id(h3dir):
    (h3dir / "answers" / "r1").mkdir(parents=True)
    with pytest.raises(SystemExit) as e:
        h3.main()
    assert "used once" in str(e.value.code)


def test_refuses_wrong_serving_condition(h3dir, monkeypatch):
    monkeypatch.setattr(h3.eval_run, "check_condition", lambda s, m, t: ["model is base"])
    with pytest.raises(SystemExit) as e:
        h3.main()
    assert "REFUSING TO RUN" in str(e.value.code)
    assert not (h3dir / "answers" / "r1").exists()


def test_truncated_call_is_reported(h3dir, monkeypatch):
    monkeypatch.setattr(h3.eval_run, "post_with_retry",
                        lambda client, url, body, timeout: (200, {"finish_reason": "length"}, None, 1.0))
    with pytest.raises(SystemExit) as e:
        h3.main()
    assert "PROBLEM CALLS" in str(e.value.code)

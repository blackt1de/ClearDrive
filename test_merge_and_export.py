"""Offline test for ml/merge_and_export.py's GGUF lookup. Unsloth's save_pretrained_gguf
writes the GGUF to a sibling "<work>_gguf" directory, not to <work> itself (seen in the
2026-11-05 export), so the lookup must search both."""

import importlib.util
import os
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("merge_and_export", ROOT / "ml/merge_and_export.py")
mae = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(mae)


def _touch(p: Path, mtime: float) -> Path:
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_bytes(b"gguf")
    os.utime(p, (mtime, mtime))
    return p


def test_finds_q4_in_unsloth_sibling_dir(tmp_path):
    work = tmp_path / "cleardrive-qwen-gguf"
    work.mkdir()
    got = _touch(tmp_path / "cleardrive-qwen-gguf_gguf" / "qwen3-14b.Q4_K_M.gguf", time.time())
    assert mae.find_q4_gguf(work) == got


def test_finds_q4_in_work_dir_and_skips_other_quants(tmp_path):
    work = tmp_path / "w"
    now = time.time()
    _touch(work / "m.BF16.gguf", now)
    q4 = _touch(work / "sub" / "m.Q4_K_M.gguf", now - 10)
    assert mae.find_q4_gguf(work) == q4


def test_newest_q4_wins_and_none_when_absent(tmp_path):
    work = tmp_path / "w"
    work.mkdir()
    assert mae.find_q4_gguf(work) is None
    now = time.time()
    _touch(work / "old.Q4_K_M.gguf", now - 100)
    new = _touch(tmp_path / "w_gguf" / "new.q4_k_m.gguf", now)
    assert mae.find_q4_gguf(work) == new

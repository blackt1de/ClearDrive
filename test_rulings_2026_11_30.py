"""Rulings of 2026-11-30: prompt fixes and no invented live data."""
import asyncio
from unittest.mock import patch

import main
import vehicle_data as vd


def _vehicle_line(full_name, trim):
    async def vehicle(_id):
        return {"year": "2025", "make": "Audi", "model": "A4", "full_name": full_name, "engine": "2.0L I4"}

    prompts = []

    async def ask(prompt, model=None):
        prompts.append(prompt)
        return "SAFETY LEVEL: SAFE\nWHAT'S HAPPENING:\nx"

    async def retrieval(*a, **k):
        return '<retrieved_context source="none">\nNONE\n</retrieved_context>', []

    async def image(*a, **k):
        return {}

    with patch.object(main, "get_vehicle_by_id", vehicle), patch.object(main, "ask_ollama", ask), \
            patch.object(main, "build_retrieval_block", retrieval), patch.object(main, "get_vehicle_image", image), \
            patch.object(main, "log_scan", lambda *a, **k: -1), patch.object(main, "log_research_scan", lambda *a, **k: None):
        asyncio.run(main.interpret(main.InterpretRequest(vehicle_id="x", trim=trim, client_codes=["P0420"])))
    return next(line for line in prompts[0].splitlines() if line.startswith("- Exact vehicle:"))


def test_trim_is_not_repeated():
    assert _vehicle_line("2025 Audi A4 Prestige", "Prestige").endswith("A4 Prestige")
    assert "Prestige Prestige" not in _vehicle_line("2025 Audi A4 Prestige", "prestige")


def test_trim_is_still_added_when_missing():
    assert _vehicle_line("2025 Audi A4", "Prestige").endswith("A4 Prestige")
    assert _vehicle_line("2025 Audi RS4", "S4").endswith("RS4 S4")


def test_live_request_without_adapter_is_an_error():
    class Reader:
        port = None
        def is_connected(self):
            return False

    with patch.object(main, "get_reader", lambda: Reader()), patch.object(main, "connect_obd", lambda port=None: False), \
            patch.object(main, "get_mock_snapshot", side_effect=AssertionError("invented a scan")):
        out = asyncio.run(main.interpret(main.InterpretRequest(vehicle_id="x", use_live_obd=True)))
    assert out["error_code"] == "no_adapter"
    assert "codes" not in out and "safety_level" not in out


def test_safety_code_approvals_are_recorded():
    import sourced_codes
    for code in ("P0524", "P0217"):
        assert "Austin" in sourced_codes.SAFETY_CODES[code]["verified_by"]


def test_trims_cache_was_invalidated():
    assert vd.TRIMS_CACHE_VERSION >= 10

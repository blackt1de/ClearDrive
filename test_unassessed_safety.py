"""An unassessed vehicle is never presented as safe. Offline: no model, no network.

Run: .venv/bin/python -m pytest -q test_unassessed_safety.py
"""

import asyncio
import json
from unittest.mock import patch

import pytest

import diagnostics
import dtc_definitions
import main
import obd_reader
from schemas import DTCCode, OBDSnapshot


def _phone(*codes, **kw):
    """What the iOS Bluetooth path sends: codes, RPM, speed, coolant. Nothing else."""
    kw = {"rpm": 720, "speed_mph": 0, "coolant_temp_f": 195, **kw}
    return OBDSnapshot(dtc_codes=[DTCCode(code=c, description="") for c in codes], **kw)


def _verdict(snap):
    return diagnostics.compute_safety(diagnostics.analyze(snap), snap)


def _interpret(model_text="SUMMARY:\nAll good.", **request):
    prompts, rows = [], []
    async def fake_model(prompt, model=None):
        prompts.append(prompt)
        return model_text
    async def no_retrieval(*a, **k):
        return '<retrieved_context source="none">\nNONE\n</retrieved_context>', []
    async def vehicle(vehicle_id):
        return {"year": "2016", "make": "Test", "model": "Car", "full_name": "2016 Test Car",
                "engine": "", "fuel_type": "", "transmission": "", "drive": "", **request.pop("_v", {})}
    async def nothing(*a, **k):
        return {}
    request.setdefault("vehicle_id", "x")
    with patch.object(main, "ask_ollama", fake_model), \
         patch.object(main, "build_retrieval_block", no_retrieval), \
         patch.object(main, "get_vehicle_by_id", vehicle), \
         patch.object(main, "get_vehicle_image", nothing), \
         patch.object(main, "decode_obd_codes_batch", nothing), \
         patch.object(main, "log_scan", lambda *a, **k: rows.append(a) or -1), \
         patch.object(main, "log_research_scan", lambda **k: -1):
        r = asyncio.run(main.interpret(main.InterpretRequest(**{k: v for k, v in request.items() if k != "_v"})))
    return r, prompts, rows


# --- 1. codes whose definition is itself urgent, and codes nobody assessed ---

@pytest.mark.parametrize("code", ["P0524", "P0217"])
def test_do_not_drive_by_definition_is_stop_on_the_phone_payload(code):
    v = _verdict(_phone(code))
    assert v.verdict == diagnostics.VERDICT_STOP
    assert v.basis == "structural"
    assert any(r.rule_id == "code_definition" and r.raises_to == "stop_driving" for r in v.reasons)


def test_do_not_drive_by_definition_stands_without_any_measurement():
    v = _verdict(_phone("P0524", rpm=None, speed_mph=None, coolant_temp_f=None))
    assert v.verdict == diagnostics.VERDICT_STOP


def test_p0524_has_a_definition_and_says_where_it_came_from():
    r = dtc_definitions.resolve("P0524")
    assert r["description"] == "Engine Oil Pressure Too Low"
    assert r["tier"] == dtc_definitions.TIER_STANDARDIZED
    assert "RD17-024" in r["source"]
    assert "Not checked against the SAE J2012" in r["caveat"]


@pytest.mark.parametrize("code", ["P0298", "P2106", "P0AA6"])
def test_standardized_code_we_cannot_define_is_not_ok(code):
    assert dtc_definitions.resolve(code)["tier"] == dtc_definitions.TIER_STRUCTURAL
    v = _verdict(_phone(code))
    assert v.verdict == diagnostics.VERDICT_INSUFFICIENT
    assert any(r.rule_id == "unassessed_codes" and code in r.statement for r in v.reasons)


@pytest.mark.parametrize("code", ["B0001", "C0110", "C1234", "U0121", "U0151"])
def test_body_chassis_and_network_codes_are_not_ok(code):
    """Airbag, ABS, lost-communication: the payload only measures the engine."""
    assert _verdict(_phone(code)).verdict == diagnostics.VERDICT_INSUFFICIENT


def test_a_rule_that_crashed_is_not_ok():
    def boom(snapshot, result, ctx):
        raise RuntimeError("x")
    with patch.object(diagnostics, "RULES", [boom]):
        assert _verdict(_phone("P0442")).verdict == diagnostics.VERDICT_INSUFFICIENT


@pytest.mark.parametrize("code", ["P0442", "P0113"])
def test_defined_engine_codes_keep_their_verdict(code):
    assert _verdict(_phone(code)).verdict == diagnostics.VERDICT_OK


def test_every_safety_code_entry_carries_provenance(tmp_path):
    import sourced_codes
    for code, e in sourced_codes.SAFETY_CODES.items():
        assert e["source"] and e["verified_by"] and e["verified_at"], code
        assert all(s["url"].startswith("https://") for s in e["source"]), code
    bad = tmp_path / "x.json"
    bad.write_text(json.dumps({"codes": [{"code": "P9999", "definition": "d", "raises_to": "stop_driving",
                                          "statement": "s", "source": [], "verified_by": "a",
                                          "verified_at": "b"}]}))
    with pytest.raises(ValueError, match="source"):
        sourced_codes.load(bad)


# --- 2. paths that could show an unassessed vehicle as safe -------------------

@pytest.mark.parametrize("text,label", [
    ("UNKNOWN", "UNKNOWN"), ("SAFE", "SAFE"), ("CAUTION", "CAUTION"), ("STOP", "STOP"),
    ("INSUFFICIENT DATA", "UNKNOWN"), ("UNSAFE", "UNKNOWN"), ("banana", "UNKNOWN")])
def test_parse_guidance_never_turns_an_unrecognised_label_into_safe(text, label):
    assert main.parse_guidance(f"SAFETY LEVEL: {text}")["safety_level"] == label
    assert main.parse_guidance(f"SAFETY LEVEL: {text}\nWHAT'S HAPPENING:\nx")["safety_level"] == label


def test_client_says_codes_were_not_read():
    r, prompts, rows = _interpret(client_codes=[], client_codes_read=False,
                                  client_rpm=700, client_speed=0, client_coolant_temp=195)
    assert r["safety_level"] == "UNKNOWN"
    assert r["safety"]["reasons"][-1]["rule"] == "codes_not_read"
    assert "could not be read" in r["dont_panic"] and "running fine" not in r["dont_panic"]
    assert prompts == []          # the no-codes prompt tells the model none were found
    assert rows[0][1] == "UNKNOWN"


def test_old_clients_that_do_not_send_the_flag_are_unchanged():
    r, prompts, _ = _interpret(client_codes=[], client_rpm=700, client_speed=0, client_coolant_temp=195)
    assert r["safety_level"] == "SAFE" and len(prompts) == 1


def test_no_codes_but_overheating_does_not_say_running_fine():
    r, _, _ = _interpret(client_codes=[], client_rpm=700, client_speed=0, client_coolant_temp=250)
    assert r["safety_level"] == "STOP"
    assert r["dont_panic"].startswith("Coolant is above")


@pytest.mark.parametrize("response", ["null", "raises", "disconnected"])
def test_a_failed_server_side_code_read_is_not_no_codes(response):
    class Conn:
        def is_connected(self): return response != "disconnected"
        def query(self, cmd):
            if response == "raises":
                raise OSError("bus")
            return type("R", (), {"is_null": lambda self: True})()
    reader = obd_reader.OBDReader()
    reader.connection = Conn()
    snap = reader.read_snapshot()
    assert snap.codes_read is False
    assert _verdict(snap).verdict == diagnostics.VERDICT_INSUFFICIENT


def test_codes_read_never_enters_a_dumped_payload():
    assert "codes_read" not in OBDSnapshot().model_dump(mode="json")

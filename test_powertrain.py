"""Fuel and powertrain are two facts. Offline.

The records are trimmed copies of CarsXE responses in the local trims cache (2024).
Run: .venv/bin/python -m pytest -q test_powertrain.py
"""

import pytest

import main
import vehicle_data
from test_unassessed_safety import _interpret


def _raw(engine, fuel, name="Prestige 4dr Sedan AWD (2.0L 4cyl Turbo 7AM)"):
    return {"name": name, "features": {"standard": [
        {"category": "Fuel", "features": [{"name": "Fuel type", "value": fuel}]},
        {"category": "Engine", "features": [{"name": "Base engine type", "value": engine}]}]}}


@pytest.mark.parametrize("engine,fuel,expected", [
    ("mild hybrid", "premium unleaded (required)", ("Premium", "mild_hybrid")),     # 2024 A4
    ("plug-in hybrid", "premium unleaded (required)", ("Premium", "plug_in_hybrid")),  # 2024 Q5 55 TFSI e
    ("gas", "regular unleaded", ("Regular", "combustion")),                         # 2024 Q5 40 TFSI
    ("hybrid", "regular unleaded", ("Regular", "hybrid")),
    ("electric", "electric fuel system", ("Electric", "electric")),
    ("diesel", "diesel fuel", ("Diesel", "combustion")),
    ("gas", "", (None, "combustion")),
    ("", "", (None, None)),
])
def test_powertrain_facts(engine, fuel, expected):
    f = vehicle_data.powertrain_facts(_raw(engine, fuel))
    assert (f["fuel"], f["powertrain"]) == expected


def test_no_record_is_unknown_not_a_default():
    assert vehicle_data.powertrain_facts({}) == {"fuel": None, "powertrain": None}


def _scan(**vehicle):
    return _interpret(client_codes=[], client_rpm=700, client_speed=0, client_coolant_temp=195, _v=vehicle)


def test_mild_hybrid_is_not_badged_and_keeps_the_old_fields():
    r, prompts, _ = _scan(fuel_type="Hybrid", fuel="Premium", powertrain="mild_hybrid")
    assert (r["hybrid"], r["fuel"], r["powertrain"]) == (False, "Premium", "mild_hybrid")
    assert r["fuel_type"] == "Hybrid"                    # unchanged for older clients
    assert "Fuel Type: Hybrid" in prompts[0]             # prompt bytes unchanged


@pytest.mark.parametrize("powertrain", ["hybrid", "plug_in_hybrid", None])
def test_full_hybrids_and_vehicles_without_the_new_fields_keep_the_badge(powertrain):
    r, _, _ = _scan(fuel_type="Hybrid", powertrain=powertrain)
    assert r["hybrid"] is True

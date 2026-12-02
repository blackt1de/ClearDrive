"""Trouble codes whose definition alone decides how urgent they are.

The codes live in data/safety_codes.json with their sources, not in conditionals.
A missing or malformed file stops the import: silently losing it would put an
engine with no oil pressure back to SAFE.
"""

import json
from pathlib import Path

SAFETY_CODES_FILE = Path(__file__).parent / "data" / "safety_codes.json"
_LEVELS = {"caution", "stop_driving"}
_REQUIRED = ("code", "definition", "raises_to", "statement", "source", "verified_by", "verified_at")


def load(path: Path = SAFETY_CODES_FILE) -> dict:
    """{code: entry}. Raises ValueError on an entry with no provenance or an unknown level."""
    entries = {}
    for e in json.loads(path.read_text(encoding="utf-8"))["codes"]:
        absent = [k for k in _REQUIRED if not e.get(k)]
        if absent:
            raise ValueError(f"{path.name}: {e.get('code')} is missing {', '.join(absent)}")
        if e["raises_to"] not in _LEVELS:
            raise ValueError(f"{path.name}: {e['code']} raises_to {e['raises_to']!r} is not one of {sorted(_LEVELS)}")
        entries[e["code"].upper()] = e
    return entries


SAFETY_CODES = load()

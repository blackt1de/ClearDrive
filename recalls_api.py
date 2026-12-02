"""GET /recalls: manufacturer recalls NHTSA has issued for a make, model and model year.

Contract (plan M6, additive):
    {status: "ok" | "unavailable", source, retrieved_at, count, results}

- NHTSA recalls are per model year, not per VIN. This endpoint never says anything
  about one car.
- `ok` means NHTSA answered with a well-formed list, which may be empty.
- Anything else (network failure, timeout, non-200, bad JSON, unexpected shape) is
  `unavailable` with `results` null. A failure is never reported as an empty `ok`.
- NHTSA's 400 with an empty list is `unavailable` with reason `none_under_this_name`.
- Records are passed through untouched and untruncated.
- Own fetch on purpose: knowledge.search_nhtsa_recalls returns [] on failure and cuts
  to 5, which would turn a failure into "none issued".
- main.py only includes the router. Nothing here is used in any prompt.
"""
from __future__ import annotations

import re
import time
from datetime import datetime, timezone
from typing import Any, Dict, Optional, Tuple

import httpx
from fastapi import APIRouter, Query

NHTSA_RECALLS_URL = "https://api.nhtsa.gov/recalls/recallsByVehicle"
SOURCE = "NHTSA recalls by vehicle (api.nhtsa.gov)"
TIMEOUT_SECONDS = 8.0
CACHE_SECONDS = 600
CACHE_LIMIT = 256
NONE_UNDER_THIS_NAME = "none_under_this_name"

_NAME = r"^[A-Za-z0-9][A-Za-z0-9 .\-/&']{0,39}$"
_YEAR = r"^(19[89][0-9]|20[0-9]{2})$"

router = APIRouter()

# Tests set this to an httpx.MockTransport. None means the real network.
_transport: Optional[httpx.AsyncBaseTransport] = None
_cache: Dict[Tuple[str, str, str], Tuple[float, dict]] = {}


def clear_cache() -> None:
    _cache.clear()


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def _unavailable(reason: str) -> dict:
    return {
        "status": "unavailable",
        "source": SOURCE,
        "retrieved_at": _now_iso(),
        "count": None,
        "results": None,
        "reason": reason,
    }


def _is_empty_list(response: httpx.Response) -> bool:
    try:
        body = response.json()
    except ValueError:
        return False
    if not isinstance(body, dict):
        return False
    count = body.get("Count", body.get("count"))
    return type(count) is int and count == 0 and body.get("results") == []


async def _fetch(make: str, model: str, year: str) -> dict:
    try:
        async with httpx.AsyncClient(
            timeout=TIMEOUT_SECONDS, transport=_transport, follow_redirects=False
        ) as client:
            response = await client.get(
                NHTSA_RECALLS_URL,
                params={"make": make, "model": model, "modelYear": year},
            )
    except httpx.TimeoutException:
        return _unavailable("timeout")
    except Exception:
        return _unavailable("network")

    if response.status_code == 400 and _is_empty_list(response):
        # NHTSA answers 400 with a well-formed empty list both for a name it does not
        # know and for a real car with none filed under that exact name, so it is
        # neither "none issued" nor a failure to reach NHTSA.
        return _unavailable(NONE_UNDER_THIS_NAME)
    if response.status_code != 200:
        return _unavailable("http_error")
    try:
        body = response.json()
    except ValueError:
        return _unavailable("bad_json")
    if not isinstance(body, dict):
        return _unavailable("unexpected_shape")
    results = body.get("results")
    if not isinstance(results, list) or not all(isinstance(r, dict) for r in results):
        return _unavailable("unexpected_shape")

    return {
        "status": "ok",
        "source": SOURCE,
        "retrieved_at": _now_iso(),
        "count": len(results),
        "results": results,
    }


@router.get("/recalls")
async def get_recalls(
    make: str = Query(..., pattern=_NAME),
    model: str = Query(..., pattern=_NAME),
    year: str = Query(..., pattern=_YEAR),
) -> dict:
    key = (make.strip().lower(), model.strip().lower(), year)
    hit = _cache.get(key)
    if hit and time.monotonic() - hit[0] < CACHE_SECONDS:
        return hit[1]

    payload = await _fetch(make.strip(), model.strip(), year)
    # Only a real answer is remembered; a failure is retried on the next request.
    if payload["status"] == "ok":
        if len(_cache) >= CACHE_LIMIT:
            _cache.pop(next(iter(_cache)))
        _cache[key] = (time.monotonic(), payload)
    return payload

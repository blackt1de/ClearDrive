"""Tests for recalls_api. No network: every fetch goes to an httpx.MockTransport, and
real socket connects are blocked for the duration. Runs under pytest or unittest:
    python -m unittest test_recalls_api -v
All records below are SYNTHETIC test text, not real recalls.
"""
import pathlib
import socket
import unittest
from unittest import mock

import httpx
from fastapi import FastAPI
from fastapi.testclient import TestClient

import recalls_api

HERE = pathlib.Path(__file__).parent


def synthetic(n):
    return [
        {
            "NHTSACampaignNumber": "SYNTH-%03d" % i,
            "Component": "SYNTHETIC COMPONENT %d" % i,
            "Summary": "Synthetic summary %d. Not a real recall." % i,
            "Remedy": "Synthetic remedy %d." % i,
            "ReportReceivedDate": "01/01/2000",
        }
        for i in range(n)
    ]


class Double:
    """Counts requests and answers with a canned handler."""

    def __init__(self, handler):
        self.handler = handler
        self.requests = []

    def __call__(self, request):
        self.requests.append(request)
        return self.handler(request)


class RecallsApiTests(unittest.TestCase):
    def setUp(self):
        recalls_api.clear_cache()
        app = FastAPI()
        app.include_router(recalls_api.router)
        self.client = TestClient(app)
        guard = mock.patch.object(
            socket.socket, "connect", side_effect=AssertionError("real network call")
        )
        guard.start()
        self.addCleanup(guard.stop)
        self.addCleanup(setattr, recalls_api, "_transport", None)

    def use(self, handler):
        self.double = Double(handler)
        recalls_api._transport = httpx.MockTransport(self.double)

    def get(self, make="Testmake", model="Testmodel", year="2015"):
        return self.client.get("/recalls", params={"make": make, "model": model, "year": year})

    def assertUnavailable(self, body, reason):
        self.assertEqual(body["status"], "unavailable")
        self.assertIsNone(body["results"])
        self.assertIsNone(body["count"])
        self.assertEqual(body["reason"], reason)
        self.assertTrue(body["source"])
        self.assertTrue(body["retrieved_at"])

    # --- ok ---------------------------------------------------------------

    def test_ok_shape_and_query(self):
        self.use(lambda r: httpx.Response(200, json={"Count": 2, "results": synthetic(2)}))
        res = self.get()
        self.assertEqual(res.status_code, 200)
        body = res.json()
        self.assertEqual(body["status"], "ok")
        self.assertEqual(body["count"], 2)
        self.assertEqual(body["results"], synthetic(2))
        self.assertIn("nhtsa", body["source"].lower())
        self.assertRegex(body["retrieved_at"], r"^\d{4}-\d\d-\d\dT")
        sent = self.double.requests[0].url.params
        self.assertEqual(dict(sent), {"make": "Testmake", "model": "Testmodel", "modelYear": "2015"})

    def test_untruncated(self):
        self.use(lambda r: httpx.Response(200, json={"results": synthetic(12)}))
        body = self.get().json()
        self.assertEqual(body["count"], 12)
        self.assertEqual(len(body["results"]), 12)

    def test_empty_is_ok_only_when_nhtsa_answered(self):
        self.use(lambda r: httpx.Response(200, json={"Count": 0, "results": []}))
        body = self.get().json()
        self.assertEqual(body["status"], "ok")
        self.assertEqual(body["count"], 0)
        self.assertEqual(body["results"], [])

    # --- failures are never an empty ok ------------------------------------

    def test_timeout(self):
        def boom(request):
            raise httpx.ReadTimeout("slow", request=request)
        self.use(boom)
        self.assertUnavailable(self.get().json(), "timeout")

    def test_network_error(self):
        def boom(request):
            raise httpx.ConnectError("down", request=request)
        self.use(boom)
        self.assertUnavailable(self.get().json(), "network")

    def test_http_error(self):
        for code in (400, 404, 500, 503):
            recalls_api.clear_cache()
            self.use(lambda r, c=code: httpx.Response(c, json={"results": synthetic(1)}))
            self.assertUnavailable(self.get().json(), "http_error")

    def test_bad_json(self):
        self.use(lambda r: httpx.Response(200, content=b"<html>not json</html>"))
        self.assertUnavailable(self.get().json(), "bad_json")

    def test_unexpected_shapes(self):
        for payload in (
            [],
            "text",
            0,
            {},
            {"Count": 0},
            {"results": None},
            {"results": "none"},
            {"results": {"a": 1}},
            {"results": [1, 2]},
            {"results": [{"ok": 1}, "bad"]},
        ):
            recalls_api.clear_cache()
            self.use(lambda r, p=payload: httpx.Response(200, json=p))
            self.assertUnavailable(self.get().json(), "unexpected_shape")

    def test_400_with_an_empty_list_is_none_under_this_name(self):
        # As NHTSA answered on 2026-11-30 for an unknown model and for a real car.
        body = {"Count": 0, "Message": "Results returned successfully", "results": []}
        self.use(lambda r: httpx.Response(400, json=body))
        self.assertUnavailable(self.get().json(), "none_under_this_name")

    def test_400_that_is_anything_else_is_a_failure(self):
        for response in (
            httpx.Response(400, json={"Count": 1, "results": []}),
            httpx.Response(400, json={"Count": 0}),
            httpx.Response(400, json={"results": []}),
            httpx.Response(400, json={"Count": False, "results": []}),
            httpx.Response(400, json=[]),
            httpx.Response(400, text="Bad Request"),
        ):
            self.use(lambda r, answer=response: answer)
            self.assertUnavailable(self.get().json(), "http_error")

    def test_none_under_this_name_is_not_cached(self):
        self.use(lambda r: httpx.Response(400, json={"Count": 0, "results": []}))
        self.assertUnavailable(self.get().json(), "none_under_this_name")
        self.use(lambda r: httpx.Response(200, json={"results": synthetic(1)}))
        self.assertEqual(self.get().json()["status"], "ok")

    # --- cache --------------------------------------------------------------

    def test_cache_answers_repeat_without_second_fetch_and_keeps_time(self):
        self.use(lambda r: httpx.Response(200, json={"results": synthetic(1)}))
        first = self.get().json()
        second = self.get(make="TESTMAKE", model="testmodel").json()
        self.assertEqual(len(self.double.requests), 1)
        self.assertEqual(first["retrieved_at"], second["retrieved_at"])

    def test_cache_expires(self):
        self.use(lambda r: httpx.Response(200, json={"results": synthetic(1)}))
        self.get()
        with mock.patch.object(recalls_api.time, "monotonic",
                               return_value=recalls_api.time.monotonic() + recalls_api.CACHE_SECONDS + 1):
            self.get()
        self.assertEqual(len(self.double.requests), 2)

    def test_failure_is_not_cached(self):
        self.use(lambda r: httpx.Response(500))
        self.assertUnavailable(self.get().json(), "http_error")
        self.use(lambda r: httpx.Response(200, json={"results": synthetic(1)}))
        self.assertEqual(self.get().json()["status"], "ok")

    def test_different_year_is_a_different_entry(self):
        self.use(lambda r: httpx.Response(200, json={"results": synthetic(1)}))
        self.get(year="2015")
        self.get(year="2016")
        self.assertEqual(len(self.double.requests), 2)

    # --- input ----------------------------------------------------------------

    def test_invalid_input_rejected_before_any_fetch(self):
        self.use(lambda r: httpx.Response(200, json={"results": []}))
        bad = [
            dict(make="", model="X", year="2015"),
            dict(make="A" * 41, model="X", year="2015"),
            dict(make="a;b", model="X", year="2015"),
            dict(make="Test", model="<script>", year="2015"),
            dict(make="Test", model="X", year="15"),
            dict(make="Test", model="X", year="1850"),
            dict(make="Test", model="X", year="2015; drop"),
            dict(make="Test", model="X", year="abcd"),
        ]
        for params in bad:
            self.assertEqual(self.client.get("/recalls", params=params).status_code, 422, params)
        self.assertEqual(self.client.get("/recalls", params={"make": "T"}).status_code, 422)
        self.assertEqual(len(self.double.requests), 0)

    def test_ordinary_names_accepted(self):
        self.use(lambda r: httpx.Response(200, json={"results": []}))
        res = self.get(make="Mercedes-Benz", model="GLC 300", year="2019")
        self.assertEqual(res.json()["status"], "ok")

    # --- isolation -------------------------------------------------------------

    def test_only_the_router_is_used_and_never_in_prompts(self):
        for name in ("knowledge.py", "ollama_client.py", "diagnostics.py", "schemas.py"):
            path = HERE / name
            if path.exists():
                self.assertNotIn("recalls_api", path.read_text(), name)
        lines = [l.strip() for l in (HERE / "main.py").read_text().splitlines() if "recalls_api" in l]
        self.assertEqual(lines, ["import recalls_api", "app.include_router(recalls_api.router)"])

    def test_this_module_does_not_use_search_nhtsa_recalls(self):
        src = (HERE / "recalls_api.py").read_text()
        code = [l for l in src.splitlines() if not l.lstrip().startswith(("#", '"""', "-", "`"))]
        self.assertNotIn("import knowledge", "\n".join(code))
        self.assertNotIn("from knowledge", "\n".join(code))


if __name__ == "__main__":
    unittest.main()

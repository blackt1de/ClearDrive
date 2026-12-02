"""Stock image choice and the CarsXE fallback chain. Offline: the CarsXE call is stubbed.

Run: pytest test_vehicle_images.py
"""

import asyncio
from datetime import datetime, timedelta

import pytest

import vehicle_data as vd

YEAR, MAKE, MODEL = "2020", "Ford", "F-150"


def img(link, w=1024, h=768, mime="image/jpeg", **extra):
    return {"link": link, "width": w, "height": h, "mime": mime,
            "thumbnailLink": link + "?thumb", **extra}


GOOD = "https://img.example.com/2020-ford-f-150-xlt-front.jpg"


def pick(cands, year=YEAR, make=MAKE, model=MODEL, trim="", color=None):
    return vd.pick_best_image(cands, year, make, model, trim, color)


# --- the pure picker ---------------------------------------------------------

def test_good_candidate_is_picked():
    assert pick([img(GOOD)])["link"] == GOOD


def test_wrong_year_rejected():
    assert pick([img("https://img.example.com/2008-ford-f-150.jpg")]) is None


def test_near_year_accepted_only_when_no_exact():
    near = img("https://img.example.com/2019-ford-f-150.jpg", w=2000, h=1500)
    assert pick([near]) is near
    assert pick([near, img(GOOD)])["link"] == GOOD


def test_wrong_model_rejected():
    assert pick([img("https://img.example.com/2020-ford-mustang-gt.jpg")]) is None


def test_model_hyphen_and_space_variants_equal():
    assert pick([img("https://img.example.com/2020-ford-f150-xlt.jpg")])
    assert pick([img("https://img.example.com/2020_ford_f_150.jpg")])
    assert pick([img("https://img.example.com/2020-ford-f-150.jpg")], model="F150")
    assert pick([img("https://img.example.com/2020-toyota-land-cruiser.jpg")],
                make="Toyota", model="Land Cruiser")


def test_model_must_be_whole_word():
    assert pick([img("https://img.example.com/2020-ford-f-1500.jpg")]) is None
    assert pick([img("https://img.example.com/2020-ford-ranger.jpg")], model="Range") is None


def test_year_must_be_whole_word_and_present():
    assert pick([img("https://img.example.com/ford-f-150-xlt.jpg")]) is None        # no year named
    assert pick([img("https://img.example.com/12020-ford-f-150.jpg")]) is None


def test_missing_link_or_model_not_accepted_on_faith():
    assert pick([{"width": 1000, "height": 800}]) is None
    assert pick([img("https://img.example.com/2020/abc123.jpg")]) is None


@pytest.mark.parametrize("word", ["wheel", "rims", "tire", "interior", "grille", "headlight", "close-up", "engine-bay"])
def test_parts_photo_rejected(word):
    assert pick([img(f"https://img.example.com/2020-ford-f-150-{word}.jpg")]) is None


def test_trim_is_not_mistaken_for_rim():
    c = img("https://img.example.com/2020-ford-f-150-trim-level.jpg")
    assert pick([c]) is c
    assert pick([c], trim="Trim Line") is c


def test_cars_is_not_a_trim_match_for_rs():
    plain = img("https://img.example.com/2020-ford-f-150-cars.jpg", w=900)
    rs = img("https://img.example.com/2020-ford-f-150-rs.jpg", w=800)
    assert pick([plain, rs], trim="RS") is rs


def test_part_word_in_requested_trim_is_not_a_part_shot():
    c = img("https://img.example.com/2020-ford-f-150-wheel-edition.jpg")
    assert pick([c], trim="Wheel Edition") is c


def test_small_image_rejected():
    assert pick([img(GOOD, w=599)]) is None
    assert pick([img(GOOD, w=600, h=299)]) is None
    assert pick([img(GOOD, w=600, h=400)]) is not None
    assert pick([img(GOOD, w=0, h=0)]) is None


@pytest.mark.parametrize("host", ["sbacdn.com", "images.chromedata.com", "x.azurefd.net", "cdn-sba3.example.com"])
def test_blocked_host_rejected(host):
    assert pick([img(f"https://{host}/2020-ford-f-150.jpg")]) is None


def test_blocked_name_in_path_is_not_a_blocked_host():
    assert pick([img("https://ok.example.com/jdpower.com/2020-ford-f-150.jpg")])


def test_all_rejected_gives_none_not_first():
    cands = [img("https://img.example.com/2008-ford-f-150.jpg"),
             img("https://img.example.com/2020-ford-mustang.jpg"),
             img(GOOD, w=100, h=100)]
    assert pick(cands) is None
    assert pick([]) is None
    assert pick(None) is None


def test_preference_order():
    base = "https://img.example.com/%s.jpg"
    exact = img(base % "2020-ford-f-150", w=700)
    near_big = img(base % "2019-ford-f-150-xlt-blue", w=3000, h=2000, mime="image/png")
    assert pick([near_big, exact], trim="XLT", color="blue") is exact

    trim_hit = img(base % "2020-ford-f-150-xlt", w=700)
    color_hit = img(base % "2020-ford-f-150-blue", w=700)
    assert pick([exact, color_hit, trim_hit], trim="XLT", color="blue") is trim_hit
    assert pick([exact, color_hit], trim="XLT", color="blue") is color_hit

    png = img(base % "2020-ford-f-150-a", w=700, mime="image/png")
    assert pick([exact, png]) is png

    view = img(base % "2020-ford-f-150-front-three-quarter", w=700, mime="image/png")
    assert pick([png, view]) is view

    big = img(base % "2020-ford-f-150-b", w=1600, h=1000, mime="image/png")
    assert pick([view, big]) is view
    small = img(base % "2020-ford-f-150-c", w=700, mime="image/png")
    assert pick([small, big]) is big


def test_size_in_url_is_not_a_year():
    c = img("https://img.example.com/w-1920/2020-ford-f-150.jpg")
    assert pick([c], year="2020") is c
    assert pick([img("https://img.example.com/w-1920/ford-f-150.jpg")]) is None


# --- fallback chain, cache ---------------------------------------------------

@pytest.fixture
def env(tmp_path, monkeypatch):
    monkeypatch.setattr(vd, "CACHE_FILE", tmp_path / "vehicle_cache.json")
    calls = []

    class Env:
        script = []   # one entry per request: list of candidates, or an Exception

    async def fake(params, timeout):
        calls.append(dict(params))
        step = Env.script[len(calls) - 1] if len(calls) <= len(Env.script) else []
        if isinstance(step, Exception):
            raise step
        return step

    monkeypatch.setattr(vd, "_carsxe_image_request", fake)
    Env.calls = calls
    return Env


def run(**kw):
    args = dict(year=YEAR, make=MAKE, model=MODEL, trim="XLT", color="blue")
    args.update(kw)
    return asyncio.run(vd.get_vehicle_image(**args))


def shape(p):
    return (p.get("trim"), p.get("color"), p.get("transparent"))


def test_chain_order_and_all_four_steps(env):
    env.script = [[], [], [], []]
    assert run() == {}
    assert [shape(p) for p in env.calls] == [
        ("XLT", "blue", "true"), ("XLT", None, "true"), (None, None, "true"), (None, None, None)]
    assert all(p["year"] == YEAR and p["model"] == MODEL for p in env.calls)


def test_chain_stops_at_first_acceptable(env):
    env.script = [[img("https://img.example.com/2008-ford-f-150.jpg")], [img(GOOD)], [img(GOOD)]]
    out = run()
    assert out["url"] == GOOD and out["thumbnail"] == GOOD + "?thumb"
    assert set(out) == {"url", "width", "height", "thumbnail", "cached_at"}
    assert len(env.calls) == 2


def test_request_error_moves_to_next_step(env):
    env.script = [RuntimeError("HTTP 500"), asyncio.TimeoutError(), [img(GOOD)]]
    assert run()["url"] == GOOD
    assert len(env.calls) == 3


def test_duplicate_steps_skipped(env):
    env.script = [[], [], [], []]
    run(trim="XLT", color=None)
    assert [shape(p) for p in env.calls] == [("XLT", None, "true"), (None, None, "true"), (None, None, None)]
    env.calls.clear()
    run(trim="", color=None, model="Other")
    assert [shape(p) for p in env.calls] == [(None, None, "true"), (None, None, None)]


def test_never_returns_first_image_when_all_rejected(env):
    env.script = [[img("https://img.example.com/2008-ford-mustang.jpg")]] * 4
    assert run() == {}


def test_negative_result_cached_for_a_day(env):
    env.script = [[], [], [], []]
    assert run() == {}
    assert len(env.calls) == 4
    assert run() == {}
    assert len(env.calls) == 4          # served from the negative cache, no new requests


def test_negative_cache_expires(env):
    env.script = [[]] * 8
    run()
    cache = vd.load_cache()
    key = next(iter(cache["images"]))
    assert cache["images"][key]["none"] is True
    cache["images"][key]["cached_at"] = (datetime.now() - timedelta(hours=25)).isoformat()
    vd.save_cache(cache)
    run()
    assert len(env.calls) == 8
    cache["images"][key]["cached_at"] = (datetime.now() - timedelta(hours=23)).isoformat()
    vd.save_cache(cache)
    run()
    assert len(env.calls) == 8


def test_all_errors_not_cached(env):
    env.script = [RuntimeError("x")] * 8
    assert run() == {}
    assert len(env.calls) == 4
    assert vd.load_cache().get("images", {}) == {}
    run()
    assert len(env.calls) == 8


def test_mixed_error_and_empty_not_cached(env):
    env.script = [RuntimeError("x"), [], [], []]
    run()
    assert vd.load_cache().get("images", {}) == {}


def test_time_limit_cuts_chain_and_is_not_cached(env, monkeypatch):
    clock = [0.0]
    monkeypatch.setattr(vd, "_monotonic", lambda: clock[0])

    async def slow(params, timeout):
        env.calls.append(dict(params))
        clock[0] += 7.0
        return []

    monkeypatch.setattr(vd, "_carsxe_image_request", slow)
    assert run() == {}
    assert len(env.calls) == 2           # 7s + 7s passes the 12s budget
    assert vd.load_cache().get("images", {}) == {}


def test_success_cached_and_reused(env):
    env.script = [[img(GOOD)]]
    first = run()
    second = run()
    assert first["url"] == second["url"] and len(env.calls) == 1


def test_negative_entry_never_returned_as_success(env):
    env.script = [[], [], [], []]
    run()
    assert run() == {}


def _link(name):
    return [{"link": f"https://example.com/{name}.png", "width": 1791, "height": 727, "mime": "image/png"}]


def _ok(name, *want):
    return vd.pick_best_image(_link(name), *want) is not None


def test_owner_standard_a4_photo_is_accepted():
    assert _ok("kbb/base/evox/CP/53318/2025-Audi-A4-front_53318_032_1791x727_2D2D_cropped",
               "2025", "Audi", "A4", "Prestige", "Navarra Blue Metallic")


def test_sibling_models_are_rejected():
    assert not _ok("2025-Audi-A4-allroad-front", "2025", "Audi", "A4", "", "")
    assert _ok("2025-Audi-A4-allroad-front", "2025", "Audi", "A4 allroad", "", "")
    assert not _ok("2014-toyota-land-cruiser-prado", "2014", "Toyota", "Land Cruiser", "", "")
    assert not _ok("2017-Ford-F-150-Raptor", "2017", "Ford", "F-150", "XLT", "")
    assert _ok("2017-Ford-F-150-Raptor", "2017", "Ford", "F-150", "Raptor", "")


def test_another_make_is_rejected():
    assert not _ok("2012-bmw-accord", "2012", "Honda", "Accord", "", "")
    assert _ok("2012-honda-accord", "2012", "Honda", "Accord", "", "")
    assert _ok("2014-chevy-silverado-1500", "2014", "Chevrolet", "Silverado 1500", "LT", "")
    assert _ok("2015-mercedes-benz-glc-300", "2015", "Mercedes-Benz", "GLC 300", "", "")
    assert _ok("2012-accord", "2012", "Honda", "Accord", "", "")


def test_a_year_is_the_most_it_may_differ():
    assert _ok("2015-Ford-F-150", "2014", "Ford", "F-150", "", "")
    assert not _ok("2017-Ford-F-150", "2014", "Ford", "F-150", "", "")

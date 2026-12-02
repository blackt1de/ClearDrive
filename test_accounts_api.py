"""Accounts: what is let in, what is kept, and that nothing else is. Network is never used."""

import base64
import concurrent.futures
import hashlib
import json
import logging
import os
import secrets
import sqlite3

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

import accounts_api as api

ISSUER = "https://issuer.test"
AUDIENCE = "com.example.app"
KID = "key-1"
SUBJECT = "001234.abcdef0123456789.0001"
EMAIL = "someone@example.test"


# ---------------------------------------------------------------- test-only RSA

def is_prime(n, rounds=24):
    if any(n % p == 0 for p in (2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37)):
        return False
    d, r = n - 1, 0
    while d % 2 == 0:
        d, r = d // 2, r + 1
    for _ in range(rounds):
        x = pow(secrets.randbelow(n - 3) + 2, d, n)
        if x in (1, n - 1):
            continue
        for _ in range(r - 1):
            x = x * x % n
            if x == n - 1:
                break
        else:
            return False
    return True


def prime(bits, e):
    while True:
        p = secrets.randbits(bits) | (3 << bits - 2) | 1
        if p % e != 1 and is_prime(p):
            return p


class Key:
    """For these tests only: plain, slow and not constant time."""

    def __init__(self, bits=2048, e=65537):
        self.e = e
        while True:
            p, q = prime(bits // 2, e), prime(bits // 2, e)
            self.n = p * q
            if p != q and self.n.bit_length() == bits:
                break
        self.d = pow(e, -1, (p - 1) * (q - 1))
        self.size = (bits + 7) // 8

    def raw(self, block):
        return pow(int.from_bytes(block, "big"), self.d, self.n).to_bytes(self.size, "big")

    def padded(self, message, prefix=api.SHA256_PREFIX, hashed=None):
        tail = b"\x00" + prefix + (hashed or hashlib.sha256(message).digest())
        return b"\x00\x01" + b"\xff" * (self.size - 2 - len(tail)) + tail

    def sign(self, message):
        return self.raw(self.padded(message))

    def jwk(self, kid=KID, **changes):
        entry = {"kty": "RSA", "kid": kid, "use": "sig", "alg": "RS256", "n": b64(number(self.n)), "e": b64(number(self.e))}
        entry.update(changes)
        return entry


def number(value):
    return value.to_bytes((value.bit_length() + 7) // 8, "big")


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


KEY = Key()
OTHER = Key()


# ---------------------------------------------------------------- fixtures

@pytest.fixture(autouse=True)
def world(monkeypatch, tmp_path):
    monkeypatch.setenv("ACCOUNTS_APPLE_ISSUER", ISSUER)
    monkeypatch.setenv("ACCOUNTS_APPLE_JWKS_URL", "https://issuer.test/keys")
    monkeypatch.setenv("ACCOUNTS_APPLE_AUDIENCE", AUDIENCE)
    monkeypatch.setenv("ACCOUNTS_SECRET", "s" * 40)
    monkeypatch.setenv("ACCOUNTS_DB", str(tmp_path / "accounts.db"))
    api.limiter.clear()
    api.key_store.clear()
    state = {"jwks": {"keys": [KEY.jwk()]}, "fetches": 0, "fail": False, "db": str(tmp_path / "accounts.db")}

    def fetch(url):
        state["fetches"] += 1
        if state["fail"]:
            raise OSError("offline")
        return state["jwks"]

    monkeypatch.setattr(api, "fetch_jwks", fetch)
    return state


@pytest.fixture
def client():
    app = FastAPI()
    app.include_router(api.router)
    return TestClient(app)


def challenge(client):
    return client.post("/account/challenge").json()["challenge"]


def claims_for(challenge_, **changes):
    claims = {"iss": ISSUER, "aud": AUDIENCE, "sub": SUBJECT, "iat": api.now(), "exp": api.now() + 600,
              "nonce": hashlib.sha256(challenge_.encode()).hexdigest(), "nonce_supported": True, "email": EMAIL}
    claims.update(changes)
    return {name: value for name, value in claims.items() if value is not None}


def token(claims, key=KEY, header=None, signature=None, raw_header=None, raw_claims=None):
    head = raw_header if raw_header is not None else json.dumps(header or {"alg": "RS256", "kid": KID}).encode()
    body = raw_claims if raw_claims is not None else json.dumps(claims).encode()
    signed = f"{b64(head)}.{b64(body)}"
    made = key.sign(signed.encode()) if signature is None else signature(signed.encode())
    return f"{signed}.{b64(made)}"


def sign_in(client, nonce=None, claims=None, identity_token=None, **changes):
    nonce = nonce or challenge(client)
    made = identity_token or token(claims or claims_for(nonce, **changes))
    return client.post("/account/sign-in", json={"identity_token": made, "challenge": nonce})


def signed_in(client, subject=SUBJECT):
    answer = sign_in(client, sub=subject)
    assert answer.status_code == 200, answer.text
    return {"Authorization": "Bearer " + answer.json()["session"]}


def put(client, who, data=b"sealed", revision=None, **headers):
    match = {"If-Match": f'"{revision}"'} if revision else {"If-None-Match": "*"}
    return client.put("/account/backup", content=data, headers={**who, **match, **headers})


def rows(world, table):
    with sqlite3.connect(world["db"]) as connection:
        return connection.execute(f"SELECT * FROM {table}").fetchall()


def refused(answer, code=401, detail="bad_identity_token"):
    assert (answer.status_code, answer.json()["detail"]) == (code, detail)


# ---------------------------------------------------------------- off until set up

@pytest.mark.parametrize("name", ["ACCOUNTS_APPLE_ISSUER", "ACCOUNTS_APPLE_JWKS_URL", "ACCOUNTS_APPLE_AUDIENCE",
                                  "ACCOUNTS_SECRET", "ACCOUNTS_DB"])
@pytest.mark.parametrize("value", [None, "", "  "])
def test_every_route_is_off_when_a_setting_is_missing(client, monkeypatch, name, value):
    who = signed_in(client)
    monkeypatch.delenv(name) if value is None else monkeypatch.setenv(name, value)
    calls = [client.post("/account/challenge"), client.post("/account/sign-in", json={}), client.get("/account", headers=who),
             client.post("/account/sign-out", headers=who), put(client, who), client.get("/account/backup", headers=who),
             client.delete("/account/backup", headers=who), client.delete("/account", headers=who)]
    for answer in calls:
        refused(answer, 503, "accounts_off")


@pytest.mark.parametrize("name,value", [("ACCOUNTS_SECRET", "short"), ("ACCOUNTS_APPLE_JWKS_URL", "http://issuer.test/keys"),
                                        ("ACCOUNTS_DB", "/anywhere/cleardrive.db")])
def test_unsafe_settings_are_off(client, monkeypatch, name, value):
    monkeypatch.setenv(name, value)
    refused(client.post("/account/challenge"), 503, "accounts_off")


def test_a_scans_database_is_never_touched(client, world, monkeypatch, tmp_path):
    other = str(tmp_path / "renamed.db")
    with sqlite3.connect(other) as connection:
        connection.execute("CREATE TABLE scans (id INTEGER)")
    nonce = challenge(client)
    monkeypatch.setenv("ACCOUNTS_DB", other)
    refused(sign_in(client, nonce=nonce), 503, "accounts_off")
    with sqlite3.connect(other) as connection:
        assert [row[0] for row in connection.execute("SELECT name FROM sqlite_master")] == ["scans"]


def test_main_does_not_import_accounts():
    here = os.path.dirname(os.path.abspath(__file__))
    with open(os.path.join(here, "main.py")) as file:
        assert "accounts_api" not in file.read()


# ---------------------------------------------------------------- signing in

def test_sign_in_makes_one_account_and_a_hashed_session(client, world):
    first, second = sign_in(client), sign_in(client)
    assert first.json()["is_new"] and not second.json()["is_new"]
    assert len(rows(world, "accounts")) == 1
    stored = {row[0] for row in rows(world, "sessions")}
    assert stored == {api.digest(answer.json()["session"]) for answer in (first, second)}
    assert first.headers["cache-control"] == "no-store"
    assert len(first.json()["session"]) >= 43


@pytest.mark.parametrize("changes", [
    dict(iss="https://elsewhere.test"), dict(iss=None), dict(iss=[ISSUER]), dict(iss=ISSUER + "/"),
    dict(aud="com.other.app"), dict(aud=None), dict(aud=[AUDIENCE]), dict(aud=AUDIENCE + "x"),
    dict(exp=0), dict(exp=None), dict(exp=True), dict(exp="9999999999"), dict(exp=1e12), dict(exp=-1),
    dict(iat=None), dict(iat="1"), dict(iat=1), dict(iat=10 ** 11),
    dict(nonce=None), dict(nonce=""), dict(nonce="0" * 64), dict(nonce=7), dict(nonce="\ud800"),
    dict(sub=None), dict(sub=""), dict(sub=5), dict(sub="x" * 256), dict(sub="\ud800"),
])
def test_wrong_claims_are_refused(client, world, changes):
    made = challenge(client)
    refused(sign_in(client, nonce=made, claims=claims_for(made, **changes)))
    assert not os.path.exists(world["db"]) or rows(world, "accounts") == []


def test_expired_this_second_is_refused(client, monkeypatch):
    nonce = challenge(client)
    claims = claims_for(nonce)
    moment = claims["exp"]
    made = token({**claims, "iat": moment})
    monkeypatch.setattr(api, "now", lambda: moment)
    with pytest.raises(api.BadToken, match="expired"):
        api.verify_identity_token(api.config(), made, nonce)


def test_the_raw_challenge_is_not_accepted_as_the_nonce_claim(client):
    nonce = challenge(client)
    refused(sign_in(client, nonce=nonce, claims=claims_for(nonce, nonce=nonce)))


def test_a_token_made_for_another_challenge_is_refused(client):
    made = token(claims_for(challenge(client)))
    refused(sign_in(client, identity_token=made))


# ---------------------------------------------------------------- the token's shape

@pytest.mark.parametrize("header", [
    {"alg": "none", "kid": KID}, {"alg": "None", "kid": KID}, {"alg": "HS256", "kid": KID}, {"alg": "RS512", "kid": KID},
    {"alg": "PS256", "kid": KID}, {"alg": "rs256", "kid": KID}, {"alg": ["RS256"], "kid": KID}, {"kid": KID},
    {"alg": "RS256"}, {"alg": "RS256", "kid": ""}, {"alg": "RS256", "kid": 1}, {"alg": "RS256", "kid": "unknown"},
    {"alg": "RS256", "kid": "k" * 65}, {"alg": "RS256", "kid": KID, "crit": ["exp"]},
])
def test_other_headers_are_refused(client, header):
    nonce = challenge(client)
    refused(sign_in(client, nonce=nonce, identity_token=token(claims_for(nonce), header=header)))


def test_alg_none_with_no_signature_is_refused(client):
    nonce = challenge(client)
    made = token(claims_for(nonce), header={"alg": "none", "kid": KID}, signature=lambda m: b"")
    refused(sign_in(client, nonce=nonce, identity_token=made))


def test_hs256_signed_with_the_public_key_is_refused(client):
    import hmac
    nonce = challenge(client)
    made = token(claims_for(nonce), header={"alg": "HS256", "kid": KID},
                 signature=lambda m: hmac.new(number(KEY.n), m, hashlib.sha256).digest())
    refused(sign_in(client, nonce=nonce, identity_token=made))


def test_a_key_inside_the_token_is_never_used(client):
    nonce = challenge(client)
    for extra in ({"jwk": OTHER.jwk()}, {"jku": "https://evil.test/keys"}, {"x5c": ["AA"]}):
        made = token(claims_for(nonce), key=OTHER, header={"alg": "RS256", "kid": KID, **extra})
        refused(sign_in(client, nonce=nonce, identity_token=made))


@pytest.mark.parametrize("raw", [
    dict(raw_header=b'{"alg":"none","alg":"RS256","kid":"key-1"}'), dict(raw_header=b"[]"), dict(raw_header=b"\xff"),
    dict(raw_header=b"{" * 2000), dict(raw_header=b""), dict(raw_claims=b"null"), dict(raw_claims=b"not json"),
])
def test_unreadable_parts_are_refused(client, raw):
    nonce = challenge(client)
    refused(sign_in(client, nonce=nonce, identity_token=token(claims_for(nonce), **raw)))


def test_duplicate_claims_are_refused(client):
    nonce = challenge(client)
    body = json.dumps(claims_for(nonce))[:-1] + ', "sub": "someone-else"}'
    refused(sign_in(client, nonce=nonce, identity_token=token(None, raw_claims=body.encode())))


def test_other_spellings_of_the_token_are_refused(client):
    nonce = challenge(client)
    good = token(claims_for(nonce))
    head, body, signature = good.split(".")
    last = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    respelled = signature[:-1] + last[last.index(signature[-1]) ^ 1]
    for made in (good + "=", good + ".", f"{head}.{body}", f"{head}..{signature}", f"{head}.{body}.", f" {good}", good + "\n",
                 f"{head}.{body}.{signature}é", f"{head}.{body}.{respelled}", "a" * 9000, "", "..", "\ud800.a.b"):
        answer = client.post("/account/sign-in", content=json.dumps({"identity_token": made, "challenge": nonce}))
        refused(answer)
    for made in (None, 5, ["x"], {}):
        refused(client.post("/account/sign-in", json={"identity_token": made, "challenge": nonce}))
    assert sign_in(client, nonce=nonce, identity_token=good).status_code == 200


# ---------------------------------------------------------------- the signature

def test_a_changed_byte_anywhere_is_refused(client):
    message = b"header.claims"
    good = KEY.sign(message)
    assert api.verify_rs256(message, good, KEY.n, KEY.e)
    assert not api.verify_rs256(message + b"x", good, KEY.n, KEY.e)
    for at in range(len(good)):
        bad = bytearray(good)
        bad[at] ^= 1
        assert not api.verify_rs256(message, bytes(bad), KEY.n, KEY.e)


def test_a_changed_payload_is_refused(client):
    nonce = challenge(client)
    head, _, signature = token(claims_for(nonce)).split(".")
    changed = b64(json.dumps(claims_for(nonce, sub="victim")).encode())
    refused(sign_in(client, nonce=nonce, identity_token=f"{head}.{changed}.{signature}"))


def test_another_key_is_refused(client):
    nonce = challenge(client)
    refused(sign_in(client, nonce=nonce, identity_token=token(claims_for(nonce), key=OTHER)))


def test_signature_length_and_range(client):
    message = b"m"
    good = KEY.sign(message)
    value = int.from_bytes(good, "big")
    assert not api.verify_rs256(message, b"\x00" + good, KEY.n, KEY.e)
    assert not api.verify_rs256(message, good + b"\x00", KEY.n, KEY.e)
    assert not api.verify_rs256(message, good[1:], KEY.n, KEY.e)
    assert not api.verify_rs256(message, b"", KEY.n, KEY.e)
    assert not api.verify_rs256(message, (value + KEY.n).to_bytes(KEY.size + 1, "big"), KEY.n, KEY.e)
    if value + KEY.n < 1 << (8 * KEY.size):
        assert not api.verify_rs256(message, (value + KEY.n).to_bytes(KEY.size, "big"), KEY.n, KEY.e)
    for block in (0, 1, KEY.n - 1):
        assert not api.verify_rs256(message, block.to_bytes(KEY.size, "big"), KEY.n, KEY.e)


def padding_tricks(message):
    """Blocks a careless check lets through, each signed with the real key."""
    hashed = hashlib.sha256(message).digest()
    info = api.SHA256_PREFIX + hashed
    size = KEY.size
    full = lambda head, fill, tail: head + fill * (size - len(head) - len(tail)) + tail
    yield "short padding, rubbish after the hash", b"\x00\x01" + b"\xff" * 8 + b"\x00" + info + b"\x00" * (size - 11 - len(info))
    yield "rubbish inside a long null parameter", full(b"\x00\x01", b"\xff", b"\x00" + bytes.fromhex("3033300f060960864801650304020105000502abcd0420") + hashed)
    yield "no null parameter", full(b"\x00\x01", b"\xff", b"\x00" + bytes.fromhex("302f300b0609608648016503040201") + b"\x04\x20" + hashed)
    yield "long form length", full(b"\x00\x01", b"\xff", b"\x00" + bytes.fromhex("308131300d060960864801650304020105000420") + hashed)
    yield "block type 2", full(b"\x00\x02", b"\xff", b"\x00" + info)
    yield "block type 0", full(b"\x00\x00", b"\xff", b"\x00" + info)
    yield "first byte not zero", full(b"\x01\x01", b"\xff", b"\x00" + info)
    yield "padding not all ones", full(b"\x00\x01\xff\xfe", b"\xff", b"\x00" + info)
    yield "zero padding", full(b"\x00\x01", b"\x00", b"\x00" + info)
    yield "no separator", full(b"\x00\x01", b"\xff", info)
    yield "hash only", full(b"\x00\x01", b"\xff", b"\x00" + hashed)
    yield "sha1 name on a sha256 hash", full(b"\x00\x01", b"\xff", b"\x00" + bytes.fromhex("3021300906052b0e03021a05000414") + hashed[:20])
    yield "sha512 name", full(b"\x00\x01", b"\xff", b"\x00" + bytes.fromhex("3051300d060960864801650304020305000440") + hashlib.sha512(message).digest())
    yield "hash cut short", full(b"\x00\x01", b"\xff", b"\x00" + info[:-1])


@pytest.mark.parametrize("name", [name for name, _ in padding_tricks(b"")])
def test_padding_tricks_are_refused(client, name):
    nonce = challenge(client)
    made = token(claims_for(nonce), signature=lambda m: KEY.raw(dict(padding_tricks(m))[name]))
    refused(sign_in(client, nonce=nonce, identity_token=made))


def test_cube_root_forgery_is_refused():
    """Bleichenbacher's: with exponent 3, a number whose cube begins like a good block."""
    message = b"header.claims"
    n = Key(2048, e=3).n
    size = 256
    prefix = b"\x00\x01" + b"\xff" * 8 + b"\x00" + api.SHA256_PREFIX + hashlib.sha256(message).digest()
    target = int.from_bytes(prefix + b"\xff" * (size - len(prefix)), "big")
    low, high = 0, 1 << 700
    while low < high:
        middle = (low + high + 1) // 2
        low, high = (middle, high) if middle ** 3 <= target else (low, middle - 1)
    forged = low.to_bytes(size, "big")
    assert pow(low, 3, n).to_bytes(size, "big").startswith(prefix)
    assert not api.verify_rs256(message, forged, n, 3)
    assert api.public_key({"kty": "RSA", "n": b64(number(n)), "e": b64(b"\x03")}) is None


# ---------------------------------------------------------------- the issuer's keys

@pytest.mark.parametrize("changes", [
    dict(kty="EC"), dict(use="enc"), dict(alg="RS512"), dict(e=b64(b"\x01")), dict(e=b64(b"\x03")), dict(n="!!"),
    dict(n=b64(number(1 << 1023 | 1))), dict(n=b64(number(1 << 2047))), dict(n=b64(number(1 << 4096 | 1))), dict(n=None),
])
def test_unusable_keys_are_ignored(client, world, changes):
    world["jwks"] = {"keys": [KEY.jwk(**changes), "rubbish", None, {"kid": 3}]}
    refused(sign_in(client))


@pytest.mark.parametrize("order", [(0, 1), (1, 0)])
def test_two_keys_with_one_name_are_both_ignored(client, world, order):
    both = [OTHER.jwk(), KEY.jwk()]
    world["jwks"] = {"keys": [both[n] for n in order]}
    refused(sign_in(client))


def test_keys_are_kept_and_unknown_names_do_not_flood_the_issuer(client, world):
    for _ in range(3):
        assert sign_in(client).status_code == 200
    assert world["fetches"] == 1
    nonce = challenge(client)
    for _ in range(5):
        refused(sign_in(client, nonce=nonce, identity_token=token(claims_for(nonce), header={"alg": "RS256", "kid": "x"})))
    assert world["fetches"] == 1


def test_a_new_key_is_picked_up(client, world, monkeypatch):
    assert sign_in(client).status_code == 200
    world["jwks"] = {"keys": [OTHER.jwk("key-2")]}
    moment = api.time.monotonic()
    monkeypatch.setattr(api.time, "monotonic", lambda: moment + api.JWKS_RETRY_SECONDS + 1)
    nonce = challenge(client)
    made = token(claims_for(nonce), key=OTHER, header={"alg": "RS256", "kid": "key-2"})
    assert sign_in(client, nonce=nonce, identity_token=made).status_code == 200
    refused(sign_in(client))


def test_no_keys_means_no_sign_in(client, world, monkeypatch):
    world["fail"] = True
    nonce = challenge(client)
    for _ in range(2):
        refused(sign_in(client, nonce=nonce), 503, "apple_unavailable")
    assert world["fetches"] == 1


def test_old_keys_are_not_used_past_their_hour(client, world, monkeypatch):
    assert sign_in(client).status_code == 200
    world["fail"] = True
    moment = api.time.monotonic()
    monkeypatch.setattr(api.time, "monotonic", lambda: moment + api.JWKS_SECONDS + 1)
    refused(sign_in(client), 503, "apple_unavailable")


# ---------------------------------------------------------------- challenges and replay

def test_a_sign_in_works_once(client, world):
    nonce = challenge(client)
    made = token(claims_for(nonce))
    assert sign_in(client, nonce=nonce, identity_token=made).status_code == 200
    refused(sign_in(client, nonce=nonce, identity_token=made), 400, "bad_challenge")
    refused(sign_in(client, nonce=nonce), 400, "bad_challenge")
    assert len(rows(world, "sessions")) == 1


def test_two_at_once_get_one_session(client, world):
    nonce = challenge(client)
    body = {"identity_token": token(claims_for(nonce)), "challenge": nonce}
    settings = api.config()

    def attempt(_):
        try:
            return bool(api.open_session(settings, body))
        except api.HTTPException:
            return False

    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        assert sum(pool.map(attempt, range(8))) == 1
    assert len(rows(world, "sessions")) == 1


def test_a_failed_sign_in_does_not_use_up_the_challenge(client):
    nonce = challenge(client)
    refused(sign_in(client, nonce=nonce, aud="other"))
    assert sign_in(client, nonce=nonce).status_code == 200


def test_challenges_not_ours_are_refused(client, monkeypatch):
    good = challenge(client)
    time_part, random_part, seal = good.split(".")
    for made in ("", "a.b.c", f"{time_part}.{random_part}", f"{int(time_part) + 1}.{random_part}.{seal}",
                 f"{time_part}.x{random_part}.{seal}", f"{time_part}.{random_part}.{seal}x", "9" * 300, "\ud800.a.b", "²." + random_part + "." + seal):
        answer = client.post("/account/sign-in", content=json.dumps({"identity_token": token(claims_for("x")), "challenge": made}))
        refused(answer, 400, "bad_challenge")
    for made in (None, 5, [], {}):
        refused(client.post("/account/sign-in", json={"identity_token": "a.b.c", "challenge": made}), 400, "bad_challenge")


def test_an_old_challenge_is_refused_and_stays_used(client, monkeypatch):
    nonce = challenge(client)
    moment = api.now()
    monkeypatch.setattr(api, "now", lambda: moment + api.CHALLENGE_SECONDS)
    refused(sign_in(client, nonce=nonce), 400, "bad_challenge")


def test_challenges_from_another_secret_are_refused(client, monkeypatch):
    nonce = challenge(client)
    monkeypatch.setenv("ACCOUNTS_SECRET", "t" * 40)
    refused(sign_in(client, nonce=nonce), 400, "bad_challenge")


@pytest.mark.parametrize("body", [b"", b"[]", b"not json", b"\xff", b'{"challenge": 1, "challenge": 2}'])
def test_bad_bodies_are_refused_without_repeating_them(client, body):
    refused(client.post("/account/sign-in", content=body), 400, "bad_request")


def test_a_huge_sign_in_body_is_refused(client):
    refused(client.post("/account/sign-in", content=b"{" + b" " * api.MAX_JSON_BYTES + b"}"), 413, "too_large")


# ---------------------------------------------------------------- sessions

@pytest.mark.parametrize("value", [None, "", "Bearer", "Bearer ", "Basic abc", "Bearer nope", "Bearer " + "x" * 300, "Bearer a b"])
def test_no_session_no_answer(client, value):
    headers = {"Authorization": value} if value is not None else {}
    for answer in (client.get("/account", headers=headers), client.get("/account/backup", headers=headers),
                   put(client, headers), client.delete("/account/backup", headers=headers),
                   client.delete("/account", headers=headers), client.post("/account/sign-out", headers=headers)):
        refused(answer, 401, "signed_out")


def test_the_stored_hash_is_not_a_session(client, world):
    signed_in(client)
    stored = rows(world, "sessions")[0][0]
    refused(client.get("/account", headers={"Authorization": f"Bearer {stored}"}), 401, "signed_out")


def test_sessions_expire(client, monkeypatch):
    who = signed_in(client)
    moment = api.now()
    monkeypatch.setattr(api, "now", lambda: moment + api.SESSION_SECONDS - 1)
    assert client.get("/account", headers=who).status_code == 200
    monkeypatch.setattr(api, "now", lambda: moment + api.SESSION_SECONDS)
    refused(client.get("/account", headers=who), 401, "signed_out")


def test_sign_out_ends_one_session(client):
    one, two = signed_in(client), signed_in(client)
    assert client.post("/account/sign-out", headers=one).status_code == 204
    refused(client.get("/account", headers=one), 401, "signed_out")
    assert client.get("/account", headers=two).status_code == 200


def test_only_the_newest_sessions_are_kept(client, world):
    first = signed_in(client)
    for _ in range(api.MAX_SESSIONS):
        api.limiter.clear()
        last = signed_in(client)
    assert len(rows(world, "sessions")) == api.MAX_SESSIONS
    refused(client.get("/account", headers=first), 401, "signed_out")
    assert client.get("/account", headers=last).status_code == 200


# ---------------------------------------------------------------- the backup

def test_put_get_and_delete(client):
    who = signed_in(client)
    assert client.get("/account", headers=who).json()["backup"] is None
    refused(client.get("/account/backup", headers=who), 404, "no_backup")
    data = bytes(range(256)) * 40
    saved = put(client, who, data).json()
    assert saved["bytes"] == len(data)
    got = client.get("/account/backup", headers=who)
    assert got.content == data
    assert got.headers["etag"] == f'"{saved["revision"]}"'
    assert got.headers["content-type"] == "application/octet-stream"
    assert got.headers["cache-control"] == "no-store"
    assert client.get("/account", headers=who).json()["backup"] == saved
    assert client.delete("/account/backup", headers=who).status_code == 204
    refused(client.get("/account/backup", headers=who), 404, "no_backup")
    assert client.delete("/account/backup", headers=who).status_code == 204


def test_one_phone_never_silently_overwrites_another(client):
    who = signed_in(client)
    first = put(client, who, b"one").json()
    refused(put(client, who, b"two"), 412, "another_backup_is_there")
    refused(put(client, who, b"two", revision="wrong"), 412, "another_backup_is_there")
    second = put(client, who, b"two", revision=first["revision"])
    assert second.status_code == 200
    refused(put(client, who, b"three", revision=first["revision"]), 412, "another_backup_is_there")
    assert client.get("/account/backup", headers=who).content == b"two"
    client.delete("/account/backup", headers=who)
    refused(put(client, who, b"three", revision=second.json()["revision"]), 412, "another_backup_is_there")


def test_saying_what_is_replaced_is_required(client):
    who = signed_in(client)
    refused(client.put("/account/backup", content=b"x", headers=who), 428, "say_what_this_replaces")
    refused(client.put("/account/backup", content=b"x", headers={**who, "If-None-Match": '"abc"'}), 428, "say_what_this_replaces")


def test_oversized_and_empty_backups_are_refused(client, monkeypatch):
    monkeypatch.setattr(api, "MAX_BACKUP_BYTES", 1000)
    who = signed_in(client)
    refused(put(client, who, b"x" * 1001), 413, "too_large")
    refused(put(client, who, (b"x" * 400 for _ in range(3))), 413, "too_large")
    refused(put(client, who, b""), 400, "empty")
    assert client.get("/account", headers=who).json()["backup"] is None
    assert put(client, who, (b"x" * 500 for _ in range(2))).json()["bytes"] == 1000


def test_a_length_header_is_refused_before_the_body_is_read():
    class Never:
        headers = {"content-length": "9" * 30}

        def stream(self):
            raise AssertionError("body was read")

    import asyncio
    with pytest.raises(api.HTTPException) as caught:
        asyncio.new_event_loop().run_until_complete(api.read_body(Never(), 10))
    assert caught.value.status_code == 413


def test_the_disk_has_a_limit(client, monkeypatch):
    monkeypatch.setattr(api, "MAX_TOTAL_BYTES", 100)
    one, two = signed_in(client), signed_in(client, "other")
    first = put(client, one, b"x" * 60).json()
    refused(put(client, two, b"x" * 50), 507, "full")
    assert put(client, one, b"x" * 100, revision=first["revision"]).status_code == 200


def test_accounts_have_a_limit(client, monkeypatch):
    signed_in(client)
    monkeypatch.setattr(api, "MAX_ACCOUNTS", 1)
    refused(sign_in(client, sub="other"), 507, "full")
    assert sign_in(client).status_code == 200


def test_one_person_never_reaches_anothers_backup(client):
    mine, theirs = signed_in(client), signed_in(client, "other-subject")
    saved = put(client, theirs, b"theirs").json()
    assert client.get("/account", headers=mine).json()["backup"] is None
    refused(client.get("/account/backup", headers=mine), 404, "no_backup")
    refused(put(client, mine, b"mine", revision=saved["revision"]), 412, "another_backup_is_there")
    client.delete("/account/backup", headers=mine)
    put(client, mine, b"mine")
    client.delete("/account", headers=mine)
    assert client.get("/account/backup", headers=theirs).content == b"theirs"
    assert client.get("/account/backup?account_id=1", headers=theirs).content == b"theirs"


def test_delete_account_takes_everything(client, world):
    one, two, other = signed_in(client), signed_in(client), signed_in(client, "other")
    put(client, one, b"sealed-by-one")
    assert client.delete("/account", headers=one).status_code == 204
    for who in (one, two):
        refused(client.get("/account", headers=who), 401, "signed_out")
        refused(put(client, who), 401, "signed_out")
    assert len(rows(world, "accounts")) == len(rows(world, "sessions")) == 1
    assert rows(world, "backups") == []
    with open(world["db"], "rb") as file:
        assert b"sealed-by-one" not in file.read()
    assert client.get("/account", headers=other).status_code == 200
    assert sign_in(client).json()["is_new"]


def test_a_session_that_ends_mid_upload_saves_nothing(client, world):
    who = signed_in(client)
    current = api.Session(api.config(), 1, api.digest(who["Authorization"].split()[1]))
    client.delete("/account", headers=who)
    with pytest.raises(api.HTTPException) as caught:
        api.store_backup(current, b"late", "")
    assert caught.value.status_code == 401
    assert rows(world, "backups") == []


# ---------------------------------------------------------------- limits

def test_sign_ins_are_limited_by_caller(client):
    statuses = [client.post("/account/sign-in", json={}).status_code for _ in range(api.LIMITS["sign-in"][0] + 1)]
    assert statuses[:-1] == [400] * api.LIMITS["sign-in"][0] and statuses[-1] == 429
    answer = client.post("/account/sign-in", json={})
    assert 0 < int(answer.headers["retry-after"]) <= api.LIMITS["sign-in"][1]


def test_guessing_sessions_is_limited(client):
    statuses = {client.get("/account", headers={"Authorization": f"Bearer {n}"}).status_code for n in range(api.LIMITS["guess"][0] + 1)}
    assert statuses == {401, 429}


def test_writes_and_reads_are_limited_by_account(client, monkeypatch):
    monkeypatch.setitem(api.LIMITS, "write", (2, 60))
    monkeypatch.setitem(api.LIMITS, "read", (2, 60))
    one, two = signed_in(client), signed_in(client, "other")
    assert [put(client, one).status_code for _ in range(3)] == [200, 412, 429]
    assert [client.get("/account", headers=one).status_code for _ in range(3)] == [200, 200, 429]
    assert put(client, two).status_code == 200


def test_the_window_passes(monkeypatch):
    limiter, moment = api.RateLimiter(), [100.0]
    monkeypatch.setattr(api.time, "monotonic", lambda: moment[0])
    monkeypatch.setitem(api.LIMITS, "write", (1, 60))
    limiter.check("write", "a")
    with pytest.raises(api.HTTPException):
        limiter.check("write", "a")
    moment[0] += 60
    limiter.check("write", "a")


def test_the_limiter_holds_no_addresses_and_stays_small():
    limiter = api.RateLimiter()
    limiter.MAX_CALLERS = 10
    for n in range(50):
        limiter.check("read", f"203.0.113.{n}")
    assert len(limiter.hits) == 10
    assert all(isinstance(key, bytes) and len(key) == 32 for key in limiter.hits)


def test_the_tunnel_header_counts_only_from_the_tunnel():
    class Ask:
        def __init__(self, host):
            self.client = type("Peer", (), {"host": host})()
            self.headers = {"cf-connecting-ip": "203.0.113.9"}

    assert api.caller(Ask("127.0.0.1")) == "203.0.113.9"
    assert api.caller(Ask("100.64.0.9")) == "100.64.0.9"


# ---------------------------------------------------------------- what is kept

def test_nothing_personal_is_kept_or_logged(client, world, caplog, capsys):
    caplog.set_level(logging.DEBUG, logger="accounts_api")
    caplog.set_level(logging.DEBUG, logger="fastapi")
    who = signed_in(client)
    put(client, who, b"opaque")
    sign_in(client, aud="other")
    client.get("/account", headers=who)
    with open(world["db"], "rb") as file:
        held = file.read()
    output = capsys.readouterr()
    logged = "".join(record.getMessage() for record in caplog.records if not record.name.startswith("httpx")) + output.out + output.err
    for secret in (SUBJECT, EMAIL, "testclient", who["Authorization"].split()[1], "203.0.113"):
        assert secret.encode() not in held
        assert secret not in logged
    with sqlite3.connect(world["db"]) as connection:
        columns = {row[1] for table in ("accounts", "sessions", "backups", "used_challenges")
                   for row in connection.execute(f"PRAGMA table_info({table})")}
    assert columns == {"id", "subject_hash", "created_at", "token_hash", "account_id", "expires_at",
                       "sealed", "bytes", "revision", "saved_at", "challenge_hash"}


def test_the_module_has_no_logging():
    with open(api.__file__) as file:
        source = file.read()
    assert "print(" not in source and "logging" not in source


def test_the_database_is_private_to_its_owner(client, world):
    signed_in(client)
    assert os.stat(world["db"]).st_mode & 0o777 == 0o600

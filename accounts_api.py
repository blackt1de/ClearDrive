"""Optional ClearDrive accounts: private backup and restore across phones. Nothing else.

A phone signs in with Apple and stores one encrypted file here. The file is sealed on the phone
with a key this server never sees, so it is opaque bytes to everything in this module.

Not imported by main.py. ios/ClearDrive/ClearDrive/Features/Account/SEAM.md says how to switch it
on. Every route answers 503 until all of these are set (a missing one never means "allow"):

    ACCOUNTS_APPLE_ISSUER    the identity token's issuer
    ACCOUNTS_APPLE_JWKS_URL  where the issuer publishes its keys (https only)
    ACCOUNTS_APPLE_AUDIENCE  the app's bundle id
    ACCOUNTS_SECRET          at least 32 random characters, kept off the database's disk backup
    ACCOUNTS_DB              this module's own SQLite file, never the scans database

Kept: a keyed hash of Apple's user id, hashed session tokens with an expiry, the sealed file, its
size, a revision number and dates. Never asked for, kept or logged: name, email, VIN, IP address.
This module writes no log lines.

Identity tokens are RS256. No RSA or JWT package is installed here, so the signature check is
written out below: RSASSA-PKCS1-v1_5 (RFC 8017 8.2.2) by building the one padded message that can
be right and comparing all of it. Nothing is parsed out of the decrypted signature, which is what
the known padding forgeries exploit. For deployment a maintained library (`cryptography` with
`PyJWT`, or `authlib`) is recommended in place of `verify_rs256`; the claim checks stay.
"""

import base64
import binascii
import hashlib
import hmac
import json
import os
import secrets
import sqlite3
import threading
import time
from collections import OrderedDict, deque
from contextlib import contextmanager
from typing import Optional
from urllib.parse import urlsplit

import httpx
from fastapi import APIRouter, Depends, HTTPException, Request, Response
from starlette.concurrency import run_in_threadpool

MIB = 1024 * 1024
MAX_BACKUP_BYTES = 25 * MIB
MAX_TOTAL_BYTES = 5 * 1024 * MIB
MAX_ACCOUNTS = 10_000
MAX_SESSIONS = 10
MAX_TOKEN_CHARS = 8 * 1024
MAX_JSON_BYTES = 16 * 1024
MAX_JWKS_BYTES = 64 * 1024

SESSION_SECONDS = 30 * 24 * 3600
CHALLENGE_SECONDS = 10 * 60
CLOCK_SKEW = 60
JWKS_SECONDS = 3600
JWKS_RETRY_SECONDS = 60

# What each caller may do: (how many, in how many seconds).
LIMITS = {
    "sign-in": (20, 600),
    "sign-in-everyone": (600, 600),
    "guess": (60, 600),
    "read": (120, 3600),
    "write": (30, 3600),
}


def now() -> int:
    return int(time.time())


# =============================================================================
# CONFIGURATION
# =============================================================================

class Config:
    def __init__(self, issuer, jwks_url, audience, secret, db):
        self.issuer = issuer
        self.jwks_url = jwks_url
        self.audience = audience
        self.secret = secret
        self.db = db


def config() -> Config:
    """The settings, or 503. Read on every request so a half-set environment never works."""
    values = [os.environ.get(name, "").strip() for name in (
        "ACCOUNTS_APPLE_ISSUER", "ACCOUNTS_APPLE_JWKS_URL", "ACCOUNTS_APPLE_AUDIENCE",
        "ACCOUNTS_SECRET", "ACCOUNTS_DB")]
    issuer, jwks_url, audience, secret, db = values
    ready = (
        all(values)
        and len(secret) >= 32
        and urlsplit(jwks_url).scheme == "https"
        and os.path.basename(db) != "cleardrive.db"
    )
    if not ready:
        raise HTTPException(503, "accounts_off")
    return Config(issuer, jwks_url, audience, secret.encode(), db)


# =============================================================================
# STORAGE
# =============================================================================

SCHEMA = """
CREATE TABLE IF NOT EXISTS accounts (
    id INTEGER PRIMARY KEY,
    subject_hash TEXT NOT NULL UNIQUE,
    created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS sessions (
    token_hash TEXT PRIMARY KEY,
    account_id INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS sessions_by_account ON sessions(account_id);
CREATE TABLE IF NOT EXISTS backups (
    account_id INTEGER PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
    sealed BLOB NOT NULL,
    bytes INTEGER NOT NULL,
    revision TEXT NOT NULL,
    saved_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS used_challenges (
    challenge_hash TEXT PRIMARY KEY,
    expires_at INTEGER NOT NULL
);
"""


@contextmanager
def database(settings: Config):
    """One transaction. BEGIN IMMEDIATE, so a check and the write after it are never split."""
    if not os.path.exists(settings.db):
        os.close(os.open(settings.db, os.O_CREAT | os.O_RDWR, 0o600))
    connection = sqlite3.connect(settings.db, timeout=10, isolation_level=None)
    try:
        connection.execute("PRAGMA foreign_keys = ON")
        connection.execute("PRAGMA secure_delete = ON")
        # Pointed by mistake at the scans or research database: touch nothing.
        if connection.execute("SELECT 1 FROM sqlite_master WHERE name IN ('scans', 'research_scans')").fetchone():
            raise HTTPException(503, "accounts_off")
        connection.executescript(SCHEMA)
        connection.execute("BEGIN IMMEDIATE")
        try:
            yield connection
        except BaseException:
            connection.execute("ROLLBACK")
            raise
        connection.execute("COMMIT")
    finally:
        connection.close()


def digest(text: str) -> str:
    return hashlib.sha256(text.encode()).hexdigest()


def subject_hash(settings: Config, subject: str) -> str:
    return hmac.new(settings.secret, b"subject\0" + subject.encode(), hashlib.sha256).hexdigest()


# =============================================================================
# RATE LIMITS
# =============================================================================

class RateLimiter:
    """Sliding windows in memory. Callers are known by a hash salted anew at each start, so no
    address is ever held, and a restart forgets everyone."""

    MAX_CALLERS = 20_000

    def __init__(self):
        self.salt = secrets.token_bytes(16)
        self.hits = OrderedDict()
        self.lock = threading.Lock()

    def check(self, rule: str, caller: str):
        allowed, window = LIMITS[rule]
        key = hmac.new(self.salt, f"{rule}\0{caller}".encode(), hashlib.sha256).digest()
        moment = time.monotonic()
        with self.lock:
            times = self.hits.pop(key, None) or deque()
            while times and times[0] <= moment - window:
                times.popleft()
            refused = len(times) >= allowed
            if not refused:
                times.append(moment)
            self.hits[key] = times
            while len(self.hits) > self.MAX_CALLERS:
                self.hits.popitem(last=False)
        if refused:
            wait = max(1, int(times[0] + window - moment))
            raise HTTPException(429, "too_many_requests", headers={"Retry-After": str(wait)})

    def clear(self):
        with self.lock:
            self.hits.clear()


limiter = RateLimiter()


def caller(request: Request) -> str:
    """Who is asking, for rate limits only. The tunnel's header counts only when the request
    really came from the tunnel on this machine; anyone else could write it themselves."""
    peer = request.client.host if request.client else ""
    if peer in ("127.0.0.1", "::1"):
        return request.headers.get("cf-connecting-ip", peer)[:64]
    return peer


# =============================================================================
# IDENTITY TOKENS
# =============================================================================

class BadToken(Exception):
    """Refused. The reason is for tests; callers only ever see bad_identity_token."""


SHA256_PREFIX = bytes.fromhex("3031300d060960864801650304020105000420")


def decode_segment(text: str) -> bytes:
    """Strict base64url: no padding, no other characters, one spelling per value."""
    try:
        raw = text.encode("ascii")
        data = base64.b64decode(raw + b"=" * (-len(raw) % 4), altchars=b"-_", validate=True)
    except (UnicodeEncodeError, binascii.Error, ValueError):
        raise BadToken("base64")
    if base64.urlsafe_b64encode(data).rstrip(b"=") != raw:
        raise BadToken("base64")
    return data


def no_duplicates(pairs):
    keys = [key for key, _ in pairs]
    if len(keys) != len(set(keys)):
        raise ValueError("duplicate key")
    return dict(pairs)


def decode_object(data: bytes) -> dict:
    try:
        value = json.loads(data.decode("utf-8"), object_pairs_hook=no_duplicates)
    except (UnicodeDecodeError, ValueError, RecursionError):
        raise BadToken("json")
    if not isinstance(value, dict):
        raise BadToken("json")
    return value


def verify_rs256(message: bytes, signature: bytes, n: int, e: int) -> bool:
    """RSASSA-PKCS1-v1_5 with SHA-256: rebuild the whole padded message and compare all of it."""
    size = (n.bit_length() + 7) // 8
    value = int.from_bytes(signature, "big")
    if len(signature) != size or value >= n:
        return False
    recovered = pow(value, e, n).to_bytes(size, "big")
    tail = b"\x00" + SHA256_PREFIX + hashlib.sha256(message).digest()
    expected = b"\x00\x01" + b"\xff" * (size - 2 - len(tail)) + tail
    return hmac.compare_digest(recovered, expected)


def public_key(entry: dict):
    """(n, e) of a usable signing key, or None."""
    if not isinstance(entry, dict) or entry.get("kty") != "RSA":
        return None
    if entry.get("use", "sig") != "sig" or entry.get("alg", "RS256") != "RS256":
        return None
    try:
        n = int.from_bytes(decode_segment(entry["n"]), "big")
        e = int.from_bytes(decode_segment(entry["e"]), "big")
    except (KeyError, AttributeError, BadToken):
        return None
    if not 2048 <= n.bit_length() <= 4096 or n % 2 == 0 or e != 65537:
        return None
    return n, e


def fetch_jwks(url: str) -> dict:
    """The issuer's keys. No redirects, a short wait and a size limit."""
    with httpx.Client(timeout=5, follow_redirects=False, trust_env=False) as client:
        with client.stream("GET", url, headers={"Accept": "application/json"}) as answer:
            if answer.status_code != 200:
                raise ValueError("keys unavailable")
            body = b""
            for piece in answer.iter_bytes():
                body += piece
                if len(body) > MAX_JWKS_BYTES:
                    raise ValueError("keys too large")
    value = json.loads(body)
    if not isinstance(value, dict) or not isinstance(value.get("keys"), list):
        raise ValueError("keys unreadable")
    return value


class KeyStore:
    """The issuer's keys, kept for an hour. An unknown key id asks again, at most once a minute."""

    def __init__(self):
        self.lock = threading.Lock()
        self.clear()

    def clear(self):
        self.keys, self.url, self.fetched, self.tried = {}, None, None, None

    def key(self, url: str, kid: str):
        with self.lock:
            moment = time.monotonic()
            fresh = self.url == url and self.fetched is not None and moment - self.fetched < JWKS_SECONDS
            if not fresh or kid not in self.keys:
                recent = self.url == url and self.tried is not None and moment - self.tried < JWKS_RETRY_SECONDS
                if not recent:
                    self.refresh(url, moment)
                elif not fresh:
                    raise HTTPException(503, "apple_unavailable")
            return self.keys.get(kid)

    def refresh(self, url: str, moment: float):
        if self.url != url:
            self.keys, self.fetched = {}, None
        self.url, self.tried = url, moment
        try:
            entries = fetch_jwks(url)["keys"]
        except Exception:
            if self.fetched is not None and moment - self.fetched < JWKS_SECONDS:
                return
            raise HTTPException(503, "apple_unavailable")
        keys, seen = {}, set()
        for entry in entries:
            kid = entry.get("kid") if isinstance(entry, dict) else None
            if not isinstance(kid, str) or kid in seen:
                # Two keys with one name: neither is trusted.
                keys.pop(kid, None)
                continue
            seen.add(kid)
            usable = public_key(entry)
            if usable:
                keys[kid] = usable
        self.keys, self.fetched = keys, moment


key_store = KeyStore()


def whole(value) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def verify_identity_token(settings: Config, token: str, nonce: str) -> str:
    """Apple's user id, when every check passes."""
    if not isinstance(token, str) or len(token) > MAX_TOKEN_CHARS:
        raise BadToken("size")
    parts = token.split(".")
    if len(parts) != 3:
        raise BadToken("shape")

    header = decode_object(decode_segment(parts[0]))
    # The algorithm is ours to say. Keys or addresses inside the token are never looked at.
    if header.get("alg") != "RS256" or "crit" in header:
        raise BadToken("alg")
    kid = header.get("kid")
    if not isinstance(kid, str) or not 0 < len(kid) <= 64:
        raise BadToken("kid")
    key = key_store.key(settings.jwks_url, kid)
    if key is None:
        raise BadToken("kid")
    signed = f"{parts[0]}.{parts[1]}".encode("ascii")
    if not verify_rs256(signed, decode_segment(parts[2]), *key):
        raise BadToken("signature")

    claims = decode_object(decode_segment(parts[1]))
    moment = now()
    if claims.get("iss") != settings.issuer:
        raise BadToken("issuer")
    if claims.get("aud") != settings.audience:
        raise BadToken("audience")
    if not whole(claims.get("exp")) or claims["exp"] <= moment:
        raise BadToken("expired")
    issued = claims.get("iat")
    if not whole(issued) or issued > moment + CLOCK_SKEW or issued < moment - CHALLENGE_SECONDS - CLOCK_SKEW:
        raise BadToken("issued")
    if not isinstance(claims.get("nonce"), str) or not claims["nonce"].isascii() or not hmac.compare_digest(
            claims["nonce"].encode(), digest(nonce).encode()):
        raise BadToken("nonce")
    subject = claims.get("sub")
    if not isinstance(subject, str) or not subject.isascii() or not 0 < len(subject) <= 255:
        raise BadToken("subject")
    return subject


# =============================================================================
# CHALLENGES
# =============================================================================
# A challenge is the sign-in's nonce. It carries its own time and seal, so handing one out stores
# nothing; using one stores its hash until it would have expired, so it works once.

def seal_challenge(settings: Config, body: str) -> str:
    tag = hmac.new(settings.secret, b"challenge\0" + body.encode(), hashlib.sha256).digest()
    return base64.urlsafe_b64encode(tag).rstrip(b"=").decode()


def new_challenge(settings: Config) -> str:
    body = f"{now()}.{secrets.token_urlsafe(24)}"
    return f"{body}.{seal_challenge(settings, body)}"


def check_challenge(settings: Config, challenge) -> int:
    """When it expires. 400 when it is not one of ours or is too old."""
    usable = isinstance(challenge, str) and len(challenge) < 200 and challenge.isascii()
    parts = challenge.split(".") if usable else []
    if len(parts) == 3 and parts[0].isdigit():
        seal = seal_challenge(settings, f"{parts[0]}.{parts[1]}")
        expires = int(parts[0]) + CHALLENGE_SECONDS
        if hmac.compare_digest(seal.encode(), parts[2].encode()) and now() < expires:
            return expires
    raise HTTPException(400, "bad_challenge")


# =============================================================================
# SESSIONS
# =============================================================================

class Session:
    def __init__(self, settings, account_id, token_hash):
        self.settings = settings
        self.account_id = account_id
        self.token_hash = token_hash


def find_session(connection, token_hash: str) -> Optional[int]:
    row = connection.execute(
        "SELECT account_id FROM sessions WHERE token_hash = ? AND expires_at > ?", (token_hash, now())).fetchone()
    return row[0] if row else None


def session(request: Request, settings: Config = Depends(config)) -> Session:
    scheme, _, token = request.headers.get("authorization", "").partition(" ")
    if scheme.lower() == "bearer" and 0 < len(token) <= 200:
        token_hash = digest(token)
        with database(settings) as connection:
            account_id = find_session(connection, token_hash)
        if account_id is not None:
            return Session(settings, account_id, token_hash)
    limiter.check("guess", caller(request))
    raise HTTPException(401, "signed_out", headers={"WWW-Authenticate": "Bearer"})


def still_signed_in(connection, current: Session):
    """The session again, inside the transaction that acts on it."""
    if find_session(connection, current.token_hash) != current.account_id:
        raise HTTPException(401, "signed_out", headers={"WWW-Authenticate": "Bearer"})


# =============================================================================
# ROUTES
# =============================================================================

router = APIRouter(prefix="/account", tags=["account"])


def private(response: Response):
    response.headers["Cache-Control"] = "no-store"
    response.headers["X-Content-Type-Options"] = "nosniff"


async def read_body(request: Request, limit: int) -> bytes:
    """The body, refused as soon as it is known to be too large, whatever its header says."""
    length = request.headers.get("content-length", "")
    if length.isascii() and length.isdigit() and int(length[:20]) > limit:
        raise HTTPException(413, "too_large")
    body = bytearray()
    async for piece in request.stream():
        body += piece
        if len(body) > limit:
            raise HTTPException(413, "too_large")
    return bytes(body)


@router.post("/challenge", dependencies=[Depends(private)])
def challenge(request: Request, settings: Config = Depends(config)):
    limiter.check("sign-in", "challenge:" + caller(request))
    limiter.check("sign-in-everyone", "challenge")
    return {"challenge": new_challenge(settings), "expires_in": CHALLENGE_SECONDS}


@router.post("/sign-in", dependencies=[Depends(private)])
async def sign_in(request: Request, settings: Config = Depends(config)):
    limiter.check("sign-in", "sign-in:" + caller(request))
    limiter.check("sign-in-everyone", "sign-in")
    # Read by hand: the framework's own error for a bad body repeats the body back.
    try:
        body = decode_object(await read_body(request, MAX_JSON_BYTES))
    except BadToken:
        raise HTTPException(400, "bad_request")
    return await run_in_threadpool(open_session, settings, body)


def open_session(settings: Config, body: dict) -> dict:
    expires = check_challenge(settings, body.get("challenge"))
    try:
        subject = verify_identity_token(settings, body.get("identity_token"), body["challenge"])
    except BadToken:
        raise HTTPException(401, "bad_identity_token")

    owner, moment = subject_hash(settings, subject), now()
    token = secrets.token_urlsafe(32)
    with database(settings) as connection:
        connection.execute("DELETE FROM used_challenges WHERE expires_at <= ?", (moment,))
        connection.execute("DELETE FROM sessions WHERE expires_at <= ?", (moment,))
        try:
            connection.execute("INSERT INTO used_challenges VALUES (?, ?)", (digest(body["challenge"]), expires))
        except sqlite3.IntegrityError:
            raise HTTPException(400, "bad_challenge")
        row = connection.execute("SELECT id FROM accounts WHERE subject_hash = ?", (owner,)).fetchone()
        if row:
            account_id = row[0]
        else:
            if connection.execute("SELECT COUNT(*) FROM accounts").fetchone()[0] >= MAX_ACCOUNTS:
                raise HTTPException(507, "full")
            account_id = connection.execute(
                "INSERT INTO accounts (subject_hash, created_at) VALUES (?, ?)", (owner, moment)).lastrowid
        connection.execute("INSERT INTO sessions VALUES (?, ?, ?, ?)",
                           (digest(token), account_id, moment, moment + SESSION_SECONDS))
        connection.execute(
            "DELETE FROM sessions WHERE account_id = ? AND token_hash NOT IN "
            "(SELECT token_hash FROM sessions WHERE account_id = ? ORDER BY created_at DESC, rowid DESC LIMIT ?)",
            (account_id, account_id, MAX_SESSIONS))
    return {"session": token, "expires_at": moment + SESSION_SECONDS, "is_new": row is None}


@router.post("/sign-out", status_code=204, dependencies=[Depends(private)])
def sign_out(current: Session = Depends(session)):
    with database(current.settings) as connection:
        connection.execute("DELETE FROM sessions WHERE token_hash = ?", (current.token_hash,))
    return Response(status_code=204, headers={"Cache-Control": "no-store"})


@router.get("", dependencies=[Depends(private)])
def account(current: Session = Depends(session)):
    limiter.check("read", str(current.account_id))
    with database(current.settings) as connection:
        row = connection.execute("SELECT bytes, revision, saved_at FROM backups WHERE account_id = ?",
                                 (current.account_id,)).fetchone()
    backup = {"bytes": row[0], "revision": row[1], "saved_at": row[2]} if row else None
    return {"backup": backup, "max_bytes": MAX_BACKUP_BYTES}


@router.put("/backup", dependencies=[Depends(private)])
async def put_backup(request: Request, current: Session = Depends(session)):
    """Saves the sealed file. The caller says which one it is replacing, so one phone never
    silently overwrites what another saved: If-Match with its revision, or If-None-Match: *."""
    limiter.check("write", str(current.account_id))
    expected = request.headers.get("if-match", "").strip().strip('"')
    if not expected and request.headers.get("if-none-match", "").strip() != "*":
        raise HTTPException(428, "say_what_this_replaces")
    sealed = await read_body(request, MAX_BACKUP_BYTES)
    if not sealed:
        raise HTTPException(400, "empty")
    return await run_in_threadpool(store_backup, current, sealed, expected)


def store_backup(current: Session, sealed: bytes, expected: str) -> dict:
    revision, moment = secrets.token_hex(8), now()
    with database(current.settings) as connection:
        still_signed_in(connection, current)
        row = connection.execute("SELECT revision, bytes FROM backups WHERE account_id = ?",
                                 (current.account_id,)).fetchone()
        if (row[0] if row else "") != expected:
            raise HTTPException(412, "another_backup_is_there")
        total = connection.execute("SELECT COALESCE(SUM(bytes), 0) FROM backups").fetchone()[0]
        if total - (row[1] if row else 0) + len(sealed) > MAX_TOTAL_BYTES:
            raise HTTPException(507, "full")
        connection.execute("INSERT OR REPLACE INTO backups VALUES (?, ?, ?, ?, ?)",
                           (current.account_id, sealed, len(sealed), revision, moment))
    return {"bytes": len(sealed), "revision": revision, "saved_at": moment}


@router.get("/backup", dependencies=[Depends(private)])
def get_backup(current: Session = Depends(session)):
    limiter.check("read", str(current.account_id))
    with database(current.settings) as connection:
        still_signed_in(connection, current)
        row = connection.execute("SELECT sealed, revision FROM backups WHERE account_id = ?",
                                 (current.account_id,)).fetchone()
    if not row:
        raise HTTPException(404, "no_backup")
    return Response(bytes(row[0]), media_type="application/octet-stream", headers={
        "ETag": f'"{row[1]}"', "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"})


@router.delete("/backup", status_code=204, dependencies=[Depends(private)])
def delete_backup(current: Session = Depends(session)):
    limiter.check("write", str(current.account_id))
    with database(current.settings) as connection:
        still_signed_in(connection, current)
        connection.execute("DELETE FROM backups WHERE account_id = ?", (current.account_id,))
    return Response(status_code=204, headers={"Cache-Control": "no-store"})


@router.delete("", status_code=204, dependencies=[Depends(private)])
def delete_account(current: Session = Depends(session)):
    """The account, its backup and every phone's session. Nothing is kept."""
    with database(current.settings) as connection:
        still_signed_in(connection, current)
        connection.execute("DELETE FROM accounts WHERE id = ?", (current.account_id,))
    return Response(status_code=204, headers={"Cache-Control": "no-store"})

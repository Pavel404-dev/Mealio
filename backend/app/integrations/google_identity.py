"""Verify Android Google ID tokens locally. Only public signing keys go over HTTP."""

import asyncio
import re
from dataclasses import dataclass
from time import monotonic

import httpx
import jwt
from pydantic import EmailStr, TypeAdapter

_JWKS_URL = "https://www.googleapis.com/oauth2/v3/certs"
_ISSUERS = ("https://accounts.google.com", "accounts.google.com")
_EMAIL = TypeAdapter(EmailStr)


class InvalidGoogleToken(Exception):
    pass


class GoogleUnavailable(Exception):
    pass


@dataclass(frozen=True, repr=False)
class GoogleIdentity:
    subject: str
    email: str
    nonce: str


def _cache_seconds(headers: httpx.Headers) -> int:
    policy = headers.get("cache-control", "").lower()
    if "no-cache" in policy or "no-store" in policy:
        return 0
    seconds = re.search(r"(?:^|,)\s*max-age=(\d+)\b", policy)
    lifetime = int(seconds[1]) if seconds else 300
    age = max(0, int(headers.get("age", "0")))
    return min(3600, max(0, lifetime - age))


async def _fetch_keys() -> tuple[dict[str, jwt.PyJWK], int]:
    try:
        async with httpx.AsyncClient(timeout=3, follow_redirects=False) as client:
            response = await client.get(_JWKS_URL)
            response.raise_for_status()
        document = response.json()
        if not isinstance(document, dict) or not isinstance(document.get("keys"), list):
            raise GoogleUnavailable
        result = {}
        for item in document["keys"]:
            if not isinstance(item, dict):
                raise GoogleUnavailable
            if (item.get("kty"), item.get("alg"), item.get("use")) != (
                "RSA",
                "RS256",
                "sig",
            ):
                continue
            kid = item.get("kid")
            if not isinstance(kid, str) or not kid or kid in result or "d" in item:
                raise GoogleUnavailable
            result[kid] = jwt.PyJWK.from_dict(item, algorithm="RS256")
        if not result:
            raise GoogleUnavailable
        return result, _cache_seconds(response.headers)
    except (
        httpx.HTTPError,
        jwt.PyJWTError,
        ValueError,
        TypeError,
        RecursionError,
        OverflowError,
    ):
        raise GoogleUnavailable from None


class _SigningKeys:
    """One cache per worker. Unknown key IDs cannot force unbounded refreshes."""

    def __init__(self) -> None:
        self.lock = asyncio.Lock()
        self.keys: dict[str, jwt.PyJWK] = {}
        self.expires = self.retry_after = self.next_miss = 0.0

    async def get(self, kid: str) -> jwt.PyJWK:
        async with self.lock:
            now = monotonic()
            fresh = now < self.expires
            if fresh:
                if kid in self.keys:
                    return self.keys[kid]
                if now < self.next_miss:
                    raise InvalidGoogleToken
            if now < self.retry_after:
                raise GoogleUnavailable
            try:
                keys, lifetime = await _fetch_keys()
            except (GoogleUnavailable, TimeoutError):
                self.retry_after = monotonic() + 5
                raise GoogleUnavailable from None
            self.keys = keys
            self.expires = now + lifetime
            if fresh or kid not in keys:
                self.next_miss = now + 30
            if kid not in keys:
                raise InvalidGoogleToken
            return keys[kid]


_keys = _SigningKeys()


async def verify_google_id_token(
    id_token: str, *, web_client_id: str, android_client_id: str
) -> GoogleIdentity:
    """Return verified claims only. AuthService owns one-time nonce consumption."""
    if not web_client_id or not android_client_id or web_client_id == android_client_id:
        raise GoogleUnavailable
    if (
        not isinstance(id_token, str)
        or len(id_token) > 8192
        or not re.fullmatch(r"[\w-]+\.[\w-]+\.[\w-]+", id_token, re.ASCII)
    ):
        raise InvalidGoogleToken

    try:
        header = jwt.get_unverified_header(id_token)
        kid = header.get("kid")
        if (
            header.get("alg") != "RS256"
            or not isinstance(kid, str)
            or not re.fullmatch(r"[a-zA-Z0-9_-]{1,128}", kid)
        ):
            raise InvalidGoogleToken

        # A token may select a known key ID, never a URL, key, or algorithm.
        async with asyncio.timeout(5):
            key = await _keys.get(kid)
        claims = jwt.decode(
            id_token,
            key,
            algorithms=["RS256"],
            issuer=_ISSUERS,
            audience=web_client_id,
            options={
                "require": ["iss", "aud", "iat", "exp", "sub"],
                "strict_aud": True,
                "enforce_minimum_key_length": True,
            },
        )
        subject = claims["sub"]
        nonce, email = claims.get("nonce"), claims.get("email")
        if (
            claims.get("azp") != android_client_id
            or type(claims["iat"]) is not int
            or type(claims["exp"]) is not int
            or not re.fullmatch(r"[!-~]{1,255}", subject)
            or not isinstance(nonce, str)
            or not re.fullmatch(r"[a-zA-Z0-9_-]{43}", nonce)
            or claims.get("email_verified") is not True
            or not isinstance(email, str)
            or not email.isascii()
        ):
            raise InvalidGoogleToken
        email = email.strip().lower()
        if len(email) > 255 or _EMAIL.validate_python(email) != email:
            raise InvalidGoogleToken
        # A previously verified third-party mailbox can change owners.
        domain = email.rpartition("@")[2]
        if domain != "gmail.com" and claims.get("hd") != domain:
            raise InvalidGoogleToken
        return GoogleIdentity(subject=subject, email=email, nonce=nonce)
    except TimeoutError:
        raise GoogleUnavailable from None
    except (jwt.PyJWTError, ValueError, TypeError, RecursionError, OverflowError):
        raise InvalidGoogleToken from None

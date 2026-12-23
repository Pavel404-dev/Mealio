"""Ephemeral test-only keys. All provider requests go to a local mock."""

import asyncio
import time
from functools import partial

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa

from app.integrations import google_identity as google

WEB = "web-test.apps.googleusercontent.com"
ANDROID = "android-test.apps.googleusercontent.com"
NONCE = "aB-" * 14 + "_"
SUBJECT = "123456789012345678901"
verify = partial(
    google.verify_google_id_token, web_client_id=WEB, android_client_id=ANDROID
)


@pytest.fixture(scope="module")
def key():
    return rsa.generate_private_key(public_exponent=65537, key_size=2048)


def _public(key, kid="first"):
    jwk = jwt.algorithms.RSAAlgorithm.to_jwk(key.public_key(), as_dict=True)
    return {**jwk, "kid": kid, "use": "sig", "alg": "RS256"}


def _token(key, *, kid="first", omit=(), **changes):
    now = int(time.time())
    claims = {
        "iss": "https://accounts.google.com",
        "aud": WEB,
        "azp": ANDROID,
        "sub": SUBJECT,
        "iat": now,
        "exp": now + 3600,
        "nonce": NONCE,
        "email": "Example+Test@Gmail.com",
        "email_verified": True,
        **changes,
    }
    for field in omit:
        claims.pop(field)
    return jwt.encode(claims, key, algorithm="RS256", headers={"kid": kid})


@pytest.fixture(autouse=True)
def provider(key, monkeypatch):
    requests, responses = [], []

    async def serve(request):
        assert request.method == "GET"
        assert str(request.url) == "https://www.googleapis.com/oauth2/v3/certs"
        assert not request.content
        assert "authorization" not in request.headers
        requests.append(request)
        await asyncio.sleep(0)
        if responses:
            response = responses.pop(0)
            if isinstance(response, Exception):
                raise response
            return response
        return httpx.Response(
            200, json={"keys": [_public(key)]}, headers={"cache-control": "max-age=90"}
        )

    monkeypatch.setattr(
        httpx,
        "AsyncClient",
        partial(httpx.AsyncClient, transport=httpx.MockTransport(serve)),
    )
    monkeypatch.setattr(google, "_keys", google._SigningKeys())
    return requests, responses


async def test_identity_verifies_signature_and_preserves_opaque_fields(key, provider):
    token = _token(key)
    identities = await asyncio.gather(*(verify(token) for _ in range(6)))
    assert len(provider[0]) == 1
    assert (
        identities
        == [google.GoogleIdentity(SUBJECT, "example+test@gmail.com", NONCE)] * 6
    )
    for secret in (SUBJECT, NONCE, identities[0].email):
        assert secret not in repr(identities[0])
    workspace = await verify(
        _token(
            key, iss="accounts.google.com", email="User@Example.com", hd="example.com"
        )
    )
    assert workspace.email == "user@example.com"


@pytest.mark.parametrize(
    "change",
    [
        {"iss": "https://accounts.google.com.example.org"},
        {"aud": ANDROID},
        {"aud": [WEB]},
        {"azp": WEB},
        {"azp": "other-client"},
        {"sub": ""},
        {"sub": 123},
        {"sub": "a" * 256},
        {"sub": "two words"},
        {"exp": 1},
        {"iat": 9999999999},
        {"iat": "1"},
        {"nbf": 9999999999},
        {"email_verified": "true"},
        {"email_verified": 1},
        {"email_verified": False},
        {"email": "name@gmail.com.example.com"},
        {"email": "name@example.com", "hd": "other.example.com"},
        {"email": "name@example.com", "hd": None},
        {"email": "invalid address"},
        {"email": "person <person@gmail.com>"},
        {"email": "тест@gmail.com"},
        {"email": ["test@gmail.com"]},
        {"nonce": "x" * 42},
        {"nonce": "!" * 43},
        {"nonce": None},
    ],
)
async def test_invalid_claims_are_rejected_without_leaks(key, change, caplog):
    token = _token(key, **change)
    with pytest.raises(google.InvalidGoogleToken) as exc:
        await verify(token)
    assert not str(exc.value)
    for secret in (token, NONCE, SUBJECT, "Example+Test@Gmail.com"):
        assert secret not in caplog.text


@pytest.mark.parametrize(
    "field",
    ["iss", "aud", "azp", "iat", "exp", "sub", "nonce", "email", "email_verified"],
)
async def test_missing_claim_is_rejected(key, field):
    with pytest.raises(google.InvalidGoogleToken):
        await verify(_token(key, omit=(field,)))


async def test_disabled_or_misconfigured_credentials_do_not_send_requests(
    key, provider
):
    for web, android in (("", ANDROID), (WEB, ""), (WEB, WEB)):
        with pytest.raises(google.GoogleUnavailable):
            await google.verify_google_id_token(
                _token(key), web_client_id=web, android_client_id=android
            )
    assert not provider[0]


async def test_bad_headers_do_not_trigger_requests(key, provider):
    wrong = jwt.encode(
        {},
        "not-a-real-application-key" * 2,
        algorithm="HS256",
        headers={"kid": "first"},
    )
    for token in (
        "",
        "no.token",
        "a" * 8193,
        "bad.☃.x",
        wrong,
        _token(key) + " ",
        _token(key, kid="invalid key ID"),
    ):
        with pytest.raises(google.InvalidGoogleToken):
            await verify(token)
    assert not provider[0]


async def test_different_signing_key_is_not_trusted():
    other = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    with pytest.raises(google.InvalidGoogleToken):
        await verify(_token(other))


async def test_rotation_and_bounded_refresh(key, provider):
    requests, responses = provider
    await verify(_token(key))
    rotated = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    responses.append(httpx.Response(200, json={"keys": [_public(rotated, "second")]}))
    await verify(_token(rotated, kid="second"))
    for kid in ("first", "unknown", "another"):
        with pytest.raises(google.InvalidGoogleToken):
            await verify(_token(key, kid=kid))
    assert len(requests) == 2


async def test_expired_cache_cannot_mask_provider_failure(key, provider, monkeypatch):
    requests, responses = provider
    responses.append(
        httpx.Response(
            200,
            json={"keys": [_public(key)]},
            headers={"cache-control": "public, max-age=900", "age": "898"},
        )
    )
    clock = 100
    monkeypatch.setattr(google, "monotonic", lambda: clock)
    await verify(_token(key))
    clock += 1
    await verify(_token(key))
    assert len(requests) == 1
    clock += 2
    responses.append(httpx.ReadTimeout("upstream details"))
    with pytest.raises(google.GoogleUnavailable):
        await verify(_token(key))
    with pytest.raises(google.GoogleUnavailable):
        await verify(_token(key))
    assert len(requests) == 2
    clock += 6
    await verify(_token(key))
    assert len(requests) == 3


@pytest.mark.parametrize(
    "response",
    [
        httpx.Response(503),
        httpx.Response(302, headers={"location": "https://example.com/other"}),
        httpx.Response(200, text="bad document"),
        httpx.Response(200, json={"keys": []}),
        httpx.Response(
            200,
            json={
                "keys": [{"kid": "first", "kty": "RSA", "alg": "RS256", "use": "sig"}]
            },
        ),
        httpx.Response(
            200, json={"keys": [{"kty": "oct", "alg": "HS256", "use": "sig"}]}
        ),
        httpx.ConnectError("unavailable"),
    ],
)
async def test_transport_and_key_errors_fail_closed(key, provider, response):
    requests, responses = provider
    responses.append(response)
    with pytest.raises(google.GoogleUnavailable) as exc:
        await verify(_token(key))
    assert not str(exc.value)
    assert len(requests) == 1

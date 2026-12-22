from base64 import b64decode
from datetime import datetime, timedelta, timezone

import pytest

from app.integrations.tarelino_mail import render_otp_email


_EXPIRY = datetime(2026, 12, 22, 1, 15, tzinfo=timezone(timedelta(hours=2)))


@pytest.mark.parametrize(
    ("locale", "verify_title", "reset_title"),
    [
        ("ru", "Подтвердите почту", "Смена пароля"),
        ("uk", "Підтвердьте пошту", "Зміна пароля"),
        ("sk", "Potvrďte svoj e-mail", "Obnovenie hesla"),
        ("en", "Confirm your email", "Reset your password"),
    ],
)
@pytest.mark.parametrize("reset", [False, True])
def test_otp_message_distinguishes_purpose_in_each_language(
    locale: str, verify_title: str, reset_title: str, reset: bool
) -> None:
    message = render_otp_email(
        reset=reset, code="012345", expires_at=_EXPIRY, locale=locale
    )
    title = reset_title if reset else verify_title
    assert message["subject"] == f"Tarelino — {title}"
    html, text = message["html"], message["text"]
    assert isinstance(html, str) and isinstance(text, str)
    assert f'<html lang="{locale}">' in html
    assert f">{title}</h1>" in html
    assert "012345" not in html.split("<table", 1)[0]
    assert ">012345</div>" in html
    instruction, code, expiry, safety = text.split("\n\n")
    assert code == "012345"
    assert instruction in html and safety in html
    assert "2026-12-21 23:15 UTC" in expiry
    for body in (html, text):
        assert body.count("012345") == 1
        assert "2026-12-21 23:15 UTC" in body
        assert "http" not in body and "href=" not in body


def test_otp_inline_images_and_safe_language_fallback() -> None:
    message = render_otp_email(
        reset=False, code="012345", expires_at=_EXPIRY, locale='"><script>'
    )
    html, attachments = message["html"], message["attachments"]
    assert isinstance(html, str) and isinstance(attachments, list)
    assert '<html lang="en">' in html and "<script>" not in html
    assert message["subject"] == "Tarelino — Confirm your email"
    assert len(attachments) == 2
    for attachment in attachments:
        assert attachment["disposition"] == "inline"
        assert attachment["type"] == "image/png"
        assert f'src="cid:{attachment["content_id"]}"' in html
        content = b64decode(attachment["content"], validate=True)
        assert content.startswith(b"\x89PNG\r\n\x1a\n")


@pytest.mark.parametrize("code", ["12345", "1234567", "1234<5", "٠١٢٣٤٥"])
def test_otp_rejects_bad_code_without_echoing_it(code: str) -> None:
    with pytest.raises(ValueError, match="^Invalid email code format$"):
        render_otp_email(reset=True, code=code, expires_at=_EXPIRY, locale="ru")


def test_otp_rejects_expiration_without_timezone() -> None:
    with pytest.raises(ValueError, match="timezone-aware"):
        render_otp_email(
            reset=False,
            code="012345",
            expires_at=_EXPIRY.replace(tzinfo=None),
            locale="en",
        )

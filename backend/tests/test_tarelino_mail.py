from base64 import b64decode
from datetime import UTC, datetime, timedelta, timezone
from html import unescape
from zoneinfo import ZoneInfo

import pytest

from app.integrations.tarelino_mail import render_otp_email


_EXPIRY = datetime(2026, 12, 22, 1, 15, tzinfo=timezone(timedelta(hours=2)))
_ISSUED = datetime(2026, 12, 21, 23, 5, tzinfo=UTC)


@pytest.mark.parametrize(
    ("locale", "verify_title", "reset_title", "validity"),
    [
        (
            "ru",
            "Подтвердите почту",
            "Смена пароля",
            "Код действует 10 мин после запроса",
        ),
        ("uk", "Підтвердьте пошту", "Зміна пароля", "Код діє 10 хв після запиту"),
        (
            "sk",
            "Potvrďte svoj e-mail",
            "Obnovenie hesla",
            "Kód platí 10 min od vyžiadania",
        ),
        (
            "en",
            "Confirm your email",
            "Reset your password",
            "Valid for 10 min after your request",
        ),
    ],
)
@pytest.mark.parametrize("reset", [False, True])
def test_otp_message_distinguishes_purpose_in_each_language(
    locale: str, verify_title: str, reset_title: str, validity: str, reset: bool
) -> None:
    message = render_otp_email(
        reset=reset, code="012345", issued_at=_ISSUED, expires_at=_EXPIRY, locale=locale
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
    assert expiry.startswith(validity)
    for body in (html, text):
        assert body.count("012345") == 1
        assert validity in body
        assert "UTC" not in body and "2026-" not in body
        assert "http" not in body and "href=" not in body


def test_otp_inline_images_and_safe_language_fallback() -> None:
    message = render_otp_email(
        reset=False,
        code="012345",
        issued_at=_ISSUED,
        expires_at=_EXPIRY,
        locale='"><script>',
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
        render_otp_email(
            reset=True, code=code, issued_at=_ISSUED, expires_at=_EXPIRY, locale="ru"
        )


@pytest.mark.parametrize("naive_start", [False, True])
def test_otp_rejects_timestamps_without_timezone(naive_start: bool) -> None:
    with pytest.raises(ValueError, match="timezone-aware"):
        render_otp_email(
            reset=False,
            code="012345",
            issued_at=_ISSUED.replace(tzinfo=None) if naive_start else _ISSUED,
            expires_at=_EXPIRY if naive_start else _EXPIRY.replace(tzinfo=None),
            locale="en",
        )


@pytest.mark.parametrize(
    ("seconds", "duration"),
    [(300, "5 мин"), (72.8, "1 мин 12 с"), (45, "45 с"), (0.5, "<1 с")],
)
def test_otp_uses_actual_lifetime_without_rounding_up(
    seconds: float, duration: str
) -> None:
    message = render_otp_email(
        reset=False,
        code="012345",
        issued_at=_ISSUED,
        expires_at=_ISSUED + timedelta(seconds=seconds),
        locale="ru",
    )
    for body in (message["html"], message["text"]):
        assert f"Код действует {duration} после запроса" in unescape(body)


def test_otp_across_slovak_daylight_saving_transition() -> None:
    zone = ZoneInfo("Europe/Bratislava")
    message = render_otp_email(
        reset=True,
        code="012345",
        issued_at=datetime(2026, 3, 29, 1, 55, tzinfo=zone),
        expires_at=datetime(2026, 3, 29, 3, 5, tzinfo=zone),
        locale="sk",
    )
    for body in (message["html"], message["text"]):
        assert "Kód platí 10 min od vyžiadania" in body


@pytest.mark.parametrize("seconds", [0, -1])
def test_otp_rejects_nonpositive_lifetimes(seconds: int) -> None:
    with pytest.raises(ValueError, match="expiration must follow issuance"):
        render_otp_email(
            reset=True,
            code="012345",
            issued_at=_ISSUED,
            expires_at=_ISSUED + timedelta(seconds=seconds),
            locale="en",
        )

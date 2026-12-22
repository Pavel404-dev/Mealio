"""Transactional email bodies for Tarelino's six-digit codes."""

import re
from base64 import b64encode
from dataclasses import dataclass
from datetime import UTC, datetime
from functools import cache
from html import escape
from pathlib import Path


@dataclass(frozen=True)
class _Copy:
    verify_title: str
    verify_instruction: str
    reset_title: str
    reset_instruction: str
    valid_for: str
    minute: str
    second: str
    retry: str
    safety: str


_COPY = {
    "en": _Copy(
        verify_title="Confirm your email",
        verify_instruction="Enter this code in Tarelino to finish signing up.",
        reset_title="Reset your password",
        reset_instruction="Enter this code in Tarelino to choose a new password.",
        valid_for="Valid for {duration} after your request",
        minute="min",
        second="sec",
        retry="If the code expires, request a new one in the app.",
        safety="Never share this code. If you didn’t request it, ignore this email.",
    ),
    "ru": _Copy(
        verify_title="Подтвердите почту",
        verify_instruction="Введите код в Tarelino, чтобы завершить регистрацию.",
        reset_title="Смена пароля",
        reset_instruction="Введите код в Tarelino, чтобы задать новый пароль.",
        valid_for="Код действует {duration} после запроса",
        minute="мин",
        second="с",
        retry="Если срок истёк, запросите новый код в приложении.",
        safety="Никому не сообщайте код. Если вы его не запрашивали, проигнорируйте это письмо.",
    ),
    "uk": _Copy(
        verify_title="Підтвердьте пошту",
        verify_instruction="Введіть код у Tarelino, щоб завершити реєстрацію.",
        reset_title="Зміна пароля",
        reset_instruction="Введіть код у Tarelino, щоб задати новий пароль.",
        valid_for="Код діє {duration} після запиту",
        minute="хв",
        second="с",
        retry="Якщо термін дії минув, запитайте новий код у застосунку.",
        safety="Нікому не повідомляйте код. Якщо ви його не запитували, проігноруйте цей лист.",
    ),
    "sk": _Copy(
        verify_title="Potvrďte svoj e-mail",
        verify_instruction="Na dokončenie registrácie zadajte tento kód v aplikácii Tarelino.",
        reset_title="Obnovenie hesla",
        reset_instruction="Ak si chcete nastaviť nové heslo, zadajte tento kód v aplikácii Tarelino.",
        valid_for="Kód platí {duration} od vyžiadania",
        minute="min",
        second="s",
        retry="Ak platnosť kódu vyprší, požiadajte v aplikácii o nový.",
        safety="Kód nikomu neprezrádzajte. Ak ste oň nepožiadali, tento e-mail ignorujte.",
    ),
}


def mail_locale(accept_language: str | None, default: str) -> str:
    """Prefer the highest-weight supported language, retaining order on ties."""
    best = 0.0
    result = default
    for entry in (accept_language or "")[:512].lower().split(","):
        match = re.fullmatch(
            r"([a-z]{2})(?:-[a-z0-9]{1,8})*(?:\s*;\s*q=(0(?:\.\d{0,3})?|1(?:\.0{0,3})?))?",
            entry.strip(),
        )
        if match and match[1] in _COPY:
            weight = float(match[2] or "1")
            if weight > best:
                result, best = match[1], weight
    return result


@cache
def _asset(filename: str) -> str:
    path = Path(__file__).with_name("mail_assets") / filename
    return b64encode(path.read_bytes()).decode("ascii")


def _validity(copy: _Copy, issued_at: datetime, expires_at: datetime) -> str:
    """Measure from issuance, even when a pending signup shortens the code's life."""
    if issued_at.utcoffset() is None or expires_at.utcoffset() is None:
        raise ValueError("Code timestamps must be timezone-aware")
    lifetime = expires_at.astimezone(UTC) - issued_at.astimezone(UTC)
    if lifetime.total_seconds() <= 0:
        raise ValueError("Code expiration must follow issuance")
    minutes, seconds = divmod(int(lifetime.total_seconds()), 60)
    parts = []
    if minutes:
        parts.append(f"{minutes} {copy.minute}")
    if seconds:
        parts.append(f"{seconds} {copy.second}")
    duration = " ".join(parts) or f"<1 {copy.second}"
    return copy.valid_for.format(duration=duration)


def render_otp_email(
    *, reset: bool, code: str, issued_at: datetime, expires_at: datetime, locale: str
) -> dict[str, object]:
    """Build the Mailtrap content fields without recipients, links or tracking."""
    if len(code) != 6 or not code.isascii() or not code.isdecimal():
        raise ValueError("Invalid email code format")

    lang = locale if locale in _COPY else "en"
    copy = _COPY[lang]
    title = copy.reset_title if reset else copy.verify_title
    instruction = copy.reset_instruction if reset else copy.verify_instruction
    validity = _validity(copy, issued_at, expires_at)
    # Pad the preheader to keep codes out of common inbox snippets.
    padding = "&zwnj;&nbsp;" * 64
    html = f"""<!doctype html>
<html lang="{lang}">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{title}</title>
</head>
<body style="margin:0;background:#f2f6f2;color:#103e36;font-family:Arial,Helvetica,sans-serif">
  <div aria-hidden="true" style="display:none;max-height:0;overflow:hidden;mso-hide:all">{instruction}{padding}</div>
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0">
    <tr><td align="center" style="padding:24px 12px">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0"
             style="max-width:480px;text-align:center;background:#fffefa;border-radius:26px">
        <tr><td align="center" bgcolor="#d8f8dc"
                style="border-radius:26px 26px 0 0;padding-top:24px;background-image:linear-gradient(120deg,#fff6c4,#d6f9d4 52%,#9eeacb)">
          <img alt="Tarelino" src="cid:tarelino-logo" width="172" style="display:block;border:0">
          <img alt="" src="cid:tarelino-milo" width="140" style="display:block;border:0;margin-top:12px">
        </td></tr>
        <tr><td style="padding:26px 24px 0">
          <h1 style="margin:0;font-size:26px;line-height:1.2;letter-spacing:-0.6px">{title}</h1>
          <p style="text-wrap:balance;margin:12px 0 20px;font-size:16px;line-height:1.5;color:#405f56">{instruction}</p>
          <div style="background:#e5f7ec;border-radius:18px;padding:18px 6px">
            <div dir="ltr" style="color:#005d49;font:bold 36px/1.2 'Courier New',monospace;letter-spacing:5px;padding-left:5px;white-space:nowrap">{code}</div>
            <div style="text-wrap:balance;margin-top:8px;font-size:14px;line-height:1.5;color:#315d50">{escape(validity)}</div>
          </div>
          <p style="text-wrap:balance;margin:18px 0 22px;color:#405f56;font-size:15px;line-height:1.5">{copy.retry}</p>
        </td></tr>
        <tr><td style="padding:0 24px 24px">
          <p style="text-wrap:balance;margin:0;border-top:1px solid #dfe9e0;padding-top:18px;color:#4f6961;font-size:14px;line-height:1.5">{copy.safety}</p>
        </td></tr>
      </table>
    </td></tr>
  </table>
</body>
</html>"""
    return {
        "subject": f"Tarelino — {title}",
        "text": f"{instruction}\n\n{code}\n\n{validity}. {copy.retry}\n\n{copy.safety}",
        "html": html,
        "attachments": [
            {
                "content": _asset(f"{name}.png"),
                "filename": f"{name}.png",
                "type": "image/png",
                "disposition": "inline",
                "content_id": f"tarelino-{name}",
            }
            for name in ("logo", "milo")
        ],
    }

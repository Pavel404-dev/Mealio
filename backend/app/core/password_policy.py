"""Offline screening for newly chosen passwords. See password_data/README.md."""

import hashlib
from pathlib import Path

_DIGEST_BYTES = hashlib.sha256().digest_size
_DJANGO_SHA256 = "6881187668ff9c19f9b87b394c5d1703bea75966fae6669c1972717129d0818f"
_SUPPLEMENT_SHA256 = "48197e19f8ae92238dab083ac1f1c1a8c0062855f201c33d4c9d434ae647a8ad"


def _load_blocklist(directory: Path) -> frozenset[bytes]:
    # Verify both packaged resources at startup. Do not silently replace a missing
    # or corrupted list with an empty one.
    base = (directory / "django.bin").read_bytes()
    supplement = (directory / "supplement.sha256").read_text(encoding="ascii")
    if (
        hashlib.sha256(base).hexdigest() != _DJANGO_SHA256
        or hashlib.sha256(supplement.encode("ascii")).hexdigest() != _SUPPLEMENT_SHA256
    ):
        raise RuntimeError("Password blocklist integrity check failed")

    entries = {base[i : i + _DIGEST_BYTES] for i in range(0, len(base), _DIGEST_BYTES)}
    entries.update(bytes.fromhex(line) for line in supplement.splitlines())
    if any(len(entry) != _DIGEST_BYTES for entry in entries):
        raise RuntimeError("Invalid password blocklist entry")
    return frozenset(entries)


_BLOCKLIST = _load_blocklist(Path(__file__).with_name("password_data"))


def is_common_password(password: str) -> bool:
    # Only the lookup key is canonicalized. Argon2 receives the original string.
    candidate = password.strip().casefold().encode("utf-8")
    return hashlib.sha256(candidate).digest() in _BLOCKLIST

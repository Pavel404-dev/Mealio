from pathlib import Path

import pytest
from pydantic import ValidationError

from app.core import password_policy
from app.schemas.auth import (
    PasswordResetConfirm,
    PasswordResetOtpConfirm,
    UserLogin,
    UserRegister,
)

_EMAIL = "password-policy@example.com"


@pytest.mark.parametrize(
    "password", ["1" * 15, "  TaReLiNoTaReLiNo  ", " password " + " " * 5]
)
def test_rejects_whole_blocklisted_values_on_new_passwords_only(password: str) -> None:
    for schema, payload in (
        (UserRegister, {"email": _EMAIL, "password": password}),
        (PasswordResetConfirm, {"token": "test-only", "new_password": password}),
        (
            PasswordResetOtpConfirm,
            {"email": _EMAIL, "code": "000001", "new_password": password},
        ),
    ):
        with pytest.raises(ValidationError) as exc:
            schema.model_validate(payload)
        assert exc.value.errors(include_input=False)[0]["type"] == "password_too_common"
        assert password not in str(exc.value)
    login = UserLogin.model_validate({"email": _EMAIL, "password": password})
    assert login.password.get_secret_value() == password


@pytest.mark.parametrize(
    "password", ["ü" * 15, "🌳" * 128, "  Тест TarelinoTarelino + more  "]
)
def test_keeps_allowed_passwords_byte_for_byte(password: str) -> None:
    registration = UserRegister.model_validate({"email": _EMAIL, "password": password})
    assert registration.password.get_secret_value() == password


@pytest.mark.parametrize("length", [14, 129])
def test_length_errors_stay_distinct_from_blocklist(length: int) -> None:
    with pytest.raises(ValidationError) as exc:
        UserRegister.model_validate({"email": _EMAIL, "password": "1" * length})
    assert exc.value.errors(include_input=False)[0]["type"] != "password_too_common"


@pytest.mark.parametrize("name", ["django.bin", "supplement.sha256"])
def test_rejects_missing_or_corrupt_password_data(tmp_path: Path, name: str) -> None:
    source = Path(password_policy.__file__).with_name("password_data")
    for filename in ("django.bin", "supplement.sha256"):
        if filename != name:
            (tmp_path / filename).write_bytes((source / filename).read_bytes())
    with pytest.raises(FileNotFoundError):
        password_policy._load_blocklist(tmp_path)
    (tmp_path / name).write_bytes(b"")
    with pytest.raises(RuntimeError, match="integrity"):
        password_policy._load_blocklist(tmp_path)

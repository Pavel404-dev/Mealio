# Offline password screening

The registration and password-reset request schemas screen a newly chosen
password before any database mutation. A match produces HTTP 422 with
`detail[].type` equal to `password_too_common`. The sign-in schema allows
existing passwords. The lookup compares the entire value after stripping
surrounding whitespace and applying Unicode case folding. Accepted credentials
retain their original case, whitespace and Unicode characters for Argon2id.

The API loads these two resources once per worker at startup. Missing files or
a checksum mismatch stop startup. The lookup performs no network requests and
never records the candidate or its fingerprint.

## Scope and attribution

- `django.bin` contains 19,640 distinct SHA-256 fingerprints derived from
  [Django 5.2.8](https://pypi.org/project/Django/5.2.8/) and its
  [CommonPasswordValidator](https://github.com/django/django/blob/5.2.8/django/contrib/auth/password_validation.py).
  Django credits Royce Williams for the underlying common-password list.
  The Django license is included in [LICENSE-Django](LICENSE-Django).
- Only 48 of those common values have at least 15 characters. Shorter values
  help reject attempts to pad a common password with spaces.
- `supplement.sha256` contains 18 additional whole values of at least 15
  characters covering predictable repetitions, keyboard sequences and the
  Mealio and Tarelino brands. Inclusion of a word within a longer phrase does
  not, by itself, reject the phrase.

This small local list covers a subset of known weak choices. An accepted
password may still have appeared in a breach. It carries no guarantee of
strength. The list has no automatic updates. Before production, review the
coverage of long passwords and plan for updates from a suitably licensed source.

## Reproducing and updating the data

1. Obtain the official `django-5.2.8-py3-none-any.whl` with SHA-256
   `37e687f7bd73ddf043e2b6b97cfe02fcbb11f2dbb3adccc6a2b18c6daa054d7f`.
   Its `django-5.2.8.dist-info/licenses/LICENSE` is copied verbatim.
2. Decompress `django/contrib/auth/common-passwords.txt.gz` inside the wheel,
   decode UTF-8 and split into lines. For each line compute
   `hashlib.sha256(line.strip().casefold().encode("utf-8")).digest()` in
   Python 3.12. Sort the distinct byte strings lexicographically and concatenate
   them without separators. The resulting file has 628,480 bytes.
3. To extend the supplement, use the same lookup convention. Store each unique
   digest in lowercase hexadecimal on its own line, sorted with LF line endings
   and a final newline. Record provenance, license and coverage when updating
   either dataset. Never derive a list from user submissions or logs.
4. Update the corresponding resource checksum in
   [password_policy.py](../password_policy.py), run the schema and API password
   policy tests, then rebuild and restart the service.

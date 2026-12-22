# Mealio Backend

Backend API for the Mealio mobile application.

## Stack

- Python
- FastAPI
- Uvicorn
- PostgreSQL
- SQLAlchemy
- Alembic
- OpenAI Python SDK

## Local Development

From the repository root:

```bash
cd backend
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
copy .env.example .env
uvicorn app.main:app --reload
```

On Linux or macOS, activate the environment and copy the example file with:

```bash
source .venv/bin/activate
cp .env.example .env
```

Health check:

```txt
http://127.0.0.1:8000/health
```

Expected response:

```json
{
  "status": "ok",
  "service": "mealio-backend"
}
```

## Registration rollout

Apply Alembic through `8b48910cbd3c` before starting the updated API. Deploy it
together with a Flutter client that understands the registration proof. The
migration leaves established accounts untouched, including unverified accounts
and users who have changed their email. Never infer an abandoned signup from a
missing verification timestamp. The default `LEGACY_REGISTRATION_ENABLED=false`
returns HTTP 410 on unversioned `POST /api/v1/auth/register`. Older clients need an update
to sign up. Enabling the compatibility switch restores the old 201/409 distinction
and creates accounts exempt from verification. Keep it disabled for external
traffic. Existing accounts retain their previous access. Downgrade is blocked once
any accounts are enrolled in the verification policy.

- Alpha 8 can be installed before updating the Mailtrap Sandbox. It sends
  `Registration-Protocol: proof-v1` on a single `POST /api/v1/auth/register`.
  The pre-upgrade server ignores the header and returns 201/409. With
  `MAILTRAP_CODE_ONLY_SIGNUP=true`, the upgraded server delegates to the same
  rate-limited 202 flow as `/registration-requests`, even with legacy registration
  disabled. Other protocols or a marked request outside code-only mode return 410.
  Do not enable legacy registration to support this build. Public builds use
  `/registration-requests` directly.
- A valid `POST /api/v1/auth/registration-requests` returns the same HTTP 202
  response for a new, pending or existing address. It creates no session.
  Every 202 has a fresh opaque `Registration-Proof` response header and
  `Cache-Control: no-store`. Keep the proof in memory. Do not log it, persist
  it, put it in a link, or display it in a message. The response alone does
  not establish whether an address exists or a message was sent.
- A new signup and its initial link commit together by default. Retrying with
  the same credentials recovers a usable proof without changing the password,
  extending the deadline or sending another message. A different password
  cannot claim a pending attempt. An owner who forgot the original password
  can reset it by email. For a pending signup this discards the original name,
  sessions and proofs, and starts a fresh attempt that still needs verification.
- Include `registration_proof` in the JSON body of both request and confirmation
  calls for verification links and codes. For a pending signup the server
  requires the proof as well as a matching, unused email credential to activate.
  An invalid proof does not consume a code attempt or invalidate a valid link.
  After restarting or changing devices, sign in with the original credentials.
  A successful verification link returns `Registration-Consumed: 1` only if
  the supplied proof was used for activation. A link for an established
  account must not clear an unrelated registration on the phone.
  An authenticated `GET /api/v1/auth/me` provides a fresh proof while pending.
- `REGISTRATION_EXPIRE_HOURS` defaults to 24 (range 1–168). Codes and links
  cannot outlive this deadline. After expiry, the old credentials and sessions
  no longer work. Submitting a new signup replaces only that expired attempt
  with a fresh identity under a row lock. Expiry is enforced on access, not
  by a background deletion job. Downgrade is guarded while any attempt exists.
  Never roll an older API over live pending attempts.
- With [`MAILTRAP_CODE_ONLY_SIGNUP=true`](../docs/staging.md#phone-alpha-registration)
  both signup routes skip automatic mail and link creation. The client requests
  a code explicitly through `POST /api/v1/auth/email-verification/otp/request`.
  This setting does not enable legacy signup or change verification requirements.
- The [transactional mail pilot](../docs/staging.md#transactional-mail-pilot)
  is disabled by default. It restricts signups and OTP requests to specific
  test addresses and disables link issuance and redemption. Both OTP request
  routes accept an optional `Accept-Language` header for the live email only.
  Monitor `reset_code_dispatch_failed` for reset delivery errors.
- `GET /api/v1/auth/me` includes `email_verification_required`. While true,
  product endpoints and profile updates return HTTP 403 with that detail.
  Session management, verification, recovery and public catalog reads remain
  available. Confirmation unlocks the account on the next authorized request.
- Verification email uses in-process background tasks. Monitor the
  `verification_link_dispatch_failed` and `verification_code_dispatch_failed`
  events. Provider acceptance does not guarantee inbox delivery. There is no
  durable queue. The verification code request reports the same configured
  cooldown in seconds via `Retry-After` on all accepted requests.
- Registration and password reset screen new passwords against a small
  [offline list](app/core/password_data/README.md). Sign-in accepts existing credentials.
- Before a public rollout, verify real inbox delivery, platform link association
  and the update path for installed clients. The internal phone build uses codes.

## AI Recipe Generation

The authenticated preview endpoint is:

```http
POST /api/v1/recipes/ai/generate-preview
```

It generates a structured recipe from the current user's pantry, nutrition
profile, and request preferences. The preview is not persisted in the recipes
or ingredients tables.

Configure the provider in `backend/.env` for manual backend development:

```dotenv
OPENAI_API_KEY=
OPENAI_MODEL=gpt-5.6-luna
AI_REQUEST_TIMEOUT_SECONDS=30
```

For Docker Compose, place the same variables in a root `.env` file or export
them in the shell before running `docker compose up --build`. Real API keys
must never be committed or logged.

## Authentication Recovery

Password recovery is available through either a reset link or a six-digit email
OTP. Request responses are intentionally generic for both known and unknown email
addresses. OTP codes are never stored in plaintext; the shared OTP challenge
engine stores a purpose-bound HMAC-SHA256 digest and enforces expiry, resend,
delivery, and failed-attempt limits.

After a successful password reset, every refresh-token session and outstanding
password-reset credential for the user is revoked. Already issued stateless
access JWTs remain valid until their `exp` claim. Immediate access-token
invalidation and the Flutter OTP recovery UI are separate follow-up features.

## Notes

The application loads environment variables from:

```txt
backend/.env
```

Do not commit real `.env` files to the repository.

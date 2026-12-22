# Mealio Frontend

Flutter mobile application for Mealio.

The frontend is part of the Mealio monorepo and communicates with the FastAPI backend located in the `backend/` directory.

## Requirements

- Flutter stable
- Dart stable
- Android Studio
- Android SDK
- Android Emulator or physical Android device

Initial development environment:

```text
Flutter 3.44.8
Dart 3.12.2
```

## Install dependencies

```bash
cd frontend
flutter pub get
```

## API configuration

- The backend origin is supplied through `API_BASE_URL`.
- `AppConfig` adds the `/api/v1` prefix centrally.
- Feature repositories use paths relative to that prefix, for example `/auth/registration-requests`, `/auth/login` and `/auth/me`.

### Android Emulator

```bash
flutter run \
  --dart-define=API_BASE_URL=http://10.0.2.2:8000
```

### Physical Android device

Forward the backend port through USB:

```bash
adb reverse tcp:8000 tcp:8000
```

Run the application:

```bash
flutter run \
  --dart-define=API_BASE_URL=http://127.0.0.1:8000
```

To run on a specific device:

```bash
flutter devices

flutter run -d <device-id> \
  --dart-define=API_BASE_URL=http://127.0.0.1:8000
```

## Authentication

Mealio supports registration, authenticated sessions with access/refresh tokens,
automatic access-token refresh, backend logout, email verification, and password
reset.

```text
App start
    ↓
restore access + refresh token pair
    ↓
GET /auth/me
    ├── email_verification_required → Verify Email
    ├── other valid/refreshable session → Home
    ├── first signed-out visit → Welcome → Register or Login
    └── returning signed-out visit or storage failure → Login

Register
    ↓
POST /auth/registration-requests
    ↓
generic 202 Accepted (only a new account starts email delivery)
    ↓
Verify Email
    ├── follow the verification link
    ├── resend link email if needed
    ├── explicitly request + confirm a six-digit OTP
    └── Continue to Login

Login
    ↓
POST /auth/login
    ↓
save access + refresh token pair
    ↓
GET /auth/me
    ├── email_verification_required → Verify Email
    └── otherwise → Home

Protected request → 401
    ↓
POST /auth/refresh
    ↓
rotate refresh token pair
    ↓
retry original request once

Logout
    ↓
clear local token pair
    ↓
POST /auth/logout (best effort)
    ↓
Login
```

Email verification:

```text
Link:
    /verify-email?token=<opaque-token>
        ↓
    POST /auth/email-verification/confirm

OTP (only after an explicit user action):
    POST /auth/email-verification/otp/request
        ↓
    enter a six-digit ASCII code
        ↓
    POST /auth/email-verification/otp/confirm

Either confirmation method:
    204 No Content
        ├── logged out → verified success → Login
        └── logged in → reload /auth/me → continue only if this session has access
```

### Sign-in and recovery

Typing an email address on Login only edits the form. It does not check the account or send an email. Forgot password reuses the address. Sign-in routes to verification only when the authenticated profile requires it. The staging Alpha uses the legacy profile's `email_verified` flag to decide this in the client.

**Reset by code**

1. The user requests a reset with `POST /auth/password-reset/otp/request`. A generic 202 response opens the code screen regardless of account existence.
2. On `/reset-password/code`, Continue checks for six ASCII digits and displays the new-password screen. Both screens share one in-memory attempt. The app preserves leading zeroes, never places the code or password in the route, and sends no request on Continue or Back.
3. Save password submits the email, code and exact new password to `POST /auth/password-reset/otp/confirm`. This is the first point at which the server checks the code. A rejected or expired code returns to code entry with the old code cleared. Password policy errors keep the user on the second screen. Resending is explicit.
4. A 204 response clears both forms and the local session. The user can sign in again with their address prefilled. Password reset and email verification are independent.

**Reset by link**

`POST /auth/password-reset/request` returns a generic 202. Opening a valid link at `/reset-password?token=<opaque-token>` takes the user directly to password entry. `POST /auth/password-reset/confirm` submits the token and password. A 204 response returns the user to the same signed-out state.

Authentication details:

- The form collects an email address and one 15–128 character password. It preserves spaces in the password. Sign-in remains compatible with existing passwords.
- `POST /auth/registration-requests` returns the same generic 202 for a new signup and a duplicate address. The updated API includes an opaque `Registration-Proof` header on both responses. It provides no login session or information about account ownership. The standard client still accepts a 202 without the header from an earlier API.
- The client keeps the proof in memory for the current address and session only. It sends `registration_proof` in the body of the four public email verification requests when available. Keep proofs out of URLs, logs, analytics and persistent storage. For links without an address, only a 204 with `Registration-Consumed: 1` clears the matching attempt.
- After a lost response, retry with the original email and password. Retrying an active signup with those credentials recovers a proof without another email. After an app restart, sign in with those credentials to receive a fresh proof from `GET /auth/me`. For an expired signup, return to registration and submit again. To correct a typo, edit the address and start a separate signup.
- Password reset requests never include a registration proof. Successful reset by code discards the proof for the matching address. A reset link carries no trusted address, so success discards the attempt active when reset began. Sign in again to continue verification.
- Standard builds offer a link first. Internal phone builds use the code flow below. Opening the code screen, restoring a session or reconnecting never requests another message. Email delivery depends on the provider.
- `GET /auth/me` supplies both `email_verified` and `email_verification_required`. Only the latter restricts access. Existing users retain their previous access. A protected request that receives 403 with `email_verification_required` takes the user to verification without replaying the operation.
- Deploy the [matching API and migration](../backend/README.md#registration-rollout) before enabling this client. The old backend lacks the new endpoint.
- `POST /auth/email-verification/request` is used only for manual resend and keeps enumeration-resistant backend semantics.
- `POST /auth/email-verification/confirm` accepts the opaque verification token and does not require an authenticated session.
- `POST /auth/email-verification/otp/request` returns the same cooldown in the 202 `Retry-After` header for every address. The UI also respects 429 retry delays.
- `POST /auth/email-verification/otp/confirm` sends the email and six-digit code as strings, preserving leading zeroes.
- The `/verify-email` and `/reset-password` routes are public, including while session restoration is in progress.
- Verification tokens, OTP codes, and password-reset tokens are not persisted in secure storage or preferences. OTP values never enter route URLs.
- `POST /auth/password-reset/request` uses the backend's generic enumeration-resistant success semantics.
- `POST /auth/password-reset/confirm` accepts an opaque token and a 15–128 character password; the frontend preserves the password exactly as entered.
- A successful password reset does not auto-login. If a Mealio session is active, the frontend clears it because the backend revokes refresh sessions during reset.
- `POST /auth/login` returns an access/refresh token pair.
- `GET /auth/me` restores and synchronizes the current authenticated user.
- Access and refresh tokens are stored with `flutter_secure_storage`.
- A Dio interceptor adds bearer authentication only to protected requests.
- A failed protected request can trigger one serialized refresh-token rotation and retry.
- Public auth endpoints do not trigger automatic refresh.
- Logout clears local credentials first and sends backend session revocation as a best-effort request.
- Passwords are never stored by the frontend.

### Production link deployment follow-up

Flutter routing for verification and password-reset tokens is implemented independently
from platform domain association. Production Android App Links still require a real
HTTPS domain, Android signing information, `/.well-known/assetlinks.json`, an
Android intent filter, and matching backend `EMAIL_VERIFICATION_URL_BASE` and
`PASSWORD_RESET_URL_BASE` configuration. iOS Universal Links can be configured
separately when iOS deployment becomes a priority.

Not implemented yet:

- production Android App Links domain association;
- iOS Universal Links deployment configuration;
- social login.

## Quality checks

```bash
dart format .
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
```

## Android packages and registration rollout

Default builds use `com.mealio.app` and preserve emulator support. Debug builds
can reach the local HTTP API used by Maestro. Release builds require HTTPS.
The standard client requires the registration API and migration described above.

The internal phone Alpha (`com.mealio.app.tarelinoalpha`) can use a transitional
build while the staging API changes. Only `TARELINO_STAGING_ALPHA` at the exact
HTTPS staging origin below sends `Registration-Protocol: proof-v1` on
`POST /auth/register`. Use test accounts only.

- Older staging servers ignore the header. The app maps both 201 and 409 to the same verification screen. The two statuses remain distinguishable on the network.
- The updated sandbox can return the generic 202 on that same endpoint. This response requires a single `Registration-Proof` header containing 128 lowercase hexadecimal characters. Missing or invalid proofs stop the flow.
- A 410 with `registration_client_update_required` asks the user to update the app and keeps sign-in available. The client never retries registration against another endpoint.

```bash
flutter build apk --release --target-platform android-arm64,android-arm \
  --dart-define=TARELINO_STAGING_ALPHA=true \
  --dart-define=API_BASE_URL=https://backend-staging-362e.up.railway.app
```

After the new API is available on staging, replace the transitional flag above
with `--dart-define=TARELINO_PHONE_ALPHA=true`. This preserves the same Android
application ID and selects the standard `/auth/registration-requests` contract
without sending the transition header.
The two flags are mutually exclusive. Verify against the matching API before
retiring the old build. Changing the package name would install a second app.

Both phone modes use codes for verification and password recovery while app
links are unavailable. Staging sends mail to Mailtrap Sandbox. A registration
can still produce a link email on the server. Tap **Request a code** for the
separate six-digit email or **I already have a code** to enter one without a
new request. Neither button signs the user in. After confirmation, a signed-out
user returns to login with the address filled in.

The UI respects Retry-After on verification requests. Successful legacy
verification and password recovery requests without a delay use a one-minute
resend pause matching the staging default. Code entry stays available during
the pause. Always test with a synthetic address.

For an in-place Alpha update set a higher `--build-number` and sign with the
same internal key. Do not commit keys or APKs. The CI QA key is separate.

### Debug APK

For an internal APK targeting the staging backend, use the manual
[Android staging QA workflow and installation guide](../docs/android-staging-qa.md).
It includes source commit and checksum verification and debug-signing limitations.

```bash
flutter build apk --debug \
  --dart-define=API_BASE_URL=http://10.0.2.2:8000
```

The generated APK is located at:

```text
build/app/outputs/flutter-apk/app-debug.apk
```

## Project structure

```text
lib/
├── main.dart
├── app/
│   ├── app.dart
│   ├── router/
│   └── theme/
├── core/
│   ├── auth/
│   ├── config/
│   ├── network/
│   │   ├── api_client.dart
│   │   ├── auth_interceptor.dart
│   │   ├── dio_provider.dart
│   │   └── token_refresh_coordinator.dart
│   └── storage/
└── features/
    ├── splash/
    ├── auth/
    │   ├── data/
    │   ├── domain/
    │   └── presentation/
    └── home/
```

## Current scope

The frontend contains:

- Material 3 theme;
- Riverpod dependency providers and one global authentication state source;
- GoRouter navigation with protected routes and public email-verification and password-reset routes;
- Dio bearer authentication with serialized automatic token refresh;
- secure access/refresh-token storage;
- session restoration;
- registration and login flows;
- backend logout integration;
- link and OTP email-verification request and confirmation UX;
- password-reset request and confirmation UX;
- authenticated Home dashboard;
- widget, navigation, controller, repository, storage, and interceptor tests.

## Out of scope

This frontend authentication scope does not implement:

- production Android App Links domain association;
- iOS Universal Links deployment configuration;
- social login;
- pantry integration;
- AI recipe generation frontend;
- meal plans;
- shopping lists;
- nutrition analytics;
- premium design, animations, or mascot.

## Localization

English, Russian, Ukrainian and Slovak are generated from `lib/l10n/app_*.arb`
by Flutter `gen_l10n`. Running `flutter pub get` generates ignored Dart files in
`lib/l10n/generated`; do not edit those files manually.

The app chooses the first supported language in the system preference list
(regional variants match by language), with English as the fallback. The language
menu on Login and in the Home AppBar shows the four supported languages and
marks the language currently used by the app. Choosing any language, including
the current device language, applies and saves an override immediately. The
override uses its own secure-storage key, `mealio_locale_override`, independent
of token storage and logout. Read failures fall back to system selection;
write failures keep the current selection for the session and show a localized
notification.
Writes are serialized and a delayed restore cannot overwrite a newer choice.

Language does not determine country, currency, units or time zone. Pantry
quantities remain grams, date-only displays retain ISO dates, and server ingredient
names/categories remain unchanged. Repository failure messages stay compatible;
presentation maps typed failures and pantry operation context to localized text.

When adding UI text:

1. Add a meaningful key in every ARB (en, ru, uk, sk).
2. Declare matching typed placeholders in each catalog. Use ICU plurals for
   counts, and pass opaque server/user strings as values rather than keys.
3. Resolve text during widget build; retain state or typed failures rather than
   storing translated strings.
4. Run the catalog check, generation and affected tests:

```bash
dart run tool/check_l10n.dart
flutter gen-l10n
flutter test test/core/localization
```

The frontend CI runs the catalog check and generation before analysis/tests.
The check rejects missing/extra/empty translations, inconsistent placeholder
contracts and malformed ICU structures; `gen_l10n` validates generator syntax.

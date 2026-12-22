import 'package:flutter_riverpod/flutter_riverpod.dart';

final appConfigProvider = Provider<AppConfig>((ref) {
  return const AppConfig();
});

class AppConfig {
  const AppConfig();

  static const String _configuredApiOrigin = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );

  // Temporary opt-in for the internal APK while staging still serves the
  // 201/409 signup contract. Never infer this mode from an HTTP failure.
  static const _stagingOrigin =
      _configuredApiOrigin == 'https://backend-staging-362e.up.railway.app';
  static const stagingAlpha =
      _stagingOrigin && bool.fromEnvironment('TARELINO_STAGING_ALPHA');

  // Neither phone package has an Android App Links association yet. Keep
  // delivery UX independent of the legacy/new registration API selection.
  static const phoneAlpha =
      stagingAlpha ||
      (_stagingOrigin && bool.fromEnvironment('TARELINO_PHONE_ALPHA'));

  // The separately signed Android QA build uses code delivery on staging,
  // but does not have a phone Alpha package, Google client or legacy signup.
  static const codeOnlyDelivery =
      phoneAlpha ||
      (_stagingOrigin && bool.fromEnvironment('TARELINO_QA_CODE_ONLY'));

  // Legacy verification and both reset APIs silently skip dispatch for
  // one minute after a code request. This is only a local resend hint.
  static const int alphaResendSeconds = 60;

  String get apiV2BaseUrl =>
      apiBaseUrl.replaceFirst(RegExp(r'/api/v1$'), '/api/v2');

  String get apiBaseUrl {
    final normalizedOrigin = _configuredApiOrigin.trim().replaceFirst(
      RegExp(r'/+$'),
      '',
    );

    if (normalizedOrigin.endsWith('/api/v1')) {
      return normalizedOrigin;
    }

    return '$normalizedOrigin/api/v1';
  }
}

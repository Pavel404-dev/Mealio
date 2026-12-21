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
  static const stagingAlpha =
      bool.fromEnvironment('TARELINO_STAGING_ALPHA') &&
      _configuredApiOrigin == 'https://backend-staging-362e.up.railway.app';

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

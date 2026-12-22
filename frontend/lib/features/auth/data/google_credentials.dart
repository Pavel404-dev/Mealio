import 'package:flutter/services.dart';

import '../domain/google_sign_in_failure.dart';

/// The native picker returns null when dismissed. No account data is persisted.
class GoogleCredentials {
  const GoogleCredentials();

  static const _channel = MethodChannel('tarelino/google');

  Future<String?> pick({
    required String webClientId,
    required String nonce,
  }) async {
    try {
      final token = await _channel.invokeMethod<String>('signIn', {
        'webClientId': webClientId,
        'nonce': nonce,
      });
      if (token == null) return null;
      if (token.trim().isNotEmpty) return token;
    } catch (_) {
      // Provider text may contain identity data.
    }
    throw const GoogleSignInFailure(GoogleSignInIssue.unavailable);
  }

  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } on PlatformException {
      // The activity may be closing.
    } on MissingPluginException {
      // The engine is already detached.
    }
  }
}

import 'package:dio/dio.dart';

import '../../../core/auth/auth_token_pair.dart';
import '../../../core/network/api_client.dart';
import '../domain/google_sign_in_failure.dart';

/// Public requests. Only the API session returned by exchange goes to storage.
class GoogleAuthApi {
  const GoogleAuthApi(this._client);

  final ApiClient _client;

  Future<String?> clientId() async {
    final Response<Object?> response;
    try {
      response = await _client.get<Object?>('/auth/google/config');
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == null || status == 408 || status >= 500) {
        throw const GoogleSignInFailure(GoogleSignInIssue.network);
      }
      // An older API without this route must keep the email-only UI.
      return null;
    }
    if (response.statusCode != 200) return null;
    if (response.data case {'web_client_id': final String id}) {
      if (RegExp(
        r'^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$',
      ).hasMatch(id)) {
        return id;
      }
    }
    return null;
  }

  Future<String> challenge() async {
    final body = await _post('/auth/google/challenge', const {});
    if (body case {'nonce': final String nonce}) {
      if (RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(nonce)) return nonce;
    }
    throw const GoogleSignInFailure(GoogleSignInIssue.unexpected);
  }

  Future<AuthTokenPair> exchange(String idToken, String? password) async {
    final body = await _post('/auth/google', {
      'id_token': idToken,
      'password': ?password,
    });
    try {
      return AuthTokenPair.fromJson(body);
    } on FormatException {
      throw const GoogleSignInFailure(GoogleSignInIssue.unexpected);
    }
  }

  Future<Object?> _post(String path, Map<String, String> data) async {
    try {
      final result = await _client.post<Object?>(path, data: data);
      if (result.statusCode == 200) return result.data;
    } on DioException catch (error) {
      final response = error.response;
      if (response == null) {
        throw const GoogleSignInFailure(GoogleSignInIssue.network);
      }
      final status = response.statusCode;
      final body = response.data;
      final detail = body is Map ? body['detail'] : null;
      if (status == 409 &&
          detail == 'google_password_required' &&
          path == '/auth/google' &&
          !data.containsKey('password')) {
        throw const GoogleLinkRequired();
      }
      if (status == 429) {
        final header = response.headers['retry-after']?.singleOrNull;
        final delay = int.tryParse(header ?? '');
        throw GoogleSignInFailure(
          GoogleSignInIssue.rateLimited,
          retryAfterSeconds: delay != null && delay > 0 ? delay : null,
        );
      }
      throw GoogleSignInFailure(switch (status) {
        401
            when detail == 'invalid_credentials' &&
                data.containsKey('password') =>
          GoogleSignInIssue.wrongPassword,
        401 => GoogleSignInIssue.expired,
        403 => GoogleSignInIssue.blocked,
        404 || 503 => GoogleSignInIssue.unavailable,
        _ => GoogleSignInIssue.unexpected,
      });
    }
    throw const GoogleSignInFailure(GoogleSignInIssue.unexpected);
  }
}

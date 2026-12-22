import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_token_pair.dart';
import '../../../core/config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../domain/auth_failure.dart';
import '../domain/auth_user.dart';
import 'google_auth_api.dart';

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    apiClient: ref.watch(apiClientProvider),
    storage: ref.watch(secureStorageServiceProvider),
  );
});

class AuthRepository {
  AuthRepository({
    required ApiClient apiClient,
    required SecureStorageService storage,
  }) : this._(apiClient, storage);

  AuthRepository._(this._apiClient, this._storage);

  final ApiClient _apiClient;
  final SecureStorageService _storage;

  // Only the latest registration or profile read can supply a proof. Keep it
  // out of AuthUser, router state, persistent storage and diagnostic strings.
  _RegistrationProof? _registration;
  int _proofRevision = 0;

  void abandonRegistration() {
    _proofRevision++;
    _registration = null;
  }

  _RegistrationProof? _proofFor(String? email) {
    final proof = _registration;
    if (proof == null) return null;
    if (!_storage.ownsSession(proof.lifetime)) {
      abandonRegistration();
      return null;
    }
    // A verification link received outside the app has no email in its URL.
    if (email != null && proof.email != email.trim().toLowerCase()) return null;
    return proof;
  }

  void _confirmed(_RegistrationProof? proof) {
    // A delayed 204 for a previous attempt must not discard the new one.
    if (proof != null && identical(_registration, proof)) abandonRegistration();
  }

  bool get _stagingAlpha =>
      AppConfig.stagingAlpha &&
      _apiClient.baseUrl == const AppConfig().apiBaseUrl;

  Future<void> register({
    required String email,
    required String password,
    String? fullName,
  }) async {
    final normalizedFullName = fullName?.trim();
    final alpha = _stagingAlpha;
    final address = email.trim().toLowerCase();
    abandonRegistration();
    final revision = _proofRevision;
    final lifetime = sessionLifetime;

    try {
      final response = await _apiClient.post<Object?>(
        alpha ? '/auth/register' : '/auth/registration-requests',
        // The sandbox can switch contracts without replaying credentials.
        // Older staging servers ignore this opt-in and still return 201/409.
        headers: alpha ? const {'Registration-Protocol': 'proof-v1'} : null,
        data: {
          'email': address,
          'full_name': normalizedFullName == null || normalizedFullName.isEmpty
              ? null
              : normalizedFullName,
          'password': password,
        },
      );

      if (alpha && response.statusCode == 201) {
        // Validate and discard the legacy profile. Only login creates a session.
        AuthUser.fromJson(response.data);
        return;
      }

      // The response acknowledges the request, never an identity or a session.
      final body = response.data;
      if (response.statusCode != 202 ||
          body is! Map<String, dynamic> ||
          body['message'] is! String ||
          (body['message'] as String).trim().isEmpty) {
        throw const FormatException('Unexpected registration response');
      }
      final proof = _RegistrationProof.read(
        response.headers,
        address,
        lifetime,
      );
      if (alpha && proof == null) {
        throw const FormatException('Missing or invalid registration proof');
      }
      if (_proofRevision == revision && _storage.ownsSession(lifetime)) {
        _registration = proof;
      }
    } on DioException catch (error) {
      // The staging API still returns 409 on a duplicate. Give the same
      // next step as 201 without resubmitting credentials or requesting email.
      if (alpha && error.response?.statusCode == 409) return;
      throw _mapDioException(error, requestKind: _AuthRequestKind.registration);
    } on FormatException {
      throw AuthFailure.unexpected();
    } catch (_) {
      throw AuthFailure.unexpected();
    }
  }

  Future<void> requestEmailVerification({required String email}) async {
    try {
      final response = await _apiClient.post<Object?>(
        '/auth/email-verification/request',
        data: {
          'email': email.trim().toLowerCase(),
          if (_proofFor(email) case final proof?)
            'registration_proof': proof.value,
        },
      );

      if (response.statusCode != 202) {
        throw const FormatException(
          'Unexpected email verification request status code',
        );
      }
    } on DioException catch (error) {
      throw _mapDioException(
        error,
        requestKind: _AuthRequestKind.emailVerificationRequest,
      );
    } on FormatException {
      throw AuthFailure.unexpected();
    } catch (_) {
      throw AuthFailure.unexpected();
    }
  }

  Future<void> confirmEmailVerification({
    required String token,
    String? email,
  }) async {
    try {
      final proof = _proofFor(email);
      final response = await _apiClient.post<Object?>(
        '/auth/email-verification/confirm',
        data: {
          'token': token,
          if (proof != null) 'registration_proof': proof.value,
        },
      );

      if (response.statusCode != 204) {
        throw const FormatException(
          'Unexpected email verification confirmation status code',
        );
      }
      // The token may confirm a different, pre-existing account. Only the
      // server can associate an addressless link with the current attempt.
      if (email != null ||
          response.headers['registration-consumed']?.singleOrNull == '1') {
        _confirmed(proof);
      }
    } on DioException catch (error) {
      throw _mapDioException(
        error,
        requestKind: _AuthRequestKind.emailVerificationConfirm,
      );
    } on FormatException {
      throw AuthFailure.unexpected();
    } catch (_) {
      throw AuthFailure.unexpected();
    }
  }

  /// Returns an optional resend delay. A 202 does not prove delivery.
  Future<int?> requestEmailVerificationOtp({
    required String email,
    String? languageCode,
  }) async {
    try {
      final response = await _apiClient.post<Object?>(
        '/auth/email-verification/otp/request',
        headers: {'Accept-Language': ?languageCode},
        data: {
          'email': email.trim().toLowerCase(),
          if (_proofFor(email) case final proof?)
            'registration_proof': proof.value,
        },
      );

      if (response.statusCode != 202) {
        throw const FormatException(
          'Unexpected email verification OTP request status code',
        );
      }
      final seconds = _retryAfterSeconds(response.headers);
      // The verification resend policy allows delays of up to one hour.
      return seconds != null && seconds <= 3600 ? seconds : null;
    } on DioException catch (error) {
      throw _mapDioException(
        error,
        requestKind: _AuthRequestKind.emailVerificationOtpRequest,
      );
    } on FormatException {
      throw AuthFailure.unexpected();
    } catch (_) {
      throw AuthFailure.unexpected();
    }
  }

  Future<void> confirmEmailVerificationOtp({
    required String email,
    required String code,
  }) async {
    try {
      final proof = _proofFor(email);
      final response = await _apiClient.post<Object?>(
        '/auth/email-verification/otp/confirm',
        data: {
          'email': email.trim().toLowerCase(),
          'code': code,
          if (proof != null) 'registration_proof': proof.value,
        },
      );

      if (response.statusCode != 204) {
        throw const FormatException(
          'Unexpected email verification OTP confirmation status code',
        );
      }
      _confirmed(proof);
    } on DioException catch (error) {
      throw _mapDioException(
        error,
        requestKind: _AuthRequestKind.emailVerificationOtpConfirm,
      );
    } on FormatException {
      throw AuthFailure.unexpected();
    } catch (_) {
      throw AuthFailure.unexpected();
    }
  }

  Future<void> requestPasswordReset({required String email}) async {
    try {
      final response = await _apiClient.post<Object?>(
        '/auth/password-reset/request',
        data: {'email': email.trim().toLowerCase()},
      );

      if (response.statusCode != 202) {
        throw const FormatException(
          'Unexpected password reset request status code',
        );
      }
    } on DioException catch (error) {
      throw _mapDioException(
        error,
        requestKind: _AuthRequestKind.passwordResetRequest,
      );
    } on FormatException {
      throw AuthFailure.unexpected();
    } catch (_) {
      throw AuthFailure.unexpected();
    }
  }

  Future<void> confirmPasswordReset({
    required String token,
    required String newPassword,
  }) async {
    try {
      // Reset links carry no trusted address. Never send a registration proof
      // to the reset API. On success discard only the original local attempt.
      final proof = _proofFor(null);
      final response = await _apiClient.post<Object?>(
        '/auth/password-reset/confirm',
        data: {'token': token, 'new_password': newPassword},
      );

      if (response.statusCode != 204) {
        throw const FormatException(
          'Unexpected password reset confirmation status code',
        );
      }
      _confirmed(proof);
    } on DioException catch (error) {
      throw _mapDioException(
        error,
        requestKind: _AuthRequestKind.passwordResetConfirm,
      );
    } on FormatException {
      throw AuthFailure.unexpected();
    } catch (_) {
      throw AuthFailure.unexpected();
    }
  }

  Future<void> requestPasswordResetOtp({
    required String email,
    String? languageCode,
  }) async {
    try {
      final response = await _apiClient.post<Object?>(
        '/auth/password-reset/otp/request',
        headers: {'Accept-Language': ?languageCode},
        data: {'email': email.trim().toLowerCase()},
      );

      if (response.statusCode != 202) {
        throw const FormatException(
          'Unexpected password reset OTP request status code',
        );
      }
    } on DioException catch (error) {
      throw _mapDioException(
        error,
        requestKind: _AuthRequestKind.passwordResetOtpRequest,
      );
    } on FormatException {
      throw AuthFailure.unexpected();
    } catch (_) {
      throw AuthFailure.unexpected();
    }
  }

  Future<void> confirmPasswordResetOtp({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    try {
      final proof = _proofFor(email);
      final response = await _apiClient.post<Object?>(
        '/auth/password-reset/otp/confirm',
        data: {
          'email': email.trim().toLowerCase(),
          'code': code,
          'new_password': newPassword,
        },
      );

      if (response.statusCode != 204) {
        throw const FormatException(
          'Unexpected password reset OTP confirmation status code',
        );
      }
      _confirmed(proof);
    } on DioException catch (error) {
      throw _mapDioException(
        error,
        requestKind: _AuthRequestKind.passwordResetOtpConfirm,
      );
    } on FormatException {
      throw AuthFailure.unexpected();
    } catch (_) {
      throw AuthFailure.unexpected();
    }
  }

  int get sessionLifetime => _storage.sessionLifetime;

  Future<String?> googleClientId() => GoogleAuthApi(_apiClient).clientId();

  Future<String> googleChallenge() => GoogleAuthApi(_apiClient).challenge();

  Future<AuthUser> loginWithGoogle({
    required String idToken,
    String? password,
  }) async {
    // A request for password confirmation must leave the session and any
    // pending email proof alone. Only start a lifetime for an issued pair.
    final previous = sessionLifetime;
    final pair = await GoogleAuthApi(_apiClient).exchange(idToken, password);
    if (!_storage.ownsSession(previous)) {
      await _revokeRefreshBestEffort(pair.refreshToken);
      throw const SessionSuperseded();
    }
    return _startSession(issued: pair);
  }

  Future<AuthUser> login({required String email, required String password}) =>
      _startSession(
        request: () => _requestTokenPair(email: email, password: password),
      );

  Future<AuthUser> _startSession({
    Future<AuthTokenPair> Function()? request,
    AuthTokenPair? issued,
  }) async {
    assert((request == null) != (issued == null));
    // End the previous lifetime synchronously, before login network I/O.
    abandonRegistration();
    final cleanup = _storage.deleteTokenPair();
    final lifetime = sessionLifetime;
    AuthTokenPair? pair = issued;
    var saved = false;
    try {
      await cleanup;
      _storage.checkSession(lifetime);
      pair ??= await request!();
      saved = await _storage.writeTokenPairForSession(lifetime, pair);
      if (!saved) throw const SessionSuperseded();
      return await _getCurrentUser(lifetime);
    } catch (error) {
      final superseded = !_storage.ownsSession(lifetime);
      if (saved && !superseded) {
        // End only this login, before any await. The stored refresh token
        // may already have rotated while fetching the profile.
        try {
          final token = await _storage.deleteTokenPairAndGetRefreshToken();
          if (token != null && token.isNotEmpty) {
            unawaited(_revokeRefreshBestEffort(token));
          }
        } catch (_) {
          // Preserve the profile error, even if secure storage is unavailable.
        }
      } else {
        if (pair != null && !saved) {
          await _revokeRefreshBestEffort(pair.refreshToken);
        }
        await _deleteTokenPairBestEffort(lifetime);
      }
      if (superseded) throw const SessionSuperseded();
      if (error is AuthFailure) rethrow;
      throw AuthFailure.unexpected();
    }
  }

  Future<AuthUser> getCurrentUser({String? expectedUserId}) =>
      _getCurrentUser(sessionLifetime, expectedUserId: expectedUserId);

  Future<AuthUser> _getCurrentUser(
    int lifetime, {
    String? expectedUserId,
  }) async {
    try {
      _storage.checkSession(lifetime);
      final revision = ++_proofRevision;
      final response = await _apiClient.get<Object?>(
        '/auth/me',
        sessionLifetime: lifetime,
      );
      _storage.checkSession(lifetime);
      // Client-side routing only. The older staging API does not enforce
      // this restriction server-side.
      final user = AuthUser.fromJson(
        response.data,
        requireVerifiedEmail: _stagingAlpha,
      );
      if (expectedUserId != null && user.id != expectedUserId) {
        throw const FormatException('Unexpected profile owner');
      }
      if (revision == _proofRevision) {
        _registration = user.emailVerified
            ? null
            : _RegistrationProof.read(
                response.headers,
                user.email.toLowerCase(),
                lifetime,
              );
      }
      return user;
    } on SessionSuperseded {
      rethrow;
    } on DioException catch (error) {
      if (error.error is SessionSuperseded ||
          (!_storage.ownsSession(lifetime) &&
              error.response?.statusCode != 401)) {
        throw const SessionSuperseded();
      }
      throw _mapDioException(error, requestKind: _AuthRequestKind.session);
    } catch (_) {
      throw AuthFailure.unexpected();
    }
  }

  Future<AuthUser?> restoreSession() async {
    final lifetime = sessionLifetime;
    final String? storedAccessToken;
    final String? storedRefreshToken;
    try {
      storedAccessToken = await _storage.readSessionAccessToken(lifetime);
      storedRefreshToken = await _storage.readSessionRefreshToken(lifetime);
      _storage.checkSession(lifetime);
    } on SessionSuperseded {
      rethrow;
    } catch (_) {
      throw AuthFailure.unexpected();
    }

    final accessToken = storedAccessToken?.trim();
    final refreshToken = storedRefreshToken?.trim();
    if (accessToken == null || accessToken.isEmpty) {
      if (storedAccessToken != null || storedRefreshToken != null) {
        await _deleteTokenPairBestEffort(lifetime);
      }
      return null;
    }
    if (storedRefreshToken != null &&
        (refreshToken == null || refreshToken.isEmpty)) {
      try {
        await _storage.deleteEmptyRefreshTokenForSession(lifetime);
      } catch (_) {
        // A valid legacy access token can still be checked by /auth/me.
      }
    }
    try {
      return await _getCurrentUser(lifetime);
    } on AuthFailure catch (failure) {
      if (failure.type == AuthFailureType.invalidSession) {
        await _deleteTokenPairBestEffort(lifetime);
        return null;
      }
      rethrow;
    }
  }

  Future<void> _revokeRefreshBestEffort(String refreshToken) async {
    try {
      await _apiClient.post<Object?>(
        '/auth/logout',
        data: {'refresh_token': refreshToken},
      );
    } catch (_) {
      // Local session cleanup must not depend on remote revocation.
    }
  }

  Future<void> logout() async {
    abandonRegistration();
    String? refreshToken;
    Object? cleanupError;

    try {
      refreshToken = await _storage.deleteTokenPairAndGetRefreshToken();
    } catch (error) {
      cleanupError = error;
    }

    if (refreshToken != null && refreshToken.isNotEmpty) {
      await _revokeRefreshBestEffort(refreshToken);
    }

    if (cleanupError != null) {
      throw AuthFailure.unexpected();
    }
  }

  Future<AuthTokenPair> _requestTokenPair({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _apiClient.post<Object?>(
        '/auth/login',
        data: {'email': email.trim(), 'password': password},
      );

      return AuthTokenPair.fromJson(response.data);
    } on DioException catch (error) {
      throw _mapDioException(error, requestKind: _AuthRequestKind.login);
    } on FormatException {
      throw AuthFailure.unexpected();
    } catch (_) {
      throw AuthFailure.unexpected();
    }
  }

  static int? _retryAfterSeconds(Headers? headers) {
    final values = headers?['retry-after'];
    if (values == null || values.length != 1) return null;
    final value = values.single.trim();
    if (!RegExp(r'^[0-9]+$').hasMatch(value)) return null;
    final seconds = int.tryParse(value);
    return seconds != null && seconds > 0 ? seconds : null;
  }

  AuthFailure _mapDioException(
    DioException error, {
    required _AuthRequestKind requestKind,
  }) {
    final statusCode = error.response?.statusCode;

    if (requestKind == _AuthRequestKind.registration && statusCode == 410) {
      if (error.response?.data case {
        'detail': 'registration_client_update_required',
      }) {
        return AuthFailure.registrationUpdateRequired();
      }
    }

    if (requestKind == _AuthRequestKind.login) {
      if (statusCode == 401) {
        return AuthFailure.invalidCredentials();
      }

      if (statusCode == 422) {
        return AuthFailure.validation();
      }
    }

    if (statusCode == 422) {
      final field = switch (requestKind) {
        _AuthRequestKind.registration => 'password',
        _AuthRequestKind.passwordResetConfirm ||
        _AuthRequestKind.passwordResetOtpConfirm => 'new_password',
        _ => null,
      };
      final body = error.response?.data;
      if (body case {'detail': List errors} when field != null) {
        for (final item in errors) {
          if (item case {
            'type': 'password_too_common',
            'loc': ['body', final location],
          } when location == field) {
            return AuthFailure.passwordTooCommon();
          }
        }
      }
      if (requestKind == _AuthRequestKind.registration) {
        return AuthFailure.registrationValidation();
      }
    }

    if (statusCode == 429 &&
        (requestKind == _AuthRequestKind.login ||
            requestKind == _AuthRequestKind.passwordResetRequest ||
            requestKind == _AuthRequestKind.passwordResetConfirm ||
            requestKind == _AuthRequestKind.passwordResetOtpConfirm ||
            requestKind == _AuthRequestKind.registration ||
            requestKind == _AuthRequestKind.emailVerificationRequest ||
            requestKind == _AuthRequestKind.emailVerificationConfirm ||
            requestKind == _AuthRequestKind.passwordResetOtpRequest ||
            requestKind == _AuthRequestKind.emailVerificationOtpRequest ||
            requestKind == _AuthRequestKind.emailVerificationOtpConfirm)) {
      return AuthFailure.rateLimited(
        retryAfterSeconds: _retryAfterSeconds(error.response?.headers),
      );
    }

    if (requestKind == _AuthRequestKind.emailVerificationRequest &&
        statusCode != null) {
      return AuthFailure.emailVerificationRequest();
    }

    if (requestKind == _AuthRequestKind.emailVerificationConfirm &&
        (statusCode == 400 || statusCode == 422)) {
      return AuthFailure.invalidEmailVerification();
    }

    if (requestKind == _AuthRequestKind.emailVerificationOtpRequest) {
      if (statusCode != null) {
        return AuthFailure.emailVerificationOtpRequest();
      }
    }

    if (requestKind == _AuthRequestKind.emailVerificationOtpConfirm) {
      if (statusCode == 400 || statusCode == 422) {
        return AuthFailure.invalidEmailVerificationOtp();
      }
    }

    if (requestKind == _AuthRequestKind.passwordResetRequest &&
        statusCode != null) {
      return AuthFailure.passwordResetRequest();
    }

    if ((requestKind == _AuthRequestKind.passwordResetConfirm ||
            requestKind == _AuthRequestKind.passwordResetOtpConfirm) &&
        statusCode == 400) {
      final data = error.response?.data;
      if (data is Map<String, dynamic> &&
          data['detail'] ==
              'New password must be different from the current password.') {
        return AuthFailure.passwordResetPasswordReuse();
      }
    }

    if (requestKind == _AuthRequestKind.passwordResetConfirm) {
      if (statusCode == 400) {
        return AuthFailure.invalidPasswordReset();
      }

      if (statusCode == 422) {
        return AuthFailure.passwordResetValidation();
      }
    }

    if (requestKind == _AuthRequestKind.passwordResetOtpRequest &&
        statusCode != null) {
      return AuthFailure.passwordResetOtpRequest();
    }

    if (requestKind == _AuthRequestKind.passwordResetOtpConfirm) {
      if (statusCode == 400) {
        return AuthFailure.invalidPasswordResetOtp();
      }

      if (statusCode == 422) {
        return AuthFailure.passwordResetOtpValidation();
      }
    }

    if (requestKind == _AuthRequestKind.session && statusCode == 401) {
      return AuthFailure.invalidSession();
    }

    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
      case DioExceptionType.connectionError:
        return AuthFailure.connection();
      case DioExceptionType.badCertificate:
      case DioExceptionType.badResponse:
      case DioExceptionType.cancel:
      case DioExceptionType.unknown:
        return AuthFailure.unexpected();
    }
  }

  Future<void> _deleteTokenPairBestEffort(int lifetime) async {
    try {
      await _storage.deleteTokenPairIfSessionMatches(lifetime);
    } catch (_) {
      // Keep the original authentication failure as the visible error.
    }
  }
}

class _RegistrationProof {
  const _RegistrationProof(this.email, this.lifetime, this.value);

  final String email;
  final int lifetime;
  final String value;

  static _RegistrationProof? read(Headers headers, String email, int lifetime) {
    final values = headers['registration-proof'];
    if (values == null || values.length != 1) return null;
    final value = values.single;
    if (value.length != 128 || !RegExp(r'^[0-9a-f]{128}$').hasMatch(value)) {
      return null;
    }
    return _RegistrationProof(email, lifetime, value);
  }
}

enum _AuthRequestKind {
  login,
  registration,
  emailVerificationRequest,
  emailVerificationConfirm,
  emailVerificationOtpRequest,
  emailVerificationOtpConfirm,
  passwordResetRequest,
  passwordResetConfirm,
  passwordResetOtpRequest,
  passwordResetOtpConfirm,
  session,
}

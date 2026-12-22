import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../storage/secure_storage_provider.dart';
import 'dio_provider.dart';
import 'session_request.dart';

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(
    ref.watch(dioProvider),
    storage: ref.watch(secureStorageServiceProvider),
  );
});

class ApiClient {
  ApiClient(Dio dio, {SecureStorageService? storage}) : this._(dio, storage);

  ApiClient._(this._dio, this._storage);

  final Dio _dio;
  final SecureStorageService? _storage;

  String get baseUrl => _dio.options.baseUrl;

  Options _options({
    int? lifetime,
    Map<String, String>? headers,
    Duration? receiveTimeout,
  }) {
    final captured = lifetime ?? _storage?.sessionLifetime;
    return Options(
      extra: captured == null ? null : {sessionLifetimeKey: captured},
      headers: headers,
      receiveTimeout: receiveTimeout,
    );
  }

  Future<Response<T>> get<T>(
    String path, {
    Map<String, dynamic>? queryParameters,
    int? sessionLifetime,
    CancelToken? cancelToken,
  }) {
    return _dio.get<T>(
      path,
      queryParameters: queryParameters,
      options: _options(lifetime: sessionLifetime),
      cancelToken: cancelToken,
    );
  }

  Future<Response<T>> post<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    Duration? receiveTimeout,
    int? sessionLifetime,
    CancelToken? cancelToken,
  }) {
    return _dio.post<T>(
      path,
      data: data,
      queryParameters: queryParameters,
      options: _options(
        lifetime: sessionLifetime,
        headers: headers,
        receiveTimeout: receiveTimeout,
      ),
      cancelToken: cancelToken,
    );
  }

  Future<Response<T>> patch<T>(
    String path, {
    Object? data,
    int? sessionLifetime,
    CancelToken? cancelToken,
  }) {
    return _dio.patch<T>(
      path,
      data: data,
      options: _options(lifetime: sessionLifetime),
      cancelToken: cancelToken,
    );
  }

  Future<Response<T>> delete<T>(
    String path, {
    int? sessionLifetime,
    CancelToken? cancelToken,
  }) {
    return _dio.delete<T>(
      path,
      options: _options(lifetime: sessionLifetime),
      cancelToken: cancelToken,
    );
  }
}

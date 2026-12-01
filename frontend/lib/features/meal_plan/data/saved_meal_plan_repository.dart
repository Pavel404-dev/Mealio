import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../domain/meal_plan_nutrition.dart';
import '../domain/saved_meal_plan.dart';

final savedMealPlanRepositoryProvider = Provider<SavedMealPlanRepository>((
  ref,
) {
  final config = ref.watch(appConfigProvider);
  return SavedMealPlanRepository(
    apiClient: ref.watch(apiClientProvider),
    storage: ref.watch(secureStorageServiceProvider),
    apiV1BaseUrl: config.apiBaseUrl,
    apiV2BaseUrl: config.apiV2BaseUrl,
  );
});

class SavedMealPlanRepository {
  SavedMealPlanRepository({
    required ApiClient apiClient,
    required SecureStorageService storage,
    required String apiV1BaseUrl,
    required String apiV2BaseUrl,
  }) : this._(
         apiClient,
         storage,
         '$apiV1BaseUrl/meal-plans',
         '$apiV2BaseUrl/meal-plans',
       );

  SavedMealPlanRepository._(
    this._apiClient,
    this._storage,
    this._v1Url,
    this._v2Url,
  );

  final ApiClient _apiClient;
  final SecureStorageService _storage;
  final String _v1Url;
  final String _v2Url;

  Future<SavedMealPlan> save({
    required MealPlanSaveRequest request,
    required String idempotencyKey,
    required int lifetime,
    required CancelToken cancelToken,
  }) => _request(
    lifetime: lifetime,
    cancelToken: cancelToken,
    status: 201,
    send: () => _apiClient.post<Object?>(
      _v2Url,
      data: request.toJson(),
      headers: {'Idempotency-Key': idempotencyKey},
      sessionLifetime: lifetime,
      cancelToken: cancelToken,
    ),
    parse: SavedMealPlan.fromJson,
  );

  Future<List<SavedMealPlan>> list({
    required int lifetime,
    required CancelToken cancelToken,
  }) async {
    const limit = 50;
    final plans = <String, SavedMealPlan>{};
    for (var offset = 0; ; offset += limit) {
      final page = await _request(
        lifetime: lifetime,
        cancelToken: cancelToken,
        send: () => _apiClient.get<Object?>(
          _v2Url,
          queryParameters: {'limit': limit, 'offset': offset},
          sessionLifetime: lifetime,
          cancelToken: cancelToken,
        ),
        parse: (data) => _list(data).map(SavedMealPlan.fromJson).toList(),
      );
      for (final plan in page) {
        plans[plan.id] = plan;
      }
      if (page.length < limit) return List.unmodifiable(plans.values);
    }
  }

  Future<SavedMealPlan> get({
    required String id,
    required int lifetime,
    required CancelToken cancelToken,
  }) => _request(
    lifetime: lifetime,
    cancelToken: cancelToken,
    send: () => _apiClient.get<Object?>(
      '$_v2Url/${Uri.encodeComponent(id)}',
      queryParameters: {'include_nutrition': true},
      sessionLifetime: lifetime,
      cancelToken: cancelToken,
    ),
    parse: (data) {
      final plan = SavedMealPlan.fromJson(data);
      if (plan.id != id) throw const FormatException('Mismatched saved plan');
      return plan;
    },
  );

  Future<Map<DateTime, MealPlanNutrition>> dailyNutrition({
    required String id,
    required int lifetime,
    required CancelToken cancelToken,
  }) => _request(
    lifetime: lifetime,
    cancelToken: cancelToken,
    send: () => _apiClient.get<Object?>(
      '$_v1Url/${Uri.encodeComponent(id)}/daily-summary',
      sessionLifetime: lifetime,
      cancelToken: cancelToken,
    ),
    parse: parseMealPlanDailyNutrition,
  );

  Future<T> _request<T>({
    required int lifetime,
    required CancelToken cancelToken,
    required Future<Response<Object?>> Function() send,
    required T Function(Object?) parse,
    int status = 200,
  }) async {
    try {
      _storage.checkSession(lifetime);
      if (cancelToken.isCancelled) throw cancelToken.cancelError!;
      final response = await send();
      _storage.checkSession(lifetime);
      if (cancelToken.isCancelled) throw cancelToken.cancelError!;
      if (response.statusCode != status) {
        throw const FormatException('Unexpected saved plan status');
      }
      return parse(response.data);
    } on DioException catch (error) {
      _storage.checkSession(lifetime);
      if (error.error is SessionSuperseded) throw const SessionSuperseded();
      if (error.type == DioExceptionType.cancel) rethrow;
      throw switch (error.response?.statusCode) {
        404 => SavedMealPlanFailure.unavailable,
        429 => SavedMealPlanFailure.rateLimited,
        _ => switch (error.type) {
          DioExceptionType.connectionTimeout ||
          DioExceptionType.sendTimeout ||
          DioExceptionType.receiveTimeout ||
          DioExceptionType.transformTimeout ||
          DioExceptionType.connectionError => SavedMealPlanFailure.connection,
          _ => SavedMealPlanFailure.unexpected,
        },
      };
    } on FormatException {
      throw SavedMealPlanFailure.unexpected;
    }
  }
}

List<Object?> _list(Object? value) {
  if (value is! List) throw const FormatException('Invalid meal plans list');
  return value;
}

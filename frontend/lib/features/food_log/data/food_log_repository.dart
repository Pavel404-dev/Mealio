import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../domain/food_log.dart';

final foodLogRepositoryProvider = Provider<FoodLogRepository>((ref) {
  return FoodLogRepository(
    ref.watch(apiClientProvider),
    ref.watch(secureStorageServiceProvider),
  );
});

class FoodLogRepository {
  FoodLogRepository(this._apiClient, this._storage);

  final ApiClient _apiClient;
  final SecureStorageService _storage;

  static const _path = '/food-log';

  Future<FoodLogDay> loadDay(
    DateTime date, {
    required int lifetime,
    required CancelToken cancelToken,
  }) {
    return _request(
      lifetime: lifetime,
      cancelToken: cancelToken,
      expectedStatus: 200,
      send: () => _apiClient.get<Object?>(
        '$_path/v3',
        queryParameters: foodLogDayBounds(date),
        sessionLifetime: lifetime,
        cancelToken: cancelToken,
      ),
      parse: FoodLogDay.fromJson,
    );
  }

  Future<FoodLogEntry> addRecipe({
    required String requestId,
    required String recipeId,
    DateTime? expectedUpdatedAt,
    required DateTime consumedAt,
    required String servings,
    required int lifetime,
    required CancelToken cancelToken,
  }) => _request(
    lifetime: lifetime,
    cancelToken: cancelToken,
    expectedStatus: 201,
    send: () => _apiClient.post<Object?>(
      _path,
      data: {
        'request_id': requestId,
        'recipe_id': recipeId,
        if (expectedUpdatedAt != null)
          'expected_recipe_updated_at': expectedUpdatedAt
              .toUtc()
              .toIso8601String(),
        'consumed_at': consumedAt.toUtc().toIso8601String(),
        'servings': servings,
      },
      sessionLifetime: lifetime,
      cancelToken: cancelToken,
    ),
    parse: (data) {
      final entry = FoodLogEntry.fromJson(data);
      if (expectedUpdatedAt != null &&
          (entry.source != FoodLogSource.recipe ||
              data is! Map ||
              data['recipe_id'] != recipeId)) {
        throw const FormatException('Mismatched recipe receipt');
      }
      return entry;
    },
  );

  Future<FoodLogEntry> update(
    String entryId, {
    DateTime? consumedAt,
    String? servings,
    String? quantityG,
    required int lifetime,
    required CancelToken cancelToken,
  }) => _request(
    lifetime: lifetime,
    cancelToken: cancelToken,
    expectedStatus: 200,
    send: () => _apiClient.patch<Object?>(
      '$_path/v2/${Uri.encodeComponent(entryId)}',
      data: {
        if (consumedAt != null)
          'consumed_at': consumedAt.toUtc().toIso8601String(),
        'servings': ?servings,
        'quantity_g': ?quantityG,
      },
      sessionLifetime: lifetime,
      cancelToken: cancelToken,
    ),
    parse: (data) {
      final entry = FoodLogEntry.fromJson(data);
      if (entry.id != entryId) {
        throw const FormatException('Mismatched food log entry');
      }
      return entry;
    },
  );

  Future<FoodLogEntry> addIngredient({
    required String requestId,
    required String ingredientId,
    required DateTime consumedAt,
    required String quantityG,
    required int lifetime,
    required CancelToken cancelToken,
  }) => _request(
    lifetime: lifetime,
    cancelToken: cancelToken,
    expectedStatus: 201,
    send: () => _apiClient.post<Object?>(
      '$_path/ingredients',
      data: {
        'request_id': requestId,
        'ingredient_id': ingredientId,
        'consumed_at': consumedAt.toUtc().toIso8601String(),
        'quantity_g': quantityG,
      },
      sessionLifetime: lifetime,
      cancelToken: cancelToken,
    ),
    parse: FoodLogEntry.fromJson,
  );

  Future<FoodLogEntry> addMeal({
    required String requestId,
    required String title,
    required DateTime consumedAt,
    required List<FoodLogIngredientAmount> ingredients,
    required int lifetime,
    required CancelToken cancelToken,
  }) => _request(
    lifetime: lifetime,
    cancelToken: cancelToken,
    expectedStatus: 201,
    send: () => _apiClient.post<Object?>(
      '$_path/meals',
      data: {
        'request_id': requestId,
        'title': title,
        'consumed_at': consumedAt.toUtc().toIso8601String(),
        'ingredients': ingredients.map(_ingredientPayload).toList(),
      },
      sessionLifetime: lifetime,
      cancelToken: cancelToken,
    ),
    parse: (data) => _parseMeal(data),
  );

  Future<FoodLogEntry> updateMeal(
    String entryId, {
    String? title,
    DateTime? consumedAt,
    List<FoodLogIngredientAmount>? ingredients,
    required int lifetime,
    required CancelToken cancelToken,
  }) => _request(
    lifetime: lifetime,
    cancelToken: cancelToken,
    expectedStatus: 200,
    send: () => _apiClient.patch<Object?>(
      '$_path/meals/${Uri.encodeComponent(entryId)}',
      data: {
        'title': ?title,
        if (consumedAt != null)
          'consumed_at': consumedAt.toUtc().toIso8601String(),
        if (ingredients != null)
          'ingredients': ingredients.map(_ingredientPayload).toList(),
      },
      sessionLifetime: lifetime,
      cancelToken: cancelToken,
    ),
    parse: (data) => _parseMeal(data, entryId: entryId),
  );

  Map<String, String> _ingredientPayload(FoodLogIngredientAmount item) => {
    'ingredient_id': item.ingredientId,
    'quantity_g': item.quantityG,
  };

  FoodLogEntry _parseMeal(Object? data, {String? entryId}) {
    final entry = FoodLogEntry.fromJson(data);
    if (!entry.isMeal || (entryId != null && entry.id != entryId)) {
      throw const FormatException('Mismatched food log meal');
    }
    return entry;
  }

  Future<void> delete(
    String entryId, {
    required int lifetime,
    required CancelToken cancelToken,
  }) => _request<void>(
    lifetime: lifetime,
    cancelToken: cancelToken,
    expectedStatus: 204,
    send: () => _apiClient.delete<Object?>(
      '$_path/v2/${Uri.encodeComponent(entryId)}',
      sessionLifetime: lifetime,
      cancelToken: cancelToken,
    ),
    parse: (_) {},
  );

  void _checkRequest(int lifetime, CancelToken cancelToken) {
    _storage.checkSession(lifetime);
    if (cancelToken.isCancelled) throw cancelToken.cancelError!;
  }

  Future<T> _request<T>({
    required int lifetime,
    required CancelToken cancelToken,
    required int expectedStatus,
    required Future<Response<Object?>> Function() send,
    required T Function(Object?) parse,
  }) async {
    try {
      _checkRequest(lifetime, cancelToken);
      final response = await send();
      _checkRequest(lifetime, cancelToken);
      if (response.statusCode != expectedStatus) {
        throw const FormatException('Unexpected food log response status');
      }
      return parse(response.data);
    } on DioException catch (error) {
      _checkRequest(lifetime, cancelToken);
      if (error.error is SessionSuperseded) throw const SessionSuperseded();
      if (error.type == DioExceptionType.cancel) rethrow;
      final payload = error.response?.data;
      final detail = payload is Map ? payload['detail'] : null;
      final code = detail is Map ? detail['code'] : null;
      throw switch (error.response?.statusCode) {
        401 => FoodLogFailure.sessionExpired,
        404 => FoodLogFailure.unavailable,
        409 when code == 'recipe_changed' => FoodLogFailure.unavailable,
        409 => FoodLogFailure.conflict,
        422 when code == 'incomplete_recipe_nutrition' =>
          FoodLogFailure.incompleteNutrition,
        422 when code == 'incomplete_ingredient_nutrition' =>
          FoodLogFailure.incompleteIngredientNutrition,
        422 => FoodLogFailure.validation,
        429 => FoodLogFailure.rateLimited,
        _ => switch (error.type) {
          DioExceptionType.connectionTimeout ||
          DioExceptionType.sendTimeout ||
          DioExceptionType.receiveTimeout ||
          DioExceptionType.transformTimeout ||
          DioExceptionType.connectionError => FoodLogFailure.connection,
          _ => FoodLogFailure.unexpected,
        },
      };
    } on FormatException {
      throw FoodLogFailure.unexpected;
    }
  }
}

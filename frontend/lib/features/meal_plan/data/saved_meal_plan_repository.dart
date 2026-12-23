import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../food_log/domain/food_log.dart';
import '../domain/meal_plan_nutrition.dart';
import '../domain/plan_shopping_item.dart';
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
  }) => _plans(lifetime: lifetime, cancelToken: cancelToken);

  /// The list API matches overlapping ranges, including open-ended plans.
  /// Use the first matching *item* in server order, then load its log links.
  Future<SavedMealPlan?> forDay({
    required DateTime date,
    required int lifetime,
    required CancelToken cancelToken,
  }) async {
    final matches = await _plans(
      date: date,
      lifetime: lifetime,
      cancelToken: cancelToken,
    );
    if (matches.isEmpty) return null;
    return get(
      includeFoodLog: true,
      id: matches.first.id,
      lifetime: lifetime,
      cancelToken: cancelToken,
    );
  }

  Future<List<SavedMealPlan>> _plans({
    DateTime? date,
    required int lifetime,
    required CancelToken cancelToken,
  }) async {
    const limit = 50;
    final day = date == null
        ? null
        : DateTime.utc(date.year, date.month, date.day);
    final dayText = day?.toIso8601String().split('T').first;
    final plans = <String, SavedMealPlan>{};
    for (var offset = 0; ; offset += limit) {
      final page = await _request(
        lifetime: lifetime,
        cancelToken: cancelToken,
        send: () => _apiClient.get<Object?>(
          _v2Url,
          queryParameters: {
            'limit': limit,
            'offset': offset,
            'from_date': ?dayText,
            'to_date': ?dayText,
          },
          sessionLifetime: lifetime,
          cancelToken: cancelToken,
        ),
        parse: (data) => _list(data).map(SavedMealPlan.fromJson).toList(),
      );
      for (final plan in page) {
        if (day == null) {
          plans[plan.id] = plan;
        } else if (plan.meals.any((meal) => meal.date == day)) {
          return [plan];
        }
      }
      if (page.length < limit) return List.unmodifiable(plans.values);
    }
  }

  Future<SavedMealPlan> get({
    bool includeFoodLog = false,
    required String id,
    required int lifetime,
    required CancelToken cancelToken,
  }) => _request(
    lifetime: lifetime,
    cancelToken: cancelToken,
    send: () => _apiClient.get<Object?>(
      '$_v2Url/${Uri.encodeComponent(id)}',
      queryParameters: {
        'include_nutrition': true,
        if (includeFoodLog) 'include_food_log': true,
      },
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

  Future<List<PlanShoppingItem>> shoppingList({
    required String planId,
    required int lifetime,
    required CancelToken cancelToken,
  }) => _request(
    lifetime: lifetime,
    cancelToken: cancelToken,
    send: () => _apiClient.get<Object?>(
      '$_v1Url/${Uri.encodeComponent(planId)}/shopping-list',
      queryParameters: {'subtract_pantry': true},
      sessionLifetime: lifetime,
      cancelToken: cancelToken,
    ),
    parse: PlanShoppingItem.parseList,
  );

  Future<MealPlanNutrition> markEaten({
    required String planId,
    required PlannedMeal meal,
    required DateTime consumedAt,
    required int lifetime,
    required CancelToken cancelToken,
  }) async {
    final itemId = meal.id;
    if (itemId == null) throw SavedMealPlanFailure.unavailable;
    return _request(
      lifetime: lifetime,
      cancelToken: cancelToken,
      failureStatuses: const {
        409: SavedMealPlanFailure.mealChanged,
        422: SavedMealPlanFailure.invalidLog,
      },
      send: () => _apiClient.post<Object?>(
        '${_mealPath(planId, itemId)}/eaten',
        data: {
          ...meal.toJson(),
          if (meal.servings == null) 'planned_servings': null,
          'consumed_at': consumedAt.toUtc().toIso8601String(),
          'day': foodLogDayBounds(meal.date),
        },
        sessionLifetime: lifetime,
        cancelToken: cancelToken,
      ),
      parse: (data) {
        if (data is! Map<String, dynamic> ||
            data['item_id'] != itemId ||
            FoodLogEntry.fromJson(data['entry']).source !=
                FoodLogSource.recipe) {
          throw const FormatException('Mismatched planned meal log');
        }
        return MealPlanNutrition.fromJson(data['daily_nutrition']);
      },
    );
  }

  Future<MealReplacementPreview> previewReplacement({
    required String planId,
    required PlannedMeal meal,
    required int lifetime,
    required CancelToken cancelToken,
  }) async {
    final itemId = meal.id;
    if (itemId == null) throw SavedMealPlanFailure.ineligibleReplacement;
    return _request(
      lifetime: lifetime,
      cancelToken: cancelToken,
      failureStatuses: const {
        409: SavedMealPlanFailure.ineligibleReplacement,
        422: SavedMealPlanFailure.noReplacement,
      },
      send: () => _apiClient.get<Object?>(
        '${_mealPath(planId, itemId)}/replacement-preview',
        sessionLifetime: lifetime,
        cancelToken: cancelToken,
      ),
      parse: (data) => MealReplacementPreview.fromJson(data, meal),
    );
  }

  Future<PlannedMeal> confirmReplacement({
    required String planId,
    required PlannedMeal meal,
    required MealReplacementPreview preview,
    required int lifetime,
    required CancelToken cancelToken,
  }) async {
    final itemId = meal.id;
    if (itemId == null) throw SavedMealPlanFailure.ineligibleReplacement;
    return _request(
      lifetime: lifetime,
      cancelToken: cancelToken,
      failureStatuses: const {409: SavedMealPlanFailure.replacementChanged},
      send: () => _apiClient.post<Object?>(
        '${_mealPath(planId, itemId)}/replacement',
        data: {'preview_id': preview.id},
        sessionLifetime: lifetime,
        cancelToken: cancelToken,
      ),
      parse: (data) {
        final saved = PlannedMeal.fromJson(data);
        if (saved.id != itemId ||
            saved.date != meal.date ||
            saved.mealType != meal.mealType ||
            saved.recipeId != preview.recipeId ||
            saved.servings != preview.servings) {
          throw const FormatException('Mismatched saved replacement');
        }
        return saved;
      },
    );
  }

  String _mealPath(String planId, String itemId) =>
      '$_v2Url/${Uri.encodeComponent(planId)}/items/${Uri.encodeComponent(itemId)}';

  Future<T> _request<T>({
    required int lifetime,
    required CancelToken cancelToken,
    required Future<Response<Object?>> Function() send,
    required T Function(Object?) parse,
    int status = 200,
    Map<int, SavedMealPlanFailure> failureStatuses = const {},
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
      if (error.response case Response(
        statusCode: 422,
        data: {'detail': {'code': 'incomplete_recipe_nutrition'}},
      )) {
        throw SavedMealPlanFailure.incompleteNutrition;
      }
      final failure = failureStatuses[error.response?.statusCode];
      if (failure != null) throw failure;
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

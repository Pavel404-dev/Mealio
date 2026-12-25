import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../nutrition/domain/suggestion_reason.dart';
import '../domain/meal_plan_preview.dart';
import '../domain/meal_plan_preview_failure.dart';

final mealPlanPreviewRepositoryProvider = Provider<MealPlanPreviewRepository>((
  ref,
) {
  return MealPlanPreviewRepository(
    apiClient: ref.watch(apiClientProvider),
    storage: ref.watch(secureStorageServiceProvider),
    apiV2BaseUrl: ref.watch(appConfigProvider).apiV2BaseUrl,
  );
});

class MealPlanPreviewRepository {
  MealPlanPreviewRepository({
    required ApiClient apiClient,
    required SecureStorageService storage,
    required String apiV2BaseUrl,
  }) : this._(
         apiClient,
         storage,
         '$apiV2BaseUrl/meal-plans/ai/generate-preview',
       );

  MealPlanPreviewRepository._(this._apiClient, this._storage, this._url);

  final ApiClient _apiClient;
  final SecureStorageService _storage;
  final String _url;

  Future<MealPlanPreview> generate({
    required MealPlanPreviewRequest request,
    required String idempotencyKey,
    required int lifetime,
    required CancelToken cancelToken,
  }) async {
    try {
      _storage.checkSession(lifetime);
      final result = await _apiClient.post<Object?>(
        _url,
        data: request.toJson(),
        headers: {'Idempotency-Key': idempotencyKey},
        // The server deadline can be configured up to 120 seconds.
        receiveTimeout: const Duration(seconds: 130),
        sessionLifetime: lifetime,
        cancelToken: cancelToken,
      );
      _storage.checkSession(lifetime);
      if (cancelToken.isCancelled) throw cancelToken.cancelError!;
      if (result.statusCode != 200) {
        throw const FormatException('Unexpected meal plan preview status');
      }
      return MealPlanPreview.fromJson(result.data, request);
    } on DioException catch (error) {
      _storage.checkSession(lifetime);
      if (error.error is SessionSuperseded) throw const SessionSuperseded();
      if (error.type == DioExceptionType.cancel) rethrow;
      final response = error.response;
      if (response != null && response.statusCode == 422) {
        throw _rejection(response, request);
      }
      throw MealPlanPreviewFailure(switch (error.response?.statusCode) {
        401 => MealPlanPreviewFailureType.authentication,
        409 =>
          error.response?.headers.value('retry-after') == null
              ? MealPlanPreviewFailureType.inputsChanged
              : MealPlanPreviewFailureType.inProgress,
        429 => MealPlanPreviewFailureType.rateLimited,
        502 || 503 => MealPlanPreviewFailureType.providerUnavailable,
        _ => switch (error.type) {
          DioExceptionType.connectionTimeout ||
          DioExceptionType.sendTimeout ||
          DioExceptionType.receiveTimeout ||
          DioExceptionType.transformTimeout ||
          DioExceptionType.connectionError =>
            MealPlanPreviewFailureType.connection,
          _ => MealPlanPreviewFailureType.unexpected,
        },
      });
    } on FormatException {
      throw const MealPlanPreviewFailure(MealPlanPreviewFailureType.unexpected);
    }
  }
}

MealPlanPreviewFailure _rejection(
  Response<dynamic> response,
  MealPlanPreviewRequest request,
) {
  final reason = SuggestionReason.parse(response.headers['x-mealio-reason']);
  // Older servers omit headers. Recognize only their known response shapes.
  final type = switch (reason) {
    SuggestionReason.allergens =>
      MealPlanPreviewFailureType.insufficientAllergenCoverage,
    SuggestionReason.excluded => MealPlanPreviewFailureType.excludedIngredients,
    SuggestionReason.diet => MealPlanPreviewFailureType.dietMismatch,
    SuggestionReason.invalidParameters =>
      MealPlanPreviewFailureType.invalidParameters,
    SuggestionReason.noRecipes => MealPlanPreviewFailureType.noEligibleRecipes,
    null => switch (response.data) {
      {'detail': List()} || {'detail': 'Invalid Idempotency-Key'} =>
        MealPlanPreviewFailureType.invalidParameters,
      {
        'detail':
            'Not enough eligible saved recipes with verified allergen information for the requested meal slots',
      } =>
        MealPlanPreviewFailureType.insufficientAllergenCoverage,
      _ => MealPlanPreviewFailureType.noEligibleRecipes,
    },
  };
  final missing = switch (response.headers['x-mealio-missing-slots']) {
    [final value] when value.length <= 64 =>
      value.split(',').map((slot) => slot.trim()).toSet(),
    _ => const <String>{},
  };
  return MealPlanPreviewFailure(
    type,
    missingSlots: type == MealPlanPreviewFailureType.invalidParameters
        ? const []
        : List.unmodifiable(
            request.slots.where((slot) => missing.contains(slot.name)),
          ),
  );
}

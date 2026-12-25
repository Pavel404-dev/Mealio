import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/secure_storage_provider.dart';
import '../../auth/presentation/auth_controller.dart';
import '../data/nutrition_repository.dart';
import '../domain/nutrition_failure.dart';
import '../domain/nutrition_preferences.dart';

typedef MealProfile = ({
  NutritionTargets targets,
  NutritionPreferences preferences,
});

/// One authenticated read for the dashboard and the starter routes. Keep only
/// the fields these views need, in memory, for the current visit.
final mealProfileProvider = FutureProvider.autoDispose<MealProfile>((
  ref,
) async {
  final session = ref.watch(authControllerProvider);
  final user = session.asData?.value.user;
  if (session.isLoading || user == null || !user.emailVerified) {
    throw const NutritionFailure(NutritionFailureType.authentication);
  }
  final lifetime = ref.watch(secureStorageServiceProvider).sessionLifetime;
  final profile = await ref
      .watch(nutritionRepositoryProvider)
      .load(lifetime: lifetime);
  return (targets: profile.targets, preferences: profile.preferences);
}, retry: (_, _) => null);

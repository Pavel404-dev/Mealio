import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/presentation/auth_controller.dart';
import '../../features/auth/presentation/forgot_password_screen.dart';
import '../../features/auth/presentation/login_screen.dart';
import '../../features/auth/presentation/password_reset_otp_screen.dart';
import '../../features/auth/presentation/register_screen.dart';
import '../../features/auth/presentation/reset_password_screen.dart';
import '../../features/auth/presentation/verify_email_screen.dart';
import '../../features/food_log/presentation/food_log_screen.dart';
import '../../features/food_log/presentation/food_log_ingredient_picker.dart';
import '../../features/food_log/presentation/food_log_meal_editor.dart';
import '../../features/home/presentation/home_screen.dart';
import '../../features/meal_plan/presentation/meal_plan_preview_screen.dart';
import '../../features/meal_plan/presentation/saved_meal_plans_screen.dart';
import '../../features/meal_plan/presentation/plan_shopping_list_screen.dart';
import '../../features/nutrition/presentation/nutrition_setup_screen.dart';
import '../../features/pantry/domain/pantry_item.dart';
import '../../features/pantry/presentation/add_pantry_item_screen.dart';
import '../../features/pantry/presentation/edit_pantry_item_screen.dart';
import '../../features/pantry/presentation/pantry_screen.dart';
import '../../features/recipes/presentation/pantry_recipe_suggestions_screen.dart';
import '../../features/recipes/presentation/recipes_screen.dart';
import '../../features/recipes/presentation/recipe_detail_screen.dart';
import '../../features/splash/presentation/splash_screen.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = ValueNotifier<int>(0);

  ref.onDispose(refreshNotifier.dispose);
  ref.listen(authControllerProvider, (previous, next) {
    refreshNotifier.value++;
  });

  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      final authState = ref.read(authControllerProvider);
      final location = state.matchedLocation;
      final isVerificationRoute = location == '/verify-email';
      final isPasswordResetRoute = location == '/reset-password';
      final isPasswordResetOtpRoute = location == '/reset-password/code';
      final isPublicRecoveryRoute =
          isVerificationRoute ||
          isPasswordResetRoute ||
          isPasswordResetOtpRoute;

      if (authState.isLoading) {
        if (isPublicRecoveryRoute) {
          return null;
        }

        return location == '/splash' ? null : '/splash';
      }

      final session = authState.asData?.value;
      final isAuthenticated = session?.isAuthenticated ?? false;

      if (isAuthenticated) {
        if (location == '/splash' ||
            location == '/login' ||
            location == '/register') {
          return '/home';
        }

        return null;
      }

      final isPublicAuthRoute =
          location == '/login' ||
          location == '/register' ||
          location == '/forgot-password' ||
          isVerificationRoute ||
          isPasswordResetRoute ||
          isPasswordResetOtpRoute;

      if (!isPublicAuthRoute) {
        return '/login';
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: '/login',
        builder: (context, state) {
          final extra = state.extra;
          return LoginScreen(
            registrationSuccessEmail: extra is String ? extra : null,
          );
        },
      ),
      GoRoute(
        path: '/register',
        builder: (context, state) => const RegisterScreen(),
      ),
      GoRoute(
        path: '/forgot-password',
        builder: (context, state) => const ForgotPasswordScreen(),
      ),
      GoRoute(
        path: '/reset-password/code',
        builder: (context, state) {
          final extra = state.extra;
          return PasswordResetOtpScreen(email: extra is String ? extra : null);
        },
      ),
      GoRoute(
        path: '/reset-password',
        builder: (context, state) =>
            ResetPasswordScreen(token: state.uri.queryParameters['token']),
      ),
      GoRoute(
        path: '/verify-email',
        builder: (context, state) {
          final extra = state.extra;
          return VerifyEmailScreen(
            email: extra is String ? extra : null,
            token: state.uri.queryParameters['token'],
          );
        },
      ),
      GoRoute(path: '/home', builder: (context, state) => const HomeScreen()),
      GoRoute(
        path: '/food-log',
        builder: (context, state) => const FoodLogScreen(),
      ),
      GoRoute(
        path: '/food-log/select-recipe',
        redirect: (context, state) => state.extra == true ? null : '/food-log',
        builder: (context, state) => const RecipesScreen(selectRecipe: true),
      ),
      GoRoute(
        path: '/food-log/select-ingredient',
        redirect: (context, state) =>
            state.extra == true || state.extra is Set<String>
            ? null
            : '/food-log',
        builder: (context, state) {
          final extra = state.extra;
          return FoodLogIngredientPicker(
            excludedIds: extra is Set<String> ? extra : const {},
          );
        },
      ),
      GoRoute(
        path: '/food-log/meal',
        redirect: (context, state) =>
            state.extra is FoodLogMealEditorArgs ? null : '/food-log',
        builder: (context, state) =>
            FoodLogMealEditor(args: state.extra as FoodLogMealEditorArgs),
      ),
      GoRoute(
        path: '/shopping-list',
        builder: (context, state) =>
            const SavedMealPlansScreen(forShopping: true),
      ),
      GoRoute(
        path: '/meal-plan/saved/:planId/shopping-list',
        builder: (context, state) =>
            PlanShoppingListScreen(planId: state.pathParameters['planId']!),
      ),
      GoRoute(
        path: '/meal-plan',
        builder: (context, state) => const MealPlanPreviewScreen(),
      ),
      GoRoute(
        path: '/meal-plan/saved',
        builder: (context, state) => const SavedMealPlansScreen(),
      ),
      GoRoute(
        path: '/meal-plan/saved/:planId',
        builder: (context, state) =>
            SavedMealPlansScreen(planId: state.pathParameters['planId']!),
      ),
      GoRoute(
        path: '/recipes',
        builder: (context, state) => const RecipesScreen(),
      ),
      GoRoute(
        path: '/recipes/:recipeId',
        builder: (context, state) =>
            RecipeDetailScreen(recipeId: state.pathParameters['recipeId']!),
      ),
      GoRoute(
        path: '/nutrition/setup',
        builder: (context, state) => const NutritionSetupScreen(),
      ),
      GoRoute(
        path: '/pantry',
        builder: (context, state) => const PantryScreen(),
      ),
      GoRoute(
        path: '/pantry/recipes',
        builder: (context, state) => const PantryRecipeSuggestionsScreen(),
      ),
      GoRoute(
        path: '/pantry/add',
        builder: (context, state) => const AddPantryItemScreen(),
      ),
      GoRoute(
        path: '/pantry/:pantryItemId/edit',
        redirect: (context, state) {
          final item = state.extra;
          return item is PantryItem &&
                  item.id == state.pathParameters['pantryItemId']
              ? null
              : '/pantry';
        },
        builder: (context, state) {
          final item = state.extra;
          final pantryItemId = state.pathParameters['pantryItemId'];
          if (item is! PantryItem || item.id != pantryItemId) {
            return const PantryScreen();
          }

          return EditPantryItemScreen(
            key: ValueKey('edit-pantry-item-${item.id}'),
            pantryItem: item,
          );
        },
      ),
    ],
  );
});

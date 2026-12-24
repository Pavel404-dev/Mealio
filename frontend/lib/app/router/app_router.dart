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
import '../../features/auth/presentation/welcome_screen.dart';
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
import '../../features/starter/domain/starter_recipe.dart';
import '../../features/starter/presentation/starter_detail.dart';
import '../../features/starter/presentation/starter_picker.dart';
import '../../features/starter/presentation/starter_results.dart';
import 'auth_page.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = ValueNotifier<int>(0);

  ref.onDispose(refreshNotifier.dispose);
  ref.listen(showWelcomeProvider, (_, next) {
    refreshNotifier.value++;
  });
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
        if (session?.user?.emailVerificationRequired == true &&
            !isPublicRecoveryRoute &&
            location != '/forgot-password') {
          return '/verify-email';
        }
        if (location == '/splash' ||
            location == '/welcome' ||
            location == '/login' ||
            location == '/register') {
          return '/home';
        }

        return null;
      }

      if (location == '/splash' && session?.failure == null) {
        final welcome = ref.read(showWelcomeProvider);
        if (welcome.isLoading) return null;
        return welcome.asData?.value == true ? '/welcome' : '/login';
      }

      final isPublicAuthRoute =
          location == '/welcome' ||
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
        path: '/welcome',
        pageBuilder: (_, state) => AuthPage(state, const WelcomeScreen()),
      ),
      GoRoute(
        path: '/login',
        pageBuilder: (_, state) =>
            AuthPage(state, LoginScreen(initialEmail: _authEmail(state))),
      ),
      GoRoute(
        path: '/register',
        pageBuilder: (_, state) => AuthPage(
          state,
          RegisterScreen(initialEmail: _authEmail(state) ?? ''),
        ),
      ),
      GoRoute(
        path: '/forgot-password',
        pageBuilder: (_, state) => AuthPage(
          state,
          ForgotPasswordScreen(initialEmail: _authEmail(state) ?? ''),
        ),
      ),
      GoRoute(
        path: '/reset-password/code',
        pageBuilder: (_, state) =>
            AuthPage(state, PasswordResetOtpScreen(email: _authEmail(state))),
      ),
      GoRoute(
        path: '/reset-password',
        pageBuilder: (_, state) => AuthPage(
          state,
          ResetPasswordScreen(token: state.uri.queryParameters['token']),
        ),
      ),
      GoRoute(
        path: '/verify-email',
        pageBuilder: (_, state) => AuthPage(
          state,
          VerifyEmailScreen(
            email: _authEmail(state),
            token: state.uri.queryParameters['token'],
          ),
        ),
      ),
      GoRoute(path: '/home', builder: (context, state) => const HomeLanding()),
      GoRoute(
        path: '/ideas',
        pageBuilder: (_, state) => AuthPage(state, const StarterPicker()),
      ),
      GoRoute(
        path: '/ideas/results',
        redirect: (_, state) => state.extra is Set<Product> ? null : '/ideas',
        pageBuilder: (_, state) => AuthPage(
          state,
          StarterResults(selected: state.extra as Set<Product>),
        ),
      ),
      GoRoute(
        path: '/ideas/cook/:recipe',
        redirect: (_, state) => _starterRecipe(state) == null ? '/ideas' : null,
        builder: (_, state) {
          final recipe = _starterRecipe(state)!;
          return StarterDetail(key: ValueKey(recipe), recipe: recipe);
        },
      ),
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
            state.extra == true ||
                state.extra is Set<String> ||
                state.extra is IngredientSearchIntent
            ? null
            : '/food-log',
        builder: (context, state) {
          final extra = state.extra;
          return FoodLogIngredientPicker(
            excludedIds: extra is Set<String> ? extra : const {},
            initialSearch: extra is IngredientSearchIntent ? extra.text : '',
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
        builder: (context, state) => MealPlanPreviewScreen(
          initialDate: state.extra is DateTime ? state.extra as DateTime : null,
        ),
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

StarterRecipe? _starterRecipe(GoRouterState state) => StarterRecipe.values
    .where((dish) => dish.name == state.pathParameters['recipe'])
    .firstOrNull;

String? _authEmail(GoRouterState state) {
  final extra = state.extra;
  return extra is String ? extra : null;
}

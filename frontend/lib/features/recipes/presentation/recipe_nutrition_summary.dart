import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../home/presentation/day_style.dart';
import '../domain/recipe.dart';
import 'recipe_localization.dart';

/// Always label the totals as applying to the whole recipe. In the list,
/// skip the entire section when the recipe has no nutrition data at all.
class RecipeNutritionSummary extends StatelessWidget {
  const RecipeNutritionSummary({
    super.key,
    required this.recipe,
    this.compact = false,
  });
  final bool compact;

  final Recipe recipe;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    String value(double? amount) => amount == null
        ? l10n.recipeNoNutrition
        : formatRecipeNumber(context, amount);
    final known = [
      recipe.totalCalories,
      recipe.totalProteinG,
      recipe.totalCarbsG,
      recipe.totalFatG,
    ].any((n) => n != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 15,
          runSpacing: 5,
          children: [
            _Fact(
              Icons.restaurant_rounded,
              l10n.recipeServings(recipe.servings),
            ),
            if (recipe.prepTimeMinutes case final minutes?)
              _Fact(Icons.schedule_rounded, l10n.starterTime(minutes)),
          ],
        ),
        if (!compact || known) ...[
          const SizedBox(height: 10),
          Text(l10n.recipeWholeNutrition, style: dayType(14, color: dayMuted)),
          const SizedBox(height: 4),
          if (!known)
            Text(
              l10n.recipeNoNutrition,
              style: dayType(14, color: dayMuted, weight: FontWeight.w500),
            )
          else
            Wrap(
              spacing: 13,
              runSpacing: 5,
              children: [
                for (final text in [
                  l10n.recipeCalories(value(recipe.totalCalories)),
                  l10n.recipeProtein(value(recipe.totalProteinG)),
                  l10n.recipeCarbs(value(recipe.totalCarbsG)),
                  l10n.recipeFat(value(recipe.totalFatG)),
                ])
                  Text(text, style: dayType(14)),
              ],
            ),
        ],
      ],
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      Icon(icon, size: 17, color: dayLeaf),
      Flexible(
        child: Text(text, style: dayType(14, color: dayLeaf)),
      ),
    ],
  );
}

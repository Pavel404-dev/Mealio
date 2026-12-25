import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../../core/network/idempotency_key.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../home/presentation/collection_page.dart';
import '../../home/presentation/day_style.dart';
import '../../home/presentation/day_preferences.dart';
import '../../home/presentation/day_shortcuts.dart';
import '../../pantry/presentation/ingredient_art.dart';
import '../../starter/presentation/starter_labels.dart';
import '../../pantry/domain/pantry_item.dart';
import '../../pantry/domain/pantry_quantity.dart';
import '../data/food_log_repository.dart';
import '../domain/food_log.dart';
import 'food_log_editor.dart';
import 'log_time_controls.dart';

class FoodLogMealEditorArgs {
  const FoodLogMealEditorArgs({
    required this.initialTime,
    required this.lifetime,
    this.entry,
  });

  final DateTime initialTime;
  final int lifetime;
  final FoodLogEntry? entry;
}

class FoodLogMealEditor extends ConsumerStatefulWidget {
  const FoodLogMealEditor({super.key, required this.args});

  final FoodLogMealEditorArgs args;

  @override
  ConsumerState<FoodLogMealEditor> createState() => _FoodLogMealEditorState();
}

class _IngredientDraft {
  _IngredientDraft(this.id, this.title, this.grams);

  final String id;
  final String title;
  String grams;
}

class _FoodLogMealEditorState extends ConsumerState<FoodLogMealEditor> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.args.entry?.title);
  late final _ingredients = [
    for (final item
        in widget.args.entry?.ingredients ?? const <FoodLogMealIngredient>[])
      _IngredientDraft(item.id, item.title, item.quantityG.toString()),
  ];
  late DateTime _time = widget.args.initialTime.toLocal();
  late final _requestId = newIdempotencyKey();
  CancelToken? _saving;
  FoodLogFailure? _failure;
  bool _retryOnly = false;
  bool _picking = false;
  bool _showIngredientCountError = false;

  int get _lifetime => widget.args.lifetime;
  bool get _ownsSession =>
      ref.read(secureStorageServiceProvider).ownsSession(_lifetime);
  bool get _locked => _saving != null || _retryOnly || _picking;

  @override
  void dispose() {
    _saving?.cancel();
    _title.dispose();
    super.dispose();
  }

  Future<void> _addIngredient() async {
    if (_locked ||
        !_ownsSession ||
        _ingredients.length >= foodLogMealMaxIngredients) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _picking = true);
    try {
      final ingredient = await context.push<Ingredient>(
        '/food-log/select-ingredient',
        extra: {for (final item in _ingredients) item.id},
      );
      if (!mounted || !_ownsSession || ingredient == null) return;
      if (_ingredients.any((item) => item.id == ingredient.id)) return;
      setState(() {
        _ingredients.add(
          _IngredientDraft(ingredient.id, ingredient.name, '100'),
        );
        _failure = null;
      });
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _pickDate() async {
    final date = await pickFoodLogDate(context, _time);
    if (!mounted || !_ownsSession || date == null) return;
    if (DateUtils.isSameDay(date, _time)) return;
    setState(
      () => _time = DateTime(
        date.year,
        date.month,
        date.day,
        _time.hour,
        _time.minute,
      ),
    );
  }

  Future<void> _pickTime() async {
    final current = TimeOfDay.fromDateTime(_time);
    final time = await showTimePicker(context: context, initialTime: current);
    if (!mounted || !_ownsSession || time == null || time == current) return;
    setState(
      () => _time = DateTime(
        _time.year,
        _time.month,
        _time.day,
        time.hour,
        time.minute,
      ),
    );
  }

  bool _compositionChanged(
    List<FoodLogIngredientAmount> draft,
    List<FoodLogMealIngredient> saved,
  ) {
    if (draft.length != saved.length) return true;
    for (var index = 0; index < draft.length; index++) {
      if (draft[index].ingredientId != saved[index].id ||
          double.parse(draft[index].quantityG) != saved[index].quantityG) {
        return true;
      }
    }
    return false;
  }

  Future<void> _save() async {
    if (_saving != null || _picking || !_ownsSession) return;
    final tooFew = _ingredients.length < foodLogMealMinIngredients;
    setState(() => _showIngredientCountError = tooFew);
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      await Scrollable.ensureVisible(invalid.first.context);
      return;
    }
    if (tooFew) return;
    final ingredients = [
      for (final item in _ingredients)
        (
          ingredientId: item.id,
          quantityG: PantryQuantity.fromInput(item.grams).value,
        ),
    ];
    final entry = widget.args.entry;
    final title = _title.text.trim();
    final titleChanged = title != entry?.title;
    final timeChanged =
        entry == null || !_time.isAtSameMomentAs(entry.consumedAt);
    final ingredientsChanged =
        entry == null || _compositionChanged(ingredients, entry.ingredients);
    if (!titleChanged && !timeChanged && !ingredientsChanged) {
      context.pop(_time);
      return;
    }

    FocusScope.of(context).unfocus();
    final token = CancelToken();
    setState(() {
      _saving = token;
      _failure = null;
    });
    final repository = ref.read(foodLogRepositoryProvider);
    try {
      final saved = entry == null
          ? await repository.addMeal(
              requestId: _requestId,
              title: title,
              consumedAt: _time,
              ingredients: ingredients,
              lifetime: _lifetime,
              cancelToken: token,
            )
          : await repository.updateMeal(
              entry.id,
              title: titleChanged ? title : null,
              consumedAt: timeChanged ? _time : null,
              ingredients: ingredientsChanged ? ingredients : null,
              lifetime: _lifetime,
              cancelToken: token,
            );
      if (mounted && _ownsSession) context.pop(saved.consumedAt.toLocal());
    } on FoodLogFailure catch (failure) {
      if (!mounted || !_ownsSession) return;
      setState(() {
        _failure = failure;
        // The server may have committed before the response was lost.
        if (failure == FoodLogFailure.connection ||
            failure == FoodLogFailure.unexpected ||
            failure == FoodLogFailure.conflict) {
          _retryOnly = true;
        }
      });
    } on SessionSuperseded {
      return;
    } on DioException catch (error) {
      if (error.type != DioExceptionType.cancel) rethrow;
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    if (auth.asData?.value.isAuthenticated != true || !_ownsSession) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    String ingredientName(_IngredientDraft item) =>
        starterIngredientName(l10n, item.id) ?? item.title;
    final colors = Theme.of(context).colorScheme;
    final form = Form(
      key: _form,
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(17, 12, 17, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: const Key('food-log-meal-title'),
              controller: _title,
              readOnly: _locked,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: l10n.foodLogMealTitle,
                prefixIcon: const Icon(Icons.restaurant_outlined),
              ),
              validator: (value) {
                final title = (value ?? '').trim();
                return title.isEmpty || title.runes.length > 255
                    ? l10n.foodLogInvalidMealTitle
                    : null;
              },
            ),
            const SizedBox(height: 12),
            LogTimeControls(
              scope: 'meal',
              time: _time,
              onDate: _locked ? null : _pickDate,
              onTime: _locked ? null : _pickTime,
            ),
            const SizedBox(height: 22),
            if (_ingredients.isNotEmpty) ...[
              Row(
                spacing: 9,
                children: [
                  Expanded(
                    child: Text(
                      l10n.recipeIngredients,
                      style: dayType(20, weight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    '${_ingredients.length}/$foodLogMealMaxIngredients',
                    style: dayType(15, color: dayLeaf),
                  ),
                ],
              ),
              const SizedBox(height: 11),
            ],
            for (final item in _ingredients)
              Arrive(
                key: ValueKey(item.id),
                offset: const Offset(0, 8),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              ExcludeSemantics(
                                child: IngredientArt(
                                  ingredientName(item),
                                  size: 45,
                                ),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  ingredientName(item),
                                  style: dayType(17),
                                ),
                              ),
                              IconButton(
                                key: Key('food-log-meal-remove-${item.id}'),
                                tooltip: l10n.foodLogRemoveIngredient,
                                onPressed: _locked
                                    ? null
                                    : () => setState(() {
                                        _ingredients.remove(item);
                                        _failure = null;
                                      }),
                                icon: const Icon(Icons.close),
                              ),
                            ],
                          ),
                          const SizedBox(height: 9),
                          TextFormField(
                            key: Key('food-log-meal-grams-${item.id}'),
                            initialValue: item.grams,
                            readOnly: _locked,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: l10n.quantityLabel,
                              prefixIcon: const Icon(Icons.scale_outlined),
                            ),
                            onChanged: (value) => item.grams = value,
                            validator: (value) =>
                                PantryQuantity.validationError(value) == null
                                ? null
                                : l10n.foodLogInvalidGrams,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (_ingredients.isEmpty)
              NextStepPanel(
                title: l10n.recipeIngredients,
                message: l10n.foodLogMealIngredientCount,
                artwork: const ToolArt(DayShortcut.ideas, size: 85),
                action: OutlinedButton.icon(
                  key: const Key('food-log-meal-add-ingredient'),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    side: BorderSide.none,
                  ),
                  onPressed: _locked ? null : _addIngredient,
                  icon: const Icon(Icons.add),
                  label: Text(l10n.addIngredient),
                ),
              )
            else
              OutlinedButton.icon(
                key: const Key('food-log-meal-add-ingredient'),
                onPressed:
                    _locked || _ingredients.length >= foodLogMealMaxIngredients
                    ? null
                    : _addIngredient,
                icon: const Icon(Icons.add),
                label: Text(l10n.addIngredient),
              ),
            if ((_ingredients.isNotEmpty || _showIngredientCountError) &&
                    _ingredients.length < foodLogMealMinIngredients ||
                _ingredients.length == foodLogMealMaxIngredients)
              Padding(
                padding: const EdgeInsets.only(top: 9),
                child: Text(
                  l10n.foodLogMealIngredientCount,
                  style: _showIngredientCountError
                      ? TextStyle(color: colors.error)
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
    return PopScope(
      canPop: _saving == null,
      child: Scaffold(
        key: const Key('food-log-meal-editor'),
        appBar: collectionBar(
          context,
          widget.args.entry == null
              ? l10n.foodLogComposeMeal
              : l10n.foodLogEdit,
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: form),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_failure case final failure?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          _retryOnly
                              ? l10n.foodLogSaveUnconfirmed
                              : failure == FoodLogFailure.validation
                              ? l10n.foodLogInvalidMeal
                              : failure.localized(l10n),
                          key: const Key('food-log-meal-save-error'),
                          style: TextStyle(color: colors.error),
                        ),
                      ),
                    FilledButton(
                      key: const Key('food-log-meal-save'),
                      onPressed: _saving == null && !_picking ? _save : null,
                      child: InlineAction(
                        busy: _saving != null,
                        label: _retryOnly
                            ? l10n.retry
                            : widget.args.entry == null
                            ? l10n.dayAddEntry
                            : l10n.saveChanges,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

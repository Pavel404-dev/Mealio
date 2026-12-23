import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/amount_presets.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../../core/network/idempotency_key.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../home/presentation/day_style.dart';
import '../../pantry/presentation/ingredient_art.dart';
import '../data/food_log_repository.dart';
import '../domain/food_log.dart';
import 'log_time_controls.dart';

Future<DateTime?> pickFoodLogDate(BuildContext context, DateTime initial) {
  final today = DateUtils.dateOnly(DateTime.now());
  return showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(1900),
    lastDate: initial.isAfter(today) ? initial : today,
  );
}

extension LocalizedFoodLogFailure on FoodLogFailure {
  String localized(AppLocalizations l10n, {bool inGrams = false}) =>
      switch (this) {
        FoodLogFailure.connection => l10n.connectionError,
        FoodLogFailure.sessionExpired => l10n.pantryAuthentication,
        FoodLogFailure.unavailable => l10n.foodLogUnavailable,
        FoodLogFailure.conflict => l10n.foodLogSaveUnconfirmed,
        FoodLogFailure.incompleteNutrition => l10n.foodLogIncompleteNutrition,
        FoodLogFailure.incompleteIngredientNutrition =>
          l10n.foodLogIncompleteIngredientNutrition,
        FoodLogFailure.validation =>
          inGrams ? l10n.foodLogInvalidGrams : l10n.foodLogInvalidServings,
        FoodLogFailure.rateLimited => l10n.rateLimited,
        FoodLogFailure.unexpected => l10n.unexpectedError,
      };
}

class FoodLogEditor extends ConsumerStatefulWidget {
  const FoodLogEditor({
    super.key,
    required this.title,
    required this.initialTime,
    required this.lifetime,
    this.recipeId,
    this.ingredientId,
    this.entry,
  }) : assert(
         (recipeId != null ? 1 : 0) +
                 (ingredientId != null ? 1 : 0) +
                 (entry != null ? 1 : 0) ==
             1,
       );

  final String title;
  final DateTime initialTime;
  final int lifetime;
  final String? recipeId;
  final String? ingredientId;
  final FoodLogEntry? entry;
  bool get inGrams => ingredientId != null || entry?.inGrams == true;

  @override
  ConsumerState<FoodLogEditor> createState() => _FoodLogEditorState();
}

class _FoodLogEditorState extends ConsumerState<FoodLogEditor> {
  static final _servingsPattern = RegExp(r'^\d+(?:[.,]\d{1,2})?$');
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: widget.entry?.amount.toString() ?? (widget.inGrams ? '100' : '1'),
  );
  late final _requestId = newIdempotencyKey();
  late DateTime _time = widget.initialTime.toLocal();
  CancelToken? _saving;
  FoodLogFailure? _failure;
  bool _retryOnly = false;

  bool get _ownsSession =>
      ref.read(secureStorageServiceProvider).ownsSession(widget.lifetime);

  @override
  void dispose() {
    _saving?.cancel();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final date = await pickFoodLogDate(context, _time);
    if (!mounted || !_ownsSession || date == null) return;
    if (DateUtils.isSameDay(date, _time)) return;
    setState(() {
      _time = DateTime(
        date.year,
        date.month,
        date.day,
        _time.hour,
        _time.minute,
      );
    });
  }

  Future<void> _pickTime() async {
    final current = TimeOfDay.fromDateTime(_time);
    final time = await showTimePicker(context: context, initialTime: current);
    if (!mounted || !_ownsSession || time == null || time == current) return;
    setState(() {
      _time = DateTime(
        _time.year,
        _time.month,
        _time.day,
        time.hour,
        time.minute,
      );
    });
  }

  String? _validateAmount(String? input) {
    final text = input?.trim() ?? '';
    final value = double.tryParse(text.replaceAll(',', '.'));
    return _servingsPattern.hasMatch(text) &&
            value != null &&
            value >= 0.01 &&
            value <= (widget.inGrams ? 99999999.99 : 12)
        ? null
        : widget.inGrams
        ? context.l10n.foodLogInvalidGrams
        : context.l10n.foodLogInvalidServings;
  }

  Future<void> _save() async {
    if (_saving != null || !_ownsSession || !_form.currentState!.validate()) {
      return;
    }
    final amount = _amount.text.trim().replaceAll(',', '.');
    final entry = widget.entry;
    final timeChanged =
        entry == null || !_time.isAtSameMomentAs(entry.consumedAt);
    final amountChanged = entry == null || double.parse(amount) != entry.amount;
    if (!timeChanged && !amountChanged) {
      Navigator.of(context).pop<DateTime>(_time);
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
          ? widget.inGrams
                ? await repository.addIngredient(
                    requestId: _requestId,
                    ingredientId: widget.ingredientId!,
                    consumedAt: _time,
                    quantityG: amount,
                    lifetime: widget.lifetime,
                    cancelToken: token,
                  )
                : await repository.addRecipe(
                    requestId: _requestId,
                    recipeId: widget.recipeId!,
                    consumedAt: _time,
                    servings: amount,
                    lifetime: widget.lifetime,
                    cancelToken: token,
                  )
          : await repository.update(
              entry.id,
              consumedAt: timeChanged ? _time : null,
              servings: amountChanged && !widget.inGrams ? amount : null,
              quantityG: amountChanged && widget.inGrams ? amount : null,
              lifetime: widget.lifetime,
              cancelToken: token,
            );
      if (!mounted || !_ownsSession) return;
      Navigator.of(context).pop<DateTime>(saved.consumedAt.toLocal());
    } on FoodLogFailure catch (failure) {
      if (!mounted || !_ownsSession) return;
      setState(() {
        _failure = failure;
        // A timeout can follow a committed change. Keep the same inputs on
        // retry, even if a later attempt gets a transient rejection.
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
    final locked = _saving != null || _retryOnly;
    return PopScope(
      canPop: _saving == null,
      child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 17, vertical: 16),
        backgroundColor: dayPaper,
        titlePadding: const EdgeInsets.fromLTRB(20, 21, 20, 0),
        titleTextStyle: dayType(22, weight: FontWeight.w700),
        contentPadding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
        actionsPadding: const EdgeInsets.fromLTRB(20, 6, 20, 17),
        title: Text(
          widget.entry != null
              ? l10n.foodLogEdit
              : widget.inGrams
              ? l10n.foodLogAddIngredient
              : l10n.foodLogAddRecipe,
        ),
        content: SizedBox(
          width: 370,
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  spacing: 10,
                  children: [
                    if (widget.inGrams)
                      ExcludeSemantics(
                        child: IngredientArt(widget.title, size: 45),
                      ),
                    Expanded(
                      child: Text(
                        widget.title,
                        style: dayType(17, color: dayLeaf),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                LogTimeControls(
                  scope: 'entry',
                  time: _time,
                  onDate: locked ? null : _pickDate,
                  onTime: locked ? null : _pickTime,
                ),
                const SizedBox(height: 17),
                TextFormField(
                  key: Key(
                    widget.inGrams ? 'food-log-grams' : 'food-log-servings',
                  ),
                  controller: _amount,
                  readOnly: locked,
                  decoration: InputDecoration(
                    prefixIcon: Icon(
                      widget.inGrams
                          ? Icons.scale_outlined
                          : Icons.restaurant_rounded,
                    ),
                    labelText: widget.inGrams
                        ? l10n.quantityLabel
                        : l10n.foodLogServings,
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: _validateAmount,
                ),
                const SizedBox(height: 7),
                AmountPresets(
                  controller: _amount,
                  enabled: !locked,
                  grams: widget.inGrams,
                  onSelected: () {
                    _form.currentState?.validate();
                  },
                ),
                if (_failure case final failure?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      _retryOnly
                          ? l10n.foodLogSaveUnconfirmed
                          : failure.localized(l10n, inGrams: widget.inGrams),
                      key: const Key('food-log-save-error'),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving == null
                ? () => Navigator.of(context).pop()
                : null,
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('food-log-save'),
            onPressed: _saving == null ? _save : null,
            child: InlineAction(
              busy: _saving != null,
              label: _retryOnly
                  ? l10n.retry
                  : widget.entry == null
                  ? l10n.dayAddEntry
                  : l10n.saveChanges,
            ),
          ),
        ],
      ),
    );
  }
}

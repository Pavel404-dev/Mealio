import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/network/idempotency_key.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../auth/presentation/auth_controller.dart';
import '../data/food_log_repository.dart';
import '../domain/food_log.dart';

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
  String localized(AppLocalizations l10n) => switch (this) {
    FoodLogFailure.connection => l10n.connectionError,
    FoodLogFailure.sessionExpired => l10n.pantryAuthentication,
    FoodLogFailure.unavailable => l10n.foodLogUnavailable,
    FoodLogFailure.conflict => l10n.foodLogSaveUnconfirmed,
    FoodLogFailure.incompleteNutrition => l10n.foodLogIncompleteNutrition,
    FoodLogFailure.validation => l10n.foodLogInvalidServings,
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
    this.entry,
  }) : assert((recipeId == null) != (entry == null));

  final String title;
  final DateTime initialTime;
  final int lifetime;
  final String? recipeId;
  final FoodLogEntry? entry;

  @override
  ConsumerState<FoodLogEditor> createState() => _FoodLogEditorState();
}

class _FoodLogEditorState extends ConsumerState<FoodLogEditor> {
  static final _servingsPattern = RegExp(r'^\d+(?:[.,]\d{1,2})?$');
  final _form = GlobalKey<FormState>();
  late final _servings = TextEditingController(
    text: widget.entry?.servings.toString() ?? '1',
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
    _servings.dispose();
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

  String? _validateServings(String? input) {
    final text = input?.trim() ?? '';
    final value = double.tryParse(text.replaceAll(',', '.'));
    return _servingsPattern.hasMatch(text) &&
            value != null &&
            value >= 0.01 &&
            value <= 12
        ? null
        : context.l10n.foodLogInvalidServings;
  }

  Future<void> _save() async {
    if (_saving != null || !_ownsSession || !_form.currentState!.validate()) {
      return;
    }
    final servings = _servings.text.trim().replaceAll(',', '.');
    final entry = widget.entry;
    final timeChanged =
        entry == null || !_time.isAtSameMomentAs(entry.consumedAt);
    final servingsChanged =
        entry == null || double.parse(servings) != entry.servings;
    if (!timeChanged && !servingsChanged) {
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
          ? await repository.addRecipe(
              requestId: _requestId,
              recipeId: widget.recipeId!,
              consumedAt: _time,
              servings: servings,
              lifetime: widget.lifetime,
              cancelToken: token,
            )
          : await repository.update(
              entry.id,
              consumedAt: timeChanged ? _time : null,
              servings: servingsChanged ? servings : null,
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
    final material = MaterialLocalizations.of(context);
    final locked = _saving != null || _retryOnly;
    return PopScope(
      canPop: _saving == null,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          widget.entry == null ? l10n.foodLogAddRecipe : l10n.foodLogEdit,
        ),
        content: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('food-log-entry-date'),
                onPressed: locked ? null : _pickDate,
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(material.formatMediumDate(_time)),
              ),
              OutlinedButton.icon(
                key: const Key('food-log-entry-time'),
                onPressed: locked ? null : _pickTime,
                icon: const Icon(Icons.schedule_outlined),
                label: Text(TimeOfDay.fromDateTime(_time).format(context)),
              ),
              TextFormField(
                key: const Key('food-log-servings'),
                controller: _servings,
                readOnly: locked,
                decoration: InputDecoration(labelText: l10n.foodLogServings),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: _validateServings,
              ),
              if (_failure case final failure?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _retryOnly
                        ? l10n.foodLogSaveUnconfirmed
                        : failure.localized(l10n),
                    key: const Key('food-log-save-error'),
                  ),
                ),
            ],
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
            child: _saving == null
                ? Text(_retryOnly ? l10n.retry : l10n.saveChanges)
                : const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
          ),
        ],
      ),
    );
  }
}

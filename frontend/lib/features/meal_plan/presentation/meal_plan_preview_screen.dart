import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../recipes/data/recipe_repository.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../data/meal_plan_preview_repository.dart';
import '../domain/meal_plan_preview.dart';
import '../domain/meal_plan_preview_failure.dart';
import 'meal_plan_preview_controller.dart';

const _maxPreviewDays = 5;
const _dateRangeButtonId = 'meal-plan-preview-date-range';

class MealPlanPreviewScreen extends ConsumerWidget {
  const MealPlanPreviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final storage = ref.watch(secureStorageServiceProvider);
    if (auth.isLoading || auth.asData?.value.isAuthenticated != true) {
      return const SizedBox.shrink();
    }
    return _PreviewForm(key: ValueKey(storage.sessionLifetime));
  }
}

class _PreviewForm extends ConsumerStatefulWidget {
  const _PreviewForm({super.key});

  @override
  ConsumerState<_PreviewForm> createState() => _PreviewFormState();
}

class _PreviewFormState extends ConsumerState<_PreviewForm> {
  final _days = <DateTime, _DayPreview>{};
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  _RangePreview? _range;
  bool _generatingRange = false;

  MealPlanPreviewController get _controller => _days[_date]!.controller;
  Set<MealPlanSlot> get _slots => _range?.slots ?? _days[_date]!.slots;
  Iterable<MealPlanPreviewController> get _visibleControllers =>
      _range?.days.values ?? [_controller];
  bool get _loading =>
      _generatingRange ||
      _visibleControllers.any((controller) => controller.loading);
  bool get _canEdit => _controller.isCurrent && !_loading;

  @override
  void initState() {
    super.initState();
    _days[_date] = _createDay(const {
      MealPlanSlot.breakfast,
      MealPlanSlot.lunch,
      MealPlanSlot.dinner,
    });
    ref.listenManual(authControllerProvider, (_, _) {
      for (final day in _days.values) {
        day.controller.checkOwnership();
      }
      for (final controller
          in _range?.days.values ?? const <MealPlanPreviewController>[]) {
        controller.checkOwnership();
      }
    });
  }

  _DayPreview _createDay(Set<MealPlanSlot> slots) =>
      _DayPreview(slots: Set.of(slots), controller: _createController());

  MealPlanPreviewController _createController() => MealPlanPreviewController(
    repository: ref.read(mealPlanPreviewRepositoryProvider),
    recipes: ref.read(recipeRepositoryProvider),
    storage: ref.read(secureStorageServiceProvider),
    isAuthenticated: () {
      final auth = ref.read(authControllerProvider);
      return !auth.isLoading && auth.asData?.value.isAuthenticated == true;
    },
  );

  @override
  void dispose() {
    _range?.dispose();
    for (final day in _days.values) {
      day.controller.dispose();
    }
    super.dispose();
  }

  Future<void> _selectDate() async {
    if (!_canEdit) return;
    final date = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (!mounted ||
        !_canEdit ||
        date == null ||
        DateUtils.isSameDay(date, _date)) {
      return;
    }
    final nextDate = DateUtils.dateOnly(date);
    setState(() {
      _days.putIfAbsent(nextDate, () => _createDay(_slots));
      _date = nextDate;
    });
  }

  Future<void> _selectRange() async {
    if (!_canEdit) return;
    final previous = _range;
    final dates = await showDateRangePicker(
      context: context,
      initialDateRange:
          previous?.dates ?? DateTimeRange(start: _date, end: _date),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
      helpText: context.l10n.mealPlanRangeLimit(_maxPreviewDays),
      selectableDayPredicate: (day, start, end) {
        // After a complete selection, any day can start a new range.
        // The input picker also calls this with both dates to validate the end.
        if (start == null || (end != null && !DateUtils.isSameDay(day, end))) {
          return true;
        }
        return _utcDay(day).difference(_utcDay(start)).inDays < _maxPreviewDays;
      },
    );
    if (!mounted || !_canEdit || dates == null || dates == previous?.dates) {
      return;
    }
    final range = _RangePreview(dates, _slots, _createController);
    setState(() => _range = range);
    previous?.dispose();
  }

  void _leaveRange() {
    if (!_canEdit) return;
    final previous = _range;
    setState(() => _range = null);
    previous?.dispose();
  }

  void _setSlot(MealPlanSlot slot, bool selected) {
    if (!_canEdit) return;
    setState(() {
      if (selected) {
        _slots.add(slot);
      } else {
        _slots.remove(slot);
      }
    });
    for (final controller in _visibleControllers) {
      controller.reset();
    }
  }

  Future<void> _generate() async {
    if (!_canEdit || _slots.isEmpty) return;
    final range = _range;
    if (range == null && _controller.failure != null) {
      await _controller.retry();
      return;
    }
    final locale = Localizations.localeOf(context).languageCode;
    final slots = MealPlanSlot.values.where(_slots.contains).toList();
    MealPlanPreviewRequest requestFor(DateTime date) =>
        MealPlanPreviewRequest(date: date, locale: locale, slots: slots);
    if (range == null) {
      await _controller.generate(requestFor(_date));
      return;
    }

    setState(() => _generatingRange = true);
    try {
      for (final controller in range.days.values) {
        controller.reset();
      }
      for (final entry in range.days.entries) {
        if (!mounted || !entry.value.isCurrent) return;
        await entry.value.generate(requestFor(entry.key));
      }
    } finally {
      if (mounted) setState(() => _generatingRange = false);
    }
  }

  void _retryDay(MealPlanPreviewController controller) {
    if (_canEdit) unawaited(controller.retry());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _range == null
        ? _controller
        : Listenable.merge(_visibleControllers),
    builder: (context, _) {
      if (!_controller.isCurrent) return const SizedBox.shrink();
      final l10n = context.l10n;
      final material = MaterialLocalizations.of(context);
      final loading = _loading;
      final range = _range;
      final failure = range == null ? _controller.failure : null;
      final preview = range == null ? _controller.preview : null;
      final hasPreview = _visibleControllers.any(
        (controller) => controller.preview != null,
      );
      final dateButtonId = range == null
          ? 'meal-plan-preview-date'
          : _dateRangeButtonId;
      final dateModeId = range == null
          ? _dateRangeButtonId
          : 'meal-plan-preview-single-day';
      return Scaffold(
        key: const Key('meal-plan-preview-screen'),
        appBar: AppBar(title: Text(l10n.mealPlan)),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          range == null
                              ? l10n.mealPlanDate
                              : l10n.mealPlanDateRange,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Semantics(
                        identifier: dateModeId,
                        child: TextButton(
                          key: ValueKey(dateModeId),
                          onPressed: loading
                              ? null
                              : range == null
                              ? _selectRange
                              : _leaveRange,
                          child: Text(
                            range == null
                                ? l10n.mealPlanDateRange
                                : l10n.mealPlanSingleDay,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Semantics(
                    identifier: dateButtonId,
                    child: OutlinedButton.icon(
                      key: ValueKey(dateButtonId),
                      onPressed: loading
                          ? null
                          : range == null
                          ? _selectDate
                          : _selectRange,
                      icon: const Icon(Icons.calendar_today_outlined),
                      label: Text(
                        range == null
                            ? material.formatFullDate(_date)
                            : '${material.formatShortDate(range.dates.start)} – '
                                  '${material.formatShortDate(range.dates.end)}',
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    l10n.mealPlanMealTypes,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final slot in MealPlanSlot.values)
                        FilterChip(
                          key: ValueKey('meal-plan-slot-${slot.name}'),
                          label: Text(_slotLabel(context, slot)),
                          selected: _slots.contains(slot),
                          onSelected: loading
                              ? null
                              : (selected) => _setSlot(slot, selected),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  if (failure != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _failureMessage(context, failure.type),
                        key: const Key('meal-plan-preview-error'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  FilledButton.icon(
                    key: const Key('meal-plan-preview-generate'),
                    onPressed: loading || _slots.isEmpty ? null : _generate,
                    icon: loading
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_awesome_outlined),
                    label: Text(
                      loading
                          ? l10n.mealPlanGenerating
                          : failure != null
                          ? l10n.retry
                          : hasPreview
                          ? l10n.mealPlanRegenerate
                          : l10n.mealPlanGenerate,
                    ),
                  ),
                  if (preview != null) ...[
                    const SizedBox(height: 24),
                    _PreviewResult(
                      preview: preview,
                      recipeTitles: _controller.recipeTitles,
                    ),
                  ],
                  if (range != null)
                    for (final entry in range.days.entries)
                      if (entry.value.loading ||
                          entry.value.preview != null ||
                          entry.value.failure != null) ...[
                        const SizedBox(height: 24),
                        _RangeDayResult(
                          key: ValueKey(entry.key),
                          date: entry.key,
                          controller: entry.value,
                          onRetry: loading
                              ? null
                              : () => _retryDay(entry.value),
                        ),
                      ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _DayPreview {
  const _DayPreview({required this.slots, required this.controller});

  final Set<MealPlanSlot> slots;
  final MealPlanPreviewController controller;
}

DateTime _utcDay(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

class _RangePreview {
  _RangePreview(
    this.dates,
    Set<MealPlanSlot> slots,
    MealPlanPreviewController Function() createController,
  ) : slots = Set.of(slots) {
    final end = _utcDay(dates.end);
    for (
      var date = _utcDay(dates.start);
      !date.isAfter(end);
      date = date.add(const Duration(days: 1))
    ) {
      days[date] = createController();
    }
  }

  final DateTimeRange dates;
  final Set<MealPlanSlot> slots;
  final days = <DateTime, MealPlanPreviewController>{};

  void dispose() {
    for (final controller in days.values) {
      controller.dispose();
    }
  }
}

class _RangeDayResult extends StatelessWidget {
  const _RangeDayResult({
    super.key,
    required this.date,
    required this.controller,
    required this.onRetry,
  });

  final DateTime date;
  final MealPlanPreviewController controller;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final preview = controller.preview;
    final failure = controller.failure;
    final dateLabel = MaterialLocalizations.of(context).formatFullDate(date);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          identifier: preview == null
              ? null
              : 'meal-plan-preview-day-${date.toIso8601String().split('T').first}',
          child: Text(
            dateLabel,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        const SizedBox(height: 8),
        if (controller.loading)
          LinearProgressIndicator(
            semanticsLabel: context.l10n.mealPlanGenerating,
          ),
        if (failure != null) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              _failureMessage(context, failure.type),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: onRetry, child: Text(context.l10n.retry)),
        ],
        if (preview != null)
          _PreviewResult(
            preview: preview,
            recipeTitles: controller.recipeTitles,
          ),
      ],
    );
  }
}

class _PreviewResult extends StatelessWidget {
  const _PreviewResult({required this.preview, required this.recipeTitles});

  final MealPlanPreview preview;
  final Map<String, String> recipeTitles;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    String number(double value) => formatRecipeNumber(context, value);
    final fit = switch (preview.targetFit) {
      MealPlanTargetFit.withinTolerance => l10n.mealPlanWithinTolerance(
        preview.tolerancePercent,
      ),
      MealPlanTargetFit.outsideTolerance => l10n.mealPlanOutsideTolerance(
        preview.tolerancePercent,
      ),
      MealPlanTargetFit.notEvaluated => null,
    };
    return Column(
      key: const Key('meal-plan-preview-result'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.mealPlanDailyTotals,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(l10n.recipeCalories(number(preview.calories))),
                Text(l10n.recipeProtein(number(preview.proteinG))),
                Text(l10n.recipeCarbs(number(preview.carbsG))),
                Text(l10n.recipeFat(number(preview.fatG))),
                if (fit != null) ...[const SizedBox(height: 8), Text(fit)],
              ],
            ),
          ),
        ),
        for (final item in preview.items)
          Card(
            child: ListTile(
              key: ValueKey('meal-plan-preview-${item.slot.name}'),
              title: Text(_slotLabel(context, item.slot)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(recipeTitles[item.recipeId] ?? l10n.mealPlanOpenRecipe),
                  Text(l10n.mealPlanPortions(number(item.servings))),
                ],
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push(
                '/recipes/${Uri.encodeComponent(item.recipeId)}',
              ),
            ),
          ),
      ],
    );
  }
}

String _slotLabel(BuildContext context, MealPlanSlot slot) => switch (slot) {
  MealPlanSlot.breakfast => context.l10n.mealPlanBreakfast,
  MealPlanSlot.lunch => context.l10n.mealPlanLunch,
  MealPlanSlot.dinner => context.l10n.mealPlanDinner,
  MealPlanSlot.snack => context.l10n.mealPlanSnack,
};

String _failureMessage(BuildContext context, MealPlanPreviewFailureType type) =>
    switch (type) {
      MealPlanPreviewFailureType.authentication =>
        context.l10n.mealPlanAuthentication,
      MealPlanPreviewFailureType.noEligibleRecipes =>
        context.l10n.mealPlanNoEligibleRecipes,
      MealPlanPreviewFailureType.inProgress => context.l10n.mealPlanInProgress,
      MealPlanPreviewFailureType.inputsChanged =>
        context.l10n.mealPlanInputsChanged,
      MealPlanPreviewFailureType.rateLimited => context.l10n.rateLimited,
      MealPlanPreviewFailureType.providerUnavailable =>
        context.l10n.mealPlanProviderUnavailable,
      MealPlanPreviewFailureType.connection => context.l10n.connectionError,
      MealPlanPreviewFailureType.unexpected => context.l10n.unexpectedError,
    };

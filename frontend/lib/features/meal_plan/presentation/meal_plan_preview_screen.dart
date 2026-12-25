import 'dart:async';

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
import '../../home/presentation/day_preferences.dart';
import '../../home/presentation/day_shortcuts.dart';
import '../../home/presentation/day_style.dart';
import '../../nutrition/presentation/food_preference_notice.dart';
import '../../recipes/data/recipe_repository.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../../starter/presentation/starter_plan_picker.dart';
import '../data/meal_plan_preview_repository.dart';
import '../data/saved_meal_plan_repository.dart';
import '../domain/meal_plan_preview.dart';
import '../domain/meal_plan_preview_failure.dart';
import '../domain/saved_meal_plan.dart';
import 'meal_plan_preview_controller.dart';
import 'meal_plan_result_widgets.dart';

const _maxPreviewDays = 5;
const _dateRangeButtonId = 'meal-plan-preview-date-range';

class MealPlanPreviewScreen extends ConsumerWidget {
  const MealPlanPreviewScreen({super.key, this.initialDate});

  final DateTime? initialDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final storage = ref.watch(secureStorageServiceProvider);
    if (auth.isLoading || auth.asData?.value.isAuthenticated != true) {
      return const SizedBox.shrink();
    }
    return _PreviewForm(
      key: ValueKey(storage.sessionLifetime),
      initialDate: initialDate,
    );
  }
}

class _PreviewForm extends ConsumerStatefulWidget {
  const _PreviewForm({super.key, this.initialDate});

  final DateTime? initialDate;

  @override
  ConsumerState<_PreviewForm> createState() => _PreviewFormState();
}

class _PreviewFormState extends ConsumerState<_PreviewForm> {
  final _scroll = ScrollController();
  final _mealHeading = GlobalKey();
  final _days = <DateTime, _DayPreview>{};
  final _saveAttempts = <String, _SaveAttempt>{};
  late DateTime _date = DateUtils.dateOnly(
    widget.initialDate ?? DateTime.now(),
  );
  _RangePreview? _range;
  CancelToken? _saveToken;
  bool _generatingRange = false;
  bool _choosing = false;

  MealPlanPreviewController get _controller => _days[_date]!.controller;
  Set<MealPlanSlot> get _slots => _range?.slots ?? _days[_date]!.slots;
  Iterable<MealPlanPreviewController> get _visibleControllers =>
      _range?.days.values ?? [_controller];
  bool get _loading =>
      _generatingRange ||
      _visibleControllers.any((controller) => controller.loading);
  bool get _canEdit => _controller.isCurrent && !_loading && _saveToken == null;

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
      if (!_controller.isCurrent) {
        _saveToken?.cancel();
        _saveAttempts.clear();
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
    _scroll.dispose();
    _saveToken?.cancel();
    _range?.dispose();
    for (final day in _days.values) {
      day.controller.dispose();
    }
    super.dispose();
  }

  void _editMeals() {
    if (!_canEdit || !_scroll.hasClients) return;
    // The slot controls can be outside the built portion of a long date range.
    if (_mealHeading.currentContext == null) _scroll.jumpTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _mealHeading.currentContext == null) return;
      Scrollable.ensureVisible(
        _mealHeading.currentContext!,
        duration: motionTime(context, 200),
      );
    });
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

  /// Missing slots take precedence over a fresh form or an unavailable
  /// generation provider. A library action never spends a model attempt.
  ({Set<MealPlanSlot> slots, bool missing}) _starterOptions() {
    final missing = <MealPlanSlot>{};
    var offerSelection = false;
    var hasPreview = false;
    for (final day in _visibleControllers) {
      if (day.preview != null) {
        hasPreview = true;
        continue;
      }
      final failure = day.failure;
      switch (failure?.type) {
        case null:
        case MealPlanPreviewFailureType.providerUnavailable:
        case MealPlanPreviewFailureType.connection:
        case MealPlanPreviewFailureType.rateLimited:
          offerSelection = true;
        case MealPlanPreviewFailureType.noEligibleRecipes:
        case MealPlanPreviewFailureType.excludedIngredients:
          missing.addAll(
            failure!.missingSlots.isEmpty
                ? _slots
                : failure.missingSlots.where(_slots.contains),
          );
        case MealPlanPreviewFailureType.insufficientAllergenCoverage:
        case MealPlanPreviewFailureType.dietMismatch:
          return (slots: <MealPlanSlot>{}, missing: false);
        default:
          break;
      }
    }
    return (
      // A partial range already has eligible recipes. Keep day-by-day retry
      // visible unless the server actually reported a missing meal.
      slots: missing.isEmpty && offerSelection && !hasPreview
          ? {..._slots}
          : missing,
      missing: missing.isNotEmpty,
    );
  }

  Future<void> _chooseDishes() async {
    if (!_canEdit || _choosing) return;
    final options = _starterOptions();
    if (options.slots.isEmpty) return;
    _choosing = true;
    try {
      await showStarterPlanPicker(
        context,
        slots: options.slots,
        lifetime: ref.read(secureStorageServiceProvider).sessionLifetime,
        onSaved: () {
          // Keep the original retry key on transport and provider failures.
          // A range retains its successful days and individual retry actions.
          if (mounted &&
              _range == null &&
              options.missing &&
              _controller.failure != null) {
            _controller.reset();
          }
        },
      );
    } finally {
      _choosing = false;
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

  MealPlanSaveRequest? _readyPlan(String title) {
    final days = _range?.days ?? {_date: _controller};
    final meals = [
      for (final entry in days.entries)
        if (entry.value.preview case final day?)
          for (final item in day.items)
            PlannedMeal(
              date: entry.key,
              mealType: item.slot.name,
              recipeId: item.recipeId,
              servings: item.servings,
            ),
    ];
    return meals.isEmpty
        ? null
        : MealPlanSaveRequest(title: title, meals: meals);
  }

  void _openSavedPlan(String id) {
    context.push('/meal-plan/saved/${Uri.encodeComponent(id)}');
  }

  Future<void> _savePlan(MealPlanSaveRequest request) async {
    if (!_canEdit) return;
    final attempt = _saveAttempts.putIfAbsent(
      request.fingerprint,
      _SaveAttempt.new,
    );
    if (attempt.planId case final id?) {
      _openSavedPlan(id);
      return;
    }
    final lifetime = ref.read(secureStorageServiceProvider).sessionLifetime;
    final token = CancelToken();
    setState(() {
      _saveToken = token;
      attempt.failure = null;
    });
    try {
      final plan = await ref
          .read(savedMealPlanRepositoryProvider)
          .save(
            request: request,
            idempotencyKey: attempt.key,
            lifetime: lifetime,
            cancelToken: token,
          );
      if (!mounted || !_controller.isCurrent || token.isCancelled) return;
      attempt.planId = plan.id;
      if (ModalRoute.of(context)?.isCurrent == true) {
        _openSavedPlan(plan.id);
      }
    } catch (error) {
      if (mounted && _controller.isCurrent && !token.isCancelled) {
        attempt.failure = error is SavedMealPlanFailure
            ? error
            : SavedMealPlanFailure.unexpected;
      }
    } finally {
      if (mounted && identical(_saveToken, token)) {
        setState(() => _saveToken = null);
      }
    }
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
      final saving = _saveToken != null;
      final busy = loading || saving;
      final range = _range;
      final failure = range == null ? _controller.failure : null;
      final preview = range == null ? _controller.preview : null;
      final options = _starterOptions();
      final snackOnly =
          options.slots.length == 1 &&
          options.slots.contains(MealPlanSlot.snack);
      final canChoose = !busy && !snackOnly && options.slots.isNotEmpty;
      final needsDishes = canChoose && options.missing;
      final secondary = FilledButton.styleFrom(
        backgroundColor: Colors.transparent,
        foregroundColor: dayLeaf,
      );
      final choose = Semantics(
        identifier: 'meal-plan-choose-dishes',
        child: FilledButton.icon(
          key: const Key('meal-plan-choose-dishes'),
          onPressed: _chooseDishes,
          style: needsDishes ? null : secondary,
          icon: const Icon(Icons.restaurant_menu_rounded),
          label: Text(l10n.starterChooseMeals, textAlign: TextAlign.center),
        ),
      );
      final readyPlan = _readyPlan(l10n.mealPlan);
      final saveAttempt = _saveAttempts[readyPlan?.fingerprint];
      final partialPlan =
          range?.days.values.any((day) => day.preview == null) ?? false;
      final dateButtonId = range == null
          ? 'meal-plan-preview-date'
          : _dateRangeButtonId;
      final dateModeId = range == null
          ? _dateRangeButtonId
          : 'meal-plan-preview-single-day';
      return Scaffold(
        key: const Key('meal-plan-preview-screen'),
        appBar: collectionBar(
          context,
          l10n.mealPlan,
          actions: [
            Semantics(
              identifier: 'meal-plan-open-saved',
              child: IconButton(
                key: const Key('meal-plan-open-saved'),
                tooltip: l10n.mealPlanSavedPlans,
                onPressed: saving
                    ? null
                    : () => context.push('/meal-plan/saved'),
                icon: const Icon(Icons.bookmark_outline_rounded),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(17, 10, 17, 32),
                children: [
                  Arrive(
                    child: TarelinoPanel(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(15, 9, 15, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 6,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const ToolArt(DayShortcut.plans, size: 53),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        range == null
                                            ? l10n.mealPlanDate
                                            : l10n.mealPlanDateRange,
                                        style: dayType(
                                          21,
                                          weight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                Semantics(
                                  identifier: dateModeId,
                                  child: TextButton(
                                    key: ValueKey(dateModeId),
                                    onPressed: busy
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
                            const SizedBox(height: 8),
                            Semantics(
                              identifier: dateButtonId,
                              child: OutlinedButton.icon(
                                key: ValueKey(dateButtonId),
                                onPressed: busy
                                    ? null
                                    : range == null
                                    ? _selectDate
                                    : _selectRange,
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  side: BorderSide.none,
                                ),
                                icon: const Icon(
                                  Icons.calendar_today_outlined,
                                  size: 19,
                                ),
                                label: Text(
                                  range == null
                                      ? material.formatFullDate(_date)
                                      : '${material.formatShortDate(range.dates.start)} – '
                                            '${material.formatShortDate(range.dates.end)}',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    l10n.mealPlanMealTypes,
                    key: _mealHeading,
                    style: dayType(21, weight: FontWeight.w700),
                  ),
                  const SizedBox(height: 11),
                  LayoutBuilder(
                    builder: (context, box) {
                      final two =
                          box.maxWidth >=
                          MediaQuery.textScalerOf(context).scale(16) * 19;
                      final width = two
                          ? (box.maxWidth - 10) / 2
                          : box.maxWidth;
                      return Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (final slot in const [
                            MealPlanSlot.breakfast,
                            MealPlanSlot.lunch,
                            MealPlanSlot.snack,
                            MealPlanSlot.dinner,
                          ])
                            SizedBox(
                              width: width,
                              child: Arrive(
                                delay: slot.index * 28,
                                offset: const Offset(0, 8),
                                child: FilterChip(
                                  key: ValueKey('meal-plan-slot-${slot.name}'),
                                  showCheckmark: false,
                                  side: BorderSide(
                                    color: _slots.contains(slot)
                                        ? dayLeaf
                                        : dayLine,
                                  ),
                                  selectedColor: dayLeaf,
                                  backgroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(19),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 15,
                                  ),
                                  labelPadding: EdgeInsets.zero,
                                  label: Row(
                                    spacing: 7,
                                    children: [
                                      Icon(
                                        switch (slot) {
                                          MealPlanSlot.breakfast =>
                                            Icons.wb_twilight_rounded,
                                          MealPlanSlot.lunch =>
                                            Icons.wb_sunny_outlined,
                                          MealPlanSlot.snack =>
                                            Icons.local_cafe_outlined,
                                          MealPlanSlot.dinner =>
                                            Icons.nights_stay_outlined,
                                        },
                                        size: 20,
                                        color: _slots.contains(slot)
                                            ? dayLime
                                            : dayLeaf,
                                      ),
                                      Expanded(
                                        child: Text(
                                          mealPlanSlotLabel(context, slot.name),
                                          style: dayType(
                                            15,
                                            color: _slots.contains(slot)
                                                ? Colors.white
                                                : dayInk,
                                          ),
                                        ),
                                      ),
                                      SelectionSpark(
                                        selected: _slots.contains(slot),
                                        color: dayLime,
                                        child: Icon(
                                          _slots.contains(slot)
                                              ? Icons.check_circle_rounded
                                              : Icons.circle_outlined,
                                          size: 18,
                                          color: _slots.contains(slot)
                                              ? dayLime
                                              : dayMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                  selected: _slots.contains(slot),
                                  onSelected: busy
                                      ? null
                                      : (selected) => _setSlot(slot, selected),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 22),
                  if (failure != null) ...[
                    _PreviewFailure(
                      messageKey: const Key('meal-plan-preview-error'),
                      failure: failure,
                      onEdit: busy ? null : _editMeals,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (!busy && snackOnly) ...[
                    FoodPreferenceNotice(message: l10n.starterPlanSnack),
                    const SizedBox(height: 12),
                  ],
                  if (needsDishes) choose,
                  FilledButton.icon(
                    key: const Key('meal-plan-preview-generate'),
                    style: needsDishes ? secondary : null,
                    onPressed: busy || _slots.isEmpty ? null : _generate,
                    icon: loading
                        ? const PendingDots(size: 18)
                        : const Icon(Icons.auto_awesome_outlined),
                    label: Text(
                      loading
                          ? l10n.mealPlanGenerating
                          : failure != null
                          ? l10n.retry
                          : readyPlan != null
                          ? l10n.mealPlanRegenerate
                          : l10n.mealPlanGenerate,
                    ),
                  ),
                  if (canChoose && !needsDishes) choose,
                  if (readyPlan != null) ...[
                    const SizedBox(height: 8),
                    if (saveAttempt?.failure case final saveFailure?) ...[
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          savedPlanFailureMessage(context, saveFailure),
                          key: const Key('meal-plan-save-error'),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Semantics(
                      identifier: 'meal-plan-save',
                      child: OutlinedButton.icon(
                        key: const Key('meal-plan-save'),
                        onPressed: busy
                            ? null
                            : () => unawaited(_savePlan(readyPlan)),
                        icon: saving
                            ? const PendingDots(size: 18)
                            : const Icon(Icons.bookmark_add_outlined),
                        label: Text(
                          saving
                              ? l10n.mealPlanSaving
                              : saveAttempt?.planId != null
                              ? l10n.mealPlanOpenSaved
                              : partialPlan
                              ? l10n.mealPlanSaveReadyDays
                              : l10n.mealPlanSave,
                        ),
                      ),
                    ),
                  ],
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
                          onEdit: busy ? null : _editMeals,
                          onRetry: busy ? null : () => _retryDay(entry.value),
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

class _SaveAttempt {
  final key = newIdempotencyKey();
  String? planId;
  SavedMealPlanFailure? failure;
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
    required this.onEdit,
    required this.onRetry,
  });

  final DateTime date;
  final MealPlanPreviewController controller;
  final VoidCallback? onEdit;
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
          _PreviewFailure(failure: failure, onEdit: onEdit),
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
        MealPlanNutritionCard(nutrition: preview.nutrition, targetFit: fit),
        for (final item in preview.items)
          Card(
            child: ListTile(
              key: ValueKey('meal-plan-preview-${item.slot.name}'),
              title: Text(mealPlanSlotLabel(context, item.slot.name)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(recipeTitles[item.recipeId] ?? l10n.mealPlanOpenRecipe),
                  Text(l10n.mealPlanPortions(number(item.servings))),
                  if (item.nutrition case final nutrition?)
                    MealPlanItemNutrition(nutrition: nutrition),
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

class _PreviewFailure extends StatelessWidget {
  const _PreviewFailure({
    required this.failure,
    required this.onEdit,
    this.messageKey,
  });

  final MealPlanPreviewFailure failure;
  final VoidCallback? onEdit;
  final Key? messageKey;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final canChoose = switch (failure.type) {
      MealPlanPreviewFailureType.noEligibleRecipes ||
      MealPlanPreviewFailureType.insufficientAllergenCoverage ||
      MealPlanPreviewFailureType.dietMismatch ||
      MealPlanPreviewFailureType.excludedIngredients => true,
      _ => false,
    };
    final meals = failure.missingSlots
        .map((slot) => mealPlanSlotLabel(context, slot.name))
        .join(', ');
    final message = _failureMessage(context, failure.type);
    if (canChoose ||
        failure.type == MealPlanPreviewFailureType.invalidParameters) {
      return FoodPreferenceNotice(
        title: meals.isEmpty ? null : l.mealPlanMissingMeals(meals),
        message: message,
        messageKey: messageKey,
        actions: [
          if (canChoose)
            TextButton(
              onPressed: onEdit == null ? null : () => context.push('/recipes'),
              child: Text(l.bookMyRecipes),
            ),
          TextButton(onPressed: onEdit, child: Text(l.mealPlanEditMeals)),
        ],
      );
    }
    return Semantics(
      liveRegion: true,
      child: Text(
        message,
        key: messageKey,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    );
  }
}

String _failureMessage(BuildContext context, MealPlanPreviewFailureType type) =>
    switch (type) {
      MealPlanPreviewFailureType.authentication =>
        context.l10n.mealPlanAuthentication,
      MealPlanPreviewFailureType.noEligibleRecipes =>
        context.l10n.mealPlanNoEligibleRecipes,
      MealPlanPreviewFailureType.insufficientAllergenCoverage =>
        context.l10n.suggestionAllergens,
      MealPlanPreviewFailureType.dietMismatch => context.l10n.suggestionDiet,
      MealPlanPreviewFailureType.excludedIngredients =>
        context.l10n.suggestionExcluded,
      MealPlanPreviewFailureType.invalidParameters =>
        context.l10n.mealPlanInvalidParameters,
      MealPlanPreviewFailureType.inProgress => context.l10n.mealPlanInProgress,
      MealPlanPreviewFailureType.inputsChanged =>
        context.l10n.mealPlanInputsChanged,
      MealPlanPreviewFailureType.rateLimited => context.l10n.rateLimited,
      MealPlanPreviewFailureType.providerUnavailable =>
        context.l10n.mealPlanProviderUnavailable,
      MealPlanPreviewFailureType.connection => context.l10n.connectionError,
      MealPlanPreviewFailureType.unexpected => context.l10n.unexpectedError,
    };

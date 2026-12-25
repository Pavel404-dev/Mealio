import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../auth/domain/auth_user.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../../food_log/domain/food_log.dart';
import '../../food_log/presentation/food_log_actions.dart';
import '../../food_log/presentation/food_log_day_provider.dart';
import '../../food_log/presentation/food_log_editor.dart';
import '../../meal_plan/data/saved_meal_plan_repository.dart';
import '../../meal_plan/presentation/meal_plan_result_widgets.dart';
import '../../nutrition/domain/nutrition_preferences.dart';
import '../../nutrition/domain/nutrition_failure.dart';
import '../../nutrition/presentation/meal_profile_provider.dart';
import '../../nutrition/presentation/nutrition_localization.dart';
import '../../recipes/domain/recipe_failure.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../../starter/domain/starter_recipe.dart';
import '../../starter/presentation/starter_widgets.dart';
import 'day_account.dart';
import 'day_calendar.dart';
import 'day_data.dart';
import 'day_dock.dart';
import 'day_preferences.dart';
import 'day_meals.dart';
import 'day_nutrition.dart';
import 'day_shortcuts.dart';
import 'day_style.dart';
import 'day_week.dart';

enum _Add { recipe, ingredient, meal, planned }

class Dashboard extends ConsumerStatefulWidget {
  const Dashboard({
    super.key,
    required this.user,
    required this.lifetime,
    required this.onLogout,
  });
  final AuthUser user;
  final int lifetime;
  final VoidCallback onLogout;

  @override
  ConsumerState<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends ConsumerState<Dashboard> {
  DayTab _tab = DayTab.today;
  bool _adding = false;
  double _entrySide = 0;
  bool _weekly = false;
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  final _scroll = ScrollController();
  late final AppLifecycleListener _lifecycle;
  Timer? _midnight;
  CancelToken? _saving;
  DayPreferences get _prefs => ref.read(dayPreferencesProvider);

  bool get _active =>
      mounted &&
      ref.read(secureStorageServiceProvider).ownsSession(widget.lifetime);
  FoodLogDayRequest get _request => (date: _date, lifetime: widget.lifetime);
  DateTime get _today => DateUtils.dateOnly(DateTime.now());

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _resume);
    _scheduleMidnight();
  }

  void _scheduleMidnight() {
    _midnight?.cancel();
    _midnight = Timer(
      DateUtils.addDaysToDate(_today, 1).difference(DateTime.now()),
      _resume,
    );
  }

  void _resume() {
    if (!_active) return;
    _scheduleMidnight();
    if (_tab == DayTab.today && _date != _today) {
      setState(() => _date = _today);
    } else if (_saving == null && _tab != DayTab.more) {
      _refresh();
    }
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _lifecycle.dispose();
    _scroll.dispose();
    _saving?.cancel();
    super.dispose();
  }

  Future<bool> _update({
    String? toggle,
    String? avatar,
    bool? paused,
    (String, TimeOfDay)? time,
    List<DayShortcut>? shortcuts,
  }) async {
    if (!_active) return false;
    return changeDayPreferences(
      context,
      ref,
      (old) => old.change(
        toggle: toggle,
        avatar: avatar,
        paused: paused,
        time: time,
        shortcuts: shortcuts,
      ),
    );
  }

  void _error(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _refresh() {
    if (_weekly) {
      for (final request in weekRequests(_request)) {
        ref.invalidate(foodLogDayProvider(request));
      }
    } else {
      ref.invalidate(foodLogDayProvider(_request));
    }
    ref.invalidate(mealProfileProvider);
    ref.invalidate(dayPlanProvider(_request));
  }

  void _select(DayTab tab, {DateTime? date, bool weekly = false}) {
    if (!_active || _saving != null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final chosen = DateUtils.dateOnly(date ?? _date);
    final today = _today;
    setState(() {
      if (_tab != tab) _entrySide = (tab.index - _tab.index).sign.toDouble();
      _tab = tab;
      _weekly = tab == DayTab.diary && weekly;
      _date =
          tab == DayTab.today || (tab == DayTab.diary && chosen.isAfter(today))
          ? today
          : chosen;
    });
  }

  Future<void> _open(String location, {Object? extra}) async {
    if (!_active) return;
    await context.push<void>(location, extra: extra);
    if (!_active) return;
    if (location.startsWith('/nutrition/')) {
      ref.invalidate(mealProfileProvider);
    }
    if (location.startsWith('/meal-plan')) {
      ref.invalidate(dayPlanProvider(_request));
      ref.invalidate(foodLogDayProvider(_request));
    }
  }

  Future<void> _pickDate() async {
    if (_saving != null) return;
    final next = _tab == DayTab.diary
        ? await pickFoodLogDate(context, _date)
        : await showDatePicker(
            context: context,
            initialDate: _date,
            firstDate: DateTime(1900),
            lastDate: DateTime(9999, 12, 31),
          );
    if (!_active || next == null) return;
    _select(
      _tab == DayTab.today && next != _today ? DayTab.plan : _tab,
      date: next,
      weekly: _weekly,
    );
  }

  Future<T?> _sheet<T>(String title, Widget child, {bool scroll = true}) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: dayPaper,
      barrierColor: const Color(0x7510251e),
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 315),
              reverseDuration: Duration(milliseconds: 230),
            ),
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .87,
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(19, 1, scroll ? 6 : 19, 19),
            child: scroll
                ? RawScrollbar(
                    thumbVisibility: true,
                    thumbColor: dayLeaf.withValues(alpha: .42),
                    radius: const Radius.circular(4),
                    thickness: 3,
                    child: SingleChildScrollView(
                      primary: true,
                      padding: const EdgeInsets.only(right: 13),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            style: dayType(24, weight: FontWeight.w700),
                          ),
                          const SizedBox(height: 17),
                          child,
                        ],
                      ),
                    ),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(title, style: dayType(24, weight: FontWeight.w700)),
                      const SizedBox(height: 17),
                      Flexible(child: child),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Future<void> _avatar() async {
    final next = await _sheet<String>(
      context.l10n.dayChooseAvatar,
      AvatarPicker(selected: _prefs.avatar, email: widget.user.email),
    );
    if (_active && next != null) await _update(avatar: next);
  }

  Future<void> _customize() async {
    final next = await _sheet<List<DayShortcut>>(
      context.l10n.dayCustomize,
      ShortcutPicker(initial: _prefs.shortcuts),
    );
    if (_active && next != null) await _update(shortcuts: next);
  }

  Future<void> _changeTime(DayDish dish) async {
    final initial = _prefs.timeFor(dish.slot);
    if (initial == null || dish.logged || !_active) return;
    final time = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText:
          '${mealPlanSlotLabel(context, dish.slot)} · ${context.l10n.dayUsualTime}',
    );
    if (_active && time != null && time != initial) {
      await _update(time: (dish.slot, time));
    }
  }

  Future<void> _favorites() async {
    final route = await _sheet<String>(
      context.l10n.dayFavorites,
      FavoriteList(
        lifetime: widget.lifetime,
        ids: _prefs.favorites,
        onRemove: (id) => _update(toggle: id),
      ),
      scroll: false,
    );
    if (_active && route != null) await _open(route);
  }

  Future<void> _add(FoodLogControls actions) async {
    if (actions.busy || _saving != null || _adding) return;
    setState(() => _adding = true);
    final l = context.l10n;
    final date = _date.isAfter(_today) ? _today : _date;
    final plan = ref.read(dayPlanProvider(_request)).asData?.value;
    final _Add? result;
    try {
      result = await _sheet<_Add>(
        l.dayWhat,
        Builder(
          builder: (sheet) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                children: [
                  const Icon(CupertinoIcons.calendar, size: 19, color: dayLeaf),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      MediaQuery.textScalerOf(context).scale(15) > 20
                          ? MaterialLocalizations.of(
                              context,
                            ).formatMediumDate(date)
                          : MaterialLocalizations.of(
                              context,
                            ).formatFullDate(date),
                      style: dayType(15, color: dayLeaf),
                    ),
                  ),
                ],
              ),
              DayGroup(
                children: [
                  DayLink(
                    identifier: 'add-recipe',
                    icon: CupertinoIcons.book,
                    leading: const Arrive(
                      delay: 0,
                      offset: Offset(-14, 0),
                      child: ToolArt(
                        DayShortcut.recipes,
                        size: 50,
                        badge: true,
                      ),
                    ),
                    label: l.foodLogChooseRecipe,
                    subtitle: l.dayCollectionHint,
                    onTap: () => Navigator.pop(sheet, _Add.recipe),
                  ),
                  DayLink(
                    identifier: 'add-product',
                    icon: Icons.eco_outlined,
                    leading: const Arrive(
                      delay: 44,
                      offset: Offset(-14, 0),
                      child: ToolArt(DayShortcut.pantry, size: 50, badge: true),
                    ),
                    label: l.foodLogAddIngredient,
                    subtitle: l.dayByWeight,
                    onTap: () => Navigator.pop(sheet, _Add.ingredient),
                  ),
                  DayLink(
                    identifier: 'add-meal',
                    icon: Icons.restaurant_rounded,
                    leading: const Arrive(
                      delay: 88,
                      offset: Offset(-14, 0),
                      child: ToolArt(DayShortcut.ideas, size: 50, badge: true),
                    ),
                    label: l.foodLogComposeMeal,
                    subtitle: l.dayCombine,
                    onTap: () => Navigator.pop(sheet, _Add.meal),
                  ),
                ],
              ),
              if (plan != null && !plan.complete && _date == _today)
                DayGroup(
                  children: [
                    DayLink(
                      identifier: 'add-plan',
                      key: const Key('add-plan'),
                      icon: CupertinoIcons.calendar,
                      leading: const Arrive(
                        delay: 132,
                        offset: Offset(-14, 0),
                        child: ToolArt(
                          DayShortcut.plans,
                          size: 50,
                          badge: true,
                        ),
                      ),
                      label: l.dayFromPlan,
                      onTap: () => Navigator.pop(sheet, _Add.planned),
                    ),
                  ],
                ),
            ],
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _adding = false);
    }
    if (!_active || result == null) return;
    switch (result) {
      case _Add.recipe:
        actions.addRecipe();
      case _Add.ingredient:
        actions.addIngredient();
      case _Add.meal:
        actions.composeMeal();
      case _Add.planned:
        _select(DayTab.plan, date: date);
    }
  }

  Future<void> _logMeal(DayPlan? plan, DayDish dish) async {
    final meal = dish.meal;
    if (!_active || _saving != null || plan == null || meal?.id == null) {
      return;
    }
    if (dish.logged) {
      _select(DayTab.diary, date: _date);
      return;
    }
    final now = DateTime.now();
    if (dish.recipe == null || !DateUtils.isSameDay(now, meal!.date)) return;
    final request = _request;
    final token = CancelToken();
    setState(() => _saving = token);
    try {
      await ref
          .read(savedMealPlanRepositoryProvider)
          .markEaten(
            planId: plan.id,
            meal: meal,
            consumedAt: now,
            lifetime: widget.lifetime,
            cancelToken: token,
          );
    } catch (error) {
      if (mounted && _active) _error(savedPlanFailureMessage(context, error));
    } finally {
      if (mounted && _active) {
        setState(() => _saving = null);
        // Reconcile both sides even after an uncertain network response.
        ref.invalidate(foodLogDayProvider(request));
        ref.invalidate(dayPlanProvider(request));
      }
    }
  }

  void _openPlan(DayPlan plan) =>
      _open('/meal-plan/saved/${Uri.encodeComponent(plan.id)}');

  Future<void> _details(
    DayPlan? plan,
    DayDish dish,
    FoodLogControls actions,
  ) async {
    if (plan == null || dish.idea != null) {
      await _open('/ideas');
      return;
    }
    final l = context.l10n;
    final meal = dish.meal!;
    final result = await _sheet<String>(
      dish.entry?.title ?? dish.recipe?.title ?? l.dayDetails,
      Builder(
        builder: (sheet) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            if (dish.entry?.servings case final actual?)
              Text(
                actual == 1
                    ? l.dayOneServing
                    : l.dayServings(dayNumber(context, actual)),
                style: dayType(16),
              )
            else if (meal.servings case final amount?)
              Text(
                l.mealPlanPortions(dayNumber(context, amount)),
                style: dayType(16),
              ),
            if (dish.entry?.nutrition ?? meal.nutrition case final value?)
              MealPlanNutritionCard(
                nutrition: value,
                title: mealPlanSlotLabel(context, dish.slot),
              ),
            DayGroup(
              children: [
                DayLink(
                  icon: CupertinoIcons.book,
                  label: l.mealPlanOpenRecipe,
                  onTap: () => Navigator.pop(sheet, 'recipe'),
                ),
                if (!dish.logged &&
                    dish.recipe != null &&
                    meal.id != null &&
                    DateUtils.isSameDay(meal.date, _today))
                  DayLink(
                    key: const Key('confirm-planned'),
                    icon: CupertinoIcons.checkmark_circle,
                    label: l.mealPlanMarkEaten,
                    onTap: () => Navigator.pop(sheet, 'log'),
                  ),
                if (dish.logged)
                  DayLink(
                    icon: CupertinoIcons.pencil,
                    label: dish.entry == null ? l.dayDiary : l.dayPortion,
                    onTap: () => Navigator.pop(
                      sheet,
                      dish.entry == null ? 'diary' : 'edit',
                    ),
                  ),
                DayLink(
                  icon: CupertinoIcons.calendar,
                  label: l.dayOpenPlan,
                  onTap: () => Navigator.pop(sheet, 'plan'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (!_active) return;
    switch (result) {
      case 'recipe':
        _open(dish.location);
      case 'plan':
        _openPlan(plan);
      case 'diary':
        _select(DayTab.diary, date: _date);
      case 'edit':
        if (dish.entry case final entry?) actions.edit(entry);
      case 'log':
        await _logMeal(plan, dish);
    }
  }

  List<DayLink> _notices(DayPlan? plan, NutritionTargets? goals) {
    final l = context.l10n;
    return [
      if (goals != null && !goals.complete)
        DayLink(
          icon: CupertinoIcons.scope,
          label: l.dayProfileTip,
          onTap: () => _open('/nutrition/setup'),
        ),
      if (plan != null && !plan.complete)
        DayLink(
          icon: CupertinoIcons.calendar,
          label: l.dayNext,
          subtitle:
              plan.meals[plan.next].recipe?.title ??
              mealPlanSlotLabel(context, plan.meals[plan.next].slot),
          onTap: () => _select(DayTab.plan),
        ),
    ];
  }

  Future<void> _inbox(List<DayLink> notices) async {
    final l = context.l10n;
    final index = await _sheet<int>(
      l.dayNotifications,
      notices.isEmpty
          ? Text(l.dayCaughtUp, style: dayType(16, color: dayMuted))
          : Builder(
              builder: (sheet) => DayGroup(
                children: [
                  for (final (i, n) in notices.indexed)
                    DayLink(
                      icon: n.icon,
                      label: n.label,
                      subtitle: n.subtitle,
                      onTap: () => Navigator.pop(sheet, i),
                    ),
                ],
              ),
            ),
    );
    if (_active && index != null) notices[index].onTap();
  }

  @override
  Widget build(BuildContext context) {
    final request = _request;
    final preferences = ref.watch(dayPreferencesProvider);
    final goals = ref.watch(mealProfileProvider).whenData((p) => p.targets);
    final data = ref.watch(dayPlanProvider(request));
    final log = ref.watch(foodLogDayProvider(request));
    final addRequest = _date.isAfter(_today)
        ? (date: _today, lifetime: widget.lifetime)
        : request;
    return PopScope(
      canPop: _tab == DayTab.today,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _tab != DayTab.today) _select(DayTab.today);
      },
      child: Theme(
        data: tarelinoAuthTheme(context),
        child: FoodLogActions(
          request: addRequest,
          onChanged: (changed) {
            ref.invalidate(dayPlanProvider(request));
            _select(DayTab.diary, date: changed);
          },
          builder: (context, actions) => Scaffold(
            key: const Key('home-screen'),
            backgroundColor: dayPaper,
            bottomNavigationBar: DayDock(
              tab: _tab,
              adding: _adding,
              onTap: (next) {
                if (actions.busy || _saving != null) return;
                if (next == DayTab.add) {
                  _add(actions);
                  return;
                }
                _select(next);
              },
            ),
            body: SafeArea(
              bottom: false,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: RefreshIndicator(
                    color: dayLeaf,
                    onRefresh: () async {
                      if (_saving != null || actions.busy) return;
                      _refresh();
                      try {
                        await Future.wait<Object?>([
                          ref.read(mealProfileProvider.future),
                          ref.read(dayPlanProvider(request).future),
                          ref.read(foodLogDayProvider(request).future),
                        ]);
                      } catch (_) {
                        /* Each failed section has its own recovery UI. */
                      }
                    },
                    child: SingleChildScrollView(
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(
                        MediaQuery.sizeOf(context).width < 360 ? 14 : 19,
                        8,
                        MediaQuery.sizeOf(context).width < 360 ? 14 : 19,
                        23,
                      ),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey(_tab),
                        tween: Tween(begin: 0, end: 1),
                        duration: starterMotion(context, 260),
                        curve: dayEase,
                        builder: (context, progress, child) =>
                            Transform.translate(
                              offset: Offset(
                                _entrySide * 21 * (1 - progress),
                                _entrySide == 0 ? 8 * (1 - progress) : 0,
                              ),
                              child: Opacity(
                                opacity: .55 + progress * .45,
                                child: child,
                              ),
                            ),
                        child: _content(
                          context,
                          actions,
                          goals,
                          data,
                          log,
                          preferences,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    FoodLogControls actions,
    AsyncValue<NutritionTargets> goals,
    AsyncValue<DayPlan?> data,
    AsyncValue<FoodLogDay> log,
    DayPreferences preferences,
  ) {
    final l = context.l10n;
    final diary = log.asData?.value;
    final plan = data.asData?.value?.withDiary(diary);
    final targets = goals.asData?.value;
    final notices = _notices(plan, targets);
    final name = widget.user.fullName?.trim() ?? '';
    final label = name.isEmpty ? l.dayProfile : '${l.dayProfile} · $name';
    final title = switch (_tab) {
      DayTab.plan => l.dayMyPlan,
      DayTab.more => l.dayMore,
      DayTab.diary => l.dayDiary,
      _ => l.dayToday,
    };
    void create() => _open('/meal-plan', extra: _date);
    void browse() => _open('/ideas/results', extra: const <Product>{});
    void motion() => _update(paused: !preferences.paused);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DayHeader(
          title: title,
          avatar: preferences.avatar,
          profileLabel: label,
          onProfile: _avatar,
          onDate: _pickDate,
          date: _tab == DayTab.more ? null : _date,
          noticeCount: notices.length,
          onInbox: _tab == DayTab.today ? () => _inbox(notices) : null,
        ),
        const SizedBox(height: 8),
        if (_tab == DayTab.today) ...[
          DayNutrition(
            actual: diary?.nutrition,
            targets: targets,
            loading:
                (log.isLoading && !log.hasValue) ||
                (goals.isLoading && !goals.hasValue),
            paused: preferences.paused,
            onPause: motion,
            onGoal: () => _open('/nutrition/setup'),
            complete: plan?.complete == true,
          ),
          if (log.hasError || goals.hasError)
            _retry(_failure(log.error ?? goals.error!)),
          const SizedBox(height: 3),
          if (data.isLoading && !data.hasValue)
            const _MenuSkeleton()
          else if (data.hasError)
            _retry(_failure(data.error!))
          else
            DayMenu(
              plan: plan,
              preferences: preferences,
              busy: _saving != null || data.isLoading || log.isLoading,
              onOpen: (dish) => _open(dish.location),
              onMark: (dish) => _logMeal(plan, dish),
              onDetails: (dish) => _details(plan, dish, actions),
              onTime: _changeTime,
              onPlan: plan == null ? create : () => _select(DayTab.plan),
            ),
          const SizedBox(height: 14),
          const StarterCard(),
          const SizedBox(height: 12),
          DayGroup(
            children: [
              DayLink(
                icon: CupertinoIcons.book,
                label: l.dayAllRecipes,
                onTap: browse,
              ),
              DayLink(
                icon: CupertinoIcons.heart,
                label: l.dayFavorites,
                onTap: _favorites,
              ),
            ],
          ),
        ] else if (_tab == DayTab.more)
          DayAccount(
            name: name,
            onSearchIngredient: actions.searchIngredient,
            email: widget.user.email,
            onCustomize: _customize,
            preferences: preferences,
            onProfile: _avatar,
            onOpen: (route) =>
                route == '/ideas/results' ? browse() : _open(route),
            onFavorites: _favorites,
            onMotion: motion,
            onLogout: widget.onLogout,
          )
        else ...[
          if (_tab == DayTab.diary) ...[
            JournalTabs(
              weekly: _weekly,
              onChange: (value) => _select(DayTab.diary, weekly: value),
            ),
            const SizedBox(height: 12),
          ],
          if (_weekly)
            JournalWeek(
              end: _request,
              targets: targets,
              onDay: (date) => _select(DayTab.diary, date: date),
              onEnd: (date) => _select(DayTab.diary, date: date, weekly: true),
            )
          else ...[
            DayStrip(
              date: _date,
              onChange: (date) => _select(_tab, date: date),
              allowFuture: _tab == DayTab.plan,
            ),
            const SizedBox(height: 15),
            if (_tab == DayTab.plan) ...[
              if (data.isLoading && !data.hasValue)
                const _MenuSkeleton()
              else if (data.hasError)
                _retry(_failure(data.error!))
              else
                DayAgenda(
                  plan: plan,
                  preferences: preferences,
                  onDish: (dish) => _details(plan, dish, actions),
                  onFullPlan: () => _openPlan(plan!),
                  onCreate: create,
                  onSaved: () => _open('/meal-plan/saved'),
                  onShopping: () => _open(
                    plan == null
                        ? '/shopping-list'
                        : '/meal-plan/saved/${Uri.encodeComponent(plan.id)}/shopping-list',
                  ),
                ),
            ] else if (log.isLoading && !log.hasValue)
              const _MenuSkeleton()
            else if (diary == null)
              _retry(_failure(log.error!))
            else
              DayDiary(
                log: diary,
                targets: targets,
                actions: actions,
                add: () => _add(actions),
              ),
          ],
        ],
      ],
    );
  }

  String _failure(Object error) => switch (error) {
    FoodLogFailure failure => failure.localized(context.l10n),
    RecipeFailure failure => failure.localized(context.l10n),
    NutritionFailure failure => nutritionFailureLabel(failure, context.l10n),
    _ => savedPlanFailureMessage(context, error),
  };

  Widget _retry(String message) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: DayGroup(
      children: [
        DayLink(
          icon: CupertinoIcons.refresh,
          label: context.l10n.retry,
          subtitle: message,
          onTap: _refresh,
        ),
      ],
    ),
  );
}

class _MenuSkeleton extends StatelessWidget {
  const _MenuSkeleton();
  @override
  Widget build(BuildContext context) => LoadingShimmer(
    child: Column(
      spacing: 12,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final height in [23.0, 45.0, 200.0])
          Container(
            height: height,
            width: height == 23 ? 155 : double.infinity,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(height == 200 ? 28 : 17),
              color: Colors.white,
            ),
          ),
      ],
    ),
  );
}

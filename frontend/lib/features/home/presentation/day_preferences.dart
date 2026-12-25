import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../auth/presentation/auth_controller.dart';

// Editable local suggestions from the Today design, never consumption times.
const defaultMealTimes = {
  'breakfast': 8 * 60 + 30,
  'lunch': 13 * 60,
  'snack': 16 * 60,
  'dinner': 19 * 60 + 30,
};

/// Show saved meals in the same order as Today, even if a server returns
/// slots alphabetically. Keep custom slots after the standard ones.
int compareMealSlots(String left, String right) =>
    (defaultMealTimes[left] ?? 24 * 60).compareTo(
      defaultMealTimes[right] ?? 24 * 60,
    );

enum DayShortcut { recipes, pantry, shopping, favorites, plans, ideas }

/// Device preferences contain artwork, shortcuts, meal times and recipe references.
/// The storage key is scoped to the signed-in account, never the email address.
class DayPreferences {
  const DayPreferences({
    this.avatar = 'avo',
    this.favorites = const {},
    this.times = const {},
    this.shortcuts = defaults,
    this.paused = false,
  });
  static const avatars = ['avo', 'milo', 'berry', 'egg', 'blue', 'orange'];
  static const defaults = [
    DayShortcut.recipes,
    DayShortcut.pantry,
    DayShortcut.shopping,
    DayShortcut.favorites,
  ];
  final List<DayShortcut> shortcuts;
  final String avatar;
  final Set<String> favorites;
  final Map<String, int> times;
  final bool paused;

  TimeOfDay? timeFor(String slot) {
    final minutes = times[slot] ?? defaultMealTimes[slot];
    if (minutes == null) return null;
    return TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
  }

  DayPreferences change({
    String? avatar,
    bool? paused,
    String? toggle,
    (String, TimeOfDay)? time,
    List<DayShortcut>? shortcuts,
  }) {
    final next = Set.of(favorites);
    if (toggle != null && !next.add(toggle)) next.remove(toggle);
    return DayPreferences(
      avatar: avatar ?? this.avatar,
      shortcuts: shortcuts == null
          ? this.shortcuts
          : List.unmodifiable(shortcuts),
      times: time == null
          ? times
          : Map.unmodifiable({
              ...times,
              time.$1: time.$2.hour * 60 + time.$2.minute,
            }),
      favorites: Set.unmodifiable(next),
      paused: paused ?? this.paused,
    );
  }

  static Future<DayPreferences> read(Ref ref, String owner) async {
    final raw = await ref
        .read(flutterSecureStorageProvider)
        .read(key: 'tarelino_day_v1_$owner');
    if (raw == null) return const DayPreferences();
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic>) return const DayPreferences();
    final ids = data['favorites'];
    final times = data['times'];
    final keys = data['shortcuts'];
    final known = DayShortcut.values.asNameMap();
    final pins = <DayShortcut>{
      if (keys is List)
        for (final name in keys) ?known[name],
      ...defaults,
    };
    return DayPreferences(
      shortcuts: List.unmodifiable(pins.take(defaults.length)),
      times: {
        if (times is Map)
          for (final key in defaultMealTimes.keys)
            if (times[key] case final int value when value >= 0 && value < 1440)
              key: value,
      },
      avatar: avatars.contains(data['avatar'])
          ? data['avatar'] as String
          : 'avo',
      paused: data['paused'] == true,
      favorites: ids is List
          ? Set.unmodifiable(
              ids.whereType<String>().where(
                (s) => s.startsWith('recipe:') || s.startsWith('idea:'),
              ),
            )
          : const {},
    );
  }

  Future<void> save(Ref ref, String owner) => ref
      .read(flutterSecureStorageProvider)
      .write(
        key: 'tarelino_day_v1_$owner',
        value: jsonEncode({
          'avatar': avatar,
          'paused': paused,
          'favorites': favorites.toList(),
          'times': times,
          'shortcuts': shortcuts.map((s) => s.name).toList(),
        }),
      );
}

/// Today and the recipe routes share a single store. Never rewrite a whole
/// preferences record from an old copy held by a route under the Navigator.
final dayPreferencesProvider = NotifierProvider<DaySettings, DayPreferences>(
  DaySettings.new,
);

class DaySettings extends Notifier<DayPreferences> {
  String? _owner;
  bool _loaded = false;
  Future<void> _tail = Future<void>.value();

  @override
  DayPreferences build() {
    final owner = ref.watch(
      authControllerProvider.select((session) {
        final user = session.asData?.value.user;
        return user != null && user.emailVerified ? user.id : null;
      }),
    );
    _owner = owner;
    _loaded = false;
    if (owner != null) {
      final scope = ref;
      // Finish the previous account's last write before reading on re-entry.
      _tail = _tail.then((_) => _load(scope, owner));
    }
    return const DayPreferences();
  }

  Future<void> _load(Ref scope, String owner) async {
    if (!scope.mounted || owner != _owner) return;
    try {
      final preferences = await DayPreferences.read(scope, owner);
      if (scope.mounted && owner == _owner) {
        _loaded = true;
        state = preferences;
      }
    } catch (_) {
      // Retry on a tap. A failed read must never overwrite stored settings.
    }
  }

  Future<bool> write(DayPreferences Function(DayPreferences) change) {
    final owner = _owner;
    if (owner == null) return Future.value(false);
    final scope = ref;
    final storage = ref.read(secureStorageServiceProvider);
    final lifetime = storage.sessionLifetime;
    bool active() =>
        scope.mounted && _owner == owner && storage.ownsSession(lifetime);
    final result = _tail.then((_) async {
      if (!active()) return false;
      if (!_loaded) await _load(scope, owner);
      if (!_loaded || !active()) return false;
      final previous = state;
      final next = change(previous);
      state = next;
      try {
        await next.save(scope, owner);
        return active();
      } catch (_) {
        if (active()) state = previous;
        return false;
      }
    });
    _tail = result.then<void>((_) {});
    return result;
  }
}

Future<bool> changeDayPreferences(
  BuildContext context,
  WidgetRef ref,
  DayPreferences Function(DayPreferences) change,
) async {
  final ok = await ref.read(dayPreferencesProvider.notifier).write(change);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(context.l10n.bookSaveFailed)));
  }
  return ok;
}

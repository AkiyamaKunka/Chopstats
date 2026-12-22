/// Which of today's meals the user is done with Quick check on, so that
/// Today's chip asks about each of them once. One small preferences value,
/// kept with the app's settings, never exported:
///
///   `meal_check.done_v1` = `{"v":1,"day":"2026-12-21","meals":[7,9]}`
///
/// Meal ids of one day, and nothing about the meals. The chip is for the
/// meals of today only, so the first one of another day takes the place of
/// the day before. A corrupt value reads as empty.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The preferences key.
const String mealChecksDonePrefsKey = 'meal_check.done_v1';

/// Built once (di.dart). The value is read from the preferences once, here,
/// and kept: other code reloads them while the app is in use, and such a
/// reload can put an older value back over a newer one (as in
/// services/usual/usual_choices.dart). Only the app engine writes it.
class MealChecksDone {
  MealChecksDone(this._prefs) {
    try {
      final doc = jsonDecode(_prefs.getString(mealChecksDonePrefsKey) ?? '');
      if (doc case {'v': 1, 'day': String day, 'meals': List meals}) {
        _day = day;
        _meals = {
          for (final id in meals)
            if (id is int && id > 0) id,
        };
      }
    } catch (_) {} // nothing stored, or nothing the app wrote
  }

  final SharedPreferences _prefs;
  String _day = '';
  Set<int> _meals = const {};

  /// The meals of [day] (YYYY-MM-DD) the user is done with.
  Set<int> on(String day) => day == _day ? _meals : const {};

  /// The user is done with the meal [mealId] of [day]: at once here, and in
  /// the preferences when this completes. A write that fails is no error:
  /// after a restart the chip asks again.
  Future<void> add(String day, int mealId) async {
    _meals = {...on(day), mealId};
    _day = day;
    final raw = jsonEncode({'v': 1, 'day': _day, 'meals': _meals.toList()});
    try {
      await _prefs.setString(mealChecksDonePrefsKey, raw);
    } catch (_) {}
  }
}

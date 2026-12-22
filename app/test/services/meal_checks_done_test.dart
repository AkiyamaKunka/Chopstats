// Which of today's meals the user is done with Quick check on: one small
// preferences value, of one day and meal ids only.
import 'dart:convert';

import 'package:calorie_tracker/services/meal_checks_done.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _today = '2026-12-21', _tomorrow = '2026-12-22';

void main() {
  Future<(MealChecksDone, SharedPreferences)> store(
      [Map<String, Object> initial = const {}]) async {
    SharedPreferences.setMockInitialValues(initial);
    final prefs = await SharedPreferences.getInstance();
    return (MealChecksDone(prefs), prefs);
  }

  test('is kept over a restart of the app', () async {
    final (done, prefs) = await store();
    expect(done.on(_today), isEmpty);
    await done.add(_today, 7);
    await done.add(_today, 9);
    await done.add(_today, 7);
    expect(done.on(_today), {7, 9});
    expect(MealChecksDone(prefs).on(_today), {7, 9});
  });

  test('is for one day: the first of the next takes its place', () async {
    final (done, prefs) = await store();
    await done.add(_today, 7);
    expect(done.on(_tomorrow), isEmpty);
    await done.add(_tomorrow, 12);
    expect(done.on(_tomorrow), {12});
    expect(done.on(_today), isEmpty);
    expect(MealChecksDone(prefs).on(_today), isEmpty);
  });

  test('two in a row, neither waited for, are both kept', () async {
    final (done, prefs) = await store();
    final first = done.add(_today, 7), second = done.add(_today, 9);
    expect(done.on(_today), {7, 9}, reason: 'at once');
    await Future.wait([first, second]);
    expect(MealChecksDone(prefs).on(_today), {7, 9});
  });

  test('an older value back in the preferences brings no meal back',
      () async {
    // Other code reloads the preferences while the app is in use, and such
    // a reload can bring a value from before the last write.
    final (done, prefs) = await store();
    await done.add(_today, 7);
    await prefs.setString(mealChecksDonePrefsKey, '');
    expect(done.on(_today), {7});
    await done.add(_today, 9);
    expect(MealChecksDone(prefs).on(_today), {7, 9});
  });

  test('a missing or corrupt value reads as empty', () async {
    for (final Object? raw in [
      null,
      7,
      '',
      'not json',
      '[]',
      '{"v":2,"day":"$_today","meals":[7]}',
      '{"v":1,"day":"$_today","meals":7}',
      '{"v":1,"day":20261221,"meals":[7]}',
      '{"v":1,"meals":[7]}',
      '{"v":1,"day":"$_today","meals":["7",0,-1,7.5,null]}',
    ]) {
      final (done, _) = await store({mealChecksDonePrefsKey: ?raw});
      expect(done.on(_today), isEmpty, reason: '$raw');
      await done.add(_today, 9);
      expect(done.on(_today), {9}, reason: '$raw');
    }
  });

  test('only the day and the ids of the meals are stored', () async {
    final (done, prefs) = await store();
    await done.add(_today, 7);
    expect(jsonDecode(prefs.getString(mealChecksDonePrefsKey)!),
        {'v': 1, 'day': _today, 'meals': [7]});
  });
}

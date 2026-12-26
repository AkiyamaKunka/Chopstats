/// A portion changed, saved, and given back later: the food has the numbers
/// it was logged with again, not twice their rounded halves.
library;

import 'dart:convert';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_check_logic.dart';
import 'package:calorie_tracker/core/usual_foods_logic.dart'
    show marksOwnNumbers;
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/edit_meal_form.dart';
import 'fakes.dart';
import 'quick_check_fixtures.dart';

const _day = '2026-12-21';
final _now = DateTime(2026, 12, 21, 19);

/// 333 kcal and tenths of a gram: no half of it doubles back.
final _chicken = checkedItem('Grilled chicken (~145 g)', 333,
    p: 41.3, c: 0.7, f: 17.1, oil: 7.5);

Meal _meal(Map<String, dynamic> analysis) {
  final meal = checkMeal(date: _day);
  return Meal(
      id: 7,
      date: meal.date,
      time: meal.time,
      timestamp: meal.timestamp,
      source: meal.source,
      imageHash: meal.imageHash,
      corrected: true,
      analysis: jsonDecode(jsonEncode(analysis)) as Map<String, dynamic>);
}

/// [meal] opened, [portion] typed into its first food, saved.
Meal _give(Meal meal, String portion) =>
    _meal((EditMealForm(meal)..portion(0, portion)).save(_now));

Map<String, dynamic> _food(Meal meal, [int at = 0]) =>
    (meal.analysis['food_items'] as List)[at] as Map<String, dynamic>;

List<Object?> _numbers(Meal meal) => [
      for (final key in [
        'name',
        'estimated_calories',
        'protein_g',
        'carbs_g',
        'fat_g'
      ])
        _food(meal)[key],
    ];

void main() {
  setUpAll(loadIphoneFonts);

  final logged = checkMeal(date: _day, items: [_chicken, riceItem]);

  for (final way in [
    ['72.5', '145'],
    ['72.5', '108.75', '290', '217.5', '145'],
    ['1', '145'],
    ['72.5', '145', '72.5', '145'],
  ]) {
    test('saved at ${way.join(', ')} g: the numbers it was logged with', () {
      final back = way.fold(logged, _give);
      expect(_numbers(back), _numbers(logged));
      expect(marksOwnNumbers(_food(back)), isFalse,
          reason: 'the numbers are the AI\'s, the amount the user\'s');
      for (final key in ['total_calories', 'total_protein_g', 'total_fat_g']) {
        expect(back.analysis[key], logged.analysis[key], reason: key);
      }
    });
  }

  test('every amount in between is of the numbers it was logged with', () {
    final direct = _give(logged, '217.5');
    final after = _give(_give(logged, '72.5'), '217.5');
    expect(_numbers(after), _numbers(direct));
    expect(_food(after)['user'], containsPair('ai_name', _chicken['name']));
  });

  test('blank or the saved amount typed again changes nothing', () {
    final half = _give(logged, '72.5');
    final form = EditMealForm(half)
      ..portion(0, '145')
      ..portion(0, '72.5');
    expect(form.save(_now)['food_items'], half.analysis['food_items']);
  });

  test('a number typed since is what the next amount scales', () {
    final typed = _meal((EditMealForm(_give(logged, '72.5'))
          ..calories(0, 200))
        .save(_now));
    expect(_numbers(_give(typed, '145'))[1], 400);
  });

  test('an answer about the oil since: the numbers it gave are scaled', () {
    final half = _give(checkMeal(date: _day), '140');
    final light = _meal(withMealCheck(half.analysis, oil: 0,
        now: _now)!);
    final kcal = _numbers(light)[1]! as num;
    expect(kcal, 127);
    expect(_numbers(_give(light, '280'))[1], 254);
    final counted = _meal(withMealCheck(light.analysis, oil: 1, now: _now)!);
    expect(_numbers(_give(counted, '280')), _numbers(checkMeal(date: _day)));
  });

  testWidgets('×½, Save, open again, ×1: 333 kcal, not 334', (tester) async {
    final dao = FakeDao()..seed(logged);
    Future<void> tap(String label) async {
      await tester.pumpWidget(const SizedBox());
      await pumpApp(
          tester,
          MealEditorScreen(
              dao: dao, meal: dao.byId(7), now: () => _now, openItem: 0),
          size: const Size(390, 1800),
          padding: EdgeInsets.zero);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pumpAndSettle();
    }

    await tap('×½');
    expect(_numbers(dao.byId(7)).take(2), ['Grilled chicken (~72.5 g)', 167]);
    await tap('×1');
    expect(_numbers(dao.byId(7)), _numbers(logged));
  });
}

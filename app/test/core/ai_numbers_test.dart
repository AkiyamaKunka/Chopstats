// Which meals have calories and nutrition from the AI (core/ai_numbers.dart),
// through the writers that change a stored meal: Edit meal, a note to the
// AI, a fix in words, a leftovers photo, and a meal logged again.
import 'dart:convert';

import 'package:calorie_tracker/core/ai_numbers.dart';
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/ui/meal_edit_logic.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 11, 20, 13);

/// [analysis] stored and read back.
Meal _stored(String source, Map<String, dynamic> analysis,
        {bool corrected = false}) =>
    Meal(
      id: 7,
      date: '2026-11-20',
      time: '12:30 PM',
      timestamp: '2026-11-20T12:30:00.000',
      source: source,
      analysis: jsonDecode(jsonEncode(analysis)) as Map<String, dynamic>,
      corrected: corrected,
    );

Map<String, dynamic> _photoMeal() => {
      'is_food': true,
      'meal_description': 'Rice with pork',
      'total_calories': 700,
      'total_protein_g': 27,
      'total_carbs_g': 83,
      'total_fat_g': 25.8,
      'food_items': [
        for (final (name, kcal, p, c, f) in [
          ('Steamed rice', 340, 5, 83, 0.8),
          ('Braised pork', 360, 22, 0, 25),
        ])
          {
            'name': name,
            'estimated_calories': kcal,
            'protein_g': p,
            'carbs_g': c,
            'fat_g': f,
          },
      ],
    };

/// A meal typed in the editor: two foods, or the totals alone.
Meal _typed({bool foods = true, String source = MealSource.appManual}) {
  final draft = MealDraft.blank(_now)..description = 'Lunch';
  if (foods) {
    for (final (name, kcal) in [('Rice', '250'), ('Egg', '80')]) {
      draft.addItem()
        ..name = name
        ..calories = kcal
        ..protein = '6'
        ..carbs = '3'
        ..fat = '2';
    }
    final t = draft.itemTotals();
    draft
      ..calories = '${t.calories}'
      ..protein = '${t.protein}'
      ..carbs = '${t.carbs}'
      ..fat = '${t.fat}';
  } else {
    draft.calories = '450';
  }
  return _stored(source, draft.toAnalysis(now: _now));
}

/// [meal] saved again from Edit meal after [change].
Meal _edited(Meal meal, void Function(MealDraft draft) change) {
  final draft = MealDraft.fromMeal(meal);
  change(draft);
  return _stored(
      meal.source, draft.toAnalysis(now: _now.add(const Duration(hours: 1))),
      corrected: true);
}

void main() {
  test('the AI read the meal: from a photo, from words, or nobody knows', () {
    for (final source in [
      MealSource.appPhoto,
      MealSource.appWatch,
      MealSource.manualText,
      'telegram',
      '',
    ]) {
      expect(hasAiNumbers(_stored(source, _photoMeal())), isTrue,
          reason: source);
    }
  });

  test('typed by hand: none, with foods or totals only, and to a photo the '
      'AI did not read', () {
    for (final source in [MealSource.appManual, MealSource.appManualPhoto]) {
      for (final foods in [true, false]) {
        expect(hasAiNumbers(_typed(foods: foods, source: source)), isFalse,
            reason: '$source foods: $foods');
      }
    }
  });

  test('a typed meal the user changes stays theirs, as often as they do', () {
    var meal = _edited(_typed(), (d) => d.items[0].calories = '300');
    expect(hasAiNumbers(meal), isFalse);
    meal = _edited(meal, (d) => d.items[1].name = 'Two eggs');
    expect(hasAiNumbers(meal), isFalse);
    meal = _edited(
        meal,
        (d) => d.addItem()
          ..name = 'Milk'
          ..calories = '120');
    expect(hasAiNumbers(meal), isFalse);
    // One whose numbers were left blank says nothing.
    meal = _edited(meal, (d) => d.addItem().name = 'Toast');
    expect(hasAiNumbers(meal), isFalse);
  });

  test('one typed before foods had marks is still theirs after a change', () {
    final old = _typed();
    final foods = [
      for (final food in old.analysis['food_items'] as List)
        {...food as Map}..remove('user'),
    ];
    final meal = _stored(
        old.source, {...old.analysis, 'food_items': foods});
    expect(hasAiNumbers(meal), isFalse);
    expect(hasAiNumbers(_edited(meal, (d) => d.items[0].calories = '300')),
        isFalse);
  });

  test('a note to the AI brings its numbers in, until the user types over '
      'them', () {
    const answer = MealCorrectionProposal(changed: {
      0: MealCorrectionItem(
          name: 'Fried rice', calories: 420, protein: 9, carbs: 55, fat: 18),
    });
    final draft = MealDraft.fromMeal(_typed()).withCorrection(answer, step: 1);
    final meal = _stored(MealSource.appManual, draft.toAnalysis(now: _now),
        corrected: true);
    expect(hasAiNumbers(meal), isTrue);
    expect(
        hasAiNumbers(_edited(
            meal,
            (d) => d.items[0]
              ..calories = '400'
              ..protein = '8')),
        isFalse);
  });

  test('a fix in words: the AI writes every food anew', () {
    expect(
        hasAiNumbers(
            _stored(MealSource.appManual, _photoMeal(), corrected: true)),
        isTrue);
  });

  test('a leftovers photo cuts the numbers by what the AI saw', () {
    Meal after(double left) => _stored(
        MealSource.appManual,
        applyLeftover(_typed().analysis, {'leftover_fraction': left},
                leftoverPhotoMd5: 'abc', appliedAtIso: '2026-11-20T14:00:00Z')!
            .adjusted,
        corrected: true);
    expect(hasAiNumbers(after(0.5)), isTrue);
  });

  test('what the stored meal cannot tell counts as the AI\'s', () {
    // Totals alone, changed by the user or by the AI.
    expect(
        hasAiNumbers(
            _edited(_typed(foods: false), (d) => d.calories = '500')),
        isTrue);
    // Logged again: the copy of a typed meal and of the AI's look the same.
    expect(hasAiNumbers(_stored(MealSource.appRepeat, _typed().analysis)),
        isTrue);
  });
}

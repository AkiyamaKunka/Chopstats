// Edit meal, a food corrected by the AI on a meal that was eaten in part: the
// user said so in Quick check, or a leftovers photo did. Its numbers are the
// part's, while its names keep the amounts that were served. Sent like that,
// 280 g of beef with the calories of 140 g, a food named anew came back with
// the calories of all 280 g. So the AI is told the amounts that were eaten.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/meal_check_logic.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/core/name_portion.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/editor_rows.dart';
import 'fakes.dart';

DateTime _clock() => DateTime(2026, 12, 4, 19, 5);

Finder _key(String k) => find.byKey(Key(k));

String _text(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

/// Every food's name and kcal in the form.
List<(String, String)> _rows(WidgetTester tester) => [
      for (var i = 0; i < 2; i++)
        (_text(tester, 'itemName$i'), _text(tester, 'itemCal$i'))
    ];

/// 1,028 kcal, of which nothing was left.
Map<String, dynamic> _dinner() => {
      'is_food': true,
      'meal_description': 'Dinner',
      'total_calories': 1028,
      'total_protein_g': 64,
      'total_carbs_g': 116,
      'total_fat_g': 32,
      'food_items': [
        {
          'name': 'Braised beef (~280 g)',
          'estimated_calories': 560,
          'protein_g': 56,
          'carbs_g': 14,
          'fat_g': 31,
        },
        {
          'name': 'Steamed rice (~360 g)',
          'estimated_calories': 468,
          'protein_g': 8,
          'carbs_g': 102,
          'fat_g': 1,
        },
      ],
    };

Map<String, dynamic> _ateHalf() =>
    withMealCheck(_dinner(), share: 0.5, now: _clock())!;

/// Half of the beef and a quarter of the rice came back on the plate.
Map<String, dynamic> _leftovers() => applyLeftover(
      _dinner(),
      {
        'leftover_fraction': 0.4,
        'same_meal': true,
        'items': [
          {'name': 'Braised beef (~280 g)', 'left_fraction': 0.5},
          {'name': 'Steamed rice (~360 g)', 'left_fraction': 0.25},
        ],
      },
      leftoverPhotoMd5: 'abc',
      appliedAtIso: '2026-12-04T18:40:00.000Z',
    )!
        .adjusted;

/// An AI that keeps to the prompt: another food at the amount the food had
/// (roast duck: 940 kcal in 280 g), another amount scaled from the numbers
/// as given.
class _ByTheRules extends FakeExecutor {
  @override
  Future<MealNoteOutcome> correctMeal(
      MealCorrectionInput meal, String note) async {
    correctedNotes.add((meal, note));
    final duck = note.contains('duck');
    final food = meal.items[duck ? 0 : 1];
    final had = readNamePortion(food.name).value;
    final grams = duck ? had : 100;
    MealCorrectionItem at(String name, List<num> numbers, num per) {
      num g(num v) => (v * grams / per * 10).round() / 10;
      return MealCorrectionItem(
        name: '$name (~${grams.round()} g)',
        calories: (numbers[0] * grams / per).round(),
        protein: g(numbers[1]),
        carbs: g(numbers[2]),
        fat: g(numbers[3]),
      );
    }

    return MealNoteOutcome(
        reply: MealCorrected(MealCorrectionProposal(
      changed: duck
          ? {0: at('Roast duck', const [940, 52, 0, 80], 280)}
          : {1: at('Steamed rice', food.numbers, had)},
      reason: 'As the note says.',
    )));
  }
}

/// The real screen over [analysis], and the AI its notes go to.
Future<(FakeDao, _ByTheRules)> _open(
    WidgetTester tester, Map<String, dynamic> analysis) async {
  final dao = FakeDao()
    ..seed(Meal(
      id: 1,
      date: '2026-12-04',
      time: '6:04 PM',
      timestamp: '2026-12-04T18:04:00.000',
      source: MealSource.appPhoto,
      imageHash: 'h1',
      corrected: true,
      analysis: analysis,
    ));
  final ai = _ByTheRules();
  await pumpApp(
      tester,
      MealEditorScreen(
          dao: dao,
          meal: dao.meals.first,
          now: _clock,
          settings: FakeSettings(apiKey: 'k'),
          noteCorrector: ai),
      size: const Size(390, 6000));
  await tester.pumpAndSettle();
  await openAllItemRows(tester);
  return (dao, ai);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

/// The beef is renamed to [name], and Estimate again is tapped.
Future<void> _estimateAgain(WidgetTester tester, String name) async {
  await tester.enterText(_key('itemName0'), name);
  await tester.pump();
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(seconds: 1));
  await _tap(tester, 'itemEstimate0');
  await openAllItemRows(tester);
}

Future<void> _note(WidgetTester tester, String note) async {
  await tester.enterText(_key('mealNoteField'), note);
  await tester.pump();
  await _tap(tester, 'mealNoteSend');
  await openAllItemRows(tester);
}

void main() {
  testWidgets('all of it eaten: the amounts are the ones in the names',
      (tester) async {
    final (dao, ai) = await _open(tester, _dinner());
    await _estimateAgain(tester, 'Roast duck (~280 g)');
    final (sent, note) = ai.correctedNotes.single;
    expect([for (final i in sent.items) (i.name, i.calories)],
        [('Braised beef (~280 g)', 560), ('Steamed rice (~360 g)', 468)]);
    expect(note, 'Braised beef was actually Roast duck (~280 g)');
    expect(_rows(tester),
        [('Roast duck (~280 g)', '940'), ('Steamed rice (~360 g)', '468')]);
    await _tap(tester, 'saveMealButton');
    expect(dao.meals.single.analysis['total_calories'], 1408);
  });

  testWidgets('"I ate ½", Estimate again: half of the duck, not all of it',
      (tester) async {
    final (dao, ai) = await _open(tester, _ateHalf());
    expect(_text(tester, 'editorCalories'), '514');
    await _estimateAgain(tester, 'Roast duck (~280 g)');
    final (sent, note) = ai.correctedNotes.single;
    expect([for (final i in sent.items) (i.name, i.calories)],
        [('Braised beef (~140 g)', 280), ('Steamed rice (~180 g)', 234)]);
    expect(note, 'Braised beef was actually Roast duck (~140 g)');
    // The food nobody asked about reads as it did.
    expect(_rows(tester),
        [('Roast duck (~140 g)', '470'), ('Steamed rice (~360 g)', '234')]);
    expect(_text(tester, 'editorCalories'), '704');

    await _tap(tester, 'saveMealButton');
    final saved = dao.meals.single.analysis;
    expect(saved['total_calories'], 704);
    expect(readMealCheck(saved, now: _clock()).share, 0.5);
    // Another answer moves the rice; the duck stays what was eaten of it.
    expect(withMealCheck(saved, share: 0.25, now: _clock())!['total_calories'],
        470 + 117);
  });

  // The share was left on the meal with nothing it was a share of: no Quick
  // check, and no way to make the meal whole again.
  testWidgets('"I ate ½" of the only dish, then a note: the meal is what was '
      'eaten, and Quick check asks about it again', (tester) async {
    final dinner = _dinner();
    final (dao, _) = await _open(
        tester,
        withMealCheck({
          ...dinner,
          'total_calories': 560,
          'food_items': [(dinner['food_items'] as List).first],
        }, share: 0.5, now: _clock())!);
    await _note(tester, 'The beef was roast duck');
    expect(_text(tester, 'itemName0'), 'Roast duck (~140 g)');
    await _tap(tester, 'saveMealButton');
    final saved = dao.meals.single.analysis;
    expect(saved['total_calories'], 470);
    expect(eatenInPart(saved), isFalse);
    expect(readMealCheck(saved, now: _clock()).share, 1);

    await tester.pumpWidget(const SizedBox());
    await _open(tester, saved);
    expect(_key('mealCheckPanel'), findsOneWidget);
  });

  testWidgets('"I ate ½", a note in the user\'s own words', (tester) async {
    final (dao, _) = await _open(tester, _ateHalf());
    await _note(tester, 'The beef was roast duck');
    expect(_rows(tester),
        [('Roast duck (~140 g)', '470'), ('Steamed rice (~360 g)', '234')]);
    await _tap(tester, 'saveMealButton');
    expect(dao.meals.single.analysis['total_calories'], 704);
  });

  testWidgets('"I ate ½", a note that says how much was eaten',
      (tester) async {
    final (dao, _) = await _open(tester, _ateHalf());
    await _note(tester, 'I only had 100 g of the rice');
    // 100 g of this rice is 130 kcal, whatever part of the meal was eaten.
    expect(_rows(tester),
        [('Braised beef (~280 g)', '280'), ('Steamed rice (~100 g)', '130')]);
    await _tap(tester, 'saveMealButton');
    expect(dao.meals.single.analysis['total_calories'], 410);
  });

  testWidgets('after a leftovers photo, each food by its own part',
      (tester) async {
    final (dao, ai) = await _open(tester, _leftovers());
    await _estimateAgain(tester, 'Roast duck (~280 g)');
    expect([
      for (final i in ai.correctedNotes.single.$1.items) (i.name, i.calories)
    ], [
      ('Braised beef (~140 g)', 280),
      ('Steamed rice (~270 g)', 351),
    ]);
    expect(_rows(tester),
        [('Roast duck (~140 g)', '470'), ('Steamed rice (~360 g)', '351')]);
    await _tap(tester, 'saveMealButton');
    expect(dao.meals.single.analysis['total_calories'], 821);
  });
}

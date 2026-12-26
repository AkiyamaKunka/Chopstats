/// "Ate ½" on a meal card: the part of the meal the user said they ate
/// (Quick check), after the numbers, which are that part's; and the part of
/// each food in its line there and in the picture of the day.
library;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart' show applyLeftover;
import 'package:calorie_tracker/core/meal_check_logic.dart';
import 'package:calorie_tracker/ui/widgets/day_report.dart';
import 'package:calorie_tracker/ui/widgets/meal_card.dart';
import 'package:calorie_tracker/ui/widgets/meal_parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'quick_check_fixtures.dart';

const _day = '2026-12-21';

final _ate = find.byKey(const Key('mealAteChip'));

/// Pork and rice with [share] of it eaten.
Map<String, dynamic> _eaten(double share) =>
    withMealCheck(checkMeal(date: _day).analysis,
        share: share, now: DateTime(2026, 12, 21, 13))!;

Future<void> _show(
  WidgetTester tester,
  Map<String, dynamic> analysis, {
  Size size = const Size(390, 844),
  Locale locale = const Locale('en'),
  double scale = 1,
}) {
  final meal = checkMeal(date: _day);
  return pumpApp(
    tester,
    Scaffold(
      body: ListView(children: [
        MealCard(
          meal: Meal(
            id: meal.id,
            date: meal.date,
            time: meal.time,
            timestamp: meal.timestamp,
            source: meal.source,
            corrected: true,
            analysis: analysis,
          ),
        ),
      ]),
    ),
    size: size,
    locale: locale,
    scale: scale,
  );
}

void main() {
  setUpAll(loadIphoneFonts);

  for (final (language, share, drawn, spoken) in [
    ('en', 0.5, 'Ate ½', 'Ate half'),
    ('en', 0.25, 'Ate ¼', 'Ate a quarter'),
    ('zh', 1 / 3, '吃了 ⅓', '吃了 三分之一'),
    ('zh', 0.5, '吃了 ½', '吃了 一半'),
  ]) {
    testWidgets('$drawn: the numbers are that part\'s, and a screen reader '
        'hears "$spoken"', (tester) async {
      await _show(tester, _eaten(share), locale: Locale(language));
      expect(find.descendant(of: _ate, matching: find.text(drawn)),
          findsOneWidget);
      // The card is one stop: all of it in one label.
      expect(find.bySemanticsLabel(RegExp(spoken)), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(drawn)), findsNothing);
      expect(find.textContaining('~${(700 * share).round()} '), findsOneWidget);
    });
  }

  testWidgets('none on a whole meal, or on one its leftovers photo cut',
      (tester) async {
    final whole = checkMeal(date: _day).analysis;
    for (final (what, analysis) in [
      ('whole', whole),
      ('all of it again', {..._eaten(0.5), 'leftover': null, ...whole}),
      (
        'leftovers photo',
        applyLeftover(whole, const {'leftover_fraction': 0.5},
                leftoverPhotoMd5: 'a' * 32, appliedAtIso: '${_day}T13:00:00')!
            .adjusted
      ),
    ]) {
      await _show(tester, analysis);
      expect(find.byType(MealNumberChips), findsOneWidget, reason: what);
      expect(_ate, findsNothing, reason: what);
    }
  });

  testWidgets('it takes a line of its own where the numbers leave no room',
      (tester) async {
    for (final language in ['en', 'zh']) {
      for (final (size, scale) in [
        (const Size(320, 900), 1.0),
        (const Size(320, 2400), 3.1),
      ]) {
        await _show(tester, _eaten(0.75),
            locale: Locale(language), size: size, scale: scale);
        expect(tester.takeException(), isNull);
        final chip = tester.getRect(_ate);
        expect(chip.left, greaterThanOrEqualTo(28));
        expect(chip.right, lessThanOrEqualTo(320 - 28));
      }
    }
  });

  /// The picture of the day with [meal] in it.
  Future<void> picture(WidgetTester tester, Meal meal, Locale locale) =>
      pumpApp(
          tester,
          SingleChildScrollView(
              child: DayReportCard(
                  date: _day, meals: [ReportMeal(meal: meal)])),
          locale: locale);

  Meal withFoods(Map<String, dynamic> analysis) {
    final meal = checkMeal(date: _day);
    return Meal(
        id: meal.id,
        date: meal.date,
        time: meal.time,
        timestamp: meal.timestamp,
        source: meal.source,
        analysis: analysis);
  }

  group('a food line says what was served and what was eaten of it', () {
    final salad = checkedItem('Side salad', 60);
    final plate = checkMeal(date: _day, items: [porkItem, salad]).analysis;
    final half =
        withMealCheck(plate, share: 0.5, now: DateTime(2026, 12, 21, 13))!;
    final left = applyLeftover(
      plate,
      {
        'leftover_fraction': 0.4,
        'same_meal': true,
        'items': [
          {'name': 'Stir-fried pork (~280 g)', 'left_fraction': 0.4},
          {'name': 'Side salad', 'left_fraction': 0},
        ],
      },
      leftoverPhotoMd5: 'abc',
      appliedAtIso: '2026-12-21T13:00:00.000Z',
    )!
        .adjusted;
    for (final (language, what, analysis, lines) in [
      ('en', 'half', half, [
        '• Stir-fried pork (~280 g, ate ½): ~235 kcal',
        '• Side salad (ate ½): ~30 kcal',
      ]),
      ('zh', 'half', half, [
        '• Stir-fried pork（~280 g，吃了 ½）：~235 千卡',
        '• Side salad（吃了 ½）：~30 千卡',
      ]),
      // A food nothing was left of says nothing.
      ('en', 'leftovers', left, [
        '• Stir-fried pork (~280 g, ate ~60%): ~282 kcal',
        '• Side salad: ~60 kcal',
      ]),
    ]) {
      testWidgets('$what in $language, on the card and in the picture',
          (tester) async {
        final locale = Locale(language);
        await _show(tester, analysis, locale: locale);
        List<String> drawn() => [
              for (final line in find
                  .textContaining('•', findRichText: true)
                  .evaluate()
                  .map((e) => e.widget)
                  .whereType<RichText>())
                line.text
                    .toPlainText(includeSemanticsLabels: false)
                    .replaceAll('\u00a0', ' ')
                    .replaceAll('\u2060', ''),
            ];
        expect(drawn(), lines);
        if (what == 'half' && language == 'en') {
          expect(
              find.bySemanticsLabel(RegExp(
                  r'pork \(~280 g, ate half\): ~235 kcal')),
              findsOneWidget);
        }
        await picture(tester, withFoods(analysis), locale);
        expect(drawn(), lines);
      });
    }
  });
}

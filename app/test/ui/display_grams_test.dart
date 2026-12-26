// The grams a screen shows for what was eaten: whole from 10 g up, at most
// one decimal under 10 g (format.dart formatGrams). They are estimates, and
// 'P: 48.1g  C: 59.2g' on a card read as if they had been measured. One
// rule on every such surface: the meal cards, Today's macro row, a day's
// page, the shared day image and My usual foods.
//
// Only what is drawn is rounded: Edit meal's fields show the stored numbers
// (they are what Save writes back).
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/format.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/screens/usual_foods_screen.dart';
import 'package:calorie_tracker/ui/widgets/calorie_ring.dart' show ArithmeticRow;
import 'package:calorie_tracker/ui/widgets/day_report.dart';
import 'package:calorie_tracker/ui/widgets/meal_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

/// Saturday 2026-11-07, 12:30 PM.
DateTime _clock() => DateTime(2026, 11, 7, 12, 30);
const _today = '2026-11-07';

/// 48.1 g protein, 59.2 g carbs and 9.4 g fat, of one food.
Meal _bowl({int id = 1, String date = _today}) =>
    foodMeal(id: id, date: date, description: 'Salmon bowl', items: [
      foodItem('Salmon bowl', 514, p: 48.1, c: 59.2, f: 9.4),
    ]);

void main() {
  group('formatGrams', () {
    test('whole from 10 g up', () {
      for (final (grams, text) in const [
        (10, '10'),
        (10.4, '10'),
        (12.5, '13'),
        (48.1, '48'),
        (59.2, '59'),
        (148.3, '148'),
        // A sum's binary noise, and a big day: no separators.
        (108.00000000000001, '108'),
        (1250.6, '1251'),
      ]) {
        expect(formatGrams(grams), text, reason: '$grams');
      }
    });

    test('at most one decimal under 10 g, and never ".0"', () {
      for (final (grams, text) in [
        (0, '0'),
        (0.04, '0'),
        (0.3, '0.3'),
        (0.1 + 0.2, '0.3'),
        (9, '9'),
        (9.0, '9'),
        (9.04, '9'),
        (9.4, '9.4'),
        (9.44, '9.4'),
        // 10.0 to one decimal, so it is a whole 10.
        (9.96, '10'),
      ]) {
        expect(formatGrams(grams), text, reason: '$grams');
      }
    });

    test('a hostile number still prints', () {
      expect(formatGrams(-5.25), '-5.3');
      expect(formatGrams(-48.1), '-48');
      expect(() => formatGrams(1e300), returnsNormally);
    });
  });

  testWidgets('a meal card: drawn and read aloud', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester,
        Scaffold(body: ListView(children: [MealCard(meal: _bowl())])));
    for (final chip in ['P: 48g', 'C: 59g', 'F: 9.4g']) {
      expect(find.text(chip), findsOneWidget, reason: chip);
    }
    expect(spokenLabels(tester).join(' | '),
        stringContainsInOrder(['Protein 48 g', 'Carbs 59 g', 'Fat 9.4 g']));
    handle.dispose();
  });

  testWidgets("Today's macro rows and its cards say the same", (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(
        tester,
        Scaffold(
            body: TodayScreen(dao: FakeDao()..seed(_bowl()), now: _clock)),
        size: const Size(390, 1600));
    for (final text in ['48 g', '59 g', '9.4 g', 'P: 48g', 'F: 9.4g']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    // Read from the rows themselves, each name with its number: the card under it says the same three.
    for (final (text, spoken) in const [
      ('48 g', 'Protein\n48 g'),
      ('59 g', 'Carbs\n59 g'),
      ('9.4 g', 'Fat\n9.4 g'),
    ]) {
      final label = tester
          .getSemantics(find.descendant(
              of: find.byType(ArithmeticRow), matching: find.text(text)))
          .label;
      expect(label, contains(spoken));
      expect(label, isNot(contains('Salmon bowl')),
          reason: "the card's words are not the row's");
    }
    handle.dispose();
  });

  testWidgets("a day's page", (tester) async {
    await pumpApp(
        tester,
        DayDetailScreen(
            dao: FakeDao()..seed(_bowl()), date: _today, now: _clock),
        size: const Size(390, 1600));
    // The day's total; the meal has its chips, as on Today.
    for (final text in ['Protein 48 g · 37%', 'Carbs 59 g · 46%', 'Fat 9.4 g · 17%']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
  });

  testWidgets('the shared day image', (tester) async {
    await pumpApp(
        tester,
        SingleChildScrollView(
            child: DayReportCard(
                date: _today, meals: [ReportMeal(meal: _bowl())])),
        size: const Size(420, 1600));
    for (final text in ['P 48g', 'C 59g', 'F 9.4g']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('~514 kcal · P 48g · C 59g · F 9.4g'), findsOneWidget);
  });

  testWidgets('My usual foods: drawn and read aloud', (tester) async {
    final handle = tester.ensureSemantics();
    final dao = FakeDao()
      ..seed(_bowl(id: 1, date: '2026-11-03'))
      ..seed(_bowl(id: 2, date: '2026-11-05'));
    await pumpApp(
        tester,
        UsualFoodsScreen(
            usual: await makeUsualFoods(dao, clock: _clock), now: _clock));
    expect(
        find.text('~514 kcal · P: 48g · C: 59g · F: 9.4g'), findsOneWidget);
    expect(spokenLabels(tester).join(' | '),
        contains('~514 kcal · Protein 48 g · Carbs 59 g · Fat 9.4 g'));
    handle.dispose();
  });

  testWidgets("Edit meal's fields keep the stored numbers", (tester) async {
    final dao = FakeDao()..seed(_bowl());
    await pumpApp(tester,
        MealEditorScreen(dao: dao, meal: dao.meals.single, now: _clock));
    for (final (key, text) in const [
      ('editorProtein', '48.1'),
      ('editorCarbs', '59.2'),
      ('editorFat', '9.4'),
    ]) {
      expect(tester.widget<TextField>(find.byKey(Key(key))).controller!.text,
          text,
          reason: key);
    }
  });
}

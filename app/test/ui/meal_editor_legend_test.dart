// Edit meal's legend under the color bar (owner 2026-12-04): percentages
// only. It said the grams too ('Protein 50 g · 45%'), which the three
// fields right above the bar already say. The bar, the '~N kcal' line and
// the line for a meal with no breakdown stay, and so do the grams in every
// other screen's legend.
//
// Nothing here pins what typing a number does to the other numbers.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

DateTime _clock() => DateTime(2026, 12, 4, 19, 5);

/// The owner's sample meal: 482 kcal, 50 g protein, 51 g carbs, 5 g fat
/// (200 + 204 + 45 kcal), with its two foods or with totals only.
Meal _bowl({bool items = true}) => Meal(
      id: 1,
      date: '2026-12-04',
      time: '10:04 AM',
      timestamp: '2026-12-04T10:04:00.000',
      source: MealSource.appPhoto,
      imageHash: 'h1',
      analysis: {
        'is_food': true,
        'meal_description': 'Chicken rice bowl with broccoli',
        'total_calories': 482,
        'total_protein_g': 50,
        'total_carbs_g': 51,
        'total_fat_g': 5,
        if (items)
          'food_items': [
            {
              'name': 'Grilled chicken (~150 g)',
              'estimated_calories': 248,
              'protein_g': 46,
              'carbs_g': 0,
              'fat_g': 5,
            },
            {
              'name': 'Steamed rice (~180 g)',
              'estimated_calories': 234,
              'protein_g': 4,
              'carbs_g': 51,
              'fat_g': 0,
            },
          ],
      },
    );

Finder _key(String k) => find.byKey(Key(k));

String _text(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

Future<void> _open(WidgetTester tester, Meal meal,
    {Locale locale = const Locale('en')}) async {
  final dao = FakeDao()..seed(meal);
  await pumpApp(
    tester,
    MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
    locale: locale,
  );
}

/// The texts of the legend under the color bar, in order.
List<String?> _legend(WidgetTester tester) => [
      for (final t in tester.widgetList<Text>(find.descendant(
          of: _key('macroLegend'), matching: find.byType(Text))))
        t.data,
    ];

void main() {
  setUpAll(loadIphoneFonts);

  for (final (locale, legend, kcal) in [
    (
      const Locale('en'),
      ['Protein 45%', 'Carbs 45%', 'Fat 10%'],
      '~482 kcal',
    ),
    (
      const Locale('zh'),
      ['蛋白质 45%', '碳水 45%', '脂肪 10%'],
      '~482 千卡',
    ),
  ]) {
    testWidgets(
        '${locale.languageCode}: percentages only; the bar and the ~kcal '
        'line stay', (tester) async {
      await _open(tester, _bowl(), locale: locale);
      // 50 g, 51 g and 5 g: 200 + 204 + 45 kcal.
      expect(_legend(tester), legend);
      expect(_key('macroBar'), findsOneWidget);
      expect(find.text(kcal), findsOneWidget);
      // The grams are in the three fields above, once.
      expect(_text(tester, 'editorProtein'), '50');
      expect(_text(tester, 'editorCarbs'), '51');
      expect(_text(tester, 'editorFat'), '5');
    });
  }

  testWidgets('the shares follow the totals as they are typed',
      (tester) async {
    await _open(tester, _bowl(items: false));
    await tester.enterText(_key('editorFat'), '25');
    await tester.pump();
    final texts = _legend(tester);
    expect(texts, hasLength(3));
    expect(texts[0], startsWith('Protein '));
    expect(texts[2], startsWith('Fat '));
    expect(texts, isNot(['Protein 45%', 'Carbs 45%', 'Fat 10%']));
    for (final t in texts) {
      expect(t, matches(RegExp(r'^\S+ \d+%$')), reason: 'no grams: "$t"');
    }
  });

  testWidgets('the shares add up to 100, here and on a day\'s page',
      (tester) async {
    // 9 g, 9 g and 4 g: 36 kcal each, a third of the meal.
    const thirds = Meal(
      id: 1,
      date: '2026-12-04',
      time: '10:04 AM',
      timestamp: '2026-12-04T10:04:00.000',
      source: MealSource.appManual,
      analysis: {
        'is_food': true,
        'meal_description': 'Trail mix',
        'total_calories': 108,
        'total_protein_g': 9,
        'total_carbs_g': 9,
        'total_fat_g': 4,
      },
    );
    await _open(tester, thirds);
    expect(_legend(tester), ['Protein 34%', 'Carbs 33%', 'Fat 33%']);

    final dao = FakeDao()..seed(thirds);
    await pumpApp(
        tester, DayDetailScreen(dao: dao, date: '2026-12-04', now: _clock),
        size: const Size(390, 2400));
    // The day's total and the meal's own bar.
    expect(find.text('Protein 9 g · 34%'), findsNWidgets(2));
    expect(find.text('Carbs 9 g · 33%'), findsNWidgets(2));
    expect(find.text('Fat 4 g · 33%'), findsNWidgets(2));
  });

  testWidgets('a meal with no breakdown still says so', (tester) async {
    await _open(
        tester,
        const Meal(
          id: 1,
          date: '2026-12-04',
          time: '10:04 AM',
          timestamp: '2026-12-04T10:04:00.000',
          source: MealSource.appManual,
          analysis: {
            'is_food': true,
            'meal_description': 'Cold brew',
            'total_calories': 15,
          },
        ));
    expect(_key('macroBarEmpty'), findsOneWidget);
    expect(find.text('No macro breakdown recorded.'), findsOneWidget);
    expect(_key('macroLegend'), findsNothing);
  });

  testWidgets("a day's page keeps the grams in its legends", (tester) async {
    final dao = FakeDao()..seed(_bowl());
    await pumpApp(
        tester, DayDetailScreen(dao: dao, date: '2026-12-04', now: _clock),
        size: const Size(390, 2400));
    // The day's total and the meal's own bar.
    expect(find.text('Protein 50 g · 45%'), findsNWidgets(2));
    expect(find.text('Fat 5 g · 10%'), findsNWidgets(2));
    expect(find.text('Protein 45%'), findsNothing);
  });
}

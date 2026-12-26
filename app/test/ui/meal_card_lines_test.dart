// What a meal card says, and where: the calories at the right edge of the
// name's line, the clock and the other numbers under it, and nothing twice
// for a meal of one food.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/widgets/meal_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';

Meal _meal(String title, List<(String, Object?)> foods, Object? total) => Meal(
      id: 1,
      date: '2026-12-25',
      time: '08:15 AM',
      timestamp: '2026-12-25T08:15:00',
      source: 'app_manual',
      analysis: {
        'is_food': true,
        'meal_description': title,
        'total_calories': total,
        'total_protein_g': 10,
        'total_carbs_g': 15,
        'total_fat_g': 10,
        'food_items': [
          for (final (name, kcal) in foods)
            {'name': name, 'estimated_calories': kcal},
        ],
      },
    );

void main() {
  setUpAll(loadIphoneFonts);

  Future<void> pump(WidgetTester tester, Meal meal,
          {String lang = 'en', double width = 390, double scale = 1}) =>
      pumpApp(tester,
          Scaffold(body: ListView(children: [MealCard(meal: meal, onTap: () {})])),
          size: Size(width, 844), locale: Locale(lang), scale: scale);

  List<String> foodLines(WidgetTester tester) => [
        for (final t in tester.widgetList<Text>(find.byType(Text)))
          if ((t.data ?? t.textSpan?.toPlainText() ?? '').startsWith('• '))
            t.data ?? t.textSpan!.toPlainText(),
      ];

  group('a meal of one food says nothing twice', () {
    testWidgets('its name is the meal\'s: no line', (tester) async {
      await pump(tester, _meal('Banana', [(' banana ', 105)], 105));
      expect(foodLines(tester), isEmpty);
      expect(find.text('~105 kcal'), findsOneWidget);
    });

    testWidgets('another name: the line without the calories',
        (tester) async {
      await pump(tester, _meal('Latte', [('Latte, whole milk', 190)], 190));
      expect(foodLines(tester), ['• Latte, whole milk']);
      expect(find.text('~190 kcal'), findsOneWidget);
    });

    testWidgets('other calories than the meal\'s: the whole line',
        (tester) async {
      await pump(tester, _meal('Banana', [('Banana', 105)], 210));
      expect(foodLines(tester), ['• Banana: ~105 kcal']);
    });

    testWidgets('several foods: every line in full', (tester) async {
      await pump(
          tester, _meal('燕麦粥', [('燕麦粥', 210), ('蓝莓', 45)], 255),
          lang: 'zh');
      expect(foodLines(tester), ['• 燕麦粥：~210 千卡', '• 蓝莓：~45 千卡']);
    });
  });

  testWidgets('the calories end the name\'s line, the clock is under it',
      (tester) async {
    await pump(
        tester,
        _meal('Braised beef noodle soup with a marinated egg and bok choy',
            [('Noodles', 330), ('Beef', 320)], 650));
    final title = tester.getRect(find.byKey(const Key('mealCardTitle')));
    final total = tester.getRect(find.byKey(const Key('mealTotal')));
    final clock = tester.getRect(find.byKey(const Key('mealCardTime')));
    final card = tester.getRect(find.byType(MealCard));
    expect(total.left, greaterThanOrEqualTo(title.right));
    expect(total.top, closeTo(title.top, 0.5));
    expect(total.right, greaterThan(card.right - 40));
    expect(clock.top, greaterThanOrEqualTo(title.bottom));
    expect(find.text('~650 kcal'), findsOneWidget, reason: 'no chip as well');
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
  });

  testWidgets('too wide for the name\'s line: the calories go to the chips',
      (tester) async {
    await pump(tester, _meal('Feast', [('Rice', 1)], 123456789),
        width: 320, scale: 1.45);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('mealTotal')), findsNothing);
    expect(find.text('~123,456,789 kcal'), findsOneWidget);
  });

  testWidgets('largest text: the name has the card\'s width, the chevron '
      'ends the clock\'s line', (tester) async {
    await pump(tester, _meal('Oatmeal with blueberries', [('Oats', 1)], 255),
        width: 375, scale: 53 / 17);
    expect(tester.takeException(), isNull);
    final title = tester.getRect(find.byKey(const Key('mealCardTitle')));
    final clock = tester.getRect(find.byKey(const Key('mealCardTime')));
    final chevron = tester.getRect(find.byIcon(Icons.chevron_right_rounded));
    expect(chevron.top, greaterThanOrEqualTo(title.bottom));
    expect(chevron.left, greaterThanOrEqualTo(clock.right));
    expect(find.text('~255 kcal'), findsOneWidget);
  });
}

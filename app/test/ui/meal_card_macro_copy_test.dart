// The macro chips of a meal card and the numbers of a My usual foods row
// in Chinese (round 3, r3l10n-4).
//
// Both glued an ASCII colon onto the Chinese label by hand ('蛋: 53g'),
// unlike every other Chinese line that prints these labels: the chat
// (nlMacroAmount, zh '{label} {grams}g'), the Share-day image and the
// usual-food offer card ('蛋白 25g'). They go through nlMacroAmount, so
// Chinese reads '蛋白 53g' and English stays exactly 'P: 53g'. The labels
// are words, as every nutrition app writes them: 蛋 alone is 'egg' and 碳
// 'carbon'. The spoken labels ('Protein 53 g') are the full names.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/ui/screens/usual_foods_screen.dart';
import 'package:calorie_tracker/ui/widgets/meal_card.dart';

import 'fakes.dart';

const _meal = Meal(
  id: 1,
  date: '2026-12-13',
  time: '12:30 PM',
  timestamp: '2026-12-13T12:30:00',
  source: 'photo',
  analysis: {
    'is_food': true,
    'meal_description': '牛肉面',
    'total_calories': 650,
    'total_protein_g': 53,
    'total_carbs_g': 80,
    'total_fat_g': 20,
    'food_items': [
      {'name': '牛肉面', 'estimated_calories': 650},
    ],
  },
);

Widget _app(Locale locale, Widget home) => MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

/// Saturday 2026-11-07, 12:30 PM.
DateTime _clock() => DateTime(2026, 11, 7, 12, 30);

void main() {
  final en = AppLocalizationsEn();
  final zh = AppLocalizationsZh();

  group('the meal card\'s macro chips', () {
    testWidgets('zh: the label, a space and the grams, as the chat prints '
        'them', (tester) async {
      await tester.pumpWidget(_app(const Locale('zh'),
          const Scaffold(body: SingleChildScrollView(child: MealCard(meal: _meal)))));
      await tester.pumpAndSettle();
      for (final chip in ['蛋白 53g', '碳水 80g', '脂肪 20g']) {
        expect(find.text(chip), findsOneWidget, reason: chip);
      }
      expect(zh.nlMacroAmount(zh.macroProteinShort, '53'), '蛋白 53g');
      final texts = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '');
      for (final s in texts) {
        expect(s, isNot(contains('蛋白:')), reason: s);
        expect(s, isNot(contains('碳水:')), reason: s);
        expect(s, isNot(contains('脂肪:')), reason: s);
      }
    });

    testWidgets('en: unchanged, P: 53g', (tester) async {
      await tester.pumpWidget(_app(const Locale('en'),
          const Scaffold(body: SingleChildScrollView(child: MealCard(meal: _meal)))));
      await tester.pumpAndSettle();
      for (final chip in ['P: 53g', 'C: 80g', 'F: 20g']) {
        expect(find.text(chip), findsOneWidget, reason: chip);
      }
      expect(en.nlMacroAmount(en.macroProteinShort, '53'), 'P: 53g');
    });
  });

  group('a My usual foods row', () {
    Future<void> pump(WidgetTester tester, Locale locale) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final dao = FakeDao();
      for (final (id, date) in [(10, '2026-11-03'), (11, '2026-11-05')]) {
        dao.seed(foodMeal(
            id: id,
            date: date,
            description: 'Greek yogurt',
            items: [foodItem('Greek yogurt', 150, p: 8.5, c: 12.34, f: 4.0)]));
      }
      final usual = await makeUsualFoods(dao, clock: _clock);
      await tester.pumpWidget(_app(locale,
          UsualFoodsScreen(key: UniqueKey(), usual: usual, now: _clock)));
      await tester.pumpAndSettle();
    }

    testWidgets('zh: no ASCII colon after the labels', (tester) async {
      await pump(tester, const Locale('zh'));
      expect(
          find.text('~150 千卡\n蛋白 8.5g · 碳水 12g · 脂肪 4g'), findsOneWidget);
    });

    testWidgets('en: unchanged', (tester) async {
      await pump(tester, const Locale('en'));
      expect(find.text('~150 kcal · P: 8.5g · C: 12g · F: 4g'), findsOneWidget);
    });
  });
}

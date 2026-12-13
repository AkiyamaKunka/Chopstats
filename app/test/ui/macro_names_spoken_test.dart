/// The one-letter macro labels are for the eye. Read aloud, 'P: 53g' named
/// nothing, and in Chinese 蛋 alone is 'egg' and 碳 'carbon' (C31). Today's
/// macro trio reads each macro's full name since #139; so do a meal card's
/// chips (Today, History), a My usual foods row, the editor's "Your usual
/// numbers" card and Today's usual chip on an offer of macros alone, and
/// the restaurant source card's numbers. What is drawn is unchanged.
library;

import 'package:calorie_tracker/core/usual_foods_logic.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/assist_view.dart';
import 'package:calorie_tracker/ui/screens/usual_foods_screen.dart';
import 'package:calorie_tracker/ui/widgets/assist_source_card.dart';
import 'package:calorie_tracker/ui/widgets/meal_card.dart';
import 'package:calorie_tracker/ui/widgets/usual_chip.dart';
import 'package:calorie_tracker/ui/widgets/usual_offer_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/assist_fixtures.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

/// Saturday 2026-11-07, 12:30 PM.
DateTime _clock() => DateTime(2026, 11, 7, 12, 30);

Future<void> _pump(WidgetTester tester, String lang, Widget home) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    locale: Locale(lang),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  ));
  await tester.pumpAndSettle();
}

/// Everything a screen reader reads, one string.
String _spoken(WidgetTester tester) => spokenLabels(tester).join(' | ');

/// An offer on the macros alone (the kcal hardly moves): its line names
/// the macros, AI's and yours.
UsualOffer _macroOffer() => UsualOffer(
      mealId: 1,
      items: [
        UsualOfferItem(
          index: 0,
          name: 'Oatmeal',
          key: 'oatmeal',
          learnedName: 'Oatmeal',
          viaAlias: false,
          ai: (kcal: 350, p: 10.5, c: 50.0, f: 14),
          mine: (kcal: 350, p: 25, c: 40.34, f: 10),
          kcalOnly: false,
          mineAt: DateTime(2026, 11, 5),
          fromMealId: 2,
          fromDate: '2026-11-05',
        ),
      ],
      beforeKcal: 350,
      afterKcal: 350,
    );

void main() {
  // [sep]: between a meal card's (or a My usual foods row's) label and
  // its grams, as nlMacroAmount draws them: 'P: 25g', '蛋 25g' (no ASCII
  // colon after a Chinese label, r3l10n-4).
  for (final (lang, protein, carbs, fat, shortP, sep) in const [
    ('en', 'Protein', 'Carbs', 'Fat', 'P', ': '),
    ('zh', '蛋白质', '碳水', '脂肪', '蛋', ' '),
  ]) {
    group(lang, () {
      testWidgets("a meal card's chips (Today, History)", (tester) async {
        final handle = tester.ensureSemantics();
        final meal = foodMeal(id: 1, date: '2026-11-07', items: [
          foodItem('Tomato egg rice', 450, p: 25, c: 40.5, f: 12),
        ]);
        await _pump(
            tester,
            lang,
            Scaffold(
                body: ListView(
                    children: [MealCard(meal: meal, onTap: () {})])));
        expect(find.text('$shortP${sep}25g'), findsOneWidget,
            reason: 'drawn as before');
        final spoken = _spoken(tester);
        expect(
            spoken,
            stringContainsInOrder(
                ['$protein 25 g', '$carbs 40.5 g', '$fat 12 g']));
        expect(spoken, isNot(contains('$shortP${sep}25g')));
        handle.dispose();
      });

      testWidgets('a My usual foods row', (tester) async {
        final handle = tester.ensureSemantics();
        final dao = FakeDao();
        for (final (id, date) in [(10, '2026-11-03'), (11, '2026-11-05')]) {
          dao.seed(foodMeal(
              id: id,
              date: date,
              description: 'Greek yogurt',
              items: [foodItem('Greek yogurt', 150, p: 8.5, c: 12.34, f: 4)]));
        }
        await _pump(
            tester,
            lang,
            UsualFoodsScreen(
                usual: await makeUsualFoods(dao, clock: _clock),
                now: _clock));
        expect(find.textContaining('$shortP${sep}8.5g'), findsOneWidget,
            reason: 'drawn as before');
        final spoken = _spoken(tester);
        expect(
            spoken,
            stringContainsInOrder(
                ['$protein 8.5 g', '$carbs 12.3 g', '$fat 4 g']));
        expect(spoken, isNot(contains('$shortP${sep}8.5g')));
        handle.dispose();
      });

      testWidgets('"Your usual numbers": the editor\'s card and Today\'s '
          'chip, on an offer of macros alone', (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(
            tester,
            lang,
            Scaffold(
                body: ListView(children: [
              UsualOfferCard(offer: _macroOffer()),
              UsualChip(offer: _macroOffer(), onUse: () {}),
            ])));
        expect(find.textContaining('$shortP 25g'), findsNWidgets(2),
            reason: 'drawn as before');
        final spoken = _spoken(tester);
        final line = [
          '$protein 10.5 g',
          '$carbs 50 g',
          '$fat 14 g',
          '$protein 25 g',
          '$carbs 40.3 g',
          '$fat 10 g',
        ];
        // The card's line, then the chip's.
        expect(spoken, stringContainsInOrder([...line, ...line]));
        expect(spoken, isNot(contains('$shortP 25g')));
        handle.dispose();
      });

      testWidgets("the restaurant source card's numbers", (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(
            tester,
            lang,
            Scaffold(
                body: ListView(children: [
              AssistSourceCard(
                view: AssistView.of(appliedBigMac()),
                onUseEstimate: () {},
                onWrongRestaurant: () {},
                onNotRestaurant: () {},
                onCorrect: () {},
              ),
            ])));
        expect(find.textContaining('$shortP 25 g'), findsOneWidget,
            reason: 'drawn as before');
        final spoken = _spoken(tester);
        expect(spoken,
            stringContainsInOrder(['$protein 25 g', '$carbs 46 g', '$fat 34 g']));
        expect(spoken, isNot(contains('$shortP 25 g')));
        handle.dispose();
      });
    });
  }
}

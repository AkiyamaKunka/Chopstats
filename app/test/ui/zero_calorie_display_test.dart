// A meal saved with a blank calories field is stored as total_calories 0 —
// blank means ZERO for a curated meal (meal_edit_logic.dart; pinned in
// meal_edit_logic_test.dart). Found 2026-10-08 in the Chinese UI: the day
// header summed that 0 and read "~0 千卡" while the meal's own row read
// "~? 千卡", because displayTotalCalories ported Python's `0 or "?"` and
// treated a recorded zero as unknown. A numeric 0 now renders as 0 on every
// card surface; a value that is genuinely absent still renders '?'.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/format.dart';
import 'package:calorie_tracker/ui/meal_edit_logic.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/widgets/meal_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

Widget _zhHost(Widget child) => MaterialApp(
  locale: const Locale('zh'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: child,
);

/// What the editor persists for "description typed, every number blank".
Map<String, dynamic> _blankCaloriesAnalysis() => (MealDraft.blank(
  DateTime(2026, 10, 8, 12, 30),
)..description = '白粥').toAnalysis();

Meal _meal(Map<String, dynamic> analysis, {bool corrected = true}) => Meal(
  id: 0,
  date: '2026-10-08',
  time: '12:30 PM',
  timestamp: '2026-10-08T12:30:00.000',
  source: 'app_manual',
  analysis: analysis,
  corrected: corrected,
);

void main() {
  group('displayTotalCalories', () {
    test('a numeric zero is a recorded value, not unknown', () {
      expect(displayTotalCalories({'total_calories': 0}), '0');
      expect(displayTotalCalories({'total_calories': 0.0}), '0');
    });

    test('a missing value still renders "?" (spec §3.5 fallback)', () {
      expect(displayTotalCalories(<String, dynamic>{}), '?');
      for (final v in [null, '', false, <dynamic>[], <String, dynamic>{}]) {
        expect(
          displayTotalCalories({'total_calories': v}),
          '?',
          reason: '$v has no calorie value to show',
        );
      }
    });

    test('numbers read like every total (thousands separator, whole '
        'kcal); strings stay raw', () {
      expect(displayTotalCalories({'total_calories': 450}), '450');
      // Rounded like the day header (formatKcal), not '450.5' (L3).
      expect(displayTotalCalories({'total_calories': 450.5}), '451');
      expect(displayTotalCalories({'total_calories': 1480}), '1,480',
          reason: "the chip read '1480' under a '2,720' header");
      expect(displayTotalCalories({'total_calories': 1480}),
          formatKcal(1480));
      expect(displayTotalCalories({'total_calories': '0'}), '0');
      expect(displayTotalCalories({'total_calories': 'NaN'}), 'NaN');
      expect(displayTotalCalories({'total_calories': 'about 500'}),
          'about 500');
      expect(displayTotalCalories({'total_calories': double.nan}), 'NaN',
          reason: 'non-finite stays raw, never a confident 0');
    });

    test('card and day total agree for an editor-saved blank-calorie meal', () {
      final a = _blankCaloriesAnalysis();
      expect(a['total_calories'], 0); // the documented editor contract
      final totals = todayTotals([_meal(a)]);
      expect(displayTotalCalories(a), formatKcal(totals.cal));
    });
  });

  // A food's calories stand right under the meal's total: on the cards, on
  // the shared day image and on the result sheet.
  group('displayItemCalories', () {
    test('a number reads as the total above it does', () {
      for (final v in [0, 0.0, 90, 187.5, 66.66666666666667, 1200, -40]) {
        expect(displayItemCalories(v),
            displayTotalCalories({'total_calories': v}),
            reason: '$v');
      }
      expect(displayItemCalories(1200), '1,200');
      expect(displayItemCalories(187.5), '188');
      expect(displayItemCalories(66.66666666666667), '67');
    });

    test('nothing to show is "?"; other text is shown as it is stored', () {
      for (final v in [null, '', false, <dynamic>[], <String, dynamic>{}]) {
        expect(displayItemCalories(v), '?', reason: '$v');
      }
      expect(displayItemCalories('about 200'), 'about 200');
    });

    test('a number no food can have is 0, as in every sum', () {
      for (final v in [double.nan, double.infinity, 1e18]) {
        expect(displayItemCalories(v), '0', reason: '$v');
      }
    });
  });

  testWidgets("a meal card's food line and its total print one number one "
      'way', (tester) async {
    await tester.pumpWidget(
      _zhHost(
        Scaffold(
          body: MealCard(
            meal: _meal({
              'is_food': true,
              'meal_description': '烤鸭',
              'total_calories': 1200.4,
              'food_items': [
                {'name': '烤鸭', 'estimated_calories': 1000.4},
                {'name': '米饭', 'estimated_calories': 200},
              ],
            }, corrected: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('~1,200 千卡'), findsOneWidget);
    expect(find.text('• 烤鸭：~1,000 千卡'), findsOneWidget);
  });

  testWidgets('zh day detail: header and the meal row both read ~0 千卡', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dao = FakeDao()..seed(_meal(_blankCaloriesAnalysis()));

    await tester.pumpWidget(
      _zhHost(
        DayDetailScreen(
          dao: dao,
          date: '2026-10-08',
          now: () => DateTime(2026, 10, 8, 20),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Drawn through a span in zh (lib/ui/unit_text.dart): what it reads.
    final total = tester.widget<Text>(find.byKey(const Key('dayTotalKcal')));
    expect(total.data ?? total.textSpan!.toPlainText(), '~0 千卡');
    expect(
      find.text('~0 千卡'),
      findsNWidgets(2),
      reason: 'the header and the meal row show the same zero',
    );
    expect(find.textContaining('~?'), findsNothing);
  });

  testWidgets('zh meal card (Today) shows ~0 千卡 for a blank-calorie meal', (
    tester,
  ) async {
    await tester.pumpWidget(
      _zhHost(
        Scaffold(
          body: MealCard(
            meal: _meal(_blankCaloriesAnalysis(), corrected: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('~0 千卡'), findsOneWidget);
    expect(find.textContaining('~?'), findsNothing);
  });

  testWidgets('a meal with NO calorie value still shows ~? on its card', (
    tester,
  ) async {
    await tester.pumpWidget(
      _zhHost(
        Scaffold(
          body: MealCard(
            meal: _meal({
              'is_food': true,
              'meal_description': '汤',
            }, corrected: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('~? 千卡'), findsOneWidget);
  });
}

// A swipe to the left on a meal, on Today and on a day's page: the question
// that Edit meal's Delete asks, then the meal is gone. Body's days do the
// same.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/meal_in_use.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

const _day = '2026-12-25';
final _now = DateTime(2026, 12, 25, 19);

class _StuckDao extends FakeDao {
  @override
  Future<void> deleteMeal(int id) async => throw StateError('locked');
}

FakeDao _seeded([FakeDao? dao]) => (dao ?? FakeDao())
  ..seed(foodMeal(id: 1, date: _day, description: 'Tomato egg rice', items: [foodItem('Rice', 400)]))
  ..seed(foodMeal(id: 2, date: _day, description: 'Banana', items: [foodItem('Banana', 105)]));

void main() {
  late MealInUseRegistry inUse;
  setUp(() => inUse = MealInUseRegistry());
  for (final (name, page) in <(String, Widget Function(FakeDao))>[
    (
      'Today',
      (dao) => Scaffold(
          body: TodayScreen(dao: dao, now: () => _now, mealInUse: inUse))
    ),
    (
      "a day's page",
      (dao) => DayDetailScreen(
          dao: dao, date: _day, now: () => _now, mealInUse: inUse)
    ),
  ]) {
    Finder card(int id) => find.byKey(ValueKey('meal$id'));

    Future<void> swipe(WidgetTester tester, int id) async {
      await tester.ensureVisible(card(id));
      await tester.pumpAndSettle();
      await tester.fling(card(id), const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();
    }

    testWidgets('$name: it asks, Cancel keeps the meal, Delete removes it',
        (tester) async {
      final dao = _seeded();
      await pumpApp(tester, page(dao));

      await swipe(tester, 1);
      expect(find.text('Delete this meal?'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Tomato egg rice')),
          findsOneWidget,
          reason: 'its card has slid away');
      expect(inUse.isInUse(1), isTrue, reason: 'nothing else writes to it');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.getRect(card(1)).left, tester.getRect(card(2)).left,
          reason: 'the card is back');
      expect(inUse.isInUse(1), isFalse);

      await swipe(tester, 1);
      await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(card(1), findsNothing);
      expect(card(2), findsOneWidget);
      expect((await dao.mealsBetween(_day, _day)).map((Meal m) => m.id), [2]);
    });

    testWidgets('$name: of two meals with one name the question says which',
        (tester) async {
      final dao = FakeDao()
        ..seed(foodMeal(id: 1, date: _day, description: 'Chicken salad', items: [foodItem('Salad', 420)]))
        ..seed(foodMeal(id: 2, date: _day, description: 'Chicken salad', items: [foodItem('Salad', 430)]));
      for (final (locale, line) in const [
        (Locale('en'), '7:40 AM · ~430 kcal'),
        (Locale('zh'), '07:40 · ~430 千卡'),
      ]) {
        await pumpApp(tester, page(dao), locale: locale);
        await swipe(tester, 2);
        expect(
            find.descendant(
                of: find.byType(AlertDialog), matching: find.text(line)),
            findsOneWidget);
        await tester.tap(find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(TextButton)));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('$name: a delete that fails is said, and the meal stays',
        (tester) async {
      await pumpApp(tester, page(_seeded(_StuckDao())));
      await swipe(tester, 1);
      await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't delete this meal. Try again."),
          findsOneWidget);
      expect(card(1), findsOneWidget);
    });

    testWidgets('$name: a swipe to the right does nothing', (tester) async {
      await pumpApp(tester, page(_seeded()));
      await tester.fling(card(1), const Offset(300, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(card(1), findsOneWidget);
    });

    testWidgets('$name: a screen reader has Delete by name', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, page(_seeded()));
      final action = CustomSemanticsAction.getIdentifier(
          const CustomSemanticsAction(label: 'Delete'));
      final node = tester.getSemantics(find.text('Tomato egg rice'));
      expect(node.getSemanticsData().customSemanticsActionIds,
          contains(action));
      expect(node.flagsCollection.isButton, isTrue,
          reason: 'on the node that says the meal and opens it');
      node.owner!.performAction(node.id, SemanticsAction.customAction, action);
      await tester.pumpAndSettle();
      expect(find.text('Delete this meal?'), findsOneWidget);
      handle.dispose();
    });
  }
}

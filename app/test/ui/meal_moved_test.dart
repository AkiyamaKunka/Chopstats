// Edit meal can give a meal another date. The list it was opened from then
// no longer has it, which looked the same as a deleted one, and a date
// picked by accident went unnoticed. The list says where the meal is, and
// View goes there: driven here through the whole app, with the real editor.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/fix_meal_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart' show pumpApp;
import 'fakes.dart';

String _ago(int days) {
  final now = DateTime.now();
  return isoDate(DateTime(now.year, now.month, now.day - days));
}

Meal _meal(int id, String date, String name) =>
    foodMeal(id: id, date: date, items: [foodItem(name, 300 + id)]);

final _snack = find.byKey(const Key('mealMovedSnack'));

Finder _navTab(String label) => find.descendant(
    of: find.byType(NavigationBar), matching: find.text(label));

/// Gives the open editor's meal [date], as its own date dialog does, and
/// saves. The dialog is typed into: a day of last month is a page away in
/// its calendar.
Future<void> _moveTo(WidgetTester tester, String date) async {
  await tester.ensureVisible(find.byKey(const Key('editorDateButton')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('editorDateButton')));
  await tester.pumpAndSettle();
  final dialog = tester.element(find.byType(DatePickerDialog));
  Navigator.of(dialog).pop(DateTime.parse(date));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('saveMealButton')));
  await tester.pump();
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(find.byType(MealEditorScreen), findsNothing);
}

void main() {
  Future<FakeDao> openApp(WidgetTester tester) async {
    final dao = FakeDao()
      ..seed(_meal(1, _ago(0), 'Oatmeal'))
      ..seed(_meal(2, _ago(0), 'Latte'))
      ..seed(_meal(3, _ago(3), 'Noodles'))
      ..seed(_meal(4, _ago(3), 'Apple'))
      ..seed(_meal(5, _ago(9), 'Curry'));
    final reveals = MealReveals();
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(CalorieTrackerApp(
        services: UiServices(
      dao: dao,
      analyzer: FakeAnalyzer(),
      executor: FakeExecutor(),
      settings: FakeSettings(),
      picker: FakePicker(),
      requestPhotoPermission: () async => true,
      mealReveals: reveals,
    )));
    await tester.pumpAndSettle();
    return dao;
  }

  Future<void> openDay(WidgetTester tester, String date) async {
    await tester.tap(_navTab('History'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('historyDay$date')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('from a past day to another: it says so, and View opens that '
      'day', (tester) async {
    final dao = await openApp(tester);
    await openDay(tester, _ago(3));
    await tester.tap(find.byKey(const ValueKey('meal3')));
    await tester.pumpAndSettle();
    await _moveTo(tester, _ago(9));
    expect(dao.meals.firstWhere((m) => m.id == 3).date, _ago(9));
    expect(find.text('Noodles'), findsNothing);
    final context = tester.element(find.byType(DayDetailScreen));
    expect(
        find.descendant(
            of: _snack,
            matching: find.text(
                'Moved to ${dayTitle(context, _ago(9), DateTime.now())}.',
                findRichText: true)),
        findsOneWidget);

    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(tester.widget<DayDetailScreen>(find.byType(DayDetailScreen)).date,
        _ago(9));
    expect(find.byKey(const ValueKey('meal3')), findsOneWidget);
  });

  testWidgets('from Today to yesterday, and from a past day to today',
      (tester) async {
    await openApp(tester);
    await tester.tap(find.byKey(const ValueKey('meal1')));
    await tester.pumpAndSettle();
    await _moveTo(tester, _ago(1));
    expect(_snack, findsOneWidget);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(tester.widget<DayDetailScreen>(find.byType(DayDetailScreen)).date,
        _ago(1));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.byKey(const ValueKey('meal1')));
    await tester.pumpAndSettle();
    await _moveTo(tester, _ago(0));
    expect(
        find.descendant(
            of: _snack,
            matching: find.text('Moved to Today.', findRichText: true)),
        findsOneWidget);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.byType(DayDetailScreen), findsNothing);
    expect(find.byKey(const ValueKey('meal1')), findsOneWidget);
  });

  testWidgets('from Fix or delete a meal, whose list it can leave: it says '
      'so, and View closes the page', (tester) async {
    await openApp(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addFixMeal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fixMeal-1')));
    await tester.pumpAndSettle();
    await _moveTo(tester, _ago(9));
    expect(find.byType(FixMealScreen), findsOneWidget);
    expect(_snack, findsOneWidget);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.byType(FixMealScreen), findsNothing);
    expect(tester.widget<DayDetailScreen>(find.byType(DayDetailScreen)).date,
        _ago(9));
  });

  testWidgets('nothing is said when the day stays, or the meal is deleted',
      (tester) async {
    final dao = await openApp(tester);
    await openDay(tester, _ago(3));
    await tester.tap(find.byKey(const ValueKey('meal3')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('editorCalories')), '555');
    await _moveTo(tester, _ago(3));
    expect(_snack, findsNothing);

    await tester.tap(find.byKey(const ValueKey('meal3')));
    await tester.pumpAndSettle();
    await dao.deleteMeal(3);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop(true);
    await tester.pumpAndSettle();
    expect(_snack, findsNothing);
  });

  testWidgets('zh; without a way there, no button', (tester) async {
    final now = DateTime(2026, 12, 21, 15);
    final dao = FakeDao()
      ..seed(_meal(1, '2026-12-19', '面条'))
      ..seed(_meal(2, '2026-12-19', '苹果'));
    await pumpApp(tester,
        DayDetailScreen(dao: dao, date: '2026-12-19', now: () => now),
        size: const Size(390, 1600), locale: const Locale('zh'));
    await tester.tap(find.byKey(const ValueKey('meal1')));
    await tester.pumpAndSettle();
    await _moveTo(tester, '2026-12-15');
    expect(tester.widget<SnackBar>(_snack).action, isNull);
    final said = tester.widget<SnackBar>(_snack).content as Text;
    expect(said.semanticsLabel ?? said.data ?? said.textSpan!.toPlainText(),
        '已移到12月15日周二。');
  });
}

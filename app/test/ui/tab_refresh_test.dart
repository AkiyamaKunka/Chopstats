// Stale-list regression (real report 2026-07-26): a meal SAVED while the app
// is open — by the watcher, the launch/resume catch-up, or the coverage
// screen — must appear without the user discovering pull-to-refresh. The
// screens live in an IndexedStack and are built once, so both the
// tab-selection reload and the save signal are load-bearing.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/history_screen.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

Meal mealAt(int id, String time, String desc, num kcal) => Meal(
      id: id,
      date: DateTime.now().toIso8601String().substring(0, 10),
      time: time,
      timestamp: DateTime.now().toIso8601String(),
      source: 'app_watch',
      imageHash: 'h$id',
      analysis: {
        'is_food': true,
        'meal_description': desc,
        'total_calories': kcal,
      },
    );

UiServices services(FakeDao dao) => UiServices(
      dao: dao,
      analyzer: FakeAnalyzer(),
      executor: FakeExecutor(),
      settings: FakeSettings(),
      picker: FakePicker(),
      requestPhotoPermission: () async => true,
    );

/// Notes the first day of each of History's reads ('' for All).
class _ReadsDao extends FakeDao {
  final List<String> reads = [];

  @override
  Future<List<DayIntake>> dayIntakes({String? from, String? to}) {
    reads.add(from ?? '');
    return super.dayIntakes(from: from, to: to);
  }
}

void main() {
  testWidgets('a meal saved while Today is open: History on All reads its '
      'years of meals at the tap on its tab, not at each save', (tester) async {
    final dao = _ReadsDao()..seed(mealAt(1, '05:14 PM', 'Soymilk', 135));
    await tester.pumpWidget(CalorieTrackerApp(services: services(dao)));
    await tester.pumpAndSettle();
    Finder navTab(String label) => find.descendant(
        of: find.byType(NavigationBar), matching: find.text(label));

    // On its 30 days it follows each save, as before.
    dao.reads.clear();
    signalMealsChanged();
    await tester.pumpAndSettle();
    expect(dao.reads, hasLength(1));

    await tester.tap(navTab('History'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(dao.reads.last, '');
    dao.reads.clear();
    signalMealsChanged();
    await tester.pumpAndSettle();
    expect(dao.reads, [''], reason: 'on screen, it follows each save');

    await tester.tap(navTab('Today'));
    await tester.pumpAndSettle();
    dao.reads.clear();
    for (var i = 2; i <= 4; i++) {
      dao.seed(mealAt(i, '07:4$i AM', 'Iced latte $i', 1000));
      signalMealsChanged();
      await tester.pumpAndSettle();
    }
    expect(dao.reads, isEmpty);
    expect(find.textContaining('Iced latte'), findsNWidgets(3));

    await tester.tap(navTab('History'));
    await tester.pumpAndSettle();
    expect(dao.reads, ['']);
    expect(find.textContaining('3,135'), findsWidgets);
  });

  testWidgets('a meal saved while Today is open appears on the save signal',
      (tester) async {
    final dao = FakeDao()..seed(mealAt(1, '05:14 PM', 'Soymilk', 135));
    await tester.pumpWidget(
        CalorieTrackerApp(services: services(dao)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Soymilk'), findsOneWidget);
    expect(find.textContaining('latte'), findsNothing);

    // The pipeline saves the 07:40 latte (catch-up) behind the visible UI.
    dao.seed(mealAt(2, '07:40 AM', 'Iced protein latte', 210));
    signalMealsChanged();
    await tester.pumpAndSettle();

    expect(find.textContaining('latte'), findsOneWidget,
        reason: 'the list must not keep showing pre-save data');
    // totals recomputed — the redesigned hero shows the number in the ring
    // center AND the headline, so "at least one" is the durable assertion.
    expect(find.textContaining('345'), findsWidgets);
  });

  testWidgets('a tap on the tab that is on goes back to its top; another tab '
      'keeps its place', (tester) async {
    final dao = FakeDao();
    for (var i = 1; i <= 30; i++) {
      dao.seed(mealAt(i, '05:14 PM', 'Meal $i', 100));
    }
    for (final animationsOff in const [false, true]) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: animationsOff);
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await tester.pumpWidget(
          CalorieTrackerApp(key: UniqueKey(), services: services(dao)));
      await tester.pumpAndSettle();
      Finder navTab(String label) => find.descendant(
          of: find.byType(NavigationBar), matching: find.text(label));
      double at() => tester
          .state<ScrollableState>(find
              .descendant(
                  of: find.byType(TodayScreen, skipOffstage: false),
                  matching: find.byType(Scrollable, skipOffstage: false))
              .first)
          .position
          .pixels;
      await tester.drag(find.byType(TodayScreen), const Offset(0, -900));
      await tester.pumpAndSettle();
      final left = at();
      expect(left, greaterThan(500));

      await tester.tap(navTab('History'));
      await tester.pumpAndSettle();
      await tester.tap(navTab('Today'));
      await tester.pumpAndSettle();
      expect(at(), left, reason: 'coming back is not a second tap');

      await tester.tap(navTab('Today'));
      await tester.pumpAndSettle();
      expect(at(), 0, reason: 'animations off: $animationsOff');
    }
  });

  testWidgets('History and Settings go back to their top the same way',
      (tester) async {
    final dao = FakeDao();
    final now = DateTime.now();
    for (var i = 0; i < 30; i++) {
      final day = DateTime(now.year, now.month, now.day - i);
      dao.seed(foodMeal(
          id: i + 1,
          date: isoDate(day),
          items: [foodItem('Meal $i', 100)]));
    }
    await tester.pumpWidget(CalorieTrackerApp(services: services(dao)));
    await tester.pumpAndSettle();
    for (final (label, screen) in const [
      ('History', HistoryScreen),
      ('Settings', SettingsScreen),
    ]) {
      final tab = find.descendant(
          of: find.byType(NavigationBar), matching: find.text(label));
      double at() => tester
          .state<ScrollableState>(find
              .descendant(
                  of: find.byType(screen), matching: find.byType(Scrollable))
              .first)
          .position
          .pixels;
      await tester.tap(tab);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(screen), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(at(), greaterThan(200), reason: label);
      await tester.tap(tab);
      await tester.pumpAndSettle();
      expect(at(), 0, reason: label);
    }
  });

  testWidgets('re-selecting the Today tab re-queries', (tester) async {
    final dao = FakeDao()..seed(mealAt(1, '05:14 PM', 'Soymilk', 135));
    await tester.pumpWidget(CalorieTrackerApp(services: services(dao)));
    await tester.pumpAndSettle();

    // A save that did NOT signal (e.g. the WorkManager isolate wrote it while
    // this process was frozen) plus a tab round-trip.
    dao.seed(mealAt(2, '07:40 AM', 'Iced protein latte', 210));
    // Scope to the nav bar: 'Today' is also the app-bar title.
    Finder navTab(String label) => find.descendant(
        of: find.byType(NavigationBar), matching: find.text(label));
    await tester.tap(navTab('History'));
    await tester.pumpAndSettle();
    await tester.tap(navTab('Today'));
    await tester.pumpAndSettle();

    expect(find.textContaining('latte'), findsOneWidget);
  });
}

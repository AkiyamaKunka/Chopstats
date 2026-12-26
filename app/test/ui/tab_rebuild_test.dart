// Run 7 (P4): a tab tap rebuilt all four IndexedStack screens, visible or
// not — the hidden Body screen re-derived its whole history on every tap.
// Only the selected tab rebuilds now, and it still rebuilds IN the tap
// frame: a units change made in Settings must be on Body's first frame,
// not after its (async) reload lands. A hidden tab's animations stand
// still too: nobody sees them, and each frame costs battery.
import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/photo/scan_status.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/history_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// Body's weights arrive a little later, as sqflite's do on a device.
class _SlowBodyDao extends FakeDao {
  @override
  Future<List<WeightEntry>> listBodyWeights(
      String startDate, String endDate) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return super.listBodyWeights(startDate, endDate);
  }
}

/// Notes what is read, in order, and keeps Today waiting for its meals.
class _WaitingDao extends FakeDao {
  final List<String> reads = [];
  final Completer<void> today = Completer();

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) async {
    reads.add('meals');
    if (!today.isCompleted) await today.future;
    return super.mealsBetween(startDate, endDate);
  }

  @override
  Future<List<DayIntake>> dayIntakes({String? from, String? to}) async {
    reads.add('history');
    return const [];
  }

  @override
  Future<List<WeightEntry>> listBodyWeights(
      String startDate, String endDate) async {
    reads.add('weights');
    return super.listBodyWeights(startDate, endDate);
  }
}

final _phones = TargetPlatformVariant(
    const {TargetPlatform.android, TargetPlatform.iOS});

Finder _navTab(String label) => find.descendant(
    of: find.byType(NavigationBar), matching: find.text(label));

T _tab<T extends Widget>(WidgetTester tester) =>
    tester.widget<T>(find.byType(T, skipOffstage: false));

void main() {
  testWidgets('Edit meal closed: Today and History each read their meals '
      'again once', (tester) async {
    final dao = _WaitingDao()
      ..today.complete()
      ..seed(foodMeal(
          id: 1,
          date: isoDate(DateTime.now()),
          items: [foodItem('Porridge', 300)]));
    await tester.pumpWidget(CalorieTrackerApp(
        services: makeServices(dao: dao, settings: FakeSettings(apiKey: 'k'))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Porridge').first);
    await tester.pumpAndSettle();
    expect(find.byType(MealEditorScreen), findsOneWidget);
    dao.reads.clear();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(MealEditorScreen), findsNothing);
    // Today's own day, and the seven before it for the typical day.
    expect(dao.reads.where((r) => r == 'meals'), hasLength(2));
    expect(dao.reads.where((r) => r == 'history'), hasLength(1));
  });

  group('the app\'s start', () {
    Finder there(Type tab) => find.byType(tab, skipOffstage: false);

    testWidgets('draws the tab on screen alone, and reads Today\'s meals '
        'before anything the other tabs show', (tester) async {
      final dao = _WaitingDao();
      await tester.pumpWidget(CalorieTrackerApp(
          services:
              makeServices(dao: dao, settings: FakeSettings(apiKey: 'k'))));
      await tester.pump();
      expect(there(TodayScreen), findsOneWidget);
      for (final tab in [HistoryScreen, BodyScreen, SettingsScreen]) {
        expect(there(tab), findsNothing);
      }
      expect(dao.reads, ['meals']);

      dao.today.complete();
      await tester.pump();
      expect(find.byKey(const Key('todayEmpty')), findsOneWidget);
      expect(there(HistoryScreen), findsNothing,
          reason: 'they do not hold up the frame that shows the meals');
      await tester.pumpAndSettle();
      for (final tab in [HistoryScreen, BodyScreen, SettingsScreen]) {
        expect(there(tab), findsOneWidget);
      }
      expect(dao.reads, ['meals', 'meals', 'history', 'weights']);
    });

    testWidgets('a tab opened before Today has its meals is there at once, '
        'and stays as it was', (tester) async {
      final dao = _WaitingDao();
      await tester.pumpWidget(CalorieTrackerApp(
          services:
              makeServices(dao: dao, settings: FakeSettings(apiKey: 'k'))));
      await tester.tap(_navTab('Body'));
      await tester.pump();
      expect(find.byType(BodyScreen), findsOneWidget);
      expect(there(HistoryScreen), findsNothing);
      final body = tester.state(find.byType(BodyScreen));

      dao.today.complete();
      await tester.pumpAndSettle();
      expect(there(HistoryScreen), findsOneWidget);
      expect(tester.state(find.byType(BodyScreen)), same(body));
    });

    testWidgets('a card tapped to start the app opens its day, though '
        'History is not there yet', (tester) async {
      final dao = _WaitingDao();
      final reveals = MealReveals()..request(const MealReveal.day('2026-11-05'));
      await tester.pumpWidget(CalorieTrackerApp(
          services: makeServices(
              dao: dao,
              settings: FakeSettings(apiKey: 'k'),
              mealReveals: reveals)));
      await tester.pump();
      dao.today.complete();
      await tester.pumpAndSettle();
      expect(
          tester.widget<DayDetailScreen>(find.byType(DayDetailScreen)).date,
          '2026-11-05');
    });

    testWidgets('a meal\'s card tapped to start the app shows the meal, though '
        'the app starts on Settings and Today is not there yet',
        (tester) async {
      final dao = FakeDao();
      for (var i = 1; i <= 11; i++) {
        dao.seed(foodMeal(
            id: i,
            date: isoDate(DateTime.now()),
            time: '${'$i'.padLeft(2, '0')}:00 AM',
            items: [foodItem('Meal $i', 300)]));
      }
      final reveals = MealReveals()..request(const MealReveal(11));
      await tester.pumpWidget(CalorieTrackerApp(
          services: makeServices(
              dao: dao,
              settings: FakeSettings(apiKey: ''),
              mealReveals: reveals)));
      await tester.pumpAndSettle();
      expect(find.byType(TodayScreen), findsOneWidget);
      expect(find.text('Meal 11').hitTestable(), findsOneWidget);
    });
  });

  testWidgets('a tab tap rebuilds only the tab it selects', (tester) async {
    await tester.pumpWidget(
        CalorieTrackerApp(services: makeServices(settings: FakeSettings())));
    await tester.pumpAndSettle();
    final today = _tab<TodayScreen>(tester);
    final history = _tab<HistoryScreen>(tester);
    final body = _tab<BodyScreen>(tester);
    final settings = _tab<SettingsScreen>(tester);

    await tester.tap(_navTab('History'));
    await tester.pump();
    expect(identical(_tab<HistoryScreen>(tester), history), isFalse,
        reason: 'the selected tab rebuilds in the tap frame');
    expect(identical(_tab<TodayScreen>(tester), today), isTrue);
    expect(identical(_tab<BodyScreen>(tester), body), isTrue);
    expect(identical(_tab<SettingsScreen>(tester), settings), isTrue);
    await tester.pumpAndSettle();

    final historyNow = _tab<HistoryScreen>(tester);
    await tester.tap(_navTab('Body'));
    await tester.pump();
    expect(identical(_tab<BodyScreen>(tester), body), isFalse);
    expect(identical(_tab<HistoryScreen>(tester), historyNow), isTrue);
    expect(identical(_tab<TodayScreen>(tester), today), isTrue);
    expect(identical(_tab<SettingsScreen>(tester), settings), isTrue);
    await tester.pumpAndSettle();

    await tester.tap(_navTab('Today'));
    await tester.pump();
    expect(identical(_tab<TodayScreen>(tester), today), isFalse);
    expect(find.byKey(const Key('addMealFab')), findsOneWidget);
    await tester.pumpAndSettle();
  });

  group('while a photo is being checked', () {
    final spinner =
        find.byKey(const Key('photoScanSpinner'), skipOffstage: false);

    /// Of the next 30 screen refreshes, how many the app wants a frame for.
    Future<int> framesWanted(WidgetTester tester) async {
      var wanted = 0;
      for (var i = 0; i < 30; i++) {
        if (tester.binding.hasScheduledFrame) wanted++;
        await tester.pump(const Duration(milliseconds: 16));
      }
      return wanted;
    }

    /// A tap on a tab, and time for everything it set moving to come to
    /// rest. The spinner on Today never does.
    Future<void> open(WidgetTester tester, String tab) async {
      await tester.tap(_navTab(tab));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    /// The app on Today, with the first of two photos sent.
    Future<(PhotoScanStatus, PhotoScan)> checking(WidgetTester tester) async {
      final status = PhotoScanStatus();
      await tester.pumpWidget(CalorieTrackerApp(
          services: makeServices(
              settings: FakeSettings(), photoScanStatus: status)));
      await tester.pumpAndSettle();
      final scan = status.begin(expected: ['a', 'b']);
      status.checking('a');
      return (status, scan);
    }

    testWidgets('its spinner turns on Today, and draws nothing behind another '
        'tab', (tester) async {
      await checking(tester);
      await open(tester, 'Today');
      expect(spinner, findsOneWidget);
      expect(await framesWanted(tester), 30);
      for (final tab in ['History', 'Body', 'Settings']) {
        await open(tester, tab);
        expect(spinner, findsOneWidget, reason: 'the photo is not done yet');
        expect(await framesWanted(tester), 0, reason: tab);
      }
      await open(tester, 'Today');
      expect(await framesWanted(tester), 30, reason: 'it turns again');
    }, variant: _phones);

    testWidgets('a check that ends behind another tab leaves no spinner on '
        'Today', (tester) async {
      final (status, scan) = await checking(tester);
      await open(tester, 'History');
      status
        ..finished('a', ScanVerdict.checked)
        ..finished('b', ScanVerdict.checked);
      scan.end();
      // Past the moment the row says what the check came to.
      await tester.pump(const Duration(seconds: 30));
      await open(tester, 'Today');
      expect(spinner, findsNothing);
      expect(await framesWanted(tester), 0);
      expect(tester.takeException(), isNull);
    }, variant: _phones);
  });

  testWidgets('a units change made in Settings is on Body\'s first frame',
      (tester) async {
    final dao = _SlowBodyDao();
    final date = DateTime.now().toIso8601String().substring(0, 10);
    dao.weightsByDate[date] = WeightEntry(date, 81.6, source: 'manual');
    final settings = FakeSettings();
    await tester.pumpWidget(CalorieTrackerApp(
        services: makeServices(dao: dao, settings: settings)));
    await tester.pumpAndSettle();
    String headline() => tester
        .widget<Text>(find.byKey(const Key('bodyWeightHeadline')))
        .data!;

    await tester.tap(_navTab('Body'));
    await tester.pumpAndSettle();
    expect(headline(), '81.6');

    await tester.tap(_navTab('Settings'));
    await tester.pumpAndSettle();
    await settings.update(units: 'imperial');
    await tester.pump();

    await tester.tap(_navTab('Body'));
    await tester.pump(); // the tap frame: the reload still waits on the DAO
    expect(headline(), '179.9', reason: 'no stale kg frame before the reload');
    await tester.pumpAndSettle();
    expect(headline(), '179.9');
  });
}

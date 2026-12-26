// An activity logged in Fix a meal ("burned 450 calories on my 5 km run") is
// seen on Today and on its day's page, and can be taken back there.
import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

const _day = '2026-12-25';
final _now = DateTime(2026, 12, 25, 19);

class _StuckDao extends FakeDao {
  @override
  Future<void> deleteActivity(int id) async => throw StateError('locked');
}

/// Answers as the real one does to "burned 450 calories on my 5 km run".
class _LogsActivity extends FakeExecutor {
  _LogsActivity(this.dao);
  final FakeDao dao;

  @override
  Future<List<NlReply>> handleText(String userText) async {
    await dao.saveActivity(isoDate(DateTime.now()),
        activeCalories: 450, distanceKm: 5);
    return const [NlReply('Logged activity: 450 kcal · 5 km.', applied: true)];
  }
}

class _UnreadDao extends FakeDao {
  @override
  Future<List<LoggedActivity>> activitiesOn(String date) async =>
      throw StateError('locked');
}

Future<T> _seeded<T extends FakeDao>(T dao) async {
  dao.seed(foodMeal(
      id: 1,
      date: _day,
      description: 'Tomato egg rice',
      items: [foodItem('Rice', 400)]));
  await dao.saveActivity(_day,
      activeCalories: 1450, steps: 8000, distanceKm: 5.25);
  await dao.saveActivity(_day, distanceKm: 3);
  await dao.saveActivity('2026-12-24', activeCalories: 99);
  return dao;
}

void main() {
  List<String> rows(WidgetTester tester) => [
        for (final text
            in tester.widgetList<Text>(find.byKey(const Key('activityNumbers'))))
          text.data ?? text.textSpan!.toPlainText(),
      ];

  for (final (name, page) in <(String, Widget Function(FakeDao))>[
    ('Today', (dao) => Scaffold(body: TodayScreen(dao: dao, now: () => _now))),
    (
      "a day's page",
      (dao) => DayDetailScreen(dao: dao, date: _day, now: () => _now)
    ),
  ]) {
    testWidgets('$name: a row each; it asks, Cancel keeps it, Delete takes it '
        'away', (tester) async {
      final dao = await _seeded(FakeDao());
      await pumpApp(tester, page(dao));
      expect(rows(tester), ['1,450 kcal · 8,000 steps · 5.25 km', '3 km']);

      await tester.tap(find.byKey(const Key('activityDelete0')));
      await tester.pumpAndSettle();
      expect(find.text('Delete this activity?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(rows(tester), hasLength(2));

      await tester.tap(find.byKey(const Key('activityDelete0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDeleteActivity')));
      await tester.pumpAndSettle();
      expect(rows(tester), ['3 km']);
      expect(find.text('Tomato egg rice'), findsOneWidget);
    });

    testWidgets('$name: a delete that fails says so and keeps the row',
        (tester) async {
      await pumpApp(tester, page(await _seeded(_StuckDao())));
      await tester.tap(find.byKey(const Key('activityDelete0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDeleteActivity')));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't delete. Try again."), findsOneWidget);
      expect(rows(tester), hasLength(2));
    });

    testWidgets('$name: a log that cannot say them still shows the meals',
        (tester) async {
      await pumpApp(tester, page(await _seeded(_UnreadDao())));
      expect(find.text('Tomato egg rice'), findsOneWidget);
      expect(rows(tester), isEmpty);
    });
  }

  // As the Body tab shows pounds: in the English UI only.
  testWidgets('its distance is in miles for a user whose units are imperial',
      (tester) async {
    for (final (locale, shown) in const [
      (Locale('en'), '3 mi'),
      (Locale('zh'), '4.83公里'),
    ]) {
      for (final page in <Widget Function(FakeDao, FakeSettings)>[
        (dao, settings) => Scaffold(
            body: TodayScreen(dao: dao, settings: settings, now: () => _now)),
        (dao, settings) => DayDetailScreen(
            dao: dao, date: _day, settings: settings, now: () => _now),
      ]) {
        final dao = FakeDao();
        dao.seed(foodMeal(
            id: 1,
            date: _day,
            description: 'Tomato egg rice',
            items: [foodItem('Rice', 400)]));
        await dao.saveActivity(_day, distanceKm: 4.83); // "ran 3 miles"
        await pumpApp(
            tester, page(dao, FakeSettings(apiKey: 'k')..units = 'imperial'),
            locale: locale);
        expect(rows(tester).single.replaceAll(RegExp(r'\u00a0|\u2060'), ' '),
            anyOf(shown, shown.replaceAll('公里', ' 公里')));
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('it is there on a day without a meal, in Chinese, and at the '
      'largest text on a small phone', (tester) async {
    for (final size in const [Size(390, 844), Size(320, 568)]) {
      final dao = FakeDao();
      await dao.saveActivity(_day, activeCalories: 450, distanceKm: 5);
      await pumpApp(tester,
          Scaffold(body: TodayScreen(dao: dao, now: () => _now)),
          size: size,
          locale: const Locale('zh'),
          scale: size.width < 390 ? 53 / 17 : 1);
      expect(tester.takeException(), isNull);
      expect(find.text('你记录的运动'), findsOneWidget);
      // Its spaces are no-break ones as drawn.
      expect(rows(tester).single.replaceAll(RegExp(r'\s|\u2060'), ''),
          '450千卡·5公里');
    }
  });

  testWidgets('a screen reader hears the row as one, and its Delete',
      (tester) async {
    final handle = tester.ensureSemantics();
    final dao = await _seeded(FakeDao());
    await pumpApp(tester, Scaffold(body: TodayScreen(dao: dao, now: () => _now)));
    final spoken = spokenLabels(tester);
    final at = spoken.indexWhere((s) => s.startsWith('Activity you logged'));
    expect(spoken[at],
        'Activity you logged | 1,450 kcal · 8,000 steps · 5.25 km');
    expect(
        tester
            .getSemantics(find.byKey(const Key('activityDelete0')))
            .getSemanticsData()
            .tooltip,
        'Delete');
    handle.dispose();
  });

  testWidgets('typed in Fix a meal, it is on Today on the way back',
      (tester) async {
    final dao = FakeDao();
    await pumpApp(
        tester,
        HomeShell(
          services: UiServices(
            dao: dao,
            analyzer: FakeAnalyzer(),
            executor: _LogsActivity(dao),
            settings: FakeSettings(apiKey: 'k'),
            picker: FakePicker(),
            requestPhotoPermission: () async => true,
          ),
        ));
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    final fix = find.byKey(const Key('addFixMeal'));
    await tester.ensureVisible(fix);
    await tester.tap(fix);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('fixMealField')), 'burned 450 on my 5 km run');
    await tester.pump();
    await tester.tap(find.byKey(const Key('fixMealSend')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(rows(tester), ['450 kcal · 5 km']);
  });
}

/// Today's small title, the one a scroll leaves in the bar, says what was
/// eaten today beside the page's name: the ring that says it is off the
/// screen by then. The large title is the page's name alone.
library;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

String get _today => isoDate(DateTime.now());

/// A log that cannot be read while [broken].
class _Dao extends FakeDao {
  bool broken = false;

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) async {
    if (broken) throw StateError('database is locked');
    return super.mealsBetween(startDate, endDate);
  }
}

/// A meal of today that the ring counts as [kcal].
void _eat(FakeDao dao, int id, num kcal) => dao.seed(foodMeal(
    id: id,
    date: _today,
    time: '12:00 AM',
    description: 'Meal $id',
    items: [
      for (var i = 0; i < 3; i++) foodItem('Food $id.$i', kcal / 3),
    ]));

/// The title in the bar's toolbar, seen or not (Flutter keeps it there at
/// opacity 0 until the bar has collapsed).
String _small(WidgetTester tester) => tester
    .widget<Text>(find.descendant(
        of: find.byType(NavigationToolbar), matching: find.byType(Text)))
    .data!;

/// The opacity the small title is on its way to: 0 or 1.
double _smallShown(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(find
        .ancestor(
            of: find.descendant(
                of: find.byType(NavigationToolbar),
                matching: find.byType(Text)),
            matching: find.byType(AnimatedOpacity))
        .first)
    .opacity;

void main() {
  testWidgets('after going to a new meal under four others, what was eaten '
      'today is on the screen', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.reset);
    final dao = FakeDao();
    for (var id = 1; id <= 4; id++) {
      _eat(dao, id, 600);
    }
    final reveals = MealReveals();
    await tester.pumpWidget(CalorieTrackerApp(
        services: makeServices(dao: dao, mealReveals: reveals)));
    await tester.pumpAndSettle();
    final ring = find.byKey(const Key('todayHero'));
    expect(tester.getRect(ring).top, greaterThan(47), reason: 'the ring shows');
    expect(_smallShown(tester), 0);

    _eat(dao, 5, 146);
    signalMealsChanged();
    reveals.request(const MealReveal(5));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meal5')).hitTestable(), findsOneWidget);
    expect(ring.hitTestable(), findsNothing, reason: 'the ring is off screen');
    expect(_small(tester), 'Today · 2,546 kcal');
    expect(_smallShown(tester), 1);
  });

  for (final (locale, name, total) in [
    (const Locale('en'), 'Today', 'Today · 1,250 kcal'),
    (const Locale('zh'), '今天', '今天 · 1,250 千卡'),
  ]) {
    testWidgets('$locale: the total is the ring\'s own, follows each meal, '
        'and is not there on a day without food', (tester) async {
      final dao = FakeDao();
      final key = GlobalKey<TodayScreenState>();
      await pumpApp(tester, Scaffold(body: TodayScreen(key: key, dao: dao)),
          locale: locale);
      Finder large() => find.descendant(
          of: find.byType(AppBar),
          matching: find.byWidgetPredicate((w) => w is Text && w.data == name));
      Future<void> reload() async {
        await key.currentState!.reload();
        await tester.pumpAndSettle();
      }

      expect(_small(tester), name, reason: 'nothing eaten yet');

      // A photo with no food in it is kept, and is not a meal.
      dao.seed(Meal(
        id: 9,
        date: _today,
        time: '12:00 AM',
        timestamp: '${_today}T00:00:00.000',
        source: MealSource.appPhoto,
        imageHash: 'h9',
        analysis: const {'is_food': false},
      ));
      await reload();
      expect(_small(tester), name);

      _eat(dao, 1, 1249.6);
      await reload();
      expect(_small(tester), total);
      expect(large(), findsOneWidget, reason: 'the large one is the name');
      expect(
          find.descendant(
              of: find.byKey(const Key('todayHero')),
              matching: find.text('1,250')),
          findsWidgets,
          reason: 'as in the ring');

      _eat(dao, 2, 300);
      await reload();
      expect(_small(tester), total.replaceFirst('1,250', '1,550'));

      dao.meals.clear();
      await reload();
      expect(_small(tester), name);
    });
  }

  testWidgets('a day that cannot be read: the name alone', (tester) async {
    final dao = _Dao();
    _eat(dao, 1, 300);
    final key = GlobalKey<TodayScreenState>();
    await pumpApp(tester, Scaffold(body: TodayScreen(key: key, dao: dao)));
    expect(_small(tester), 'Today · 300 kcal');

    dao.broken = true;
    await key.currentState!.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('todayLoadError')), findsOneWidget);
    expect(_small(tester), 'Today');
  });
}

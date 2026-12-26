/// Once a meal is logged with the + Log button, the app stands on that
/// meal: its card on screen, ringed, and said to a screen reader, as after
/// a photo. Whichever way it was logged (typed in, a usual food, a photo
/// logged by hand, leftovers taken off a meal), and although the automatic
/// scan logs photos of its own meanwhile.
///
/// A described meal is logged later, while the user does something else:
/// the row it had on Today goes to it (described_meals_rows_test).
library;

import 'dart:typed_data';

import 'package:calorie_tracker/core/coerce.dart' show formatClock;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/usual_foods_screen.dart';
import 'package:calorie_tracker/ui/widgets/reveal_highlight.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

String _daysAgo(int n) {
  final now = DateTime.now();
  return isoDate(DateTime(now.year, now.month, now.day - n));
}

String get _today => _daysAgo(0);

/// The DAO, with a read of one meal that can take a while.
class _Dao extends FakeDao {
  Duration readTakes = Duration.zero;

  @override
  Future<MealSnapshot?> mealSnapshot(int mealId) async {
    if (readTakes > Duration.zero) await Future<void>.delayed(readTakes);
    return super.mealSnapshot(mealId);
  }
}

/// Every meal the app shell was asked for.
class _Reveals extends MealReveals {
  final List<MealReveal> asked = [];

  @override
  void request(MealReveal reveal) {
    asked.add(reveal);
    super.request(reveal);
  }
}

/// The app on an iPhone's screen, on a day with four meals (1 to 4: more
/// than one screen of cards) and two foods eaten on earlier days, which My
/// usual foods lists.
class _World {
  final dao = _Dao()..nextId = 100;
  final reveals = _Reveals();

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.reset);
    for (var id = 1; id <= 4; id++) {
      dao.seed(foodMeal(
          id: id,
          date: _today,
          time: '12:00 AM',
          description: 'Meal $id',
          items: [
            for (final food in ['Rice', 'Beans', 'Corn'])
              foodItem('$food $id', 100),
          ]));
    }
    var id = 10;
    for (final food in ['Oatmeal', 'Lentil soup']) {
      for (final back in [2, 4]) {
        dao.seed(foodMeal(
            id: id++,
            date: _daysAgo(back),
            time: '12:00 PM',
            description: food,
            items: [foodItem(food, 300)]));
      }
    }
    await tester.pumpWidget(CalorieTrackerApp(
        services: makeServices(
      dao: dao,
      settings: FakeSettings()..mealLogged = true,
      analyzer: FakeAnalyzer()
        ..nextLeftover = {
          'same_meal': true,
          'confidence': 0.9,
          'leftover_fraction': 0.5,
          'items': const <Object>[],
          'note': '',
        },
      picker: FakePicker()
        ..photos = [
          IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a0', 'a0.jpg',
              capturedAt: DateTime.now()),
        ],
      // The photo's own meal is for the user to type in.
      processPhoto: (_) async =>
          const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food'),
      usualFoods: await makeUsualFoods(dao,
          clock: DateTime.now, signal: mealsChangedSignal),
      mealReveals: reveals,
    )));
    await tester.pumpAndSettle();
  }

  /// The automatic scan logs a photo of another meal of today, under an id
  /// above every meal logged by hand.
  void scanLogs() {
    dao.seed(foodMeal(
        id: 900,
        date: _today,
        time: '12:00 AM',
        description: 'Scanned photo',
        items: [foodItem('Bagel', 250)]));
    signalMealsChanged();
  }

  /// The meal of today called [name].
  int today(String name) => dao.meals
      .singleWhere((m) =>
          m.date == _today && m.analysis['meal_description'] == name)
      .id;
}

Finder _key(String k) => find.byKey(Key(k));

Finder _card(int id) => find.byKey(ValueKey('meal$id'));

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.pumpAndSettle();
  await tester.tap(what);
  await tester.pumpAndSettle();
}

/// The + Log button, then the sheet's row [row].
Future<void> _log(WidgetTester tester, String row) async {
  await _tap(tester, _key('addMealFab'));
  await _tap(tester, _key(row));
}

Future<void> _typeMeal(WidgetTester tester, String name) async {
  await tester.enterText(_key('editorDescription'), name);
  await tester.enterText(_key('editorCalories'), '210');
  await tester.pump();
}

/// [ms] milliseconds of frames: long enough to go to the meal and light its
/// ring, short of the ring's own time (pumpAndSettle would run it to its
/// end).
Future<void> _frames(WidgetTester tester, [int ms = 900]) async {
  for (var t = 0; t < ms; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

int _tab(WidgetTester tester) => tester
    .widget<NavigationBar>(find.byType(NavigationBar, skipOffstage: false))
    .selectedIndex;

/// Which meals' cards have their ring lit, of those built.
Set<int> _lit(WidgetTester tester) => {
      for (final ring in tester.stateList<RevealHighlightState>(
          find.byType(RevealHighlight)))
        if (ring.lit)
          for (final card in find
              .descendant(
                  of: find.byWidget(ring.widget),
                  matching: find.byWidgetPredicate((w) => _mealOf(w) != null))
              .evaluate())
            _mealOf(card.widget)!,
    };

/// The id of the meal whose card [widget] is, by its key ('meal7').
int? _mealOf(Widget widget) => switch (widget.key) {
      ValueKey<String>(:final value) when value.startsWith('meal') =>
        int.tryParse(value.substring(4)),
      _ => null,
    };

/// The app stands on meal [id]: its card whole on Today, between the title
/// bar and the tab bar, ringed, and said as [says].
void _expectOn(WidgetTester tester, int id, {required String says}) {
  expect(_tab(tester), 0, reason: 'Today');
  expect(_card(id), findsOneWidget, reason: 'the card is built');
  final card = tester.getRect(_card(id));
  final bar = tester.getRect(find
      .ancestor(of: _key('shareDayButton'), matching: find.byType(AppBar))
      .first);
  final tabs = tester.getRect(find.byType(NavigationBar));
  expect(card.top, greaterThanOrEqualTo(bar.bottom));
  expect(card.bottom, lessThanOrEqualTo(tabs.top));
  expect(_lit(tester), {id}, reason: 'that card, and only that one');
  expect(tester.getSemantics(_key('revealAnnouncement')).label, says);
}

void main() {
  // Each: its steps up to the tap that logs the meal, that tap, and what is
  // said of the meal.
  final ways = <String,
      (
    Future<void> Function(WidgetTester),
    String Function(_World),
    int Function(_World),
    String,
  )>{
    'typed in': (
      (tester) async {
        await _log(tester, 'addManually');
        await _typeMeal(tester, 'Protein bar');
      },
      (_) => 'saveMealButton',
      (w) => w.today('Protein bar'),
      'Protein bar — ~210 kcal',
    ),
    'a photo logged by hand': (
      (tester) async {
        await _log(tester, 'addFromPhotos');
        await _tap(tester, _key('recentPhoto0'));
        await _tap(tester, _key('logManuallyButton'));
        await _typeMeal(tester, 'Iced tea');
      },
      (_) => 'saveMealButton',
      (w) => w.today('Iced tea'),
      'Iced tea — ~210 kcal',
    ),
    'leftovers taken off the last meal': (
      (tester) async {
        await _log(tester, 'addLeftover');
        await _tap(tester, _key('leftoverMeal-4'));
        await _tap(tester, _key('leftoverPhoto-a0'));
      },
      (_) => 'leftoverConfirm',
      (_) => 4,
      'Meal 4 — ~150 kcal',
    ),
  };
  for (final MapEntry(key: way, value: (steps, last, logged, says))
      in ways.entries) {
    testWidgets('$way: the app ends on that meal', (tester) async {
      final handle = tester.ensureSemantics();
      final w = _World();
      await w.start(tester);
      await steps(tester);
      w.scanLogs();
      await tester.tap(_key(last(w)));
      // The picture kept with a photo's meal is made off this isolate, on
      // the machine's own clock.
      for (var i = 0;
          i < 1000 && find.byType(MealEditorScreen).evaluate().isNotEmpty;
          i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await _frames(tester, 700);
      _expectOn(tester, logged(w), says: says);
      expect(w.reveals.asked, [MealReveal(logged(w))]);
      await tester.pumpAndSettle();
      handle.dispose();
    });
  }

  group('usual foods', () {
    Future<void> back(WidgetTester tester) async {
      await tester.tap(find.byType(BackButton));
      await _frames(tester);
    }

    testWidgets('the app ends on the one logged', (tester) async {
      final handle = tester.ensureSemantics();
      final w = _World();
      await w.start(tester);
      await _log(tester, 'addUsual');
      await _tap(tester, find.text('Oatmeal'));
      w.scanLogs();
      await back(tester);
      _expectOn(tester, w.today('Oatmeal'), says: 'Oatmeal — ~300 kcal');
      expect(w.reveals.asked, [MealReveal(w.today('Oatmeal'))]);
      await tester.pumpAndSettle();
      handle.dispose();
    });

    testWidgets('one of this hour, in the sheet itself: the app ends on it',
        (tester) async {
      final handle = tester.ensureSemantics();
      final w = _World();
      for (final back in [2, 4]) {
        w.dao.seed(foodMeal(
            id: 20 + back,
            date: _daysAgo(back),
            time: formatClock(DateTime.now()),
            description: 'Porridge',
            items: [foodItem('Porridge', 250)]));
      }
      await w.start(tester);
      await _tap(tester, _key('addMealFab'));
      w.scanLogs();
      await tester.tap(find.text('Porridge'));
      await _frames(tester);
      _expectOn(tester, w.today('Porridge'), says: 'Porridge — ~250 kcal');
      expect(w.reveals.asked, [MealReveal(w.today('Porridge'))]);
      expect(find.text('Undo'), findsOneWidget);
      await tester.pumpAndSettle();
      handle.dispose();
    });

    testWidgets('two, and Undo of the second: the first', (tester) async {
      final handle = tester.ensureSemantics();
      final w = _World();
      await w.start(tester);
      await _log(tester, 'addUsual');
      await _tap(tester, find.text('Oatmeal'));
      await _tap(tester, find.text('Lentil soup'));
      expect(w.today('Lentil soup'), greaterThan(w.today('Oatmeal')));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      await back(tester);
      _expectOn(tester, w.today('Oatmeal'), says: 'Oatmeal — ~300 kcal');
      expect(w.reveals.asked, [MealReveal(w.today('Oatmeal'))]);
      await tester.pumpAndSettle();
      handle.dispose();
    });

    // The list stays open after a food, so the app is often left on it.
    for (final (what, card) in [
      ("a card of yesterday's dinner", const MealReveal(50)),
      ('the daily summary of yesterday', MealReveal.day(_daysAgo(1))),
      ('a card of today', const MealReveal(2)),
    ]) {
      testWidgets('$what tapped over the open list wins over the food logged '
          'there', (tester) async {
        final w = _World();
        w.dao.seed(foodMeal(
            id: 50,
            date: _daysAgo(1),
            time: '06:50 PM',
            description: 'Dinner',
            items: [foodItem('Dinner', 600)]));
        await w.start(tester);
        await _log(tester, 'addUsual');
        // Below the meals since yesterday, one more than in the other tests.
        await tester.dragUntilVisible(find.text('Oatmeal'),
            find.byType(UsualFoodsScreen), const Offset(0, -150));
        await _tap(tester, find.text('Oatmeal'));
        // As on a phone, where the database takes a frame or two.
        w.dao.readTakes = const Duration(milliseconds: 60);
        w.reveals.request(card);
        await _frames(tester, 1500);
        expect(find.byType(UsualFoodsScreen), findsNothing);
        expect(w.reveals.asked, [card]);
        if (card == const MealReveal(2)) {
          expect(_tab(tester), 0);
          expect(_lit(tester), {2});
        } else {
          expect(
              tester.widget<DayDetailScreen>(find.byType(DayDetailScreen)).date,
              _daysAgo(1));
          expect(_lit(tester), card.ring ? {50} : isEmpty);
        }
        await tester.pumpAndSettle();
      });
    }

    testWidgets('Undo of the only one: nothing is asked for', (tester) async {
      final w = _World();
      await w.start(tester);
      await _log(tester, 'addUsual');
      await _tap(tester, find.text('Oatmeal'));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      await back(tester);
      expect(w.reveals.asked, isEmpty);
      expect(_lit(tester), isEmpty);
      await tester.pumpAndSettle();
    });
  });

  testWidgets('a meal typed in for yesterday: that day opens on it',
      (tester) async {
    final w = _World();
    await w.start(tester);
    await _log(tester, 'addManually');
    await _typeMeal(tester, 'Late snack');
    await _tap(tester, _key('editorDateButton'));
    final yesterday = DateTime.parse(_daysAgo(1));
    if (yesterday.month != DateTime.now().month) {
      await _tap(tester, find.byTooltip('Previous month'));
    }
    await _tap(
        tester,
        find.descendant(
            of: find.byType(DatePickerDialog),
            matching: find.text('${yesterday.day}')));
    await _tap(tester, find.text('OK'));
    await tester.tap(_key('saveMealButton'));
    // The editor closes, then the day opens.
    await _frames(tester, 1500);

    final meal = w.dao.meals.last;
    expect(meal.date, _daysAgo(1));
    expect(_tab(tester), 1, reason: 'History');
    expect(tester.widget<DayDetailScreen>(find.byType(DayDetailScreen)).date,
        _daysAgo(1));
    expect(_lit(tester), {meal.id});
    await tester.pumpAndSettle();
  });

  testWidgets('leaving without a meal logged asks for nothing',
      (tester) async {
    final w = _World();
    await w.start(tester);
    for (final row in [
      'addFromPhotos',
      'addUsual',
      'addLeftover',
      'addFromText',
      'addManually',
      'addFixMeal',
    ]) {
      await _log(tester, row);
      expect(_key('addMealFab'), findsNothing, reason: '$row: a page is open');
      await _tap(tester, find.byType(BackButton));
      expect(_key('addMealFab'), findsOneWidget, reason: '$row: back on Today');
      expect(w.reveals.asked, isEmpty, reason: row);
    }
  });

  testWidgets('a card tapped while the meal was typed in wins over it',
      (tester) async {
    final w = _World();
    await w.start(tester);
    await _log(tester, 'addManually');
    await _typeMeal(tester, 'Protein bar');
    w.reveals.request(const MealReveal(2));
    await tester.pumpAndSettle();
    expect(w.reveals.waiting, const MealReveal(2), reason: 'not saved yet');
    // On a phone the database answers after a frame or two, when the shell
    // has already taken the tapped card's request.
    w.dao.readTakes = const Duration(milliseconds: 120);
    await tester.tap(_key('saveMealButton'));
    await _frames(tester);
    expect(w.today('Protein bar'), 100, reason: 'logged all the same');
    expect(w.reveals.asked, const [MealReveal(2)]);
    expect(_lit(tester), {2});
    await tester.pumpAndSettle();
  });
}

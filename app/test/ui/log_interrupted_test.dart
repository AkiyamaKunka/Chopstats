/// Logging in the whole app when something comes between the + Log button
/// and the meal: a second tap, the phone closing the app over typed words,
/// a setup link opened in another app.
library;

import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/usual_foods_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

String _daysAgo(int n) {
  final now = DateTime.now();
  return isoDate(DateTime(now.year, now.month, now.day - n));
}

String get _today => _daysAgo(0);

Finder _key(String key) => find.byKey(Key(key));

Meal _meal(int id, String date, String name, num kcal) => foodMeal(
    id: id,
    date: date,
    time: '12:05 AM',
    description: name,
    items: [foodItem(name, kcal)]);

const _foods = [
  'Oatmeal',
  'Latte',
  'Fried eggs',
  'Banana',
  'Beef noodles',
  'Green salad',
  'Yogurt',
  'Lentil soup',
  'Buttered toast',
  'Pizza',
  'Dumplings',
  'Burrito',
];

/// Usual foods, more than a screen of rows, and one meal of today.
FakeDao _log() {
  final dao = FakeDao();
  var id = 100;
  for (final food in _foods) {
    for (final back in [2, 4]) {
      dao.seed(_meal(id++, _daysAgo(back), food, 300));
    }
  }
  return dao
    ..seed(_meal(1, _today, 'Fried rice', 700))
    ..nextId = 500;
}

const _phones =
    TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});

String _title(Meal meal) => meal.analysis['meal_description'] as String;

/// What the user logged in the test.
List<Meal> _new(FakeDao dao) =>
    [for (final m in dao.meals) if (m.id >= 500) m];

Future<void> _start(
  WidgetTester tester,
  FakeDao dao, {
  FakeExecutor? executor,
  FakeAnalyzer? analyzer,
  FakeSettings? settings,
  Stream<Uri>? links,
  Future<PhotoOutcome> Function(IntakePhoto photo)? processPhoto,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(CalorieTrackerApp(
      services: makeServices(
    dao: dao,
    settings: settings ?? (FakeSettings()..mealLogged = true),
    executor: executor,
    analyzer: analyzer,
    picker: FakePicker()
      ..photos = [
        for (var i = 0; i < 30; i++)
          IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'p$i', 'p$i.jpg',
              capturedAt: DateTime.now()),
      ],
    processPhoto: processPhoto,
    setupLinks: links,
    mealReveals: MealReveals(),
    usualFoods: await makeUsualFoods(dao,
        clock: DateTime.now, signal: mealsChangedSignal),
  )));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.pumpAndSettle();
  await tester.tap(what);
  await tester.pumpAndSettle();
}

/// Frames for [ms] milliseconds; pumpAndSettle would run a spinner forever.
Future<void> _frames(WidgetTester tester, int ms) async {
  for (var t = 0; t < ms; t += 20) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  group('a double tap on a row of the Log sheet', () {
    for (final still in [false, true]) {
      final how = still ? ', animations turned off' : '';
      // At 440 ms the page is still sliding in, on both phones.
      for (final gap in [120, 300, if (!still) 440]) {
        /// Taps [row] twice, [gap] ms apart, on the same spot.
        Future<Offset> doubleTap(WidgetTester tester, String row) async {
          if (still) {
            tester.platformDispatcher.accessibilityFeaturesTestValue =
                const FakeAccessibilityFeatures(disableAnimations: true);
            addTearDown(tester
                .platformDispatcher.clearAccessibilityFeaturesTestValue);
          }
          await _tap(tester, _key('addMealFab'));
          final at = tester.getCenter(_key(row));
          await tester.tapAt(at);
          await _frames(tester, gap);
          await tester.tapAt(at);
          await _frames(tester, 1000);
          return at;
        }

        testWidgets('My usual foods, $gap ms$how: the list opens, nothing is '
            'logged; the next tap logs', (tester) async {
          final dao = _log();
          await _start(tester, dao);
          final at = await doubleTap(tester, 'addUsual');
          expect(find.byType(UsualFoodsScreen), findsOneWidget);
          expect(_new(dao), isEmpty);
          await tester.tapAt(at); // where a food is by now
          await tester.pumpAndSettle();
          expect(_foods, contains(_title(_new(dao).single)));
        }, variant: _phones);

        testWidgets('From recent photos, $gap ms$how: the photos open, none '
            'is sent; the next tap sends one', (tester) async {
          final sent = <String>[];
          await _start(tester, _log(), processPhoto: (photo) async {
            sent.add(photo.assetId);
            return const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food');
          });
          final at = await doubleTap(tester, 'addFromPhotos');
          expect(find.byType(AddPhotoScreen), findsOneWidget);
          expect(sent, isEmpty);
          await tester.tapAt(at);
          await tester.pumpAndSettle();
          expect(sent, hasLength(1));
        }, variant: _phones);
      }
    }
  });
}

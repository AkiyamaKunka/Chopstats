/// Quick check on the result sheet: the card stands under the foods of a
/// photo that was just logged, one tap corrects every number on the sheet
/// and in the log, and the sheet can open right at it. What the card itself
/// does is meal_check_panel_test.dart's.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart' show applyLeftover;
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/widgets/meal_result_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';
import 'quick_check_fixtures.dart';

final _en = AppLocalizationsEn();
const _day = '2026-12-21';

final _slot = find.byKey(const Key('mealResultAccuracySlot'));
final _card = find.descendant(
    of: _slot, matching: find.byKey(const Key('mealCheckPanel')));
final _done = find.byKey(const Key('mealResultDone'));

/// The insets of an iPhone with a Dynamic Island.
const _insets = EdgeInsets.only(top: 47, bottom: 34);

/// The sheet over 'home' on the stored [meal].
Future<FakeDao> _open(
  WidgetTester tester,
  Meal meal, {
  bool startAtSlot = false,
  Size size = const Size(390, 844),
  EdgeInsets padding = _insets,
  Locale locale = const Locale('en'),
  double scale = 1,
}) async {
  final dao = FakeDao()..seed(meal);
  await pumpApp(tester, const Scaffold(body: Center(child: Text('home'))),
      size: size, padding: padding, locale: locale, scale: scale);
  final stored = await dao.mealSnapshot(meal.id);
  unawaited(showMealResultSheet(tester.element(find.text('home')),
      services: makeServices(dao: dao),
      stored: stored!,
      startAtSlot: startAtSlot));
  await tester.pumpAndSettle();
  return dao;
}

void main() {
  setUpAll(loadIphoneFonts);

  testWidgets('a photo that was logged is asked about: one tap corrects the '
      'meal, and every number on the sheet', (tester) async {
    final dao = FakeDao();
    final services = makeServices(
        dao: dao,
        picker: FakePicker()
          ..photos = [
            IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a0', 'a0.jpg',
                capturedAt: DateTime(2026, 12, 21, 12, 42))
          ],
        processPhoto: (_) async {
          dao.seed(checkMeal(date: _day));
          signalMealsChanged();
          return const PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged',
              mealId: 7, mealDate: _day);
        });
    await pumpApp(tester, AddPhotoScreen(services: services));
    await tester.tap(find.byKey(const Key('recentPhoto0')));
    await tester.pumpAndSettle();

    expect(_card, findsOneWidget);
    expect(find.text('~700 kcal'), findsOneWidget);
    final half = find.descendant(of: _card, matching: find.text('½'));
    await tester.ensureVisible(half);
    await tester.pumpAndSettle();
    await tester.tap(half);
    await tester.pumpAndSettle();

    expect(dao.byId(7).analysis['total_calories'], 350);
    expect(dao.byId(7).corrected, isTrue);
    for (final (number, places) in [
      ('~350 kcal', 1),
      ('~235 kcal', 1),
      ('~115 kcal', 1),
      ('~700 kcal', 0),
    ]) {
      expect(find.text(number), findsNWidgets(places), reason: number);
    }
    // What was served, and what the calories beside it are for.
    expect(find.text('~280 g, ate ½'), findsOneWidget);
    expect(find.text('~180 g, ate ½'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('~280 g, ate half')), findsOneWidget);
    expect(find.text(_en.mealCardAte('½')), findsNothing,
        reason: "the card's answer says it; a chip more over it would move "
            'the answers under the finger');

    // The answer before it brings the first numbers back.
    await tester.tap(find.descendant(of: _card, matching: find.text('All')));
    await tester.pumpAndSettle();
    expect(dao.byId(7).analysis['total_calories'], 700);
    expect(find.text('~700 kcal'), findsOneWidget);
    expect(find.text('~280 g'), findsOneWidget);
  });

  testWidgets('an answer tapped while the first is being stored is stored '
      'though Done was tapped by then', (tester) async {
    final dao = await _open(tester, checkMeal(date: _day),
        size: const Size(390, 1400));
    final gate = Completer<void>();
    dao.beforeCompareAndSet = (_) => gate.future;
    for (final text in ['½', 'Light']) {
      final answer = find.descendant(of: _card, matching: find.text(text));
      await tester.ensureVisible(answer);
      await tester.pump();
      await tester.tap(answer);
      await tester.pump();
    }
    await tester.tap(_done);
    await tester.pumpAndSettle();
    expect(_card, findsNothing);
    final told = mealsChangedSignal.value;
    gate.complete();
    await tester.pumpAndSettle();
    // 700 at Light is 592, and half of that.
    expect(dao.byId(7).analysis['total_calories'], 296);
    expect(mealsChangedSignal.value, told + 2);
  });

  testWidgets('with three foods its first lines are in view when the sheet '
      'opens', (tester) async {
    await _open(
        tester,
        checkMeal(date: _day, items: [porkItem, riceItem, teaItem]));
    expect(tester.getRect(find.text(_en.mealCheckHint)).bottom,
        lessThan(tester.getRect(_done).top));
  }, skip: !haveIphoneFonts);

  testWidgets('no card for a meal its leftovers photo already cut',
      (tester) async {
    final whole = checkMeal(date: _day);
    await _open(
        tester,
        Meal(
            id: 7,
            date: _day,
            time: whole.time,
            timestamp: whole.timestamp,
            source: whole.source,
            imageHash: whole.imageHash,
            analysis: applyLeftover(
                    whole.analysis, const {'leftover_fraction': 0.5},
                    leftoverPhotoMd5: 'a' * 32,
                    appliedAtIso: '${_day}T13:00:00')!
                .adjusted));
    expect(find.text('~350 kcal'), findsOneWidget);
    expect(_slot, findsNothing);
  });

  group('opened at the card', () {
    final eight = [
      for (var i = 0; i < 8; i++) {...riceItem, 'name': 'Food $i (~100 g)'},
      porkItem,
    ];

    testWidgets('the whole card is above the buttons, however many foods '
        'there are', (tester) async {
      await _open(tester, checkMeal(date: _day, items: eight),
          startAtSlot: true);
      final card = tester.getRect(_card);
      expect(card.bottom, lessThan(tester.getRect(_done).top));
      expect(tester.getRect(find.text(_en.mealCheckTitle)).top,
          greaterThan(0));
      expect(find.text('½').hitTestable(), findsOneWidget);
    });

    testWidgets('one taller than the room there is starts at its title',
        (tester) async {
      await _open(tester, checkMeal(date: _day, items: eight),
          startAtSlot: true, size: const Size(320, 568), scale: 53 / 17);
      expect(tester.takeException(), isNull);
      expect(find.text(_en.mealCheckTitle).hitTestable(), findsOneWidget);
    }, skip: !haveIphoneFonts);

    testWidgets('a meal with nothing left to ask opens at the top',
        (tester) async {
      await _open(tester, checkMeal(date: _day, items: [foodItem('Water', 0)]),
          startAtSlot: true);
      expect(_slot, findsNothing);
      expect(tester.takeException(), isNull);
      expect(find.text(_en.outcomeSaved).hitTestable(), findsOneWidget);
    });
  });
}

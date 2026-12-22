/// Quick check's chip on Today: at most one, on the photo meal of today with
/// the most at stake, where the usual-numbers chip would stand and only
/// while that place is free. A tap opens the result sheet at the Quick check
/// card, and the chip then asks no more about that meal that day. Which
/// meal it is, and from how many calories on, is
/// core/meal_check_logic_test.dart's.
library;

import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/meal_checks_done.dart';
import 'package:calorie_tracker/services/usual/usual_foods.dart';
import 'package:calorie_tracker/ui/app.dart' show HomeShell;
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/widgets/meal_parts.dart'
    show MealNumberChips;
import 'package:calorie_tracker/ui/widgets/meal_result_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_theme_harness.dart';
import '../support/assist_fixtures.dart';
import 'fakes.dart';
import 'quick_check_fixtures.dart';

final _en = AppLocalizationsEn();
const _day = '2026-12-21';
final _now = DateTime(2026, 12, 21, 19);

final _chip = find.byKey(const Key('mealCheckChip'));
final _sheet = find.byKey(const Key('mealResultSheet'));
final _done = find.byKey(const Key('mealResultDone'));

Finder _card(int id) => find.byKey(ValueKey('meal$id'));

/// The chip on the card of the meal [id].
Finder _chipOn(int id) => find.descendant(of: _card(id), matching: _chip);

/// 108 kcal at stake: its 24 g of oil.
Meal _pork({int id = 7, bool corrected = false}) =>
    checkMeal(id: id, date: _day, corrected: corrected);

/// 80 kcal at stake: its 40 g of sugar.
Meal _tea({int id = 9}) => checkMeal(
    id: id,
    date: _day,
    time: '03:10 PM',
    description: 'Milk tea',
    items: [teaItem]);

/// Counts the reads of the list, and holds those of one meal while [held].
class _WatchedDao extends FakeDao {
  int listReads = 0;
  Completer<void>? held;

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) {
    listReads++;
    return super.mealsBetween(startDate, endDate);
  }

  @override
  Future<MealSnapshot?> mealSnapshot(int mealId) async {
    await held?.future;
    return super.mealSnapshot(mealId);
  }
}

/// UsualFoods whose offers arrive when the test completes [replies], one
/// per call, in order.
class _HeldUsual extends UsualFoods {
  _HeldUsual(BaseFakeDao dao, UsualChoices choices)
      : super(
          dao: dao,
          choices: choices,
          mealsChanged: ValueNotifier<int>(0),
          onMealsChanged: () {},
          lookupTakesIt: (_) => false,
        );

  final List<Completer<Map<int, UsualOffer>>> replies = [];

  @override
  Future<Map<int, UsualOffer>> offersFor(List<Meal> meals) =>
      (replies..add(Completer())).last.future;
}

/// Today over [dao], with the meals done with kept in [prefs].
Future<void> _show(
  WidgetTester tester,
  FakeDao dao,
  SharedPreferences prefs, {
  UsualFoods? usual,
  DateTime Function()? now,
  Size size = const Size(390, 844),
  Locale locale = const Locale('en'),
  double scale = 1,
  Brightness brightness = Brightness.light,
}) =>
    pumpApp(
      tester,
      Scaffold(
        body: TodayScreen(
          key: UniqueKey(),
          dao: dao,
          usual: usual,
          mealChecksDone: MealChecksDone(prefs),
          onMealCheck: (context, stored) => showMealCheckSheet(context,
              services: makeServices(dao: dao), stored: stored),
          now: now ?? () => _now,
        ),
      ),
      size: size,
      locale: locale,
      scale: scale,
      brightness: brightness,
    );

Future<SharedPreferences> _prefs() {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

_WatchedDao _seeded(List<Meal> meals) {
  final dao = _WatchedDao();
  meals.forEach(dao.seed);
  return dao;
}

Future<void> _tap(WidgetTester tester, Finder it) async {
  await tester.ensureVisible(it);
  await tester.pumpAndSettle();
  await tester.tap(it);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadIphoneFonts);

  testWidgets('one chip, on the meal with the most at stake: it says what to '
      'check and how much of it the AI counted', (tester) async {
    final dao = _seeded([_tea(), _pork(), _tea(id: 10)]);
    await _show(tester, dao, await _prefs());
    expect(_chip, findsOneWidget);
    expect(
        find.descendant(
            of: _chipOn(7), matching: find.text(_en.mealCheckChipOil('24'))),
        findsOneWidget);
    expect(find.text('Check the oil & sauces (~24 g)'), findsOneWidget);
    expect(dao.updates, isEmpty, reason: 'nothing changes without a tap');
  });

  testWidgets('it names the sugar, or the share of a table for several',
      (tester) async {
    await _show(tester, _seeded([_tea()]), await _prefs());
    expect(find.text('Check the sugar (~40 g)'), findsOneWidget);
    await _show(tester, _seeded([checkMeal(date: _day, shared: true)]),
        await _prefs());
    expect(find.text('Shared dish? Set your share'), findsOneWidget);
  });

  testWidgets('no chip where there is nothing to ask, on a meal typed or '
      'corrected, or on one of another day', (tester) async {
    await _show(
        tester,
        _seeded([
          checkMeal(id: 1, date: _day, items: [riceItem]),
          checkMeal(
              id: 2, date: _day, source: MealSource.manualText, imageHash: ''),
          _pork(id: 3, corrected: true),
          checkMeal(id: 4, date: '2026-12-20'),
        ]),
        await _prefs());
    expect(_card(1), findsOneWidget);
    expect(_chip, findsNothing);
  });

  testWidgets('a tap opens the sheet at the card; an answer there corrects '
      'the meal, and the next meal is asked about', (tester) async {
    final dao = _seeded([_pork(), _tea()]);
    // On the smallest phone the card is below the fold of the sheet.
    await _show(tester, dao, await _prefs(), size: const Size(320, 568));
    await _tap(tester, _chipOn(7));
    expect(_sheet, findsOneWidget);
    expect(find.text(_en.outcomeSaved), findsNothing);
    final panel = find.byKey(const Key('mealCheckPanel'));
    expect(find.text(_en.mealCheckTitle), findsNWidgets(2),
        reason: "the sheet's title and the card's");
    expect(tester.getRect(panel).top, greaterThan(0));
    expect(tester.getRect(find.text(_en.mealCheckOil)).bottom,
        lessThan(tester.getRect(_done).top),
        reason: 'the question the chip asks is in view');

    await _tap(tester, find.text(_en.mealCheckOilLight));
    expect(dao.byId(7).analysis['total_calories'], 592);
    await _tap(tester, _done);
    expect(_sheet, findsNothing);
    expect(find.text('~592 kcal'), findsOneWidget);
    expect(_chipOn(7), findsNothing);
    expect(_chipOn(9), findsOneWidget);
  });

  testWidgets('Done with no answer ends it for that meal: nothing is '
      'changed, and after a restart it is not asked again', (tester) async {
    final dao = _seeded([_pork(), _tea()]);
    final prefs = await _prefs();
    await _show(tester, dao, prefs);
    await _tap(tester, _chipOn(7));
    await _tap(tester, _done);
    expect(dao.updates, isEmpty);
    expect(dao.byId(7).corrected, isFalse);
    expect(_chipOn(7), findsNothing);
    expect(_chipOn(9), findsOneWidget);

    await _show(tester, dao, prefs, size: const Size(390, 1400));
    expect(_chipOn(7), findsNothing);
    expect(_chipOn(9), findsOneWidget);
    // A tap outside the sheet is the same way out.
    await _tap(tester, _chipOn(9));
    await tester.tapAt(const Offset(195, 10));
    await tester.pumpAndSettle();
    expect(_sheet, findsNothing);
    expect(_chip, findsNothing);
  });

  testWidgets('two taps while the meal is still being read open one sheet',
      (tester) async {
    final dao = _seeded([_pork()]);
    await _show(tester, dao, await _prefs());
    dao.held = Completer();
    await tester.tap(_chip);
    await tester.tap(_chip);
    dao.held!.complete();
    await tester.pumpAndSettle();
    expect(_sheet, findsOneWidget);
  });

  testWidgets('a meal deleted meanwhile opens nothing, and its card goes',
      (tester) async {
    final dao = _seeded([_pork()]);
    await _show(tester, dao, await _prefs());
    dao.meals.clear();
    await tester.tap(_chip);
    await tester.pumpAndSettle();
    expect(_sheet, findsNothing);
    expect(_card(7), findsNothing);
  });

  testWidgets('it takes no read of the log', (tester) async {
    final dao = _seeded([_pork(), _tea()]);
    await _show(tester, dao, await _prefs());
    expect(_chip, findsOneWidget);
    expect(dao.listReads, 2, reason: 'today, and the week before it');
    expect(dao.snapshotReads, isEmpty);
  });

  group('its place is the other chips’ first:', () {
    testWidgets('a restaurant chip on that meal leaves no chip at all',
        (tester) async {
      final mac = assistMeal(
          {...suggestedBigMac(), 'portion_state': 'shared'});
      final dao = _seeded([
        _tea(),
        Meal(
            id: 7,
            date: _day,
            time: mac.time,
            timestamp: mac.timestamp,
            source: mac.source,
            imageHash: 'a photo',
            analysis: mac.analysis),
      ]);
      await _show(tester, dao, await _prefs());
      expect(
          find.descendant(
              of: _card(7), matching: find.byKey(const Key('assistChip'))),
          findsOneWidget);
      expect(_chip, findsNothing);
    });

    testWidgets('and so does an offer of the usual numbers', (tester) async {
      final dao = _seeded([
        _pork(),
        _tea(),
        foodMeal(
            id: 2,
            date: '2026-12-19',
            source: MealSource.appManual,
            items: [foodItem('Steamed rice (~180 g)', 320, p: 6, c: 70, f: 1)]),
      ]);
      final usual = await makeUsualFoods(dao, clock: () => _now);
      final prefs = await SharedPreferences.getInstance();
      await _show(tester, dao, prefs, usual: usual);
      expect(
          find.descendant(
              of: _card(7), matching: find.byKey(const Key('usualChip'))),
          findsOneWidget);
      expect(_chip, findsNothing);
    });

    testWidgets('it waits until the usual numbers have answered, once',
        (tester) async {
      final dao = _seeded([_pork()]);
      final prefs = await _prefs();
      final usual = _HeldUsual(dao, UsualChoices(prefs));
      await _show(tester, dao, prefs, usual: usual);
      expect(_card(7), findsOneWidget);
      expect(_chip, findsNothing, reason: 'never replaced under the finger');
      usual.replies.single.complete(const {});
      await tester.pumpAndSettle();
      expect(_chipOn(7), findsOneWidget);

      // Asked again at the next reload, for a meal they answered about.
      unawaited(
          tester.state<TodayScreenState>(find.byType(TodayScreen)).reload());
      await tester.pumpAndSettle();
      expect(usual.replies, hasLength(2));
      expect(_chipOn(7), findsOneWidget);

      // A new meal with more at stake waits in its turn.
      dao.seed(checkMeal(id: 8, date: _day, shared: true));
      unawaited(
          tester.state<TodayScreenState>(find.byType(TodayScreen)).reload());
      await tester.pumpAndSettle();
      expect(_card(8), findsOneWidget);
      expect(_chip, findsNothing);
      usual.replies.last.complete(const {});
      await tester.pumpAndSettle();
      expect(_chipOn(8), findsOneWidget);
    });

    testWidgets('it does not wait for ever: usual numbers that fail are none',
        (tester) async {
      final dao = _seeded([_pork()]);
      final prefs = await _prefs();
      final usual = _HeldUsual(dao, UsualChoices(prefs));
      await _show(tester, dao, prefs, usual: usual);
      usual.replies.single.completeError(StateError('no index'));
      await tester.pumpAndSettle();
      expect(_chipOn(7), findsOneWidget);
    });
  });

  testWidgets('the next day it is gone with the meal', (tester) async {
    var now = _now;
    await _show(tester, _seeded([_pork()]), await _prefs(), now: () => now);
    expect(_chip, findsOneWidget);
    now = DateTime(2026, 12, 22, 7);
    await tester.state<TodayScreenState>(find.byType(TodayScreen)).reload();
    await tester.pumpAndSettle();
    expect(_chip, findsNothing);
  });

  testWidgets('it is there on Today of the app itself', (tester) async {
    final today = isoDate(DateTime.now());
    final dao = _seeded([checkMeal(date: today)]);
    final prefs = await _prefs();
    await pumpApp(
        tester,
        HomeShell(
            services: makeServices(
                dao: dao, mealChecksDone: MealChecksDone(prefs))));
    await _tap(tester, _chipOn(7));
    expect(
        find.descendant(of: _sheet, matching: find.text(_en.mealCheckTitle)),
        findsNWidgets(2));
    await _tap(tester, _done);
    expect(_chip, findsNothing);
    expect(MealChecksDone(prefs).on(today), {7});
  });

  group('drawn', () {
    for (final AppLocalizations l in [_en, AppLocalizationsZh()]) {
      for (final (size, scale) in [
        (const Size(320, 1400), 1.0),
        // The words of the oil's take two lines here.
        (const Size(320, 1400), 1.35),
        (const Size(390, 1400), 1.35),
        (const Size(320, 3200), 3.1),
      ]) {
        testWidgets('${l.localeName} at ${size.width} pt and $scale x: whole, '
            'clear of the numbers, and tall enough for a finger',
            (tester) async {
          await _show(tester, _seeded([_pork()]), await _prefs(),
              size: size, scale: scale, locale: Locale(l.localeName));
          expect(tester.takeException(), isNull);
          final chip = tester.getRect(_chip), card = tester.getRect(_card(7));
          expect(chip.height, greaterThanOrEqualTo(48));
          expect(chip.left, greaterThan(card.left));
          expect(chip.right, lessThan(card.right));
          final numbers = tester.getRect(find.descendant(
              of: _card(7), matching: find.byType(MealNumberChips)));
          final drawn = tester.getRect(
              find.descendant(of: _chip, matching: find.byType(Material)));
          expect(drawn.top - numbers.bottom, inInclusiveRange(5, 14));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
        }, skip: !haveIphoneFonts);
      }
    }

    testWidgets('a screen reader hears one button', (tester) async {
      final handle = tester.ensureSemantics();
      await _show(tester, _seeded([_pork()]), await _prefs(),
          brightness: Brightness.dark);
      expect(
          tester.getSemantics(_chip),
          isSemantics(
              label: _en.mealCheckChipOil('24'),
              isButton: true,
              hasTapAction: true));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });
}

/// The usual foods of this hour in the Log sheet: the first two of My usual
/// foods' "Around this time", one tap each. A food logged at this hour
/// already comes after the others.
///
/// - A tap logs as the page does: once, "Log it again?" after a similar
///   meal of the last 3 h, Undo in the message. Then the sheet closes; a
///   save that failed says so in the sheet.
/// - The list is read once the sheet is open, and the section joins then.
///   The ways to log and Fix or delete a meal keep their place, on every
///   phone and at every text size: a sheet with less room has one food, or
///   none.
/// - Nothing at this hour, everything hidden, a list that cannot be read:
///   the sheet as it was.
library;

import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/usual/usual_foods.dart';
import 'package:calorie_tracker/ui/app.dart' show HomeShell;
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:calorie_tracker/ui/widgets/usual_offer_card.dart'
    show kUsualUndoSnackDuration;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/full_phone.dart';
import 'fakes.dart';

/// Saturday 2026-11-07, 12:30 PM.
DateTime _clock() => DateTime(2026, 11, 7, 12, 30);

/// Reads and saves that wait for a gate, or fail.
class _Dao extends FakeDao {
  Completer<void>? readGate, saveGate;
  bool readFails = false;
  Object? saveError;
  int reads = 0;

  @override
  Future<List<Meal>> mealsBetween(String from, String to) async {
    reads++;
    await readGate?.future;
    if (readFails) throw StateError('db');
    return super.mealsBetween(from, to);
  }

  @override
  Future<MealSaveResult> saveMealWithOutcome(Meal meal,
      {IngestionStatus? markStatus, String? ownerStamp}) async {
    await saveGate?.future;
    if (saveError case final error?) throw error;
    return super.saveMealWithOutcome(meal,
        markStatus: markStatus, ownerStamp: ownerStamp);
  }

  List<Meal> get relogs =>
      [for (final m in meals) if (m.source == MealSource.appRepeat) m];
}

const _bowl = 'Rice bowl with teriyaki salmon and avocado';
const _usualTitle = {'en': 'My usual foods', 'zh': '我常吃的'};

/// Foods of about 12:30, the first [count] of three (the salad on three
/// days, the bowl and the soup on two), and an oatmeal of four mornings.
_Dao _lunches({int count = 3}) {
  final dao = _Dao();
  for (final (name, kcal, time, days) in [
    ...[
      ('Chicken salad', 450, '12:10 PM', [2, 4, 5]),
      (_bowl, 610, '12:40 PM', [3, 5]),
      ('Tomato soup', 210, '01:05 PM', [2, 3]),
    ].take(count),
    ('Oatmeal', 320, '07:40 AM', [2, 3, 4, 5]),
  ]) {
    for (final day in days) {
      dao.seed(foodMeal(
          id: 0, // the next free one
          date: '2026-11-0$day',
          time: time,
          description: name,
          items: [foodItem(name, kcal)]));
    }
  }
  return dao;
}

/// A page with a button that opens the Log sheet.
class _Host extends StatelessWidget {
  const _Host(this.services, this.onChanged, {this.day});
  final UiServices services;
  final String? day;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            key: const Key('openSheet'),
            onPressed: () => openAddFlow(context, services,
                day: day, now: _clock, onChanged: () async => onChanged()),
            child: const Text('open'),
          ),
        ),
      );
}

final _photos = find.byKey(const Key('addFromPhotos'));
final _fix = find.byKey(const Key('addFixMeal'));
final _header = find.text('Around this time');

/// The usual foods in the sheet, top to bottom.
List<String?> _foods(WidgetTester tester) {
  final rows = find.byWidgetPredicate((w) =>
      w.key is ValueKey<String> &&
      (w.key! as ValueKey<String>).value.startsWith('usualNow:'));
  return [
    for (final row in rows.evaluate())
      tester
          .widget<Text>(find
              .descendant(
                  of: find.byWidget(row.widget), matching: find.byType(Text))
              .first)
          .data,
  ];
}

void main() {
  setUpAll(loadIphoneFonts);
  late Object full;
  setUpAll(() async => full = await storageFullError());

  var changes = 0;
  setUp(() => changes = 0);

  /// The page, with [dao]'s usual foods unless [usual] says otherwise.
  Future<UsualFoods> pumpHost(
    WidgetTester tester,
    _Dao dao, {
    Size size = const Size(440, 956),
    EdgeInsets padding = const EdgeInsets.only(top: 47, bottom: 34),
    double scale = 1,
    Locale locale = const Locale('en'),
    bool withUsual = true,
    String? day,
  }) async {
    final usual = await makeUsualFoods(dao, clock: _clock);
    await pumpApp(
        tester,
        _Host(makeServices(dao: dao, usualFoods: withUsual ? usual : null),
            () => changes++,
            day: day),
        size: size,
        padding: padding,
        scale: scale,
        locale: locale);
    return usual;
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('openSheet')));
    await tester.pumpAndSettle();
    expect(_photos, findsOneWidget);
  }

  testWidgets('two taps log a food of this hour, with Undo', (tester) async {
    final dao = _lunches();
    await pumpHost(tester, dao);
    await openSheet(tester);
    expect(_header, findsOneWidget);
    // Two of the three, the one of the most days first, over the photos.
    double top(Finder f) => tester.getTopLeft(f).dy;
    final bowl = find.text(_bowl);
    expect(top(_header), lessThan(top(find.text('Chicken salad'))));
    expect(top(find.text('Chicken salad')), lessThan(top(bowl)));
    expect(top(bowl), lessThan(top(_photos)));
    expect(find.text('Tomato soup'), findsNothing);
    expect(find.text('Oatmeal'), findsNothing);
    expect(find.text('~450 kcal'), findsOneWidget);
    expect(find.byIcon(Icons.add_circle_outline_rounded), findsNWidgets(2));

    await tester.tap(find.text('Chicken salad'));
    await tester.pumpAndSettle();
    expect(_photos, findsNothing, reason: 'the sheet closes');
    final logged = dao.relogs.single;
    expect((logged.date, logged.time), ('2026-11-07', '12:30 PM'));
    expect(logged.analysis['total_calories'], 450);
    expect(changes, 1);
    final snack = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snack.duration, kUsualUndoSnackDuration);
    expect(find.text('Logged Chicken salad · ~450 kcal'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(dao.relogs, isEmpty);
  });

  testWidgets('each food is one button that reads its name and calories',
      (tester) async {
    final handle = tester.ensureSemantics();
    await pumpHost(tester, _lunches());
    await openSheet(tester);
    expect(
        tester.getSemantics(find.text('Chicken salad')),
        isSemantics(
            label: 'Chicken salad\n~450 kcal',
            isButton: true,
            hasTapAction: true));
    handle.dispose();
  });

  testWidgets('a similar meal of the last 3 hours asks first; Cancel keeps '
      'the sheet', (tester) async {
    // Two foods: the one logged already has a place left.
    final dao = _lunches(count: 2)
      ..seed(foodMeal(
          id: 0,
          date: '2026-11-07',
          time: '11:50 AM',
          description: 'Chicken salad',
          items: [foodItem('Chicken salad', 450)]));
    await pumpHost(tester, dao);
    await openSheet(tester);
    expect(find.text('~450 kcal · Logged today at 11:50 AM'), findsOneWidget);
    // Asked once, also for a double tap while the meals are still read.
    final salad = tester.getCenter(find.text('Chicken salad'));
    dao.readGate = Completer<void>();
    await tester.tapAt(salad);
    await tester.tapAt(salad);
    dao.readGate!.complete();
    dao.readGate = null;
    await tester.pumpAndSettle();
    expect(find.text('You logged Chicken salad at 11:50 AM.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('usualAgainCancel')));
    await tester.pumpAndSettle();
    expect(_photos, findsOneWidget);
    expect(dao.relogs, isEmpty);
    await tester.tap(find.text('Chicken salad'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('usualAgainConfirm')));
    await tester.pumpAndSettle();
    expect(_photos, findsNothing);
    expect(dao.relogs, hasLength(1));
    expect(find.text('Undo'), findsOneWidget);
  });

  testWidgets('a food logged at this hour leaves its place to the next one',
      (tester) async {
    await pumpHost(tester, _lunches());
    for (final foods in [
      ['Chicken salad', _bowl],
      [_bowl, 'Tomato soup'],
      ['Tomato soup', 'Chicken salad'],
    ]) {
      await openSheet(tester);
      expect(_foods(tester), foods);
      await tester.tap(find.text(foods.first));
      await tester.pumpAndSettle();
      expect(_photos, findsNothing);
    }
  });

  testWidgets('a food logged earlier today, at another hour, keeps its place',
      (tester) async {
    await pumpHost(
        tester,
        _lunches()
          ..seed(foodMeal(
              id: 0,
              date: '2026-11-07',
              time: '07:10 AM',
              description: 'Chicken salad',
              items: [foodItem('Chicken salad', 450)])));
    await openSheet(tester);
    expect(_foods(tester), ['Chicken salad', _bowl]);
    expect(find.text('~450 kcal · Logged today at 7:10 AM'), findsOneWidget);
  });

  testWidgets('a save that fails says why in the sheet, and the next tap '
      'logs', (tester) async {
    final dao = _lunches()..saveError = StateError('db');
    await pumpHost(tester, dao);
    await openSheet(tester);
    await tester.tap(find.text('Chicken salad'));
    await tester.pumpAndSettle();
    expect(_photos, findsOneWidget);
    expect(dao.relogs, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
    // Under the two rows.
    expect(
        tester.getTopLeft(find.text("Couldn't log it. Try again.")).dy,
        greaterThan(tester.getBottomLeft(find.text('~610 kcal')).dy));
    // No room on the phone: another try does not help.
    dao.saveError = full;
    await tester.tap(find.text('Chicken salad'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't log it. Try again."), findsNothing);
    expect(
        find.text(
            "Your phone's storage is full. Free some space, then try again."),
        findsOneWidget);
    dao.saveError = null;
    await tester.tap(find.text('Chicken salad'));
    await tester.pumpAndSettle();
    expect(_photos, findsNothing);
    expect(dao.relogs, hasLength(1));
  });

  // The first sheet is as tall as the screen allows, the second is not.
  for (final (size, scale) in [
    (const Size(375, 667), 3.12),
    (const Size(390, 844), 1.65),
  ]) {
    testWidgets('text at $scale: the foods are a scroll away, and a failed '
        'save is said on the screen', (tester) async {
      await pumpHost(tester, _lunches()..saveError = StateError('db'),
          size: size, scale: scale);
      await openSheet(tester);
      final salad = find.text('Chicken salad').hitTestable();
      expect(salad, findsNothing);
      await tester.dragUntilVisible(
          salad, find.byType(BottomSheet), const Offset(0, -150));
      await tester.pumpAndSettle();
      await tester.tap(salad);
      await tester.pumpAndSettle();
      expect(find.text("Couldn't log it. Try again.").hitTestable(),
          findsOneWidget);
    });
  }

  testWidgets('a double tap logs once, and so does a tap on the sheet as it '
      'closes', (tester) async {
    final dao = _lunches()..saveGate = Completer<void>();
    await pumpHost(tester, dao);
    await openSheet(tester);
    final salad = tester.getCenter(find.text('Chicken salad'));
    await tester.tapAt(salad);
    await tester.tapAt(salad);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.textContaining('Rice bowl'));
    dao.saveGate!.complete();
    await tester.pump();
    await tester.tapAt(salad);
    await tester.pumpAndSettle();
    expect(dao.relogs, hasLength(1));
    expect(find.byKey(const Key('usualAgainDialog')), findsNothing);
    expect(changes, 1);
    expect(find.byKey(const Key('openSheet')), findsOneWidget);
  });

  testWidgets('a sheet the user closed during the save closes nothing else',
      (tester) async {
    final dao = _lunches()..saveGate = Completer<void>();
    await pumpHost(tester, dao);
    await openSheet(tester);
    await tester.tap(find.text('Chicken salad'));
    await tester.pump();
    await tester.tapAt(const Offset(220, 60)); // over the sheet
    await tester.pump();
    dao.saveGate!.complete();
    await tester.pumpAndSettle();
    expect(_photos, findsNothing);
    expect(find.byKey(const Key('openSheet')), findsOneWidget);
    expect(dao.relogs, hasLength(1));
    expect(find.text('Undo'), findsOneWidget);
  });

  testWidgets('the foods are read once the sheet is open, and take no tap '
      'until they stand', (tester) async {
    final dao = _lunches();
    await pumpHost(tester, dao);
    await tester.tap(find.byKey(const Key('openSheet')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(_photos, findsOneWidget);
    expect(dao.reads, 0, reason: 'the sheet is still on its way up');
    dao.readGate = Completer<void>();
    await tester.pumpAndSettle();
    expect(_header, findsNothing);
    expect(dao.reads, 1);
    dao.readGate!.complete();
    dao.readGate = null;
    for (var i = 0; i < 20 && _header.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(milliseconds: 60));
    // The row next to the ways to log is the first in sight.
    final bowl = find.textContaining('Rice bowl');
    await tester.tapAt(tester.getCenter(bowl));
    await tester.pumpAndSettle();
    expect(_photos, findsOneWidget);
    expect(dao.relogs, isEmpty);
    await tester.tap(bowl);
    await tester.pumpAndSettle();
    expect(dao.relogs, hasLength(1));
  });

  for (final (name, phone) in const [
    ("Android's Remove animations",
        FakeAccessibilityFeatures(disableAnimations: true)),
    ("the iPhone's Reduce Motion",
        FakeAccessibilityFeatures(reduceMotion: true)),
  ]) {
    testWidgets('$name: the foods are there at once, and take no tap for as '
        'long', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = phone;
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final dao = _lunches();
      await pumpHost(tester, dao);
      dao.readGate = Completer<void>();
      await openSheet(tester);
      dao.readGate!.complete();
      dao.readGate = null;
      for (var i = 0; i < 20 && _header.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      final salad = find.text('Chicken salad');
      final stands = tester.getRect(salad);
      await tester.tapAt(stands.center);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tapAt(stands.center);
      await tester.pumpAndSettle();
      expect(dao.relogs, isEmpty);
      expect(tester.getRect(salad), stands);
      await tester.tapAt(stands.center);
      await tester.pumpAndSettle();
      expect(dao.relogs, hasLength(1));
    });
  }

  // The sheet closes over Today, where the message stands above the + Log
  // button, which grows with the text, and the tab bar.
  for (final (locale, name, said) in const [
    ('en', 'Chicken salad', 'Logged Chicken salad · ~450 kcal'),
    (
      'en',
      'Grilled salmon with quinoa and roasted vegetables',
      'Logged Grilled salmon with quinoa and roasted vegetables · ~450 kcal',
    ),
    (
      'zh',
      '香煎三文鱼藜麦沙拉配烤时蔬和一小碗南瓜浓汤',
      '已记录「香煎三文鱼藜麦沙拉配烤时蔬和一小碗南瓜浓汤」· ~450 千卡',
    ),
  ]) {
    testWidgets("$locale: at 320 pt and the largest text the message on "
        '"$name" and its Undo are on the screen of Today, also on the way '
        'back from My usual foods', (tester) async {
      final dao = _Dao();
      for (final day in [3, 5]) {
        dao.seed(foodMeal(
            id: 0,
            date: '2026-11-0$day',
            time: '12:10 PM',
            description: name,
            items: [foodItem(name, 450)]));
      }
      final usual = await makeUsualFoods(dao, clock: _clock);
      await pumpApp(tester,
          HomeShell(services: makeServices(dao: dao, usualFoods: usual)),
          size: const Size(320, 568),
          padding: const EdgeInsets.only(top: 20),
          scale: 3.12,
          locale: Locale(locale));
      Future<void> tap(Finder what) async {
        await tester.ensureVisible(what);
        await tester.pumpAndSettle();
        // Its first letters: the middle of a long name can be off the screen.
        await tester.tapAt(tester.getTopLeft(what) + const Offset(8, 8));
        await tester.pumpAndSettle();
      }

      final log = find.byKey(const Key('addMealFab'));
      for (final onThePage in [false, true]) {
        await tester.tap(log);
        await tester.pumpAndSettle();
        if (onThePage) await tap(find.text(_usualTitle[locale]!));
        await tap(find.text(name));
        if (onThePage) {
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
        }
        expect(dao.relogs, hasLength(1));
        expect(tester.takeException(), isNull);
        final words = find.text(said).hitTestable();
        final undo = find.byType(SnackBarAction).hitTestable();
        expect(tester.getRect(words).top, greaterThanOrEqualTo(0));
        expect(tester.getRect(undo).top,
            greaterThanOrEqualTo(tester.getRect(words).bottom));
        expect(tester.getRect(undo).bottom,
            lessThan(tester.getRect(log).top));
        await tester.tap(undo);
        await tester.pumpAndSettle();
        expect(dao.relogs, isEmpty);
      }
    });
  }

  group('no usual foods in the sheet', () {
    final none = <String, (_Dao Function(), Future<void> Function(UsualFoods))>{
      'nothing at this hour': (
        () => _Dao()
          ..seed(foodMeal(id: 1, date: '2026-11-05', items: [foodItem('Oat', 1)]))
          ..seed(foodMeal(id: 2, date: '2026-11-06', items: [foodItem('Oat', 1)])),
        (_) async {},
      ),
      'all of them hidden': (
        _lunches,
        (usual) async {
          for (final m in (await usual.frequentMeals()).around) {
            await usual.hide(m);
          }
        },
      ),
    };
    none.forEach((name, state) {
      testWidgets(name, (tester) async {
        final (dao, prepare) = state;
        await prepare(await pumpHost(tester, dao()));
        await openSheet(tester);
        expect(_header, findsNothing);
        expect(find.byKey(const Key('addUsual')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('a list that cannot be read', (tester) async {
      await pumpHost(tester, _lunches()..readFails = true);
      await openSheet(tester);
      expect(_header, findsNothing);
      expect(find.byKey(const Key('addUsual')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a sheet for another day: a tap would log now', (tester) async {
      final dao = _lunches();
      await pumpHost(tester, dao, day: '2026-11-06');
      await openSheet(tester);
      expect(_header, findsNothing);
      expect(find.byKey(const Key('addUsual')), findsOneWidget);
      expect(dao.reads, 0);
    });

    testWidgets('no usual foods in the app', (tester) async {
      final dao = _lunches();
      await pumpHost(tester, dao, withUsual: false);
      await openSheet(tester);
      expect(_header, findsNothing);
      expect(dao.reads, 0);
    });
  });

  group('the sheet keeps its rows in place when the list comes late', () {
    const iPhone = TargetPlatform.iOS;
    const android = TargetPlatform.android; // its rows are 4 pt taller
    const notch = EdgeInsets.only(top: 47, bottom: 34);
    const plain = EdgeInsets.only(top: 20);
    const buttons = EdgeInsets.only(top: 24, bottom: 48);
    // How many of the two foods the sheet has room for above the ways to
    // log; null at large text, where both stand under everything else.
    for (final (platform, size, padding, scale, locale, room) in [
      (iPhone, const Size(390, 844), notch, 1.0, 'en', 2),
      (iPhone, const Size(390, 844), notch, 1.0, 'zh', 2),
      (iPhone, const Size(375, 812), notch, 1.35, 'en', 1),
      (iPhone, const Size(375, 667), plain, 1.0, 'en', 2),
      (iPhone, const Size(375, 667), plain, 1.12, 'en', 0),
      (iPhone, const Size(375, 667), plain, 1.35, 'en', 0),
      // The larger "Display Zoom" of an iPhone with a notch.
      (iPhone, const Size(320, 693), notch, 1.0, 'en', 0),
      (iPhone, const Size(320, 568), plain, 1.0, 'en', 0),
      (iPhone, const Size(320, 568), plain, 1.35, 'zh', 0),
      (android, const Size(412, 915), buttons, 1.0, 'en', 2),
      (android, const Size(360, 720), buttons, 1.0, 'en', 1),
      (android, const Size(360, 640), buttons, 1.0, 'en', 0),
      (iPhone, const Size(440, 956), notch, 1.6, 'en', null),
      (iPhone, const Size(390, 844), notch, 1.65, 'en', null),
      (iPhone, const Size(375, 667), plain, 1.6, 'en', null),
      (iPhone, const Size(375, 667), plain, 3.12, 'en', null),
      (android, const Size(320, 568), plain, 3.12, 'zh', null),
    ]) {
      testWidgets('${platform.name}, ${size.width.round()} x '
          '${size.height.round()}, text at $scale, $locale', (tester) async {
        final dao = _lunches();
        await pumpHost(tester, dao,
            size: size,
            padding: padding,
            scale: scale,
            locale: Locale(locale));
        dao.readGate = Completer<void>();
        await openSheet(tester);
        expect(_foods(tester), isEmpty);
        final photos = tester.getRect(_photos), fix = tester.getRect(_fix);
        final fixInSight = _fix.hitTestable().evaluate().length;
        if (haveIphoneFonts && scale == 1) expect(fixInSight, 1);
        void expectInPlace(String when) {
          for (final (row, before) in [(_photos, photos), (_fix, fix)]) {
            expect(tester.getRect(row),
                rectMoreOrLessEquals(before, epsilon: 0.01),
                reason: when);
          }
          // Its place is not under the end of the sheet or under a food: a
          // tap there reaches it.
          expect(_fix.hitTestable(), findsNWidgets(fixInSight), reason: when);
        }

        dao.readGate!.complete();
        for (var i = 0; i < 25; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          expectInPlace('after $i frames');
        }
        await tester.pumpAndSettle();
        expectInPlace('at the end');
        expect(tester.takeException(), isNull);
        final foods = _foods(tester);
        expect(foods, ['Chicken salad', _bowl].take(foods.length));
        final header =
            find.text(locale == 'zh' ? '这个时间常吃的' : 'Around this time');
        if (room == null) {
          expect(foods, hasLength(2));
          expect(tester.getRect(header).top, greaterThan(fix.bottom));
        } else {
          // Other fonts make the rows taller, and fewer fit.
          if (haveIphoneFonts) expect(foods, hasLength(room));
          expect(header, foods.isEmpty ? findsNothing : findsOneWidget);
          if (foods.isNotEmpty) {
            expect(tester.getRect(find.text(foods.last!)).bottom,
                lessThan(photos.top));
          }
          // A long name takes one line, as a short one does.
          if (foods.length == 2) {
            expect(tester.getSize(find.text(_bowl)).height,
                tester.getSize(find.text('Chicken salad')).height);
          }
        }
      }, variant: TargetPlatformVariant.only(platform));
    }
  });
}

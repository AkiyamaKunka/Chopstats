// The + of a day in History opens the Log sheet for that day: From recent
// photos, My usual foods, Describe and Enter manually, with the day in the
// title, and what is logged goes on that day. The day's page shows the new
// row and rings it. Today's Log button and its sheet are as they were.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart'
    show originalBytesMd5;
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/described_meals.dart';
import 'package:calorie_tracker/ui/di.dart' show recentPhotoPickerFor;
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart'
    show PhotoOutcome, PhotoOutcomeKind, PhotoPipeline;
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/history_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/usual_foods_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart';
import 'package:calorie_tracker/ui/widgets/reveal_highlight.dart';
import 'package:calorie_tracker/ui/widgets/swipe_to_delete_meal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

/// Monday 21 December 2026, 3:04 PM.
DateTime _clock() => DateTime(2026, 12, 21, 15, 4);
const _today = '2026-12-21';
const _sunday = '2026-12-20';
const _tomorrow = '2026-12-22';

const _en = Locale('en');
const _zh = Locale('zh');

Finder _key(String key) => find.byKey(Key(key));

// ─── The meals ─────────────────────────────────────────────────────────

Meal _meal(int id, String date, String name, num kcal,
        {String time = '11:50 AM', String source = MealSource.appPhoto}) =>
    foodMeal(
        id: id,
        date: date,
        time: time,
        source: source,
        description: name,
        items: [foodItem(name, kcal)]);

/// Oatmeal at breakfast, last at 11:15 AM; a latte around 3 PM.
FakeDao _usualDao() => FakeDao()
  ..seed(_meal(1, '2026-12-14', 'Oatmeal', 320, time: '10:40 AM'))
  ..seed(_meal(2, '2026-12-17', 'Oatmeal', 320, time: '11:15 AM'))
  ..seed(_meal(3, '2026-12-15', 'Latte', 190, time: '03:10 PM'))
  ..seed(_meal(4, '2026-12-16', 'Latte', 190, time: '02:55 PM'))
  ..nextId = 50;

List<Meal> _on(FakeDao dao, String date) =>
    [for (final m in dao.meals) if (m.date == date) m];

/// The app's services over [dao]: My usual foods on, and every change told
/// to the screens, as di.dart wires them.
Future<UiServices> _services(
  FakeDao dao, {
  FakeAnalyzer? analyzer,
  FakeExecutor? executor,
  FakeSettings? settings,
  FakePicker? picker,
  Future<PhotoOutcome> Function(IntakePhoto photo)? processPhoto,
  MealReveals? reveals,
  DateTime Function() clock = _clock,
}) async =>
    makeServices(
      dao: dao,
      analyzer: analyzer,
      executor: executor,
      settings: settings,
      picker: picker,
      processPhoto: processPhoto,
      mealReveals: reveals,
      usualFoods:
          await makeUsualFoods(dao, clock: clock, signal: mealsChangedSignal),
    );

// ─── The screens ───────────────────────────────────────────────────────

/// The + of a day, as app.dart hands it to History.
AddMealToDay _plus(UiServices services, {DateTime Function() now = _clock}) =>
    (context, day) => openAddFlow(context, services,
        day: day, now: now, onChanged: () async => signalMealsChanged());

/// A page with one button that opens [route] over it, as History is under
/// the page of a day.
class _Under extends StatelessWidget {
  const _Under(this.route);
  final Widget Function() route;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            key: const Key('open'),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => route())),
            child: const Text('under'),
          ),
        ),
      );
}

/// Opens the page of [date], its + wired as the app wires it unless
/// [onAddMeal] is given.
Future<void> _openDay(
  WidgetTester tester,
  UiServices services, {
  String date = _sunday,
  Locale locale = _en,
  AddMealToDay? onAddMeal,
  DateTime Function() now = _clock,
  Size size = const Size(800, 1600),
}) async {
  await pumpApp(
      tester,
      _Under(() => DayDetailScreen(
          dao: services.dao,
          date: date,
          now: now,
          described: services.describedMeals,
          onAddMeal: onAddMeal ?? _plus(services, now: now))),
      size: size,
      locale: locale);
  await tester.tap(_key('open'));
  await tester.pumpAndSettle();
}

Future<void> _tapPlus(WidgetTester tester) async {
  await tester.tap(_key('addMealToDay'));
  await tester.pumpAndSettle();
}

Future<void> _tapUsual(WidgetTester tester, String name) async {
  await tester.tap(find.descendant(
      of: find.byType(UsualFoodsScreen), matching: find.text(name)));
  await tester.pumpAndSettle();
}

/// Frames for [ms] milliseconds: a page has slid away and the ring is lit,
/// which pumpAndSettle would run to its end.
Future<void> _frames(WidgetTester tester, [int ms = 800]) async {
  for (var t = 0; t < ms; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await _frames(tester);
}

/// The meals whose row is ringed.
Set<int> _ringed(WidgetTester tester) => {
      for (final e in find.byType(RevealHighlight).evaluate())
        if (tester
            .state<RevealHighlightState>(find.byWidget(e.widget))
            .lit)
          ((e.widget as RevealHighlight).child as SwipeToDeleteMeal).meal.id,
    };

Finder _row(int id) => _key('mealRow$id');

IntakePhoto _photo(String id) => IntakePhoto(
    Uint8List.fromList(List.filled(16, 3)), id, '$id.jpg',
    capturedAt: DateTime(2026, 12, 20, 12));

/// Logs each picked photo as ramen on [date].
Future<PhotoOutcome> Function(IntakePhoto) _ramenOn(FakeDao dao, String date) =>
    (_) async {
      final id = dao.put(_meal(0, date, 'Ramen', 600, time: '12:10 PM'));
      signalMealsChanged();
      return PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged',
          mealName: 'Ramen',
          kcal: '600',
          mealId: id,
          mealDate: date,
          analysis: const {'is_food': true, 'meal_description': 'Ramen'});
    };

void main() {
  setUpAll(loadIphoneFonts);

  group('the Log sheet', () {
    /// The sheet for [day]: its title and its rows, top to bottom.
    Future<(String, List<String>)> sheet(
        WidgetTester tester, UiServices services, Locale locale, String? day,
        {DateTime Function() now = _clock}) async {
      await pumpApp(
          tester,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                key: const Key('open'),
                onPressed: () =>
                    openAddFlow(context, services, day: day, now: now),
                child: const Text('open'),
              ),
            ),
          ),
          locale: locale);
      await tester.tap(_key('open'));
      await tester.pumpAndSettle();
      final drawn = tester.widget<GroupedSheet>(find.byType(GroupedSheet));
      final named = drawn.title!;
      expect(tester.getSemantics(find.text(named)),
          isSemantics(label: named, isHeader: true));
      // The day stands on a line of its own under the title.
      final under = drawn.subtitle;
      if (under != null) {
        expect(tester.getTopLeft(find.text(under)).dy,
            greaterThan(tester.getTopLeft(find.text(named)).dy));
      }
      final title = [named, ?under].join(' · ');
      final rows = [
        for (final row in tester.widgetList<GroupedRow>(find.descendant(
            of: find.byType(BottomSheet), matching: find.byType(GroupedRow))))
          (row.key! as ValueKey<String>).value,
      ];
      await tester.pumpWidget(const SizedBox());
      return (title, rows);
    }

    const today = [
      'usualNow:latte', // usually had around this time; a tap logs it now
      'addFromPhotos',
      'addFromText',
      'addUsual',
      'addManually',
      'addLeftover',
      'addFixMeal',
    ];
    const past = ['addFromPhotos', 'addFromText', 'addUsual', 'addManually'];

    for (final (locale, plain, sunday, tomorrow, lastYear) in const [
      (
        _en,
        'Log a meal',
        'Log a meal · Sunday, Dec 20',
        'Log a meal · Tuesday, Dec 22',
        'Log a meal · Sat, Dec 20, 2025',
      ),
      (
        _zh,
        '记录一餐',
        '记录一餐 · 12月20日周日',
        '记录一餐 · 12月22日周二',
        '记录一餐 · 2025年12月20日周六',
      ),
    ]) {
      testWidgets('${locale.languageCode}: a past day is named, and has the '
          'ways that log on it; today has them all; a day to come has no '
          'photo row', (tester) async {
        final handle = tester.ensureSemantics();
        final services = await _services(_usualDao());
        Future<(String, List<String>)> of(String? day) =>
            sheet(tester, services, locale, day);
        for (final (day, title, rows) in [
          (null, plain, today),
          (_today, plain, today),
          (_sunday, sunday, past),
          ('2025-12-20', lastYear, past),
          (_tomorrow, tomorrow, past.sublist(1)),
        ]) {
          final shown = await of(day);
          expect(shown.$1, title, reason: '$day');
          expect(shown.$2, rows, reason: '$day');
        }
        handle.dispose();
      });

      testWidgets('${locale.languageCode}: at 320 pt and the largest text the '
          'day is whole and the last row is in reach', (tester) async {
        final services = await _services(_usualDao());
        await pumpApp(
            tester,
            Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  key: const Key('open'),
                  onPressed: () => openAddFlow(context, services,
                      day: '2025-12-31', now: _clock),
                  child: const Text('open'),
                ),
              ),
            ),
            size: const Size(320, 568),
            scale: 53 / 17,
            locale: locale);
        await tester.tap(_key('open'));
        await tester.pumpAndSettle();
        for (final p in tester.renderObjectList<RenderParagraph>(
            find.descendant(
                of: find.byType(BottomSheet),
                matching: find.byType(RichText)))) {
          expect(p.didExceedMaxLines, isFalse,
              reason: '"${p.text.toPlainText()}" was cut');
        }
        await tester.ensureVisible(_key('addManually'));
        await tester.pumpAndSettle();
        await tester.tap(_key('addManually'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(MealEditorScreen), findsOneWidget);
      });
    }

    testWidgets('no usual foods in this build: no row for them',
        (tester) async {
      final handle = tester.ensureSemantics();
      final services = makeServices();
      expect((await sheet(tester, services, _en, _sunday)).$2,
          ['addFromPhotos', 'addFromText', 'addManually']);
      handle.dispose();
    });

    testWidgets('a page left open past midnight: its day is yesterday by the '
        'time of the tap', (tester) async {
      final handle = tester.ensureSemantics();
      final services = await _services(_usualDao());
      final (title, rows) = await sheet(tester, services, _en, _today,
          now: () => DateTime(2026, 12, 22, 0, 5));
      expect(title, 'Log a meal · Monday, Dec 21');
      expect(rows, past);
      handle.dispose();
    });
  });

  group('My usual foods', () {
    for (final (locale, hint, said) in const [
      (
        _en,
        'Tap a food to log it on Sunday, Dec 20 with these numbers, at the '
            'time you last had it. No photo, no AI.',
        'Meal logged for Sunday, Dec 20: Oatmeal · ~320 kcal',
      ),
      (
        _zh,
        '点一下，就按这些数值记到12月20日周日，时间沿用上次的。不用拍照，也不用 AI。',
        '已记到12月20日周日：Oatmeal · ~320 千卡',
      ),
    ]) {
      testWidgets('${locale.languageCode}: one tap logs on that day, and the '
          'page and the message say which', (tester) async {
        final dao = _usualDao();
        await _openDay(tester, await _services(dao), locale: locale);
        await _tapPlus(tester);
        await tester.tap(_key('addUsual'));
        await tester.pumpAndSettle();
        expect(find.text(hint), findsOneWidget);
        await _tapUsual(tester, 'Oatmeal');
        expect(find.text(said), findsOneWidget);
        expect(tester.getCenter(find.byType(SnackBarAction)).dy,
            closeTo(tester.getCenter(find.text(said)).dy, 1),
            reason: 'Undo beside the words');
        final logged = _on(dao, _sunday).single;
        expect(logged.time, '11:15 AM', reason: 'when it was last eaten');
        expect(logged.timestamp, _clock().toIso8601String());
        expect(logged.source, MealSource.appRepeat);
        expect(logged.analysis['total_calories'], 320);
        expect(_on(dao, _today), isEmpty);
        expect(find.byType(UsualFoodsScreen), findsOneWidget,
            reason: 'the list stays, for the next food');
      });
    }

    for (final (locale, name, said) in const [
      (_en, 'Oatmeal', 'Meal logged for Sunday, Dec 20: Oatmeal · ~320 kcal'),
      (_zh, 'Oatmeal', '已记到12月20日周日：Oatmeal · ~320 千卡'),
      (
        _en,
        'Grilled salmon with quinoa and roasted vegetables',
        'Meal logged for Sunday, Dec 20: Grilled salmon with quinoa and '
            'roasted vegetables · ~320 kcal',
      ),
      (
        _zh,
        '香煎三文鱼藜麦沙拉配烤时蔬和一小碗南瓜浓汤',
        '已记到12月20日周日：香煎三文鱼藜麦沙拉配烤时蔬和一小碗南瓜浓汤 · ~320 千卡',
      ),
    ]) {
      testWidgets('${locale.languageCode}: at 320 pt and the largest text '
          'the message on "$name" and its Undo are on the screen, there and '
          'back on the day', (tester) async {
        const phone = Size(320, 568);
        final dao = FakeDao()
          ..seed(_meal(1, '2026-12-14', name, 320))
          ..seed(_meal(2, '2026-12-17', name, 320))
          ..nextId = 50;
        final services = await _services(dao);
        await pumpApp(
            tester,
            DayDetailScreen(
                dao: dao,
                date: _sunday,
                now: _clock,
                onAddMeal: _plus(services)),
            size: phone,
            scale: 53 / 17,
            locale: locale);
        await _tapPlus(tester);
        await tester.ensureVisible(_key('addUsual'));
        await tester.pumpAndSettle();
        await tester.tap(_key('addUsual'));
        await tester.pumpAndSettle();
        // Its first letters: the middle of a long name can be off the screen.
        await tester.tapAt(tester.getTopLeft(find.text(name)) +
            const Offset(8, 8));
        await tester.pumpAndSettle();

        void whole({required double above}) {
          expect(tester.takeException(), isNull);
          final words = find.text(said).hitTestable();
          final undo = find.byType(SnackBarAction).hitTestable();
          expect(undo, findsOneWidget);
          for (final part in [words, undo]) {
            final at = tester.getRect(part);
            expect(at.top, greaterThanOrEqualTo(0));
            expect(at.bottom, lessThanOrEqualTo(above));
          }
          expect(tester.getRect(undo).top,
              greaterThanOrEqualTo(tester.getRect(words).bottom),
              reason: 'Undo below the words');
          if (haveIphoneFonts) {
            expect(
                tester
                    .renderObject<RenderParagraph>(find.descendant(
                        of: words, matching: find.byType(RichText)))
                    .didExceedMaxLines,
                name != 'Oatmeal',
                reason: 'only a long name is cut');
          }
        }

        whole(above: phone.height);
        await _back(tester);
        whole(above: tester.getRect(_key('addMealToDay')).top);
        await tester.tap(find.byType(SnackBarAction).hitTestable());
        await tester.pumpAndSettle();
        expect(_on(dao, _sunday), isEmpty);
        expect(find.byType(SnackBarAction), findsNothing);
      });
    }

    testWidgets('no "Around this time": it is about now', (tester) async {
      final services = await _services(_usualDao());
      await _openDay(tester, services);
      await _tapPlus(tester);
      await tester.tap(_key('addUsual'));
      await tester.pumpAndSettle();
      expect(find.text('Around this time'), findsNothing);
      expect(find.text('More'), findsNothing);
      expect(find.text('Sunday, Dec 20'), findsOneWidget,
          reason: 'the list is headed by the day');
      expect(find.text('Latte'), findsOneWidget);
      expect(find.text('Oatmeal'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      // From Today's Log, and from today's page in History.
      for (final day in [null, _today]) {
        await pumpApp(
            tester,
            UsualFoodsScreen(
                key: UniqueKey(),
                usual: services.usualFoods!,
                day: day,
                now: _clock));
        expect(find.text('Around this time'), findsOneWidget, reason: '$day');
        expect(
            find.text('Tap a food to log it now with these numbers. No '
                'photo, no AI.'),
            findsOneWidget);
        expect(find.textContaining('Dec 21'), findsNothing);
      }
    });

    for (final (locale, empty) in const [
      (
        _en,
        'Foods you log on at least 2 of the last 90 days show up here. Keep '
            'logging as usual.',
      ),
      (_zh, '最近 90 天里至少有 2 天记过的食物会出现在这里。照常记录就好。'),
    ]) {
      testWidgets('${locale.languageCode}: no "Since yesterday", and the empty '
          'page does not promise it', (tester) async {
        final dao = FakeDao()
          ..seed(_meal(1, _sunday, 'Lamb stew', 640, time: '07:10 PM'));
        await _openDay(tester, await _services(dao),
            date: '2026-12-19', locale: locale);
        await _tapPlus(tester);
        await tester.tap(_key('addUsual'));
        await tester.pumpAndSettle();
        expect(find.text('Lamb stew'), findsNothing);
        expect(find.text(empty), findsOneWidget);
      });
    }

    for (final (locale, now) in const [
      (_en, 'Logged today at 11:50 AM'),
      (_zh, '今天 11:50 已记录'),
    ]) {
      testWidgets('${locale.languageCode}: a food logged today says so in '
          "today's list only: another day's could read as if it were on that "
          'day', (tester) async {
        final dao = _usualDao()..seed(_meal(5, _today, 'Oatmeal', 320));
        final services = await _services(dao);
        for (final (day, said) in [
          (null, true),
          (_today, true),
          (_sunday, false),
          (_tomorrow, false),
        ]) {
          await pumpApp(
              tester,
              UsualFoodsScreen(
                  key: UniqueKey(),
                  usual: services.usualFoods!,
                  day: day,
                  now: _clock),
              locale: locale);
          expect(find.text('Oatmeal'), findsOneWidget);
          expect(find.text(now), said ? findsOneWidget : findsNothing,
              reason: '$day');
        }
      });
    }

    testWidgets('on today\'s page in History a tap logs now', (tester) async {
      final dao = _usualDao();
      await _openDay(tester, await _services(dao), date: _today);
      await _tapPlus(tester);
      await tester.tap(_key('addUsual'));
      await tester.pumpAndSettle();
      await _tapUsual(tester, 'Oatmeal');
      expect(find.text('Logged Oatmeal · ~320 kcal'), findsOneWidget);
      expect(_on(dao, _today).single.time, '03:04 PM');
    });

    testWidgets("today's page has the sheet's foods of this hour: one tapped "
        'there is on the page, ringed', (tester) async {
      final dao = _usualDao();
      await _openDay(tester, await _services(dao), date: _today);
      await _tapPlus(tester);
      await tester.tap(find.text('Latte'));
      await _frames(tester);
      expect(_key('addUsual'), findsNothing, reason: 'the sheet closes');
      final logged = _on(dao, _today).single;
      expect(logged.time, '03:04 PM');
      expect(_row(logged.id), findsOneWidget);
      expect(_ringed(tester), {logged.id});
      await tester.pumpAndSettle();
    });

    testWidgets("left open past midnight on today's page: the tap logs on the "
        'day of the page, and says so', (tester) async {
      var now = DateTime(2026, 12, 21, 23, 58);
      final dao = _usualDao();
      await _openDay(tester, await _services(dao, clock: () => now),
          date: _today, now: () => now);
      await _tapPlus(tester);
      await tester.tap(_key('addUsual'));
      await tester.pumpAndSettle();
      now = DateTime(2026, 12, 22, 0, 2);
      await _tapUsual(tester, 'Oatmeal');
      expect(find.text('Meal logged for Monday, Dec 21: Oatmeal · ~320 kcal'),
          findsOneWidget);
      expect(_on(dao, _today).single.time, '11:15 AM');
      expect(_on(dao, _tomorrow), isEmpty);
    });

    testWidgets('Undo on the message, back on the day: the row is there, '
        'then it is gone', (tester) async {
      final dao = _usualDao();
      await _openDay(tester, await _services(dao));
      expect(_key('dayEmpty'), findsOneWidget);
      await _tapPlus(tester);
      await tester.tap(_key('addUsual'));
      await tester.pumpAndSettle();
      await _tapUsual(tester, 'Oatmeal');
      final id = _on(dao, _sunday).single.id;
      await _back(tester);
      expect(find.byType(UsualFoodsScreen), findsNothing);
      expect(_row(id), findsOneWidget);
      expect(_ringed(tester), {id});

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(_on(dao, _sunday), isEmpty);
      expect(_row(id), findsNothing);
      expect(_key('dayEmpty'), findsOneWidget);
    });

    // The oatmeal's clock is before the latte's, whichever comes first.
    for (final (first, last) in const [
      ('Latte', 'Oatmeal'),
      ('Oatmeal', 'Latte'),
    ]) {
      testWidgets('two foods in one visit, $last last: both are on the page, '
          'and that one is ringed', (tester) async {
        final dao = _usualDao();
        await _openDay(tester, await _services(dao));
        await _tapPlus(tester);
        await tester.tap(_key('addUsual'));
        await tester.pumpAndSettle();
        await _tapUsual(tester, first);
        await _tapUsual(tester, last);
        await _back(tester);
        final ids = {for (final m in _on(dao, _sunday)) m.title: m.id};
        expect(ids.keys, {first, last});
        for (final id in ids.values) {
          expect(_row(id), findsOneWidget);
        }
        expect(_ringed(tester), {ids[last]});
      });
    }

    testWidgets('"Log it again?" is about that day, and names it',
        (tester) async {
      final dao = _usualDao()
        // Half an hour ago, today: no reason to ask about Sunday.
        ..seed(_meal(5, _today, 'Latte', 190, time: '02:34 PM'))
        // Sunday's, far from any clock of the oatmeal's.
        ..seed(_meal(6, _sunday, 'Blueberry oatmeal', 300, time: '10:05 PM'));
      await _openDay(tester, await _services(dao));
      await _tapPlus(tester);
      await tester.tap(_key('addUsual'));
      await tester.pumpAndSettle();
      await _tapUsual(tester, 'Oatmeal');
      expect(find.text('Log it again?'), findsOneWidget);
      expect(
          find.descendant(
              of: _key('usualAgainDialog'),
              matching: find.textContaining('Sunday, Dec 20')),
          findsOneWidget);
      expect(find.textContaining('You logged Blueberry oatmeal at 10:05 PM.'),
          findsOneWidget);
      await tester.tap(_key('usualAgainCancel'));
      await tester.pumpAndSettle();
      expect(_on(dao, _sunday), hasLength(1));

      await _tapUsual(tester, 'Latte');
      expect(find.text('Log it again?'), findsNothing);
      expect(_on(dao, _sunday).map((m) => m.title), contains('Latte'));
    });
  });

  group('the other ways', () {
    testWidgets('Describe: the page says the day, the meal is logged on it, '
        'and only the words typed are sent', (tester) async {
      final dao = _usualDao();
      final answer = Completer<void>();
      final executor = FakeExecutor()..onDescribe = () => answer.future;
      await _openDay(tester, await _services(dao, executor: executor));
      await _tapPlus(tester);
      await tester.tap(_key('addFromText'));
      await tester.pumpAndSettle();
      expect(find.text('Will be logged on Sunday, Dec 20.'), findsOneWidget);
      await tester.enterText(_key('addTextField'), 'a bowl of noodles');
      await tester.tap(_key('addTextSend'));
      await _frames(tester);
      expect(executor.describedTexts, ['a bowl of noodles']);
      expect(executor.handledTexts, isEmpty);
      expect(find.byType(AddTextScreen), findsNothing);
      expect(find.text('a bowl of noodles'), findsOneWidget);
      expect(find.text('Estimating…'), findsOneWidget);
      expect(_key('dayEmpty'), findsNothing, reason: 'a meal is on its way');
      answer.complete();
      await _frames(tester);
      final saved = _on(dao, _sunday).single;
      expect(saved.source, MealSource.manualText);
      expect(saved.analysis['meal_description'], 'Beef noodle soup');
      // Its card is on the page, and its row leads there for a moment.
      expect(_row(saved.id), findsOneWidget);
      expect(_ringed(tester), isEmpty);
      await tester.tap(_key('describedRow'));
      await _frames(tester);
      expect(_ringed(tester), {saved.id});
      await tester.pump(DescribedMeals.loggedFor);
      await tester.pumpAndSettle();
      expect(_key('describedRow'), findsNothing);
    });

    testWidgets('Describe: a meal the AI service refused has Fix on the page '
        'of its day, as on Today', (tester) async {
      final dao = _usualDao();
      final executor = FakeExecutor()
        ..nextDescribe = const DescribeOutcome(
            error: '⚠️ The key was refused.', help: DescribeHelp.settings);
      final settings = FakeSettings();
      final services =
          await _services(dao, executor: executor, settings: settings);
      var opened = 0;
      await pumpApp(
          tester,
          HistoryScreen(
              dao: dao,
              clock: _clock,
              described: services.describedMeals,
              onOpenAiProvider: () {
                opened++;
                settings.apiKey = 'another-key';
              }),
          size: const Size(800, 1600));
      await tester.tap(find.byKey(const Key('historyDay$_sunday')));
      await tester.pumpAndSettle();
      services.describedMeals!.add('a bowl of noodles', day: _sunday);
      await _frames(tester);
      expect(_key('describedFix'), findsOneWidget);
      executor.nextDescribe = FakeExecutor().nextDescribe;
      await tester.tap(_key('describedFix'));
      await _frames(tester);
      expect(opened, 1);
      expect(_on(dao, _sunday).single.title, 'Beef noodle soup');
      await tester.pump(DescribedMeals.loggedFor);
      await tester.pumpAndSettle();
    });

    testWidgets('Describe from the end of a long day: the page goes to the '
        'row; one for another day leaves it where it is', (tester) async {
      final dao = _usualDao();
      for (var i = 0; i < 12; i++) {
        dao.seed(_meal(60 + i, _sunday, 'Snack $i', 100 + i));
      }
      final answer = Completer<void>();
      final services = await _services(dao,
          executor: FakeExecutor()..onDescribe = () => answer.future);
      await _openDay(tester, services, size: const Size(390, 844));
      final list = tester
          .state<ScrollableState>(find.descendant(
              of: find.byType(DayDetailScreen),
              matching: find.byType(Scrollable)))
          .position;
      list.jumpTo(list.maxScrollExtent);
      await tester.pump();
      final end = list.pixels;
      expect(end, greaterThan(400), reason: 'premise');
      services.describedMeals!.add('eggs', day: _today);
      await _frames(tester);
      expect(list.pixels, end);

      await _tapPlus(tester);
      await tester.tap(_key('addFromText'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('addTextField'), 'a bowl of noodles');
      await tester.tap(_key('addTextSend'));
      await _frames(tester);
      expect(find.byType(AddTextScreen), findsNothing);
      expect(find.text('a bowl of noodles').hitTestable(), findsOneWidget);
      expect(_key('describedStatus').hitTestable(), findsOneWidget);
      answer.complete();
      await _frames(tester);
      await tester.pump(DescribedMeals.loggedFor);
      await tester.pumpAndSettle();
      expect(_on(dao, _sunday), hasLength(13));
    });

    testWidgets('Describe asks for the AI consent as before, and sends '
        'nothing without it', (tester) async {
      final dao = _usualDao();
      final executor = FakeExecutor();
      await _openDay(
          tester,
          await _services(dao,
              executor: executor, settings: FakeSettings()..aiConsent = {}));
      await _tapPlus(tester);
      await tester.tap(_key('addFromText'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('addTextField'), 'a bowl of noodles');
      await tester.tap(_key('addTextSend'));
      await tester.pumpAndSettle();
      expect(_key('aiConsentDialog'), findsOneWidget);
      expect(executor.describedTexts, isEmpty);
    });

    testWidgets('Enter manually: the blank editor on that day',
        (tester) async {
      final dao = _usualDao();
      await _openDay(tester, await _services(dao));
      await _tapPlus(tester);
      await tester.tap(_key('addManually'));
      await tester.pumpAndSettle();
      expect(find.text('Add meal'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Dec 20'), findsOneWidget);
      await tester.enterText(_key('editorDescription'), 'Dumplings');
      await tester.enterText(_key('editorCalories'), '480');
      await tester.tap(_key('saveMealButton'));
      await _frames(tester);
      final saved = _on(dao, _sunday).single;
      expect((saved.time, saved.source), ('03:04 PM', MealSource.appManual));
      expect(_row(saved.id), findsOneWidget);
      expect(_ringed(tester), {saved.id});
    });

    testWidgets('From recent photos: the photo screen is told the day; a '
        'photo of that day is on its page, ringed there', (tester) async {
      final dao = _usualDao();
      final reveals = MealReveals();
      await _openDay(
          tester,
          await _services(dao,
              reveals: reveals,
              picker: FakePicker()..photos = [_photo('a0')],
              processPhoto: _ramenOn(dao, _sunday)));
      await _tapPlus(tester);
      await tester.tap(_key('addFromPhotos'));
      await tester.pumpAndSettle();
      expect(tester.widget<AddPhotoScreen>(find.byType(AddPhotoScreen)).day,
          _sunday);
      await tester.tap(_key('recentPhoto0'));
      await tester.pumpAndSettle();
      await tester.tap(_key('mealResultDone'));
      await _frames(tester);
      expect(find.byType(AddPhotoScreen), findsNothing);
      final id = _on(dao, _sunday).single.id;
      expect(_ringed(tester), {id});
      expect(reveals.waiting, isNull,
          reason: 'the page is open already: nothing to go to');
    });

    testWidgets("a photo taken for the leftovers of that day's meal: the page "
        'stays, and rings that meal', (tester) async {
      final soup = _meal(6, _sunday, 'Soup', 400);
      final dao = _usualDao()
        ..seed(soup)
        ..seed(_meal(7, _sunday, 'Rice', 200));
      final reveals = MealReveals();
      await _openDay(
          tester,
          await _services(dao,
              reveals: reveals,
              picker: FakePicker()..photos = [_photo('a0')],
              processPhoto: (_) async => PhotoOutcome(
                  PhotoOutcomeKind.leftoverApplied, 'Leftovers deducted',
                  mealName: 'Soup',
                  kcal: '200',
                  mealId: 6,
                  mealDate: _sunday,
                  previousAnalysis: soup.analysis,
                  analysis: {...soup.analysis, 'total_calories': 200})));
      final page = tester.state(find.byType(DayDetailScreen));
      await _tapPlus(tester);
      await tester.tap(_key('addFromPhotos'));
      await tester.pumpAndSettle();
      await tester.tap(_key('recentPhoto0'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await _frames(tester);
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(reveals.waiting, isNull,
          reason: 'the app would close this page and what is under it');
      expect(tester.state(find.byType(DayDetailScreen)), same(page));
      expect(_ringed(tester), {6});
    });

    // The automatic scan logs a photo of the same day meanwhile, under an id
    // above the user's.
    for (final way in ['a usual food', 'a photo', 'nothing']) {
      testWidgets('$way logged while the scan logs another meal of that day: '
          "the ring is on the user's", (tester) async {
        final dao = _usualDao();
        void scan() {
          dao.seed(_meal(900, _sunday, 'Bagel', 250, time: '12:40 PM'));
          signalMealsChanged();
        }

        await _openDay(
            tester,
            await _services(dao,
                picker: FakePicker()..photos = [_photo('a0')],
                processPhoto: _ramenOn(dao, _sunday)));
        await _tapPlus(tester);
        await tester
            .tap(_key(way == 'a photo' ? 'addFromPhotos' : 'addUsual'));
        await tester.pumpAndSettle();
        if (way == 'a photo') {
          await tester.tap(_key('recentPhoto0'));
          await tester.pumpAndSettle();
          scan();
          await tester.tap(_key('mealResultDone'));
          await _frames(tester);
        } else {
          if (way == 'a usual food') await _tapUsual(tester, 'Oatmeal');
          scan();
          await _back(tester);
        }
        expect(_row(900), findsOneWidget);
        expect(_ringed(tester), {
          for (final m in _on(dao, _sunday))
            if (m.id != 900) m.id,
        });
        expect(_on(dao, _sunday), hasLength(way == 'nothing' ? 1 : 2));
      });
    }

    testWidgets('a photo of another day keeps its own day, and the app goes '
        'there', (tester) async {
      final dao = _usualDao();
      final reveals = MealReveals();
      await _openDay(
          tester,
          await _services(dao,
              reveals: reveals,
              picker: FakePicker()..photos = [_photo('a0')],
              processPhoto: _ramenOn(dao, '2026-12-19')));
      await _tapPlus(tester);
      await tester.tap(_key('addFromPhotos'));
      await tester.pumpAndSettle();
      await tester.tap(_key('recentPhoto0'));
      await tester.pumpAndSettle();
      await tester.tap(_key('mealResultDone'));
      await _frames(tester);
      expect(_on(dao, _sunday), isEmpty);
      expect(reveals.waiting, MealReveal(_on(dao, '2026-12-19').single.id));
      expect(_ringed(tester), isEmpty);
    });

    testWidgets("a photo's meal moved to another day over its answer: the "
        'app goes to that day', (tester) async {
      final dao = _usualDao();
      final reveals = MealReveals();
      await _openDay(
          tester,
          await _services(dao,
              reveals: reveals,
              picker: FakePicker()..photos = [_photo('a0')],
              processPhoto: _ramenOn(dao, _sunday)));
      await _tapPlus(tester);
      await tester.tap(_key('addFromPhotos'));
      await tester.pumpAndSettle();
      await tester.tap(_key('recentPhoto0'));
      await tester.pumpAndSettle();
      await tester.tap(_key('mealResultEdit'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('editorDateButton'));
      await tester.tap(_key('editorDateButton'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(DatePickerDialog), matching: find.text('19')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(_key('saveMealButton'));
      await _frames(tester);
      expect(_on(dao, _sunday), isEmpty);
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(reveals.waiting, MealReveal(_on(dao, '2026-12-19').single.id));
    });

    testWidgets('left while a photo is analyzed: its meal is on the page once '
        'it is logged', (tester) async {
      final dao = _usualDao();
      final gate = Completer<void>();
      final log = _ramenOn(dao, _sunday);
      await _openDay(
          tester,
          await _services(dao,
              picker: FakePicker()..photos = [_photo('a0')],
              processPhoto: (photo) async {
                await gate.future;
                return log(photo);
              }));
      await _tapPlus(tester);
      await tester.tap(_key('addFromPhotos'));
      await tester.pumpAndSettle();
      await tester.tap(_key('recentPhoto0'));
      await _frames(tester, 200);
      await _back(tester);
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(_key('dayEmpty'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(_row(_on(dao, _sunday).single.id), findsOneWidget);
    });
  });

  group("the day's page", () {
    testWidgets('its + is handed the page and its day; with nothing logged, '
        'nothing is ringed', (tester) async {
      final dao = _usualDao()..seed(_meal(6, _sunday, 'Soup', 200));
      final asked = <String>[];
      await _openDay(tester, await _services(dao),
          onAddMeal: (context, day) async {
        expect(context, tester.element(find.byType(DayDetailScreen)));
        asked.add(day);
        return const [];
      });
      await tester.tap(_key('addMealToDay'));
      await _frames(tester);
      expect(asked, [_sunday]);
      expect(_row(6), findsOneWidget);
      expect(_ringed(tester), isEmpty);
    });

    testWidgets('a meal logged there meanwhile is ringed among the others, '
        'far down the page', (tester) async {
      final dao = _usualDao();
      for (var i = 0; i < 14; i++) {
        dao.seed(_meal(10 + i, _sunday, 'Snack $i', 100,
            time: '${(1 + i ~/ 2).toString().padLeft(2, '0')}:'
                '${i.isEven ? '05' : '35'} AM'));
      }
      late int added;
      await _openDay(tester, await _services(dao), onAddMeal: (_, day) async {
        added = dao.put(_meal(0, day, 'Late supper', 700, time: '11:40 PM'));
        return [added];
      });
      tester.view.physicalSize = const Size(390, 700);
      await tester.pumpAndSettle();
      expect(_row(23).hitTestable(), findsNothing, reason: 'a long page');
      await tester.tap(_key('addMealToDay'));
      await _frames(tester);
      expect(_ringed(tester), {added});
      final row = tester.getRect(_row(added));
      expect(row.top, greaterThanOrEqualTo(0));
      expect(row.bottom, lessThanOrEqualTo(700));
    });

    testWidgets('tapped before its meals are read: they are not taken for '
        'new ones', (tester) async {
      final dao = _SlowDao()..seed(_meal(6, _sunday, 'Soup', 200));
      final back = Completer<List<int>>();
      final services = await _services(dao);
      await pumpApp(
          tester,
          DayDetailScreen(
              dao: dao,
              date: _sunday,
              now: _clock,
              onAddMeal: (_, _) => back.future),
          settle: false);
      expect(services, isNotNull);
      await tester.tap(_key('addMealToDay'));
      dao.gate.complete();
      await tester.pumpAndSettle();
      back.complete(const []);
      await _frames(tester);
      expect(_row(6), findsOneWidget);
      expect(_ringed(tester), isEmpty);
    });

    for (final fails in [false, true]) {
      testWidgets('a slow read that ${fails ? 'fails' : 'ends'} after a newer '
          'one shows nothing', (tester) async {
        final dao = _SlowDao()..seed(_meal(6, _sunday, 'Soup', 200));
        dao.gate.complete();
        await pumpApp(
            tester, DayDetailScreen(dao: dao, date: _sunday, now: _clock));
        expect(_row(6), findsOneWidget);

        final slow = dao.gate = Completer<void>();
        signalMealsChanged(); // reads the soup alone, and is slow
        await tester.pump();
        dao
          ..gate = (Completer<void>()..complete())
          ..seed(_meal(7, _sunday, 'Rice', 300));
        signalMealsChanged();
        await tester.pumpAndSettle();
        expect(_row(7), findsOneWidget);
        fails ? slow.completeError(StateError('busy')) : slow.complete();
        await tester.pumpAndSettle();
        expect(_row(7), findsOneWidget);
      });
    }

    testWidgets('closed while the user was adding: nothing happens to it',
        (tester) async {
      final dao = _SlowDao()..gate.complete();
      final done = Completer<List<int>>();
      await _openDay(tester, await _services(dao),
          onAddMeal: (_, _) => done.future);
      await tester.tap(_key('addMealToDay'));
      await tester.pump();
      await _back(tester);
      expect(find.byType(DayDetailScreen), findsNothing);
      final reads = dao.reads;
      signalMealsChanged();
      done.complete(const []);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(dao.reads, reads, reason: 'nobody looks at the day any more');
    });

    for (final stored in const ['2026-02-30', 'sometime']) {
      testWidgets('a stored day that is no date ($stored): the editor alone, '
          'which asks for a real one', (tester) async {
        var asked = 0;
        await _openDay(tester, await _services(_usualDao()),
            date: stored, onAddMeal: (_, _) async => [asked++]);
        await _tapPlus(tester);
        expect(asked, 0);
        expect(
            tester
                .widget<MealEditorScreen>(find.byType(MealEditorScreen))
                .initialDate,
            stored);
      });
    }
  });

  group('from History', () {
    Future<void> openHistory(WidgetTester tester, UiServices services) async {
      await pumpApp(
          tester,
          Scaffold(
              body: HistoryScreen(
                  dao: services.dao,
                  clock: _clock,
                  onAddMeal: _plus(services))),
          size: const Size(800, 4000));
    }

    /// Oatmeal through the + of the page on screen, then back on it.
    Future<void> addOatmeal(WidgetTester tester, String day) async {
      await _tapPlus(tester);
      expect(
          find.descendant(
              of: find.byType(GroupedSheet), matching: find.text(day)),
          findsOneWidget);
      await tester.tap(_key('addUsual'));
      await tester.pumpAndSettle();
      await _tapUsual(tester, 'Oatmeal');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(DayDetailScreen), findsOneWidget);
      expect(find.text('Oatmeal'), findsWidgets);
    }

    testWidgets('a day without meals, and the list says what it has now',
        (tester) async {
      final dao = _usualDao();
      final services = await _services(dao);
      await openHistory(tester, services);
      final row = _key('historyDay2026-12-18');
      expect(find.descendant(of: row, matching: find.text('no meals logged')),
          findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();
      final told = mealsChangedSignal.value;
      await addOatmeal(tester, 'Friday, Dec 18');
      expect(_on(dao, '2026-12-18').single.title, 'Oatmeal');
      expect(mealsChangedSignal.value, greaterThan(told),
          reason: 'Today and the backup are told');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text('~320 kcal')),
          findsOneWidget);
    });

    testWidgets("a day of a week's or month's page, and Back is that page",
        (tester) async {
      for (final (range, first, bar, title) in const [
        ('90', '2026-11-05', 4, 'Dec 1 – Dec 7'),
        ('All', '2026-03-05', 9, 'December 2026'),
      ]) {
        final dao = _usualDao()..seed(_meal(30, first, 'First', 500));
        await openHistory(tester, await _services(dao));
        await tester.tap(_key('historyRange$range'));
        await tester.pumpAndSettle();
        final chart = tester.getRect(_key('calorieTrendChart'));
        final bars = range == '90' ? 7 : 10;
        await tester.tapAt(Offset(
            chart.left + chart.width / bars * (bar + 0.5), chart.center.dy));
        await tester.pumpAndSettle();
        // Ten bars are narrower than a finger: the first tap reads one.
        if (range == 'All') {
          await tester.tap(_key('historyChosen'));
          await tester.pumpAndSettle();
        }
        final onPeriod = find.descendant(
            of: find.byType(SliverAppBar), matching: find.text(title));
        expect(onPeriod, findsWidgets, reason: range);
        await tester.tap(_key('historyDay2026-12-03'));
        await tester.pumpAndSettle();
        await addOatmeal(tester, 'Thursday, Dec 3');
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(onPeriod, findsWidgets, reason: range);
        expect(
            find.descendant(
                of: _key('historyDay2026-12-03'),
                matching: find.text('~320 kcal')),
            findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  // The shell itself, on the phone's clock.
  group('in the app', () {
    String daysAgo(int days) {
      final now = DateTime.now();
      return isoDate(DateTime(now.year, now.month, now.day - days));
    }

    /// Two usual oatmeals and a soup on yesterday.
    FakeDao dao() => FakeDao()
      ..seed(_meal(1, daysAgo(3), 'Oatmeal', 320, time: '10:40 AM'))
      ..seed(_meal(2, daysAgo(5), 'Oatmeal', 320, time: '11:15 AM'))
      ..seed(_meal(3, daysAgo(1), 'Soup', 200))
      ..nextId = 50;

    Future<void> pumpShell(
        WidgetTester tester, FakeDao dao, MealReveals reveals,
        {FakePicker? picker,
        FakeAnalyzer? analyzer,
        Future<PhotoOutcome> Function(IntakePhoto photo)?
            processPhoto}) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(CalorieTrackerApp(
          services: await _services(dao,
              analyzer: analyzer,
              settings: FakeSettings()..mealLogged = true,
              picker: picker ?? (FakePicker()..photos = [_photo('a0')]),
              processPhoto: processPhoto,
              reveals: reveals,
              clock: DateTime.now)));
      await tester.pumpAndSettle();
    }

    Future<void> tapTab(WidgetTester tester, String name) async {
      await tester.tap(find.descendant(
          of: find.byType(NavigationBar), matching: find.text(name)));
      await tester.pumpAndSettle();
    }

    testWidgets("yesterday's + from History, and from the day the app opens "
        'for a meal of it (a card tapped, View)', (tester) async {
      final meals = dao();
      final reveals = MealReveals();
      await pumpShell(tester, meals, reveals);
      Future<void> logOatmeal() async {
        await _tapPlus(tester);
        expect(
            tester.widget<GroupedSheet>(find.byType(GroupedSheet)).subtitle,
            isNotNull);
        expect(_key('addFixMeal'), findsNothing);
        await tester.tap(_key('addUsual'));
        await tester.pumpAndSettle();
        await _tapUsual(tester, 'Oatmeal');
      }

      await tapTab(tester, 'History');
      await tester.tap(_key('historyDay${daysAgo(1)}'));
      await tester.pumpAndSettle();
      await logOatmeal();
      expect(_on(meals, daysAgo(1)).last.time, '10:40 AM');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tapTab(tester, 'Today');
      reveals.request(const MealReveal(3));
      await tester.pumpAndSettle();
      expect(tester.widget<DayDetailScreen>(find.byType(DayDetailScreen)).date,
          daysAgo(1));
      await logOatmeal();
      await tester.tap(_key('usualAgainConfirm'));
      await tester.pumpAndSettle();
      expect(_on(meals, daysAgo(1)), hasLength(3));
      expect(_on(meals, isoDate(DateTime.now())), isEmpty);
    });

    testWidgets('a meal typed in there: the other screens are told',
        (tester) async {
      final meals = dao();
      await pumpShell(tester, meals, MealReveals());
      await tapTab(tester, 'History');
      await tester.tap(_key('historyDay${daysAgo(1)}'));
      await tester.pumpAndSettle();
      await _tapPlus(tester);
      final told = mealsChangedSignal.value;
      await tester.tap(_key('addManually'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('editorDescription'), 'Dumplings');
      await tester.enterText(_key('editorCalories'), '480');
      await tester.tap(_key('saveMealButton'));
      await tester.pumpAndSettle();
      expect(_on(meals, daysAgo(1)).last.title, 'Dumplings');
      expect(find.byType(DayDetailScreen), findsOneWidget);
      expect(mealsChangedSignal.value, greaterThan(told));
    });

    testWidgets('a photo of another day than the page: the app opens that '
        'day, the meal ringed', (tester) async {
      final meals = dao();
      await pumpShell(tester, meals, MealReveals(),
          processPhoto: _ramenOn(meals, daysAgo(2)));
      await tapTab(tester, 'History');
      await tester.tap(_key('historyDay${daysAgo(1)}'));
      await tester.pumpAndSettle();
      await _tapPlus(tester);
      await tester.tap(_key('addFromPhotos'));
      await tester.pumpAndSettle();
      await tester.tap(_key('recentPhoto0'));
      await tester.pumpAndSettle();
      await tester.tap(_key('mealResultDone'));
      await _frames(tester, 1200);
      expect(tester.widget<DayDetailScreen>(find.byType(DayDetailScreen)).date,
          daysAgo(2));
      expect(_ringed(tester), {_on(meals, daysAgo(2)).single.id});
    });

    // The app's own picker, pipeline and dating rule. Days ago: the page's
    // day, the photo's (null: it has no date), and where its meal goes when
    // the AI logs it and when the user types it in.
    for (final (what, page, taken, logged, typed) in const [
      ('taken days before the page', 3, 5, 5, 5),
      ('taken on the day of the page, long ago', 60, 60, 60, 60),
      ('with no date', 3, null, 3, 3),
      ('of another day, long ago', 60, 61, 0, 60),
    ]) {
      /// Picks the photo from the + of the page.
      Future<FakeDao> pick(WidgetTester tester, AnalysisOutcome answer) async {
        final meals = dao()..seed(_meal(9, daysAgo(page), 'Toast', 150));
        final analyzer = FakeAnalyzer()..nextPhotoOutcome = answer;
        final reveals = MealReveals();
        final now = DateTime.now();
        await pumpShell(tester, meals, reveals,
            analyzer: analyzer,
            picker: taken == null
                ? (FakePicker()
                  ..photos = [
                    IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a0',
                        'mmexport.jpg')
                  ])
                : _AppPicker(_OnePhoto(
                    DateTime(now.year, now.month, now.day - taken, 12, 30))),
            processPhoto: PhotoPipeline(
                    dao: meals,
                    analyzer: analyzer,
                    hasher: (bytes) async => originalBytesMd5(bytes),
                    thumbnailer: (_) async => null)
                .process);
        reveals.request(const MealReveal(9));
        await tester.pumpAndSettle();
        await _tapPlus(tester);
        await tester.tap(_key('addFromPhotos'));
        await tester.pumpAndSettle();
        await tester.tap(_key('recentPhoto0'));
        await tester.pumpAndSettle();
        return meals;
      }

      testWidgets('a photo $what: the day its meal goes on, and the page then '
          'on the screen', (tester) async {
        final meals = await pick(
            tester,
            const AnalysisOutcome(
                isFood: true,
                analysis: {
                  'is_food': true,
                  'meal_description': 'Ramen',
                  'total_calories': 600,
                  'food_items': [
                    {'name': 'Ramen', 'estimated_calories': 600}
                  ],
                },
                wall: Duration.zero));
        final ramen = meals.meals.singleWhere((m) => m.title == 'Ramen');
        expect(ramen.date, daysAgo(logged));
        if (logged == taken) expect(ramen.time, '12:30 PM');
        expect(_key('mealResultNote'),
            logged == 0 ? findsOneWidget : findsNothing,
            reason: 'only a meal logged for today says why');
        await tester.tap(_key('mealResultDone'));
        await _frames(tester, 1200);
        final day = find.byType(DayDetailScreen);
        if (logged == 0) {
          expect(day, findsNothing);
        } else {
          expect(tester.widget<DayDetailScreen>(day).date, daysAgo(logged));
        }
        expect(_ringed(tester), {ramen.id});
        await tester.pumpAndSettle();
      });

      testWidgets('a photo $what that the AI refuses: the day of the meal '
          'typed in for it', (tester) async {
        final meals = await pick(
            tester,
            const AnalysisOutcome(
                isFood: false,
                analysis: {'is_food': false, 'not_food_reason': 'a drink'},
                wall: Duration.zero));
        await tester.tap(_key('logManuallyButton'));
        await tester.pumpAndSettle();
        await tester.enterText(_key('editorDescription'), 'Ramen');
        await tester.enterText(_key('editorCalories'), '600');
        await tester.tap(_key('saveMealButton'));
        // The save makes the meal's thumbnail from the photo: real decoding.
        for (var i = 0;
            i < 200 && find.byType(MealEditorScreen).evaluate().isNotEmpty;
            i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();
        expect(meals.meals.singleWhere((m) => m.title == 'Ramen').date,
            daysAgo(typed));
      });
    }

    testWidgets("Today's Log button opens the whole sheet, and logs now",
        (tester) async {
      final meals = dao();
      await pumpShell(tester, meals, MealReveals());
      await tester.tap(_key('addMealFab'));
      await tester.pumpAndSettle();
      final l = lookupAppLocalizations(_en);
      expect(find.text(l.addSheetTitle), findsOneWidget);
      expect(_key('addLeftover'), findsOneWidget);
      expect(_key('addFixMeal'), findsOneWidget);
      await tester.tap(_key('addUsual'));
      await tester.pumpAndSettle();
      await _tapUsual(tester, 'Oatmeal');
      expect(find.text('Logged Oatmeal · ~320 kcal'), findsOneWidget);
      expect(_on(meals, isoDate(DateTime.now())), hasLength(1));
    });
  });
}

/// The app's own picker (di.dart) where the tests hand in a fake one.
class _AppPicker extends FakePicker {
  _AppPicker(PhotoLibrary library) : _picker = recentPhotoPickerFor(library);
  final RecentPhotoPicker _picker;

  @override
  Future<List<RecentAsset>> recentAssets({int limit = 30}) =>
      _picker.recentAssets(limit: limit);
  @override
  Future<Uint8List?> thumbnail(String assetId) => _picker.thumbnail(assetId);
  @override
  Future<IntakePhoto?> loadOriginal(RecentAsset asset) =>
      _picker.loadOriginal(asset);
}

/// A phone's library that holds one photo, and that photo.
class _OnePhoto implements PhotoLibrary, LibraryAsset {
  _OnePhoto(this.createDateTime);

  @override
  final DateTime createDateTime;
  @override
  String get id => 'a0';
  @override
  Future<String> fileName() async => 'IMG_0001.HEIC';
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<bool> hasFullAccess() async => true;
  @override
  Future<List<LibraryAsset>> recentImages(int limit) async => [this];
  @override
  Future<Uint8List?> originBytesByAssetId(String assetId) async =>
      Uint8List.fromList(List.filled(32, 9));
  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId,
          {int size = 160}) async =>
      null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A read of a day answers what the log held when it was asked, once the
/// [gate] of that moment is open; it fails if the gate does.
class _SlowDao extends FakeDao {
  Completer<void> gate = Completer<void>();
  int reads = 0;

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) async {
    reads++;
    final opens = gate.future;
    final meals = await super.mealsBetween(startDate, endDate);
    await opens;
    return meals;
  }
}

extension on Meal {
  String get title => analysis['meal_description'] as String;
}

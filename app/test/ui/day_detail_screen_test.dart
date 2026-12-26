// Day detail (ui-5, L4): a day that fails to load says one translated
// sentence with Retry, as Today, History and Body do. The exception's text
// (English, and sqflite's carries the statement and its arguments) is for
// the debug log only; it was printed on the page.
//
// Its title names the day, and the year of one that is not this year's:
// History opens every day ever logged.
//
// Its total is in big type: at large text a line has no room for the number
// and its unit, and the unit then goes under the number. In Chinese the two
// were held together, and the line was cut inside 千卡.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/widgets/macro_chart.dart'
    show MacroBreakdownBar;
import 'package:calorie_tracker/ui/unit_text.dart' show wordJoiner;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

const _day = '2026-12-10';

/// sqflite's text for a locked database, statement and arguments included.
class _Locked implements Exception {
  const _Locked();

  @override
  String toString() => "DatabaseException(database is locked (code 5)) "
      "sql 'SELECT * FROM meals WHERE chat_id = ? AND date >= ? AND "
      "date <= ?' args [0, $_day, $_day]";
}

class _FailingDao extends FakeDao {
  bool fail = true;

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) async {
    if (fail) throw const _Locked();
    return super.mealsBetween(startDate, endDate);
  }
}

/// What [paragraph] draws, line by line, without its word joiners.
List<String> _lines(RenderParagraph paragraph) {
  final drawn = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final painter = TextPainter(
      text: paragraph.text,
      textDirection: paragraph.textDirection,
      textScaler: paragraph.textScaler,
      locale: paragraph.locale)
    ..layout(maxWidth: paragraph.constraints.maxWidth);
  try {
    final lines = <String>[];
    for (var at = 0; at < drawn.length;) {
      final end = painter.getLineBoundary(TextPosition(offset: at)).end;
      lines.add(drawn.substring(at, end).replaceAll(wordJoiner, '').trim());
      at = end;
    }
    return lines;
  } finally {
    painter.dispose();
  }
}

void main() {
  setUpAll(loadIphoneFonts);

  group('the title', () {
    final title =
        find.descendant(of: find.byType(AppBar), matching: find.byType(Text));

    /// The title of [date]'s page at [now].
    Future<String?> titleOf(WidgetTester tester, String date, DateTime now,
        {required String lang, double scale = 1}) async {
      await pumpApp(
          tester,
          DayDetailScreen(
              key: UniqueKey(), dao: FakeDao(), date: date, now: () => now),
          size: const Size(320, 568),
          locale: Locale(lang),
          scale: scale);
      return tester.widget<Text>(title).data;
    }

    for (final (lang, days) in const [
      (
        'en',
        (
          lastYear: 'Sat, Dec 20, 2025',
          lastNight: 'Thu, Dec 31, 2026',
          nextYear: 'Fri, Jan 1, 2027',
          thisYear: 'Thursday, Jan 1',
          today: 'Today',
        )
      ),
      (
        'zh',
        (
          lastYear: '2025年12月20日周六',
          lastNight: '2026年12月31日周四',
          nextYear: '2027年1月1日周五',
          thisYear: '1月1日周四',
          today: '今天',
        )
      ),
    ]) {
      testWidgets('$lang: a day of another year has its year', (tester) async {
        Future<String?> at(DateTime now, String date) =>
            titleOf(tester, date, now, lang: lang);
        expect(await at(DateTime(2026, 12, 21, 15), '2025-12-20'),
            days.lastYear);
        expect(await at(DateTime(2027, 1, 1, 0, 5), '2026-12-31'),
            days.lastNight,
            reason: 'yesterday, and last year');
        final eve = DateTime(2026, 12, 31, 23, 55);
        expect(await at(eve, '2027-01-01'), days.nextYear,
            reason: 'tomorrow, and next year');
        expect(await at(eve, '2026-01-01'), days.thisYear);
        expect(await at(eve, '2026-12-31'), days.today);
        for (final stored in const ['2025-02-30', '2025-3-9', 'sometime']) {
          expect(await at(eve, stored), stored,
              reason: 'no date: as it is stored');
        }
      });

      testWidgets('$lang: it is whole at 320 pt and the largest text',
          (tester) async {
        // As long as they come: a Wednesday, two digits of month and day.
        final shown = await titleOf(tester, '2026-12-30', DateTime(2027, 1, 1),
            lang: lang, scale: 3.1);
        expect(shown, lang == 'en' ? 'Wed, Dec 30, 2026' : '2026年12月30日周三');
        final text = tester.renderObject<RenderParagraph>(
            find.descendant(of: title, matching: find.byType(RichText)));
        expect(text.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(text.size.width + 0.01));
      }, skip: !haveIphoneFonts);
    }
  });

  testWidgets('zh: the total never breaks inside its unit, at any text size',
      (tester) async {
    final lines = <String, List<String>>{};
    for (final width in const [320.0, 375.0, 393.0, 430.0]) {
      for (final scale in const [1.0, 1.35, 1.64, 1.94, 2.35, 2.76, 3.12]) {
        await pumpApp(
            tester,
            DayDetailScreen(
                key: UniqueKey(),
                dao: FakeDao()
                  ..put(foodMeal(
                      id: 1, date: _day, items: [foodItem('番茄牛腩面', 2170)])),
                date: _day,
                now: () => DateTime(2026, 12, 12, 9)),
            size: Size(width, 852),
            locale: const Locale('zh'),
            scale: scale);
        final total = find.byKey(const Key('dayTotalKcal'));
        expect(tester.widget<Text>(total).textSpan!.toPlainText(),
            '~2,170 千卡',
            reason: 'what a screen reader gets');
        lines['$width pt, ${scale}x'] = _lines(tester.renderObject(
            find.descendant(of: total, matching: find.byType(RichText))));
      }
    }
    expect({
      for (final MapEntry(:key, :value) in lines.entries)
        if (!value.any((line) => line.contains('千卡'))) key: value,
    }, isEmpty);
    // The sweep does reach the sizes at which the unit stands alone.
    expect(lines.values, contains(equals(['~2,170', '千卡'])));
  });

  group('what a meal was made of', () {
    testWidgets('each food with its calories, as on the day itself',
        (tester) async {
      for (final (lang, lines) in const [
        ('en', ['• Braised pork ribs: ~410 kcal', '• Rice: ~230 kcal']),
        ('zh', ['• Braised pork ribs：~410 千卡', '• Rice：~230 千卡']),
      ]) {
        await pumpApp(
            tester,
            DayDetailScreen(
                key: UniqueKey(),
                dao: FakeDao()
                  ..put(foodMeal(id: 1, date: _day, items: [
                    foodItem('Braised pork ribs', 410),
                    foodItem('Rice', 230),
                  ])),
                date: _day,
                now: () => DateTime(2026, 12, 12, 9)),
            locale: Locale(lang));
        for (final line in lines) {
          expect(
              find.descendant(
                  of: find.byKey(const Key('mealRow1')),
                  matching: find.byWidgetPredicate((w) =>
                      w is Text &&
                      (w.data ?? w.textSpan!.toPlainText()) == line)),
              findsOneWidget,
              reason: line);
        }
      }
    });

    testWidgets('a tap on the line of a food opens Edit meal at that food, one '
        'on the rest of the card at its top', (tester) async {
      await pumpApp(
          tester,
          DayDetailScreen(
              dao: FakeDao()
                ..put(foodMeal(id: 1, date: _day, items: [
                  foodItem('Rice', 230),
                  foodItem('Braised pork ribs', 410),
                ])),
              date: _day,
              now: () => DateTime(2026, 12, 12, 9)));
      Future<MealEditorScreen> open(Finder at) async {
        await tester.tap(at);
        await tester.pumpAndSettle();
        final editor =
            tester.widget<MealEditorScreen>(find.byType(MealEditorScreen));
        await tester.pageBack();
        await tester.pumpAndSettle();
        return editor;
      }

      final atFood = await open(find.textContaining('• Braised pork ribs'));
      expect(atFood.openItem, 1);
      expect(atFood.focusOpenItem, isFalse, reason: 'as on Today');
      expect((await open(find.byKey(const Key('mealRowTime')))).openItem,
          isNull);
    });
  });

  group('the arrows beside the total', () {
    final before = find.byKey(const Key('dayBefore'));
    final after = find.byKey(const Key('dayAfter'));
    Finder title(String text) =>
        find.descendant(of: find.byType(AppBar), matching: find.text(text));
    FakeDao log() => FakeDao()
      ..put(foodMeal(id: 1, date: '2026-12-10', items: [foodItem('Rice', 500)]))
      ..put(foodMeal(id: 2, date: '2026-12-12', items: [foodItem('Soup', 200)]));

    testWidgets('go a day back and on, no further than today; the + logs on '
        'the day shown', (tester) async {
      final asked = <String>[];
      await pumpApp(
          tester,
          DayDetailScreen(
              dao: log(),
              date: '2026-12-10',
              now: () => DateTime(2026, 12, 12, 9),
              onAddMeal: (_, day) async {
                asked.add(day);
                return const [];
              }));
      await tester.tap(after);
      await tester.pumpAndSettle();
      expect(title('Friday, Dec 11'), findsOneWidget);
      expect(find.text('No meals logged'), findsOneWidget);
      expect(find.byKey(const Key('dayTotalKcal')), findsNothing,
          reason: 'nothing logged is not ~0 kcal');
      expect(find.byType(MacroBreakdownBar), findsNothing);
      await tester.tap(find.byKey(const Key('addMealToDay')));
      await tester.pumpAndSettle();
      expect(asked, ['2026-12-11']);

      await tester.tap(after);
      await tester.pumpAndSettle();
      expect(title('Today'), findsOneWidget);
      expect(find.byKey(const Key('mealRow2')), findsOneWidget);
      expect(tester.widget<IconButton>(after).onPressed, isNull);

      // Two quick taps are two days.
      await tester.tap(before);
      await tester.tap(before);
      await tester.pumpAndSettle();
      expect(title('Thursday, Dec 10'), findsOneWidget);
      expect(find.byKey(const Key('mealRow1')), findsOneWidget);
    });

    testWidgets('a day that cannot be read says so, and Retry reads that day',
        (tester) async {
      final dao = _FailingDao()
        ..fail = false
        ..put(foodMeal(id: 1, date: _day, items: [foodItem('Rice', 500)]));
      await pumpApp(
          tester,
          DayDetailScreen(
              dao: dao, date: '2026-12-11', now: () => DateTime(2026, 12, 12)));
      dao.fail = true;
      await tester.tap(before);
      await tester.pumpAndSettle();
      expect(title('Thursday, Dec 10'), findsOneWidget);
      expect(find.text("Couldn't load this day's meals."), findsOneWidget);
      dao.fail = false;
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mealRow1')), findsOneWidget);
    });

    testWidgets('a stored date that is no date has none', (tester) async {
      await pumpApp(tester,
          DayDetailScreen(dao: FakeDao(), date: '2026-3-9', now: DateTime.now));
      expect(before, findsNothing);
      expect(after, findsNothing);
    });
  });
  testWidgets('the total\'s number is whole, at any text size', (tester) async {
    final cut = <String>[];
    for (final lang in const ['en', 'zh']) {
      for (final width in const [320.0, 375.0]) {
        for (final scale in const [2.35, 2.76, 3.12]) {
          await pumpApp(
              tester,
              DayDetailScreen(
                  key: UniqueKey(),
                  dao: FakeDao()
                    ..put(foodMeal(
                        id: 1, date: _day, items: [foodItem('Rice', 1834)])),
                  date: _day,
                  now: () => DateTime(2026, 12, 12, 9)),
              size: Size(width, 852),
              locale: Locale(lang),
              scale: scale);
          final lines = _lines(tester.renderObject(find.descendant(
              of: find.byKey(const Key('dayTotalKcal')),
              matching: find.byType(RichText))));
          if (!lines.any((line) => line.contains('~1,834'))) {
            cut.add('$lang, $width pt, ${scale}x: $lines');
          }
        }
      }
    }
    expect(cut, isEmpty);
  }, skip: !haveIphoneFonts);

  testWidgets('a day without meals has no number, and nothing to share',
      (tester) async {
    final dao = FakeDao();
    await pumpApp(
        tester,
        DayDetailScreen(
            dao: dao, date: _day, now: () => DateTime(2026, 12, 12, 9)));
    // Said once: the card says what is, the line under it what to do.
    expect(find.text('No meals logged'), findsOneWidget);
    expect(find.text('Tap + to add a meal.'), findsOneWidget);
    expect(find.textContaining('~0'), findsNothing,
        reason: 'not logged is not zero');
    expect(find.byKey(const Key('shareDayButton')), findsNothing);
  });

  testWidgets('a day with only a photo that was no food has no meal either',
      (tester) async {
    final dao = FakeDao()
      ..put(const Meal(
          id: 1,
          date: _day,
          time: '09:00 AM',
          timestamp: '${_day}T09:00:00',
          source: MealSource.appPhoto,
          analysis: {'is_food': false, 'meal_description': 'A keyboard'}));
    await pumpApp(
        tester,
        DayDetailScreen(
            dao: dao, date: _day, now: () => DateTime(2026, 12, 12, 9)));
    expect(find.byKey(const Key('mealRow1')), findsOneWidget);
    expect(find.text('No meals logged'), findsOneWidget);
    expect(find.byKey(const Key('dayTotalKcal')), findsNothing);
    expect(find.byType(MacroBreakdownBar), findsNothing);
  });

  testWidgets('a double tap on the day\'s row opens no meal of it',
      (tester) async {
    final dao = FakeDao();
    for (var i = 1; i <= 12; i++) {
      dao.put(foodMeal(id: i, date: _day, items: [foodItem('Meal $i', 100)]));
    }
    await pumpApp(
        tester,
        Builder(
            builder: (context) => Scaffold(
                body: SizedBox.expand(
                    child: TextButton(
                        onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                                builder: (_) => DayDetailScreen(
                                    dao: dao,
                                    date: _day,
                                    now: () => DateTime(2026, 12, 12, 9)))),
                        child: const Text('row'))))));
    // Where a meal comes up, in any font: not between two of them.
    await tester.tap(find.text('row'));
    await tester.pumpAndSettle();
    final at = tester.getCenter(find.byKey(const Key('mealRow3')));
    await tester.pageBack();
    await tester.pumpAndSettle();
    for (final gap in const [100, 200, 300]) {
      await tester.tapAt(at);
      await tester.pump();
      await tester.pump(Duration(milliseconds: gap));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(find.byType(DayDetailScreen), findsOneWidget);
      expect(find.byType(MealEditorScreen), findsNothing,
          reason: '$gap ms between the taps');
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    // One look later the same tap is meant.
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(find.byType(MealEditorScreen), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  group('L4: load failure', () {
    for (final (lang, sentence) in const [
      ('en', "Couldn't load this day's meals."),
      ('zh', '无法加载这一天的记录。'),
    ]) {
      testWidgets('$lang: one translated sentence, Retry loads the day',
          (tester) async {
        final dao = _FailingDao()
          ..seed(const Meal(
            id: 1,
            date: _day,
            time: '12:00 PM',
            timestamp: '${_day}T12:00:00',
            source: 'app_photo',
            imageHash: 'h1',
            analysis: {
              'is_food': true,
              'meal_description': 'Lunch',
              'total_calories': 450,
            },
          ));
        await pumpApp(
            tester,
            DayDetailScreen(
                dao: dao, date: _day, now: () => DateTime(2026, 12, 12, 9)),
            locale: Locale(lang));
        expect(find.text(sentence), findsOneWidget);
        expect(find.textContaining('database is locked'), findsNothing,
            reason: 'the raw exception is for the debug log only');
        expect(find.textContaining('SELECT'), findsNothing);

        dao.fail = false;
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
        expect(find.text(sentence), findsNothing);
        expect(find.byKey(const Key('dayTotalKcal')), findsOneWidget);
        expect(find.byKey(const Key('mealRow1')), findsOneWidget);
      });
    }
  });
}

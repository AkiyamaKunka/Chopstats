// Day detail (ui-5, L4): a day that fails to load says one translated
// sentence with Retry, as Today, History and Body do. The exception's text
// (English, and sqflite's carries the statement and its arguments) is for
// the debug log only; it was printed on the page.
//
// Its title names the day, and the year of one that is not this year's:
// History opens every day ever logged.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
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
          thisYear: '1月1日 星期四',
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

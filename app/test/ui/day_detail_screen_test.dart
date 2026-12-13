// Day detail (ui-5, L4): a day that fails to load says one translated
// sentence with Retry, as Today, History and Body do. The exception's text
// (English, and sqflite's carries the statement and its arguments) is for
// the debug log only; it was printed on the page.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:flutter/material.dart';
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

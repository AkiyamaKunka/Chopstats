// What History draws for the days it has read (core/history_logic.dart):
// which dates each range asks for, whether a bar is a day, a week or a
// month, which rows are listed, and the average of the days with meals.
//
// Every date here is a CALENDAR day in the phone's zone. In UTC (CI) a day
// is always 24 hours; run this file under TZ=America/Chicago as well to see
// the 23- and 25-hour days.
import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart' show DayIntake;
import 'package:calorie_tracker/core/history_logic.dart';
import 'package:flutter_test/flutter_test.dart';

DayIntake _day(String date, num kcal,
        {num protein = 0, num carbs = 0, num fat = 0, num? withMacros}) =>
    DayIntake(
      date: date,
      kcal: kcal,
      proteinG: protein,
      carbsG: carbs,
      fatG: fat,
      kcalWithMacros: withMacros ?? (protein + carbs + fat > 0 ? kcal : 0),
    );

/// A day of [kcal] on each calendar day from [first] to [last].
List<DayIntake> _every(DateTime first, DateTime last, {num kcal = 1000}) => [
      for (var d = first;
          !d.isAfter(last);
          d = DateTime(d.year, d.month, d.day + 1))
        _day(isoDate(d), kcal),
    ];

/// 'first..last=kcal' of each entry, a day by its date alone, '-' for one
/// without meals.
List<String> _text(Iterable<HistoryEntry> entries) => [
      for (final e in entries)
        '${e.first == e.last ? e.first : '${e.first}..${e.last}'}'
            '=${e.kcal ?? '-'}',
    ];

/// Every row, top to bottom, under a line for each section: its month, or
/// '[]' for one without a heading that is not the first.
List<String> _rows(HistorySummary s) => [
      for (final (i, section) in s.sections.indexed) ...[
        if (section.month != null || i > 0)
          '[${section.month?.substring(0, 7) ?? ''}]',
        ..._text(section.rows),
      ],
    ];

/// What the tab draws for [days] when All is chosen.
HistorySummary _all(List<DayIntake> days, DateTime now) =>
    HistorySummary.range(HistoryRange.all, days, now);

void main() {
  final now = DateTime(2026, 12, 21, 15);

  group('the dates a range asks for', () {
    test('its days up to today, and tomorrow', () {
      expect(HistoryRange.days7.window(now),
          (from: '2026-12-15', to: '2026-12-22'));
      expect(HistoryRange.days30.window(now),
          (from: '2026-11-22', to: '2026-12-22'));
      expect(HistoryRange.days90.window(now),
          (from: '2026-09-23', to: '2026-12-22'));
      expect(HistoryRange.all.window(now), (from: null, to: null));
    });

    test('over the end of the year and a leap day', () {
      expect(HistoryRange.days7.window(DateTime(2027, 1, 2, 0, 1)),
          (from: '2026-12-27', to: '2027-01-03'));
      expect(HistoryRange.days7.window(DateTime(2026, 12, 31, 23, 59)),
          (from: '2026-12-25', to: '2027-01-01'));
      expect(HistoryRange.days30.window(DateTime(2028, 3, 1, 12)),
          (from: '2028-02-01', to: '2028-03-02'));
    });

    test('at every hour of two years, whatever the zone\'s clock does', () {
      final wrong = <String>[];
      final end = DateTime.utc(2028);
      for (var t = DateTime.utc(2026);
          t.isBefore(end);
          t = t.add(const Duration(hours: 1))) {
        final at = t.toLocal();
        final day = DateTime.utc(at.year, at.month, at.day);
        for (final range in HistoryRange.values) {
          final days = range.days;
          if (days == null) continue;
          final want = (
            from: isoDate(day.subtract(Duration(days: days - 1))),
            to: isoDate(day.add(const Duration(days: 1))),
          );
          if (range.window(at) != want && wrong.length < 5) {
            wrong.add('$at $range: ${range.window(at)}');
          }
        }
      }
      expect(wrong, isEmpty);
    });

    test('a number of days no range has reads as 30', () {
      expect(HistoryRange.ofDays(7), HistoryRange.days7);
      expect(HistoryRange.ofDays(30), HistoryRange.days30);
      expect(HistoryRange.ofDays(90), HistoryRange.days90);
      expect(HistoryRange.ofDays(12), HistoryRange.days30);
    });
  });

  group('what a bar stands for follows the days from the first meal to today',
      () {
    HistorySummary since(int days) => _all(
        [_day(isoDate(DateTime(2026, 12, 21 - (days - 1))), 1000)], now);

    test('up to 31 days a day, up to 92 a week, more a month', () {
      expect(since(1).step, HistoryStep.day);
      expect(since(31).step, HistoryStep.day);
      expect(since(31).bars, hasLength(31));
      expect(since(32).step, HistoryStep.week);
      expect(since(32).bars, hasLength(5), reason: '4 weeks and 4 days');
      expect(since(92).step, HistoryStep.week);
      expect(since(92).bars, hasLength(14), reason: '13 weeks and a day');
      expect(since(93).step, HistoryStep.month);
      expect(since(93).bars, hasLength(4), reason: 'September to December');
    });

    test('at 23:30 and 00:30 around a clock change too', () {
      // A day of 25 hours (US, 1 Nov 2026) and one of 23 (14 Mar 2027).
      for (final at in [
        DateTime(2026, 11, 1, 0, 30),
        DateTime(2026, 11, 1, 23, 30),
        DateTime(2026, 11, 20, 23, 30),
        DateTime(2027, 3, 14, 0, 30),
        DateTime(2027, 3, 14, 23, 30),
        DateTime(2027, 4, 2, 0, 30),
      ]) {
        for (final (days, step) in [
          (31, HistoryStep.day),
          (32, HistoryStep.week),
          (92, HistoryStep.week),
          (93, HistoryStep.month),
        ]) {
          final first = DateTime(at.year, at.month, at.day - (days - 1));
          final s = _all([_day(isoDate(first), 1000)], at);
          expect(s.step, step, reason: '$days days at $at');
          expect(s.bars.first.first, isoDate(first));
          expect(s.bars.last.last.compareTo(isoDate(at)),
              greaterThanOrEqualTo(0));
        }
      }
    });
  });

  group('days', () {
    test('every day from the first meal to today, those without meals too', () {
      final s = _all(
          [_day('2026-12-18', 700), _day('2026-12-20', 300)], now);
      expect(_text(s.bars),
          ['2026-12-18=700', '2026-12-19=-', '2026-12-20=300', '2026-12-21=-']);
      expect(_rows(s),
          ['2026-12-21=-', '2026-12-20=300', '2026-12-19=-', '2026-12-18=700']);
      expect(s.average!.kcal, 500);
      expect(s.topRow, 700);
    });

    test('tomorrow has a row and a bar when it has meals, and is not averaged',
        () {
      final s = _all(
          [_day('2026-12-21', 900), _day('2026-12-22', 400)], now);
      expect(_text(s.bars), ['2026-12-21=900', '2026-12-22=400']);
      expect(_rows(s), ['2026-12-22=400', '2026-12-21=900']);
      expect(s.average!.kcal, 900);
    });

    test('only tomorrow has meals: its day alone, averaged', () {
      final s = _all([_day('2026-12-22', 400)], now);
      expect(_text(s.bars), ['2026-12-22=400']);
      expect(_rows(s), ['2026-12-22=400']);
      expect(s.average!.kcal, 400);
    });

    test('days past tomorrow have a row each under their month, no bar, and '
        'none for the empty days before them', () {
      final s = _all([
        _day('2026-12-20', 1000),
        _day('2026-12-25', 700),
        _day('2062-05-06', 800),
      ], now);
      expect(s.step, HistoryStep.day);
      expect(_text(s.bars), ['2026-12-20=1000', '2026-12-21=-']);
      expect(_rows(s), [
        '[2062-05]',
        '2062-05-06=800',
        '[2026-12]',
        '2026-12-25=700',
        '[]',
        '2026-12-21=-',
        '2026-12-20=1000',
      ], reason: 'a day row has no year; the heading says it');
      expect(s.average!.kcal, 1000);
    });

    test('text that is not a calendar day keeps its row as stored, and is '
        'averaged', () {
      final s = _all([
        _day('2026-12-18', 700),
        _day('2026-12-2', 500),
        _day('2026-12-00', 300),
        _day('sometime', 100),
        // Parsed as the year 20026, and sorted before 2026 as text.
        _day('20026-11-05', 900),
      ], now);
      expect(_text(s.bars), [
        '2026-12-18=700',
        '2026-12-19=-',
        '2026-12-20=-',
        '2026-12-21=-',
      ]);
      expect(_rows(s), [
        'sometime=100',
        '2026-12-21=-',
        '2026-12-20=-',
        '2026-12-2=500',
        '2026-12-19=-',
        '2026-12-18=700',
        '2026-12-00=300',
        '20026-11-05=900',
      ]);
      expect(s.average!.kcal, 500);
    });

    test('only such text: rows and an average, no bars', () {
      final s = _all([_day('2026-12-2', 500)], now);
      expect(s.bars, isEmpty);
      expect(_rows(s), ['2026-12-2=500']);
      expect(s.average!.kcal, 500);
    });

    test('a day read from before the range is no part of it', () {
      // An open page of the range's oldest week keeps its first days while
      // midnight moves the range on.
      final s = HistorySummary.range(HistoryRange.days7, [
        _day('2026-12-14', 5000),
        _day('2026-12-15', 700),
      ], now);
      expect(s.bars.first.first, '2026-12-15');
      expect(_rows(s).last, '2026-12-15=700');
      expect(s.average!.kcal, 700);
    });

    test('nothing at all', () {
      final s = _all(const [], now);
      expect(s.bars, isEmpty);
      expect(s.sections, isEmpty);
      expect(s.average, isNull);
    });
  });

  group('weeks', () {
    // 40 days: 12 Nov to 21 Dec. Six weeks back from today, the first of
    // them only five days long.
    test('are counted back from today, and average their days with meals', () {
      final s = _all([
        _day('2026-11-12', 1200),
        _day('2026-11-16', 800),
        // 17 to 23 November: nothing.
        _day('2026-11-24', 500),
        _day('2026-12-15', 1801),
        _day('2026-12-16', 1502),
        _day('2026-12-21', 600),
      ], now);
      expect(s.step, HistoryStep.week);
      expect(_text(s.bars), [
        '2026-11-12..2026-11-16=1000',
        '2026-11-17..2026-11-23=-',
        '2026-11-24..2026-11-30=500',
        '2026-12-01..2026-12-07=-',
        '2026-12-08..2026-12-14=-',
        '2026-12-15..2026-12-21=1651',
      ], reason: "without today's 600: the day is not over");
      expect(s.average!.kcal, closeTo(5803 / 5, 1e-9),
          reason: 'over the five days with meals before today, not over the '
              'weeks');
      expect(s.average!.shown, 1160, reason: 'cut, not rounded, as §5.3 says');
    });

    test('list every day, newest first, under its month', () {
      final s = _all([
        _day('2026-11-19', 1000),
        _day('2026-12-22', 400),
        _day('2027-01-05', 300),
        _day('2026-11-2', 50),
      ], now);
      final rows = _rows(s);
      expect(s.step, HistoryStep.week);
      expect(rows.take(6), [
        '[2027-01]',
        '2027-01-05=300',
        '[2026-12]',
        '2026-12-22=400',
        '2026-12-21=-',
        '2026-12-20=-',
      ]);
      expect(rows.skip(2 + 1 + 22), [
        '[2026-11]',
        for (var d = 30; d >= 20; d--) '2026-11-$d=-',
        '2026-11-19=1000',
        '[]',
        '2026-11-2=50',
      ], reason: 'text that is no date comes after the months');
      // Neither tomorrow nor January is in a bar.
      expect(s.bars.last.last, '2026-12-21');
      expect(s.bars.last.kcal, isNull);
    });

    test('over the end of the year', () {
      final s = _all(
          _every(DateTime(2026, 11, 25), DateTime(2027, 1, 3)),
          DateTime(2027, 1, 3, 9));
      expect(_text(s.bars), [
        '2026-11-25..2026-11-29=1000',
        '2026-11-30..2026-12-06=1000',
        '2026-12-07..2026-12-13=1000',
        '2026-12-14..2026-12-20=1000',
        '2026-12-21..2026-12-27=1000',
        '2026-12-28..2027-01-03=1000',
      ]);
      expect([for (final x in s.sections) x.month!.substring(0, 7)],
          ['2027-01', '2026-12', '2026-11']);
    });

    test('hold seven calendar days across a clock change', () {
      // The US changes its clocks on 1 November 2026, the EU a week before.
      for (final hour in [0, 12, 23]) {
        final s = _all(
            _every(DateTime(2026, 9, 28), DateTime(2026, 11, 8)),
            DateTime(2026, 11, 8, hour, 30));
        expect(_text(s.bars), [
          '2026-09-28..2026-10-04=1000',
          '2026-10-05..2026-10-11=1000',
          '2026-10-12..2026-10-18=1000',
          '2026-10-19..2026-10-25=1000',
          '2026-10-26..2026-11-01=1000',
          '2026-11-02..2026-11-08=1000',
        ]);
        expect(s.sections.expand((x) => x.rows), hasLength(42));
      }
    });
  });

  group('months', () {
    test('average their days with meals, and only months with meals have a '
        'row', () {
      final s = _all([
        _day('2026-07-20', 1000),
        _day('2026-07-31', 2001),
        _day('2026-10-05', 1200),
        _day('2026-12-02', 900),
        _day('2026-12-21', 700),
      ], now);
      expect(s.step, HistoryStep.month);
      expect(_text(s.bars), [
        '2026-07-20..2026-07-31=1500',
        '2026-08-01..2026-08-31=-',
        '2026-09-01..2026-09-30=-',
        '2026-10-01..2026-10-31=1200',
        '2026-11-01..2026-11-30=-',
        '2026-12-01..2026-12-31=900',
      ], reason: 'the first month begins with the log; this one has only '
          'today beside the 2nd');
      expect(_rows(s), [
        '2026-12-01..2026-12-31=900',
        '2026-10-01..2026-10-31=1200',
        '2026-07-20..2026-07-31=1500',
      ]);
      expect(s.sections.single.month, isNull, reason: 'each row names its own');
      expect(s.average!.kcal, closeTo(5101 / 4, 1e-9));
      expect(s.topRow, 1500);
    });

    test('days after today are in no bar, and in a row of their own month', () {
      final s = _all([
        _day('2026-01-10', 1000),
        _day('2026-12-20', 900),
        _day('2026-12-22', 5000),
        _day('2027-02-03', 400),
        _day('2027-02-05', 600),
      ], now);
      expect(_text(s.bars).last, '2026-12-01..2026-12-31=900');
      expect(_rows(s), [
        '2027-02-01..2027-02-28=500',
        '2026-12-01..2026-12-31=900',
        '2026-01-10..2026-01-31=1000',
      ], reason: 'a month still to come averages what it has');
      expect(s.average!.kcal, 950);
    });

    test('this month with meals only tomorrow: a row, and no bar', () {
      final s = _all(
          [_day('2026-01-10', 1000), _day('2026-12-02', 400)],
          DateTime(2026, 12, 1, 12));
      expect(_text(s.bars).last, '2026-12-01..2026-12-31=-');
      expect(_rows(s).first, '2026-12-01..2026-12-31=400');
    });

    test('a meal dated 1970 is listed, and the bars stay the last 36 months',
        () {
      final s = _all([
        _day('1970-01-01', 600),
        ..._every(DateTime(2023, 1, 1), DateTime(2026, 12, 21)),
        _day('2062-05-06', 800),
      ], now);
      expect(s.bars, hasLength(36));
      expect(s.bars.first.first, '2024-01-01');
      expect(s.bars.last.first, '2026-12-01');
      final rows = _rows(s);
      expect(rows.first, '2062-05-01..2062-05-31=800');
      expect(rows.last, '1970-01-01..1970-01-31=600');
      expect(rows, hasLength(2 + 48));
    });

    test('the bars begin with the first month of the last 36 that has meals',
        () {
      final s = _all([
        _day('1970-01-01', 600),
        ..._every(DateTime(2026, 10, 12), DateTime(2026, 12, 21)),
      ], now);
      expect(_text(s.bars), [
        '2026-10-01..2026-10-31=1000',
        '2026-11-01..2026-11-30=1000',
        '2026-12-01..2026-12-31=1000',
      ]);
    });

    test('text that is no date comes after the months', () {
      final s = _all([
        _day('2026-01-10', 1000),
        _day('2026-1-5', 200),
        _day('sometime', 300),
      ], now);
      expect(_rows(s), [
        '2026-01-10..2026-01-31=1000',
        '[]',
        'sometime=300',
        '2026-1-5=200',
      ]);
      expect(s.average!.kcal, 500);
    });
  });

  // With breakfast alone in it, today pulls every average down until
  // dinner: 2,000 kcal a day reads 1,771 over 7 days at 9:00, and 1,200 for
  // the month on its 2nd.
  group('the average against that of as many days before', () {
    ({int days, int kcal})? change(HistoryRange range, List<DayIntake> days) =>
        HistorySummary.range(range, days, now).change;
    final yesterday = DateTime(2026, 12, 20);

    test('how many kcal more or less, as the two are printed', () {
      final log = [
        ..._every(DateTime(2026, 12, 8), DateTime(2026, 12, 14), kcal: 1800.9),
        ..._every(DateTime(2026, 12, 15), yesterday, kcal: 1700.2),
        _day('2026-12-21', 300),
      ];
      expect(change(HistoryRange.days7, log), (days: 7, kcal: -100),
          reason: 'today is in neither');
      expect(change(HistoryRange.days7, [
        for (final d in log) _day(d.date, 1800),
      ]), (days: 7, kcal: 0));
      expect(change(HistoryRange.all, log), isNull);
    });

    test('nothing older than the days before counts', () {
      final log = [
        ..._every(DateTime(2026, 11, 1), DateTime(2026, 12, 7), kcal: 9000),
        ..._every(DateTime(2026, 12, 8), yesterday, kcal: 1500),
      ];
      expect(change(HistoryRange.days7, log), (days: 7, kcal: 0));
      expect(_rows(HistorySummary.range(HistoryRange.days7, log, now)),
          hasLength(7));
    });

    test('only with three days of meals in each, and half as many before', () {
      final now6 = _every(DateTime(2026, 12, 15), yesterday);
      List<DayIntake> before(int n) =>
          _every(DateTime(2026, 12, 15 - n), DateTime(2026, 12, 14));
      expect(change(HistoryRange.days7, now6), isNull);
      expect(change(HistoryRange.days7, [...before(2), ...now6]), isNull);
      expect(change(HistoryRange.days7, [...before(3), ...now6]), isNotNull);
      expect(
          change(HistoryRange.days7, [
            ...before(7),
            _day('2026-12-19', 900),
            _day('2026-12-20', 900),
          ]),
          isNull);
      expect(
          change(HistoryRange.days30, [
            ..._every(DateTime(2026, 11, 15), DateTime(2026, 11, 21)),
            ..._every(DateTime(2026, 11, 22), yesterday),
          ]),
          isNull,
          reason: 'a log of five weeks: 7 days say nothing about 29');
    });

    test('nor a few days now against a full month before', () {
      List<DayIntake> log(DateTime from, DateTime to) => [
            ..._every(from, to, kcal: 1500),
            for (final day in const ['2026-12-05', '2026-12-12', '2026-12-19'])
              _day(day, 2500),
          ];
      expect(
          change(HistoryRange.days30,
              log(DateTime(2026, 10, 23), DateTime(2026, 11, 21))),
          isNull);
      expect(
          change(HistoryRange.days90,
              log(DateTime(2026, 6, 25), DateTime(2026, 9, 22))),
          isNull);
    });
  });

  test('a day says what was eaten on it, in its bar and its row', () {
    const names = [(minute: 480, name: 'Oatmeal'), (minute: 750, name: 'Ramen')];
    final days = [
      const DayIntake(date: '2026-12-19', kcal: 900, named: names),
      _day('2026-12-21', 300),
      const DayIntake(date: '2026-13-40', kcal: 100, named: names),
    ];
    final s = _all(days, now);
    expect(s.bars.map((b) => b.names), [
      ['Oatmeal', 'Ramen'], isEmpty, isEmpty,
    ]);
    expect({
      for (final section in s.sections)
        for (final row in section.rows) row.first: row.names.length,
    }, {'2026-12-21': 0, '2026-12-20': 0, '2026-12-19': 2, '2026-13-40': 2});
  });

  group('today, while it is still going on,', () {
    /// 2,000 kcal on each of the 200 days before [at], and [soFar] today.
    List<DayIntake> log(DateTime at, num soFar) => [
          ..._every(DateTime(at.year, at.month, at.day - 200),
              DateTime(at.year, at.month, at.day - 1),
              kcal: 2000),
          _day(isoDate(at), soFar),
        ];

    test('is in no average, from breakfast to dinner', () {
      for (final (hour, soFar) in const [(9, 400), (13, 1100), (21, 1900)]) {
        final at = DateTime(2026, 12, 21, hour);
        for (final range in HistoryRange.values) {
          final s = HistorySummary.range(range, log(at, soFar), at);
          final why = '$range at $hour:00';
          expect(s.average!.kcal, 2000, reason: why);
          expect(s.average!.leavesOutToday, isTrue, reason: why);
          expect(
              s.bars.last.kcal, s.step == HistoryStep.day ? soFar : 2000,
              reason: '$why: a day bar is its day, the newest week or month '
                  'an average');
        }
      }
    });

    test('is in neither the bar, the row nor the page of its week and month',
        () {
      final days = log(now, 400);
      final weeks = HistorySummary.range(HistoryRange.days90, days, now);
      final months = _all(days, now);
      expect(_text(weeks.bars).last, '2026-12-15..2026-12-21=2000');
      expect(_text(months.bars).last, '2026-12-01..2026-12-31=2000');
      expect(_rows(months).first, '2026-12-01..2026-12-31=2000');
      for (final period in [weeks.bars.last, months.bars.last]) {
        final page = HistorySummary.period(period, days, now);
        expect(page.average!.shown, period.kcal, reason: 'what its bar said');
        expect(page.average!.leavesOutToday, isTrue);
        expect(page.bars.last.kcal, 400, reason: 'its own bar stays');
      }
      final november = HistorySummary.period(
          months.bars[months.bars.length - 2], days, now);
      expect(november.average!.leavesOutToday, isFalse);
    });

    test('counts as the only day with meals so far: of the log, of a month, '
        'of a week', () {
      final first = _all([_day('2026-12-21', 400)], now);
      expect(first.average!.kcal, 400);
      expect(first.average!.leavesOutToday, isFalse);

      HistorySummary on(int day) {
        final at = DateTime(2026, 12, day, 9);
        return _all(log(at, 400), at);
      }

      expect(_rows(on(1)).first, '2026-12-01..2026-12-31=400');
      expect(on(1).average!.kcal, 2000);
      expect(_rows(on(2)).first, '2026-12-01..2026-12-31=2000');

      final back = HistorySummary.range(
          HistoryRange.days90,
          [
            ..._every(DateTime(2026, 11, 1), DateTime(2026, 11, 30),
                kcal: 2000),
            _day('2026-12-21', 400),
          ],
          now);
      expect(_text(back.bars).last, '2026-12-15..2026-12-21=400');
      expect(back.average!.kcal, 2000);
    });

    test('leaves out a day until midnight, and takes it in then', () {
      final days = [_day('2026-12-20', 1000), _day('2026-12-21', 2000)];
      expect(_all(days, DateTime(2026, 12, 21, 23, 59)).average!.kcal, 1000);
      final after = _all(days, DateTime(2026, 12, 22)).average!;
      expect(after.kcal, 1500);
      expect(after.leavesOutToday, isFalse, reason: 'the new day has no meals');
    });

    test('is out beside a stored date that is no date, which counts', () {
      final s = _all([_day('2026-12-2', 500), _day('2026-12-21', 300)], now);
      expect(s.average!.kcal, 500);
      expect(s.average!.leavesOutToday, isTrue);
    });
  });

  group('the page of one week or month', () {
    HistorySummary page(String first, String last, List<DayIntake> days,
            [DateTime? at]) =>
        HistorySummary.period(
            HistoryEntry(HistoryStep.week, first, last), days, at ?? now);

    test('the log\'s first month takes in a meal moved to before its first '
        'day', () {
      // Opened from its row while the log began on 12 August.
      const august = HistoryEntry(HistoryStep.month, '2026-08-12', '2026-08-31');
      final s = HistorySummary.period(
          august,
          [
            _day('2026-07-30', 9000),
            _day('2026-08-05', 3000),
            _day('2026-08-12', 1000),
          ],
          now);
      expect(_text(s.bars).first, '2026-08-05=3000');
      expect(s.bars, hasLength(27));
      expect(s.average!.kcal, 2000);
      // Nothing moved: still from the 12th.
      expect(
          HistorySummary.period(august, [_day('2026-08-12', 1000)], now)
              .bars
              .first
              .first,
          '2026-08-12');
      // A week keeps the days it is named by.
      expect(
          _text(page('2026-08-12', '2026-08-18', [
            _day('2026-08-05', 3000),
            _day('2026-08-12', 1000),
          ]).bars)
              .first,
          '2026-08-12=1000');
    });

    test('has every day of it, and the average of those with meals', () {
      final s = page('2026-11-03', '2026-11-09', [
        _day('2026-11-02', 9000),
        _day('2026-11-04', 1000),
        _day('2026-11-06', 1501),
        _day('2026-11-10', 9000),
        // Between the two dates as text, but no day.
        _day('2026-11-05x', 9000),
      ]);
      expect(s.step, HistoryStep.day);
      expect(_text(s.bars), [
        '2026-11-03=-',
        '2026-11-04=1000',
        '2026-11-05=-',
        '2026-11-06=1501',
        '2026-11-07=-',
        '2026-11-08=-',
        '2026-11-09=-',
      ]);
      expect(_rows(s), _text(s.bars).reversed);
      expect(s.average!.shown, 1250);
      expect(s.topRow, 1501);
    });

    test('of this month ends today, tomorrow when it has meals, and lists '
        'later days that have some', () {
      final days = [
        _day('2026-12-20', 1000),
        _day('2026-12-22', 400),
        _day('2026-12-28', 700),
      ];
      final s = page('2026-12-19', '2026-12-31', days);
      expect(_text(s.bars), [
        '2026-12-19=-',
        '2026-12-20=1000',
        '2026-12-21=-',
        '2026-12-22=400',
      ]);
      expect(_rows(s).take(2), ['2026-12-28=700', '2026-12-22=400']);
      expect(s.average!.kcal, 1000);

      final without = page('2026-12-19', '2026-12-31', [days.first]);
      expect(without.bars.last.first, '2026-12-21');
    });

    test('of a month still to come has the days with meals alone', () {
      final s = page('2062-05-01', '2062-05-31', [_day('2062-05-06', 800)]);
      expect(s.bars, isEmpty);
      expect(_rows(s), ['2062-05-06=800']);
      expect(s.average!.kcal, 800);
    });

    test('that starts tomorrow has tomorrow\'s bar', () {
      final s = page('2027-01-01', '2027-01-31', [_day('2027-01-01', 800)],
          DateTime(2026, 12, 31, 20));
      expect(_text(s.bars), ['2027-01-01=800']);
      expect(_rows(s), ['2027-01-01=800']);
    });

    test('whose meals are gone keeps its days, and has no average', () {
      final s = page('2026-11-03', '2026-11-05', [_day('2026-12-20', 900)]);
      expect(_rows(s), ['2026-11-05=-', '2026-11-04=-', '2026-11-03=-']);
      expect(s.average, isNull);
    });

    test('of February in a leap year has 29 days, and of November 30 across '
        'a clock change', () {
      expect(page('2028-02-01', '2028-02-29', const [], DateTime(2028, 3, 9))
          .bars, hasLength(29));
      expect(page('2026-11-01', '2026-11-30', const []).bars, hasLength(30));
      expect(page('2026-03-01', '2026-03-31', const []).bars, hasLength(31));
    });
  });

  group('days with little logged', () {
    AverageDay of(List<num> kcals) => HistorySummary.range(
        HistoryRange.days30,
        [
          for (final (i, kcal) in kcals.indexed)
            _day(isoDate(DateTime(2026, 12, 20 - i)), kcal),
        ],
        now).average!;

    test('are in the average, which says how many and what it is without', () {
      final average = of([2000, 1900, 300, 2100, 0]);
      expect(average.kcal, 1260);
      expect(average.days, 5);
      expect(average.unfinished, (days: 2, without: 2000));
    });

    test('are less than a third of the middle day', () {
      expect(of([1800, 1800, 600]).unfinished, isNull);
      expect(of([1800, 1800, 599]).unfinished, (days: 1, without: 1800));
      expect(of([300, 300, 12000]).unfinished, isNull,
          reason: 'a feast makes no other day short');
      expect(of([12000, 1500, 1600]).unfinished, isNull);
    });

    test('are not told among fewer than three', () {
      expect(of([2000, 100]).unfinished, isNull);
      expect(of([100]).unfinished, isNull);
      expect(of([0, 0, 0]).unfinished, isNull);
    });

    test('do not pass for a change from the days before', () {
      // Every day is the same; in one half some were not logged to the end.
      ({int days, int kcal})? change(int shortNow, int shortBefore) =>
          HistorySummary.range(
              HistoryRange.days30,
              [
                for (var i = 1; i < 60; i++)
                  _day(
                      isoDate(DateTime(2026, 12, 21 - i)),
                      i <= shortNow || i >= 60 - shortBefore ? 200 : 2000),
              ],
              now).change;
      expect(change(0, 0), (days: 30, kcal: 0));
      expect(change(0, 6), isNull);
      expect(change(6, 0), isNull);
      expect(change(6, 6)!.kcal.abs(), lessThan(20));
      expect(change(0, 1), isNotNull, reason: 'one of thirty');
    });

    test('do not count today, which is not in the average', () {
      final days = [
        ..._every(DateTime(2026, 12, 10), DateTime(2026, 12, 20), kcal: 2000),
        _day('2026-12-21', 200),
      ];
      final average =
          HistorySummary.range(HistoryRange.days30, days, now).average!;
      expect(average.leavesOutToday, isTrue);
      expect(average.unfinished, isNull);
    });
  });

  group('the average day\'s protein, carbs and fat', () {
    test('is over the days the calories are averaged over', () {
      final s = _all([
        _day('2026-12-18', 1500, protein: 80, carbs: 150, fat: 50),
        // 19 December: nothing, so no part of the average.
        _day('2026-12-20', 1000, protein: 51, carbs: 100.6, fat: 30.4),
        _day('2026-12-21', 300, protein: 5, carbs: 60, fat: 2),
        _day('2026-12-22', 4000, protein: 400, carbs: 10, fat: 300),
      ], now);
      expect(s.average!.kcal, 1250);
      expect(s.average!.macros, (protein: 66, carbs: 125, fat: 40),
          reason: 'whole grams: 65.5, 125.3 and 40.2; today and tomorrow '
              'are out');
    });

    test('needs 80 % of the calories to come from meals that have them', () {
      AverageDay? of(num kcal, num withMacros) => _all([
            _day('2026-12-21', kcal, protein: 40, withMacros: withMacros),
          ], now).average;
      expect(of(1000, 790)!.macros, isNull);
      expect(of(1000, 799.9)!.macros, isNull);
      expect(of(1000, 800)!.macros, isNotNull);
      expect(of(1135, 908)!.macros, isNotNull, reason: '908 is 80 % exactly');
      expect(of(1000, 1000)!.macros, isNotNull);
    });

    test('is of the range, not of its days: one bare day in ten is let pass',
        () {
      final s = _all([
        for (var d = 11; d <= 19; d++)
          _day('2026-12-$d', 1000, protein: 50, carbs: 100, fat: 40),
        _day('2026-12-20', 1000),
      ], now);
      expect(s.average!.macros, (protein: 45, carbs: 90, fat: 36));
    });

    test('is not there when no meal has any, or less than half a gram', () {
      expect(_all([_day('2026-12-21', 500)], now)
          .average!.macros, isNull);
      expect(_all([_day('2026-12-21', 0)], now)
          .average!.macros, isNull);
      expect(
          _all(
              [_day('2026-12-21', 500, protein: 0.4, fat: 0.4)], now)
              .average!
              .macros,
          isNull);
    });

    test('of a month\'s page is that month\'s own', () {
      final days = [
        _day('2026-10-02', 1000, protein: 30, carbs: 100, fat: 40),
        _day('2026-11-05', 1000, protein: 90, carbs: 60, fat: 30),
      ];
      expect(
          HistorySummary.period(
                  const HistoryEntry(
                      HistoryStep.month, '2026-11-01', '2026-11-30'),
                  days,
                  now)
              .average!
              .macros,
          (protein: 90, carbs: 60, fat: 30));
    });
  });
}

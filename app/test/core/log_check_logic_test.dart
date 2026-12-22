// The log check: what eight whole weeks of the food log say next to a weight
// that stayed about the same. It speaks in one case and is silent in every
// other; each number below was worked out by hand.
import 'package:calorie_tracker/core/coerce.dart' show addCalendarDays, isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/log_check_logic.dart';
import 'package:flutter_test/flutter_test.dart';

/// A Monday: the eight weeks are 2026-10-26 (day 0) to 2026-12-20 (day 55).
final _now = DateTime(2026, 12, 21, 9);
String _day(int n) => isoDate(addCalendarDays(DateTime(2026, 10, 26), n));

/// One weigh-in every Monday, days 0, 7, … 49.
List<WeightEntry> _weekly(double Function(int week) kg,
        {Set<int> without = const {}}) =>
    [
      for (var w = 0; w < 8; w++)
        if (!without.contains(w)) WeightEntry(_day(7 * w), kg(w)),
    ];

List<DayIntake> _log(num kcal, {int days = 56}) =>
    [for (var d = 0; d < days; d++) DayIntake(date: _day(d), kcal: kcal)];

/// The average the card prints; null: no card.
int? _says(List<WeightEntry> weighIns, List<DayIntake> days) {
  final weeks = logCheckWeeks(weighIns, _now);
  return weeks == null ? null : checkLog(weeks, days)?.loggedKcal;
}

double _flat(int week) => 75;

void main() {
  test('eight whole weeks, Monday to Sunday, that ended before today', () {
    for (final (now, from, to) in [
      (DateTime(2026, 12, 20, 23, 59), '2026-10-19', '2026-12-13'), // Sunday
      (DateTime(2026, 12, 21), '2026-10-26', '2026-12-20'), // Monday
      (DateTime(2026, 12, 27, 12), '2026-10-26', '2026-12-20'), // Sunday
      (DateTime(2026, 12, 28), '2026-11-02', '2026-12-27'), // Monday
      // The nights the clocks change in the US.
      (DateTime(2026, 11, 2, 0, 30), '2026-09-07', '2026-11-01'),
      (DateTime(2027, 3, 15, 0, 30), '2027-01-18', '2027-03-14'),
    ]) {
      final weeks = logCheckWeeks([
        for (var d = 0; d < 80; d++)
          WeightEntry(isoDate(addCalendarDays(now, -d)), 75),
      ], now)!;
      expect((weeks.from, weeks.to), (from, to), reason: '$now');
      expect((weeks.kg, weeks.kgPerDay), (75, 0));
      expect(checkLog(weeks, [
        for (var d = 1; d < 80; d++)
          DayIntake(date: isoDate(addCalendarDays(now, -d)), kcal: 1400),
      ]), (to: to, loggedKcal: 1400));
    }
  });

  test('two weigh-ins in the first three weeks and two in the last three', () {
    // Days 0, 7, 14 are in the first 21; 35, 42, 49 in the last 21.
    expect(
        logCheckWeeks(_weekly(_flat, without: {2, 3, 4, 5}), _now), isNotNull);
    expect(logCheckWeeks(_weekly(_flat, without: {1, 2}), _now), isNull);
    expect(logCheckWeeks(_weekly(_flat, without: {5, 6}), _now), isNull);
    expect(logCheckWeeks(const [], _now), isNull);
    // This week's, last summer's and a date that is no date do not count.
    final thin = _weekly(_flat, without: {1, 2});
    for (final date in ['2026-12-21', '2026-10-25', '2026-11-1', '2026-11-00']) {
      expect(logCheckWeeks([...thin, WeightEntry(date, 75)], _now), isNull,
          reason: date);
    }
  });

  test('the middle weigh-in and the trend; one mistyped weight moves neither',
      () {
    final flat = logCheckWeeks(_weekly((w) => w == 3 ? 95 : 75), _now)!;
    expect((flat.kg, flat.kgPerDay), (75, 0));
    // 75.7, 75.6, … 75.0: a tenth a week.
    final falling = logCheckWeeks(_weekly((w) => 75.7 - .1 * w), _now)!;
    expect(falling.kg, closeTo(75.35, 1e-9));
    expect(falling.kgPerDay, closeTo(-.1 / 7, 1e-9));
  });

  test('silent while weight moves, either way', () {
    // 1.5 % of 75 kg is 1.125 kg in 56 days: 0.14 kg a week, not 0.15.
    for (final (perWeek, steady) in [(.14, true), (.15, false), (.5, false)]) {
      for (final way in [-1, 1]) {
        expect(
            logCheckWeeks(
                _weekly((w) => 75 + way * perWeek * (w - 3.5)), _now),
            steady ? isNotNull : isNull,
            reason: '${way * perWeek} kg a week');
      }
    }
  });

  test('steady at 75 kg: from 1,200 to 10 x 75 + 700 = 1,450 kcal a day', () {
    for (final (kcal, says) in const <(num, int?)>[
      (600, null),
      (1199, null), // less than that, and the app says nothing
      (1200, 1200),
      (1424, 1400), // printed to the nearest 50
      (1425, 1450),
      (1450, 1450),
      (1451, null),
      (1900, null),
      (3000, null),
    ]) {
      expect(_says(_weekly(_flat), _log(kcal)), says, reason: '$kcal');
    }
  });

  test('the little that was lost counts as eaten, a little gained as nothing',
      () {
    // A tenth of a kilo a week is 7,700 / 70 = 110 kcal a day. The middle is
    // 75.35 kg both ways: 10 x 75.35 + 700 = 1,453.5.
    final falling = _weekly((w) => 75.7 - .1 * w);
    expect(_says(falling, _log(1343)), 1350); // 1,453
    expect(_says(falling, _log(1344)), isNull); // 1,454
    final rising = _weekly((w) => 75 + .1 * w);
    expect(_says(rising, _log(1453)), 1450);
    expect(_says(rising, _log(1454)), isNull);
  });

  test('from 60 kg on, and the line rises with the weight', () {
    for (final (kg, kcal, says) in const <(double, num, int?)>[
      (59.9, 1250, null),
      (60, 1250, 1250),
      (60, 1300, 1300),
      (60, 1301, null),
      (90, 1600, 1600),
      (90, 1601, null),
    ]) {
      expect(_says(_weekly((_) => kg), _log(kcal)), says,
          reason: '$kg kg, $kcal kcal');
    }
  });

  test('from 45 days with a meal on, and the average is of those days', () {
    expect(_says(_weekly(_flat), _log(1400, days: 45)), 1400);
    final thin = _log(1400, days: 44);
    expect(_says(_weekly(_flat), thin), isNull);
    for (final (date, kcal) in [
      (_day(50), 0), // a day without calories
      ('2026-12-21', 1400), // this week
      ('2026-10-25', 1400), // before the eight weeks
      ('2026-11-1', 1400), // no calendar day
    ]) {
      expect(
          _says(_weekly(_flat), [...thin, DayIntake(date: date, kcal: kcal)]),
          isNull,
          reason: date);
    }
  });
}

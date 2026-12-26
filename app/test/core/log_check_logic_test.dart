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

/// A weigh-in on each day from [from] to [to], as a scale shows a steady 75 kg.
Map<int, double> _daily(int to, {int from = 0}) => {
      for (var d = from; d <= to; d++)
        d: const <double>[
          75.1, 74.8, 75.2, 75, 74.9, 75.3, 74.7, 75.1, 75, 74.8, 75.2, //
        ][d % 11],
    };

/// The first nine days of a strict diet, from 75 kg.
const _falling = [74.4, 73.9, 73.6, 73.3, 73.1, 72.9, 72.8, 72.6, 72.5];

List<WeightEntry> _on(Map<int, double> kgByDay) =>
    [for (final e in kgByDay.entries) WeightEntry(_day(e.key), e.value)];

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
      expect(weeks.until, isoDate(addCalendarDays(now, -1)));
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

  // The trend is the middle of all slopes, so it does not see what the last or
  // the first ten days did. In each of these it is under 1.5 %.
  test('silent when weight only began to fall or rise', () {
    final sunday = DateTime(2026, 12, 27, 9);
    for (final (name, weighIns, now) in [
      (
        'daily, down 2.5 kg in the last nine days',
        {..._daily(46), for (var i = 0; i < 9; i++) 47 + i: _falling[i]},
        _now
      ),
      (
        'weekly, the last one and today down',
        <int, double>{
          for (var w = 0; w < 7; w++) 7 * w: 75,
          49: 72.8,
          56: 72.2,
        },
        _now
      ),
      (
        'steady for the eight weeks, down in this one',
        {..._daily(55), for (var i = 0; i < 7; i++) 56 + i: _falling[i]},
        sunday
      ),
      (
        'daily, up 3.2 kg in the last nine days',
        {..._daily(46), for (var i = 1; i < 10; i++) 46 + i: 75 + .35 * i},
        _now
      ),
      (
        'daily, down 2.5 kg in the first nine days',
        {
          for (var i = 0; i < 9; i++) i: _falling[i] + 2.5,
          ..._daily(55, from: 9),
        },
        _now
      ),
    ]) {
      expect(logCheckWeeks(_on(weighIns), now), isNull, reason: name);
    }
    // Steady to the end, and one mistyped weight there does not hide it.
    expect(logCheckWeeks(_on(_daily(62)), sunday), isNotNull);
    expect(logCheckWeeks(_on({..._daily(62), 62: 57}), sunday), isNotNull);
  });

  test('silent when nobody was on the scale in the first or the last ten days',
      () {
    for (final (from, to, says) in [
      (0, 46, true),
      (0, 45, false),
      (9, 55, true),
      (10, 55, false),
    ]) {
      expect(logCheckWeeks(_on(_daily(to, from: from)), _now),
          says ? isNotNull : isNull,
          reason: '$from to $to');
    }
    // One of this week fills the gap, and says whether weight is the same.
    expect(logCheckWeeks(_on({..._daily(40), 56: 75}), _now), isNotNull);
    expect(logCheckWeeks(_on({..._daily(40), 56: 73}), _now), isNull);
  });

  test('the last two weeks have to be inside the same limits', () {
    DayIntake food(int day, num kcal) => DayIntake(date: _day(day), kcal: kcal);
    // A complete log of somebody who began to eat very little on day 38. The
    // average of all days is 1,361 and would pass.
    expect(
        _says(_weekly(_flat), [
          ..._log(1650, days: 38),
          for (var d = 38; d < 56; d++) food(d, 750),
        ]),
        isNull);
    // On a Monday these are days 42 to 55, and of those the ones with a meal.
    // The average of all days is from 1,307 to 1,366.
    for (final (kcal, says) in const <(num, int?)>[
      (1199, null),
      (1200, 1300),
      (1450, 1350),
      (1451, null),
    ]) {
      expect(
          _says(_weekly(_flat), [
            ..._log(1340, days: 42),
            for (var d = 42; d < 56; d++) food(d, d == 45 ? 0 : kcal),
          ]),
          says,
          reason: '$kcal');
    }
    // On Saturday, day 61, they are days 47 to 60. Nine of 1,400 and five of
    // 750 are 1,168 a day, with five of 1,600 they are 1,471.
    final weeks = logCheckWeeks(_weekly(_flat), DateTime(2026, 12, 26, 9))!;
    int? saturday(num kcal) => checkLog(weeks, [
          ..._log(1400),
          for (var d = 56; d < 61; d++) food(d, kcal),
          food(61, 90000), // today is not over and does not count
        ])?.loggedKcal;
    expect(saturday(750), isNull);
    expect(saturday(1400), 1400);
    expect(saturday(1600), isNull);
    // Nothing logged in them at all.
    expect(checkLog(weeks, _log(1400, days: 47)), isNull);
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

  test('from 60 kg on, and the line rises with the weight up to 120 kg', () {
    for (final (kg, kcal, says) in const <(double, num, int?)>[
      (59.9, 1250, null),
      (60, 1250, 1250),
      (60, 1300, 1300),
      (60, 1301, null),
      (90, 1600, 1600),
      (90, 1601, null),
      (120, 1900, 1900),
      (120, 1901, null),
      (250, 1900, 1900),
      (250, 1901, null),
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

/// What History draws for the days it has read: the pure half of its tab
/// and of the page of one week or month.
///
/// Every date here is a CALENDAR day of the phone's zone, as the meals store
/// it, and is stepped with [addCalendarDays]: across a clock change a day is
/// 23 or 25 hours long.
library;

import 'coerce.dart';
import 'contracts.dart';

/// How far back History looks, and Body's weight chart.
enum HistoryRange {
  days7(7),
  days30(30),
  days90(90),
  all(null);

  const HistoryRange(this.days);

  /// The calendar days it covers, today the last of them; null: every day.
  final int? days;

  /// The range of [days] days; 30 when no range has that many.
  static HistoryRange ofDays(int days) =>
      values.firstWhere((r) => r.days == days, orElse: () => days30);

  /// The stored dates to read at [now], both included; null: no bound.
  ///
  /// It reads tomorrow too: a meal dated tomorrow (a capture time from
  /// another zone, an import, the edge of midnight) is on no other tab, as
  /// Today shows today only.
  ({String? from, String? to}) window(DateTime now) => switch (days) {
        null => (from: null, to: null),
        final n => (
            from: isoDate(addCalendarDays(now, 1 - n)),
            to: isoDate(addCalendarDays(now, 1)),
          ),
      };

  /// [window] with as many days before it, which its average is compared with
  /// ([HistorySummary.change]): one read for both.
  ({String? from, String? to}) windowAndBefore(DateTime now) =>
      switch (days) {
        null => window(now),
        final n => (
            from: isoDate(addCalendarDays(now, 1 - 2 * n)),
            to: window(now).to,
          ),
      };
}

/// What a bar of the chart, or a row of the list, stands for.
enum HistoryStep { day, week, month }

/// While the days from the first meal to today are at most this many, a bar
/// is one day; at most [_maxDaysInWeeks], one week; past that, one month.
const int _maxDaysInDays = 31;
const int _maxDaysInWeeks = 92;

/// The most month bars drawn, so that one meal an import dated 1970 does
/// not squeeze every bar to nothing. Its month is listed all the same.
const int _maxMonthBars = 36;

/// A bar or a row: the days from [first] to [last], both included.
final class HistoryEntry {
  const HistoryEntry(this.step, this.first, this.last, {this.kcal})
      : names = const [];
  const HistoryEntry.day(String date, {this.kcal, this.names = const []})
      : step = HistoryStep.day,
        first = date,
        last = date;

  final HistoryStep step;

  /// ISO dates; a day's two are the same. A day whose stored date is some
  /// other text (imports have stored any) has that text here.
  final String first;
  final String last;

  /// A day's calories, or the average day of a week or month as it is
  /// printed ([AverageDay.shown]). Null without meals.
  final num? kcal;

  /// What was eaten on a day, first to last: its meals that have a name.
  /// Empty for a week or month.
  final List<String> names;
}

/// Rows of the list that stand together, newest first.
final class HistorySection {
  const HistorySection(this.rows, {this.month});

  final List<HistoryEntry> rows;

  /// The month the rows are the days of, by one of its dates: the section's
  /// heading. Null: none.
  final String? month;
}

/// The average of the days that have meals (spec §5.3), without today while
/// it is going on (spec §9, History ranges).
final class AverageDay {
  const AverageDay._(this.kcal, this.macros,
      {required this.days, required this.leavesOutToday, this.unfinished});

  final num kcal;

  /// How many days with meals it is the average of.
  final int days;

  /// [kcal] as every screen prints it: cut, not rounded (spec §5.3).
  int get shown => kcal.truncate();

  /// In whole grams. Null when there are none to show, and when less than
  /// 80 % of the calories come from meals stored with any: meals typed in
  /// with calories only would make the average day look short of protein.
  final ({int protein, int carbs, int fat})? macros;

  /// Whether today has meals that are not in it.
  final bool leavesOutToday;

  /// How many of its [days] have little logged ([_unfinished]), and the
  /// average without them, as it is printed. They count like any day with
  /// meals, but not in silence. Null when there are none.
  final ({int days, int without})? unfinished;

  /// The average of the other days: [shown] when there are none.
  int get _full => unfinished?.without ?? shown;

  /// Those of [averaged] that are clearly not all of a day: less than a third
  /// of the middle one of at least three. A day of one forgotten dinner is
  /// not among them, nor can a short day be told from a day of fasting: the
  /// app says what it counts and leaves nothing out.
  static ({int days, int without})? _unfinished(List<DayIntake> averaged) {
    if (averaged.length < 3) return null;
    final kcals = [for (final d in averaged) d.kcal]..sort();
    final middle = kcals[kcals.length ~/ 2];
    final rest = kcals.where((kcal) => kcal * 3 >= middle);
    if (rest.length == kcals.length) return null;
    return (
      days: kcals.length - rest.length,
      without: (rest.fold<num>(0, (a, b) => a + b) / rest.length).truncate(),
    );
  }

  /// Of [dated] (calendar days) and [strays] (days whose stored date is
  /// none, which count as they are listed).
  ///
  /// [today] is still going on: with breakfast alone in it, it would pull
  /// the average down until dinner. It counts only while no earlier day has
  /// meals, and a later day only when there is nothing else. Both are listed
  /// either way.
  static AverageDay? _of(List<DayIntake> dated, String today,
      [List<DayIntake> strays = const []]) {
    final earlier = [
      ...strays,
      for (final d in dated)
        if (d.date.compareTo(today) < 0) d,
    ];
    final ofToday = _between(today, today, dated);
    final averaged = [earlier, ofToday, dated]
        .firstWhere((days) => days.isNotEmpty, orElse: () => const []);
    if (averaged.isEmpty) return null;
    num sum(num Function(DayIntake d) of) =>
        averaged.fold<num>(0, (a, d) => a + of(d));
    int grams(num Function(DayIntake d) of) =>
        (sum(of) / averaged.length).round();
    final kcal = sum((d) => d.kcal);
    final macros = (
      protein: grams((d) => d.proteinG),
      carbs: grams((d) => d.carbsG),
      fat: grams((d) => d.fatG),
    );
    final known = sum((d) => d.kcalWithMacros) * 5 >= kcal * 4 &&
        macros != (protein: 0, carbs: 0, fat: 0);
    return AverageDay._(kcal / averaged.length, known ? macros : null,
        days: averaged.length,
        unfinished: _unfinished(averaged),
        leavesOutToday: earlier.isNotEmpty && ofToday.isNotEmpty);
  }
}

/// The days with meals that History read for [range] at [at].
final class HistoryRead {
  HistoryRead(this.range, this.days, this.at);

  final HistoryRange range;

  /// Those of the range's window, and as many before it
  /// ([HistoryRange.windowAndBefore]): what its average is compared with. An
  /// open page of the range's oldest week still shows some of them.
  final List<DayIntake> days;

  /// The moment that says which day is today.
  final DateTime at;

  /// What the tab draws.
  late final HistorySummary summary = HistorySummary.range(range, days, at);
}

/// What one page of History draws.
final class HistorySummary {
  HistorySummary._(this.step, this.bars, this.sections, this.average,
      {this.change});

  /// What each of [bars] stands for.
  final HistoryStep step;

  /// Oldest first and without a gap: a day, week or month with no meals is
  /// an empty place in the chart. They end today; days have one more, for
  /// tomorrow, when it has meals.
  final List<HistoryEntry> bars;

  /// Newest first.
  final List<HistorySection> sections;

  /// Null when no day has meals.
  final AverageDay? average;

  /// How many kcal [average] is above that of the [days] days before the
  /// range, as the two are printed; below zero when it is under it. Null for
  /// All and for one week or month, and when either has too few days with
  /// meals to say something ([_comparable]).
  final ({int days, int kcal})? change;

  /// The most calories a row has: the row whose bar has its full length.
  late final num topRow = [
    for (final section in sections)
      for (final row in section.rows) row.kcal ?? 0,
  ].fold<num>(0, (a, b) => a > b ? a : b);

  /// The tab: [range] at [now], over [days] (those before the range's first
  /// day are left out). What a bar and a row stand for follows the days from
  /// the first meal to today, not the range: ten days of meals are ten day
  /// bars in each.
  factory HistorySummary.range(
      HistoryRange range, List<DayIntake> days, DateTime now) {
    final from = range.window(now).from;
    final own = _between(from, null, days);
    final dated = _dated(own);
    final strays = [
      for (final d in own)
        if (!_isDay(d.date)) d,
    ];
    final strayRows = [
      for (final d in strays)
        HistoryEntry.day(d.date, kcal: d.kcal, names: d.names),
    ]..sort(_newestFirst);
    final span = dated.isEmpty
        ? 0
        : calendarDaysBetween(DateTime.parse(dated.first.date), now) + 1;
    final step = span <= _maxDaysInDays
        ? HistoryStep.day
        : span <= _maxDaysInWeeks
            ? HistoryStep.week
            : HistoryStep.month;
    final (bars, sections) = switch (step) {
      HistoryStep.day => _days(dated, strayRows, now),
      HistoryStep.week => _weeks(dated, now, count: (span + 6) ~/ 7),
      HistoryStep.month => _months(dated, now),
    };
    final average = AverageDay._of(dated, isoDate(now), strays);
    ({int days, int kcal})? change;
    if ((range.days, from) case (final n?, final from?)) {
      final before = AverageDay._of(
          _dated([
            for (final d in _between(range.windowAndBefore(now).from, from, days))
              if (d.date != from) d,
          ]),
          from);
      if (average != null && before != null && _comparable(average, before)) {
        change = (days: n, kcal: average.shown - before.shown);
      }
    }
    return HistorySummary._(
      step,
      bars,
      [
        ...sections,
        // Among months a stray has no place of its own: it comes last.
        if (step != HistoryStep.day && strayRows.isNotEmpty)
          HistorySection(strayRows),
      ],
      average,
      change: change,
    );
  }

  /// Whether the average of the days [before] says something about [now]'s:
  /// each has meals on three days (Body's rule for its weights), and on at
  /// least half as many as the other, or a month would be compared with the
  /// few days its log began with, or a few dinners out with a whole month.
  ///
  /// Nor may days with little logged make the difference, on a side of it
  /// where nothing says that they are there: without them it is the same to
  /// a twentieth of the average.
  static bool _comparable(AverageDay now, AverageDay before) =>
      now.days >= 3 &&
      before.days >= 3 &&
      before.days * 2 >= now.days &&
      now.days * 2 >= before.days &&
      ((now.shown - before.shown) - (now._full - before._full)).abs() * 20 <=
          now.shown;

  /// The page of one week or month, day by day: [period] is a bar or a row
  /// of the range [days] were read for.
  ///
  /// The log's first month begins on its first day with meals. One moved
  /// further back, to a day of that month, while the page is open is on it.
  factory HistorySummary.period(
      HistoryEntry period, List<DayIntake> days, DateTime now) {
    final own = _dated(_between(
        period.step == HistoryStep.month
            ? '${_month(period.first)}-01'
            : period.first,
        period.last,
        days));
    final from = own.isNotEmpty && own.first.date.compareTo(period.first) < 0
        ? own.first.date
        : period.first;
    final (:bars, :later) =
        _dayByDay(own, from: from, to: period.last, now: now);
    final rows = [...later, ...bars.reversed];
    return HistorySummary._(
      HistoryStep.day,
      bars,
      [if (rows.isNotEmpty) HistorySection(rows)],
      AverageDay._of(own, isoDate(now)),
    );
  }

  /// A bar and a row for each day. A stray stands where its text sorts.
  static (List<HistoryEntry>, List<HistorySection>) _days(
      List<DayIntake> dated, List<HistoryEntry> strayRows, DateTime now) {
    final (:bars, :later) = dated.isEmpty
        ? (bars: const <HistoryEntry>[], later: const <HistoryEntry>[])
        : _dayByDay(dated, from: dated.first.date, now: now);
    final rows = [...bars, ...strayRows]..sort(_newestFirst);
    return (
      bars,
      [
        ..._underMonths(later),
        if (rows.isNotEmpty) HistorySection(rows),
      ],
    );
  }

  /// [count] bars of a week, counted back from today, the oldest cut where
  /// the log begins; a row for each day.
  static (List<HistoryEntry>, List<HistorySection>) _weeks(
      List<DayIntake> dated, DateTime now,
      {required int count}) {
    final first = dated.first.date;
    final today = isoDate(now);
    final (:bars, :later) = _dayByDay(dated, from: first, now: now);
    return (
      [
        for (var back = count - 1; back >= 0; back--)
          _averaged(
            HistoryStep.week,
            _later(isoDate(addCalendarDays(now, -7 * back - 6)), first),
            isoDate(addCalendarDays(now, -7 * back)),
            dated,
            today,
          ),
      ],
      _underMonths([...later, ...bars.reversed]),
    );
  }

  /// A bar for each of the last months, a row for each that has meals.
  static (List<HistoryEntry>, List<HistorySection>) _months(
      List<DayIntake> dated, DateTime now) {
    final first = dated.first.date;
    final today = isoDate(now);
    final byMonth = <String, List<DayIntake>>{};
    for (final d in dated) {
      (byMonth[_month(d.date)] ??= []).add(d);
    }
    // [day] is any day of the month.
    HistoryEntry month(DateTime day, List<DayIntake> own) => _averaged(
          HistoryStep.month,
          _later(isoDate(DateTime(day.year, day.month)), first),
          isoDate(DateTime(day.year, day.month + 1, 0)),
          own,
          today,
        );
    return (
      [
        for (var back = _maxMonthBars - 1; back >= 0; back--)
          if (DateTime(now.year, now.month - back) case final day)
            // This month's bar stops today, as the chart does.
            month(day,
                _between(null, today, byMonth[_month(isoDate(day))] ?? [])),
      ].skipWhile((bar) => bar.kcal == null).toList(),
      [
        HistorySection([
          for (final own in byMonth.values.toList().reversed)
            month(DateTime.parse(own.first.date), own),
        ]),
      ],
    );
  }

  /// Rows of single days under the month they are in, which has the year
  /// their own label leaves out.
  static List<HistorySection> _underMonths(List<HistoryEntry> days) {
    final months = <String, List<HistoryEntry>>{};
    for (final day in days) {
      (months[_month(day.first)] ??= []).add(day);
    }
    return [
      for (final rows in months.values)
        HistorySection(rows, month: rows.first.first),
    ];
  }
}

/// The week or month [from]..[to], with the average of its [days].
HistoryEntry _averaged(HistoryStep step, String from, String to,
        List<DayIntake> days, String today) =>
    HistoryEntry(step, from, to,
        kcal: AverageDay._of(_between(from, to, days), today)?.shown);

/// The days of a page that shows each one. A day nothing was logged on is
/// among them: a day the photo scan missed is a gap worth seeing.
///
/// [bars], oldest first: every day from [from] to today ([to] when that is
/// sooner), and tomorrow when it has meals. [later], newest first: the days
/// after those that have meals. They can be years ahead (an import), so the
/// empty days before them are left out.
({List<HistoryEntry> bars, List<HistoryEntry> later}) _dayByDay(
    List<DayIntake> dated,
    {required String from,
    String? to,
    required DateTime now}) {
  final byDate = {for (final d in dated) d.date: d};
  final tomorrow = isoDate(addCalendarDays(now, 1));
  var end = byDate.containsKey(tomorrow) ? tomorrow : isoDate(now);
  if (to != null && to.compareTo(end) < 0) end = to;
  final bars = <HistoryEntry>[];
  for (var day = DateTime.parse(from);; day = addCalendarDays(day, 1)) {
    final date = isoDate(day);
    if (date.compareTo(end) > 0) break;
    bars.add(HistoryEntry.day(date,
        kcal: byDate[date]?.kcal, names: byDate[date]?.names ?? const []));
  }
  return (
    bars: bars,
    later: [
      for (final d in dated.reversed)
        if (d.date.compareTo(end) > 0)
          HistoryEntry.day(d.date, kcal: d.kcal, names: d.names),
    ],
  );
}

/// Whether a stored date is a calendar day in [isoDate]'s own form (C17).
/// Imports have stored any text there: DateTime.parse throws on '2026-11-1',
/// reads '2026-11-00' as 31 October, a day nothing was logged on, and
/// '20026-11-05' as a year that sorts before 2026.
bool _isDay(String text) {
  if (text.length != 10) return false;
  final d = DateTime.tryParse(text);
  return d != null && isoDate(d) == text;
}

/// Those of [days] that are calendar days, oldest first.
List<DayIntake> _dated(List<DayIntake> days) => [
      for (final d in days)
        if (_isDay(d.date)) d,
    ]..sort((a, b) => a.date.compareTo(b.date));

/// Those of [days] from [from] to [to], both included, compared as text, as
/// the database compares them; null: no bound.
List<DayIntake> _between(String? from, String? to, List<DayIntake> days) => [
      for (final d in days)
        if ((from == null || d.date.compareTo(from) >= 0) &&
            (to == null || d.date.compareTo(to) <= 0))
          d,
    ];

/// 'YYYY-MM' of an ISO date.
String _month(String date) => date.substring(0, 7);

String _later(String a, String b) => a.compareTo(b) < 0 ? b : a;

int _newestFirst(HistoryEntry a, HistoryEntry b) => b.first.compareTo(a.first);

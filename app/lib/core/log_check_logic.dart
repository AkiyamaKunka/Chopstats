/// The log check on Body: what the last eight whole weeks of the food log say
/// next to a weight that stayed about the same. Pure: nothing here is stored
/// or sent, and no number changes.
///
/// A log mostly counts too little: hidden oil, a drink nobody photographed, a
/// meal that was never logged. The scale can show it, since a body that holds
/// its weight burns what it eats. But the app does not know what a person
/// burns, and two people of one weight differ by hundreds of calories. So it
/// never names that number, and it speaks in one case only: the log holds less
/// than nearly all adults of that weight need. In every other, a log that fits
/// included, it says nothing.
///
/// Only while weight is steady: to somebody who loses weight a line about
/// missing food is of no use and reads as a push to eat less, and there the
/// scale is least sure (water, a new diet). The little that was lost still
/// counts for the log, at the full 7,700 kcal a kg; a little gained is never
/// held against it.
library;

import 'coerce.dart';
import 'contracts.dart';

/// Eight whole weeks: each holds its weekend, and the card changes on Mondays
/// only.
const int _checkedDays = 56;

/// Four days in five need a meal.
const int _leastLoggedDays = 45;

/// A trend needs two weigh-ins in the first and two in the last three weeks.
const int _edgeDays = 21;
const int _leastAtEdge = 2;

/// Weight that moved by at most 1.5 % in the eight weeks stayed about the same.
const double _steadyShare = .015;

/// About what a kilogram of lost weight holds.
const double _kcalPerKg = 7700;

/// Below these the app says nothing: a line about food could reach somebody
/// who eats too little. Under 60 kg there are at most 100 kcal between 1,200
/// and [_nearlyAllNeedMore], and it is where many teenagers are.
const double _leastKg = 60;
const double _leastKcal = 1200;

/// Nearly all adults of [kg] need more than this in a day. It is what a woman
/// of 60 and 155 cm burns at rest, and 190 kcal.
double _nearlyAllNeedMore(double kg) => 10 * kg + 700;

/// The eight weeks a check looks at, and what the scale did in them.
typedef LogCheckWeeks = ({
  /// The first day, a Monday, and the last, a Sunday, as stored dates.
  String from,
  String to,

  /// The middle weigh-in.
  double kg,

  /// The trend; negative while weight falls.
  double kgPerDay,
});

/// What the card says.
typedef LogCheck = ({
  /// The last day of the eight weeks.
  String to,

  /// The average of the days with a meal, to the nearest 50.
  int loggedKcal,
});

/// The last eight weeks, Monday to Sunday, that ended before [now]'s day, and
/// their weigh-ins. Null when these cannot show a trend, when weight moved, or
/// under 60 kg: then no meal has to be read.
LogCheckWeeks? logCheckWeeks(List<WeightEntry> weighIns, DateTime now) {
  final end = addCalendarDays(now, -now.weekday);
  final start = addCalendarDays(end, 1 - _checkedDays);
  final points = <({int day, double kg})>[];
  for (final w in weighIns) {
    if (!isCalendarDay(w.date)) continue;
    final day = calendarDaysBetween(start, DateTime.parse(w.date));
    if (day >= 0 && day < _checkedDays) points.add((day: day, kg: w.kg));
  }
  final early = points.where((p) => p.day < _edgeDays);
  final late = points.where((p) => p.day >= _checkedDays - _edgeDays);
  if (early.length < _leastAtEdge || late.length < _leastAtEdge) return null;
  final kg = _middle([for (final p in points) p.kg]);
  // The middle of the slopes between every two weigh-ins (Theil-Sen): one
  // mistyped weight does not move it.
  final kgPerDay = _middle([
    for (final a in points)
      for (final b in points)
        if (b.day > a.day) (b.kg - a.kg) / (b.day - a.day),
  ]);
  final steady = kgPerDay.abs() * _checkedDays <= _steadyShare * kg;
  if (kg < _leastKg || !steady) return null;
  return (from: isoDate(start), to: isoDate(end), kg: kg, kgPerDay: kgPerDay);
}

/// What the log of [days] says next to [weeks]; null: nothing to say.
LogCheck? checkLog(LogCheckWeeks weeks, List<DayIntake> days) {
  final logged = [
    for (final d in days)
      if (d.kcal > 0 &&
          isCalendarDay(d.date) &&
          d.date.compareTo(weeks.from) >= 0 &&
          d.date.compareTo(weeks.to) <= 0)
        d.kcal,
  ];
  if (logged.length < _leastLoggedDays) return null;
  final average = logged.fold<num>(0, (a, b) => a + b) / logged.length;
  final lost = weeks.kgPerDay < 0 ? -weeks.kgPerDay : 0.0;
  // What the log and the scale account for together, in a day.
  final seen = average + _kcalPerKg * lost;
  if (average < _leastKcal || seen > _nearlyAllNeedMore(weeks.kg)) return null;
  return (to: weeks.to, loggedKcal: (average / 50).round() * 50);
}

/// The middle value; between two, their mean.
double _middle(List<double> values) {
  values.sort();
  final mid = values.length ~/ 2;
  return values.length.isOdd
      ? values[mid]
      : (values[mid - 1] + values[mid]) / 2;
}

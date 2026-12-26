/// Delivering the daily coach notification (user request 2026-08-06).
///
/// On both phones the summary is a card handed to the OS ahead of time
/// (ui/os_summary.dart), built by [summaryForDay]. [maybePostDailySummary]
/// is the POST-at-the-slot path: Android's delivery from August 2026 to the
/// Play push (an in-process Timer plus the 30-minute WorkManager job, which
/// came late or never), kept for a host with no OS scheduler.
///
/// It is guarded by a persisted per-date watermark that each caller reads
/// FRESH (two isolates' SharedPreferences caches never see each other's
/// writes), so two posters cannot both say the same day.
library;

import '../../core/coerce.dart'
    show addCalendarDays, calendarDaysBetween, safeNumber;
import '../../core/contracts.dart';
// format.dart is pure Dart (intl only, no Flutter) — safe to use from the
// headless WorkManager isolate, and it guarantees the notification's
// numbers are computed exactly like the Today screen's.
import '../../ui/format.dart'
    show dailyCalorieTotals, formatKcal, isFoodMeal, isoDate, typicalDayToShow;
import 'coach_summary.dart';

/// Everything the delivery needs, injected so this stays testable with no
/// platform channels (the headless isolate has no BuildContext either).
class DailySummaryDeps {
  const DailySummaryDeps({
    required this.dao,
    required this.reportTime,
    required this.calorieGoal,
    required this.postedDate,
    required this.markPosted,
    required this.present,
    required this.strings,
    required this.now,
  });

  final MealsDao dao;

  /// "HH:mm" — the slot the user chose in Settings.
  final String reportTime;
  final int calorieGoal;

  /// Last date already summarized ('' when never).
  final String postedDate;
  final Future<void> Function(String isoDate) markPosted;
  final Future<void> Function(String title, String body) present;
  final CoachStrings strings;
  final DateTime Function() now;
}

/// How long after a missed slot the summary may still be delivered.
///
/// MEASURED, not guessed: on the user's Honor device the "30-minute"
/// WorkManager job actually ran at 1–6 hour intervals, and last night
/// nothing ran between ~20:00 and 00:52. A 23:34 slot therefore had a
/// 26-minute window against a heartbeat that was hours wide, so the summary
/// was missed and then discarded — every night (2026-08-16 diagnosis).
///
/// Eight hours covers the observed gap while keeping the catch-up honest:
/// a summary that arrives the next morning still describes a day the user
/// remembers. Beyond that it is stale, and silence is better.
const Duration kSummaryGraceWindow = Duration(hours: 8);

/// Summary slots before this hour describe the day that just ended. It was
/// 04:00: a summary at 08:00, set to be read over breakfast, was about the
/// day that had hardly begun, and said there were no meals every morning.
const int kSummaryMorningEndsHour = 12;

/// The calendar day a summary for [slot] describes (C16/C40): the slot's
/// own day, or for a slot before noon the day before. Calendar arithmetic
/// (addCalendarDays), never 24 h, so a DST day is still one day.
///
/// [slotHour]: the hour the user set. Without it, [slot]'s hour, which the
/// night DST starts can move on by one (review, 2026-11-13).
DateTime summaryDayFor(DateTime slot, {int? slotHour}) =>
    summaryIsAboutDayBefore(slotHour ?? slot.hour)
        ? addCalendarDays(slot, -1)
        : DateTime(slot.year, slot.month, slot.day);

/// Whether a summary set for [hour] is about the day before (Settings says
/// so under the time).
bool summaryIsAboutDayBefore(int hour) => hour < kSummaryMorningEndsHour;

/// After this many evenings in a row with nothing logged the summary goes
/// quiet until the next meal (ui/os_summary.dart): it said 'Today: 0 kcal'
/// evening after evening to someone on holiday.
const int kSummaryQuietAfterDays = 3;

/// Whether a summary about [day], said at [at], is about yesterday (or
/// earlier) and must be worded so.
bool summaryIsAboutYesterday(DateTime day, DateTime at) =>
    calendarDaysBetween(day, at) >= 1;

/// The slot at [hour]:[minute] that most recently passed at [now]: today's
/// once it has come, however long ago, else yesterday's if it passed
/// within [kSummaryGraceWindow] (calendar arithmetic: on the fall-back
/// night a 24 h step from 23:30 lands on the SAME date). Null when
/// yesterday's is older. A caller that must honour the window for today's
/// slot too checks it (os_summary.dart's update day).
DateTime? lastSlotWithinGrace(int hour, int minute, DateTime now) {
  DateTime slotOn(DateTime day) =>
      DateTime(day.year, day.month, day.day, hour, minute);
  final today = slotOn(now);
  if (!now.isBefore(today)) return today;
  final yesterday = slotOn(addCalendarDays(now, -1));
  if (now.difference(yesterday) > kSummaryGraceWindow) return null;
  return yesterday;
}

/// Card titles that name the day ('Thu: 1,850 kcal', '周四：…') instead of
/// 'Today' / 'Yesterday'. Android's: an inexact alarm can come after
/// midnight, and a card the boot receiver re-fires can come the next
/// morning, so 'Today' could name the wrong day (review, 2026-11-13). On
/// both phones the nights armed ahead, whose cards can lie unread together.
class SummaryDayNaming {
  const SummaryDayNaming(
      {required this.dayName, required this.title, required this.emptyTitle});

  /// 'Thu' / '周四' for [day].
  final String Function(DateTime day) dayName;
  final String Function(String day, String kcal) title;

  /// The title of a day with no meals.
  final String Function(String day) emptyTitle;
}

/// Post the pending summary if one is due and unposted. Returns true when a
/// notification was actually presented.
///
/// Covers the day whose slot most recently passed — normally today, but
/// after midnight it may still be YESTERDAY, because a throttled background
/// run is often the first chance the app gets. That late run used to be
/// dropped (today's slot hasn't arrived, so nothing matched) and the day was
/// lost for good; it is now caught up within [kSummaryGraceWindow] and
/// titled "Yesterday" so it never names the wrong day. A slot before noon
/// covers the day before it ([summaryDayFor]), titled "Yesterday" too.
Future<bool> maybePostDailySummary(DailySummaryDeps deps) async {
  final now = deps.now();
  final slot = _parseHhmm(deps.reportTime);
  if (slot == null) return false;

  // Which slot most recently passed? Yesterday's may have been missed by
  // a throttled heartbeat — caught up while it is still worth saying.
  final passed = lastSlotWithinGrace(slot.$1, slot.$2, now);
  if (passed == null) return false;

  // The day it describes, which the watermark names.
  final coveredDay = summaryDayFor(passed, slotHour: slot.$1);
  final covered = isoDate(coveredDay);
  if (deps.postedDate == covered) return false; // already said it once

  final summary = await summaryForDay(
    dao: deps.dao,
    day: coveredDay,
    calorieGoal: deps.calorieGoal,
    strings: deps.strings,
    forYesterday: summaryIsAboutYesterday(coveredDay, now),
  );
  await deps.present(summary.title, summary.body);
  await deps.markPosted(covered);
  return true;
}

/// The coach summary for [day], exactly as [maybePostDailySummary] would
/// post it — but with no watermark and no presenting.
///
/// Split out for iOS (2026-09-28): there the OS delivers the notification
/// (no background execution exists to compute it at the slot), so the
/// content has to be built AHEAD of time and handed over. Sharing this one
/// builder is what keeps the pre-armed card and the live card identical.
///
/// [day] is the day DESCRIBED ([summaryDayFor] of the slot). It may be
/// tomorrow: after tonight's slot has passed, the next card describes a day
/// with nothing logged yet, and the empty-day line is the honest content
/// until the user logs something and the card is re-armed.
///
/// [onDay]: the day-named wording ([SummaryDayNaming]).
Future<CoachSummary> summaryForDay({
  required MealsDao dao,
  required DateTime day,
  required int calorieGoal,
  required CoachStrings strings,
  bool forYesterday = false,
  SummaryDayNaming? onDay,
}) async {
  final date = isoDate(day);
  final meals = await dao.mealsBetween(date, date);
  final food = meals.where(isFoodMeal).toList();
  num cal = 0, protein = 0;
  for (final m in food) {
    cal += safeNumber(m.analysis['total_calories']);
    protein += safeNumber(m.analysis['total_protein_g']);
  }

  // Typical day = the median of the prior 7 days, the same number Today
  // shows — anchored to the day being REPORTED, never to the clock, or the
  // covered day lands inside its own baseline.
  // Calendar days (DateTime normalises day underflow), not 24 h steps,
  // which a 25 h DST day would leave on the covered date itself.
  final priorFrom = isoDate(DateTime(day.year, day.month, day.day - 7));
  final priorTo = isoDate(DateTime(day.year, day.month, day.day - 1));
  final prior = await dao.mealsBetween(priorFrom, priorTo);
  final typical = typicalDayToShow(dailyCalorieTotals(prior));

  final summary = buildCoachSummary(
    eatenKcal: cal,
    mealCount: food.length,
    proteinG: protein,
    goalKcal: calorieGoal,
    typicalKcal: typical,
    strings: strings,
    formatKcal: formatKcal,
    forYesterday: forYesterday,
  );
  return onDay == null
      ? summary
      : _namedFor(summary, day, onDay, empty: food.isEmpty);
}

/// The card for a day with nothing logged, built without the database.
/// [last]: the last one before the summary goes quiet
/// ([kSummaryQuietAfterDays]), which says when the next comes.
CoachSummary emptyDaySummary({
  required DateTime day,
  required CoachStrings strings,
  bool forYesterday = false,
  SummaryDayNaming? onDay,
  bool last = false,
}) {
  final summary = buildCoachSummary(
    eatenKcal: 0,
    mealCount: 0,
    proteinG: 0,
    strings: strings,
    formatKcal: formatKcal,
    forYesterday: forYesterday,
    lastBeforeQuiet: last,
  );
  return onDay == null
      ? summary
      : _namedFor(summary, day, onDay, empty: true);
}

CoachSummary _namedFor(CoachSummary s, DateTime day, SummaryDayNaming onDay,
        {required bool empty}) =>
    CoachSummary(
      title: empty
          ? onDay.emptyTitle(onDay.dayName(day))
          : onDay.title(onDay.dayName(day), formatKcal(s.eaten)),
      body: s.body,
      eaten: s.eaten,
      reference: s.reference,
    );

(int, int)? _parseHhmm(String raw) {
  final m = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$').firstMatch(raw.trim());
  if (m == null) return null;
  return (int.parse(m.group(1)!), int.parse(m.group(2)!));
}

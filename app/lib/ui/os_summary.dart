/// The daily-summary delivery on both phones, shared by the app shell and
/// the background run.
///
/// The OS is handed the card for the next slot carrying the summary as it
/// stands NOW ([ReportNotifier.scheduleDailyAt]), and delivers it with the
/// app dead. Everything that can change the content re-arms: launch, every
/// lifecycle transition, a meal saved, a slot edit (di.dart / app.dart) —
/// and the background photo scan (background_glue.dart), so a meal logged
/// with the app closed is in the card the OS delivers.
///
/// iOS since 2026-09-28: the process is suspended seconds after
/// backgrounding, so an in-process Timer never fired there. Android since
/// the Play push (2026-11-13): it used to post from a Timer or from the
/// 30-minute, network-constrained photo job, so the card came late, or
/// never offline or in the Rare and Restricted standby buckets. The
/// Android card is an inexact alarm (notifications.dart): within about an
/// hour of the slot on Android 12+ — later in Doze or battery saver — with
/// no network needed; the user's battery 'Restricted' setting blocks it.
///
/// The nights after the next one are armed too, on their own ids: a day the
/// app is not opened would otherwise have no summary (Android with Watch
/// Camera Roll off has no background job; an iPhone runs none for an app
/// swiped away, or with Background App Refresh off). Any arm rebuilds the
/// whole set; switching the summary off withdraws it. After
/// [kSummaryQuietAfterDays] evenings in a row with nothing logged the
/// summary goes quiet: no card until a meal is logged again, and the last
/// one says so.
///
/// One card a day, on both phones: a day already said — its card
/// delivered by the OS, or posted by the app — is not armed again when
/// the time is moved later that evening (hunt 2026-12-12), unless the new
/// time is [kSummarySaidFor] or more after it: a card that came at noon,
/// because the time was tried out then or the phone has flown west since,
/// has not said the day. Today's card,
/// armed for a later time, is posted when the time is moved to before
/// now, which the card for the new time would replace before it came —
/// once, by whichever engine gets there first (iOS too since the hunt of
/// 2026-12-12; there on an id of its own, [ReportNotifier.iosDailyPostId]).
///
/// Android, besides ([armOsDailySummary]'s `android`):
///   * a card the OS already holds just as it is now (slot, day and text)
///     is left alone: a visit to the app arms up to four times, and each
///     card handed over is a call to the alarm service. Handed over all the
///     same: every card by the first arm of a start of the app, and a card
///     whose slot has come closer since ([_ArmSerial.mayStay]);
///   * every title names the day ('Thu: 1,850 kcal'), since a card can come
///     late; an iPhone's next card says 'Today' or 'Yesterday', and only
///     those after it, which can lie unread together, name theirs;
///   * a card still pending past its slot (a late inexact alarm, or one a
///     force stop took) is posted before the set replaces it — once, by
///     whichever engine gets there first;
///   * the first arm after the update posts the last slot's summary if it
///     passed within the grace window and the old scheme had not posted
///     it.
library;

import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/coerce.dart' show addCalendarDays, calendarDaysBetween;
import '../core/contracts.dart';
import '../services/report/coach_summary.dart' show CoachStrings, CoachSummary;
import '../services/report/daily_summary.dart';
import '../services/report/notifications.dart';
import '../services/settings/app_settings.dart';
import 'coach_strings.dart';
import 'format.dart' show isFoodMeal, isoDate;

/// The slot (UTC instant) of the last daily card the app posted itself —
/// an overdue one, today's when the time is moved to before now, or the
/// update day's — and, after an '@', the day it described ([_markOf]).
/// Both engines read it fresh before posting and write it first, so the
/// two never post the same slot ([_claim], its only writer); an arm does
/// not arm that card's day again.
const String summaryLastPostedSlotPrefsKey = 'summary.last_posted_slot';

/// The cards the last arm handed the OS, each marked like
/// [summaryLastPostedSlotPrefsKey]: the next slot's and those after it (none
/// while the phone shows no notifications: it drops them, and a dropped card
/// has not said its day). The next arm takes those whose slot has passed and that the
/// OS no longer holds for delivered, and records the latest
/// ([summaryLastDeliveredSlotPrefsKey]): a card the OS delivered on time
/// used to be recorded nowhere, so the time moved later that evening armed
/// its day again (hunt 2026-12-12). Dropped whenever the cards are
/// withdrawn, by whoever withdraws them
/// ([ReportNotifier.cancelPendingDaily]): they were not delivered.
const String summaryArmedSlotsPrefsKey = ReportNotifier.armedDailyNotePrefsKey;

/// The latest card of an arm's note ([summaryArmedSlotsPrefsKey]) that the
/// OS delivered, marked like [summaryLastPostedSlotPrefsKey]: an arm does
/// not arm its day again either. Kept apart from the posts' record, which
/// only [_claim] writes: recorded there from what the arm had read as it
/// began, it could put an older card back over one the other engine had
/// just claimed, and both engines posted that card (w2 review, hunt
/// 2026-12-12).
const String summaryLastDeliveredSlotPrefsKey = 'summary.last_delivered_slot';

/// Set by the first Android arm of this scheme; until then the update-day
/// catch-up may run ([armOsDailySummary]).
const String summaryOsSchemePrefsKey = 'summary.os_android_scheme';

/// Android: a card is handed over again, changed or not, once the time left
/// to its slot is below this share of what it was when the card was last
/// handed over. How late an inexact alarm may come is settled when it is
/// set: three quarters of the time then left, and since Android 12 an hour
/// at most (AlarmManagerService.maxTriggerTime). Set at 08:00 and never
/// again, the 21:30 card may come ten hours late on Android 11; so a later
/// visit to the app brings it closer to its time, unless that gains next to
/// nothing.
const double summaryCardRefreshBelow = 0.9;

/// One arm at a time per notifier: every lifecycle transition, launch,
/// meal saved and background run arms, and a resume alone sends three
/// (hidden, inactive, resumed). Arms overlapping each read the same
/// overdue card and each posted it (review: three posts). One runs; the
/// arms asked for meanwhile become ONE more, run after it with the latest
/// request.
final Expando<_ArmSerial> _arms = Expando<_ArmSerial>('summary arms');

class _ArmSerial {
  bool _busy = false;
  Future<void> Function()? _next;
  Completer<void>? _nextDone;

  /// By id, when the card on it was last handed to the OS. Empty at each
  /// start of the app, and of a background run, whose notifier is its own:
  /// a force stop takes the alarms and tells nobody, and the plugin's own
  /// list, which is all the app can ask, still names the cards. So the
  /// first arm hands over all of them.
  final Map<int, DateTime> handedAt = {};

  /// Whether the OS may keep the card it holds on [id], if it is just the
  /// one this arm has for [slot]: little of the time to it has passed since
  /// it was handed over ([summaryCardRefreshBelow]).
  bool mayStay(int id, DateTime slot, DateTime now) {
    final at = handedAt[id];
    return at != null &&
        slot.difference(now) >= slot.difference(at) * summaryCardRefreshBelow;
  }

  Future<void> run(Future<void> Function() job) {
    if (!_busy) return _drive(job);
    _next = job;
    return (_nextDone ??= Completer<void>()).future;
  }

  Future<void> _drive(Future<void> Function() job) async {
    _busy = true;
    try {
      await job();
    } finally {
      final next = _next, done = _nextDone;
      _next = null;
      _nextDone = null;
      _busy = false;
      if (next != null) {
        unawaited(
          _drive(next).then(
            (_) => done!.complete(),
            onError: (Object e, StackTrace st) => done!.completeError(e, st),
          ),
        );
      }
    }
  }
}

/// Arm the daily summary for the next slot and the nights after it, and
/// withdraw it when the summary is off. See the library docs.
///
/// [android]: the Android extras (day-named titles throughout, the overdue
/// post, the update-day post). iOS passes false.
Future<void> armOsDailySummary({
  required MealsDao dao,
  required AppSettings settings,
  required ReportNotifier notifier,
  DateTime Function() now = DateTime.now,
  bool android = false,
  Future<SharedPreferences> Function()? prefs,
}) {
  final serial = _arms[notifier] ??= _ArmSerial();
  return serial.run(
    () => _armOnce(
      serial: serial,
      dao: dao,
      settings: settings,
      notifier: notifier,
      now: now,
      android: android,
      prefs: prefs ?? SharedPreferences.getInstance,
    ),
  );
}

Future<void> _armOnce({
  required _ArmSerial serial,
  required MealsDao dao,
  required AppSettings settings,
  required ReportNotifier notifier,
  required DateTime Function() now,
  required bool android,
  required Future<SharedPreferences> Function() prefs,
}) async {
  if (!settings.summaryEnabled) {
    // Switched off in Settings: nothing may fire. Withdraw whatever is
    // still armed — every lifecycle transition lands here, so a card that
    // outlived the toggle's own cancel is caught on the next one. The
    // note of the cards goes with them: withdrawn, not delivered.
    notifier.cancelDaily();
    await notifier.cancelPendingDaily();
    return;
  }
  // init() is idempotent and, on a first iOS launch, resolves only once the
  // permission dialog is answered — arming before that is a card the OS
  // drops silently.
  await notifier.init();
  // The empty-day line promises automatic logging only where it happens:
  // with Watch Camera Roll on (hunt 2026-12-12).
  final strings = coachStringsFor(
    settings.appLanguage,
    watcherEnabled: settings.watcherEnabled,
  );
  final byDay = summaryDayNamingFor(settings.appLanguage);
  final naming = android ? byDay : null;
  final time = ReportNotifier.parseHhmm(settings.reportTime);
  final at = now();

  // 0. The cards of the last arm the OS has delivered since are said.
  final p = await _freshPrefs(prefs);
  final pending = await notifier.pendingDailyCards();
  await _noteDelivered(p, pending, at);

  // 1. A card to post: on Android the update day's, or one the OS still
  //    holds past its time; on both phones today's, armed for a later
  //    time than the new one. Built, not posted yet.
  _Post? toPost;
  if (android) {
    if (p != null && !(p.getBool(summaryOsSchemePrefsKey) ?? false)) {
      toPost = await _updateDayCard(dao, settings, strings, naming!, time, at);
    }
    toPost ??= await _overdueCard(
      dao,
      settings,
      pending,
      strings,
      naming!,
      time,
      at,
      p,
    );
  }
  toPost ??= await _unsaidCard(
    dao,
    settings,
    pending,
    strings,
    naming,
    time,
    at,
    p,
  );

  // 2. The cards to arm: the next slot and the nights after it, each with
  //    its day as it stands. One read finds the days with a meal: a day not
  //    begun yet can hold one dated ahead (the editor dates one as late as
  //    tomorrow, an import or a camera clock set ahead any day, hunt
  //    2026-12-12), and a morning slot's next night describes the day
  //    already begun (review 2026-11-19). The others get the empty-day text
  //    (logging re-arms and rebuilds them), and those too long after the
  //    last meal none at all ([kSummaryQuietAfterDays]). A day already said
  //    is not armed again: its card posted by this app (the time moved to
  //    before now, then later again that evening) or delivered by the OS
  //    (the time moved later after it came, hunt 2026-12-12) would come
  //    twice. The set starts the night after — one card a day.
  final next = ReportNotifier.nextDailyOccurrence(time, at);
  final first = _postedDay(p, summaryDayFor(next, slotHour: time.hour), next)
      ? (() {
          final d = addCalendarDays(next, 1);
          return DateTime(d.year, d.month, d.day, time.hour, time.minute);
        })()
      : next;
  final slots = [
    for (var k = 0; k < ReportNotifier.dailySetSize; k++)
      k == 0
          ? first
          : (() {
              final d = addCalendarDays(first, k);
              return DateTime(d.year, d.month, d.day, time.hour, time.minute);
            })(),
  ];
  // The day each card DESCRIBES is the day it fires on, or for a slot
  // before noon the day that just ended (C16/C40).
  final days = [
    for (final slot in slots) summaryDayFor(slot, slotHour: time.hour),
  ];
  final withMeals = await _foodDates(
    dao,
    addCalendarDays(days.first, -kSummaryQuietAfterDays),
    days.last,
  );
  final cards = <_ArmedCard>[];
  for (final (k, slot) in slots.indexed) {
    final day = days[k];
    final onDay = k == 0 ? naming : byDay;
    final forYesterday = summaryIsAboutYesterday(day, slot);
    final id = ReportNotifier.dailyReportNotificationId + k;
    if (withMeals.contains(isoDate(day))) {
      final card = await summaryForDay(
        dao: dao,
        day: day,
        calorieGoal: settings.calorieGoal,
        strings: strings,
        forYesterday: forYesterday,
        onDay: onDay,
      );
      cards.add((id: id, slot: slot, day: day, card: card));
      continue;
    }
    // How many days ago the last meal was, up to where it goes quiet.
    final since = [
      for (var d = 1; d <= kSummaryQuietAfterDays; d++)
        if (withMeals.contains(isoDate(addCalendarDays(day, -d)))) d,
    ].firstOrNull;
    // One the phone already holds for the next slot still comes: an older
    // version armed every evening, and nobody told this user that the
    // summary now waits for a meal. It is the last, and says so.
    if (since == null && !(k == 0 && pending.any((c) => c.slot == slot))) {
      continue;
    }
    final card = emptyDaySummary(
      day: day,
      strings: strings,
      forYesterday: forYesterday,
      onDay: onDay,
      last: since == null || since == kSummaryQuietAfterDays,
    );
    cards.add((id: id, slot: slot, day: day, card: card));
  }

  // 3. A pending card that fired while the cards were built has been
  //    delivered by the OS: posting it as well would be a second alert.
  final pendingPost = toPost?.pending;
  if (pendingPost != null) {
    final still = await notifier.pendingDailyCards();
    if (!still.any(
      (c) => c.id == pendingPost.id && c.slot == pendingPost.slot,
    )) {
      toPost = null;
    }
  }

  // 4. Arm the set BEFORE posting: it replaces the overdue card's alarm,
  //    so the OS cannot deliver it after the app has.
  // Belt and braces: a live in-process Timer must never coexist with the
  // OS card (it would re-post the same slot at the next resume).
  notifier.cancelDaily();
  // Noted before the OS is handed them: an arm cut short leaves a card
  // the next arm may say again, never one it takes for delivered. A phone
  // that shows no notifications drops them all: noted, a card nobody saw
  // counted as that day's summary once they were allowed.
  final shown = await notifier.summaryNotificationsEnabled() != false;
  await _noteArmed(p, shown ? cards : const []);
  final held = {for (final c in pending) c.id: c};
  // A night the new set leaves out: its card goes. Only one still pending,
  // for taking an id back takes the card on it from the screen too.
  for (final id in held.keys) {
    if (!cards.any((c) => c.id == id)) await notifier.withdrawDaily(id);
  }
  notifier.summaryWaitsForMeal = cards.isEmpty;
  for (final c in cards) {
    final id = c.id;
    final mayStay = android && serial.mayStay(id, c.slot, at);
    await notifier.scheduleDailyAt(
      id: id,
      when: c.slot,
      title: c.card.title,
      body: c.card.body,
      day: c.day,
      held: mayStay ? held[id] : null,
    );
    // One that changed while it might have stayed keeps the older time: it
    // is at most handed over again a little sooner.
    if (!mayStay) serial.handedAt[id] = at;
  }
  notifier.summaryArms.value++;

  // 5. Post (claimed in step 1, so once across both engines).
  final post = toPost;
  if (post != null) {
    await notifier.showDailySummary(
      post.card.title,
      post.card.body,
      id: android
          ? ReportNotifier.dailyReportNotificationId
          : ReportNotifier.iosDailyPostId,
      payload: ReportNotifier.dailySlotPayload(post.slot, day: post.day),
    );
  }
  if (android) {
    try {
      await (await prefs()).setBool(summaryOsSchemePrefsKey, true);
    } catch (_) {}
  }
}

/// A card of the set: its id, its slot, the day it describes, its text.
typedef _ArmedCard = ({
  int id,
  DateTime slot,
  DateTime day,
  CoachSummary card,
});

/// A summary the app posts itself: the slot it stands for, the day it
/// describes, the card the OS still holds for them, if any, and its text.
typedef _Post = ({
  DateTime slot,
  DateTime day,
  PendingDailyCard? pending,
  CoachSummary card,
});

/// The dates from [from] to [to] that already hold a food meal, as
/// [isoDate] writes them: on the days ahead, meals dated ahead.
Future<Set<String>> _foodDates(
  MealsDao dao,
  DateTime from,
  DateTime to,
) async => {
  for (final m in await dao.mealsBetween(isoDate(from), isoDate(to)))
    if (isFoodMeal(m)) m.date,
};

Future<SharedPreferences?> _freshPrefs(
  Future<SharedPreferences> Function() prefs,
) async {
  try {
    final p = await prefs();
    await p.reload();
    return p;
  } catch (_) {
    return null;
  }
}

/// The latest card the OS still holds past its slot, within the grace
/// window and not already posted by either engine, with its content built
/// now. Older ones are dropped: their alarms are replaced by the arm.
Future<_Post?> _overdueCard(
  MealsDao dao,
  AppSettings settings,
  List<PendingDailyCard> pending,
  CoachStrings strings,
  SummaryDayNaming naming,
  ({int hour, int minute}) time,
  DateTime at,
  SharedPreferences? p,
) async {
  final due = [
    for (final c in pending)
      if (!c.slot.isAfter(at) && at.difference(c.slot) <= kSummaryGraceWindow)
        c,
  ];
  if (due.isEmpty) return null;
  final card = due.last; // the most recent slot
  final day = card.day ?? summaryDayFor(card.slot, slotHour: time.hour);
  if (!await _claim(p, card.slot, day, at)) return null;
  return (
    slot: card.slot,
    day: day,
    pending: card,
    card: await summaryForDay(
      dao: dao,
      day: day,
      calorieGoal: settings.calorieGoal,
      strings: strings,
      onDay: naming,
    ),
  );
}

/// A card the OS still holds for a later slot whose day no card of the
/// new set describes: the time was moved to before now (Settings), so the
/// set re-armed for it starts with a later day, and would replace the
/// card of a day still unsaid — today's, armed for the old, later time.
/// The old scheme's 30-minute job posted the passed slot that evening
/// (review 2026-11-19); it is posted now, claimed like an overdue card,
/// with the day's meals as they stand. iOS too (hunt 2026-12-12): there
/// the day had no summary at all. [naming]: Android's; null on iOS, whose
/// title says Today or Yesterday as it is posted.
Future<_Post?> _unsaidCard(
  MealsDao dao,
  AppSettings settings,
  List<PendingDailyCard> pending,
  CoachStrings strings,
  SummaryDayNaming? naming,
  ({int hour, int minute}) time,
  DateTime at,
  SharedPreferences? p,
) async {
  final firstDay = summaryDayFor(
    ReportNotifier.nextDailyOccurrence(time, at),
    slotHour: time.hour,
  );
  DateTime dayOf(PendingDailyCard c) => c.day ?? summaryDayFor(c.slot);
  final unsaid = [
    for (final c in pending)
      if (c.slot.isAfter(at) && calendarDaysBetween(dayOf(c), firstDay) > 0) c,
  ];
  if (unsaid.isEmpty) return null;
  final card = unsaid.last; // the latest day
  if (!await _claim(p, card.slot, dayOf(card), at)) return null;
  return (
    slot: card.slot,
    day: dayOf(card),
    pending: card,
    card: await summaryForDay(
      dao: dao,
      day: dayOf(card),
      calorieGoal: settings.calorieGoal,
      strings: strings,
      forYesterday: summaryIsAboutYesterday(dayOf(card), at),
      onDay: naming,
    ),
  );
}

/// The first Android arm after the update: if the last slot passed within
/// the grace window and the old scheme's watermark does not have it, its
/// card — the old scheme posted from a Timer or the background job, and
/// nothing of the new one is armed yet. Only for an install the old scheme
/// had already posted on: a fresh install says nothing until its first
/// slot.
///
/// The old scheme's watermark is the slot's own date: before the night
/// rule a 00:30 summary was 'Today', so for a slot before 04:00 it never
/// equals the day the card describes (review 2026-11-19: a card about the
/// day before at whatever hour the app first ran, after the old build's
/// own 00:30 card). It is read, and written, in those terms.
Future<_Post?> _updateDayCard(
  MealsDao dao,
  AppSettings settings,
  CoachStrings strings,
  SummaryDayNaming naming,
  ({int hour, int minute}) time,
  DateTime at,
) async {
  final String posted;
  try {
    posted = await settings.freshSummaryPostedDate();
  } catch (_) {
    return null;
  }
  if (posted.isEmpty) return null;
  final slot = lastSlotWithinGrace(time.hour, time.minute, at);
  // lastSlotWithinGrace bounds yesterday's slot only.
  if (slot == null || at.difference(slot) > kSummaryGraceWindow) return null;
  if (isoDate(slot) == posted) return null;
  final day = summaryDayFor(slot, slotHour: time.hour);
  final p = await _freshPrefs(SharedPreferences.getInstance);
  if (!await _claim(p, slot, day, at)) return null;
  try {
    await settings.markSummaryPosted(isoDate(slot));
  } catch (_) {}
  return (
    slot: slot,
    day: day,
    pending: null,
    card: await summaryForDay(
      dao: dao,
      day: day,
      calorieGoal: settings.calorieGoal,
      strings: strings,
      onDay: naming,
    ),
  );
}

/// Records ([summaryLastDeliveredSlotPrefsKey]) the latest card of the
/// last arm ([summaryArmedSlotsPrefsKey]) that the OS has delivered since:
/// its slot has passed and the OS no longer holds it. One the OS still
/// holds past its slot was not delivered (a late alarm, or one a force
/// stop took): the overdue rule's. Each arm notes cards after its own
/// time only, so a card recorded here is the latest yet.
Future<void> _noteDelivered(
  SharedPreferences? p,
  List<PendingDailyCard> pending,
  DateTime at,
) async {
  final armed = p?.getStringList(summaryArmedSlotsPrefsKey);
  if (p == null || armed == null || armed.isEmpty) return;
  final held = {for (final c in pending) c.slot.millisecondsSinceEpoch};
  String? latest;
  DateTime? latestSlot;
  for (final mark in armed) {
    final slot = _readMark(mark)?.slot;
    if (slot == null ||
        slot.isAfter(at) ||
        held.contains(slot.millisecondsSinceEpoch)) {
      continue;
    }
    if (latestSlot == null || slot.isAfter(latestSlot)) {
      latest = mark;
      latestSlot = slot;
    }
  }
  if (latest == null) return;
  try {
    await p.setString(summaryLastDeliveredSlotPrefsKey, latest);
  } catch (_) {}
}

/// Notes the cards this arm hands the OS ([summaryArmedSlotsPrefsKey]).
Future<void> _noteArmed(
  SharedPreferences? p,
  List<_ArmedCard> cards,
) async {
  try {
    await p?.setStringList(summaryArmedSlotsPrefsKey, [
      for (final c in cards) _markOf(c.slot, c.day),
    ]);
  } catch (_) {}
}

/// How long a card counts as its day's summary: for a new time this long
/// after it, or longer, the day is armed again. The card came with the
/// meals so far (the time tried out at 14:02 and set back to 21:30; a card
/// set in Shanghai that came over the Pacific, at 07:30 of the same date in
/// Chicago), and the evening had no summary. Longer than the time can
/// reasonably be moved on the same evening: 20:30 to 01:00 is 4.5 hours.
const Duration kSummarySaidFor = Duration(hours: 5);

/// Whether a card already said [day], for one at [slot] to say it twice:
/// the last one this app posted itself (either engine, [_claim]) or the
/// latest the OS delivered ([_noteDelivered]), less than [kSummarySaidFor]
/// before [slot].
bool _postedDay(SharedPreferences? p, DateTime day, DateTime slot) {
  for (final key in [
    summaryLastPostedSlotPrefsKey,
    summaryLastDeliveredSlotPrefsKey,
  ]) {
    final said = _readMark(p?.getString(key));
    if (said != null &&
        calendarDaysBetween(said.day, day) == 0 &&
        slot.difference(said.at) < kSummarySaidFor) {
      return true;
    }
  }
  return false;
}

/// A card's mark ([summaryLastPostedSlotPrefsKey]): its slot, a UTC
/// instant, and the day it describes, as its payload keeps them
/// ([ReportNotifier.dailySlotPayload]). The day is not worked out from
/// the slot again: on the night DST starts where clocks jump at 03:00
/// (Europe/Athens) a 03:30 slot normalises to 04:30, whose own hour says
/// 'not a night slot', and the day after the one it described was taken
/// for said and never armed (wave-1 review, hunt 2026-12-12).
///
/// [at]: when the app posted it, for a card that stood for another time
/// than it came at (today's 21:30 card, posted at 14:02 as the time was
/// moved to 14:00). Without it the card came at its slot.
String _markOf(DateTime slot, DateTime day, {DateTime? at}) => [
  slot.toUtc().toIso8601String(),
  isoDate(day),
  if (at != null) at.toUtc().toIso8601String(),
].join('@');

/// A mark read back ([_markOf]): the slot, local, the day, and when the
/// card came. A mark written before it kept the day (1.9.0 and earlier) is
/// the slot alone: the slot's own day then.
({DateTime slot, DateTime day, DateTime at})? _readMark(String? mark) {
  if (mark == null) return null;
  final parts = mark.split('@');
  final slot = DateTime.tryParse(parts.first)?.toLocal();
  if (slot == null) return null;
  final day = parts.length > 1 ? DateTime.tryParse(parts[1]) : null;
  final at = parts.length > 2 ? DateTime.tryParse(parts[2])?.toLocal() : null;
  return (
    slot: slot,
    day: day == null
        ? summaryDayFor(slot)
        : DateTime(day.year, day.month, day.day),
    at: at ?? slot,
  );
}

/// Claims [slot], which describes [day], for this engine's post at [at]:
/// false when either engine already has. Read fresh and written in one step, as
/// soon as the post is decided, so the other engine's window is the
/// store's own round trip (a claimed post later dropped — the OS fired it
/// meanwhile — loses nothing: the OS delivered it). Without a store, true.
Future<bool> _claim(
  SharedPreferences? p,
  DateTime slot,
  DateTime day,
  DateTime at,
) async {
  if (p == null) return true;
  try {
    await p.reload();
  } catch (_) {}
  final said = _readMark(p.getString(summaryLastPostedSlotPrefsKey));
  if (said != null && said.slot.isAtSameMomentAs(slot)) return false;
  try {
    await p.setString(
      summaryLastPostedSlotPrefsKey,
      _markOf(slot, day, at: at),
    );
  } catch (_) {}
  return true;
}

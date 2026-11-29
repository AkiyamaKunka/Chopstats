/// SPIKE BUILD ONLY (2026-11-29; an internal TestFlight build, never merged,
/// never submitted): mealtime reminders with a Check photos button, for the
/// owner's 2-3 days of tests on their own phone (iPhone only).
///
/// At each time a card comes with fixed text and one button, Check photos
/// (检查照片). iOS runs no app code when a scheduled card shows, so the text
/// cannot say what is waiting; the button can do the work: iOS hands the
/// tap to the app in the background, without opening it, and
/// ios/Runner/MealtimeSpike.swift runs the background photo check there
/// (the Check new photos action's runner) and puts a card saying what
/// happened in the reminder's place. The button is registered natively, in
/// category [mealtimeCategoryId] (this library only names it on each card),
/// without the foreground option and without asking for an unlock: the
/// spike measures what a locked phone can do.
///
/// Scheduled like the daily summary (os_summary.dart): one-shot cards at
/// absolute instants, through flutter_local_notifications' zonedSchedule
/// in UTC (no time-zone database, as there), two days ahead
/// ([mealtimeDaysAhead]), re-armed with the summary's hooks (launch, every
/// lifecycle change, each background run). Not a repeating trigger: with
/// UTC its wall-clock time would move by an hour at a DST change. Each
/// day's card has its own id ([mealtimeIdFor]), and a re-arm cancels only
/// cards still pending, so a delivered reminder stays in Notification
/// Center. The result card a tap posts has an identifier of its own
/// (MealtimeSpike.resultId: iOS clears the reminder's as it dismisses the
/// card the button was on), and takes the reminder away itself.
///
/// Only this build withdraws these cards: switched off, a re-arm cancels
/// every pending one. Another build installed over it has no handler for
/// the button, so the owner switches the reminders off first (the group's
/// footer says so), and at most two days of cards are ever pending.
library;

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

/// MUST equal MealtimeSpike.categoryId (ios/Runner/MealtimeSpike.swift).
const String mealtimeCategoryId = 'MEALTIME';

/// MUST equal MealtimeSpike.actionId: the button's identifier.
const String mealtimeActionId = 'CHECK_PHOTOS';

/// MUST equal MealtimeSpike.channelName: `ensureCategory {language}`
/// registers the category again with the button named in [language].
const String mealtimeChannelName = 'dev.calorietracker/mealtime';

/// Off by default ([MealtimeSettings.on]).
const String mealtimeOnPrefsKey = 'spike.mealtime_on';

/// The two times, 'HH:mm,HH:mm'.
const String mealtimeTimesPrefsKey = 'spike.mealtime_times';

/// After lunch and after dinner (the options report, section 3).
const List<String> mealtimeDefaultTimes = ['13:30', '20:00'];

/// How many days of cards one arm hands iOS, today included (2 a day). Two
/// (data review, 2026-11-29; it was 7): every launch, lifecycle change and
/// background run re-arms them, and a build installed over this one with
/// the reminders still on gets at most two days of cards it cannot
/// withdraw, whose button does nothing there.
const int mealtimeDaysAhead = 2;

/// The daily cards' ids: [mealtimeIdBase] + day of the year × 10 + the
/// time's index. Clear of every other card's (the summary's 9001 up, the
/// meal group's 9100, meal cards from 100 and from 10000 to 8,650,000 in
/// background runs: those are time-derived and can reach this range, but
/// a meal card that took one would only replace a reminder card).
const int mealtimeIdBase = 920000;

/// The test card's ids: [mealtimeTestIdBase] up.
const int mealtimeTestIdBase = 930000;

/// Every id this library hands out.
bool isMealtimeId(int id) => id >= mealtimeIdBase && id < mealtimeTestIdBase + 10000;

/// A card's payload: what it is, and its slot. Nothing reads it on a tap
/// (MealReveal.fromPayload answers null for it).
const String mealtimePayloadPrefix = 'mealtime:';

/// The reminders' settings.
class MealtimeSettings {
  const MealtimeSettings({required this.on, required this.times});
  final bool on;

  /// Two 'HH:mm' times.
  final List<String> times;

  MealtimeSettings copyWith({bool? on, List<String>? times}) =>
      MealtimeSettings(on: on ?? this.on, times: times ?? this.times);
}

/// [hhmm] when it is a 24-hour 'HH:mm', else null.
({int hour, int minute})? parseMealtime(String hhmm) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(hhmm.trim());
  if (m == null) return null;
  final h = int.parse(m.group(1)!), min = int.parse(m.group(2)!);
  if (h > 23 || min > 59) return null;
  return (hour: h, minute: min);
}

/// What [prefs] holds; the defaults for anything missing or unreadable.
MealtimeSettings readMealtimeSettings(SharedPreferences prefs) {
  bool on;
  List<String> times;
  try {
    on = prefs.getBool(mealtimeOnPrefsKey) ?? false;
  } catch (_) {
    on = false;
  }
  try {
    final stored = (prefs.getString(mealtimeTimesPrefsKey) ?? '').split(',');
    times = [
      for (var i = 0; i < mealtimeDefaultTimes.length; i++)
        i < stored.length && parseMealtime(stored[i]) != null
            ? stored[i].trim()
            : mealtimeDefaultTimes[i],
    ];
  } catch (_) {
    times = mealtimeDefaultTimes;
  }
  return MealtimeSettings(on: on, times: times);
}

Future<void> writeMealtimeSettings(
    SharedPreferences prefs, MealtimeSettings s) async {
  await prefs.setBool(mealtimeOnPrefsKey, s.on);
  await prefs.setString(mealtimeTimesPrefsKey, s.times.join(','));
}

/// The day of the year of [day], 1 to 366.
int _dayOfYear(DateTime day) =>
    DateTime.utc(day.year, day.month, day.day)
        .difference(DateTime.utc(day.year, 1, 1))
        .inDays +
    1;

/// The id of the card for the time at [slot] on [day].
int mealtimeIdFor(DateTime day, int slot) =>
    mealtimeIdBase + _dayOfYear(day) * 10 + slot;

/// The cards to hand iOS at [now]: for each of [days] days from today, each
/// valid time in [times] that is still to come, earliest first. A time
/// that does not parse is left out. DST-safe: each one is built from the
/// wall clock of its own day.
List<({int id, DateTime when, int slot})> mealtimeSlots(
    List<String> times, DateTime now,
    {int days = mealtimeDaysAhead}) {
  final out = <({int id, DateTime when, int slot})>[];
  for (var d = 0; d < days; d++) {
    for (final (slot, hhmm) in times.indexed) {
      final t = parseMealtime(hhmm);
      if (t == null) continue;
      final when = DateTime(now.year, now.month, now.day + d, t.hour, t.minute);
      if (!when.isAfter(now)) continue;
      out.add((id: mealtimeIdFor(when, slot), when: when, slot: slot));
    }
  }
  out.sort((a, b) => a.when.compareTo(b.when));
  return out;
}

/// The schedule call, for tests: [id] at [when] with [body] and [payload].
typedef MealtimeScheduler = Future<void> Function(
    int id, DateTime when, String body, String payload);

/// Arms, re-arms and withdraws the reminders, and sends the test card.
/// Never throws from [arm]: a card that cannot be armed now is armed at the
/// next hook.
class MealtimeReminders {
  MealtimeReminders({
    required this.body,
    this.language,
    FlutterLocalNotificationsPlugin? plugin,
    Future<SharedPreferences> Function()? prefs,
    DateTime Function()? clock,
    MealtimeScheduler? scheduler,
    Future<List<int>> Function()? pendingIds,
    Future<void> Function(int id)? canceller,
    Future<void> Function(String language)? ensureCategory,
  })  : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _prefs = prefs ?? SharedPreferences.getInstance,
        _clock = clock ?? DateTime.now,
        // ignore: prefer_initializing_formals
        _scheduler = scheduler,
        // ignore: prefer_initializing_formals
        _pendingIds = pendingIds,
        // ignore: prefer_initializing_formals
        _canceller = canceller,
        // ignore: prefer_initializing_formals
        _ensureCategory = ensureCategory;

  /// The card's text in the app's language now (app_en.arb reminderBody).
  final String Function() body;

  /// The app's language setting now ('system', 'en', 'zh'): the native
  /// side names the button in it.
  final String Function()? language;

  final FlutterLocalNotificationsPlugin _plugin;
  final Future<SharedPreferences> Function() _prefs;
  final DateTime Function() _clock;
  final MealtimeScheduler? _scheduler;
  final Future<List<int>> Function()? _pendingIds;
  final Future<void> Function(int id)? _canceller;
  final Future<void> Function(String language)? _ensureCategory;

  /// The language this object last registered the category in: it is
  /// registered again only when that changes (iOS review, 2026-11-29: every
  /// lifecycle change and every background run registered it again).
  String? _registered;

  static const MethodChannel _channel = MethodChannel(mealtimeChannelName);

  /// The card's look on iPhone: the button's category, a banner with its
  /// sound while the app is open too (as every other card of the app),
  /// grouped on its own thread.
  static const DarwinNotificationDetails iosDetails = DarwinNotificationDetails(
    categoryIdentifier: mealtimeCategoryId,
    threadIdentifier: 'mealtime',
    presentBanner: true,
    presentList: true,
    presentSound: true,
  );

  Future<MealtimeSettings> settings() async {
    final p = await _prefs();
    try {
      await p.reload();
    } catch (_) {}
    return readMealtimeSettings(p);
  }

  Future<void> update(MealtimeSettings s) async {
    await writeMealtimeSettings(await _prefs(), s);
    await arm();
  }

  /// Hands iOS the next two days' cards when the reminders are on, after
  /// withdrawing the ones still pending that the new set does not have
  /// (the times moved, or the reminders were switched off). Delivered
  /// cards are never touched. Never throws.
  Future<void> arm() async {
    try {
      final s = await settings();
      await _category();
      final wanted = s.on ? mealtimeSlots(s.times, _clock()) : const [];
      final ids = {for (final w in wanted) w.id};
      for (final id in await _pending()) {
        if (id >= mealtimeIdBase && id < mealtimeTestIdBase && !ids.contains(id)) {
          await _cancel(id);
        }
      }
      final text = body();
      for (final w in wanted) {
        await _schedule(w.id, w.when, text,
            '$mealtimePayloadPrefix${w.when.toUtc().toIso8601String()}');
      }
    } catch (_) {
      // The next hook arms them.
    }
  }

  /// A card [after] from now, as the reminders' own (the Settings button):
  /// whether the reminders are on or not. Returns when it comes.
  Future<DateTime> sendTest({Duration after = const Duration(minutes: 1)}) async {
    await _category();
    final when = _clock().add(after);
    final id = mealtimeTestIdBase + (when.millisecondsSinceEpoch ~/ 1000) % 10000;
    await _schedule(id, when, body(),
        '${mealtimePayloadPrefix}test:${when.toUtc().toIso8601String()}');
    return when;
  }

  /// The button's category in the app's language now, when this object has
  /// not registered it in that language yet. The launch registers it too,
  /// in the language stored then (AppDelegate.swift).
  Future<void> _category() async {
    final lang = language?.call() ?? 'system';
    if (_registered == lang) return;
    final ensure = _ensureCategory;
    try {
      if (ensure != null) {
        await ensure(lang);
      } else {
        await _channel.invokeMethod<void>('ensureCategory', {'language': lang});
      }
      _registered = lang;
    } catch (_) {
      // Registered at launch anyway; the next arm tries again.
    }
  }

  Future<List<int>> _pending() async {
    final seam = _pendingIds;
    if (seam != null) return seam();
    if (_scheduler != null) return const [];
    return [for (final p in await _plugin.pendingNotificationRequests()) p.id];
  }

  Future<void> _cancel(int id) async {
    final seam = _canceller;
    if (seam != null) return seam(id);
    await _plugin.cancel(id: id);
  }

  Future<void> _schedule(int id, DateTime when, String text, String payload) async {
    final seam = _scheduler;
    if (seam != null) return seam(id, when, text, payload);
    await _plugin.zonedSchedule(
      id: id,
      title: null,
      body: text,
      // An absolute instant, as the summary's (notifications.dart).
      scheduledDate: tz.TZDateTime.from(when, tz.UTC),
      notificationDetails: const NotificationDetails(iOS: iosDetails),
      payload: payload,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }
}

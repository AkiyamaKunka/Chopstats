/// How far back a catch-up starts for photos that had to wait.
///
/// Watch Camera Roll checks the photos of its look-back window (2 days by
/// default). It can be unable to work for longer than that: the key is
/// refused, the balance is empty, there is no network, the app is not
/// opened. The photos taken before the window were then never checked, and
/// nothing said so, while Settings says of a pause that photos are kept.
///
/// A catch-up therefore starts at the mark, the newest photo that was
/// checked (ui/background_glue.dart backgroundWatermarkPrefsKey), when the
/// mark lies before the window: what was taken between the two had to wait.
/// Both engines ask here ([CatchUpReach.begin]), the app's catch-up and the
/// background run: each moves the mark over what it covers, so one that
/// started at the window would leave the mark past the photos that wait.
///
/// It never starts
///
///  * more than the widest look-back window there is ago (30 days);
///  * before [catchUpFromPrefsKey]: the start of the window at the moment
///    Watch Camera Roll was switched on, or the user chose to look back
///    less ([startCatchUpsAt]). Photos from a time when it was off are the
///    user's own business. So are those the app was not allowed to see: with
///    no access to the photos, or to selected ones only, the scan keeps to
///    its window, and full access given later counts as switching on. A
///    phone with none stored (an update from a version that kept none) gets
///    the window's start of its first scan, so an old mark on its own proves
///    nothing.
///
/// And it does not send photos unasked when
///
///  * more than [catchUpSendLimit] photos wait in all: that many analyses
///    at once, for days long past, would surprise the user;
///  * some were taken before the window of the moment the user agreed to
///    send photos to a new AI service ([askBeforeSending]);
///  * the service has answered about other photos, and these stay without a
///    verdict all the same, for as many days as a new photo is tried (the
///    window): a photo that fails the same way each time is not sent for a
///    month.
///
/// The scan then keeps to its window, and Today says how many photos may
/// not be checked, with Photo Coverage one tap away ([UncheckedPhotos]).
///
/// The user can agree to another service, or choose to look back less, while
/// a catch-up runs. So the scan asks again for each photo, before it is read
/// and right before it is sent ([ReachesBack.maySend]).
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/contracts.dart' show PhotoIntake;

/// How many photos may wait, those of the look-back window included, for a
/// catch-up to send the ones from before the window by itself.
const int catchUpSendLimit = 20;

/// No catch-up starts before this instant ([startCatchUpsAt]). Instants are
/// stored in UTC, as the mark is.
const String catchUpFromPrefsKey = 'background.catch_up_from_iso';

/// Photos taken before this instant are not sent from before the window
/// ([askBeforeSending]).
const String catchUpAskPrefsKey = 'background.catch_up_ask_iso';

/// Since when the photos after a mark stay without a verdict though the AI
/// service answers: {from: where the catch-up starts, at: when that was
/// first seen}.
const String catchUpTriedPrefsKey = 'background.catch_up_tried';

/// True from when the app may not read every photo of the library until it
/// may ([notePhotoAccess]).
const String catchUpNoAccessPrefsKey = 'background.catch_up_no_access';

/// The [UncheckedPhotos] Today tells the user about.
const String uncheckedPhotosPrefsKey = 'background.unchecked_photos';

/// Photos from before the look-back window that no scan sends by itself:
/// taken from [from] up to [before]. [count] is an upper bound: a photo that
/// was checked and found not to be food counts when its verdict is not
/// remembered (photo_hash_memory.dart), since only reading it would tell.
typedef UncheckedPhotos = ({int count, DateTime from, DateTime before});

/// An intake whose scans can start before the look-back window
/// (LibraryPhotoIntake).
abstract interface class ReachesBack {
  /// Where the look-back window starts now.
  DateTime get windowStart;

  /// The earliest a scan may start now.
  DateTime get widestStart;

  /// The photos taken at or after [from], after [checkedThrough] and before
  /// [before], that look unchecked: those from before the window, and all of
  /// them. [capped]: there are more photos than one listing shows. Throws
  /// when the library does.
  Future<({int beforeWindow, int all, bool capped})> uncheckedSince(
      DateTime from,
      {DateTime? checkedThrough,
      DateTime? before});

  /// Whether the app may read every photo of the library; null: the phone
  /// does not say.
  Future<bool?> hasFullAccess();

  /// Whether a photo taken at a time may be sent by itself now. Asked for
  /// each photo a scan offers, before it is read and once more right before
  /// it is sent; one that may not is left unread, or let go unsent.
  set maySend(bool Function(DateTime takenAt)? rule);

  /// Whether the last scan left a photo unread: the scan paused, was out of
  /// time or was switched off, the app was left, or [maySend] said no.
  bool get leftUnread;
}

/// No catch-up starts before [windowStart], the start of the look-back
/// window at [now], from now on: Watch Camera Roll is switched on, or looks
/// back less. What Today says of older photos goes with it.
Future<void> startCatchUpsAt(SharedPreferences prefs, DateTime windowStart,
    {required DateTime now}) async {
  await _moveForward(prefs, catchUpFromPrefsKey, windowStart, now);
  await forgetUncheckedPhotos(prefs);
}

/// Notes whether the app may read every photo of the library at [now], as the
/// phone says it ([access]; null: it does not say). From when it may again no
/// catch-up starts before [windowStart], as when Watch Camera Roll is
/// switched on. False: this one keeps to its window.
Future<bool> notePhotoAccess(
    SharedPreferences prefs, bool? access, DateTime windowStart,
    {required DateTime now}) async {
  final hadNone = prefs.getBool(catchUpNoAccessPrefsKey) ?? false;
  if (access == false) {
    if (!hadNone) await prefs.setBool(catchUpNoAccessPrefsKey, true);
    return false;
  }
  if (!hadNone) return true;
  if (access == true) {
    await startCatchUpsAt(prefs, windowStart, now: now);
    await prefs.remove(catchUpNoAccessPrefsKey);
  }
  return false;
}

/// The user agrees at [now] to send photos to a new AI service. Those from
/// before [windowStart], the look-back window the agreement names, are not
/// sent to it unasked.
Future<void> askBeforeSending(SharedPreferences prefs, DateTime windowStart,
        {required DateTime now}) =>
    _moveForward(prefs, catchUpAskPrefsKey, windowStart, now);

/// What Today says of photos from before the window; null: nothing, also
/// when even the newest of them is older than any scan or Photo Coverage
/// looks back ([widestStart]).
UncheckedPhotos? uncheckedPhotos(
    SharedPreferences prefs, DateTime widestStart) {
  final stored = _object(prefs, uncheckedPhotosPrefsKey);
  final count = stored['count'];
  final from = _parsed(stored['from']), before = _parsed(stored['before']);
  if (count is! int || count < 1 || from == null || before == null) {
    return null;
  }
  return before.isAfter(widestStart)
      ? (count: count, from: from, before: before)
      : null;
}

/// Counts [uncheckedPhotos] anew and stores what is left of them: some may
/// have been logged since (Photo Coverage), and a look-back window made
/// longer covers some of them, or all. Null: nothing is left to say. When
/// the library does not answer, or shows only the newest of its photos, they
/// stay as they were. Never throws.
Future<UncheckedPhotos?> recountUncheckedPhotos(
    ReachesBack intake, SharedPreferences prefs) async {
  final said = uncheckedPhotos(prefs, intake.widestStart);
  if (said == null) return null;
  final stored = prefs.getString(uncheckedPhotosPrefsKey);
  try {
    final from = _latest([said.from, intake.widestStart]);
    final before = _earlier(said.before, intake.windowStart);
    var count = 0;
    if (from.isBefore(before)) {
      final left = await intake.uncheckedSince(from,
          checkedThrough: said.from, before: before);
      if (left.capped) return said;
      count = left.all;
    }
    // Unless the user has looked at them meanwhile, or more were added.
    if (prefs.getString(uncheckedPhotosPrefsKey) == stored) {
      await (count == 0
          ? forgetUncheckedPhotos(prefs)
          : _say(prefs, (count: count, from: from, before: before)));
    }
  } catch (_) {}
  return uncheckedPhotos(prefs, intake.widestStart);
}

Future<void> _say(SharedPreferences prefs, UncheckedPhotos photos) =>
    prefs.setString(
        uncheckedPhotosPrefsKey,
        jsonEncode({
          'count': photos.count,
          'from': _iso(photos.from),
          'before': _iso(photos.before),
        }));

/// The user has seen [uncheckedPhotos], or it no longer applies. Never
/// throws: at worst it is said once more.
Future<void> forgetUncheckedPhotos([SharedPreferences? prefs]) async {
  try {
    await (prefs ?? await SharedPreferences.getInstance())
        .remove(uncheckedPhotosPrefsKey);
  } catch (_) {}
}

/// [ReachesBack.maySend] by what [prefs] hold now: a photo of the look-back
/// window, which starts at [window], always; an older one while the user has
/// said nothing since that keeps it from going by itself.
bool _maySend(SharedPreferences prefs, DateTime takenAt, DateTime window) {
  if (!takenAt.isBefore(window)) return true;
  for (final key in const [catchUpFromPrefsKey, catchUpAskPrefsKey]) {
    final at = _parsed(prefs.getString(key));
    if (at != null && takenAt.isBefore(at)) return false;
  }
  return true;
}

/// One catch-up: where its scan starts, and what came of it.
class CatchUpReach {
  CatchUpReach._(this._prefs, this._intake, this._mark, this._window, this.from);

  /// Where the scan starts when photos had to wait since before the
  /// look-back window; null: the scan keeps to the window, as always.
  final DateTime? from;

  final SharedPreferences _prefs;
  final ReachesBack? _intake;
  final DateTime? Function() _mark;
  final DateTime? _window;

  /// Decides where a scan of [intake] at [now] starts. [mark]: the newest
  /// photo that was checked, as [prefs] hold it (null: none). An intake
  /// that cannot reach back keeps to its window. Never throws.
  static Future<CatchUpReach> begin(PhotoIntake intake, SharedPreferences prefs,
      {required DateTime? Function() mark, required DateTime now}) async {
    if (intake is! ReachesBack) {
      return CatchUpReach._(prefs, null, mark, null, null);
    }
    final reaches = intake as ReachesBack;
    reaches.maySend =
        (takenAt) => _maySend(prefs, takenAt, reaches.windowStart);
    final window = reaches.windowStart;
    CatchUpReach at(DateTime? from) =>
        CatchUpReach._(prefs, reaches, mark, window, from);
    try {
      // The other engine may have moved the mark, or said what waits.
      await prefs.reload();
    } catch (_) {
      // This engine's own copy, then.
    }
    try {
      if (!await notePhotoAccess(prefs, await reaches.hasFullAccess(), window,
          now: now)) {
        return at(null);
      }
      final floor = _instant(prefs, catchUpFromPrefsKey, now);
      if (floor == null) {
        await _store(prefs, catchUpFromPrefsKey, window);
        return at(null);
      }
      final checked = mark();
      final start = _latest([floor, checked, reaches.widestStart]);
      if (!start.isBefore(window)) return at(null);
      // Not [_instant]: one ahead of a clock set back since still says that
      // the user agreed later than these photos were taken.
      final ask = _parsed(prefs.getString(catchUpAskPrefsKey));
      final tried = _object(prefs, catchUpTriedPrefsKey);
      final triedAt = _parsed(tried['at']);
      final mayGo = (ask == null || !start.isBefore(ask)) &&
          (triedAt == null ||
              !_same(_parsed(tried['from']), start) ||
              !window.isAfter(triedAt));
      final ({int beforeWindow, int all, bool capped}) waiting;
      try {
        waiting = await reaches.uncheckedSince(start, checkedThrough: checked);
      } catch (_) {
        // The library gave no answer. The scan asks it the same, and if it
        // still gives none, ends without moving the mark.
        return at(mayGo ? start : null);
      }
      if (waiting.beforeWindow == 0) return at(null);
      if (mayGo && !waiting.capped && waiting.all <= catchUpSendLimit) {
        return at(start);
      }
      // What Today said before and the user has not looked at yet still
      // holds, when it ends before [start]. Otherwise it counts these same
      // photos (the other engine has just said it).
      final said = uncheckedPhotos(prefs, reaches.widestStart);
      final older = said == null || said.before.isAfter(start) ? null : said;
      await _say(prefs, (
        count: waiting.beforeWindow + (older?.count ?? 0),
        from: older?.from ?? start,
        before: window,
      ));
      await _moveForward(prefs, catchUpFromPrefsKey, window, now);
      return at(null);
    } catch (_) {
      // A store that cannot be written: the window, as always.
      return at(null);
    }
  }

  /// Whether the scan could still start at [from]. No once the user has
  /// agreed to another service, or has chosen to look back less, since
  /// [begin]: the scan then left the photos from before the window that it
  /// had not come to.
  bool get stands => switch ((from, _intake)) {
        (final start?, final intake?) =>
          _maySend(_prefs, start, intake.windowStart),
        _ => true,
      };

  /// [since] where the scan keeps to its window: never before the window's
  /// start, where photos from before the switch-on may lie.
  DateTime? inWindow(DateTime? since) {
    final window = _window;
    return since == null || window == null || !since.isBefore(window)
        ? since
        : window;
  }

  /// The scan is over, and the mark is where it left it. [answered]: the AI
  /// service gave a verdict on a photo of it, so it works, and what is
  /// still without one after a whole scan starts its days (see the library
  /// comment). Never throws.
  Future<void> scanned({required bool answered, required DateTime now}) async {
    final intake = _intake, window = _window;
    if (from == null || intake == null || window == null) return;
    if (!answered || intake.leftUnread) return;
    try {
      final floor = _instant(_prefs, catchUpFromPrefsKey, now);
      final left = _latest([floor, _mark(), intake.widestStart]);
      if (!left.isBefore(window)) return;
      final tried = _object(_prefs, catchUpTriedPrefsKey);
      if (_same(_parsed(tried['from']), left)) return;
      await _prefs.setString(catchUpTriedPrefsKey,
          jsonEncode({'from': _iso(left), 'at': _iso(now)}));
    } catch (_) {}
  }
}

String _iso(DateTime at) => at.toUtc().toIso8601String();

DateTime? _parsed(Object? iso) =>
    iso is String ? DateTime.tryParse(iso)?.toLocal() : null;

/// The instant stored at [key]; null for none, and for one that lies ahead
/// of [now]: it was stored under a clock that has been set back since, and
/// says nothing.
DateTime? _instant(SharedPreferences prefs, String key, DateTime now) {
  final at = _parsed(prefs.getString(key));
  return at == null || at.isAfter(now) ? null : at;
}

Future<void> _store(SharedPreferences prefs, String key, DateTime at) =>
    prefs.setString(key, _iso(at));

/// Stores [at] at [key] unless a later instant is there ([_instant]).
Future<void> _moveForward(
    SharedPreferences prefs, String key, DateTime at, DateTime now) async {
  final stored = _instant(prefs, key, now);
  if (stored != null && !at.isAfter(stored)) return;
  await _store(prefs, key, at);
}

Map<String, Object?> _object(SharedPreferences prefs, String key) {
  try {
    final value = jsonDecode(prefs.getString(key) ?? '{}');
    return value is Map<String, Object?> ? value : const {};
  } catch (_) {
    return const {};
  }
}

bool _same(DateTime? a, DateTime b) => a != null && a.isAtSameMomentAs(b);

DateTime _latest(List<DateTime?> times) =>
    times.whereType<DateTime>().reduce((a, b) => b.isAfter(a) ? b : a);

DateTime _earlier(DateTime a, DateTime b) => b.isBefore(a) ? b : a;

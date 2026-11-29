/// The Check new photos action's Dart side (iPhone, 2026-11-28).
///
/// iOS has no public way to wake an app when a photo is taken. The action
/// (ios/Runner/CheckNewPhotosIntent.swift) is what Shortcuts, Siri,
/// Spotlight and the Action button can run, and what a Shortcuts
/// automation can run when the Camera closes. Run while Chopstats is not
/// on screen, it starts a Flutter engine with no UI at [checkNewPhotosMain]
/// (ios/Runner/HeadlessScanRunner.swift), which runs the background photo
/// scan iOS's own refresh runs ([runBackgroundScan]): the same guards, the
/// same consent check at each send, the same limits (photos started within
/// 15 s of the action, the run over by 22 s), counted from the top of the
/// action. Its entry in Recent background scans says Shortcuts started it.
///
/// The engine's only channel, [intentScanChannelName]:
///   appOnScreen (iOS → Dart, no arguments)
///     Chopstats came to the screen while the run goes: the open app checks
///     photos itself from now on, so the run starts no further photo (the
///     one in flight finishes) and says so.
///   onScreen → bool (Dart → iOS)
///     asked once, at the end: whether Chopstats is on screen now.
///   done {meals, leftovers, waiting, stop, overlapped, line} (Dart → iOS)
///     the answer ([intentScanReply]); iOS then destroys the engine.
/// The line is built here, from app_en.arb and app_zh.arb, in the app's own
/// language setting ([checkNewPhotosLine]). The lines iOS says without
/// this engine (Chopstats on screen, never opened, before the first unlock
/// after a restart, the engine would not start, no answer in time) are in
/// the same files, and ios/Runner/*.lproj/Localizable.strings holds copies
/// a test keeps equal (manifest_gate_test.dart).
///
/// Each answer is also kept as the action's last one
/// (services/photo/shortcuts_runs.dart): Settings' set-up page says when
/// Shortcuts last ran it and what it did, long after the run records have
/// moved on.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import '../services/photo/background_runs.dart';
import '../services/photo/shortcuts_runs.dart';
import '../services/photo/spike_log.dart' show SpikeEventSink;
import '../services/settings/app_settings.dart';
import 'background_glue.dart';
import 'coach_strings.dart' show localizationsFor;
import 'format.dart' show formatKcal;

/// MUST equal HeadlessScanRunner.channelName
/// (ios/Runner/HeadlessScanRunner.swift).
const String intentScanChannelName = 'dev.calorietracker/intentscan';

/// The function HeadlessScanRunner.swift starts its engine at, and the
/// library it is in: MUST equal HeadlessScanRunner.entrypoint and
/// .libraryURI. A name that matches nothing starts no Dart at all, and
/// the action would only ever say it ran out of time.
const String intentScanEntrypoint = 'checkNewPhotosMain';
const String intentScanLibraryUri =
    'package:calorie_tracker/ui/intent_scan.dart';

/// The engine's entry point. Top-level and marked for the VM, or AOT
/// tree-shaking removes it from a release build and the engine finds no
/// Dart to run (as appBackgroundDispatcher, background_glue.dart). [args]:
/// when the action began, the first one (HeadlessScanRunner passes it), in
/// [backgroundNativeLaunchPrefsKey]'s format; then, in the spike build
/// (2026-11-29), `trigger=<BackgroundTrigger>` (the mealtime reminder's
/// button says 'reminder'; none: the action) and 'locked=1' or 'locked=0'
/// (whether the phone was locked as the run began: [intentScanArgs]).
@pragma('vm:entry-point')
Future<void> checkNewPhotosMain(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final a = intentScanArgs(args);
  await answerIntentScan(const MethodChannel(intentScanChannelName),
      nativeLaunch: a.stamp, trigger: a.trigger, lockedAtStart: a.locked);
}

/// [args] as [checkNewPhotosMain] reads them (SPIKE BUILD).
@visibleForTesting
({String? stamp, String trigger, bool? locked}) intentScanArgs(
    List<String> args) {
  String? stamp;
  var trigger = BackgroundTrigger.shortcuts;
  bool? locked;
  for (final (i, a) in args.indexed) {
    if (a.startsWith('trigger=')) {
      final t = a.substring('trigger='.length);
      if (t == BackgroundTrigger.reminder || t == BackgroundTrigger.wake) {
        trigger = t;
      }
    } else if (a.startsWith('locked=')) {
      locked = switch (a.substring('locked='.length)) {
        '1' => true,
        '0' => false,
        _ => null,
      };
    } else if (i == 0) {
      stamp = a;
    }
  }
  return (stamp: stamp, trigger: trigger, locked: locked);
}

/// Runs the scan for the action and gives iOS its answer on [channel].
/// Returns the answer too (tests). [scan], [loadPrefs] and [clock]: seams
/// for tests. Never throws: whatever happens, iOS gets an answer, because
/// without one it can only wait out its 25 s and say the check ran out of
/// time.
///
/// SPIKE BUILD (2026-11-29): [trigger] is the run's ([BackgroundTrigger]):
/// a run the mealtime reminder's button started tells iOS each step as it
/// goes ('spike' calls on [channel], for the spike log, spike_log.dart),
/// answers with the line its result card says as well ('card':
/// [reminderCardLine]), and leaves no Shortcuts note. [lockedAtStart]: as
/// iOS said natively when the run began, for the run's entry.
@visibleForTesting
Future<Map<String, Object?>> answerIntentScan(MethodChannel channel,
    {String? nativeLaunch,
    String trigger = BackgroundTrigger.shortcuts,
    bool? lockedAtStart,
    Future<BackgroundRunSummary> Function(
            {String? nativeLaunch, bool Function()? stopOffering})?
        scan,
    Future<BackgroundRunSummary> Function(
            {String? nativeLaunch,
            bool Function()? stopOffering,
            SpikeEventSink? spike})?
        spikeScan,
    Future<SharedPreferences> Function()? loadPrefs,
    DateTime Function() clock = DateTime.now}) async {
  // When the action began: the stamp from the top of perform(), else now.
  final began = (nativeLaunch == null ? null : DateTime.tryParse(nativeLaunch))
          ?.toUtc() ??
      clock().toUtc();
  var cameForward = false;
  channel.setMethodCallHandler((call) async {
    if (call.method == 'appOnScreen') cameForward = true;
    return null;
  });
  final shortcuts = trigger == BackgroundTrigger.shortcuts;
  // The spike log's steps, sent as they happen: a run iOS cuts off still
  // leaves the ones it reached (MealtimeSpike.swift keeps them).
  final SpikeEventSink? spike = shortcuts
      ? null
      : (event, data) {
          channel
              .invokeMethod<void>('spike', {'event': event, ...data})
              .then((_) {}, onError: (Object _) {});
        };
  BackgroundRunSummary summary;
  try {
    summary = scan != null
        ? await scan(
            nativeLaunch: nativeLaunch, stopOffering: () => cameForward)
        : spikeScan != null
            ? await spikeScan(
                nativeLaunch: nativeLaunch,
                stopOffering: () => cameForward,
                spike: spike)
            : await _scan(
                nativeLaunch: nativeLaunch,
                stopOffering: () => cameForward,
                trigger: trigger,
                lockedAtStart: lockedAtStart,
                spike: spike);
  } catch (e, st) {
    // runBackgroundScan never throws; a seam might.
    summary = BackgroundRunSummary(
        ok: true, trigger: trigger, error: e, stackTrace: st);
  }
  var onScreen = cameForward;
  if (!onScreen) {
    try {
      onScreen = await channel
              .invokeMethod<bool>('onScreen')
              .timeout(const Duration(seconds: 1)) ??
          false;
    } catch (_) {
      // Not known: said as if in the background, as the run assumed.
    }
  }
  AppLocalizations l;
  SharedPreferences? prefs;
  try {
    prefs = await (loadPrefs ?? SharedPreferences.getInstance)();
    l = localizationsFor(AppSettings.storedAppLanguage(prefs));
  } catch (_) {
    l = localizationsFor('system');
  }
  final reply = {
    ...intentScanReply(summary, l, onScreen: onScreen),
    if (!shortcuts) 'card': reminderCardLine(l, summary, onScreen: onScreen),
  };
  // Kept for Settings' set-up page, before iOS hears the answer and
  // destroys this engine. Its own key, not the run records: those keep
  // the newest 20 runs of either kind, and iOS's own runs push the
  // action's out. A second at most, out of the time iOS waits for the
  // answer. Only for the action's own runs.
  if (prefs != null && shortcuts) {
    await writeShortcutsRunNote(
            prefs,
            shortcutsRunNote(summary,
                began: began,
                onScreen: onScreen,
                stop: reply['stop'] as String?))
        .timeout(const Duration(seconds: 1), onTimeout: () {});
  }
  try {
    await channel.invokeMethod<void>('done', reply);
  } catch (_) {
    // iOS gives up at its own backstop.
  }
  return reply;
}

Future<BackgroundRunSummary> _scan(
        {String? nativeLaunch,
        bool Function()? stopOffering,
        String trigger = BackgroundTrigger.shortcuts,
        bool? lockedAtStart,
        SpikeEventSink? spike}) =>
    runBackgroundScan(
        isIOS: true,
        trigger: trigger,
        nativeLaunch: nativeLaunch,
        stopOffering: stopOffering,
        lockedAtStart: lockedAtStart,
        spike: spike);

/// The action's answer as Settings keeps it ([ShortcutsRunNote]): when it
/// began ([began]) and what its line is built from, so the set-up page can
/// build the same line again ([checkNewPhotosLine]) in the app's language
/// of the day. [stop] is the reply's, which names an error the summary
/// carries only as an object.
@visibleForTesting
ShortcutsRunNote shortcutsRunNote(BackgroundRunSummary s,
        {required DateTime began, bool onScreen = false, String? stop}) =>
    ShortcutsRunNote(
      at: began.toUtc(),
      meals: s.meals,
      leftovers: s.leftovers,
      waiting: s.waiting,
      listed: s.listed,
      checkedNoMeal: s.checkedNoMeal,
      stop: stop ?? s.stop,
      overlapped: s.overlapped,
      onScreen: onScreen,
    );

/// [note] as the summary its line was built from: the set-up page's
/// "Last run from Shortcuts" says the line Shortcuts showed.
BackgroundRunSummary summaryOfShortcutsNote(ShortcutsRunNote note) =>
    BackgroundRunSummary(
      ok: true,
      stop: note.stop,
      trigger: BackgroundTrigger.shortcuts,
      meals: note.meals,
      leftovers: note.leftovers,
      waiting: note.waiting,
      checkedNoMeal: note.checkedNoMeal,
      listed: note.listed,
      overlapped: note.overlapped,
    );

/// A run record Shortcuts started, as a summary to build its line from:
/// the set-up page's fallback for a run that wrote no note (iOS ended it
/// before it answered; the trial build of 2026-11-28). A record keeps
/// fewer counts than a note: its saved count does not tell a new meal
/// from leftovers deducted from one, so both count as meals logged; every
/// photo it left for later counts as waiting, one an earlier run had
/// checked among them; and a run that never finished says it ran out of
/// time unless it had logged a meal by then. (Review, 2026-11-28: this
/// said leftovers counted as photos checked.)
BackgroundRunSummary summaryOfShortcutsRecord(BackgroundRunRecord r) {
  if (!r.finished) {
    return BackgroundRunSummary(
        ok: true,
        stop: BackgroundStop.budget,
        trigger: BackgroundTrigger.shortcuts,
        meals: r.saved);
  }
  final checked = r.analyzed - r.saved - r.released;
  return BackgroundRunSummary(
    ok: true,
    stop: r.stopReason ?? BackgroundStop.done,
    trigger: BackgroundTrigger.shortcuts,
    meals: r.saved,
    waiting: r.released,
    listed: r.enumerated,
    checkedNoMeal: checked > 0 ? checked : 0,
  );
}

/// What the action hands back to iOS: the meals for its value, the line
/// for Shortcuts and Siri, and the rest for the system log.
@visibleForTesting
Map<String, Object?> intentScanReply(
        BackgroundRunSummary s, AppLocalizations l, {bool onScreen = false}) =>
    {
      'meals': s.meals,
      'leftovers': s.leftovers,
      'waiting': s.waiting,
      'stop': s.stop ?? (s.error != null ? BackgroundStop.error(s.error!) : null),
      'overlapped': s.overlapped,
      'line': checkNewPhotosLine(l, s, onScreen: onScreen),
    };

/// The one line for a run the action started: true in every state. A run
/// that logged something says what, whatever else happened; then the
/// guard that stopped it before it read a photo; then the open app, when
/// it came to the screen meanwhile and so checks the photos itself; then
/// an error; then photos still waiting; then new photos checked with no
/// meal; and only when every photo it listed had been checked before, "no
/// new photos". [onScreen]: Chopstats is on screen now, or came to it
/// during the run. Settings' set-up page says the same line again for the
/// last run (shortcuts_setup_page.dart).
String checkNewPhotosLine(AppLocalizations l, BackgroundRunSummary s,
    {bool onScreen = false}) {
  if (s.overlapped) return l.checkPhotosBusy;
  if (s.meals > 0 || s.leftovers > 0) {
    return [
      if (s.meals > 0) l.checkPhotosLogged(s.meals),
      if (s.leftovers > 0) l.checkPhotosLeftovers(s.leftovers),
      if (s.waiting > 0) l.checkPhotosMoreWaiting(s.waiting),
    ].join(l.checkPhotosJoin);
  }
  switch (s.stop) {
    case BackgroundStop.watcherOff:
      return l.checkPhotosWatcherOff;
    case BackgroundStop.noKey:
      return l.checkPhotosNoAi;
    case BackgroundStop.needsHttps:
      return l.checkPhotosNeedsHttps;
    case BackgroundStop.paused:
      return l.checkPhotosPaused;
    case BackgroundStop.noConsent:
      return l.checkPhotosNoConsent;
    case BackgroundStop.noPermission:
      return l.checkPhotosNoAccess;
  }
  if (onScreen || s.stop == BackgroundStop.appOpened) {
    return l.checkPhotosAppOpenNow;
  }
  if (s.error != null || (s.stop?.startsWith('error:') ?? false)) {
    return l.checkPhotosError;
  }
  if (s.waiting > 0) return l.checkPhotosNoneYet(s.waiting);
  // Out of time before the scan had listed anything: nothing is known.
  if (s.stop == BackgroundStop.budget && s.listed == 0) {
    return l.checkPhotosOutOfTime;
  }
  if (s.checkedNoMeal > 0) return l.checkPhotosCheckedNoMeal(s.checkedNoMeal);
  return l.checkPhotosNothingNew;
}

/// SPIKE BUILD (2026-11-29): the meal's time of day, as the reminder's
/// result card names it: breakfast from 4:00, lunch from 11:00, dinner from
/// 16:00 to 22:00, a meal otherwise (and when the time is not known).
@visibleForTesting
String mealSlotOf(DateTime? takenAt) {
  if (takenAt == null) return 'other';
  final h = takenAt.toLocal().hour;
  if (h >= 4 && h < 11) return 'breakfast';
  if (h >= 11 && h < 16) return 'lunch';
  if (h >= 16 && h < 22) return 'dinner';
  return 'other';
}

/// SPIKE BUILD (2026-11-29): what the card that replaces a mealtime
/// reminder says after its Check photos button ran a check, in the app's
/// words: "Lunch logged: 650 kcal", "Nothing new to log", "1 more photo
/// waiting". A meal logged comes first, with its calories (and the time of
/// day of its photo); then leftovers; then what still waits. A run that
/// logged nothing and left nothing says "Nothing new to log", whether it
/// checked new photos that were not meals or found none. Every other end
/// (a guard, the open app, another check running, an error, out of time
/// before anything was listed) is the action's own line
/// ([checkNewPhotosLine]).
String reminderCardLine(AppLocalizations l, BackgroundRunSummary s,
    {bool onScreen = false}) {
  if (s.overlapped) return checkNewPhotosLine(l, s, onScreen: onScreen);
  if (s.meals > 0 || s.leftovers > 0) {
    final kcal = s.kcal;
    return [
      if (s.meals == 1 && kcal != null)
        l.reminderLoggedOne(mealSlotOf(s.mealAt), formatKcal(kcal))
      else if (s.meals > 1 && kcal != null)
        l.reminderLoggedMany(s.meals, formatKcal(kcal))
      else if (s.meals > 0)
        l.checkPhotosLogged(s.meals),
      if (s.leftovers > 0) l.checkPhotosLeftovers(s.leftovers),
      if (s.waiting > 0) l.reminderMoreWaiting(s.waiting),
    ].join(l.reminderJoin);
  }
  const guards = {
    BackgroundStop.watcherOff,
    BackgroundStop.noKey,
    BackgroundStop.needsHttps,
    BackgroundStop.paused,
    BackgroundStop.noConsent,
    BackgroundStop.noPermission,
  };
  if (guards.contains(s.stop) ||
      onScreen ||
      s.stop == BackgroundStop.appOpened ||
      s.error != null ||
      (s.stop?.startsWith('error:') ?? false)) {
    return checkNewPhotosLine(l, s, onScreen: onScreen);
  }
  if (s.waiting > 0) return l.reminderStillWaiting(s.waiting);
  if (s.stop == BackgroundStop.budget && s.listed == 0) {
    return checkNewPhotosLine(l, s, onScreen: onScreen);
  }
  return l.reminderNothingNew;
}

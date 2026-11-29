/// Integrator wiring for the photo module's background half (spec §6.4) —
/// the composition-root counterpart that services/photo/background.dart's
/// library docs demand. Nothing here was wired before 2026-07-23, which is
/// why "automatic" intake only worked while the app was open and unfrozen.
///
/// Three layers of catch-up keep the watcher honest on aggressive OEMs
/// (Honor/EMUI freezes backgrounded apps within minutes):
///   1. Foreground change-notify watcher (di.dart) — instant while open.
///   2. Periodic WorkManager job (this file) — while the app is closed.
///   3. Launch/resume backfill over the FULL lookback window (di.dart +
///      app.dart) — the correctness backstop when 1–2 were killed.
///
/// The periodic job runs in a FRESH isolate each time (empty session
/// dedup), so it scans from a persisted watermark instead of the whole
/// window — otherwise every run would re-read the original bytes of every
/// window photo just to rediscover them in the md5 ledger.
library;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart' show getTemporaryDirectory;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../core/app_channel.dart' show photoLibraryInBuild;
import '../core/contracts.dart';
import '../core/outcome_kind.dart';
import '../data/meals_dao_impl.dart';
import '../services/analyzer/platform_decode.dart' show isHeadlessEngine;
import '../services/analyzer/provider_analyzers.dart';
import '../services/backup/backup_coordinator.dart';
import '../services/backup/backup_prefs.dart' show backupHoldsCatchUp;
import '../services/local_store.dart' show LocalNoBackupStore;
import '../services/photo/background.dart';
import '../services/photo/background_runs.dart';
import '../services/photo/background_schedule.dart';
import '../services/photo/deferred_assets.dart';
import '../services/photo/food_prefilter.dart' show foodScoreViaImageIO;
import '../services/photo/glasses_check.dart' show recordGlassesCheckLocally;
import '../services/photo/photo_library.dart' show photoLibraryAccess;
import '../services/photo/run_traffic.dart';
import '../services/photo/spike_log.dart';
import '../services/photo/watcher.dart';
import '../services/report/mealtime_reminders.dart';
import '../services/report/notifications.dart';
import '../l10n/app_localizations.dart';
import 'coach_strings.dart';
import 'format.dart' show mealDescription;
import 'meal_reveal.dart' show revealForMeal;
import '../services/settings/app_language_sync.dart'
    show appLanguageAndroidPrefsKey, backgroundAppLanguage;
import '../services/settings/app_settings.dart';
import 'photo_pipeline.dart';
import 'play_channel.dart' show retireWatchCameraRoll;
import 'refresh_signal.dart' show noteMealsChangedForOtherEngine;
import 'os_summary.dart';
import 'outcome_text.dart';

/// Persisted watermark: start time of the last completed background scan.
/// Stored as a UTC instant (see [readStoredInstant]).
const String backgroundWatermarkPrefsKey = 'background.last_scan_iso';

/// When the OS last LAUNCHED a background run (before any guard) — the
/// Settings "background scan" row. On iOS this is the only visible proof
/// that BGAppRefresh fires on a given phone; the OS decides the cadence
/// and no debugger is needed to read this (2026-09-30).
const String backgroundLastRunPrefsKey = 'background.last_run_iso';

/// Reads an instant stored by this file. Both keys are WRITTEN as UTC
/// ('…Z'): a zone-less local string is read back in whatever zone the
/// phone is in NOW, so a Shanghai → Chicago flight moved the watermark
/// 13 hours into the future and the scan skipped every photo taken in
/// between — the airport and in-flight meals (2026-10-08). Read back as
/// local, because Settings formats `.hour` directly. A pre-fix zone-less
/// value still parses as local, exactly as before, and the next forward
/// checkpoint rewrites it as UTC.
@visibleForTesting
DateTime? readStoredInstant(String? stored) =>
    DateTime.tryParse(stored ?? '')?.toLocal();

/// Re-scan overlap behind the watermark, absorbing camera write latency and
/// photos created while the previous scan was running.
///
/// The watermark is the newest COVERED photo's createDate (the intake's
/// frontier), not the scan start, so every run lists each photo from this
/// hour before it again until a newer photo is covered. On iOS the ones a
/// meal already names are counted covered without a read (2026-11-28,
/// LibraryPhotoIntake.scanSkipsLogged); every other one — a photo that
/// was not food, failed or was deleted, and on Android the logged ones too
/// — is re-read and re-hashed, and the ledger answers it with no model
/// call. Typically well under a second, but a very dense hour of such
/// photos (100+) can spend iOS's offer budget before a newer photo is
/// reached; the next app open's catch-up clears it (run 7, P5). The hour
/// itself is unchanged. An iOS run that has a photo of its last 15 minutes
/// to offer first leaves this hour out once the library's change history
/// has started (core/contracts.dart RecentFirst): that history hands over
/// the photos the hour is there to catch.
const Duration backgroundScanOverlap = Duration(hours: 1);

/// Periodic cadence. WorkManager's floor is 15 min; 30 keeps EMUI battery
/// stats friendly while the watermark keeps each run cheap when nothing
/// new was shot: no model call, only [backgroundScanOverlap]'s re-reads.
const Duration backgroundScanFrequency = Duration(minutes: 30);

/// iOS BGAppRefreshTask wall budget. The OS grants roughly 30 s and then
/// runs the expiration handler, which cancels the run outright — a photo
/// mid-analysis would leave a 'processing' reservation until the next
/// launch reclaims it. Stop OFFERING photos after this much, so the last
/// server analysis (3–10 s typical) still lands inside the grant. When the
/// grant expires mid-analysis anyway, that orphaned row answers later runs
/// as [PhotoReservation.inFlight] — a retryable outcome — so the frontier
/// below waits in front of the photo instead of passing over it
/// (2026-10-07). Counted from the run's start ([backgroundRunStart]), not
/// from the scan start (2026-10-19): the engine boot, the settings load and
/// the database open come out of the same grant.
///
/// It bounds the run's FIRST photo only loosely (7 s before the run's
/// deadline at worst): every later one must also have, before
/// [iosRunDeadline], as long as the slowest photo of the run took
/// (drainBackfill finishBy). A Claude Plan analysis alone takes several
/// seconds and can pass 15, so a second photo admitted with 7 s left was
/// often analyzed on the server and then cut off unsaved (review,
/// 2026-10-19).
const Duration iosBackgroundBudget = Duration(seconds: 15);

/// Android's offer budget (review 171, Play push): past this much of the
/// run no new photo is offered. WorkManager stops a worker after 10
/// minutes (long-running work doc) and gives Dart no signal
/// ([androidRunDeadline]); one Claude Plan analysis can be held for up to
/// about 15 minutes. Counted from the run's start, like iOS's.
const Duration androidBackgroundBudget = Duration(minutes: 7);

/// When workmanager started this run's headless engine, as an ISO instant:
/// written natively by the AppDelegate's registrant callback, which
/// workmanager calls right after it creates and starts the engine, before
/// Dart's task runs (2026-10-19). iOS's grant is already running then —
/// since the process launch and the shell's creation, which the stamp
/// misses — and Dart's own clock starts later still.
const String backgroundNativeLaunchPrefsKey = 'background.native_launch_iso';

/// SPIKE BUILD (2026-11-29): written natively beside
/// [backgroundNativeLaunchPrefsKey] when workmanager starts a refresh
/// engine (AppDelegate.swift): `<the same stamp>|1` when the phone was
/// locked then (UIApplication.isProtectedDataAvailable false), `…|0` when
/// not. Read only for the run whose stamp it carries
/// ([lockedFromNativeStamp]).
const String backgroundNativeLockedPrefsKey = 'background.native_locked';

/// Whether the phone was locked at the start of the run that began at
/// [launchStamp], from [stored] ([backgroundNativeLockedPrefsKey]); null
/// when [stored] is another run's, or unreadable.
@visibleForTesting
bool? lockedFromNativeStamp(String? stored, String? launchStamp) {
  if (stored == null || launchStamp == null || launchStamp.isEmpty) {
    return null;
  }
  final bar = stored.lastIndexOf('|');
  if (bar <= 0 || stored.substring(0, bar) != launchStamp) return null;
  return switch (stored.substring(bar + 1)) {
    '1' => true,
    '0' => false,
    _ => null,
  };
}

/// The most a native launch stamp may lead the run's entry into Dart and
/// still count as this run's. Every iOS run stamps before its Dart can read
/// the store, and runs are 15 min or more apart, so a stamp within the
/// grant (~30 s) is this run's, however slow its boot was: counted from
/// it, a run that booted for 25 s offers nothing and ends at once, where
/// counting from the Dart entry would run on long past the grant and be
/// killed mid-photo. Older, it is an earlier run's and says nothing about
/// this one.
const Duration nativeLaunchMaxLead = Duration(seconds: 30);

/// Where this run's time budgets count from: the native launch stamp
/// ([backgroundNativeLaunchPrefsKey]) when it belongs to this run — not
/// after [enteredDart], at most [nativeLaunchMaxLead] before it — else
/// [enteredDart] itself (Android writes no stamp; a missing or stale one
/// changes nothing).
@visibleForTesting
DateTime backgroundRunStart(String? nativeStamp, DateTime enteredDart) {
  final native = DateTime.tryParse(nativeStamp ?? '');
  if (native == null) return enteredDart;
  final lead = enteredDart.difference(native);
  if (lead.isNegative || lead > nativeLaunchMaxLead) return enteredDart;
  return native;
}

/// How far before an iOS background scan the photos it offers first were
/// taken ([RecentFirst], 2026-11-28): the Check new photos action runs as
/// the Camera closes, and the photo just taken should be the one its 15 s
/// go to, not the oldest one waiting.
const Duration iosRecentFirstWindow = Duration(minutes: 15);

/// An iOS refresh run that finds another background run begun less than
/// this before it, and not finished, does nothing (2026-11-28): iOS may
/// start its own refresh at the same moment as the Check new photos
/// action, or while one of its own runs goes. Every run is over 22 s after
/// it began ([iosRunDeadline]) and the action's engine is gone by 25 s
/// (HeadlessScanRunner.swift), so a stamp older than this is a run that
/// has ended, finished or not.
const Duration backgroundRunOverlapWindow = Duration(seconds: 25);

/// shared_preferences key that HeadlessScanRunner.swift writes (as
/// `flutter.background.intent_run_iso`, a UTC ISO instant) just before the
/// Check new photos action starts its engine, and removes once that engine
/// is gone. A refresh run iOS starts meanwhile sees it before the action's
/// own Dart has written anything ([otherBackgroundRunGoing]).
const String intentRunPrefsKey = 'background.intent_run_iso';

/// How long [intentRunPrefsKey] counts: the action's engine is gone 25 s
/// after the action began, whatever happens; an older stamp was left by a
/// process that ended mid-run.
const Duration intentRunFlagMaxAge = Duration(seconds: 30);

/// shared_preferences key an iOS refresh run writes (a UTC ISO instant;
/// `flutter.background.refresh_skipped_iso` to HeadlessScanRunner.swift)
/// when it found another background run going and so did nothing
/// (2026-11-28, review): the one trace such a run leaves. The action's
/// runner counts a refresh engine as running until that run's entry is
/// finished, or for the engine's first 30 s; a refresh that wrote no entry
/// used to count for all 30, and an action that came meanwhile waited,
/// then said another check was running when none was. Its own key: it
/// covers neither the launch stamp nor the entry list, which the run
/// still going rewrites from memory.
const String refreshSkippedPrefsKey = 'background.refresh_skipped_iso';

/// Leaves [refreshSkippedPrefsKey] for the action's runner, as of [now].
/// Never throws: without it the runner waits out the engine's age instead.
@visibleForTesting
Future<void> noteRefreshSkipped(SharedPreferences prefs, DateTime now) async {
  try {
    await prefs.setString(
        refreshSkippedPrefsKey, now.toUtc().toIso8601String());
  } catch (_) {}
}

/// Whether another background run is going, so that this iOS refresh
/// run, started at [now], must do nothing (2026-11-28). Reads the store
/// fresh ([SharedPreferences.reload], the other run is another engine):
///  * the Check new photos action's engine is starting or running in this
///    process ([intentRunPrefsKey]);
///  * the launch stamp [recordBackgroundLaunch] writes is less than
///    [backgroundRunOverlapWindow] old, and the run that wrote it has not
///    finished: its entry ([BackgroundRunRecorder.begin], written right
///    after the stamp) is open, or not written yet.
/// The second run writes nothing of the first's, no stamp and no entry:
/// either would cover the first run's, whose entry is rewritten from
/// memory. It leaves [refreshSkippedPrefsKey] alone. A store that cannot
/// be read says no.
///
/// Not asked by the action's own runs: HeadlessScanRunner.swift starts
/// one at a time and waits for a refresh engine before it starts one. An
/// action run whose engine it destroyed (cancelled, or past its backstop)
/// leaves its entry open and its stamp fresh, which this check would take
/// for a run still going: the action said another check was running for
/// up to 25 s after one it had ended (review, 2026-11-28).
@visibleForTesting
Future<bool> otherBackgroundRunGoing(SharedPreferences prefs,
    {required DateTime now}) async {
  try {
    await prefs.reload();
  } catch (_) {
    // This engine's own copy, loaded when it started.
  }
  try {
    bool fresh(DateTime? at, Duration window) {
      if (at == null) return false;
      final age = now.difference(at);
      return !age.isNegative && age < window;
    }

    if (fresh(readStoredInstant(prefs.getString(intentRunPrefsKey)),
        intentRunFlagMaxAge)) {
      return true;
    }
    final launched =
        readStoredInstant(prefs.getString(backgroundLastRunPrefsKey));
    if (launched == null || !fresh(launched, backgroundRunOverlapWindow)) {
      return false;
    }
    final newest =
        decodeBackgroundRuns(prefs.getString(backgroundRunsPrefsKey))
            .firstOrNull;
    // Begun at the stamp, give or take the step between the two writes.
    final itsEntry = newest != null &&
        !newest.start.isBefore(launched.subtract(const Duration(seconds: 2)));
    return !itsEntry || !newest.finished;
  } catch (_) {
    return false;
  }
}

/// What one background run did, for its caller (2026-11-28). workmanager's
/// dispatcher still gets [ok] alone ([runHeadlessBackfill]); the Check new
/// photos action says the rest in its result line (intent_scan.dart).
class BackgroundRunSummary {
  const BackgroundRunSummary(
      {required this.ok,
      this.stop,
      this.trigger = BackgroundTrigger.refresh,
      this.meals = 0,
      this.leftovers = 0,
      this.waiting = 0,
      this.checkedNoMeal = 0,
      this.listed = 0,
      this.overlapped = false,
      this.kcal,
      this.mealAt,
      this.error,
      this.stackTrace});

  /// SPIKE BUILD: the calories of the new meals this run logged, summed
  /// (null: none, or none said its calories), and when the first of their
  /// photos was taken: the mealtime reminder's result card names the meal
  /// by its time of day ("Lunch logged: 650 kcal", intent_scan.dart).
  final int? kcal;
  final DateTime? mealAt;

  /// The run's answer to workmanager: true in every state a retry would
  /// not help (background.dart's no-retry-storm rule).
  final bool ok;

  /// How the run's entry says it ended ([BackgroundStop]); null when it
  /// wrote none ([overlapped]).
  final String? stop;

  /// What started it ([BackgroundTrigger]).
  final String trigger;

  /// New meals this run logged.
  final int meals;

  /// Meals this run deducted leftovers from: no new meal each.
  final int leftovers;

  /// New photos this run gave no verdict, so a later check gives them one
  /// ([RunTally.waiting] says which).
  final int waiting;

  /// New photos given a verdict that logs no meal: not food, or failed for
  /// good.
  final int checkedNoMeal;

  /// Photos the scan listed.
  final int listed;

  /// Another background run was going ([otherBackgroundRunGoing]): this
  /// refresh run did nothing, and wrote nothing but
  /// [refreshSkippedPrefsKey]. Never for a run the action started.
  final bool overlapped;

  /// What the run threw, which [runHeadlessBackfill] throws again for
  /// workmanager's dispatcher, as before; the entry names its class.
  final Object? error;
  final StackTrace? stackTrace;
}

/// The counts behind a [BackgroundRunSummary], kept as the run goes, so a
/// run its deadline ends still has them ([RunInFlight.tally]).
///
/// Only what is news counts (review, 2026-11-28). The window starts an
/// hour behind the run's watermark, and the runs before checked the photos
/// there: one left unread, or re-read and given the same verdict again (a
/// glasses photo while those are off is never ledgered), is not "not
/// checked yet", nor "checked, no meal". The action's line said both, run
/// after run, of photos it had checked before. Taken after the watermark,
/// or imported late (the late-import pass after the scan), a photo is new.
@visibleForTesting
class RunTally {
  int meals = 0, leftovers = 0, checkedNoMeal = 0;

  /// SPIKE BUILD: the new meals' calories, summed, and when the first one's
  /// photo was taken ([BackgroundRunSummary.kcal], .mealAt). The sum is
  /// null once a meal said no calories (data review, 2026-11-29: "2 meals
  /// logged: 650 kcal" left one meal out of the total).
  int? get kcal => _kcalMissing ? null : _kcal;
  int? _kcal;
  bool _kcalMissing = false;
  DateTime? mealAt;

  /// The run's watermark as the scan read it ([RecentFirst.checkedThrough]):
  /// an earlier run was done with each photo taken at or before it. Null:
  /// no watermark, every photo is new.
  DateTime? checkedThrough;

  /// Photos of the scan's listing still waiting, as the intake last told
  /// it ([waitingNow], LibraryPhotoIntake.onScanWaiting). Null when it
  /// tells nothing (a test's intake, Android's run): the scan's photos
  /// left for a retry are counted instead ([_scanRetries]).
  int? _scanWaiting;
  int _scanRetries = 0;

  /// Photos the late-import pass, after the scan, offered and left for a
  /// retry: they are in no listing. Not the carried photos it never
  /// offered (no time left, or behind the pass's limit): the pass reports
  /// no count of those, so the action's line does not count them either.
  int lateLeft = 0;

  /// The scan has returned: what comes after is the late-import pass.
  bool scanEnded = false;

  /// The intake's count of the scan's photos waiting.
  void waitingNow(int count) => _scanWaiting = count;

  /// Photos this run left that a later check gives a verdict: the AI
  /// service busy or out of reach, the deadline, not started in time, not
  /// readable now, held by another engine, or passed over after too many
  /// cut-offs; plus any photo the late-import pass offered and left for a
  /// retry ([lateLeft]). Only new ones (see the class).
  int get waiting => (_scanWaiting ?? _scanRetries) + lateLeft;

  /// [o] for the photo taken at [takenAt] (its creation date, the
  /// watermark's timebase; null: not known, and new).
  void outcome(PhotoOutcome o, {DateTime? takenAt}) {
    final through = checkedThrough;
    final isNew = scanEnded ||
        through == null ||
        takenAt == null ||
        takenAt.isAfter(through);
    switch (o.kind) {
      case PhotoOutcomeKind.saved:
        meals++;
        final k = num.tryParse((o.kcal ?? '').replaceAll(',', ''));
        if (k != null && k.isFinite) {
          _kcal = (_kcal ?? 0) + k.round();
        } else {
          _kcalMissing = true;
        }
        mealAt ??= takenAt;
      case PhotoOutcomeKind.leftoverApplied:
        leftovers++;
      case PhotoOutcomeKind.skipped || PhotoOutcomeKind.failed
          when !o.retryable && isNew:
        checkedNoMeal++;
      default:
    }
    if (o.retryable) {
      if (scanEnded) {
        lateLeft++;
      } else if (isNew) {
        _scanRetries++;
      }
    }
  }

  BackgroundRunSummary summary(
          {required bool ok,
          required BackgroundRunRecord? record,
          required String trigger,
          Object? error,
          StackTrace? stackTrace}) =>
      BackgroundRunSummary(
          ok: ok,
          stop: record?.stopReason,
          trigger: trigger,
          meals: meals,
          leftovers: leftovers,
          waiting: waiting,
          checkedNoMeal: checkedNoMeal,
          listed: record?.enumerated ?? 0,
          kcal: kcal,
          mealAt: mealAt,
          error: error,
          stackTrace: stackTrace);
}

/// Result of one drained backfill: what happened to each photo, whether
/// the SCAN itself completed (a scan abort means unseen photos remain),
/// and the intake's coverage frontier (never advance a watermark past it).
class BackfillDrain {
  final List<PhotoOutcome> outcomes;
  final bool scanCompleted;
  final DateTime? frontier;

  /// True when the [drainBackfill] deadline passed with photos still
  /// unoffered — they were RELEASED (not burned), so the next run
  /// re-offers them; the watermark stops short of them by construction.
  final bool cutShort;

  /// How many photos the deadline released unprocessed.
  final int deadlineReleases;

  /// The drain's stopOffering said yes before its time ran out: the Check
  /// new photos action heard that Chopstats came to the screen, and the
  /// open app checks the rest ([cutShort] is true as well).
  final bool stoppedOffering;

  /// What aborted the scan when [scanCompleted] is false (its class is all
  /// the diagnostics record keeps).
  final Object? scanError;
  const BackfillDrain(this.outcomes,
      {required this.scanCompleted,
      this.frontier,
      this.cutShort = false,
      this.deadlineReleases = 0,
      this.stoppedOffering = false,
      this.scanError});
}

/// Run one backfill through the pipeline with FULL backpressure: the
/// intake awaits each photo's processing before reading the next photo's
/// bytes (one photo resident at a time — a 200-photo backlog must not hold
/// ~1 GB while the first Gemini call is in flight). When [onOutcome] is
/// set it runs per photo BEFORE the next one starts, so progress
/// (notifications, watermark checkpoints) survives a WorkManager
/// hard-stop mid-batch. Past [deadline] (iOS's ~30 s grant) no further
/// photo is processed — nor even read: the intake asks before each
/// original's bytes, and a photo read just before the deadline is released
/// at the sink. Both halt the frontier in front of the photo.
///
/// [finishBy] (iOS: [iosRunDeadline] from the run's start) is when the
/// whole run must be over. A photo is started only if, at the pace of the
/// slowest photo this drain has processed, it would be done by then — one
/// that cannot finish is not started (an analysis cut off unsaved still
/// costs the server, and the provider's quota). The first photo has no
/// pace to go by: [deadline] alone admits it.
///
/// [lateImports] (design G1b): once the scan has completed, and only while
/// the budget still has room, the intake's late-import pass
/// ([PhotoIntake.lateImportScan]) goes through the same sink under the
/// same budget. Its photos carry no safeFrontier, so the frontier and every
/// checkpoint stay the scan's alone.
///
/// [recentFirst]: the scan's first pass ([PhotoIntake.backfillScan]).
/// [stopOffering] (the Check new photos action, 2026-11-28): once it says
/// yes, no further photo is started, as past [deadline]; the photo in
/// flight finishes. [onScanEnded] hears that the scan returned, before the
/// late-import pass.
Future<BackfillDrain> drainBackfill(PhotoIntake intake, PhotoPipeline pipeline,
    {int lookbackDays = 0,
    DateTime? since,
    DateTime? deadline,
    DateTime? finishBy,
    DateTime Function() clock = DateTime.now,
    bool lateImports = false,
    RecentFirst? recentFirst,
    bool Function()? stopOffering,
    void Function()? onScanEnded,
    Future<void> Function(IntakePhoto photo)? onOffer,
    Future<void> Function(
            IntakePhoto photo, PhotoOutcome outcome, DateTime? safeFrontier)?
        onOutcome}) async {
  final outcomes = <PhotoOutcome>[];
  var cutShort = false;
  var stoppedOffering = false;
  var deadlineReleases = 0;
  final timed = deadline != null || finishBy != null || stopOffering != null;
  // The longest one photo has taken in this drain.
  var slowest = Duration.zero;
  // Whether another photo may start now. Once past the deadline, past it
  // for good: a clock step backwards must not reopen the run.
  bool roomLeft() {
    if (!timed) return true;
    if (cutShort) return false;
    try {
      if (stopOffering?.call() ?? false) {
        stoppedOffering = true;
        return false;
      }
    } catch (_) {
      // A probe that throws stops nothing.
    }
    final now = clock();
    return (deadline == null || now.isBefore(deadline)) &&
        (finishBy == null || !now.add(slowest).isAfter(finishBy));
  }

  // [roomLeft], counting every photo turned away.
  bool budgetLeft() {
    if (roomLeft()) return true;
    cutShort = true;
    deadlineReleases++;
    return false;
  }

  intake.attachSink((p, safeFrontier) async {
    if (!budgetLeft()) {
      return false; // released, not burned: the next run re-offers it
    }
    if (onOffer != null) await onOffer(p);
    final began = clock();
    final o = await pipeline.process(p);
    final took = clock().difference(began);
    if (took > slowest) slowest = took;
    outcomes.add(o);
    if (onOutcome != null) await onOutcome(p, o, safeFrontier);
    return !o.retryable;
  });
  var scanCompleted = false;
  DateTime? frontier;
  Object? scanError;
  try {
    frontier = await intake.backfillScan(
        lookbackDays: lookbackDays,
        since: since,
        shouldContinue: timed ? budgetLeft : null,
        recentFirst: recentFirst);
    scanCompleted = true;
    onScanEnded?.call();
    // Asked without counting: a pass that cannot start turns no photo
    // away (they wait in its carry, or in the library's history).
    if (lateImports && roomLeft()) {
      try {
        await intake.lateImportScan(shouldContinue: timed ? budgetLeft : null);
      } catch (_) {
        // Never the scan's failure: its frontier and photos stand.
      }
    }
  } catch (e) {
    // Library query died / window truncated. Photos delivered before the
    // throw are already fully processed (sink is awaited inline); the
    // false flag tells the caller the window was NOT fully covered.
    scanError = e;
    if (!scanCompleted) onScanEnded?.call();
  } finally {
    intake.attachSink(null);
  }
  return BackfillDrain(outcomes,
      scanCompleted: scanCompleted,
      frontier: frontier,
      cutShort: cutShort,
      deadlineReleases: deadlineReleases,
      stoppedOffering: stoppedOffering,
      scanError: scanError);
}

/// The pipeline's view of [AppSettings]' automatic-analysis latch — one
/// adapter for the foreground pipeline (di.dart) and the background run.
AutoScanLatch autoScanLatchFor(AppSettings settings) => AutoScanLatch(
      blockedKind: () => switch (settings.analysisBlockedKind) {
        'rejectedKey' => AnalysisErrorKind.rejectedKey,
        'regionBlocked' => AnalysisErrorKind.regionBlocked,
        'billing' => AnalysisErrorKind.billing,
        _ => null,
      },
      revision: () => settings.credentialRevision,
      block: (kind, revision) =>
          settings.blockAutomaticAnalysis(kind.name, revision: revision),
      clear: settings.clearAnalysisBlock,
      refresh: settings.reloadAnalysisBlock,
    );

/// The pipeline's view of the AI consent at the send (photo_pipeline.dart
/// [AiSendGate]) — one adapter for the foreground pipeline (di.dart) and
/// the background run. Allowed: the recipient the current provider choice
/// sends to has the consent — or no key is set for it, when nothing can
/// leave the phone and the analyzer answers with its own 'no key' line
/// (the same rule as ui/ai_consent.dart aiConsentNeeded).
///
/// [rereadFromDisk]: the background run, whose [AppSettings] is another
/// isolate's snapshot — it re-reads the consent before each send, so a
/// Stop Sharing confirmed in the open app holds for the photos that run
/// has not sent yet. Never for the app's own engine
/// ([AppSettings.reloadAiConsent]).
AiSendGate aiSendGateFor(AppSettings settings,
        {bool rereadFromDisk = false}) =>
    AiSendGate(
      allowed: () =>
          (settings.activeApiKey ?? '').trim().isEmpty ||
          settings.hasAiConsent(settings.activeAiConsentRoute),
      refresh: rereadFromDisk ? settings.reloadAiConsent : null,
    );

/// Moves the background watermark forward to [mark], never past [cap] and
/// never back over the value it reads; returns the value written, or null
/// when it did not move.
///
/// Both engines write it (2026-10-19): the background run as it scans,
/// and the app's launch/resume catch-ups ([foregroundCatchUp]), each
/// through its own preferences cache — so the stored value is re-read
/// first, and a stale cache can never carry it backwards over the other
/// engine's progress. The read and the write are not one step, though:
/// two writers interleaving between them (A reads X, B writes Y, A writes
/// Z < Y) can leave the EARLIER mark. That direction is safe — a re-scan
/// the ledger absorbs, never a skip — so "forward only" holds for what
/// each writer can see, not strictly across the two engines. Written as
/// UTC (see [readStoredInstant]).
Future<DateTime?> advanceBackgroundWatermark(
        SharedPreferences prefs, DateTime mark,
        {required DateTime cap}) async =>
    (await _advanceWatermark(prefs, mark, cap: cap)).written;

/// [advanceBackgroundWatermark], also saying what the store held.
Future<({DateTime? written, DateTime? stored})> _advanceWatermark(
    SharedPreferences prefs, DateTime mark,
    {required DateTime cap}) async {
  final capped = mark.isAfter(cap) ? cap : mark;
  try {
    await prefs.reload();
  } catch (_) {
    // Unreadable store: compare against this engine's own copy.
  }
  final cur = readStoredInstant(prefs.getString(backgroundWatermarkPrefsKey));
  if (cur != null && !capped.isAfter(cur)) return (written: null, stored: cur);
  await prefs.setString(
      backgroundWatermarkPrefsKey, capped.toUtc().toIso8601String());
  return (written: capped, stored: cur);
}

/// The background watermark as this engine's preferences hold it, with no
/// re-read from disk: what the app's intake compares photo dates with to
/// tell which photos look unchecked, for Today's "Checking photos" row
/// (LibraryPhotoIntake.checkedThrough). Every catch-up re-reads the store
/// as it checkpoints ([foregroundCatchUp]), so this is at worst as old as
/// the app's last one, and an older value only makes more photos look
/// unchecked, which the ledger then answers for.
DateTime? cachedBackgroundWatermark(SharedPreferences prefs) =>
    readStoredInstant(prefs.getString(backgroundWatermarkPrefsKey));

/// The app's launch/resume catch-up over the full lookback window — the
/// pipeline [PhotoPipeline.bind] attached processes each photo — which
/// also moves the BACKGROUND watermark over what it covered. It used to
/// leave it days behind: the next background run then spent its grant
/// re-reading and re-hashing every photo the app had just logged before
/// it reached a new one (2026-10-19). Then the intake's late-import pass
/// ([PhotoIntake.lateImportScan], design G1b), which moves nothing.
///
/// The newest day's photos go first, so a quick open logs today's meal
/// before the rest of the week (PhotoIntake.backfillScan newestDayFirst);
/// the background run keeps strict oldest-first from its watermark.
///
/// Only the intake's safeFrontier is persisted — per photo as it
/// terminates (the app may be suspended mid-scan), then the final
/// frontier — never past this scan's start. A truncated window reports
/// none and throws [BackfillWindowTruncated], which propagates. A
/// preferences failure never stops the scan.
///
/// [shouldContinue] is asked before each photo's original is read; false
/// ends the scan there, unread photos uncovered. iOS passes "the app is
/// still in the foreground" (appEngineBackgrounded): once the user leaves,
/// the photo in flight finishes in its background task and nothing more
/// is read (2026-10-19).
///
/// One round for Today's "Checking photos" row (scan_status.dart) when the
/// intake reports its scans: the window scan and the late-import pass each
/// report their own photos, and a row the first one brought up stays, on
/// its last count, until both are over, instead of going away after the
/// last photo it expected and coming back for the photos imported late.
Future<DateTime?> foregroundCatchUp(PhotoIntake intake,
    {DateTime Function() clock = DateTime.now,
    Future<SharedPreferences> Function()? loadPrefs,
    bool Function()? shouldContinue}) async {
  final round = beginCatchUpRound(intake);
  final scanStart = clock();
  // The latest mark this catch-up knows the store holds, read or written.
  // A covered photo at or before it would move nothing, so it costs no
  // reload: a cold launch walks a week of already-logged photos, most of
  // them older than the background run's own watermark, and each reload
  // is a full read of the store over the platform channel.
  DateTime? known;
  Future<void> checkpoint(DateTime mark) async {
    final capped = mark.isAfter(scanStart) ? scanStart : mark;
    final seen = known;
    if (seen != null && !capped.isAfter(seen)) return;
    try {
      final prefs = await (loadPrefs ?? SharedPreferences.getInstance)();
      final r = await _advanceWatermark(prefs, mark, cap: scanStart);
      final latest = r.written ?? r.stored;
      final now = known;
      if (latest != null && (now == null || latest.isAfter(now))) {
        known = latest;
      }
    } catch (_) {}
  }

  try {
    final frontier = await intake.backfillScan(
        onCovered: checkpoint,
        newestDayFirst: true,
        shouldContinue: shouldContinue);
    if (frontier != null) await checkpoint(frontier);
    return frontier;
  } finally {
    try {
      // Photos other apps imported late (design G1b): after the window, so
      // today's photos still go first. Never a watermark; never a throw. A
      // truncated window still gets it. Not once the user has left (iOS).
      if (shouldContinue?.call() ?? true) {
        try {
          await intake.lateImportScan(shouldContinue: shouldContinue);
        } catch (_) {}
      }
    } finally {
      // Whatever happened above ([shouldContinue] is the caller's, and may
      // throw): a round left open would hold the row on its last count for
      // the rest of the session.
      round?.end();
    }
  }
}

/// Stamps "the OS launched a background run" for the Settings 后台扫描 row.
/// Written as UTC (see [readStoredInstant]).
Future<void> recordBackgroundLaunch(
        SharedPreferences prefs, DateTime Function() clock) =>
    prefs.setString(
        backgroundLastRunPrefsKey, clock().toUtc().toIso8601String());

/// SPIKE BUILD: the least time a run must have left before its end
/// ([iosRunDeadline]) for the newest photo's read to be tried after its
/// scan: the read's 3 s bound (probeNewestPhotoRead), a second to spare,
/// and the 8 s iCloud Backup needs after the scan
/// (BackupCoordinator.runHeadless): the spike's read never takes a
/// backup's time (data review, 2026-11-29).
const Duration photoReadProbeRoom = Duration(seconds: 12);

/// The headless scan body, dependency-injected so tests can drive it with
/// fakes. Returns WorkManager success (true) in every recoverable state —
/// background.dart's no-retry-storm rule.
///
/// [recorder] (begun by the caller) gets every step of this run, as it
/// happens (background_runs.dart); [photoAccess] tells a run that found no
/// photos because it may not read any.
///
/// [deferred] notes each photo this run defers and forgets each one it
/// gives a verdict (deferred_assets.dart); the run's intake was built to
/// pass over the ones deferred too often.
///
/// [budget] counts from [startedAt] — the OS-launched run's start
/// ([backgroundRunStart], in [runHeadlessBackfill]) — so the engine boot,
/// the keychain read, the settings load and the database open spend it
/// too; it used to start at the scan, a second or more into iOS's grant.
/// Null: from the scan start. [finishBy]: see [drainBackfill].
///
/// [photoOffered] hears each photo handed to the pipeline, just before it
/// is processed (RunInFlight.offered).
///
/// [showMealCard] posts a Logged meals card; a meal's card carries its
/// meal ([payload], MealReveal.payload), so a tap on it goes to that meal
/// (meal_reveal.dart). A notice carries none.
///
/// iOS (2026-11-28): [recentFirstWindow] gives the scan its recent pass
/// ([RecentFirst], from this scan's start and the watermark it reads);
/// [stopWithoutConsent] stops the run before it reads a photo when the
/// AI service the settings name may not be sent to (the send gate would
/// refuse each one); [stopOffering] and [tally]: see [drainBackfill] and
/// [RunTally]. Android passes none of them: its run is as it was.
///
/// SPIKE BUILD (2026-11-29), iOS only: [photoReadProbe] reads the original
/// of the newest photo in the scan's own window (from the automatic
/// window's start to an hour past the scan's) after the scan, when the scan
/// read none itself: only where the scan itself would read photos, never
/// on the photos' own time, never once Chopstats came to the screen
/// ([stopOffering]) and never without photo access ([photoAccess]); the
/// entry keeps how that went ([BackgroundRunRecord.photoRead]). Nothing
/// read is sent (probeNewestPhotoRead says what stays on the phone).
/// [spike] hears each photo's start and end for the spike log
/// (spike_log.dart): times, the verdict's kind, never its content.
@visibleForTesting
Future<bool> headlessBackfillWith({
  required AppSettings settings,
  required SharedPreferences prefs,
  required PhotoIntake intake,
  required Future<PhotoPipeline> Function() pipeline,
  required Future<void> Function(String title, String body, {String? payload})
      showMealCard,
  DateTime Function() clock = DateTime.now,
  Duration? budget,
  DateTime? startedAt,
  DateTime? finishBy,
  void Function()? photoOffered,
  DeferredAssets? deferred,
  bool launchRecorded = false,
  BackgroundRunRecorder? recorder,
  Future<bool?> Function()? photoAccess,
  Duration? recentFirstWindow,
  bool stopWithoutConsent = false,
  bool Function()? stopOffering,
  RunTally? tally,
  PhotoReadProbe? photoReadProbe,
  SpikeEventSink? spike,
}) async {
  // First, unconditionally: "the OS ran us" is what Settings reports,
  // whatever the guards below decide. Skipped when [runHeadlessBackfill]
  // already wrote it before loading the settings — one launch, one stamp.
  if (!launchRecorded) await recordBackgroundLaunch(prefs, clock);
  await recorder?.stage(BackgroundRunStage.settings);
  // Belt and braces: on Android disabling the watcher cancels the job, but
  // a stale chain must never scan against the user's setting. On iOS the
  // job stays registered (iCloud Backup, the summary's re-arm), so this is
  // where a run with the watcher off stops.
  if (!settings.watcherEnabled) {
    await recorder?.finish(BackgroundStop.watcherOff);
    return true;
  }
  // No key yet / quota latch armed / an earlier automatic photo came back
  // 'key rejected' or 'region blocked' (the automatic-analysis latch):
  // analyses cannot succeed, so don't even read photo bytes — every 30
  // minutes this used to re-upload the whole window. The watermark stays
  // put — those photos are scanned once the blocker clears
  // (release-not-burn keeps them eligible).
  if (!settings.canAutoAnalyze) {
    await recorder?.finish((settings.activeApiKey ?? '').trim().isEmpty
        ? BackgroundStop.noKey
        : settings.autoAnalysisNeedsHttps
            ? BackgroundStop.needsHttps
            : BackgroundStop.paused);
    return true;
  }
  // Sharing with the AI service the settings name is stopped: the send
  // gate at each photo (AiSendGate) would refuse every one, so nothing is
  // read for it either (iOS, 2026-11-28). The gate's own rule, read from
  // the settings this run just loaded; the gate still asks again, from
  // disk, before each send.
  if (stopWithoutConsent && !aiSendGateFor(settings).allowed()) {
    await recorder?.finish(BackgroundStop.noConsent);
    return true;
  }
  // iCloud Backup (1.7.0): a restore offer is open or a restore is
  // running in the app. Photos logged now would win over the backup's own
  // (possibly corrected) meals for the same photos, so the scan waits for
  // the answer (a 30-minute lease, renewed while a restore runs).
  if (backupHoldsCatchUp(prefs, clock())) {
    await recorder?.finish(BackgroundStop.paused);
    return true;
  }
  final scanStart = clock();
  final since = readStoredInstant(prefs.getString(backgroundWatermarkPrefsKey));
  // What counts as news in the run's summary (RunTally).
  tally?.checkedThrough = since;
  await recorder?.stage(BackgroundRunStage.scan);

  Future<void> checkpoint(DateTime mark) async {
    // Monotonic forward only, never past this scan's start.
    final moved = await advanceBackgroundWatermark(prefs, mark, cap: scanStart);
    if (moved != null) await recorder?.checkpoint(moved);
  }

  // When the photo in flight was handed over (the spike log's ms).
  DateTime? spikeOffered;
  // The pipeline (and its database handle) is built ONLY past the guards:
  // most runs guard out or find nothing, and every needless cross-isolate
  // open is a shot at the shared-handle transaction races.
  final drain = await drainBackfill(
    intake,
    await pipeline(),
    since: since?.subtract(backgroundScanOverlap),
    deadline: budget == null ? null : (startedAt ?? scanStart).add(budget),
    finishBy: finishBy,
    clock: clock,
    // Photos imported late, with whatever budget the scan left (G1b).
    lateImports: true,
    recentFirst: recentFirstWindow == null
        ? null
        : RecentFirst(
            since: scanStart.subtract(recentFirstWindow),
            checkedThrough: since),
    stopOffering: stopOffering,
    onScanEnded: tally == null ? null : () => tally.scanEnded = true,
    onOffer: (photo) async {
      photoOffered?.call();
      spikeOffered = clock();
      spikeSend(spike, 'photo_start', {
        'at': spikeOffered!.toUtc().toIso8601String(),
        'taken': photo.capture?.createDate?.toUtc().toIso8601String(),
      });
      await recorder?.offered();
    },
    onOutcome: (photo, o, safeFrontier) async {
      tally?.outcome(o, takenAt: photo.capture?.createDate);
      final ended = clock();
      spikeSend(spike, 'photo_end', {
        'at': ended.toUtc().toIso8601String(),
        'verdict': o.kind.name,
        'left': o.retryable,
        if (spikeOffered case final began?)
          'ms': ended.difference(began).inMilliseconds,
      });
      await recorder?.processed(
          saved: o.kind == PhotoOutcomeKind.saved ||
              o.kind == PhotoOutcomeKind.leftoverApplied,
          released: o.retryable,
          left: o.retryable ? backgroundLeftFor(o) : null);
      // A photo this engine could not decode (deferUndecodable) is counted;
      // twice, and later runs pass it over instead of halting on it again.
      if (o.retryable && o.errorKind == AnalysisErrorKind.badPhoto) {
        await deferred?.deferred(photo.assetId);
      } else if (!o.retryable) {
        await deferred?.settled(photo.assetId);
      }
      // Per photo, BEFORE the next one: a WorkManager hard-stop mid-batch
      // must not lose the notification for an already-saved meal, nor the
      // progress the run already made.
      // A leftover deduction CUTS an already-logged meal's calories, so
      // an unattended one needs a card as much as a new meal does — it
      // used to be silent here (the foreground snackbar was its only
      // announcement, and the headless path has no snackbar).
      if (o.kind == PhotoOutcomeKind.saved ||
          o.kind == PhotoOutcomeKind.leftoverApplied) {
        // In the app language, like the coach summary (headless, so via
        // the saved preference rather than a BuildContext).
        final l = localizationsFor(settings.appLanguage);
        await showMealCard(
            o.kind == PhotoOutcomeKind.saved
                ? l.mealCardAutoTitle
                : l.mealCardLeftoverTitle,
            mealCardBody(l, o),
            // The meal logged, or the one the leftovers were deducted
            // from: a tap on the card goes to it.
            payload: revealForMeal(o)?.payload);
      }
      // The intake's safeFrontier is the ONLY persistable value: it is
      // createDate-based (the watermark's timebase), halts at transient
      // failures, and is null for truncated windows. Deriving it from the
      // photo (filename dates) skipped photos permanently.
      if (!o.retryable && safeFrontier != null) {
        await checkpoint(safeFrontier);
      }
    },
  );
  // SPIKE BUILD: could this run read a photo at all (a locked phone is the
  // question)? After the scan, so the photos' own time is untouched, and
  // past every guard above, so only where the scan reads photos anyway. A
  // scan that read a photo's original has answered already ('scan_ok').
  // None is tried once Chopstats came to the screen, where the scan stops
  // offering photos too ('skipped_app_open'; iOS review, 2026-11-29), with
  // under [photoReadProbeRoom] left before [finishBy] ('skipped'), or
  // without photo access ('no_access'). Only a photo of the scan's own
  // window: the newest taken from the automatic window's start to an hour
  // past the scan's, as the library lists the scan's (data review,
  // 2026-11-29). Bounded, and never fatal.
  if (photoReadProbe != null) {
    String read;
    if ((recorder?.current?.offered ?? 0) > 0) {
      read = 'scan_ok';
    } else if (stopOffering?.call() ?? false) {
      read = 'skipped_app_open';
    } else if (finishBy != null &&
        finishBy.difference(clock()) < photoReadProbeRoom) {
      read = 'skipped';
    } else if (await _photoAccessNow(photoAccess) == false) {
      read = 'no_access';
    } else {
      try {
        read = await photoReadProbe(
            lookbackCutoff(scanStart, settings.lookbackDays),
            scanStart.add(const Duration(hours: 1)));
      } catch (e) {
        read = 'error:${e.runtimeType}';
      }
    }
    await recorder?.photoRead(read);
    spikeSend(spike, 'photo_read', {'result': read});
  }
  // Final watermark: ONLY the intake's frontier — no scanStart fast path.
  // Outcomes can't see photos whose byte read failed (they never reach the
  // sink), so "no retryable outcomes" does NOT mean full coverage; the
  // frontier is the single honest source. Cost: the next run re-offers
  // every photo in the overlap hour before it (backgroundScanOverlap), not
  // just the newest; the ledger absorbs them without a model call.
  if (drain.frontier != null) await checkpoint(drain.frontier!);
  await recorder?.releasedUnprocessed(drain.deadlineReleases);
  // This run ARMED the automatic-scan pause (it started unpaused — see the
  // guard above): the background has no snackbar, and without a word the
  // scan just stops for up to a day. One notice per arm: every later run
  // is guarded out above until the pause lifts. Re-read from disk first:
  // a key edited in the foreground during this run has already lifted the
  // pause there, and a notice about it would be stale.
  await settings.reloadAnalysisBlock();
  final pausedUntil = settings.analysisBlockedUntil;
  if (pausedUntil != null) {
    final l = localizationsFor(settings.appLanguage);
    final line = autoScanPausedLine(l,
        kind: settings.analysisBlockedKind,
        until: pausedUntil,
        provider: settings.provider.name,
        serverBackend: settings.serverBackend);
    if (line != null) {
      try {
        await showMealCard(l.autoScanPausedTitle, line);
      } catch (_) {}
    }
  }
  if (recorder != null) {
    await recorder.finish(
        await _stopReason(drain,
            pausedNow: pausedUntil != null,
            listedNothing: recorder.current?.enumerated == 0,
            photoAccess: photoAccess),
        watermarkAfter:
            readStoredInstant(prefs.getString(backgroundWatermarkPrefsKey)));
  }
  return true;
}

/// Why a photo whose verdict keeps it for later was left, for the run's
/// record ([BackgroundLeft]): the AI service was busy or over its limit,
/// it could not be reached or answered with an error (the analyzers' one
/// "network or service issue"), or anything else.
@visibleForTesting
String backgroundLeftFor(PhotoOutcome o) => switch (o.errorKind) {
      AnalysisErrorKind.serverBusy ||
      AnalysisErrorKind.rateLimited =>
        BackgroundLeft.busy,
      AnalysisErrorKind.network => BackgroundLeft.unreachable,
      _ => BackgroundLeft.other,
    };

/// Why the photo the run's deadline cut off was left, from what the run
/// was waiting for then ([RunTraffic.cutOffAt]).
@visibleForTesting
String backgroundLeftForCut(CutOffAt at) => switch (at) {
      CutOffAt.preparing => BackgroundLeft.preparing,
      CutOffAt.busy => BackgroundLeft.busy,
      CutOffAt.unreachable => BackgroundLeft.unreachable,
      CutOffAt.waiting => BackgroundLeft.deadline,
    };

/// The body of a background meal card: the meal itself ('Pasta — ~650
/// kcal'), under a title that already says what happened. It used to be
/// outcomeBody's snackbar line, which repeats it: 'Meal logged: …' under
/// 'Meal logged automatically' (Play push, UX screenshot 06). A meal with
/// no description is named like everywhere else (nlUnnamedMeal); without
/// a name or calories, the pipeline's summary, then the snackbar line.
@visibleForTesting
String mealCardBody(AppLocalizations l, PhotoOutcome o) {
  final analysis = o.analysis;
  final raw = o.mealName;
  final name = raw == null
      ? null
      : analysis != null && mealDescription(analysis, fallback: '').isEmpty
          ? l.nlUnnamedMeal
          : raw;
  final kcal = o.kcal;
  switch (o.kind) {
    case PhotoOutcomeKind.saved:
      if (name != null && kcal != null) {
        return l.outcomeSavedSummary(name, kcal);
      }
    case PhotoOutcomeKind.leftoverApplied:
      final cut = o.deductedKcal;
      if (name != null && kcal != null && cut != null) {
        return l.outcomeLeftoverSummary(name, '$cut', kcal);
      }
    default:
  }
  return o.detail ?? outcomeBody(l, o);
}

/// How a scan that ran to the end of [headlessBackfillWith] stopped, for
/// the diagnostics record. The budget first (photos are waiting), then a
/// pause this run armed (the rest were released), then a scan that died or
/// listed nothing because the app may not read the library. A run whose
/// photos stopped because Chopstats came to the screen says so (review,
/// 2026-11-28): it used to read "Used its time".
Future<String> _stopReason(BackfillDrain drain,
    {required bool pausedNow,
    required bool listedNothing,
    Future<bool?> Function()? photoAccess}) async {
  if (drain.cutShort) {
    return drain.stoppedOffering
        ? BackgroundStop.appOpened
        : BackgroundStop.budget;
  }
  if (pausedNow) return BackgroundStop.paused;
  if (!drain.scanCompleted || listedNothing) {
    bool? access;
    try {
      access = await photoAccess?.call();
    } catch (_) {}
    if (access == false) return BackgroundStop.noPermission;
  }
  final error = drain.scanError;
  if (!drain.scanCompleted && error != null) return BackgroundStop.error(error);
  return BackgroundStop.done;
}

/// [photoAccess]'s answer now (SPIKE BUILD: the newest photo's read asks
/// it first); null when there is none or it throws.
Future<bool?> _photoAccessNow(Future<bool?> Function()? photoAccess) async {
  try {
    return await photoAccess?.call();
  } catch (_) {
    return null;
  }
}

/// Production assembly for one background run. Mirrors di.dart's startup
/// EXCEPT reclaimStaleProcessing: that launch sweep assumes it owns the
/// only pipeline, and the foreground app may be mid-analysis right now —
/// reclaiming its 'processing' reservation here could double-log a meal.
///
/// The daily summary: after the scan the run RE-ARMS the OS card, on both
/// platforms, so a meal logged while the app was closed is in the card the
/// OS delivers at the slot (os_summary.dart). Android used to POST it from
/// this job instead (2026-08-06 to the Play push), which is why it came
/// late, or never offline or in the Rare and Restricted buckets.
///
/// The launch marker is written BEFORE the settings load, and a failed load
/// ends the run as a success. Loading reads every key from the keychain;
/// on a locked iPhone that read threw (keys were stored under a class
/// readable only while unlocked), the run died silently, and the 后台扫描
/// row read as if iOS had never run the task (2026-10-09). The keystore
/// now survives a locked phone (MigratingKeyStore), and should a load
/// still fail — say before the first unlock after a reboot — the row
/// shows that iOS did run the task. The seams exist for that test.
///
/// workmanager's dispatcher calls this one and gets the run's ok, exactly
/// as before 2026-11-28: [runBackgroundScan] has the run, and its summary.
Future<bool> runHeadlessBackfill({
  bool? isIOS,
  Future<AppSettings> Function()? loadSettings,
  Future<SharedPreferences> Function()? loadPrefs,
  DateTime Function() clock = DateTime.now,
}) async {
  final summary = await runBackgroundScan(
      isIOS: isIOS,
      loadSettings: loadSettings,
      loadPrefs: loadPrefs,
      clock: clock);
  final error = summary.error;
  if (error != null) {
    Error.throwWithStackTrace(error, summary.stackTrace ?? StackTrace.empty);
  }
  return summary.ok;
}

/// One background run ([runHeadlessBackfill] says what it does), and what
/// it did ([BackgroundRunSummary]). Never throws: what the run threw is in
/// the summary.
///
/// 2026-11-28, for the Check new photos action (intent_scan.dart):
///  * [trigger] goes into the run's entry ([BackgroundTrigger]).
///  * [offerBudget] and [runDeadline] are the run's limits, counted from
///    its start; null: today's for the platform ([iosBackgroundBudget] and
///    [iosRunDeadline], [androidBackgroundBudget] and
///    [androidRunDeadline]).
///  * [nativeLaunch]: when the run began natively, in
///    [backgroundNativeLaunchPrefsKey]'s format, handed to this engine
///    with its start, so another run's stamp in the store can never be
///    taken for it. Null: the stamp in the store, as workmanager's runs
///    have always read it.
///  * [stopOffering]: once it says yes, no further photo is started
///    ([drainBackfill]).
///  * iOS only: a refresh run does nothing when another background run is
///    going ([otherBackgroundRunGoing]), and says so
///    ([refreshSkippedPrefsKey]); every run offers the photos just taken
///    first ([iosRecentFirstWindow]); and it reads no photo while sharing
///    with the AI service is stopped. Android's run is as it was.
///
/// SPIKE BUILD (2026-11-29), iPhone only:
///  * [lockedAtStart]: whether the phone was locked when the run began, as
///    iOS said natively then (the action's and the reminder's runner pass
///    it); null: a refresh run reads its own stamp
///    ([backgroundNativeLockedPrefsKey]). Kept in the run's entry.
///  * [spike]: hears the run's steps for the spike log (spike_log.dart).
///  * [photoReadProbe]: the newest photo's read once the guards passed
///    ([headlessBackfillWith]); null: [probeNewestPhotoRead] on iOS.
Future<BackgroundRunSummary> runBackgroundScan({
  bool? isIOS,
  Future<AppSettings> Function()? loadSettings,
  Future<SharedPreferences> Function()? loadPrefs,
  DateTime Function() clock = DateTime.now,
  String trigger = BackgroundTrigger.refresh,
  Duration? offerBudget,
  Duration? runDeadline,
  String? nativeLaunch,
  bool Function()? stopOffering,
  bool? lockedAtStart,
  SpikeEventSink? spike,
  @visibleForTesting PhotoReadProbe? photoReadProbe,
  @visibleForTesting http.Client? client,
}) async {
  // FIRST, before anything can decode a photo: this isolate is the
  // headless engine. On iOS its GPU is off for the whole run and a dart:ui
  // decode never finishes, so platform_decode must skip that step here
  // (2026-10-18).
  isHeadlessEngine = true;
  // iOS's grant is already running: the time budgets count from here, or
  // from the native launch stamp when there is one for this run (the
  // engine boot came out of the grant too).
  final enteredDart = clock();
  final ios = isIOS ?? Platform.isIOS;
  spikeSend(spike, 'dart_start', {'at': enteredDart.toUtc().toIso8601String()});
  final SharedPreferences prefs;
  try {
    prefs = await (loadPrefs ?? SharedPreferences.getInstance)();
  } catch (e, st) {
    // Nothing can be recorded without the store; the dispatcher's answer
    // is as it was (handleBackgroundTask turns a throw into success).
    return BackgroundRunSummary(
        ok: true, trigger: trigger, error: e, stackTrace: st);
  }
  final launchStamp =
      nativeLaunch ?? prefs.getString(backgroundNativeLaunchPrefsKey);
  final startedAt =
      ios ? backgroundRunStart(launchStamp, enteredDart) : enteredDart;
  // SPIKE BUILD: a refresh run's lock state, from its own native stamp
  // (only when that stamp is this run's start).
  final locked = lockedAtStart ??
      (ios && startedAt != enteredDart
          ? lockedFromNativeStamp(
              prefs.getString(backgroundNativeLockedPrefsKey), launchStamp)
          : null);
  // An iOS refresh run that comes second does nothing, and writes nothing
  // of the other run's: no launch stamp, no entry (2026-11-28). It says it
  // is over, for the action's runner. The action's runs are one at a time
  // already (HeadlessScanRunner.swift; otherBackgroundRunGoing says why
  // they do not ask).
  if (ios &&
      trigger == BackgroundTrigger.refresh &&
      await otherBackgroundRunGoing(prefs, now: clock())) {
    await noteRefreshSkipped(prefs, clock());
    return BackgroundRunSummary(ok: true, trigger: trigger, overlapped: true);
  }
  await recordBackgroundLaunch(prefs, clock);
  // This run's diagnostics entry, rewritten at every step so a run iOS
  // kills still shows how far it got (background_runs.dart).
  final recorder = BackgroundRunRecorder(prefs,
      platform: ios ? 'ios' : 'android', clock: clock, trigger: trigger);
  await recorder.begin(
      watermarkBefore:
          readStoredInstant(prefs.getString(backgroundWatermarkPrefsKey)),
      bootLead: enteredDart.difference(startedAt),
      lockedAtStart: locked);
  final deadline =
      runDeadline ?? (ios ? iosRunDeadline : androidRunDeadline);
  final inFlight = RunInFlight(
      deadline: startedAt.add(deadline),
      window: ios ? slowPhotoWindow : androidSlowPhotoWindow,
      clock: clock,
      client: client);
  inFlight.recorder = recorder;
  final run = _runAfterLaunch(
      ios: ios,
      prefs: prefs,
      recorder: recorder,
      startedAt: startedAt,
      inFlight: inFlight,
      loadSettings: loadSettings,
      offerBudget:
          offerBudget ?? (ios ? iosBackgroundBudget : androidBackgroundBudget),
      runDeadline: deadline,
      stopOffering: stopOffering,
      photoReadProbe: ios
          ? (photoReadProbe ??
              (since, until) =>
                  probeNewestPhotoRead(since: since, until: until))
          : null,
      spike: spike);
  // The whole run ends in its time, whatever it is stuck on: inside iOS's
  // grant, and before WorkManager's 10-minute stop on Android.
  BackgroundRunSummary summary;
  try {
    final ok = await finishWithinGrant(run,
        left: startedAt.add(deadline).difference(clock()),
        recorder: recorder,
        abandon: ios ? inFlight.abandon : inFlight.endAtDeadline,
        abandonLimit: ios ? iosAbandonLimit : androidDeadlineWrapUp);
    summary = inFlight.tally
        .summary(ok: ok, record: recorder.current, trigger: trigger);
  } catch (e, st) {
    summary = inFlight.tally.summary(
        ok: true,
        record: recorder.current,
        trigger: trigger,
        error: e,
        stackTrace: st);
  }
  spikeSend(spike, 'run_end', {
    'at': clock().toUtc().toIso8601String(),
    'stop': summary.stop,
    'meals': summary.meals,
    'waiting': summary.waiting,
  });
  return summary;
}

/// How long iOS's deadline waits for the photo in flight to be released
/// before replying ([finishWithinGrant]).
const Duration iosAbandonLimit = Duration(milliseconds: 1500);

/// How long Android's deadline waits for the release and the summary's
/// re-arm ([RunInFlight.endAtDeadline]): inside the minute between
/// [androidRunDeadline] and WorkManager's 10-minute stop.
const Duration androidDeadlineWrapUp = Duration(seconds: 30);

/// How long a photo must have had to itself, before the iOS run's
/// deadline, for a cut-off to count against it ([DeferredAssets.cutOff]):
/// offered no later than 7 s into the run. Most first photos of a run have
/// it; a photo offered after another was processed mostly has not, and its
/// cut-off says nothing about the photo (review, 2026-10-19). The window
/// is necessary, not sufficient: the cut must also have come before
/// anything was sent for the photo ([RunInFlight.abandon]).
const Duration slowPhotoWindow = Duration(seconds: 15);

/// Android's [slowPhotoWindow]: 5 minutes before [androidRunDeadline], so
/// offered no later than 4 minutes into the run. iOS's 15 s counted every
/// Android cut — offers stop 2 minutes before the deadline — and a photo
/// offered late while the server hung was passed over (review
/// 2026-11-19). The length was chosen as one full attempt of the slowest
/// analyzer (ServerAnalyzer.deadline); a cut that comes with a request
/// out no longer counts at all, so it now only says how long the phone
/// must have been preparing the photo.
const Duration androidSlowPhotoWindow = Duration(minutes: 5);

/// What the run's deadline needs from a run still going: its pipeline
/// once built, its deferral notes once loaded, when the photo in flight
/// was offered, and what has been sent for it since.
@visibleForTesting
class RunInFlight {
  /// [client]: where the run's analyzer sends (tests); the run's own
  /// [http.Client] otherwise, made at its first request.
  RunInFlight(
      {this.deadline,
      this.window = slowPhotoWindow,
      DateTime Function()? clock,
      http.Client? client})
      : _clock = clock ?? DateTime.now,
        traffic = RunTraffic(client);

  /// When the run must be over ([iosRunDeadline] or [androidRunDeadline]
  /// from its start); null: no deadline (tests).
  final DateTime? deadline;

  /// How long a photo must have had before [deadline] for its cut-off to
  /// count ([slowPhotoWindow] on iOS, [androidSlowPhotoWindow]).
  final Duration window;
  final DateTime Function() _clock;
  PhotoPipeline? pipeline;
  DeferredAssets? deferred;
  DateTime? _offeredAt;

  /// The run's diagnostics entry: [abandon] says in it why the photo the
  /// deadline cut off was left. Null (tests): nothing is said.
  BackgroundRunRecorder? recorder;

  /// The HTTP client the run's analyzer sends through, whichever AI
  /// service it is: what was sent for the photo in flight, and what came
  /// back, is the evidence [abandon] goes by (run_traffic.dart).
  final RunTraffic traffic;

  /// The summary's re-arm ([rearmSummaryAfterRun]), set once the run has
  /// its settings and notifier: Android's deadline runs it
  /// ([endAtDeadline]).
  Future<void> Function()? rearm;

  /// What the run has done so far, for its summary: kept here so a run its
  /// deadline ends still has it ([runBackgroundScan]).
  final RunTally tally = RunTally();

  /// Android's end at [androidRunDeadline]: the photo in flight released
  /// ([abandon]), then the summary re-armed — the run's own re-arm sits at
  /// its end, which a run cut short never reaches (review, 2026-11-13).
  /// Never throws: the reply to WorkManager matters more.
  Future<void> endAtDeadline() async {
    try {
      await abandon();
    } catch (_) {}
    try {
      await rearm?.call();
    } catch (_) {}
  }

  /// A photo was handed to the pipeline: the one in flight from now on
  /// (the background pipeline takes one photo at a time).
  void offered() {
    _offeredAt = _clock();
    traffic.next();
  }

  /// MealsDao.loggedAssetIds through the run's own database handle (the
  /// pipeline's): the late-import pass opens no second one. Nothing is
  /// known before the pipeline exists — the pass then reads, and the
  /// ledger answers.
  Future<Set<String>> loggedAssetIds(List<String> assetIds) async {
    final dao = pipeline?.dao;
    return dao == null ? const <String>{} : dao.loggedAssetIds(assetIds);
  }

  /// Releases the photo in flight ([PhotoPipeline.abandon]). It stays
  /// eligible, and the next run offers it again.
  ///
  /// The cut also counts against the photo only when the run's own
  /// evidence points at it (2026-11-28): it had at least [window] to
  /// itself, and in all that time nothing was sent for it
  /// ([CutOffAt.preparing]: the phone was still on its food check or its
  /// decode). After [cutsBeforePassOver] of those, later runs pass it over
  /// (the app's catch-up still logs it), so one photo this engine cannot
  /// get ready does not eat every run and hold the watermark, and every
  /// photo after it, until the app opens.
  ///
  /// Every other cut costs the photo nothing more than the retry: offered
  /// late; cut off with its request out and unanswered; cut off after the
  /// AI service said it was busy, or could not be reached. A busy server,
  /// a hung network and a slow answer all cut off whatever photo the run
  /// meets, and a full window used to count each one against the photo
  /// (three, and it got no background log until the app was opened).
  ///
  /// What that leaves, knowingly: a photo the AI service answers too
  /// slowly for in every run is sent again by each one and holds the
  /// watermark until the app opens. From the phone it looks the same as a
  /// hung network, and the run cannot tell which it is.
  Future<void> abandon() async {
    // Read before the release, which awaits: an answer that lands
    // meanwhile is not what the photo was cut off at.
    final cutAt = traffic.cutOffAt;
    // Why the photo in flight was left, for the run's record: in the
    // entry from this call on, BEFORE the release (review, 2026-11-28).
    // The photo's answer can land while it is being released, or on
    // Android during the summary's re-arm after it; the abandoned run
    // then reports the same photo "left for later" (one photo showed as
    // two), and can run on to its own end and close the entry. The
    // entry's write starts here, ahead of the release and of the deferral
    // the next run goes by, and is awaited only at the end: neither of
    // them waits for it.
    final log = recorder;
    final noted = log != null && log.photoInFlight
        ? log.cutOff(backgroundLeftForCut(cutAt))
        : null;
    final assetId = await pipeline?.abandon();
    if (assetId == null || assetId.isEmpty) {
      // Nothing was held to release. With nothing sent either, the photo
      // had not been reserved yet (it was still being hashed, or the
      // database had not answered): left like any other, and the entry
      // says so (it used to read "1 read, 0 processed, 0 left for
      // later"); no cut counts against it, as before. With something
      // sent, the pipeline was done with the photo before the deadline: a
      // meal saved and its thumbnail still coming, or a verdict it has
      // yet to report. That photo was not cut off, so the count above is
      // taken back and its own stands. (A verdict that needed nothing
      // sent, such as "already logged" or a glasses photo the on-phone
      // check turned away, reads as "not reserved yet" until it is
      // counted: the run cannot tell the two apart. One that keeps the
      // photo then takes the cut back: BackgroundRunRecorder.processed.)
      if (noted != null && cutAt != CutOffAt.preparing) {
        await log?.cutWithdrawn();
      }
      await noted;
      return;
    }
    final at = _offeredAt, end = deadline;
    if (cutAt == CutOffAt.preparing &&
        at != null &&
        end != null &&
        end.difference(at) >= window) {
      await deferred?.cutOff(assetId);
    }
    await noted;
  }
}

/// [runHeadlessBackfill] past the launch stamp: settings, the scan, the
/// summary card, and on iOS the iCloud Backup.
Future<bool> _runAfterLaunch({
  required bool ios,
  required SharedPreferences prefs,
  required BackgroundRunRecorder recorder,
  required DateTime startedAt,
  required RunInFlight inFlight,
  required Duration offerBudget,
  required Duration runDeadline,
  Future<AppSettings> Function()? loadSettings,
  bool Function()? stopOffering,
  PhotoReadProbe? photoReadProbe,
  SpikeEventSink? spike,
}) async {
  final AppSettings settings;
  try {
    // Read-only key store: only the UI engine moves keys between keychain
    // classes, or an upload key an earlier version stored into its item,
    // so the two engines can never race on either one-time move.
    settings = await (loadSettings ??
        () => AppSettings.load(
            keyStore: platformKeyStore(migrate: false), readOnlyKeys: true))();
  } catch (e) {
    await recorder.finish(BackgroundStop.error(e));
    // Success, not a retry: the next scheduled run tries again, and a
    // WorkManager retry storm helps nobody (background.dart's rule).
    return true;
  }
  // Android 13 and later: a language picked for the app in Android's
  // settings since the app last ran is this run's (read only).
  final languageAgreed =
      takeAndroidLanguageForRun(settings, prefs, android: !ios);
  await recorder.stage(BackgroundRunStage.settings);
  // The Google Play build (core/app_channel.dart): the job of a GitHub
  // install it was installed over, run before the app was opened. No scan
  // (no photo permission either): Watch Camera Roll is turned off as the
  // first launch would, the app owes its one notice (play_channel.dart),
  // and the job cancels itself (backgroundJobWanted is false there).
  if (!photoLibraryInBuild) {
    try {
      await retireWatchCameraRoll(settings, prefs);
    } catch (_) {
      // The app's launch tries again.
    }
    await recorder.finish(BackgroundStop.watcherOff);
    try {
      await syncBackgroundScan(settings);
    } catch (_) {
      // The app's launch cancels it instead (di.dart).
    }
    return true;
  }
  final deferred = inFlight.deferred = await DeferredAssets.load(prefs);
  // Where this engine leaves word of a meal it saved: its own
  // meals-changed signal has no listener, and the app may be open
  // (refresh_signal.dart).
  final localStore = LocalNoBackupStore.platform();
  // Time-derived id seed: cards from successive runs stack instead of
  // overwriting each other. Base 10000 keeps the whole range clear of the
  // fixed daily-report id 9001 (a colliding meal card would silently
  // REPLACE an unread daily report).
  final notifier = ReportNotifier(
      channelStrings: () => notificationChannelFor(settings.appLanguage),
      mealChannelStrings: () =>
          mealNotificationChannelFor(settings.appLanguage),
      // Android: the summary over two or more of this run's and earlier
      // runs' cards (PR80-B2), in the app language too.
      mealGroupStrings: () => mealGroupSummaryFor(settings.appLanguage),
      mealCardIdSeed: 10000 +
          (DateTime.now().millisecondsSinceEpoch ~/ 10000) % 8640000);
  // After the scan (below) — or at Android's deadline, should the scan
  // still be going then (RunInFlight.endAtDeadline).
  inFlight.rearm = () => rearmSummaryAfterRun(
      prefs: prefs,
      settings: settings,
      notifier: notifier,
      openDao: createMealsDao,
      ios: ios,
      languageAgreedAtStart: languageAgreed);
  final bool ok;
  try {
    ok = await headlessBackfillWith(
      settings: settings,
      prefs: prefs,
      intake: createPhotoIntake(settings,
          onBackfillListed: recorder.listed,
          passOver: deferred.passOver,
          loggedAssetIds: inFlight.loggedAssetIds,
          // iOS: a photo a meal already names is counted covered without
          // a read, by the scan as by the late-import pass, so the 15 s
          // in which this run may start a photo go to new ones. Android's
          // run reads them as it always did (LibraryPhotoIntake
          // .scanSkipsLogged says why).
          scanSkipsLogged: ios,
          onScanSkippedLogged: recorder.alreadyLogged,
          // The summary's photos still waiting: those taken after the
          // watermark that have no verdict yet (iOS's recent pass reports
          // them; RunTally says why only those).
          onScanWaiting: inFlight.tally.waitingNow),
      pipeline: () async => inFlight.pipeline = PhotoPipeline(
          dao: await createMealsDao(),
          // A meal saved, or cut for leftovers: the open app, if there is
          // one, is told through a note it looks for (it used to find out
          // at its next return, tab tap or save of its own).
          onMealSaved: () =>
              unawaited(noteMealsChangedForOtherEngine(localStore)),
          // B14's previous-night candidates, under the consent that says so.
          previousDayContext: () => settings.previousDayLeftoverContext,
          // Through the run's own client, whichever AI service it is: what
          // was sent for the photo in flight is what the deadline goes by
          // (RunInFlight.abandon).
          analyzer:
              createMultiProviderAnalyzer(settings, client: inFlight.traffic),
          latch: autoScanLatchFor(settings),
          // The AI consent at each send, re-read from disk: the open app
          // may have stopped sharing since this run loaded its settings.
          sendGate: aiSendGateFor(settings, rereadFromDisk: true),
          // A glasses preview copy waits once for its full-size one (G2b).
          previewHold: holdGlassesPreview,
          // Design G3: the switch as this run loaded it, and on iOS the
          // on-device food check — on the CPU, or deferred to the app.
          includeGlasses: () => settings.watchGlasses,
          foodCheck: ios ? foodScoreViaImageIO : null,
          glassesCheckLog: recordGlassesCheckLocally,
          // iOS only: there dart:ui cannot decode (platform_decode.dart).
          deferUndecodable: ios),
      showMealCard: (title, body, {payload}) async {
        await notifier.init(); // idempotent; deferred until a card exists
        await notifier.showMealCard(title, body, payload: payload);
      },
      budget: offerBudget,
      startedAt: startedAt,
      finishBy: inFlight.deadline,
      photoOffered: inFlight.offered,
      deferred: deferred,
      launchRecorded: true,
      recorder: recorder,
      photoAccess: photoLibraryAccess,
      // iOS (2026-11-28): the photos just taken first, and no photo read
      // while sharing with the AI service is stopped. Android: neither.
      recentFirstWindow: ios ? iosRecentFirstWindow : null,
      stopWithoutConsent: ios,
      stopOffering: stopOffering,
      tally: inFlight.tally,
      photoReadProbe: photoReadProbe,
      spike: spike,
    );
  } catch (e) {
    // A throw the scan did not contain (the database would not open, say):
    // the entry names its class, and WorkManager still sees the failure.
    await recorder.finish(BackgroundStop.error(e));
    rethrow;
  }
  // The scan's work is saved either way; a failed re-arm is refreshed at
  // the next open (rearmSummaryAfterRun never throws).
  await inFlight.rearm!();
  if (ios) {
    // iCloud Backup (1.7.0): only a backup this install already owns, only
    // if something changed, with at least 8 s left before the deadline;
    // never a first write, a download or a question here (G8).
    try {
      await BackupCoordinator.runHeadless(
          dao: await createMealsDao(),
          prefs: prefs,
          left: startedAt.add(runDeadline).difference(DateTime.now()),
          tempDir: getTemporaryDirectory);
    } catch (_) {
      // The next run or the app's own triggers back up instead.
    }
    // SPIKE BUILD: the mealtime reminders are re-armed with the summary's
    // hooks, this one included (never throws). After iCloud Backup, whose
    // time this must not take (data review, 2026-11-29).
    await rearmMealtimeRemindersAfterRun(prefs, settings.appLanguage);
  }
  return ok;
}

/// No key store for [summarySettingsNow]'s read: it reads the summary's
/// settings, which live in preferences, never a key.
class _NoKeys implements SecureKeyStore {
  const _NoKeys();
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
  @override
  Future<void> delete(String key) async {}
}

/// The settings as the open app may have changed them since this run
/// loaded its own — up to [androidRunDeadline] earlier: the summary's
/// switch, time, goal and language among them (review, 2026-11-13; the
/// precedent is AppSettings.reloadAiConsent). Read again from disk through
/// AppSettings' own loader, which only reads (its one possible write, the
/// one-time consent seed, depends on the provider alone and is written by
/// the first load), with no key store: the keys stay out of it. Loaded as
/// the background engine (readOnlyKeys): finding no upload key, the app
/// engine's load records the address's host for one it may not have read
/// (AppSettings._noteServerKeyUnread), which this load, with no key store
/// at all, must never do. The run's own copy when the store cannot be read.
///
/// The language is the run's (takeAndroidLanguageForRun) while the app
/// and Android still agree on the language they agreed on when the run
/// began ([agreedAtStart]): this engine's locales are still those of then,
/// and after a round of the app's sync since, the stored language is the
/// newer word.
@visibleForTesting
Future<AppSettings> summarySettingsNow(
    SharedPreferences prefs, AppSettings loaded,
    {String? agreedAtStart}) async {
  try {
    await prefs.reload();
    final now = await AppSettings.load(
        prefs: prefs, keyStore: const _NoKeys(), readOnlyKeys: true);
    if (agreedAtStart != null &&
        prefs.getString(appLanguageAndroidPrefsKey) == agreedAtStart) {
      takeAndroidLanguageForRun(now, prefs, android: true);
    }
    return now;
  } catch (_) {
    return loaded;
  }
}

/// Android 13 and later: a language picked for the app in Android's
/// settings since the app last ran becomes [settings]' language for this
/// run (app_language_sync.dart backgroundAppLanguage, from the language
/// the app and Android last agreed on and this engine's first locale,
/// which Android takes from that setting): the meal cards, the pause
/// notice, the notification channels' names and the meal names the model
/// is asked for. Only the app engine's sync writes the language, at the
/// app's next launch: nothing is written here. Returns the agreement read
/// (null: none, or not Android). [android] defaults to the platform;
/// [locales] to this engine's. Never throws.
@visibleForTesting
String? takeAndroidLanguageForRun(AppSettings settings, SharedPreferences prefs,
    {bool? android, List<Locale>? locales}) {
  if (!(android ?? Platform.isAndroid)) return null;
  try {
    final agreed = prefs.getString(appLanguageAndroidPrefsKey);
    final engine = locales ?? _engineLocales();
    settings.takeLanguageForRun(backgroundAppLanguage(settings.appLanguage,
        agreed: agreed, first: engine.isEmpty ? null : engine.first));
    return agreed;
  } catch (_) {
    return null;
  }
}

/// This engine's locales, as the engine was handed them when it started.
List<Locale> _engineLocales() {
  try {
    return WidgetsBinding.instance.platformDispatcher.locales;
  } catch (_) {
    // No binding (an early isolate).
    return PlatformDispatcher.instance.locales;
  }
}

/// The run's re-arm of the summary card, on both platforms, with the
/// settings as they are now ([summarySettingsNow]; on Android in the run's
/// language while [languageAgreedAtStart], the agreement read when the run
/// began, still holds); on Android the week ahead and a card still pending
/// past its slot (os_summary.dart). Never throws: the scan's work is saved
/// either way, and the next open re-arms.
@visibleForTesting
Future<void> rearmSummaryAfterRun({
  required SharedPreferences prefs,
  required AppSettings settings,
  required ReportNotifier notifier,
  required Future<MealsDao> Function() openDao,
  required bool ios,
  DateTime Function() now = DateTime.now,
  String? languageAgreedAtStart,
}) async {
  try {
    await armOsDailySummary(
        dao: await openDao(),
        settings: await summarySettingsNow(prefs, settings,
            agreedAtStart: languageAgreedAtStart),
        notifier: notifier,
        now: now,
        android: !ios,
        prefs: () async => prefs);
  } catch (_) {}
}

/// SPIKE BUILD (2026-11-29): the mealtime reminders' re-arm after a
/// background run, as the summary's (mealtime_reminders.dart), in the
/// run's language: two days of cards stay armed while iOS runs the scan,
/// even on days the app is not opened. The button's category is not
/// registered again here (iOS review, 2026-11-29): the launch registers it
/// in the app's language (AppDelegate.swift), and only the open app can
/// change that language, which registers it again. iPhone only; never
/// throws.
Future<void> rearmMealtimeRemindersAfterRun(
    SharedPreferences prefs, String language) async {
  try {
    await MealtimeReminders(
      prefs: () async => prefs,
      body: () => localizationsFor(language).reminderBody,
      language: () => language,
      ensureCategory: (_) async {},
    ).arm();
  } catch (_) {}
}

/// The whole iOS background run, from its start ([backgroundRunStart]),
/// ends within this (2026-10-19); Android's is [androidRunDeadline]. iOS expires a BGAppRefresh grant about
/// 30 s after launching it; a run still going then is killed, the task
/// never completes (workmanager calls setTaskCompleted only on Dart's
/// reply), its photo stays reserved, and iOS ranks the app lower for the
/// next launch. The offer budget ([iosBackgroundBudget]) stops new photos
/// at 15 s, but nothing bounded the photo already in flight (a slow
/// upload, a stalled decode) or the steps around the scan.
///
/// 22 s, not 25: what the start misses is unmeasured — the process launch
/// before the BGTask handler and the engine's creation always, and the
/// engine boot too when no native stamp came — and the teardown and
/// completion come after. A photo offered at the end of the offer budget
/// would have 7 s, so after the first, drainBackfill starts one only if
/// it can finish by this at the run's pace. One the deadline cuts off
/// anyway is released (finishWithinGrant) and offered again by a later
/// run — behind any older photo still waiting, not necessarily first.
const Duration iosRunDeadline = Duration(seconds: 22);

/// The whole Android background run, from its start, ends within this
/// (review 171, Play push). WorkManager stops a ListenableWorker after 10
/// minutes, and workmanager_android's onStopped then destroys the engine
/// without a word to Dart (BackgroundWorker.kt): a photo in flight kept
/// its 'processing' row, and the entry never said why. Ended here instead
/// ([finishWithinGrant]), the photo is released and the entry says
/// 'budget'. One minute short of the stop, two after the offer budget
/// ([androidBackgroundBudget]). Android 16's job quotas can stop a run
/// sooner still; the next run labels that one
/// ([BackgroundStop.stoppedBySystem]).
///
/// Counted from the run's entry into Dart: Android writes no native launch
/// stamp, so the engine's boot before it is not counted; the minute short
/// of the stop covers it, and the deadline's own wrap-up
/// ([androidDeadlineWrapUp]).
const Duration androidRunDeadline = Duration(minutes: 9);

/// [run] or, once [left] has passed, an end to the run anyway: the
/// diagnostics entry says 'budget' and the result is success, so
/// workmanager completes the BGTask (its executeTask reply is what calls
/// setTaskCompleted; workmanager_apple 0.9.1+2 BackgroundWorker.swift)
/// instead of iOS killing the process at expiry.
///
/// The reply destroys the engine (cleanupFlutterResources →
/// destroyContext), so the abandoned run never gets to finish anything —
/// a photo in flight would keep its 'processing' row, and that row would
/// refuse every later run and the open app for appProcessingStaleAge
/// (simulator, 2026-10-19). So before replying, [abandon] releases that
/// reservation and stops the pipeline from writing anything more
/// ([PhotoPipeline.abandon]), waiting at most [abandonLimit]. The offer
/// budget has passed by then, so the run starts no new photo either. Its
/// diagnostics entry is frozen once finished.
@visibleForTesting
Future<bool> finishWithinGrant(Future<bool> run,
    {required Duration left,
    required BackgroundRunRecorder recorder,
    Future<void> Function()? abandon,
    Duration abandonLimit = const Duration(milliseconds: 1500)}) {
  final done = Completer<bool>();
  final timer = Timer(left.isNegative ? Duration.zero : left, () {
    if (done.isCompleted) return;
    // Out of time from here, whoever closes the entry, while the photo
    // the wrap-up below cuts off is still left: the run itself may close
    // it during that wrap-up (BackgroundRunRecorder.deadlineReached).
    recorder.deadlineReached();
    done.complete(() async {
      if (abandon != null) {
        try {
          await abandon().timeout(abandonLimit);
        } catch (_) {
          // Out of time for it: the reply matters more.
        }
      }
      await recorder.finish(BackgroundStop.budget);
      return true;
    }());
  });
  run.then((ok) {
    timer.cancel();
    if (!done.isCompleted) done.complete(ok);
  }, onError: (Object e, StackTrace st) {
    timer.cancel();
    if (!done.isCompleted) done.completeError(e, st);
  });
  return done.future;
}

/// WorkManager background entrypoint. Must stay top-level with the
/// vm:entry-point pragma or AOT tree-shaking removes it and every
/// background run dies before Dart (background.dart library docs).
@pragma('vm:entry-point')
void appBackgroundDispatcher() {
  Workmanager().executeTask((task, input) {
    // The registered inputData lookback is ignored on purpose: the runner
    // loads live settings, so slider edits apply without re-registration.
    headlessBackfill = (_) => runHeadlessBackfill();
    return handleBackgroundTask(task, input);
  });
}

/// Reconcile the periodic job with the current settings — call at startup
/// and whenever watcherEnabled/lookbackDays change. Android WorkManager
/// or iOS BGAppRefresh inside (enableBackgroundScan picks).
///
/// Android registers it only while Watch Camera Roll is on and cancels it
/// otherwise; iOS keeps it always ([backgroundJobWanted]). It used to stay
/// registered on Android with the watcher off, because the job carried the
/// daily summary too — cancelling it silently killed the notification
/// (2026-08-16). The summary is an OS alarm now (os_summary.dart), so it
/// no longer needs the job.
///
/// iOS: the plugin only logs a submit iOS refuses, so what iOS made of
/// this one is asked and recorded right after it
/// ([keepBackgroundScanScheduled]); Android asks nothing more.
Future<void> syncBackgroundScan(AppSettings settings) async {
  await enableBackgroundScan(
      backgroundJobWanted(watcherEnabled: settings.watcherEnabled),
      lookbackDays: settings.lookbackDays,
      frequency: backgroundScanFrequency,
      dispatcher: appBackgroundDispatcher);
  await keepBackgroundScanScheduled(settings);
}

/// iOS: the request for the next background scan, made again when iOS
/// holds none, and what iOS said recorded for Settings and the diagnostics
/// page (background_schedule.dart, 2026-11-28). Wanted under the same
/// condition as the launch's own submit ([backgroundJobWanted]: on iOS,
/// always). Called behind that submit ([syncBackgroundScan]) and by the
/// shell each time the app comes to the foreground and each time it leaves
/// (app.dart) — a return to the app used to ask for nothing, so a request
/// lost once stayed lost until the next cold start.
///
/// A request iOS already holds is never replaced. Android: nothing at all
/// — no channel call, no scheduler call, nothing written; WorkManager
/// keeps its own chain. Never throws.
Future<BackgroundSchedule?> keepBackgroundScanScheduled(AppSettings settings) =>
    keepBackgroundRequest(
        wanted: backgroundJobWanted(watcherEnabled: settings.watcherEnabled));

/// Settings' "the background scan is stuck" probe (2026-10-19): the
/// stored runs and the watermark, both read FRESH (the background engine
/// writes the runs; either engine moves the watermark), so a catch-up the
/// app just finished clears the hint (backgroundScanLooksStuck). An
/// unreadable store is not stuck.
Future<bool> backgroundScanStuckNow(
    {DateTime Function() clock = DateTime.now,
    Future<SharedPreferences> Function()? loadPrefs}) async {
  try {
    final prefs = await (loadPrefs ?? SharedPreferences.getInstance)();
    await prefs.reload();
    return backgroundScanLooksStuck(
        decodeBackgroundRuns(prefs.getString(backgroundRunsPrefsKey)),
        now: clock(),
        watermark:
            readStoredInstant(prefs.getString(backgroundWatermarkPrefsKey)));
  } catch (_) {
    return false;
  }
}

/// The last background launch, read FRESH: the run wrote it from another
/// isolate, and this isolate's SharedPreferences cache would not know.
Future<DateTime?> lastBackgroundRun() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return readStoredInstant(prefs.getString(backgroundLastRunPrefsKey));
}

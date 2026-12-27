/// DI seam — the ONLY file that imports the concrete factory modules.
///
/// Workflow guard: if a factory import or signature drifts at integration
/// time, the integrator fixes THIS file alone.
library;

import 'dart:async' show Completer, unawaited;
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart'
    show Listenable, compute, debugPrint, visibleForTesting;

import 'package:path_provider/path_provider.dart' show getTemporaryDirectory;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_channel.dart' show photoLibraryInBuild;
import '../core/contracts.dart';
import '../core/mainland_edition.dart' show asksAppStoreCountry;
import '../core/near_copy.dart' show NearCopyStore;
import '../core/outcome_kind.dart' show AnalysisErrorKind;
import '../core/photo_marks.dart' show PhotoMarkStore;
import '../data/meals_dao_impl.dart';
import '../l10n/app_localizations.dart' show AppLocalizations;
import '../services/analysis_keep_alive.dart';
import '../services/analyzer/platform_decode.dart' show isEngineBackgrounded;
import '../services/analyzer/provider_analyzers.dart'
    show MultiProviderAnalyzer, ServerAnalyzer;
import '../services/app_shortcuts.dart' show AppShortcuts;
import '../services/assist/assist_local_state.dart';
import '../services/assist/assist_places_store.dart';
import '../services/assist/meal_assist.dart';
import '../services/backup/backup_coordinator.dart';
import '../services/backup/cloud_backup_channel.dart';
import '../services/backup/file_pick_channel.dart' show takeLatePick;
import '../services/backup/save_file_channel.dart' show takeLateSaveResult;
import '../services/describe_draft.dart';
import '../services/nl/executor.dart';
import '../services/garmin_client.dart';
import '../services/local_store.dart' show LocalNoBackupStore;
import '../services/meal_checks_done.dart' show MealChecksDone;
import '../services/photo/app_open.dart' show watchAppOpen;
import '../services/photo/background.dart' show backgroundRunIsIOS;
import '../services/photo/background_restriction.dart'
    show androidBackgroundAllowed;
import '../services/photo/background_schedule.dart'
    show lastBackgroundSchedule;
import '../services/photo/background_time.dart';
import '../services/photo/catch_up_reach.dart'
    show askBeforeSending, startCatchUpsAt;
import '../services/photo/deferred_assets.dart'
    show clearDeferredAsset, holdGlassesPreview;
import '../services/photo/coverage.dart';
import '../services/photo/filename_dates.dart' show deriveCapturedAt;
import '../services/photo/food_prefilter.dart' show foodScoreViaImageIO;
import '../services/photo/glasses.dart' show captureMetaFor;
import '../services/photo/glasses_check.dart' show recordGlassesCheckLocally;
import '../services/photo/photo_changes.dart' show platformPhotoChangeSource;
import '../services/photo/photo_hash.dart' show originalBytesMd5;
import '../services/photo/origin_cache.dart'
    show pruneAndroidOriginCacheAtLaunch, pruneOriginCacheAtLaunch;
import '../services/photo/photo_hash_memory.dart' show PhotoHashMemory;
import '../services/photo/photo_library.dart';
import '../services/photo/photo_location.dart';
import '../services/photo/scan_status.dart' show PhotoScanStatus, ScanVerdict;
import '../services/photo/scan_wait.dart' show LookAgainTimer;
import '../services/photo/share_intake.dart';
import '../services/places/places.dart' show MapKitPlaces;
import '../services/photo/watcher.dart';
import '../services/report/notification_permission.dart';
import '../services/report/notifications.dart';
import '../services/report/daily_summary.dart';
import '../services/usual/usual_foods.dart';
import 'coach_strings.dart';
import '../services/settings/app_language_sync.dart';
import '../services/settings/app_settings.dart';
import '../services/store/storefront.dart'
    show askMainlandStore, settleMainlandStore;
import 'ai_consent.dart' show SharedPhotoConsentGate, ensureAiConsent;
import 'background_glue.dart';
import 'described_meals.dart';
import 'mainland_notice.dart' show mainlandNotice;
import 'migrations.dart';
import 'outcome_text.dart'
    show assistAppliedSnackbar, assistUndoAction, outcomeSnackbar;
import 'os_summary.dart';
import 'meal_in_use.dart';
import 'meal_reveal.dart';
import 'meal_thumbs.dart';
import 'phone_region.dart';
import 'photo_pipeline.dart';
import 'picked_photo_queue.dart';
import 'picked_tally.dart' show pickedLineSaid;
import 'play_channel.dart';
import 'refresh_signal.dart';
import 'restaurant_assist_controls.dart';
import 'scan_saves.dart';
import 'services.dart';
import 'similar_photos.dart';

/// Singleton wiring of the workflow-fixed factories, in the spec'd startup
/// order: settings → dao → reclaimStaleProcessing (spec §2.3 launch sweep)
/// → services.
class AppServices {
  final UiServices ui;
  final PhotoPipeline pipeline;
  final AppSettings settings;

  /// The app engine's one registry of meals a screen is working on (design
  /// R6a): the screens hold, the restaurant assist (R6b) reads.
  final MealInUseRegistry mealInUse;

  /// The restaurant assist (design R6b): app engine only — background_glue
  /// never builds one.
  final MealAssist mealAssist;

  AppServices._(this.ui, this.pipeline, this.settings, this.mealInUse,
      this.mealAssist, this._startWatching);

  static AppServices? _instance;
  static AppServices get instance => _instance!;

  /// Tests: the next [init] builds the services again, as a new process
  /// would.
  @visibleForTesting
  static void debugForget() => _instance = null;

  final Future<void> Function() _startWatching;
  late final Future<void> _watching = _startWatching();

  /// Starts what looks for photos, in this order: the live watcher and the
  /// launch's catch-up, the restaurant assist's look, and the job that
  /// scans while the app is closed. Last, what is remembered of photos past
  /// their 31 days goes (PhotoHashMemory.pruneWhileOpen).
  ///
  /// main.dart calls it right behind runApp and does not wait: Photos may
  /// ask its permission question first, and the phone's scheduler may be
  /// slow, and the app is on screen meanwhile. A step that fails ends
  /// alone, logged by its type, and the next one still runs; the future
  /// never fails. Once per app start: a later call gets the same future.
  Future<void> startWatching() => _watching;

  static Future<AppServices> init(
      {void Function(String)? notify,
      void Function(String message, String action, void Function() onAction)?
          notifyAction,
      void Function(String message, String action, void Function() onAction,
              bool Function() available, Listenable changes,
              {bool Function()? holds})?
          notifyView}) async {
    if (_instance != null) return _instance!;

    // Android: first of all, as the scan that is overdue may start with
    // the app (app_open.dart).
    if (Platform.isAndroid) watchAppOpen();
    final settings = await AppSettings.load();
    // Android: an install from before in-context asking counts as asked —
    // read before anything this launch writes (notification_permission).
    await settleNotificationAskAtLaunch();
    // Opened and swept. If that fails, main.dart may run all of the above
    // again; a step that must run once goes below.
    final MealsDao dao = await openFoodLog();
    // The Google Play build (core/app_channel.dart) has no Watch Camera
    // Roll: one a GitHub install left on is turned off here, before
    // anything below reads it, and the shell owes the user one notice
    // (play_channel.dart). The job sync at the end cancels its job.
    final prefs = await SharedPreferences.getInstance();
    try {
      await retireWatchCameraRoll(settings, prefs);
    } catch (_) {
      // A repair must never block startup; the next launch tries again,
      // and nothing below starts the watcher in that build anyway.
    }
    // Android 13 and later: the per-app language in Android's settings and
    // the app's Language row are one (app_language_sync.dart). Agreed
    // before anything below reads the language and before the first frame,
    // so the app opens in the one picked in either place. It writes
    // preferences, so it comes after the notification ask's settling.
    if (Platform.isAndroid) await AppLanguageSync.startForApp(settings);
    // A new install starts in pounds and inches on an American phone. It
    // asks for the app's language and the phone's region, which the step
    // above settles on Android, and it writes a preference too.
    await settings.startUnits(phoneRegionNow(), DateTime.now().timeZoneOffset);
    // The App Store's country decides which AI services the app offers
    // (core/mainland_edition.dart): asked before the first screen, which
    // shows them, and before anything below reads the one in use. Not above
    // openFoodLog: it writes a preference too, and a Retry's load would then
    // take a new install for an earlier one.
    await settleMainlandStore(settings, phoneRegion: phoneRegionNow);
    if (Platform.isAndroid) {
      // Android 10: the same copies of originals as on the iPhone below.
      unawaited(pruneAndroidOriginCacheAtLaunch(settings.lookbackDays));
    }
    if (Platform.isIOS) {
      // This engine's GPU goes off whenever the app is in the background:
      // no dart:ui decode may start there (platform_decode.dart).
      isEngineBackgrounded = appEngineBackgrounded;
      // photo_manager keeps a full-size copy of every original it reads;
      // drop the ones no automatic scan can reach (origin_cache.dart).
      unawaited(pruneOriginCacheAtLaunch(settings.lookbackDays));
      try {
        // iPhone photos are HEIC; earlier builds showed them to the model
        // unreadable. Forget those verdicts once (migrations.dart).
        await reofferUnreadPhotosOnce(
            dao, await SharedPreferences.getInstance());
      } catch (_) {
        // A repair must never block startup.
      }
    }
    // Before the catch-up below: a photo the app was checking when it was
    // closed is checked again now.
    await releaseInterruptedPhotos(dao);
    // The app's daily restaurant-lookup ledger (design R6b: 20 a day, in
    // shared_preferences): every lookup client counts against it.
    final assistBudget =
        AssistDailyBudget(await SharedPreferences.getInstance());
    final analyzer =
        MultiProviderAnalyzer(settings, lookupBudget: assistBudget);
    // A dedicated ServerAnalyzer instance for the OAuth re-connect calls:
    // they exist regardless of the currently selected provider (the user
    // may re-connect Claude while temporarily on Gemini).
    final serverAnalyzer = ServerAnalyzer(settings);
    final appLinks = AppLinks();
    // Android: an analysis the user started keeps the app running until it
    // settles, should they leave the app meanwhile (owner decision 9,
    // analysis_keep_alive.dart): the pipeline's deliberate photos, the
    // leftover estimate (UiServices) and, here, typed meals and Fix meals
    // requests. iOS asks for background time per photo instead.
    final keepAlive = Platform.isAndroid ? AnalysisKeepAlive() : null;
    final textExecutor = createExecutor(dao, analyzer, settings);
    final executor = keepAlive == null
        ? textExecutor
        : KeptAliveExecutor(textExecutor, keepAlive);
    // iCloud Backup (iPhone; built below, after the screens' services).
    late final BackupCoordinator? cloudBackup;
    // The photo module reads lookbackDays through the live settings object,
    // so slider edits apply to the next scan without rewiring (spec §6.4).
    // Late imports skip photos a meal already names, without a read (G1b).
    // While iCloud Backup holds the automatic intake the live watcher reads
    // no photo: the pipeline would let each one go untouched (intakeHeld
    // below), and the scan would read it again at every library change.
    // Today's "Checking photos" row (scan_status.dart) hears each scan from
    // the intake and each photo's turn from the pipeline below. Which
    // photos look unchecked is judged against the background watermark as
    // this engine last read or wrote it (cachedBackgroundWatermark). A
    // photo it let go waiting is looked up in the ledger again (below).
    final scanStatus = PhotoScanStatus(
        ledgerStatus: (hash) async => (await dao.photoStatus(hash))?.status,
        resting: () => settings.autoScanRestKind,
        held: () => settings.autoScanHeldKind,
        watching: () => settings.watcherEnabled,
        settledIds: dao is NearCopyStore
            ? (dao as NearCopyStore).settledAssetIds
            : null);
    // A pause armed or lifted changes why they wait, and whether Retry can
    // do anything.
    settings.addListener(scanStatus.refresh);
    // A photo that was read before and has its verdict in the ledger is not
    // read again only to find that out: not by the scans, not by Photo
    // Coverage below.
    final photoHashes = PhotoHashMemory(store: LocalNoBackupStore.platform());
    final photoIntake = createPhotoIntake(settings,
        loggedAssetIds: dao.loggedAssetIds,
        liveHeld: () => cloudBackup?.holdsPhotosNow ?? false,
        photoHashes: photoHashes,
        ledgerStatus: scanStatus.ledgerStatus,
        scanStatus: scanStatus,
        checkedThrough: () => cachedBackgroundWatermark(prefs));
    final shareIntake = createShareIntake(settings);
    // "Show me that meal" (meal_reveal.dart): a tap on a Logged meals card
    // goes to its meal on both phones (iPhone since its app delegate hands
    // the plugin the taps, AppDelegate.swift), and one on the daily
    // summary's card to the day it describes; on Android the View on a
    // shared photo's snackbar goes to its meal too (iPhone keeps the plain
    // line). The shell goes there, only over itself.
    final mealReveals = MealReveals();
    final cardTaps = MealCardTaps(mealReveals);

    // Notification surface (spec §5.5/§6): init() also performs the runtime
    // permission request (Android 13+ / iOS) — without it every meal card
    // and daily report is silently dropped. MUST be fire-and-forget: init()
    // resolves only when the user answers the permission dialog, and
    // awaiting that here blocks the first frame indefinitely (found by the
    // iOS E2E hanging 15 minutes at launch).
    // On both phones the summary is an OS card armed below; the Timer and
    // dailyBody are the fallback for a host with no OS scheduler. dailyBody
    // gets the ARMED SLOT's date: a Timer delivered late must still report
    // the day it was scheduled for, not the fresh morning's totals.
    late final ReportNotifier notifier;
    // In the mainland edition it does wait, for its first dialog: iOS asks
    // for the permission after what the app is and sends was said. Done
    // once the shell has closed that dialog, or the edition went off.
    final firstDialogOver = Completer<void>();
    late final OwedNotice firstDialog;
    void lookAtFirstDialog() {
      if (firstDialogOver.isCompleted || firstDialog.pending()) return;
      firstDialogOver.complete();
    }

    firstDialog = mainlandNotice(prefs,
        setUpKept: () => settings.putAsideIsSetUp,
        onClosed: lookAtFirstDialog);
    settings.addListener(lookAtFirstDialog);
    // The coach summary (user request 2026-08-06) replaces the long
    // Telegram-parity report as the notification body: a lock screen wants
    // one sentence and two numbers, not a full meal table. The Timer
    // fallback posts it behind the per-date watermark, read FRESH at fire
    // time (another isolate may have written it). Its empty-day line
    // follows Watch Camera Roll, as the OS card's does (os_summary.dart).
    Future<void> postSummary() async =>
        maybePostDailySummary(DailySummaryDeps(
          dao: dao,
          reportTime: settings.reportTime,
          calorieGoal: settings.calorieGoal,
          postedDate: await settings.freshSummaryPostedDate(),
          markPosted: settings.markSummaryPosted,
          present: notifier.showDailySummary,
          strings: coachStringsFor(settings.appLanguage,
              watcherEnabled: settings.watcherEnabled),
          now: DateTime.now,
        ));
    notifier = ReportNotifier(
      initAfter: firstDialog.pending() ? firstDialogOver.future : null,
      // Read per post: the channel name Android shows in its Settings
      // follows a language switch without a restart.
      channelStrings: () => notificationChannelFor(settings.appLanguage),
      mealChannelStrings: () =>
          mealNotificationChannelFor(settings.appLanguage),
      mealGroupStrings: () => mealGroupSummaryFor(settings.appLanguage),
      // The Play build posts no meal cards: no channel for them.
      mealCards: photoLibraryInBuild,
      // A tap on a Logged meals card while the app runs goes to its meal
      // (the background run names it in the card's payload), one on the
      // daily summary's card to the day it describes, and on Android one
      // on the cards' group summary to the day of their newest meal
      // (PR80-B2).
      onTap: cardTaps.onTap,
      dailyBody: (slotDate) async {
        await postSummary();
        // NULL, not '': postSummary has ALREADY presented the coach summary
        // through showDailySummary, which uses the same notification id.
        // Returning a string makes the notifier present again over the top
        // — and '' produced the English "📊 Daily Calorie Report" with a
        // blank body that the user actually saw on 2026-08-16. Null means
        // "handled".
        return null;
      },
    );
    // The OS delivers the summary on both phones: a one-shot card for the
    // next slot carrying the summary as it stands NOW, re-armed on launch,
    // on every lifecycle transition and meal saved (app.dart), on slot
    // edits (below) and after each background run (os_summary.dart).
    // iOS suspends the process seconds after backgrounding, so a Timer
    // never fired there (found 2026-09-28). Android (Play push,
    // 2026-11-13) posted from a Timer or the 30-minute, network-constrained
    // photo job: late, and never offline or in the Rare and Restricted
    // buckets. Its card is an inexact alarm, within about an hour of the
    // slot on Android 12+ (later in Doze or battery saver), offline too;
    // the user's battery 'Restricted' setting blocks it. Each arm also
    // holds the nights after; on Android it names the day in the title,
    // and posts a card still pending past its slot (os_summary.dart).
    final osSchedulesSummary = Platform.isIOS || Platform.isAndroid;
    Future<void> armOsSummary() => armOsDailySummary(
        dao: dao,
        settings: settings,
        notifier: notifier,
        android: Platform.isAndroid);
    // Settings' 下次总结 probe waits on this: a probe answered before the
    // arm read null and painted a red 'Not scheduled' over a summary armed
    // seconds later. Completed right after the arm (not after
    // the catch-up) and in `finally`, so a denial or a junk hh:mm resolves
    // the probe instead of leaving it pending.
    final summaryArmed = Completer<void>();
    // The same for what Settings says of the next background scan. The
    // screen is built with the first frame, before this start has asked
    // iOS ([startWatching] below), and the stored answer is the last
    // visit's until then.
    final scanAsked = Completer<void>();
    // A tap on a Logged meals card that started the app goes to its meal
    // too, one on the daily summary's card to its day, and on Android one
    // on the cards' group summary to the day of their newest meal (the
    // shell takes the request once it is up).
    unawaited(() async {
      try {
        await notifier.init();
        await cardTaps.launch(notifier.launchPayload);
      } catch (_) {
        // The app opens as it did before: on its first tab.
      }
    }());
    unawaited(() async {
      try {
        await notifier.init();
        if (!settings.summaryEnabled) {
          // Switched off in Settings: nothing armed, no launch catch-up.
          // The OS card is withdrawn here too, in case the process died
          // between the toggle's prefs write and its own cancel.
          await notifier.cancelPendingDaily();
        } else if (osSchedulesSummary) {
          await armOsSummary();
          if (!summaryArmed.isCompleted) summaryArmed.complete();
        } else {
          await notifier.scheduleDaily(settings.reportTime);
          if (!summaryArmed.isCompleted) summaryArmed.complete();
          // Catch-up at launch: if the slot passed while the app was dead
          // and no background run has happened yet, say it now.
          await postSummary();
        }
      } catch (_) {
        // Permission denial / corrupt hh:mm must never break startup.
      } finally {
        if (!summaryArmed.isCompleted) summaryArmed.complete();
      }
    }());

    // A meal a background run saves while the app is open reaches no
    // listener here: that run is another engine, with its own signal. It
    // leaves a note instead, which this engine looks for after each photo
    // of its own scan (below) and from the shell (refresh_signal.dart).
    // Primed now, before any screen reads the meals.
    final otherEngineMeals =
        OtherEngineMeals(store: LocalNoBackupStore.platform());
    await otherEngineMeals.prime();

    // Photo pipeline glue (spec §2.3/§3/§6): intake streams → md5 → reserve
    // → analyze → save/skip/fail, notification-style snackbar on save.
    // Worded HERE, in the app language read live at each call, so a
    // language switch applies to the next snackbar; main.dart stays a
    // plain String sink.
    // Android: a shared photo's save or leftover deduction offers View
    // (outcomeAnnouncer). iPhone keeps the plain line.
    final void Function(PhotoOutcome)? announce = notify == null
        ? null
        : outcomeAnnouncer(
            l10n: () => localizationsFor(settings.appLanguage),
            notify: notify,
            reveals: Platform.isAndroid ? mealReveals : null,
            notifyView: notifyView);
    // The meals of the automatic scan: one line for all of them, once it is
    // over (scan_saves.dart).
    final scanSaves = notify == null
        ? null
        : ScanSaves(
            status: scanStatus,
            l10n: () => localizationsFor(settings.appLanguage),
            say: notify);
    // A photo picked in the app whose screen was closed before its verdict:
    // the same lines, with View on both phones. The user asked for that
    // meal, and nothing else shows it.
    final void Function(PhotoOutcome)? announcePicked = notify == null
        ? null
        : outcomeAnnouncer(
            l10n: () => localizationsFor(settings.appLanguage),
            notify: notify,
            reveals: mealReveals,
            revealFor: revealForMeal,
            notifyView: notifyView);
    final photoLibrary = PhotoManagerLibrary();
    final pipeline = PhotoPipeline(
        dao: dao,
        analyzer: analyzer,
        notify: announce,
        notifyScanned: scanSaves?.add,
        // Open screens re-query instead of showing pre-save data (the
        // signal also asks for the notification permission, below).
        onMealSaved: signalMealsChanged,
        // The shell arms the summary at every meal saved, but nothing waits
        // for that: the phone stops the app once the photo's own time is
        // over.
        afterSave: Platform.isIOS ? armOsSummary : null,
        // A rejected key / blocked region parks the automatic scan. A
        // notice of it given on screen is the only one: the background
        // run's card is for a pause said nowhere the user could see.
        latch: autoScanLatchFor(settings, onScreen: appEngineInForeground),
        // B14's previous-night candidates, under the consent that says so.
        previousDayContext: () => settings.previousDayLeftoverContext,
        // The AI consent, read again at each send: a photo still queued
        // when Stop Sharing is confirmed, or across a provider switch, is
        // let go instead of uploaded.
        sendGate: aiSendGateFor(settings),
        // iOS suspends the app seconds after the user leaves it: each photo
        // asks for the time to finish its upload and save first, and no
        // automatic photo starts once the app is in the background.
        backgroundTime: Platform.isIOS ? const BackgroundTime() : null,
        // Android freezes an app the user left for another one about 10 s
        // later: each deliberate photo (shared, picked, Photo Coverage)
        // keeps the process running from its queueing to the end of its
        // turn (owner decision 9).
        keepAlive: keepAlive,
        backgrounded: Platform.isIOS ? appEngineBackgrounded : null,
        // iCloud Backup: while a restore offer, a restore or the look for
        // one holds the intake, an automatic photo is let go untouched; a
        // photo logged then would win over the backup's own, maybe
        // corrected, meal for it. The catch-up below offers it again once
        // the hold ends.
        intakeHeld: () => cloudBackup?.holdsPhotosNow ?? false,
        // Today's "Checking photos" row hears each automatic photo's turn.
        scanReports: scanStatusReports(scanStatus),
        // A photo the background run kept deferring is forgotten once it
        // has a verdict here. 'Already logged' was settled by an earlier
        // run, which forgot it then.
        onOutcome: (photo, o) {
          if (!o.retryable && o.kind != PhotoOutcomeKind.alreadyTracked) {
            unawaited(clearDeferredAsset(photo.assetId));
          }
          // The background run may have saved a meal while this photo was
          // being analyzed here (at most one look every two seconds).
          unawaited(otherEngineMeals.check());
        },
        // A glasses preview copy waits once for its full-size one (G2b).
        previewHold: holdGlassesPreview,
        // Design G3: the 'Meta glasses photos' switch, read live, and on iOS
        // the on-device food check before any glasses photo is uploaded.
        includeGlasses: () => settings.watchGlasses,
        foodCheck: Platform.isIOS ? foodScoreViaImageIO : null,
        // A photo that looks like one taken minutes before or after it is
        // not sent while that one has a verdict or waits for one, in this
        // engine or the background run (core/near_copy.dart). Not in the
        // Play build, which reads no photo library.
        nearCopies: nearCopyGuardFor(settings, dao, photoLibrary),
        glassesCheckLog: recordGlassesCheckLocally);
    // iOS, Android 13+: the first meal saved with the app in front is the
    // moment to ask for the notification permission, once — while the
    // summary or the watcher's cards would use it (notification_permission.dart). On
    // the meals-changed signal, which every save path sends: Describe,
    // manual entry, Log manually and usual foods never reach the pipeline.
    mealsChangedSignal.addListener(() => unawaited(
        askNotificationPermissionAfterMealSaved(
            notifies: () => settings.summaryEnabled || settings.watcherEnabled,
            hasMeal: () async => (await dao.backupCounts()).meals > 0)
        // Allowed just now: the cards armed while they were not.
        .then((granted) async {
      if (granted == true && settings.summaryEnabled && osSchedulesSummary) {
        await armOsSummary();
      }
    }).catchError((Object _) {})));
    // Today's row: a photo the scan let go because the background run held
    // it may have its verdict from that run by now, which this engine
    // hears of as the meals-changed signal (OtherEngineMeals), or from the
    // user, in Leftovers say. Looked up in the ledger, as at each scan's
    // start and at each of the shell's looks (otherEngineLookFor, below),
    // which find a verdict that changed no meal (h1212 race-3).
    mealsChangedSignal
        .addListener(() => unawaited(scanStatus.recheckWaiting()));
    // And its line about the photos no scan sends by itself: the user may
    // have logged some of them, in Photo Coverage say.
    mealsChangedSignal.addListener(
        () => unawaited(recountForToday(photoIntake, scanStatus, prefs)));

    // Held by the editor, a leftover selection and a pending fix-meal
    // request (design R6a); app engine only — background_glue builds none.
    final mealInUse = MealInUseRegistry();

    // The restaurant assist's mode, 'Use photo location' and consent, read
    // fresh from the real settings: MealAssist decides with it, and usual
    // foods leave the meals it takes to it.
    AssistSettingsView assistSettingsView() => AssistSettingsView(
          mode: AssistMode.fromWire(settings.restaurantAssist),
          useLocation: settings.restaurantAssistLocation,
          consentAt: settings.restaurantAssistConsentAt,
          consentRecipient: settings.restaurantAssistConsentRecipient,
        );

    // The restaurant assist (design R6b): saved meals are enriched later,
    // in the foreground only, when the pipeline is idle and no analyzer
    // call is in flight. The mode, 'Use photo location' and the consent
    // are R7a's settings (settings.restaurant_assist…), read fresh on every
    // decision; Off — the default — makes no call.
    final mealAssist = MealAssist(
      dao: dao,
      lookups: analyzer,
      analyzerBusy: analyzer.analyzerBusy,
      pipelineIdle: () => pipeline.isIdle,
      inUse: mealInUse.isInUse,
      budget: assistBudget,
      state: AssistLocalState.platform(),
      settings: assistSettingsView,
      settingsChanges: settings,
      mealsChanged: mealsChangedSignal,
      onMealsChanged: signalMealsChanged,
      inForeground: appEngineInForeground,
      country: phoneRegionNow,
      repliesInChinese: () => settings.repliesInChinese,
      // The location path (design R6c), iOS only: the photo's position
      // from the library's record of the asset, Apple Maps' food places
      // around it (one instance: its rate limit is the engine's), and the
      // places the user taught. Android reads no photo location: brand-only.
      location: Platform.isIOS ? PhotoLocationReader(photoLibrary) : null,
      places: Platform.isIOS ? MapKitPlaces() : null,
      placesStore: AssistPlacesStore.platform(),
      onApplied: notifyAction == null
          ? null
          : (n) {
              final l = localizationsFor(settings.appLanguage);
              notifyAction(
                  assistAppliedSnackbar(l, n),
                  l.assistUndo,
                  assistUndoAction(n,
                      // In the language of the moment it is pressed.
                      onNothingUndone: () => notify?.call(
                          localizationsFor(settings.appLanguage)
                              .usualUndoStale)));
            },
    );

    // Settings' Restaurant nutrition group and the consent sheets (design
    // R7a): who a lookup would reach now, the assist's consent prompt and
    // learned places, and what the owner's server says (Claude Plan only).
    // The photo location is read on iOS only.
    final restaurantAssist = RestaurantAssistControls(
      lookupSupport: analyzer.lookupSupport,
      clearLearnedPlaces: mealAssist.clearLearnedPlaces,
      consentNeeded: mealAssist.consentNeeded,
      serverState: () async =>
          assistServerStateOf(await serverAnalyzer.serverFeatures()),
      locationSupported: Platform.isIOS,
      // Settings says why nothing would be looked up: a time zone or a
      // region outside the US (lookups are for US meals only).
      whereNow: mealAssist.whereNow,
      // The meal card's dot, the editor's source card and lookup, and
      // Diagnostics' 'Restaurant lookups' (design R7b).
      lookupNow: mealAssist.lookupNow,
      act: mealAssist.act,
      canLearnPlace: mealAssist.canLearnPlace,
      unseen: mealAssist.unseen,
      markSeen: mealAssist.markSeen,
      lookupsDiagnostics: () async => RestaurantLookupsDiagnostics(
        today: mealAssist.lookupsToday,
        cap: mealAssist.dailyCap,
        decisions: await mealAssist.decisions(),
      ),
    );

    // Usual foods (Today's "your usual numbers", Log › My usual foods):
    // worked out on the phone from the meals table, nothing sent. The
    // choices (hidden foods, offers turned down) live in one preferences
    // value of short codes. A meal the restaurant lookup takes gets no
    // usual offer: Off decides before the lookup client is asked who a
    // lookup would reach.
    final usualFoods = UsualFoods(
      dao: dao,
      choices: UsualChoices(await SharedPreferences.getInstance()),
      mealsChanged: mealsChangedSignal,
      onMealsChanged: signalMealsChanged,
      lookupTakesIt: (analysis) {
        final view = assistSettingsView();
        if (view.mode == AssistMode.off) return false;
        return usualLookupTakesIt(analysis,
            settings: view, support: analyzer.lookupSupport());
      },
    );

    // PhotoManager, NOT permission_handler: on Android <=12 the latter's
    // Permission.photos resolves to READ_MEDIA_IMAGES (SDK 33+ only) and
    // auto-DENIES with no dialog, dead-ending both photo flows on the
    // cheap end of the friend cohort. PhotoManager.requestPermissionExtend
    // handles every version and reports limited vs full.
    // The Google Play build declares no photo permission and never asks
    // for one (core/app_channel.dart): no, without a call to the plugin.
    Future<bool> requestPhotos() async =>
        photoLibraryInBuild && await photoLibrary.requestPermission();
    final store = _AppSettingsStore(settings, notifier,
        // A slot edit must re-arm the OS card for the new time.
        onReportTimeChanged: osSchedulesSummary ? armOsSummary : null,
        scanStatus: scanStatus,
        recountOlderPhotos: () =>
            recountForToday(photoIntake, scanStatus, prefs));
    // A shared photo waits for the AI consent (App Store 5.1.2(i)) until
    // the app shell can ask; an allowed recipient passes straight through.
    final shareConsent = SharedPhotoConsentGate(store);
    // The photos picked on Recent photos, one after another through the
    // pipeline's FIFO. One line for the app: it goes on when the screen is
    // closed, and its answers are then said as those of any picked photo.
    final picker = _ShareIntakePicker(photoLibrary);
    final pickedPhotos = PickedPhotoQueue(
        loadOriginal: picker.loadOriginal,
        process: (photo) => processPicked(photo,
            process: pipeline.enqueue,
            dao: dao,
            hashPhoto: (bytes) => compute(originalBytesMd5, bytes)),
        settings: store,
        announce: announcePicked,
        announceLine: notify == null
            ? null
            : pickedLineAnnouncer(
                l10n: () => localizationsFor(settings.appLanguage),
                notify: notify,
                reveals: mealReveals,
                notifyView: notifyView),
        sayUnreadable: () => notify?.call(
            localizationsFor(settings.appLanguage).addPhotoUnreadable),
        store: LocalNoBackupStore.platform(),
        keepAlive: keepAlive);
    // Photos that wait on Today for a Retry: the scan may have logged one.
    Future<void> dropLoggedPicks() async {
      if (dao case final PhotoMarkStore marks) {
        await pickedPhotos.dropLogged(marks.photoMarks);
      }
    }

    mealsChangedSignal.addListener(() => unawaited(dropLoggedPicks()));
    // The meals described in words, estimated and logged one after another
    // while the user goes on. One line for the app: what was in it when the
    // phone closed the app goes on at the next start ([startWatching]).
    final describedMeals = DescribedMeals(
        executor: executor,
        dao: dao,
        settings: store,
        store: LocalNoBackupStore.platform(),
        guard: (run) => keepAlive == null
            ? const BackgroundTime().guard<void>('describe', run)
            : keepAlive.guard<void>(run),
        // The shell arms it too, at every meal logged, but nothing waits for
        // that: the phone stops the app once the line's own time is over.
        afterLog: osSchedulesSummary ? armOsSummary : null,
        announce: notify == null
            ? null
            : describedAnnouncer(
                l10n: () => localizationsFor(settings.appLanguage),
                notify: notify,
                reveals: mealReveals,
                notifyView: notifyView));
    // The words typed in Describe while the user is in another app
    // (describe_draft.dart). The look deletes those of an earlier day. No
    // count with a description in line: its meals, one or several, are no
    // newer than the words typed after it.
    final describeDraft = DescribeDraft(LocalNoBackupStore.platform(),
        meals: () async => describedMeals.waiting == 0
            ? await dao.mealsLoggedByUser()
            : null);
    unawaited(describeDraft.read());
    // The Play build reads no photo library (core/app_channel.dart): a meal
    // logged without a thumbnail keeps its placeholder there.
    final thumbs = MealThumbResolver(
        dao: dao, library: photoLibraryInBuild ? photoLibrary : null);
    // The photos an iCloud Backup hold kept back (the launch or resume
    // catch-up asked while it held; the pipeline let the live watcher's
    // go): caught up as soon as the offer is answered or dismissed, or the
    // restore ends, not only at the next return to the app. The same
    // catch-up, under the same conditions as the resume's.
    Future<void> catchUpAfterHold() async {
      try {
        await settings.reloadAnalysisBlock();
      } catch (_) {}
      if (!settings.watcherEnabled ||
          !settings.canAutoAnalyze ||
          !appEngineInForeground()) {
        return;
      }
      // As at the launch: a photo of it that pauses the scan ends it.
      await foregroundCatchUp(photoIntake,
              shouldContinue: () =>
                  settings.canAutoAnalyze &&
                  appEngineInForeground() &&
                  !(cloudBackup?.holdsCatchUpNow ?? false))
          .then((_) {}, onError: (Object _) {});
    }

    // Retry on Today's row (photos a scan let go unchecked): the same
    // catch-up again, under the resume's conditions. Nothing while iCloud
    // Backup holds it; that one is caught up when the hold ends. The user
    // asked: a scan that rests (scan_wait.dart) starts over.
    Future<void> retryPhotoScan() async {
      await settings.endScanWait();
      if (await cloudBackup?.holdsCatchUp() ?? false) return;
      await catchUpAfterHold();
    }

    // The scan rests because the AI service could not answer: when that is
    // over, the open app looks for the waiting photos by itself, as if the
    // user had just come back to it.
    final lookAgain = LookAgainTimer(
        at: () => settings.autoScanLookAt,
        look: () async {
          await settings.startScanVisit();
          if (await cloudBackup?.holdsCatchUp() ?? false) return;
          await catchUpAfterHold();
        });
    settings.addListener(lookAgain.sync);

    // iCloud Backup (iPhone, 1.7.0): the user's own iCloud Drive, ON by
    // default, nothing uploaded before the notice is answered. The shell
    // starts it after the first frame. Android has no automatic file.
    cloudBackup = Platform.isIOS
        ? BackupCoordinator(
            dao: dao,
            transport: const ICloudTransport(),
            prefs: await SharedPreferences.getInstance(),
            tempDir: getTemporaryDirectory,
            backgroundGuard: (name, body) =>
                const BackgroundTime().guard<void>(name, body),
            onDataImported: () {
              thumbs.clear();
              signalMealsChanged();
              signalBodyChanged();
            },
            onCatchUpReleased: () => unawaited(catchUpAfterHold()),
          )
        : null;
    // The Meta glasses albums, which Photo Coverage reads as the watcher
    // does (iOS; null elsewhere).
    final albumChanges = platformPhotoChangeSource();
    final ui = UiServices(
      dao: dao,
      analyzer: analyzer,
      executor: executor,
      photoIntake: photoIntake,
      settings: store,
      settingsChanges: settings,
      refreshDailyNotification: osSchedulesSummary ? armOsSummary : null,
      garminDaily: makeGarminDailyFetch(settings),
      picker: picker,
      requestPhotoPermission: requestPhotos,
      thumbs: thumbs,
      // None in the Play build, which has no Photo Coverage.
      coverage: photoLibraryInBuild
          ? CoverageAuditor(
              library: photoLibrary,
              dao: dao,
              // compute(): the audit hashes up to 2000 originals
              // back-to-back — synchronous md5 on the UI isolate would
              // freeze scrolling for the whole sweep.
              hasher: (bytes) => compute(originalBytesMd5, bytes),
              photoHashes: photoHashes,
              // Design G3: the switch the pipeline reads, live, and the
              // albums: a glasses photo kept out of automatic intake is not
              // "never scanned", and Log all never sends it.
              // A near-copy is counted as the photo it copies is: a logged
              // meal's is that meal's, not "not food" (core/near_copy.dart).
              nearCopyOriginalOf: dao is NearCopyStore
                  ? (dao as NearCopyStore).nearCopyOriginalOf
                  : null,
              includeGlasses: () => settings.watchGlasses,
              metaAlbumIds: albumChanges == null
                  ? null
                  : (since) => metaAlbumAssetIds(albumChanges, since: since))
          : null,
      // The audit's log/retry actions share the pipeline's global FIFO —
      // enqueue() chains onto the tail; process() would race it.
      processPhoto: pipeline.enqueue,
      announceOutcome: announcePicked,
      sharedPhotoConsent: shareConsent,
      // Android: Back at the root keeps the app running while a shared
      // photo is on its way to a meal (SharedPhotosBackGuard).
      sharedPhotosPending:
          Platform.isAndroid ? shareIntake.photosPending : null,
      // Android: the leftover estimate is kept alive too, and Back at the
      // root keeps the app running while any analysis is in flight.
      analysisKeepAlive: keepAlive,
      photoLibrary: photoLibraryInBuild ? photoLibrary : null,
      fullPhotoAccess: photoLibraryInBuild ? fullPhotoLibraryAccess : null,
      startClaudeAuth: serverAnalyzer.startClaudeAuth,
      completeClaudeAuth: connectClaudeThenLook(
          serverAnalyzer.completeClaudeAuth,
          settings: settings,
          look: retryPhotoScan),
      serverLoginState: serverAnalyzer.serverLoginState,
      // One-click setup links (bitewise://setup?...), see setup_link.dart.
      // The plugin answers every initial-link read with the first link it
      // was given: only this engine's first shell gets it (launchLinkOnce,
      // LINK-1; on the iPhone a later engine can get it again, see there).
      setupLinks: appLinks.uriLinkStream,
      initialSetupLink: launchLinkOnce(appLinks.getInitialLink),
      // The app's notifications, and the summary's own channel (Android).
      notificationsEnabled: notifier.summaryNotificationsEnabled,
      nextSummaryAt: () async {
        await summaryArmed.future;
        return notifier.scheduledDailyAt(after: DateTime.now());
      },
      summaryWaitsForMeal: () => notifier.summaryWaitsForMeal,
      summaryArms: notifier.summaryArms,
      lastBackgroundScan: lastBackgroundRun,
      // Read fresh: the background engine writes the runs, and a catch-up
      // here that moved the watermark since clears it.
      backgroundScanStuck: backgroundScanStuckNow,
      // iOS: the request for the next background scan (2026-11-28). The
      // shell asks for it again, when iOS holds none, on every return to
      // the app and every leave, and Settings shows a refusal. Android's
      // WorkManager chain is left exactly as it was: no hook, no probe.
      keepBackgroundScan:
          Platform.isIOS ? () => keepBackgroundScanScheduled(settings) : null,
      askAppStore:
          asksAppStoreCountry ? () => askMainlandStore(settings) : null,
      backgroundSchedule: backgroundRunIsIOS()
          ? () async {
              await scanAsked.future;
              return lastBackgroundSchedule();
            }
          : null,
      // Both phones: a background run can save a meal while the app is
      // open. Only while Watch Camera Roll is on, which is the only time
      // one scans; never in the Play build, which has none. Each look
      // also looks Today's waiting photos up (otherEngineLookFor).
      mealsChangedElsewhere: photoLibraryInBuild
          ? otherEngineLookFor(
              watcherEnabled: () => settings.watcherEnabled,
              meals: otherEngineMeals,
              scanStatus: scanStatus)
          : null,
      // BGTaskScheduler refuses every request (error 1, swallowed by the
      // plugin) while Background App Refresh is off — without this the
      // row would say "not run yet" forever and never say why. Android's
      // counterpart is the user-set 电池 › 受限 setting, which parks the
      // periodic WorkManager job and blocks the summary's alarm too.
      backgroundRefreshEnabled: Platform.isIOS
          ? () async => (await Permission.backgroundRefresh.status).isGranted
          : Platform.isAndroid
              ? androidBackgroundAllowed
              : null,
      openSystemSettings: () async {
        await openAppSettings(); // permission_handler
      },
      mealInUse: mealInUse,
      restaurantAssist: restaurantAssist,
      usualFoods: usualFoods,
      mealChecksDone: MealChecksDone(prefs),
      cloudBackup: cloudBackup,
      // The Play build's one notice after it turned a GitHub install's
      // Watch Camera Roll off (play_channel.dart); none elsewhere.
      watchRetiredNotice: photoLibraryInBuild
          ? null
          : OwedNotice(
              pending: () => watchRetiredNoticeOwed(prefs),
              shown: () => watchRetiredNoticeShown(prefs)),
      mainlandNotice: firstDialog,
      // A Save to Device that outlived its engine (MainActivity).
      lateSaveResult: Platform.isAndroid ? takeLateSaveResult : null,
      latePick: Platform.isAndroid ? takeLatePick : null,
      describeDraft: describeDraft,
      mealReveals: mealReveals,
      // Touch and hold on the app icon; the shell opens what was picked.
      appShortcuts: AppShortcuts()..listen(),
      // Today's "Checking photos" row and its Retry. Not in the Play
      // build, which scans nothing (core/app_channel.dart).
      photoScanStatus: photoLibraryInBuild ? scanStatus : null,
      retryPhotoScan: photoLibraryInBuild ? retryPhotoScan : null,
      // Edit meal's near-copies and Log as a separate meal: through the
      // pipeline's FIFO as a picked photo, after the checks a pick passes.
      // Not in the Play build, which reads no photo library.
      similarPhotos: photoLibraryInBuild && dao is NearCopyStore
          ? SimilarPhotos(
              store: dao as NearCopyStore,
              library: photoLibrary,
              process: pipeline.enqueue,
              canAnalyze: () => store.canAnalyze,
              ensureConsent: (context) => ensureAiConsent(context, store),
              announce: announce)
          : null,
      pickedPhotos: pickedPhotos,
      describedMeals: describedMeals,
    );
    pipeline.bind(photoIntake); // automated watch (deliberate=false)
    // Share sheet (deliberate), each photo held until its AI recipient is
    // allowed. A share's files that give no photo (another type, over
    // 25 MB, unreadable) are said in one line after its photos, through
    // the same announce (share_intake.dart), and never asked about.
    pipeline.bindStream(
        shareConsent.gate(shareIntake.photos(), deliveries: shareIntake));
    mealAssist.start();

    // From here on, what [startWatching] runs once the app is on its way to
    // the screen. The live watcher first, then the catch-up over what it
    // could not see, then the assist's look.
    Future<void> watchPhotos() async {
      var catchingUp = false;
      // Opening the app ends the scan's rest, unless the AI service named a
      // time to come back: that is waited out here.
      await settings.startScanVisit();
      lookAgain.sync();
      if (settings.watcherEnabled) {
        // Today says that they wait, as it did before the app was closed.
        for (final assetId in settings.autoScanRefused) {
          scanStatus.finished(assetId, ScanVerdict.waiting,
              kind: settings.autoScanRestKind);
        }
      }
      // Never in the Play build, whatever the setting (core/app_channel.dart).
      if (settings.watcherEnabled && photoLibraryInBuild) {
        await _contained('the photo watcher', photoIntake.start);
        // Launch catch-up over the FULL lookback window: change-notify only
        // fires while the process lives, and EMUI-class OS freezing kills it
        // minutes after backgrounding — photos taken since are picked up here.
        // Fire-and-forget: startup must not block on Gemini analyses. Key
        // guard: without a key nothing can succeed, so don't read photo bytes
        // (nor while a rejected key / blocked region latched the scan). The
        // switch is read again: Settings is within reach while Photos' own
        // question waits for its answer.
        // It also moves the background watermark over what it covers, so the
        // next background run starts from here (foregroundCatchUp).
        // iCloud Backup: held while a restore offer or a restore is open
        // (a lease left by a crash lapses in 30 minutes). Asked inside the
        // catch-up, never awaited here: the shell starts the look for a
        // backup to offer after the first frame, and the answer waits for
        // that look (a catch-up begun before the offer exists would log the
        // backup's photos afresh, and the restore would keep those over its
        // own, maybe corrected, meals). One running stops before its next
        // photo once an offer or a restore holds it; one held is caught up
        // once the hold ends (catchUpAfterHold), and the pipeline holds the
        // live watcher's photos meanwhile.
        if (settings.watcherEnabled && settings.canAutoAnalyze) {
          catchingUp = true;
          Future<void> launchCatchUp() async {
            if (await cloudBackup?.holdsCatchUp() ?? false) return;
            // A photo of it that pauses the scan (a rejected key, a region
            // or balance refused) ends it: the rest of the window was read
            // in full only for the pause to let each photo go (h4 review).
            await foregroundCatchUp(photoIntake,
                shouldContinue: Platform.isIOS
                    ? () =>
                        settings.canAutoAnalyze &&
                        appEngineInForeground() &&
                        !(cloudBackup?.holdsCatchUpNow ?? false)
                    : () => settings.canAutoAnalyze);
          }

          // The assist looks once the catch-up's photos are in (design R6b).
          unawaited(launchCatchUp()
              .whenComplete(() => unawaited(mealAssist.sweep()))
              .then((_) {},
              onError: (Object e) {
            // Truncation must not vanish silently: >2000 window images means
            // the catch-up cannot promise full coverage.
            if (e is BackfillWindowTruncated) {
              notify?.call(localizationsFor(settings.appLanguage)
                  .backlogTruncatedWarning);
            }
          }));
        }
      }
      if (!catchingUp) unawaited(mealAssist.sweep());
    }

    Future<void> startWatching() async {
      unawaited(describedMeals.resume());
      // Of those that wait again, one may be logged by now.
      unawaited(pickedPhotos.resume().then((_) => dropLoggedPicks()));
      // Photos' question can wait for its answer as long as the user likes,
      // and a launch iOS makes in the background cannot even show it. The
      // job below is how most photos are logged, so it does not wait with
      // it; the watcher and the catch-up still follow the answer.
      await watchPhotos().timeout(photosAnswerLimit, onTimeout: () {});
      // Reconcile the periodic WorkManager backfill (background_glue) with
      // the persisted toggle so it also runs while the app is closed.
      Future<void> syncJob() =>
          _contained('the background scan', () => syncBackgroundScan(settings));
      final watching = settings.watcherEnabled;
      await syncJob();
      // Switched in Settings while the calls above were on their way: they
      // may have landed behind the switch's own, so once more, as it is now.
      if (settings.watcherEnabled != watching) await syncJob();
      scanAsked.complete();
      // What is remembered of photos past their 31 days goes, also when
      // nothing scans any more: Watch Camera Roll is off, or this is the
      // Play build, installed over one that had it.
      photoHashes.pruneWhileOpen();
    }

    return _instance = AppServices._(
        ui, pipeline, settings, mealInUse, mealAssist, startWatching);
  }
}

/// How long the job that scans while the app is closed waits for Photos'
/// answer at the app's start ([AppServices.startWatching]).
@visibleForTesting
const Duration photosAnswerLimit = Duration(seconds: 3);

/// One step of [AppServices.startWatching]: a failure ends this step alone.
/// Logged by its type, never its text, which is the phone's.
Future<void> _contained(String what, Future<void> Function() step) async {
  try {
    await step();
  } catch (e) {
    debugPrint('App start: $what failed (${e.runtimeType})');
  }
}

/// A snackbar sink for photo verdicts: [o] in the app language of the
/// moment ([l10n]). With [reveals], a verdict that [revealFor] names a meal
/// for comes with a View that asks the shell to go to that meal
/// (meal_reveal.dart), offered while the shell could go there at once
/// ([MealReveals.canShowNow], read as the message is shown and again at each
/// [MealReveals.availability] change while it is up: [notifyView]). Every
/// other verdict is the plain line.
///
/// AppServices.init builds two. The photo pipeline's own (`announce`) has
/// [reveals] on Android only, and a View on a shared photo's save or
/// leftover deduction. The add flow's (`announcePicked`), for a picked
/// photo whose screen was closed before the verdict, has one on both phones.
@visibleForTesting
void Function(PhotoOutcome o) outcomeAnnouncer({
  required AppLocalizations Function() l10n,
  required void Function(String message) notify,
  MealReveals? reveals,
  MealReveal? Function(PhotoOutcome o) revealFor = revealForShared,
  void Function(String message, String action, void Function() onAction,
          bool Function() available, Listenable changes)?
      notifyView,
}) =>
    (o) {
      final l = l10n();
      final line = outcomeSnackbar(l, o);
      final reveal = reveals == null ? null : revealFor(o);
      if (reveals != null && notifyView != null && reveal != null) {
        notifyView(line, l.mealViewAction, () => reveals.request(reveal),
            () => reveals.canShowNow, reveals.availability);
        return;
      }
      notify(line);
    };

/// The message for several photos picked together whose screen was closed
/// ([PickedPhotoQueue.announceLine]): one for all of them, with a View to the
/// last meal logged, offered as that of [outcomeAnnouncer].
@visibleForTesting
void Function(PickedPhotoQueue line) pickedLineAnnouncer({
  required AppLocalizations Function() l10n,
  required void Function(String message) notify,
  required MealReveals reveals,
  void Function(String message, String action, void Function() onAction,
          bool Function() available, Listenable changes)?
      notifyView,
}) =>
    (line) {
      final l = l10n();
      final said = pickedLineSaid(l, line);
      final meal = line.lastMeal;
      if (notifyView == null || meal == null) return notify(said);
      notifyView(said, l.mealViewAction, () => reveals.request(meal),
          () => reveals.canShowNow, reveals.availability);
    };

/// Descriptions that fail within this time are said once: as long as the
/// message about the first one is up (main.dart kAppActionSnackDuration).
@visibleForTesting
const Duration describedFailuresTogether = Duration(seconds: 8);

/// What became of a meal described in words ([DescribedMeals.announce]), in
/// the app language of the moment ([l10n]), with a View that goes to the
/// meal, or to the row that says why there is none. The View is offered as
/// that of [outcomeAnnouncer]; one to a row also goes with the row's reason,
/// once the description is sent again or taken out, and a message that has
/// waited behind others until then is not shown at all.
///
/// Descriptions that fail together (no network) are said once, as long as
/// one that was said still waits for the user: one that fails again after
/// Retry is news.
@visibleForTesting
void Function(DescribedMeals line, DescribedMeal entry) describedAnnouncer({
  required AppLocalizations Function() l10n,
  required void Function(String message) notify,
  required MealReveals reveals,
  void Function(String message, String action, void Function() onAction,
          bool Function() available, Listenable changes,
          {bool Function()? holds})?
      notifyView,
  DateTime Function() clock = DateTime.now,
}) {
  // The failures that the last message about one stands for.
  var together = <DescribedMeal>[];
  DateTime? failureSaid;
  return (line, entry) {
    final l = l10n();
    if (entry.state == DescribedState.logged) {
      final said = describedLoggedLine(l, entry);
      if (notifyView == null) return notify(said);
      return notifyView(
          said,
          l.mealViewAction,
          () => reveals.request(MealReveal(entry.meals.first.id)),
          () => reveals.canShowNow,
          reveals.availability);
    }
    bool waits(DescribedMeal one) =>
        one.state == DescribedState.failed && line.entries.contains(one);
    final now = clock(), last = failureSaid;
    if (last != null &&
        now.difference(last).abs() < describedFailuresTogether &&
        !together.contains(entry) &&
        together.any(waits)) {
      together.add(entry);
      return;
    }
    failureSaid = now;
    final said = together = [entry];
    if (notifyView == null) return notify(l.describedNotLogged);
    notifyView(l.describedNotLogged, l.mealViewAction, () {
      final one = said.firstWhere(waits, orElse: () => entry);
      reveals.request(MealReveal.day(one.day));
      line.look(one);
    },
        () => reveals.canShowNow && said.any(waits),
        Listenable.merge([reveals.availability, line]),
        holds: () => said.any(waits));
  };
}

/// The shell's look at what a background run did while the app is open
/// ([UiServices.mealsChangedElsewhere]): at each return to the app and
/// every few seconds while Today is on screen (ui/app.dart). The note of a
/// meal that run saved is looked for only while Watch Camera Roll is on
/// ([watcherEnabled], read at each look), the only time a run scans.
///
/// Today's "Checking photos" row looks its waiting photos up in the ledger
/// each time too ([PhotoScanStatus.recheckWaiting], a few local reads at
/// most, none when nothing waits): the run that held one may have given
/// it a verdict that changed no meal, not food or a failure kept, which
/// leaves no note, and no scan may begin to find it (h1212 race-3).
@visibleForTesting
Future<bool> Function() otherEngineLookFor({
  required bool Function() watcherEnabled,
  required OtherEngineMeals meals,
  required PhotoScanStatus scanStatus,
}) =>
    () {
      unawaited(scanStatus.recheckWaiting());
      return watcherEnabled()
          ? meals.check(force: true)
          : Future<bool>.value(false);
    };

/// Connect Claude's last step ([complete]) for every page that offers it.
/// Once the server has the new sign-in, the photos that wait are looked for
/// at once ([look], Retry's): they were refused for the old one, which had
/// expired, or whose plan could not answer. The page does not wait for it.
@visibleForTesting
Future<String?> Function(String code) connectClaudeThenLook(
        Future<String?> Function(String code) complete,
        {required AppSettings settings,
        required Future<void> Function() look}) =>
    (code) async {
      final error = await complete(code);
      if (error == null) {
        unawaited(settings
            .claudeSignedIn()
            .then((_) => look())
            .then((_) {}, onError: (Object _) {}));
      }
      return error;
    };

/// Test seam for the adapter below: it is the ONLY production code that
/// maps the UI's provider-scoped apiKey/model onto AppSettings' seven
/// slots, and every widget test uses a fake that merely SIMULATES that
/// routing — so a real mis-route would have stayed green (review
/// 2026-07-31). [notifier] is optional here; the daily-report reschedule
/// is exercised by the report suite.
SettingsStore createSettingsStore(AppSettings settings,
        {ReportNotifier? notifier,
        Future<void> Function()? onReportTimeChanged,
        PhotoScanStatus? scanStatus,
        Future<void> Function()? recountOlderPhotos,
        DateTime Function() clock = DateTime.now}) =>
    _AppSettingsStore(settings, notifier ?? ReportNotifier(dailyBody: null),
        onReportTimeChanged: onReportTimeChanged,
        scanStatus: scanStatus,
        recountOlderPhotos: recountOlderPhotos,
        clock: clock);

/// Adapts the persistent AppSettings onto the UI's SettingsStore, keeping
/// the background job and the daily-report schedule in lockstep with edits.
class _AppSettingsStore implements SettingsStore {
  final AppSettings _s;
  final ReportNotifier _notifier;
  final DateTime Function() _clock;
  _AppSettingsStore(this._s, this._notifier,
      {this.onReportTimeChanged,
      this._scanStatus,
      this._recountOlderPhotos,
      this._clock = DateTime.now});

  /// Today's row, which stops speaking of older photos when no catch-up
  /// goes back to them any more. Null (tests): there is none.
  final PhotoScanStatus? _scanStatus;

  /// Counts the older photos that row speaks of anew ([recountForToday]).
  /// Null (tests): nobody does.
  final Future<void> Function()? _recountOlderPhotos;

  /// Re-arm the OS-scheduled summary card when the slot moves, the summary
  /// is switched back on, Watch Camera Roll is switched, or the calorie
  /// goal or the language changes (both phones).
  /// Null = a host with no OS scheduler: the in-process Timer.
  final Future<void> Function()? onReportTimeChanged;

  /// Arm the summary for the current slot on this platform's delivery path.
  Future<void> _rearmSummary() async {
    final rearmOs = onReportTimeChanged;
    if (rearmOs != null) {
      // The OS card is the ONLY delivery. Arming the in-process Timer here
      // too made a suspended iPhone wake the next morning and post a
      // second, stale 昨天 card on top of the OS one (loop find
      // 2026-10-07).
      await rearmOs();
    } else {
      await _notifier.scheduleDaily(_s.reportTime); // no OS scheduler
    }
  }

  @override
  String get apiKey => _s.activeApiKey ?? '';
  @override
  bool get canAnalyze => _s.canAnalyze;
  @override
  bool get canAutoAnalyze => _s.canAutoAnalyze;
  @override
  String? get autoScanBlockedKind => _s.analysisBlockedKind;
  @override
  DateTime? get autoScanBlockedUntil => _s.analysisBlockedUntil;
  @override
  Future<void> reloadAutoScanBlock() async {
    await _s.reloadAnalysisBlock();
    await _s.startScanVisit();
  }

  @override
  AnalysisErrorKind? get autoScanRestKind => _s.autoScanRestKind;
  @override
  DateTime? get autoScanRestUntil => _s.autoScanRestUntil;
  @override
  Future<void> endAutoScanRest() => _s.endScanWait();
  @override
  Future<void> credentialsProven({required bool reachedGeneration}) =>
      _s.credentialsProven(reachedGeneration: reachedGeneration);
  @override
  bool hasAiConsent(String route) => _s.hasAiConsent(route);
  @override
  Future<void> setAiConsent(String route, {required bool granted}) async {
    // A service the user agrees to only now gets no photo from before the
    // look-back window unasked, however long photos had to wait
    // (catch_up_reach.dart).
    if (granted && !_s.hasAiConsent(route)) {
      final now = _clock();
      await askBeforeSending(await SharedPreferences.getInstance(),
          lookbackCutoff(now, _s.lookbackDays),
          now: now);
    }
    await _s.setAiConsent(route, granted: granted);
  }

  /// From now on no catch-up starts before the look-back window of
  /// [lookbackDays] days as it is now (catch_up_reach.dart).
  Future<void> _catchUpsStartNow(int lookbackDays) async {
    final now = _clock();
    await startCatchUpsAt(await SharedPreferences.getInstance(),
        lookbackCutoff(now, lookbackDays),
        now: now);
    _scanStatus?.unchecked = null;
  }
  @override
  int aiConsentVersion(String route) => _s.aiConsentVersion(route);
  @override
  bool aiConsentUpdateDeclined(String route) =>
      _s.aiConsentUpdateDeclined(route);
  @override
  Future<void> declineAiConsentUpdate(String route) =>
      _s.declineAiConsentUpdate(route);
  @override
  bool get activeKeyRefused => _s.activeKeyRefused;
  @override
  bool get mealLogged => _s.mealLogged;
  @override
  Future<void> markMealLogged() => _s.markMealLogged();
  @override
  String get provider => _s.provider.name;
  @override
  bool get isQuotaPaused => _s.isQuotaPaused;
  @override
  DateTime? get quotaPauseUntil => _s.quotaPauseUntil;
  @override
  String get model => _s.activeModel;
  @override
  int get lookbackDays => _s.lookbackDays;
  @override
  String get reportTime => _s.reportTime;
  @override
  bool get summaryEnabled => _s.summaryEnabled;
  @override
  bool get watcherEnabled => _s.watcherEnabled;
  @override
  bool get watcherDisclosureSeen => _s.watcherDisclosureSeen;
  @override
  bool get watchGlasses => _s.watchGlasses;
  @override
  bool get skipNearCopies => _s.skipNearCopies;
  @override
  bool get logCheckHidden => _s.logCheckHidden;
  @override
  bool get mealCards => _s.mealCards;
  @override
  String get dietaryProfile => _s.dietaryProfile ?? '';
  @override
  String get serverBaseUrl => _s.serverBaseUrl;
  @override
  String? get serverKeyHost => _s.serverKeyHost;
  @override
  bool get serverKeyHostUnknown => _s.serverKeyHostUnknown;
  @override
  String get serverKeyForAddress => _s.serverKeyForAddress ?? '';
  @override
  String? serverKeyFor(String host) => _s.serverKeyFor(host);
  @override
  Future<bool> setServerKeyFromField(String value,
          {required String filledAt}) =>
      _s.setServerKeyFromField(value, filledAt: filledAt);
  @override
  Listenable get changes => _s;
  @override
  Future<void> bindServerKeyToAddress() => _s.bindServerKeyToAddress();
  @override
  Future<void> removeServerKeyOfUnknownHost() =>
      _s.removeServerKeyOfUnknownHost();
  @override
  Future<void> applyServerSetup({
    required String serverBackend,
    required String serverBaseUrl,
    required String apiKey,
  }) =>
      _s.applyServerSetup(
          backend: serverBackend, baseUrl: serverBaseUrl, key: apiKey);
  @override
  String get serverBackend => _s.serverBackend;
  @override
  String get appLanguage => _s.appLanguage;
  @override
  String get units => _s.units;
  @override
  String get serverModel => _s.serverModel;
  @override
  String get serverEffort => _s.serverEffort;
  @override
  int get calorieGoal => _s.calorieGoal;
  @override
  String get restaurantAssist => _s.restaurantAssist;
  @override
  bool get restaurantAssistLocation => _s.restaurantAssistLocation;
  @override
  DateTime? get restaurantAssistConsentAt => _s.restaurantAssistConsentAt;
  @override
  String? get restaurantAssistConsentRecipient =>
      _s.restaurantAssistConsentRecipient;
  @override
  Future<void> updateRestaurantAssist({
    String? mode,
    bool? location,
    DateTime? consentAt,
    String? consentRecipient,
    bool clearConsent = false,
  }) =>
      _s.setRestaurantAssist(
        mode: mode,
        location: location,
        consentAt: consentAt,
        consentRecipient: consentRecipient,
        clearConsent: clearConsent,
      );

  @override
  Future<void> update({
    String? apiKey,
    String? provider,
    String? model,
    int? lookbackDays,
    String? reportTime,
    bool? summaryEnabled,
    bool? watcherEnabled,
    bool? watcherDisclosureSeen,
    bool? watchGlasses,
    bool? skipNearCopies,
    bool? logCheckHidden,
    bool? mealCards,
    String? dietaryProfile,
    String? serverBaseUrl,
    String? serverBackend,
    String? appLanguage,
    String? units,
    String? serverModel,
    String? serverEffort,
    int? calorieGoal,
  }) async {
    // apiKey/model always target the ACTIVE provider (the UI's key and
    // model fields are provider-scoped by design): the one named here, or
    // the one in use at the call. Read before any await: by its end the App
    // Store can have put another one in use (AppSettings.setMainlandStore),
    // whose key and model these are not.
    final target = provider == null
        ? _s.provider
        : AiProvider.values
            .firstWhere((v) => v.name == provider, orElse: () => _s.provider);
    if (appLanguage != null) await _s.setAppLanguage(appLanguage);
    if (units != null) await _s.setUnits(units);
    if (serverModel != null) await _s.setServerModel(serverModel);
    if (serverEffort != null) await _s.setServerEffort(serverEffort);
    if (calorieGoal != null) await _s.setCalorieGoal(calorieGoal);
    if (provider != null) await _s.setProvider(target);
    if (apiKey != null) {
      await switch (target) {
        AiProvider.gemini => _s.setGeminiApiKey(apiKey),
        AiProvider.openai => _s.setOpenaiApiKey(apiKey),
        AiProvider.anthropic => _s.setAnthropicApiKey(apiKey),
        AiProvider.server => _s.setServerApiKey(apiKey),
        AiProvider.qwen => _s.setQwenApiKey(apiKey),
        AiProvider.doubao => _s.setDoubaoApiKey(apiKey),
        AiProvider.glm => _s.setGlmApiKey(apiKey),
        AiProvider.deepseek => _s.setDeepseekApiKey(apiKey),
        AiProvider.xai => _s.setXaiApiKey(apiKey),
        AiProvider.openrouter => _s.setOpenrouterApiKey(apiKey),
      };
    }
    if (model != null) {
      await switch (target) {
        AiProvider.gemini => _s.setModel(model),
        AiProvider.openai => _s.setOpenaiModel(model),
        AiProvider.anthropic => _s.setAnthropicModel(model),
        // The server chooses its own model; the field is hidden in the UI.
        AiProvider.server => Future<void>.value(),
        AiProvider.qwen => _s.setQwenModel(model),
        AiProvider.doubao => _s.setDoubaoModel(model),
        AiProvider.glm => _s.setGlmModel(model),
        AiProvider.deepseek => _s.setDeepseekModel(model),
        AiProvider.xai => _s.setXaiModel(model),
        AiProvider.openrouter => _s.setOpenrouterModel(model),
      };
    }
    if (lookbackDays != null) {
      // Fewer days: none of the older photos, not even those that had to
      // wait. Before the setting, so no scan sees the one without the other.
      final before = _s.lookbackDays;
      if (lookbackDays < before) await _catchUpsStartNow(lookbackDays);
      await _s.setLookbackDays(lookbackDays);
      // More days: the scans take up the photos of the added ones.
      if (lookbackDays > before) await _recountOlderPhotos?.call();
      await syncBackgroundScan(_s);
    }
    if (reportTime != null) {
      try {
        await _s.setReportTime(reportTime); // validates HH:mm, throws on junk
        // A slot edit while the summary is off must arm nothing.
        if (_s.summaryEnabled) await _rearmSummary();
      } on ArgumentError {
        // UI always sends zero-padded HH:mm; a junk value keeps the default.
      }
    }
    if (summaryEnabled != null) {
      await _s.setSummaryEnabled(summaryEnabled);
      if (summaryEnabled) {
        await _rearmSummary();
      } else {
        // Both halves: this process's Timer AND the card the OS already
        // holds (the one-shot) — else tonight's card still fires.
        _notifier.cancelDaily();
        await _notifier.cancelPendingDaily();
      }
    }
    if (watcherEnabled != null) {
      // Switched on: the photos taken while it was off stay unsent, but
      // for those of the look-back window, as the question says.
      if (watcherEnabled && !_s.watcherEnabled) {
        await _catchUpsStartNow(_s.lookbackDays);
      }
      await _s.setWatcherEnabled(watcherEnabled);
      await syncBackgroundScan(_s); // register/cancel the periodic job
      // The OS card holds the text it was armed with, and its empty-day
      // line follows the switch: "it lands here automatically" only with
      // it on (coach_strings.dart). The Timer words its card as it fires.
      final rearmOs = onReportTimeChanged;
      if (_s.summaryEnabled && rearmOs != null) await rearmOs();
    }
    if (watcherDisclosureSeen != null) {
      await _s.setWatcherDisclosureSeen(watcherDisclosureSeen);
    }
    if (watchGlasses != null) await _s.setWatchGlasses(watchGlasses);
    if (skipNearCopies != null) await _s.setSkipNearCopies(skipNearCopies);
    if (logCheckHidden != null) await _s.setLogCheckHidden(logCheckHidden);
    if (mealCards != null) await _s.setMealCards(mealCards);
    if (dietaryProfile != null) await _s.setDietaryProfile(dietaryProfile);
    if (serverBaseUrl != null) await _s.setServerBaseUrl(serverBaseUrl);
    if (serverBackend != null) await _s.setServerBackend(serverBackend);
    if (calorieGoal != null || appLanguage != null) {
      // Tonight's OS card compares with the goal, and speaks the language,
      // it was armed with. Last here: everything given is stored by then,
      // and both at once arm it once. Settings shows the new value without
      // waiting for the card.
      final rearmOs = onReportTimeChanged;
      if (_s.summaryEnabled && rearmOs != null) {
        unawaited(rearmOs().then((_) {}, onError: (Object _) {}));
      }
    }
  }
}

/// The production [RecentPhotoPicker] over [library], for tests.
@visibleForTesting
RecentPhotoPicker recentPhotoPickerFor(PhotoLibrary library) =>
    _ShareIntakePicker(library);

/// The Add-flow grid source: list assets, thumbnail per visible cell,
/// original bytes (and the file name) only for the photo the user taps.
class _ShareIntakePicker implements RecentPhotoPicker {
  final PhotoLibrary _library;
  _ShareIntakePicker(this._library);

  /// What the last listings returned, by id, so the one picked photo can
  /// get its name. Never cleared: the add and leftover screens share this
  /// picker, and a listing is 600 entries at most.
  final Map<String, LibraryAsset> _listed = {};

  /// [id]'s file name, '' when it is unknown or the look-up fails; the
  /// dating then falls back to the asset's create date. A photo picked
  /// before the app was closed (PickedPhotoQueue.resume) is in no listing:
  /// the library is asked for it.
  Future<String> _nameOf(String id) async {
    try {
      final asset = _listed[id] ?? (await _library.imagesByIds([id]))[id];
      return await asset?.fileName() ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  Future<List<RecentAsset>> recentAssets({int limit = 30}) async {
    if (!await _library.requestPermission()) return const [];
    // Names are NOT fetched here (run 7, P6): each is a PhotoKit round
    // trip, and 30 in a row held the grid's spinner 0.2-0.3 s for names
    // only loadOriginal reads, for the one photo the user picks.
    final assets = (await _library.recentImages(limit)).take(limit).toList();
    for (final a in assets) {
      _listed[a.id] = a;
    }
    return [
      for (final a in assets)
        RecentAsset(a.id, '', a.createDateTime,
            isScreenshot: isScreenshotAsset(a)),
    ];
  }

  @override
  Future<Uint8List?> thumbnail(String assetId) =>
      _library.thumbnailByAssetId(assetId);

  @override
  Future<IntakePhoto?> loadOriginal(RecentAsset picked) async {
    // The listing leaves names empty (recentAssets): look this one up now.
    final asset = picked.fileName.isNotEmpty
        ? picked
        : RecentAsset(picked.id, await _nameOf(picked.id), picked.createdAt);
    final bytes = await _library.originBytesByAssetId(asset.id);
    if (bytes == null || bytes.isEmpty) return null;
    // §8 25 MB cap, as every other intake path enforces: a 40 MP original
    // would hit the analyzer's normalizer and the base64 upload on a phone
    // that cannot afford either.
    if (bytes.length > maxPhotoBytes) return null;
    // §6.3 dating from the asset's own metadata; deliberate=true
    // (user-picked, spec §2.3).
    return IntakePhoto(bytes, asset.id, asset.fileName,
        capturedAt: deriveCapturedAt(
            fileName: asset.fileName, assetCreateDate: asset.createdAt),
        deliberate: true,
        // How it was taken (design G2a): the badge, for a picked photo too.
        capture: captureMetaFor(bytes, asset.fileName,
            createDate: asset.createdAt));
  }
}

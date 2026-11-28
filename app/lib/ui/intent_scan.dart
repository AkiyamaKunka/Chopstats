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
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import '../services/photo/background_runs.dart';
import '../services/settings/app_settings.dart';
import 'background_glue.dart';
import 'coach_strings.dart' show localizationsFor;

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
/// when the action began, the first and only one (HeadlessScanRunner
/// passes it), in [backgroundNativeLaunchPrefsKey]'s format.
@pragma('vm:entry-point')
Future<void> checkNewPhotosMain(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await answerIntentScan(const MethodChannel(intentScanChannelName),
      nativeLaunch: args.isEmpty ? null : args.first);
}

/// Runs the scan for the action and gives iOS its answer on [channel].
/// Returns the answer too (tests). [scan] and [loadPrefs]: seams for tests.
/// Never throws: whatever happens, iOS gets an answer, because without
/// one it can only wait out its 25 s and say the check ran out of time.
@visibleForTesting
Future<Map<String, Object?>> answerIntentScan(MethodChannel channel,
    {String? nativeLaunch,
    Future<BackgroundRunSummary> Function(
            {String? nativeLaunch, bool Function()? stopOffering})?
        scan,
    Future<SharedPreferences> Function()? loadPrefs}) async {
  var cameForward = false;
  channel.setMethodCallHandler((call) async {
    if (call.method == 'appOnScreen') cameForward = true;
    return null;
  });
  BackgroundRunSummary summary;
  try {
    summary = await (scan ?? _scan)(
        nativeLaunch: nativeLaunch, stopOffering: () => cameForward);
  } catch (e, st) {
    // runBackgroundScan never throws; a seam might.
    summary = BackgroundRunSummary(
        ok: true,
        trigger: BackgroundTrigger.shortcuts,
        error: e,
        stackTrace: st);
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
  try {
    final prefs = await (loadPrefs ?? SharedPreferences.getInstance)();
    l = localizationsFor(AppSettings.storedAppLanguage(prefs));
  } catch (_) {
    l = localizationsFor('system');
  }
  final reply = intentScanReply(summary, l, onScreen: onScreen);
  try {
    await channel.invokeMethod<void>('done', reply);
  } catch (_) {
    // iOS gives up at its own backstop.
  }
  return reply;
}

Future<BackgroundRunSummary> _scan(
        {String? nativeLaunch, bool Function()? stopOffering}) =>
    runBackgroundScan(
        isIOS: true,
        trigger: BackgroundTrigger.shortcuts,
        nativeLaunch: nativeLaunch,
        stopOffering: stopOffering);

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
/// during the run.
@visibleForTesting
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
  if (onScreen) return l.checkPhotosAppOpenNow;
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

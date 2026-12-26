/// Onboarding/Settings (spec §8 knobs), in six section builders: AI
/// provider + key + curated model picker + one "Test this provider"
/// action (the diagnostics page), photo intake (watcher, coverage audit,
/// backfill window), daily-report time, dietary profile, and the data
/// section (export to a file, import by merge — settings/data_section.dart).
/// Restaurant nutrition (design R7a) is its own widget,
/// settings/restaurant_section.dart, a page of its own behind a row, shown
/// when the app wires the assist.
library;

import 'dart:async' show Timer, unawaited;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../../core/app_channel.dart' show photoLibraryInBuild;
import '../../core/cjk_spacing.dart';
import '../../core/coerce.dart' show isoDate;
import '../../core/contracts.dart';
import '../../core/mainland_edition.dart';
import '../../services/analysis_keep_alive.dart' show AnalysisKeepAlive;
import '../../services/backup/backup_coordinator.dart';

import '../../services/photo/background_schedule.dart'
    show BackgroundRefusal, BackgroundSchedule;
import '../../services/photo/background_time.dart' show appEngineInForeground;
import '../../services/photo/coverage.dart';
import '../../services/photo/photo_library.dart';
import '../../services/report/daily_summary.dart' show summaryIsAboutDayBefore;
import '../../services/report/notification_permission.dart';
import '../ai_consent.dart';
import '../ai_setup.dart' show aiKeyMissing;
import '../auto_scan_paused.dart';
import '../coverage_route.dart' show photoCoverageRoute;
import '../photo_pipeline.dart';
import '../outcome_text.dart' show dayTimeLabel, retryReason;
import '../restaurant_assist_controls.dart';
import '../widgets/restaurant_consent_sheet.dart'
    show restaurantAssistStopFor, stopRestaurantAssistFor;
import '../services.dart';
import '../l10n.dart';
import '../widgets/grouped.dart';
import '../widgets/message_bar.dart';
import '../../services/settings/app_settings.dart' show maxDailyGoalKcal;
import '../app_formats.dart';
import '../format.dart' show formatKcal, phoneUses24HourClockIn;
import '../large_text.dart';
import '../meal_edit_logic.dart' show normalizeTypedNumber;
import '../theme/app_dialog.dart';
import '../theme/app_theme.dart' show AppButtonStyles;
import '../theme/tokens.dart';
import '../widgets/photo_access.dart'
    show fixPhotoAccess, fixesPhotoAccessInPlace;
import '../widgets/pickers.dart';
import 'settings/settings_kit.dart' show showChoiceSheet;
import 'settings/about_section.dart';
import 'settings/background_scan_page.dart';
import 'settings/data_section.dart';
import 'settings/profile_page.dart';
import 'settings/api_key_page.dart';
import 'settings/provider_page.dart';
import 'settings/restaurant_section.dart';
import 'settings/subscription_page.dart';

/// The published privacy policy (docs/PRIVACY.md in the public repo).
/// App Store guideline 5.1.1(i) and Google Play both want it reachable
/// from inside the app, not only on the store listing.
Uri get privacyPolicyUri => privacyPolicyPage();

/// [privacyPolicyUri]: in the mainland edition (core/mainland_edition.dart)
/// the page of its own [site], once there is one. The parameter is for the
/// test.
@visibleForTesting
Uri privacyPolicyPage({String site = mainlandSite}) => Uri.parse(
    mainlandEdition && site.isNotEmpty
        ? '$site/privacy.html'
        : 'https://github.com/AkiyamaKunka/Chopstats/blob/main/docs/PRIVACY.md');

/// How long a snackbar that carries an action stays up.
const _actionSnackBarDuration = Duration(seconds: 8);

/// The line for a background scan iOS holds no request for:
/// why iOS refused the last one ([BackgroundRefusal]), that the app asks
/// again by itself, and what still logs photos meanwhile. 'unavailable' is
/// iOS not taking background requests from the app at the moment; any
/// other refusal is said with its code.
String backgroundNotScheduledLine(AppLocalizations l, String? refusal) =>
    refusal == null || refusal == BackgroundRefusal.unavailable
        ? l.backgroundScanNotScheduledUnavailable
        : l.backgroundScanNotScheduledRefused(refusal);

/// `SnackBar.persist` for a snackbar that may carry an action.
///
/// Left unset it is `action != null` (Flutter 3.44): the snackbar ignores
/// its `duration`, stays until it is pressed or swiped, and every later
/// snackbar queues unseen behind it. A flat `false` goes too far the other
/// way — it also times out under VoiceOver / TalkBack, where a screen
/// reader user needs longer than that to reach the button. So: hold it
/// only there, and only when there is a button to reach.
bool _holdForScreenReader(BuildContext context, {required bool hasAction}) =>
    hasAction && MediaQuery.accessibleNavigationOf(context);

class SettingsScreen extends StatefulWidget {
  final SettingsStore settings;
  final AnalyzerService analyzer;
  final MealsDao dao;
  final Future<bool> Function() requestPhotoPermission;
  final PhotoIntake? photoIntake; // started/stopped on watcher toggle

  /// Claude OAuth re-connect (server provider). Nulls in tests hide the
  /// button; [openUrl] is injectable so widget tests need no url_launcher.
  final Future<({String? url, String? error})> Function()? startClaudeAuth;
  final Future<String?> Function(String code)? completeClaudeAuth;
  final Future<String?> Function()? serverLoginState;
  final Future<bool> Function(Uri url)? openUrl;

  /// Opens the OS app-settings page — the only remedy once the system
  /// stops re-showing the photo-permission dialog. Null hides the action.
  final Future<void> Function()? openSystemSettings;

  /// Whether the OS will deliver notifications; null = unknown / not
  /// probed (tests). False surfaces the daily-summary remedy row.
  final Future<bool?> Function()? notificationsEnabled;

  /// The slot the daily summary is armed for; null = nothing armed. A
  /// null PROBE hides the row (tests, older wiring).
  final Future<DateTime?> Function()? nextSummaryAt;

  /// Whether nothing is armed because nothing was logged for some days: the
  /// next summary comes after the next meal ([nextSummaryAt] is null then).
  final bool Function()? summaryWaitsForMeal;

  /// Told when the summary was armed again: [nextSummaryAt] is asked again.
  final Listenable? summaryArms;

  /// When the OS last launched the background photo scan; null = never.
  /// A null PROBE hides the row.
  final Future<DateTime?> Function()? lastBackgroundScan;

  /// Whether the OS still launches the background scan: iOS Background App
  /// Refresh, or on Android not the user-set 电池 › 受限 bucket. False
  /// turns the background-scan row into the remedy (opens system settings).
  final Future<bool?> Function()? backgroundRefreshEnabled;

  /// Whether the recorded background runs say the scan is stuck: the row
  /// turns red and a line under it says to open the app once.
  final Future<bool> Function()? backgroundScanStuck;

  /// iOS: what iOS last said about the request for the next background
  /// scan (background_schedule.dart). Refused: the row reads 'Not
  /// scheduled' and a line under it says why. Null probe or answer
  /// (Android, tests): nothing is said.
  final Future<BackgroundSchedule?> Function()? backgroundSchedule;

  /// Coverage-audit pieces; all three null in tests → the tile is hidden.
  final CoverageAuditor? coverage;
  final Future<PhotoOutcome> Function(IntakePhoto photo)? processPhoto;
  final PhotoLibrary? photoLibrary;

  /// Opens a meal in Edit meal, from Photo Coverage's logged photos; null
  /// (tests) lists them without a tap.
  final Future<void> Function(BuildContext context, Meal meal)? openMeal;

  /// Android (UiServices.analysisKeepAlive): the Coverage screen's bulk
  /// Log/Retry is kept alive as one request (CoverageScreen.keepAlive).
  final AnalysisKeepAlive? analysisKeepAlive;

  /// Fires when settings change (AppServices.settingsChanges). The app
  /// shell's rebuild keeps this same screen instance, so without listening
  /// the Photos group showed a pause armed or lifted mid-view only after
  /// a tab switch (API 35 emulator, 2026-10-12). Null in most tests.
  final Listenable? changes;

  /// Fires for the button on Today that turns Watch Camera Roll on: the
  /// switch here answers as to a tap, with all it asks first.
  final Listenable? turnOnWatch;

  /// That turned it on, with access to all photos: there is nothing more to
  /// answer here.
  final VoidCallback? onWatchTurnedOn;

  /// The user is back from the AI Provider page.
  final VoidCallback? onProviderPageClosed;

  /// The user came through the first-run card and is done, with a key that
  /// works: the next thing is a meal, which is logged on Today.
  final VoidCallback? onFirstKeyWorks;

  /// The restaurant assist (design R7a): its row, page and consent
  /// sheets. Null hides the row (most tests).
  final RestaurantAssistControls? restaurantAssist;

  /// iCloud Backup's rows in Your Data (iPhone). Null hides them.
  final BackupCoordinator? cloudBackup;

  /// Android: Your Data's footer explains Android's own backup.
  final bool androidBackupNote;

  /// After an import added rows (the screens reload, thumbnails refetch).
  final VoidCallback? onImported;

  const SettingsScreen({
    super.key,
    required this.settings,
    required this.analyzer,
    required this.dao,
    required this.requestPhotoPermission,
    this.photoIntake,
    this.coverage,
    this.processPhoto,
    this.photoLibrary,
    this.openMeal,
    this.analysisKeepAlive,
    this.startClaudeAuth,
    this.completeClaudeAuth,
    this.serverLoginState,
    this.openUrl,
    this.openSystemSettings,
    this.notificationsEnabled,
    this.nextSummaryAt,
    this.summaryWaitsForMeal,
    this.summaryArms,
    this.lastBackgroundScan,
    this.backgroundRefreshEnabled,
    this.backgroundScanStuck,
    this.backgroundSchedule,
    this.changes,
    this.turnOnWatch,
    this.onWatchTurnedOn,
    this.onProviderPageClosed,
    this.onFirstKeyWorks,
    this.restaurantAssist,
    this.cloudBackup,
    this.androidBackupNote = false,
    this.onImported,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  late final TextEditingController _profileController;
  late int _lookbackDays;
  late String _reportTime;
  late bool _summaryEnabled;
  late bool _watcherEnabled;
  late bool _watchGlasses;
  late bool _skipNearCopies;
  late bool _mealCards;

  /// True only when the OS says notifications are OFF for this app. On iOS
  /// a declined permission makes every scheduled summary vanish silently,
  /// so the report section says so and offers the only remedy (system
  /// settings). Unknown/null keeps the row hidden.
  bool _notificationsOff = false;

  /// Whether the app has asked for the notification permission
  /// (notification_permission.dart; on iOS, since it was opened). Until it
  /// has, the notifications-off row is no fault and its button asks (Allow
  /// notifications); after, it opens the app's notification settings.
  /// Not asked until the answer is read: no red that then turns grey.
  bool _notificationsAsked = !notificationPermissionInContext;

  /// The armed daily-summary slot; null once probed = nothing armed.
  DateTime? _nextSummary;
  bool _nextSummaryProbed = false;
  bool _summaryWaitsForMeal = false;

  /// The OS's last background launch; null once probed = never ran.
  DateTime? _lastBackgroundScan;
  bool _lastBackgroundProbed = false;

  /// True only when the OS says the background scan cannot launch: iOS
  /// Background App Refresh off, or Android's 电池 › 受限 bucket.
  bool _backgroundRefreshOff = false;

  /// The recorded runs show no progress (backgroundScanLooksStuck).
  bool _backgroundStuck = false;

  /// iOS's last answer about the request for the next background scan;
  /// null: not asked, or not known.
  BackgroundSchedule? _backgroundSchedule;

  /// iOS holds no request for the next background scan: it refused the
  /// last one. Under the Off remedy this says nothing (that row already
  /// names the switch, and iOS refuses every request while it is off).
  bool get _backgroundNotScheduled =>
      !_backgroundRefreshOff && _backgroundSchedule?.scheduled == false;

  @override
  void initState() {
    super.initState();
    widget.changes?.addListener(_onSettingsChanged);
    widget.summaryArms?.addListener(_probeNextSummary);
    widget.turnOnWatch?.addListener(_turnOnWatch);
    final s = widget.settings;
    _profileController = TextEditingController(text: s.dietaryProfile);
    _lookbackDays = s.lookbackDays.clamp(1, 30); // spec §6.4 range
    _reportTime = s.reportTime.isEmpty ? '21:00' : s.reportTime;
    _summaryEnabled = s.summaryEnabled;
    _watcherEnabled = s.watcherEnabled;
    _watchGlasses = s.watchGlasses;
    _skipNearCopies = s.skipNearCopies;
    _mealCards = s.mealCards;
    WidgetsBinding.instance.addObserver(this);
    _probeNotifications();
    _probeNextSummary();
    _probeBackgroundScan();
    _probePhotoAccess();
  }

  /// The last run, and whether the OS still lets the app work in the
  /// background. The second is read even without the first: on Android
  /// the battery 'Restricted' setting also blocks the summary's alarm,
  /// which the report section says (the Play push, 2026-11-13).
  Future<void> _probeBackgroundScan() async {
    final probe = widget.lastBackgroundScan;
    final refreshProbe = widget.backgroundRefreshEnabled;
    if (probe == null && refreshProbe == null) return;
    DateTime? when;
    bool? refresh;
    var stuck = false;
    try {
      when = await probe?.call();
      refresh = await refreshProbe?.call();
      stuck = await widget.backgroundScanStuck?.call() ?? false;
    } catch (_) {
      return;
    }
    if (!mounted) return;
    setState(() {
      // Switched on since the last look: what iOS refused while it was off
      // says nothing any more, and its new answer comes below.
      if (_backgroundRefreshOff && refresh != false) _backgroundSchedule = null;
      _lastBackgroundScan = when;
      _lastBackgroundProbed = true;
      _backgroundRefreshOff = refresh == false;
      _backgroundStuck = stuck;
    });
    // Behind the rest, which must not wait with it: at the app's start this
    // answer comes once iOS has been asked (di.dart).
    BackgroundSchedule? schedule;
    try {
      schedule = await widget.backgroundSchedule?.call();
    } catch (_) {
      return;
    }
    if (mounted) setState(() => _backgroundSchedule = schedule);
  }

  /// Android: when the last background scan started, if that was more than
  /// a day ago; null otherwise. The job is due every 30 minutes, so the
  /// phone is likely holding it back: a maker's own launch switch, or
  /// Android's limits on an app that is seldom opened. Neither can be
  /// asked for. A scan that opening the app started does not move the time
  /// (background_glue.dart). No scan at all is not counted: it may just
  /// have been switched on.
  DateTime? get _backgroundHeldSince {
    final last = _lastBackgroundScan;
    return defaultTargetPlatform == TargetPlatform.android &&
            _watcherEnabled &&
            !_backgroundRefreshOff &&
            last != null &&
            DateTime.now().difference(last) > const Duration(days: 1)
        ? last
        : null;
  }

  /// Whether the background scan row leads to the phone's settings, where
  /// what stops the scan is changed (Android: App info).
  bool get _backgroundFixInSettings =>
      widget.openSystemSettings != null &&
      (_backgroundRefreshOff || _backgroundHeldSince != null);

  /// "Next summary: today 21:30" — or "not scheduled", which is the whole
  /// point: on iOS the card is armed ahead of time, and a phone that shows
  /// nothing at the slot should be able to say WHY in Settings.
  Future<void> _probeNextSummary() async {
    final probe = widget.nextSummaryAt;
    if (probe == null) return;
    DateTime? when;
    try {
      when = await probe();
    } catch (_) {
      return; // unknown: leave the row as it was
    }
    if (!mounted) return;
    final waits = when == null && (widget.summaryWaitsForMeal?.call() ?? false);
    if (_nextSummaryProbed &&
        when == _nextSummary &&
        waits == _summaryWaitsForMeal) {
      return;
    }
    setState(() {
      _nextSummary = when;
      _nextSummaryProbed = true;
      _summaryWaitsForMeal = waits;
    });
  }

  /// Draws the page again when what it says of a time is no longer so: the
  /// next summary has come, a wait or a pause is over, or the day has
  /// changed ('Tomorrow' is 'Today'). The page stays alive behind the other
  /// tabs, so it could say 'Today 9:00 PM' at ten.
  Timer? _clock;
  DateTime? _clockAt;

  void _setClock() {
    final now = DateTime.now();
    final s = widget.settings;
    var at = DateTime(now.year, now.month, now.day + 1);
    for (final t in [
      _nextSummary,
      s.isQuotaPaused ? s.quotaPauseUntil : null,
      s.autoScanBlockedUntil,
      s.autoScanRestUntil,
    ]) {
      if (t != null && t.isAfter(now) && t.isBefore(at)) at = t;
    }
    if (at == _clockAt) return;
    _clock?.cancel();
    _clockAt = at;
    // A moment later: the phone has let go of the summary's card by then.
    _clock = Timer(at.difference(now) + const Duration(seconds: 2), () {
      _clockAt = null;
      setState(() {});
      _probeNextSummary();
    });
  }

  String _nextSummaryLabel(DateTime? when) => when != null
      ? _dayTime(when)
      : _summaryWaitsForMeal
          ? context.l10n.nextSummaryAfterMeal
          : context.l10n.nextSummaryNone;

  /// What the summary measures against and, for a time in the morning,
  /// which day it is about.
  String _reportFooter() {
    final l10n = context.l10n;
    final hour = int.tryParse(_reportTime.split(':').first);
    return _summaryEnabled && hour != null && summaryIsAboutDayBefore(hour)
        ? '${l10n.goalFooter}\n${l10n.summaryMorningFooter}'
        : l10n.goalFooter;
  }

  String _lastBackgroundLabel(DateTime? when) =>
      when == null ? context.l10n.backgroundScanNever : _dayTime(when);

  /// The remedy value, worded after the switch the chevron leads to: iOS
  /// 'Off' (Background App Refresh), Android 'Restricted' (App battery
  /// usage). Both short — 'Off in Settings' once cut the English title.
  String _backgroundOffLabel() =>
      defaultTargetPlatform == TargetPlatform.android
          ? context.l10n.backgroundScanRestricted
          : context.l10n.backgroundScanDisabled;

  /// "Today 21:30" / "Tomorrow 07:00" / "Yesterday 14:02" / "Sep 28 14:02",
  /// redrawn when the phone's 12/24-hour switch changes.
  String _dayTime(DateTime when) => dayTimeLabel(context.l10n, when,
      use24h: phoneUses24HourClockIn(context));

  /// Re-probe on resume: the user comes BACK from system settings to this
  /// very screen (it lives in the IndexedStack), so the row must clear
  /// itself without a restart.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _probeNotifications();
      _probeNextSummary();
      _probeBackgroundScan();
      _probePhotoAccess();
    }
  }

  Future<void> _probeNotifications() async {
    final probe = widget.notificationsEnabled;
    if (probe == null) return;
    bool? enabled;
    try {
      enabled = await probe();
    } catch (_) {
      return; // unknown: keep the row hidden rather than cry wolf
    }
    if (!mounted) return;
    final off = enabled == false;
    if (off != _notificationsOff) setState(() => _notificationsOff = off);
    // The row's words wait on this; what its button does reads the flag
    // itself (fixNotificationsOff).
    if (!off || !notificationPermissionInContext) return;
    final asked = await notificationPermissionAsked();
    if (mounted && asked != _notificationsAsked) {
      setState(() => _notificationsAsked = asked);
    }
  }

  /// One of the moments to ask for the notification permission, once
  /// (notification_permission.dart). Not awaited: the system dialog is
  /// modal on its own, and the flow that asked goes on beneath it; the
  /// remedy row re-reads the answer.
  void _askNotificationsInContext() => unawaited(askNotificationPermissionOnce()
      .then((_) => _probeNotifications(), onError: (Object _) {}));

  void _onSettingsChanged() {
    if (!mounted) return;
    setState(() {
      // In the mainland edition the app shell can have switched it off
      // (app.dart, the question about its AI service).
      if (mainlandEdition) _watcherEnabled = widget.settings.watcherEnabled;
    });
  }

  /// True when Photos access is not full (U7): "selected photos only", or
  /// withdrawn in system settings. The watcher then sees at most that
  /// selection, so a meal shot later is never logged — and after the one
  /// warning snackbar Settings used to say nothing.
  bool _photosLimited = false;

  /// Reads the permission STATE only (hasFullAccess shows no prompt and
  /// fetches no asset), so it cannot raise the iOS limited-library alert
  /// or touch the logging path.
  Future<void> _probePhotoAccess() async {
    final lib = widget.photoLibrary;
    // The Play build has no photo permission and nothing that needs it.
    if (lib == null || !photoLibraryInBuild) return;
    bool limited;
    try {
      limited = !await lib.hasFullAccess();
    } catch (_) {
      return; // unknown: leave the group as it was
    }
    if (!mounted || limited == _photosLimited) return;
    setState(() => _photosLimited = limited);
  }

  @override
  void didUpdateWidget(SettingsScreen old) {
    super.didUpdateWidget(old);
    if (old.changes != widget.changes) {
      old.changes?.removeListener(_onSettingsChanged);
      widget.changes?.addListener(_onSettingsChanged);
    }
    if (old.summaryArms != widget.summaryArms) {
      old.summaryArms?.removeListener(_probeNextSummary);
      widget.summaryArms?.addListener(_probeNextSummary);
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    widget.changes?.removeListener(_onSettingsChanged);
    widget.summaryArms?.removeListener(_probeNextSummary);
    widget.turnOnWatch?.removeListener(_turnOnWatch);
    WidgetsBinding.instance.removeObserver(this);
    _profileController.dispose();
    super.dispose();
  }

  final _listKey = GlobalKey();
  final _watchRowKey = GlobalKey();

  /// Today's button leads here for the switch, which on a small phone or at
  /// a large text size is further down: its question, and a red line about
  /// the photos when one comes, would be about a row out of sight.
  Future<void> _showWatchSwitch() async {
    final list = _listKey.currentContext;
    if (list == null) return;
    final position = Scrollable.of(list).position;
    // A row far from the screen is not built: page down until it is.
    if (_watchRowKey.currentContext == null) position.jumpTo(0);
    while (true) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !position.hasContentDimensions) return;
      final row = _watchRowKey.currentContext;
      if (row != null && row.mounted) {
        return Scrollable.ensureVisible(row, alignment: 0.3);
      }
      if (position.pixels >= position.maxScrollExtent) return;
      position.jumpTo((position.pixels + position.viewportDimension)
          .clamp(0, position.maxScrollExtent));
    }
  }

  Future<void> _turnOnWatch() async {
    if (_watcherEnabled) return;
    await _showWatchSwitch();
    if (!mounted) return;
    await _toggleWatcher(true);
    if (mounted && _watcherEnabled && !_photosLimited) {
      widget.onWatchTurnedOn?.call();
    }
  }

  Future<void> _toggleWatcher(bool enable) async {
    // Captured BEFORE the first await: every snackbar below fires after a
    // permission / photo-library round trip, and reading l10n off a
    // context that may have gone away is the use-after-await the lint
    // exists for. (The strings themselves were English literals until
    // 2026-10-07 — the Chinese UI showed them verbatim.)
    final l10n = context.l10n;
    if (enable) {
      // App Store 5.1.2(i): say where the photos go BEFORE the first one
      // leaves, and get the user's permission for THIS recipient. Asked
      // when the recipient is not allowed yet, or the camera-roll notice
      // was never shown (an earlier Allow from a picked photo did not say
      // that non-food photos and the lookback window go too). A watcher
      // that is already on, and every headless/background path, never
      // asks: a recipient change while it is on asks at the change.
      final route = currentAiConsentRoute(widget.settings);
      if (!widget.settings.hasAiConsent(route) ||
          !widget.settings.watcherDisclosureSeen) {
        if (!await _confirmWatcherDisclosure()) return; // switch stays off
        await widget.settings.setAiConsent(route, granted: true);
        await widget.settings.update(watcherDisclosureSeen: true);
        if (!mounted) return;
      }
      final granted = await widget.requestPhotoPermission();
      if (!granted) {
        if (!mounted) return;
        final open = widget.openSystemSettings;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            persist: _holdForScreenReader(context, hasAction: open != null),
            duration: _actionSnackBarDuration,
            content: Text(l10n.watcherPermissionDenied),
            // Once the OS stops re-prompting, the in-app request above is
            // a silent no-op — without this action the toggle is a
            // forever dead end.
            action: open == null
                ? null
                : SnackBarAction(
                    label: l10n.openSystemSettings,
                    onPressed: () => open())));
        return; // leave the switch off
      }
      if (!mounted) return;
      // The watcher's meal cards are notifications — the
      // moment to ask, once, after the photo prompt.
      _askNotificationsInContext();
      // The watcher arms fine without a usable key — it just never logs
      // anything. Flipping a switch that silently does nothing needs a
      // sentence, not silence.
      final paused = _autoScanPausedText();
      if (!widget.settings.canAnalyze) {
        final why = widget.settings.isQuotaPaused
            ? l10n.watcherOnQuotaPaused
            : l10n.watcherOnNoKey;
        ScaffoldMessenger.of(context).showSnackBar(messageBar(why));
      } else if (paused != null) {
        ScaffoldMessenger.of(context).showSnackBar(messageBar(paused));
      }
      await widget.photoIntake?.start();
      // A "selected photos" (limited) grant is a TRAP: the watcher can
      // only ever see the photos picked in that one dialog, so a meal
      // shot later is invisible forever — and the toggle used to turn on
      // regardless, silently. Say so, with a path to fix it.
      final lib = widget.photoLibrary;
      final limited = lib != null && !await lib.hasFullAccess();
      _photosLimited = limited; // its notice; setState follows below
      if (limited) {
        if (!mounted) return;
        final canFix =
            widget.openSystemSettings != null || _fixesPhotoAccessInPlace;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            persist: _holdForScreenReader(context, hasAction: canFix),
            duration: _actionSnackBarDuration,
            content: Text(l10n.watcherLimitedAccess),
            action: !canFix
                ? null
                : SnackBarAction(
                    label: l10n.fixAction, onPressed: _fixPhotoAccess)));
      }
    } else {
      // Off is off, whatever becomes of the call to the phone.
      try {
        await widget.photoIntake?.stop();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() => _watcherEnabled = enable);
    await widget.settings.update(watcherEnabled: enable);
    if (!enable) return;
    unawaited(_scanLookbackNow()); // instant feedback on enable
    // The time of the last scan from before it was off is gone now.
    await _probeBackgroundScan();
  }

  /// Scans the lookback window right away, instead of waiting for the next
  /// change event / background run / return to the app: when the watcher
  /// goes on, and when its window gets longer. The user asks for it, so a
  /// scan that rests because the AI service could not answer starts over.
  ///
  /// Before each photo it asks what the catch-ups of the launch and the
  /// return to the app ask (di.dart, app.dart), and reads no bytes for
  /// nothing: the watcher is still on; an analysis can succeed (a key, no
  /// quota pause, no rejected-key/region latch); on an iPhone the app is
  /// open, for nothing is sent from the background; and iCloud Backup does
  /// not hold the photos for a restore. What it leaves is caught up at the
  /// next return to the app, or as that hold ends.
  Future<void> _scanLookbackNow() async {
    final settings = widget.settings;
    final intake = widget.photoIntake;
    final backup = widget.cloudBackup;
    final iPhone = defaultTargetPlatform == TargetPlatform.iOS;
    bool goOn() =>
        settings.watcherEnabled &&
        settings.canAutoAnalyze &&
        (!iPhone || appEngineInForeground()) &&
        !(backup?.holdsCatchUpNow ?? false);
    if (intake == null || !settings.watcherEnabled) return;
    try {
      await settings.endAutoScanRest();
      if (await backup?.holdsCatchUp() ?? false) return;
      if (goOn()) await intake.backfillScan(shouldContinue: goOn);
    } catch (_) {
      // The next return to the app scans the window again.
    }
  }

  /// Android: partial photo access is fixed in place, with Android 14+'s
  /// own reselect dialog (Play push). iOS keeps system settings.
  bool get _fixesPhotoAccessInPlace => fixesPhotoAccessInPlace;

  /// The Fix for photo access that is not full ([fixPhotoAccess]). On
  /// Android the notice then re-reads the access.
  Future<void> _fixPhotoAccess() async {
    await fixPhotoAccess(widget.openSystemSettings);
    if (_fixesPhotoAccessInPlace) await _probePhotoAccess();
  }

  Future<void> _toggleWatchGlasses(bool include) async {
    setState(() => _watchGlasses = include);
    await widget.settings.update(watchGlasses: include);
  }

  Future<void> _toggleSkipNearCopies(bool skip) async {
    setState(() => _skipNearCopies = skip);
    await widget.settings.update(skipNearCopies: skip);
  }

  Future<void> _toggleMealCards(bool show) async {
    setState(() => _mealCards = show);
    await widget.settings.update(mealCards: show);
  }

  /// The 照片会发送给 AI 服务 notice: the AI consent for the current
  /// recipient, then what the camera roll adds; true = Continue.
  Future<bool> _confirmWatcherDisclosure() {
    final l = context.l10n;
    final s = widget.settings;
    final provider = providerDisplayLabel(l, s.provider, s.serverBackend);
    return showAiConsentDialog(context,
        provider: s.provider,
        serverBackend: s.serverBackend,
        serverBaseUrl: s.serverBaseUrl,
        title: l.watcherDisclosureTitle,
        // Shown in the other order (U26): what the camera roll adds leads,
        // and the general text every other consent shows follows it.
        appendix: joinCjkSpaces(mainlandEdition
            ? l.watcherDisclosureBodyMainland(provider, _lookbackDays)
            : l.watcherDisclosureBody(provider, _lookbackDays)),
        leadWithAppendix: true,
        allowLabel: l.watcherDisclosureContinue,
        cancelLabel: l.cancel,
        dialogKey: const Key('watcherDisclosureDialog'),
        cancelKey: const Key('watcherDisclosureCancel'),
        allowKey: const Key('watcherDisclosureContinue'));
  }

  /// Settings' Stop sharing row: withdraws the AI consent for the current
  /// recipient, turns Watch Camera Roll off through the same path as its
  /// switch and, when its lookups go to that recipient, the restaurant
  /// assist through the same path as its mode row (pending lookups
  /// dropped, its consent forgotten), so nothing more is sent until the
  /// user allows it again (App Store 5.1.1(ii): consent can be withdrawn).
  Future<void> _stopSharing() async {
    final l = context.l10n;
    final s = widget.settings;
    String provider() => providerDisplayLabel(l, s.provider, s.serverBackend);
    // Restaurant lookups to this same recipient stop with it
    // (docs/RELEASING.md): the dialog says so when it turns them off.
    final lookupsToo = restaurantAssistStopFor(
            s, widget.restaurantAssist, currentAiConsentRoute(s))
        .turnOff;
    final stop = await showDialog<bool>(
      context: context,
      // It names the recipient in use for as long as it is open, as that is
      // the one stopped below: the App Store's answer can put another
      // service in use meanwhile (AppSettings.setMainlandStore).
      builder: (ctx) => ListenableBuilder(
        listenable: s.changes,
        builder: (ctx, _) => appAlertDialog(
          key: const Key('aiStopSharingDialog'),
          title: Text(joinCjkSpaces(ctx.l10n.aiStopSharingTitle(provider()))),
          // The Play build has no Watch Camera Roll to turn off: the same
          // words without it (core/app_channel.dart).
          content: SingleChildScrollView(
              child: Text(joinCjkSpaces(
                  switch ((lookupsToo, photoLibraryInBuild)) {
            (true, true) => ctx.l10n.aiStopSharingBodyWithLookups(provider()),
            (false, true) => ctx.l10n.aiStopSharingBody(provider()),
            (true, false) =>
              ctx.l10n.aiStopSharingBodyWithLookupsPlay(provider()),
            (false, false) => ctx.l10n.aiStopSharingBodyPlay(provider()),
          }))),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(ctx.l10n.cancel)),
            FilledButton(
                key: const Key('aiStopSharingConfirm'),
                style: AppButtonStyles.destructive(ctx),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(ctx.l10n.aiStopSharingConfirm)),
          ],
        ),
      ),
    );
    if (stop != true || !mounted) return;
    // The assist first, in ONE settings write: no lookup reads the AI
    // consent, so its own mode and consent are what stop them, and this
    // row stays for a retry until the assist is off (Watch Camera Roll is
    // switched off after the AI consent, as before).
    final route = currentAiConsentRoute(s);
    final stopped = provider();
    final assist =
        await stopRestaurantAssistFor(s, widget.restaurantAssist, route);
    await s.setAiConsent(route, granted: false);
    if (_watcherEnabled || s.watcherEnabled) await _toggleWatcher(false);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(joinCjkSpaces(assist.turnOff
            ? l.aiStopSharingDoneWithLookups(stopped)
            : l.aiStopSharingDone(stopped)))));
  }

  Future<void> _pickReportTime() async {
    final parts = _reportTime.split(':');
    final initial = TimeOfDay(
      hour: int.tryParse(parts.first) ?? 21,
      minute: parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0,
    );
    final picked =
        await showAppTimePicker(
            context: context,
            initialTime: initial,
            title: context.l10n.settingsRowReportTime);
    if (picked == null || !mounted) return;
    final formatted = '${picked.hour.toString().padLeft(2, '0')}:'
        '${picked.minute.toString().padLeft(2, '0')}';
    setState(() => _reportTime = formatted);
    await widget.settings.update(reportTime: formatted);
    await _probeNextSummary(); // the store re-armed the card for the new slot
  }

  /// The off switch for the nightly card (friend-cohort finding
  /// 2026-10-10): before it, the only way to stop the summary was muting
  /// the whole notification channel, which silenced meal cards too — and
  /// this screen then painted that choice as a fault.
  Future<void> _toggleSummary(bool enable) async {
    setState(() => _summaryEnabled = enable);
    await widget.settings.update(summaryEnabled: enable);
    if (!enable) return;
    // The summary is a notification — the moment to ask.
    _askNotificationsInContext();
    await _probeNextSummary(); // the store re-armed the card
  }

  @override
  Widget build(BuildContext context) {
    _setClock();
    final theme = Theme.of(context);
    // Apple grouped anatomy (2026-08-02 restructure): inset sections on a
    // grouped background, disclosure to subpages, footers as helper text.
    // Section builders keep features findable — the wall is gone.
    return Container(
      color: pageColor(context),
      child: CustomScrollView(
        slivers: [
          appLargeTitleBar(context, title: context.l10n.tabSettings),
          SliverList.list(key: _listKey, children: [
            ..._aiSection(theme),
            // Before the long Photos group: with the key above it, on the
            // first screen of what people come here for.
            ..._reportSection(theme),
            ..._photoSection(theme),
            DataSection(
                dao: widget.dao,
                onOpenPrivacyPolicy: _openPrivacyPolicy,
                privacyPolicyUrl: privacyPolicyUri,
                backup: widget.cloudBackup,
                platform: defaultTargetPlatform == TargetPlatform.android
                    ? 'android'
                    : 'ios',
                androidBackupNote: widget.androidBackupNote,
                onImported: widget.onImported),
            ..._languageSection(theme),
            AboutSection(
                onOpenPage: (page) =>
                    _openPage(page, context.l10n.pageOpenFailed)),
            const SizedBox(height: 32),
          ]),
        ],
      ),
    );
  }

  /// The first-run card: what to do first, and a tap that goes there
  /// ([_openFirstKey]). Without a button the card was a paragraph pointing at
  /// a row below it.
  Widget _firstRunCard(ThemeData theme) {
    final colors = context.colors;
    final title = Text(context.l10n.settingsWelcomeTitle,
        style: theme.textTheme.titleMedium?.copyWith(color: colors.label));
    // The mainland edition has one AI service, so nothing to choose; the
    // Play build has no Watch Camera Roll to turn on.
    final body = Text(
        mainlandEdition
            ? context.l10n.settingsWelcomeBodyMainland
            : photoLibraryInBuild
                ? context.l10n.settingsWelcomeBody
                : context.l10n.settingsWelcomeBodyPlay,
        style: theme.textTheme.bodyMedium
            ?.copyWith(color: colors.secondaryLabel));
    final chevron = ExcludeSemantics(
        child: Icon(Icons.chevron_right_rounded,
            size: 20, color: colors.tertiaryLabel));
    // At accessibility sizes the badge and chevron would leave the text a
    // sliver of the width: the text takes the whole card instead.
    final content = isLargeText(context)
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [title, const SizedBox(height: AppSpace.s4), body],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                      color: colors.accentSoft, shape: BoxShape.circle),
                  child: Icon(Icons.auto_awesome_rounded,
                      size: 22, color: colors.accent),
                ),
              ),
              const SizedBox(width: AppSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [title, const SizedBox(height: AppSpace.s4), body],
                ),
              ),
              const SizedBox(width: AppSpace.s8),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: chevron,
              ),
            ],
          );
    return GroupedCard(
      key: const Key('firstRunCard'),
      margin: const EdgeInsets.fromLTRB(
          kGroupInset, AppSpace.s16, kGroupInset, 0),
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      onTap: _openFirstKey,
      child: content,
    );
  }

  /// The page the first key goes into, straight from the first-run card: AI
  /// Provider in between only asked which kind of connection it is, and who
  /// has the user's own server chosen already goes there still. The mainland
  /// edition's card names the steps on that page.
  Future<void> _openFirstKey() async {
    if (mainlandEdition || widget.settings.provider == 'server') {
      return _openProviderPage();
    }
    final works = await _openKeyPage();
    if (mounted && works == true) widget.onFirstKeyWorks?.call();
  }

  Future<bool?> _openKeyPage() => _openAiPage<bool>(ApiKeyProviderPage(
      settings: widget.settings,
      analyzer: widget.analyzer,
      openUrl: widget.openUrl));

  Future<void> _openServerPage() => _openAiPage<void>(SubscriptionProviderPage(
      settings: widget.settings,
      startClaudeAuth: widget.startClaudeAuth,
      completeClaudeAuth: widget.completeClaudeAuth,
      serverLoginState: widget.serverLoginState,
      openUrl: widget.openUrl));

  Future<void> _openProviderPage() => _openAiPage<void>(ProviderSettingsPage(
        settings: widget.settings,
        analyzer: widget.analyzer,
        startClaudeAuth: widget.startClaudeAuth,
        completeClaudeAuth: widget.completeClaudeAuth,
        serverLoginState: widget.serverLoginState,
        openUrl: widget.openUrl,
        dao: widget.dao,
        restaurantAssist: widget.restaurantAssist,
      ));

  /// Opens [page], where another AI service can be chosen, and returns what
  /// it was closed with. The first-run card and the AI Provider row both go
  /// through here: the card's own way had no question on the way back.
  Future<T?> _openAiPage<T>(Widget page) async {
    // Who a restaurant lookup would reach before the visit: a new provider
    // or server pauses the assist until the user agrees to it (design R7a).
    // Read from the assist itself, not its group's state: the list builds
    // that group lazily, and at large text sizes it is not built up here.
    final assist = widget.restaurantAssist;
    final stampBefore =
        assist == null ? null : restaurantLookupSupport(assist).recipientStamp;
    final result = await Navigator.of(context)
        .push<T>(MaterialPageRoute<T>(builder: (_) => page));
    if (!mounted) return result;
    // The provider label; the card hides once a key is set.
    setState(() {});
    widget.onProviderPageClosed?.call();
    if (assist == null || stampBefore == null) return result;
    await promptIfRestaurantRecipientChanged(context,
        settings: widget.settings, controls: assist, stampBefore: stampBefore);
    if (mounted) setState(() {}); // the group's paused row, if answered
    return result;
  }

  /// One row of STATE (Apple progressive disclosure): choosing and
  /// configuring the provider lives on its own page.
  List<Widget> _aiSection(ThemeData theme) => [
        // First-run: the shell deliberately lands a key-less install here.
        // Everything a mainland user needs to know is one tap away on the
        // provider page; this card just points there.
        if (widget.settings.apiKey.trim().isEmpty) _firstRunCard(theme),
        GroupedSection(
          header: context.l10n.settingsSectionAi,
          // Where nothing logs a photo on its own, nothing keeps one for
          // later or retries it: the Play build (core/app_channel.dart),
          // and Watch Camera Roll off (hunt 2026-12-12). Its words say to
          // add the photo again.
          footer: !widget.settings.isQuotaPaused
              ? context.l10n.settingsAiFooter
              : photoLibraryInBuild && widget.settings.watcherEnabled
                  ? context.l10n.settingsAiFooterPaused
                  : context.l10n.settingsAiFooterPausedPlay,
          children: [
            GroupedRow(
              key: const Key('aiProviderRow'),
              icon: Icons.auto_awesome,
              iconColor: theme.colorScheme.primary,
              title: context.l10n.settingsRowAiProvider,
              value: aiKeyMissing(widget.settings)
                  ? context.l10n.profileNotSet
                  : providerDisplayLabel(context.l10n,
                      widget.settings.provider, widget.settings.serverBackend),
              onTap: _openProviderPage,
            ),
            // Only while the current recipient is allowed: withdrawing a
            // consent that was never given would be a dead row.
            if (widget.settings
                .hasAiConsent(currentAiConsentRoute(widget.settings)))
              GroupedRow(
                key: const Key('aiStopSharingRow'),
                icon: Icons.block,
                iconColor: theme.colorScheme.error,
                title: joinCjkSpaces(context.l10n.aiStopSharingRow(
                    providerDisplayLabel(
                        context.l10n,
                        widget.settings.provider,
                        widget.settings.serverBackend))),
                showChevron: false,
                onTap: _stopSharing,
              ),
            _dietaryProfileRow(theme),
            // Not in the mainland edition: the lookups are other services'.
            if (widget.restaurantAssist case final assist?
                when !mainlandEdition)
              _restaurantRow(theme, assist),
          ],
        ),
  ];

  /// The Photos footer: who gets the photos and, while Watch Camera Roll is
  /// on, when they are checked. What is wrong stands in the group itself
  /// ([_photosNotice], [_backgroundScanNotice]), and how iOS hands out
  /// background time on the Background scan page.
  String _photosFooter() {
    final l10n = context.l10n;
    final s = widget.settings;
    final provider = providerDisplayLabel(l10n, s.provider, s.serverBackend);
    final android = defaultTargetPlatform == TargetPlatform.android;
    final text = joinCjkSpaces(!_watcherEnabled
        ? l10n.settingsPhotosFooterOff(provider, _lookbackDays)
        // With the phone's own switch for it off, there is no background
        // check to promise.
        : _backgroundRefreshOff
            ? l10n.settingsPhotosFooterOnOpen(provider)
            : android
                ? l10n.settingsPhotosFooterOnAndroid(provider)
                : l10n.settingsPhotosFooterOnIos(provider));
    // Android: why Meta glasses photos starts off there (owner decision 8,
    // AppSettings.defaultWatchGlasses): no food check on the phone.
    return [
      text,
      // What the near-copy switch does: its name alone does not say which
      // photos are left out.
      if (_watcherEnabled && _skipNearCopies) l10n.settingsNearCopiesFooter,
      if (android) l10n.watchGlassesAndroidNote,
    ].join('\n');
  }

  /// What keeps Watch Camera Roll from logging, right under its switch: one
  /// thing at a time, the one to fix first, with the button that leads to
  /// the fix. Null while nothing does.
  Widget? _photosNotice(ThemeData theme) {
    if (!_watcherEnabled) return null;
    final l10n = context.l10n;
    // Not full access: the switch is on, but photos taken from now on are
    // outside what the app may read, so they are never logged. Android asks
    // again in place; iOS leads to the Settings app.
    if (_photosLimited) {
      final canFix =
          _fixesPhotoAccessInPlace || widget.openSystemSettings != null;
      return _noticeRow(
        theme,
        icon: Icons.no_photography_outlined,
        text: _fixesPhotoAccessInPlace
            ? l10n.watcherLimitedFooter
            : l10n.watcherLimitedFooterIos,
        textKey: const Key('photosLimitedNotice'),
        buttonKey: const Key('photosAllowAllLink'),
        buttonLabel: _fixesPhotoAccessInPlace
            ? l10n.watcherAllowAllPhotos
            : l10n.openSystemSettings,
        onPressed: canFix ? _fixPhotoAccess : null,
      );
    }
    // A rejected key, a blocked region … latched the automatic scan (perhaps
    // in a background run, which has no snackbar): without this line the
    // scan just stops, silently, for up to a day. A used-up limit or a busy
    // service only waits: nothing to fix, so neither red nor a button.
    final paused = _autoScanPausedText();
    final text = paused ?? _autoScanRestingText();
    if (text == null) return null;
    final fix = paused == null
        ? AutoScanFix.none
        : autoScanPausedFix(widget.settings);
    // Straight to the key or the server's address when that is what was
    // refused: AI Provider in between only asked which of the two it is.
    final connection =
        fix == AutoScanFix.provider && autoScanFixIsConnection(widget.settings);
    final ownServer = widget.settings.provider == 'server' && !mainlandEdition;
    return _noticeRow(
      theme,
      icon: fix == AutoScanFix.none
          ? Icons.hourglass_empty_rounded
          : Icons.pause_circle_outline,
      text: text,
      textKey: const Key('photosPausedNotice'),
      warning: fix != AutoScanFix.none,
      buttonKey: const Key('photosPausedFix'),
      buttonLabel: fix == AutoScanFix.dietaryProfile
          ? l10n.settingsRowDietaryProfile
          : !connection
              ? l10n.settingsRowAiProvider
              : ownServer
                  ? l10n.typeSubscription
                  : l10n.typeApiKey,
      onPressed: switch (fix) {
        AutoScanFix.none => null,
        AutoScanFix.dietaryProfile => _openProfilePage,
        AutoScanFix.provider => !connection
            ? _openProviderPage
            : ownServer
                ? _openServerPage
                : _openKeyPage,
      },
    );
  }

  /// Why the Background scan row above it is red. Not over the Off remedy,
  /// whose row says what to do already.
  Widget? _backgroundScanNotice(ThemeData theme) {
    if (!_showBackgroundScanRow || _backgroundRefreshOff) return null;
    final l10n = context.l10n;
    // iOS holds no request for the next background scan (it refused the
    // last one): until it takes one, no background scan can run, and the
    // row's time would only say when the last one did (2026-11-28). Said
    // with what the app does about it and what still works.
    if (_backgroundNotScheduled) {
      return _noticeRow(theme,
          icon: Icons.info_outline,
          text: backgroundNotScheduledLine(l10n, _backgroundSchedule?.refusal),
          warning: false);
    }
    // Android: no scan has started for a day. In place of the line below,
    // which only says to open the app.
    if (_backgroundHeldSince case final since?) {
      return _noticeRow(
        theme,
        icon: Icons.battery_alert_outlined,
        text: l10n.backgroundScanHeldBack(
            AppFormats.shortDate(context, isoDate(since))),
        buttonKey: const Key('backgroundHeldOpenSettings'),
        buttonLabel: l10n.openSystemSettings,
        onPressed: widget.openSystemSettings,
      );
    }
    // The runs keep starting but log nothing (backgroundScanLooksStuck):
    // the launch time alone looked healthy through the Oct 11 and Oct 15
    // stalls.
    return _backgroundStuck
        ? _noticeRow(theme,
            icon: Icons.info_outline,
            text: l10n.backgroundScanStuck,
            warning: false)
        : null;
  }

  /// Whether the 后台扫描 row shows: only while
  /// Watch Camera Roll is on. On iOS (U21) the background job still
  /// records its launches with it off, so a fresh install showed 'Not run
  /// yet', a time, or a red 'Off' for a scan it does not want — each read
  /// as a fault. On Android (review 171, C8) no job runs with it off. The
  /// battery 'Restricted' remedy for the summary, whose alarm it blocks
  /// too, is the report section's ([_summaryRestricted]).
  bool get _showBackgroundScanRow =>
      widget.lastBackgroundScan != null && _watcherEnabled;

  /// Android: the summary is on and the battery setting is 'Restricted',
  /// under which Android fires none of the app's alarms — the summary's
  /// own included (os_summary.dart). iOS cards need no background refresh.
  bool get _summaryRestricted =>
      _summaryEnabled &&
      _backgroundRefreshOff &&
      defaultTargetPlatform == TargetPlatform.android;

  /// Why the automatic scan sends nothing until something changes; null
  /// when nothing holds it.
  String? _autoScanPausedText() =>
      autoScanPausedText(context.l10n, widget.settings);

  /// The AI service could not answer about a few photos in a row, and the
  /// scan rests (services/photo/scan_wait.dart): why, and when it looks
  /// again.
  String? _autoScanRestingText() {
    final kind = widget.settings.autoScanRestKind;
    final until = widget.settings.autoScanRestUntil;
    if (kind == null || until == null) return null;
    final l10n = context.l10n;
    final reason = retryReason(
        l10n,
        PhotoOutcome(PhotoOutcomeKind.failed, '',
            retryable: true, errorKind: kind));
    return l10n.autoScanWaiting(
        reason ?? l10n.reasonServerFailed, dayTimeLabel(l10n, until));
  }

  /// Camera-roll watching, coverage audit, backfill window. The Google Play
  /// build never reads the photo library (core/app_channel.dart): the whole
  /// group is left out there, Watch Camera Roll, the Meta glasses switch
  /// that rides on its scans, the window, the background row and Photo
  /// Coverage alike.
  List<Widget> _photoSection(ThemeData theme) => [
        if (photoLibraryInBuild) ..._photoGroup(theme),
      ];

  List<Widget> _photoGroup(ThemeData theme) => [
        GroupedSection(
          header: context.l10n.settingsSectionPhotos,
          footer: _photosFooter(),
          children: [
            GroupedToggleRow(
              key: _watchRowKey,
              switchKey: const Key('watcherToggle'),
              icon: Icons.photo_camera_outlined,
              iconColor: theme.colorScheme.primary,
              title: context.l10n.settingsRowWatch,
              value: _watcherEnabled,
              onChanged: (v) => _toggleWatcher(v),
            ),
            ?_photosNotice(theme),
            GroupedRow(
              icon: Icons.history,
              iconColor: theme.colorScheme.tertiary,
              title: context.l10n.settingsRowLookback,
              value: context.l10n.lookbackDays(_lookbackDays),
              onTap: _pickLookback,
            ),
            // The OS's last background launch — on iOS the only visible
            // proof that Background App Refresh runs for this app at all.
            if (_showBackgroundScanRow)
              GroupedRow(
                key: const Key('backgroundScanRow'),
                icon: Icons.update,
                // Stuck only while the watcher is on, like its line below.
                iconColor: _backgroundRefreshOff ||
                        _backgroundNotScheduled ||
                        _backgroundHeldSince != null ||
                        (_watcherEnabled && _backgroundStuck)
                    ? theme.colorScheme.error
                    : theme.colorScheme.secondary,
                title: context.l10n.settingsRowBackgroundScan,
                // Off in iOS settings beats any timestamp: nothing can be
                // scheduled until the user turns it back on. A bare 'Off'
                // (the red badge and chevron lead to the remedy): 'Off in
                // Settings' cut the English title to 'Background sc…'
                // (loop find 2026-10-08, test/ui/row_fit_layout_test.dart).
                // Android's 电池 › 受限 (App battery usage › Restricted)
                // parks the periodic job for days, and until 2026-10-10
                // the row showed 尚未运行 / a frozen time with no hint; the
                // chevron now lands on App info, where that switch is one
                // tap away.
                // iOS holds no request for the next scan: that beats the
                // last run's time too, which says nothing about the next
                // one (the line below says why and what happens now).
                value: _backgroundRefreshOff
                    ? _backgroundOffLabel()
                    : _backgroundNotScheduled
                        ? context.l10n.backgroundScanNotScheduled
                        : _lastBackgroundProbed
                            ? _lastBackgroundLabel(_lastBackgroundScan)
                            : '…',
                // What stops the scans first; else what they did.
                onTap: _backgroundFixInSettings
                    ? () => widget.openSystemSettings!()
                    : _openBackgroundScans,
              ),
            // Under the row it explains, and only when nothing above it is
            // the first thing to fix.
            if (_photosNotice(theme) == null) ?_backgroundScanNotice(theme),
            // The cards those meals come with. Not while nothing logs on
            // its own: there are none.
            if (_watcherEnabled)
              GroupedToggleRow(
                key: const Key('mealCardsRow'),
                switchKey: const Key('mealCardsToggle'),
                icon: Icons.notifications_none_outlined,
                iconColor: theme.colorScheme.primary,
                title: context.l10n.settingsRowMealCards,
                value: _mealCards,
                onChanged: (v) => _toggleMealCards(v),
              ),
            // With the summary on, its own notice says it.
            if (_watcherEnabled &&
                _mealCards &&
                _notificationsOff &&
                !_summaryEnabled)
              _notificationsOffRow(theme,
                  off: context.l10n.mealCardsOffHint,
                  allow: context.l10n.mealCardsAllowHint,
                  hintKey: const Key('mealCardsOffHint'),
                  buttonKey: const Key('mealCardsOffOpenSettings')),
            // The near-copy rule (core/near_copy.dart, 2026-11-30): an
            // automatic photo that looks the same as one taken within
            // minutes of it, which already has a verdict, is neither sent
            // nor logged; Edit meal shows it under that meal. On by
            // default; off, every photo is sent as before. Only the watcher
            // reads it, so it comes with it.
            if (_watcherEnabled)
              GroupedToggleRow(
                key: const Key('skipNearCopiesRow'),
                switchKey: const Key('skipNearCopiesToggle'),
                icon: Icons.filter_none_outlined,
                iconColor: theme.colorScheme.primary,
                title: context.l10n.settingsRowSkipNearCopies,
                value: _skipNearCopies,
                onChanged: (v) => _toggleSkipNearCopies(v),
              ),
            // Design G3: photos recognized as taken with Meta glasses. Off,
            // the automatic scan does not offer them at all; on, an iPhone
            // checks each one for food on the phone before anything is
            // sent (docs/PRIVACY.md). On by default on iPhone, off on
            // Android, which has no such check (AppSettings.
            // defaultWatchGlasses; the footer's last line says why).
            GroupedToggleRow(
              key: const Key('watchGlassesRow'),
              switchKey: const Key('watchGlassesToggle'),
              icon: Icons.visibility_outlined,
              iconColor: theme.colorScheme.secondary,
              title: mainlandEdition
                  ? context.l10n.settingsRowWatchGlassesMainland
                  : context.l10n.settingsRowWatchGlasses,
              value: _watchGlasses,
              onChanged: (v) => _toggleWatchGlasses(v),
            ),
            if (widget.coverage != null && widget.processPhoto != null)
              GroupedRow(
                key: const Key('coverageCheckTile'),
                icon: Icons.fact_check_outlined,
                iconColor: theme.colorScheme.secondary,
                title: context.l10n.settingsRowCoverage,
                subtitle: Text(context.l10n.settingsRowCoverageHint),
                onTap: () => Navigator.of(context).push(photoCoverageRoute(
                  auditor: widget.coverage!,
                  processPhoto: widget.processPhoto!,
                  requestPhotoPermission: widget.requestPhotoPermission,
                  settings: widget.settings,
                  dao: widget.dao,
                  lookbackDays: _lookbackDays,
                  library: widget.photoLibrary,
                  keepAlive: widget.analysisKeepAlive,
                  openMeal: widget.openMeal,
                )),
              ),
          ],
        ),
  ];

  /// What the background scans did and why they left a photo for later,
  /// where the row says only when the last one ran. Read from this phone,
  /// so it asks for no permission.
  void _openBackgroundScans() => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => const BackgroundScanPage()));

  /// Apple's compact-value pattern: the row shows the state; a sheet
  /// adjusts it (the old always-visible slider gave a rarely-touched
  /// setting permanent screen space).
  ///
  /// While the watcher is on, the sheet says before Set what more days
  /// send and to whom, and Set then scans the longer window at once
  /// ([_scanLookbackNow]). With the watcher off nothing is scanned or sent.
  Future<void> _pickLookback() async {
    const minDays = 1, maxDays = 30; // spec §6.4 clamp 1–30
    final settings = widget.settings;
    final l = context.l10n;
    var days = _lookbackDays;
    final picked = await showGroupedSheet<int>(
      context,
      title: l.lookbackSheetTitle,
      subtitle: [
        l.lookbackSheetHint,
        if (settings.watcherEnabled)
          joinCjkSpaces(l.lookbackSheetHintSends(providerDisplayLabel(
              l, settings.provider, settings.serverBackend))),
      ].join('\n'),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GroupedCard(
              padding: const EdgeInsets.fromLTRB(AppSpace.rowH, AppSpace.s12,
                  AppSpace.rowH, AppSpace.s4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The Cupertino slider has no value bubble: the count
                  // is spelled out above it.
                  Text(ctx.l10n.lookbackDays(days),
                      key: const Key('lookbackValue'),
                      style: ctx.nums.value.copyWith(color: ctx.colors.label)),
                  // Read as the setting and its days: on its own the slider
                  // said '21%' with no name on an iPhone (the Cupertino
                  // slider has no semantic formatter) and '7' on Android.
                  // A screen reader's swipe up / down moves it a day.
                  Semantics(
                    container: true,
                    excludeSemantics: true,
                    slider: true,
                    label: ctx.l10n.settingsRowLookback,
                    value: ctx.l10n.lookbackDays(days),
                    increasedValue: days < maxDays
                        ? ctx.l10n.lookbackDays(days + 1)
                        : null,
                    decreasedValue: days > minDays
                        ? ctx.l10n.lookbackDays(days - 1)
                        : null,
                    onIncrease:
                        days < maxDays ? () => setSheet(() => days++) : null,
                    onDecrease:
                        days > minDays ? () => setSheet(() => days--) : null,
                    child: Slider.adaptive(
                      key: const Key('lookbackSlider'),
                      value: days.toDouble(),
                      min: minDays.toDouble(),
                      max: maxDays.toDouble(),
                      divisions: maxDays - minDays,
                      label: '$days',
                      onChanged: (v) => setSheet(() => days = v.round()),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  kGroupInset, AppSpace.s20, kGroupInset, 0),
              child: FilledButton(
                key: const Key('lookbackSetButton'),
                onPressed: () => Navigator.pop(ctx, days),
                child: Text(ctx.l10n.lookbackSet(days)),
              ),
            ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final before = settings.lookbackDays;
    setState(() => _lookbackDays = picked);
    await settings.update(lookbackDays: picked);
    if (picked > before) unawaited(_scanLookbackNow());
  }

  /// Daily summary on/off, its time, the goal.
  List<Widget> _reportSection(ThemeData theme) => [
        GroupedSection(
          footer: _summaryEnabled
              ? _reportFooter()
              : context.l10n.summaryOffFooter,
          children: [
            GroupedToggleRow(
              switchKey: const Key('summaryToggle'),
              icon: Icons.notifications_outlined,
              iconColor: theme.colorScheme.primary,
              title: context.l10n.settingsRowDailySummary,
              value: _summaryEnabled,
              onChanged: (v) => _toggleSummary(v),
            ),
            // Off is a choice, not a fault: the slot, the armed-slot row
            // and the notifications-off remedy all describe a delivery the
            // user just declined, so they hide with it.
            if (_summaryEnabled) ...[
              GroupedRow(
                key: const Key('reportTimeTile'),
                icon: Icons.schedule,
                iconColor: theme.colorScheme.primary,
                title: context.l10n.settingsRowReportTime,
                // Display only: stored as 'HH:mm'. English follows the
                // phone's 24-Hour Time switch ('9:00 PM').
                value: AppFormats.hm(context, _reportTime),
                onTap: _pickReportTime,
              ),
              if (_notificationsOff)
                _notificationsOffRow(theme,
                    off: context.l10n.notificationsOffHint,
                    allow: context.l10n.notificationsAllowHint,
                    hintKey: const Key('notificationsOffHint'),
                    buttonKey: const Key('notificationsOffOpenSettings')),
              if (_summaryRestricted)
                _summaryWarningRow(
                  theme,
                  icon: Icons.battery_alert_outlined,
                  hint: context.l10n.summaryBatteryRestrictedHint,
                  hintKey: const Key('summaryRestrictedHint'),
                  buttonKey: const Key('summaryRestrictedOpenSettings'),
                ),
              // A time under 'can't be delivered' would say it comes.
              if (widget.nextSummaryAt != null && !_notificationsOff)
                GroupedRow(
                  key: const Key('nextSummaryRow'),
                  icon: Icons.notifications_active_outlined,
                  iconColor: _nextSummaryProbed &&
                          _nextSummary == null &&
                          !_summaryWaitsForMeal
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
                  title: context.l10n.settingsRowNextSummary,
                  value:
                      _nextSummaryProbed ? _nextSummaryLabel(_nextSummary) : '…',
                  showChevron: false,
                ),
            ],
            // Only the summary reads the goal: it goes and comes with it.
            if (_summaryEnabled)
              GroupedRow(
                key: const Key('calorieGoalTile'),
                icon: Icons.flag_outlined,
                iconColor: theme.colorScheme.secondary,
                title: context.l10n.settingsRowGoal,
                value: widget.settings.calorieGoal > 0
                    ? context.l10n
                        .kcalAmount(formatKcal(widget.settings.calorieGoal))
                    : context.l10n.goalNotSet,
                onTap: _pickCalorieGoal,
              ),
          ],
        ),
  ];

  /// Shown only when the OS reports notifications OFF: without this the
  /// daily summary (or a meal's card) simply never arrives and nothing on
  /// the phone says why.
  ///
  /// Until the app has asked for the permission the line is grey, in the
  /// words of [allow] (a new iPhone reports OFF too, and its user has
  /// refused nothing), and the button asks (a dialog, once); after, or when
  /// no dialog comes, it opens the app's notification settings, where a
  /// denial is undone — App info on an older native Android build, the
  /// app's page in Settings on iOS ([fixNotificationsOff]).
  Widget _notificationsOffRow(
    ThemeData theme, {
    required String off,
    required String allow,
    required Key hintKey,
    required Key buttonKey,
  }) =>
      _summaryWarningRow(
        theme,
        icon: _notificationsAsked
            ? Icons.notifications_off_outlined
            : Icons.notifications_none_outlined,
        hint: _notificationsAsked ? off : allow,
        hintKey: hintKey,
        warning: _notificationsAsked,
        buttonKey: buttonKey,
        buttonLabel: _notificationsAsked
            ? context.l10n.openSystemSettings
            : context.l10n.notificationsAllowAction,
        onPressed: notificationPermissionInContext
            ? () async {
                await fixNotificationsOff(fallback: widget.openSystemSettings);
                await _probeNotifications();
              }
            : null,
      );

  /// Why the daily summary cannot arrive, in red ([warning]), with the
  /// system-settings button that fixes it.
  Widget _summaryWarningRow(
    ThemeData theme, {
    required IconData icon,
    required String hint,
    required Key hintKey,
    required Key buttonKey,
    bool warning = true,
    String? buttonLabel,
    Future<void> Function()? onPressed,
  }) {
    final open = widget.openSystemSettings;
    return _noticeRow(
      theme,
      icon: icon,
      text: hint,
      textKey: hintKey,
      warning: warning,
      buttonKey: buttonKey,
      buttonLabel: buttonLabel ?? context.l10n.openSystemSettings,
      onPressed: open == null ? null : onPressed ?? open,
    );
  }

  /// A line inside a group about something that is not working: red when the
  /// user has to do something, grey when it goes on by itself. With
  /// [onPressed], the button that leads to the fix.
  Widget _noticeRow(
    ThemeData theme, {
    required IconData icon,
    required String text,
    Key? textKey,
    bool warning = true,
    Key? buttonKey,
    String? buttonLabel,
    Future<void> Function()? onPressed,
  }) {
    final color =
        warning ? context.colors.danger : context.colors.secondaryLabel;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // As a row's badge, it leaves the largest text its whole width.
              if (!isLargeText(context)) ...[
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  text,
                  key: textKey,
                  style: wholeWordStyle(context, text,
                      theme.textTheme.bodySmall?.copyWith(color: color),
                      width: MediaQuery.sizeOf(context).width -
                          2 * (kGroupInset + 16)),
                ),
              ),
            ],
          ),
          if (onPressed != null) ...[
            const SizedBox(height: 8),
            FilledButton.tonal(
              key: buttonKey,
              onPressed: () => onPressed(),
              // Above this, 'notifications' is wider than the button and
              // broke inside the word.
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 2.0,
                child: Text(buttonLabel ?? context.l10n.openSystemSettings),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// The daily goal the coach notification measures against; empty clears
  /// it and the summary falls back to the typical-day median.
  Future<void> _pickCalorieGoal() async {
    final saved = await showDialog<int>(
      context: context,
      builder: (_) =>
          _CalorieGoalDialog(initialGoal: widget.settings.calorieGoal),
    );
    if (saved == null || !mounted) return;
    await widget.settings.update(calorieGoal: saved);
    if (mounted) setState(() {});
  }

  /// Dietary profile appended to the photo prompt (§1.3): with the AI
  /// provider, as only the AI reads it.
  Widget _dietaryProfileRow(ThemeData theme) => GroupedRow(
        key: const Key('dietaryProfileRow'),
        icon: Icons.person_outline,
        iconColor: theme.colorScheme.secondary,
        title: context.l10n.settingsRowDietaryProfile,
        value: widget.settings.dietaryProfile.trim().isEmpty
            ? context.l10n.profileNotSet
            : context.l10n.profileSet,
        onTap: _openProfilePage,
      );

  Future<void> _openProfilePage() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProfileSettingsPage(settings: widget.settings),
    ));
    if (mounted) setState(() {}); // Set/Not set refresh
  }

  /// Restaurant nutrition's state; its switches are a page of their own
  /// ([RestaurantAssistPage]).
  Widget _restaurantRow(ThemeData theme, RestaurantAssistControls controls) {
    final l = context.l10n;
    final paused = restaurantAssistPaused(l, widget.settings, controls);
    return GroupedRow(
      key: const Key('restaurantRow'),
      icon: Icons.restaurant_outlined,
      iconColor:
          paused ? theme.colorScheme.error : theme.colorScheme.tertiary,
      title: l.settingsSectionRestaurant,
      value: paused
          ? l.restaurantRowPaused
          : restaurantAssistUnavailable(l, widget.settings, controls)
              ? l.restaurantRowUnavailable
              : restaurantModeLabel(l, widget.settings.restaurantAssist),
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => RestaurantAssistPage(
              settings: widget.settings, controls: controls),
        ));
        if (mounted) setState(() {}); // the mode, or 'Paused' answered
      },
    );
  }

  String _languageLabel(BuildContext context) =>
      switch (widget.settings.appLanguage) {
        'en' => 'English',
        'zh' => '中文',
        _ => context.l10n.languageSystem,
      };

  Future<void> _pickLanguage() async {
    final picked = await showChoiceSheet(
      context,
      title: context.l10n.languageSheetTitle,
      keyPrefix: 'language',
      current: widget.settings.appLanguage,
      options: [
        ('system', context.l10n.languageSystem),
        ('en', 'English'),
        ('zh', '中文'),
      ],
    );
    if (picked == null || !mounted) return;
    await widget.settings.update(appLanguage: picked);
    if (mounted) setState(() {});
  }

  List<Widget> _languageSection(ThemeData theme) => [
        GroupedSection(
          // The Units row rides the language section and only exists in
          // the ENGLISH UI: the Chinese UI is always metric (user
          // decision 2026-08-03), so offering the choice there would be
          // a lie — the zh screens ignore it.
          footer: _showUnitsRow ? context.l10n.unitsFooter : null,
          children: [
            GroupedRow(
              key: const Key('languageRow'),
              icon: Icons.translate,
              iconColor: theme.colorScheme.tertiary,
              title: context.l10n.settingsRowLanguage,
              value: _languageLabel(context),
              onTap: _pickLanguage,
            ),
            if (_showUnitsRow)
              GroupedRow(
                key: const Key('unitsRow'),
                icon: Icons.straighten,
                iconColor: theme.colorScheme.secondary,
                title: context.l10n.settingsRowUnits,
                value: widget.settings.units == 'imperial'
                    ? context.l10n.unitsImperial
                    : context.l10n.unitsMetric,
                onTap: _pickUnits,
              ),
          ],
        ),
  ];

  bool get _showUnitsRow =>
      Localizations.maybeLocaleOf(context)?.languageCode != 'zh';

  Future<void> _pickUnits() async {
    final picked = await showChoiceSheet(
      context,
      title: context.l10n.unitsSheetTitle,
      keyPrefix: 'units',
      current: widget.settings.units,
      options: [
        ('metric', context.l10n.unitsMetricDetail),
        ('imperial', context.l10n.unitsImperialDetail),
      ],
    );
    if (picked == null || !mounted) return;
    await widget.settings.update(units: picked);
    if (mounted) setState(() {});
  }

  Future<void> _openPrivacyPolicy() =>
      _openPage(privacyPolicyUri, context.l10n.privacyOpenFailed);

  /// Opens [page] in the browser.
  ///
  /// No browser, or the launch was refused: the address itself, in the
  /// words of [failed], keeps the page reachable — and copyable, since a
  /// snackbar's text cannot be selected. It leaves after its duration,
  /// except under VoiceOver.
  Future<void> _openPage(Uri page, String Function(String url) failed) async {
    final open = widget.openUrl ??
        (uri) => launcher.launchUrl(uri,
            mode: launcher.LaunchMode.externalApplication);
    var opened = false;
    try {
      opened = await open(page);
    } catch (_) {}
    if (opened || !mounted) return;
    final address = page.toString();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        persist: _holdForScreenReader(context, hasAction: true),
        duration: _actionSnackBarDuration,
        // Shown decoded: a Chinese heading in it is not '%E4%B8%AD…'.
        content: Text(failed(Uri.decodeFull(address))),
        action: SnackBarAction(
            key: const Key('privacyCopyAction'),
            label: context.l10n.privacyCopyAction,
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: address)))));
  }
}

/// The daily-goal dialog. Save checks the number HERE, with the dialog
/// still open (B19): '2,000' pasted or typed on an Android number pad
/// used to fail int.tryParse and save 0, and anything over the store's
/// cap was stored as 0 too — either way the goal silently read 'Not set'.
/// Now grouping separators are ignored, anything that is not a whole
/// number from 1 to [maxGoal] says so under the field, and only an empty
/// field or Clear goal clears it. Pops the goal (0 = cleared), or null.
class _CalorieGoalDialog extends StatefulWidget {
  const _CalorieGoalDialog({required this.initialGoal});
  final int initialGoal;

  /// What AppSettings.setCalorieGoal stores; above it, it stored 0.
  static const int maxGoal = maxDailyGoalKcal;

  @override
  State<_CalorieGoalDialog> createState() => _CalorieGoalDialogState();
}

class _CalorieGoalDialogState extends State<_CalorieGoalDialog> {
  // Owned by the State: disposed after the dialog's exit animation, never
  // while the closing field still builds with it.
  late final TextEditingController _ctrl = TextEditingController(
      text: widget.initialGoal > 0 ? '${widget.initialGoal}' : '');
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// The goal in the field: 0 for empty, null when it is not a whole
  /// number in range. The digits are read as the number pad types them in
  /// the phone's region, as the meal editor reads them
  /// ([normalizeTypedNumber]): '٢٠٠٠' is 2000 (r171 C19). '٬' is the
  /// Arabic thousands separator.
  static int? parse(String text, int max) {
    final t = normalizeTypedNumber(
        text.trim().replaceAll(RegExp(r'[,，٬\s]'), ''));
    if (t.isEmpty) return 0;
    if (!RegExp(r'^[0-9]+$').hasMatch(t)) return null;
    final n = int.tryParse(t);
    return n == null || n < 1 || n > max ? null : n;
  }

  void _save() {
    final goal = parse(_ctrl.text, _CalorieGoalDialog.maxGoal);
    if (goal == null) {
      setState(() => _error = context.l10n
          .goalInvalid(formatKcal(_CalorieGoalDialog.maxGoal)));
      return;
    }
    Navigator.pop(context, goal);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return appAlertDialog(
      title: Text(l.goalSheetTitle),
      content: TextField(
        key: const Key('calorieGoalField'),
        controller: _ctrl,
        autofocus: true,
        keyboardType: TextInputType.number,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _save(),
        decoration: InputDecoration(
          labelText: l.goalFieldLabel,
          errorText: _error,
          errorMaxLines: 3,
        ),
      ),
      actions: [
        TextButton(
            key: const Key('calorieGoalClear'),
            onPressed: () => Navigator.pop(context, 0),
            child: Text(l.goalClear)),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel)),
        FilledButton(
          key: const Key('calorieGoalSave'),
          onPressed: _save,
          child: Text(l.save),
        ),
      ],
    );
  }
}

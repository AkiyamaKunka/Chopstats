/// The "why doesn't my AI work" page (user request 2026-07-31). One tap
/// runs the staged checks in ui/diagnostics.dart and renders each verdict
/// with the evidence and the user's next move — the debugging session this
/// replaces took an hour of server-log archaeology.
library;

import 'dart:async' show unawaited;
import 'dart:io' show Directory, File, Platform;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart' show getTemporaryDirectory;
import 'package:share_plus/share_plus.dart';

import '../../core/app_channel.dart' show AppChannel;
import '../../services/android_backup_size.dart';
import '../../services/photo/background_runs.dart';
import '../../services/photo/background_schedule.dart';
import '../../services/photo/food_score_survey.dart';
import '../../services/photo/spike_log.dart';
import '../../services/photo/glasses_check.dart'
    show GlassesCheckEntry, readGlassesChecks;
import '../../services/photo/photo_changes.dart'
    show
        LateImportStats,
        PhotoChangeStatus,
        lateImportRescanning,
        lateImportStatsWindow,
        readLateImportStats;
import '../backup_sheets.dart' show backupSizeLabel;
import '../diagnostics.dart';
import '../l10n.dart';
import '../restaurant_assist_controls.dart' show RestaurantLookupsDiagnostics;
import '../theme/tokens.dart' show AppThemeContext;
import '../widgets/grouped.dart' show scrollEndInset;
import '../widgets/small_spinner.dart';

/// How many background runs the page lists (20 are kept).
const int diagBackgroundRunsShown = 5;

class DiagnosticsScreen extends StatefulWidget {
  final ProviderDiagnostics diagnostics;

  /// The background-scan history (background_runs.dart), newest first.
  /// Null reads it from the device (readBackgroundRuns).
  final Future<List<BackgroundRunRecord>> Function()? loadBackgroundRuns;

  /// iOS: what iOS last said about the request for the next background
  /// scan (background_schedule.dart), said above the runs. Null reads it
  /// from the device (lastBackgroundSchedule), which answers nothing on
  /// Android: no line there.
  final Future<BackgroundSchedule?> Function()? loadBackgroundSchedule;

  /// The late-import record (photo_changes.dart, design G1b); null reads
  /// it from the device (readLateImportStats). No record, no section:
  /// Android never writes one.
  final Future<LateImportStats?> Function()? loadLateImports;

  /// The Glasses check record (glasses_check.dart, design G3), newest
  /// first; null reads it from the device (readGlassesChecks).
  final Future<List<GlassesCheckEntry>> Function()? loadGlassesChecks;

  /// The restaurant assist's lookups today and its last decisions (design
  /// R7b; MealAssist). Null: no section (the assist is not built).
  final Future<RestaurantLookupsDiagnostics> Function()? loadRestaurantLookups;

  /// How sure the AI said it was about the last 14 days' photo meals
  /// (confidenceCounts). Null: no section.
  final Future<({int low, int medium, int high, int unknown})> Function()?
      loadConfidence;

  /// The clock for the "in 7 days" count.
  final DateTime Function() now;

  /// What Android's own backup would carry for this app, against its 25 MB
  /// per-app limit (android_backup_size.dart). Null reads it from the
  /// phone on Android; elsewhere there is no section.
  final Future<int?> Function()? loadBackupSize;

  /// Which Android build this is (core/app_channel.dart), said under the
  /// intro. The Google Play build has no background scan and no glasses
  /// intake, so their sections are left out there. Null: not said (the
  /// iPhone, most tests).
  final AppChannel? channel;

  /// SPIKE BUILD ONLY (iPhone): the mealtime reminder taps
  /// (spike_log.dart). Null: no section.
  final Future<List<SpikeEntry>> Function()? loadSpikeLog;

  /// SPIKE BUILD ONLY (iPhone): the food-score survey
  /// (food_score_survey.dart). Null: no section.
  final FoodScoreSurvey? survey;

  /// Shares the survey's CSV ([surveyCsv]); null: SharePlus.
  final Future<void> Function(String csv, String subject)? shareSurvey;

  /// Removes the CSV an earlier share left; null: [removeSharedSurveyCsv].
  final Future<void> Function()? removeSharedSurvey;
  const DiagnosticsScreen(
      {super.key,
      required this.diagnostics,
      this.loadSpikeLog,
      this.survey,
      this.shareSurvey,
      this.removeSharedSurvey,
      this.loadBackgroundRuns,
      this.loadBackgroundSchedule,
      this.loadLateImports,
      this.loadGlassesChecks,
      this.loadRestaurantLookups,
      this.loadConfidence,
      this.loadBackupSize,
      this.channel,
      this.now = DateTime.now});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  final List<DiagResult> _results = [];
  bool _running = false;
  bool _ran = false;
  late final Future<List<BackgroundRunRecord>> _backgroundRuns =
      (widget.loadBackgroundRuns ?? readBackgroundRuns)();
  late final Future<BackgroundSchedule?> _backgroundSchedule =
      _quiet<BackgroundSchedule?>(
          widget.loadBackgroundSchedule ?? lastBackgroundSchedule);
  late final Future<LateImportStats?> _lateImports =
      (widget.loadLateImports ?? readLateImportStats)();
  late final Future<List<GlassesCheckEntry>> _glassesChecks =
      (widget.loadGlassesChecks ?? readGlassesChecks)();
  late final Future<RestaurantLookupsDiagnostics?> _restaurant =
      _quiet(widget.loadRestaurantLookups);
  late final Future<({int low, int medium, int high, int unknown})?>
      _confidence = _quiet(widget.loadConfidence);
  late final Future<int?> _backupSize = _quiet<int?>(widget.loadBackupSize ??
      (Platform.isAndroid ? readAndroidBackupSetBytes : null));
  late final Future<List<SpikeEntry>?> _spikeLog = _quiet(widget.loadSpikeLog);

  /// [load]'s answer, or null when there is no loader or it fails: a
  /// section that cannot be read is left out, never an error page.
  static Future<T?> _quiet<T>(Future<T> Function()? load) async {
    if (load == null) return null;
    try {
      return await load();
    } catch (_) {
      return null;
    }
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _results.clear();
    });
    try {
      await for (final r in widget.diagnostics.run()) {
        if (!mounted) return;
        setState(() => _results.add(r));
      }
    } catch (e) {
      // A stage that throws must not leave a half-finished run wearing the
      // green "Everything works" verdict — that is the exact false
      // reassurance this page exists to prevent.
      if (mounted) {
        final l = context.l10n;
        setState(() => _results.add(DiagResult(
              l.diagStageTestRun,
              DiagStatus.fail,
              l.diagTestRunFailed,
              detail: '$e',
              fix: l.diagFixTestRun,
            )));
      }
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _ran = true;
        });
      }
    }
  }

  /// A check's state as its icon, in the theme's status colours (Material's
  /// green and orange were 2.78:1 and 2.16:1 on the white card), with the
  /// word a screen reader says before the check's name: the colour and the
  /// shape alone told VoiceOver and TalkBack nothing.
  Widget _statusIcon(BuildContext context, DiagStatus s) {
    final c = context.colors;
    final l = context.l10n;
    final (icon, color, label) = switch (s) {
      DiagStatus.pass => (Icons.check_circle, c.success, l.diagStatusPass),
      DiagStatus.warn =>
        (Icons.warning_amber_rounded, c.warning, l.diagStatusWarn),
      DiagStatus.fail => (Icons.error, c.danger, l.diagStatusFail),
    };
    return Icon(icon, size: 20, color: color, semanticLabel: label);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final problems =
        _results.where((r) => r.status != DiagStatus.pass).length;
    return Scaffold(
      appBar: AppBar(title: Text(l.diagTitle)),
      body: ListView(
        // Its last card scrolls clear of a 3-button bar (scrollEndInset).
        padding: EdgeInsets.fromLTRB(16, 16, 16, scrollEndInset(context, 16)),
        children: [
          Text(
            l.diagIntro,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (widget.channel case final channel?) ...[
            const SizedBox(height: 8),
            Text(
              switch (channel) {
                AppChannel.play => l.diagChannelPlay,
                AppChannel.github => l.diagChannelGithub,
              },
              key: const Key('diagChannel'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('runDiagnostics'),
            onPressed: _running ? null : _run,
            icon: _running
                ? const SmallSpinner()
                : const Icon(Icons.play_arrow),
            label: Text(_running
                ? l.diagRunning
                : _ran
                    ? l.diagRunAgain
                    : l.diagRunChecks),
          ),
          if (_ran && !_running) ...[
            const SizedBox(height: 12),
            Card(
              key: const Key('diagVerdict'),
              color: problems == 0
                  ? theme.colorScheme.secondaryContainer
                  : theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  problems == 0
                      ? l.diagVerdictOk
                      : l.diagVerdictProblems(problems),
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ),
          ],
          const SizedBox(height: 4),
          for (final r in _results) ...[
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _statusIcon(context, r.status),
                        const SizedBox(width: 8),
                        Expanded(
                            child: Text(r.stage,
                                style: theme.textTheme.titleSmall)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(r.summary, style: theme.textTheme.bodyMedium),
                    if (r.detail != null) ...[
                      const SizedBox(height: 4),
                      Text(r.detail!,
                          style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant)),
                    ],
                    if (r.fix != null) ...[
                      const SizedBox(height: 6),
                      Text('→ ${r.fix!}',
                          style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600)),
                    ],
                  ],
                ),
              ),
            ),
          ],
          if (_running) ...[
            const SizedBox(height: 16),
            const Center(
                child: CircularProgressIndicator(
                    key: Key('diagRunning'))),
          ],
          // The camera-roll intake's sections: none in the Play build,
          // which has no background scan and no glasses intake.
          if (widget.channel != AppChannel.play) ...[
            FutureBuilder<List<BackgroundRunRecord>>(
              future: _backgroundRuns,
              builder: (context, snap) => snap.hasData
                  ? FutureBuilder<BackgroundSchedule?>(
                      future: _backgroundSchedule,
                      builder: (context, schedule) =>
                          _BackgroundRuns(snap.data!, schedule: schedule.data),
                    )
                  : const SizedBox.shrink(),
            ),
            FutureBuilder<LateImportStats?>(
              future: _lateImports,
              builder: (context, snap) => snap.data == null
                  ? const SizedBox.shrink()
                  : _LateImports(snap.data!, now: widget.now()),
            ),
            FutureBuilder<List<GlassesCheckEntry>>(
              future: _glassesChecks,
              builder: (context, snap) => snap.hasData
                  ? _GlassesChecks(snap.data!)
                  : const SizedBox.shrink(),
            ),
          ],
          // SPIKE BUILD ONLY (iPhone): the mealtime reminder taps and the
          // food-score survey.
          FutureBuilder<List<SpikeEntry>?>(
            future: _spikeLog,
            builder: (context, snap) => snap.data == null
                ? const SizedBox.shrink()
                : _SpikeLog(snap.data!),
          ),
          if (widget.survey case final survey?)
            _SurveyCard(
                survey: survey,
                share: widget.shareSurvey,
                removeShared: widget.removeSharedSurvey),
          FutureBuilder<RestaurantLookupsDiagnostics?>(
            future: _restaurant,
            builder: (context, snap) => snap.data == null
                ? const SizedBox.shrink()
                : _RestaurantLookups(snap.data!),
          ),
          FutureBuilder<({int low, int medium, int high, int unknown})?>(
            future: _confidence,
            builder: (context, snap) => snap.data == null
                ? const SizedBox.shrink()
                : _Confidence(snap.data!),
          ),
          FutureBuilder<int?>(
            future: _backupSize,
            builder: (context, snap) => snap.data == null
                ? const SizedBox.shrink()
                : _BackupSize(snap.data!),
          ),
        ],
      ),
    );
  }
}

/// "Late imports": photos other apps added after they were taken, which
/// the change history caught (G1b) — how many this week, when it last
/// looked, and why it is not working when it is not.
class _LateImports extends StatelessWidget {
  const _LateImports(this.stats, {required this.now});
  final LateImportStats stats;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final last = stats.lastAt;
    final status = lateImportStatusLine(l, stats.lastStatus);
    return Column(
      key: const Key('diagLateImports'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(l.diagLateImportsTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
            l.diagLateImportsSummary(
                stats.caughtSince(now.subtract(lateImportStatsWindow)),
                last == null ? l.diagBgRunWatermarkNone : localStamp(last)),
            style: theme.textTheme.bodyMedium),
        if (status != null) ...[
          const SizedBox(height: 4),
          Text(status,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ],
    );
  }
}

/// "Glasses check" (design G3): the last Meta glasses photos and what the
/// automatic intake did with each — the owner's view of an intake that
/// mostly runs with no screen. Never a coordinate: the record has none.
class _GlassesChecks extends StatelessWidget {
  const _GlassesChecks(this.entries);
  final List<GlassesCheckEntry> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      key: const Key('diagGlassesCheck'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(l.diagGlassesTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(entries.isEmpty ? l.diagGlassesNone : l.diagGlassesIntro,
            style: muted),
        for (final e in entries) ...[
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Builder(builder: (context) {
                final lines = glassesCheckLines(l, e);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(lines.title, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(lines.device, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 2),
                    Text(lines.details, style: muted),
                  ],
                );
              }),
            ),
          ),
        ],
      ],
    );
  }
}

/// "Restaurant lookups" (design R7b): today's lookups against the cap and
/// the last decision's code, then the last 20 decisions — reason codes,
/// kcal and providers only. The log holds no restaurant, item or place, so
/// none can show.
class _RestaurantLookups extends StatelessWidget {
  const _RestaurantLookups(this.diag);
  final RestaurantLookupsDiagnostics diag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final newestFirst = diag.decisions.reversed.toList();
    return Column(
      key: const Key('diagRestaurantLookups'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(l.diagRestaurantTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
            l.diagRestaurantToday(diag.today, diag.cap,
                newestFirst.isEmpty ? '—' : newestFirst.first.code),
            key: const Key('diagRestaurantToday'),
            style: theme.textTheme.bodyMedium),
        const SizedBox(height: 4),
        Text(
            newestFirst.isEmpty
                ? l.diagRestaurantNone
                : l.diagRestaurantIntro,
            style: muted),
        for (final e in newestFirst) ...[
          const SizedBox(height: 4),
          Text(restaurantDecisionLine(l, e),
              style: theme.textTheme.bodySmall),
        ],
      ],
    );
  }
}

/// "AI confidence (14 days)": how many photo meals the AI called low,
/// medium or high confidence, and how many replies did not say — what
/// 'When unsure' goes by (low; medium only with a printed chain brand;
/// design R7b).
class _Confidence extends StatelessWidget {
  const _Confidence(this.counts);
  final ({int low, int medium, int high, int unknown}) counts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    return Column(
      key: const Key('diagConfidence'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(l.diagConfidenceTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
            l.diagConfidenceLine(
                counts.low, counts.medium, counts.high, counts.unknown),
            style: theme.textTheme.bodyMedium),
        const SizedBox(height: 4),
        Text(l.diagConfidenceIntro,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}

/// "Android backup": what Android's own backup would carry for this app,
/// and, over [kAndroidBackupWarnBytes], to keep a copy with Save to Device
/// (Android stops backing the app up above 25 MB, without a word).
class _BackupSize extends StatelessWidget {
  const _BackupSize(this.bytes);
  final int bytes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final size = backupSizeLabel(bytes);
    return Column(
      key: const Key('diagBackupSize'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(l.diagBackupSizeTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(l.diagBackupSizeLine(size), style: theme.textTheme.bodyMedium),
        if (bytes > kAndroidBackupWarnBytes) ...[
          const SizedBox(height: 4),
          Text(l.backupSizeNearLimit(size),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ],
    );
  }
}

/// The line under the late-import count, for the states that need one:
/// a rescan by date in progress, or an iPhone without the change history.
String? lateImportStatusLine(AppLocalizations l, String? status) =>
    switch (status) {
      lateImportRescanning => l.diagLateImportsRescanning,
      final s when s == PhotoChangeStatus.unsupported.name =>
        l.diagLateImportsNeedsIos16,
      _ => null,
    };

/// "Recent background scans": what the last runs did, as recorded by the
/// background engine itself — the only view of a run iOS killed part-way
/// (2026-10-18).
class _BackgroundRuns extends StatelessWidget {
  const _BackgroundRuns(this.runs, {this.schedule});
  final List<BackgroundRunRecord> runs;

  /// iOS's last answer about the request for the next scan; null: none
  /// to show (Android, or never asked).
  final BackgroundSchedule? schedule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      key: const Key('diagBackgroundRuns'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(l.diagBgRunsTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(runs.isEmpty ? l.diagBgRunsNone : l.diagBgRunsIntro,
            style: muted),
        // Whether a next scan can come at all, before what the last ones
        // did: with no request waiting, iOS launches none (2026-11-28).
        if (schedule != null) ...[
          const SizedBox(height: 8),
          Text(backgroundScheduleLine(l, schedule!),
              key: const Key('diagBackgroundSchedule'),
              style: schedule!.scheduled
                  ? muted
                  : theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.error)),
        ],
        for (final r in runs.take(diagBackgroundRunsShown)) ...[
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${localStamp(r.start)} · ${_took(l, r)}',
                      style: theme.textTheme.titleSmall),
                  // What started it, on iPhone: iOS's own turn, or the
                  // Check new photos action (2026-11-28).
                  if (backgroundRunTriggerLine(l, r) case final by?)
                    Text(by, key: const Key('diagBgRunTrigger'), style: muted),
                  // SPIKE BUILD: locked or not at the start, and the
                  // newest photo's read.
                  if (r.lockedAtStart case final locked?)
                    Text(l.diagBgRunLocked('$locked'),
                        key: const Key('diagBgRunLocked'), style: muted),
                  if (r.photoRead case final read?)
                    Text(l.diagBgRunPhotoRead(photoReadLabel(read)),
                        key: const Key('diagBgRunPhotoRead'), style: muted),
                  const SizedBox(height: 4),
                  Text(backgroundRunVerdict(l, r),
                      style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 4),
                  Text(
                      l.diagBgRunCounts(r.enumerated, r.offered, r.analyzed,
                          r.saved, r.released),
                      style: muted),
                  // iOS: listed, but not read again because a meal
                  // already names them. Without the line the counts above
                  // would not add up to the photos listed.
                  if (r.alreadyLogged > 0)
                    Text(l.diagBgRunAlreadyLogged(r.alreadyLogged),
                        style: muted),
                  // Why the photos left for later were left: the phone's
                  // own answer to "why was nothing logged" (2026-11-28).
                  if (backgroundRunLeftLine(l, r) case final why?)
                    Text(why, style: muted),
                  Text(
                      l.diagBgRunWatermark(_stamp(l, r.watermarkBefore),
                          _stamp(l, r.watermarkAfter)),
                      style: muted),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  static String _stamp(AppLocalizations l, DateTime? t) =>
      t == null ? l.diagBgRunWatermarkNone : localStamp(t);

  static String _took(AppLocalizations l, BackgroundRunRecord r) {
    final end = r.end;
    return end == null
        ? l.diagBgRunUnfinished
        : l.diagBgRunSeconds(end.difference(r.start).inSeconds);
  }
}

/// What started [r], on iPhone ([BackgroundTrigger]); null on Android,
/// where the system's job is the only one, and for a trigger this version
/// has no words for (a later version's).
String? backgroundRunTriggerLine(AppLocalizations l, BackgroundRunRecord r) {
  if (r.platform != 'ios') return null;
  return switch (r.trigger) {
    BackgroundTrigger.shortcuts => l.diagBgRunByShortcuts,
    BackgroundTrigger.refresh => l.diagBgRunByIos,
    BackgroundTrigger.reminder => l.diagBgRunByReminder,
    _ => null,
  };
}

/// One line on the request for the next background scan (iOS): held, or
/// refused and why ([BackgroundRefusal]), with when the app last asked.
String backgroundScheduleLine(AppLocalizations l, BackgroundSchedule s) {
  final checked = localStamp(s.at);
  if (s.scheduled) return l.diagBgScheduleOk(checked);
  final refusal = s.refusal;
  return refusal == null || refusal == BackgroundRefusal.unavailable
      ? l.diagBgScheduleUnavailable(checked)
      : l.diagBgScheduleRefused(refusal, checked);
}

/// Why the photos [r] left for later were left ([BackgroundLeft]), each
/// reason with its count, in one line; null for a run that left none or
/// recorded no reasons (every run before 2026-11-28). A reason this
/// version has no words for (a later version's) counts as "another
/// reason".
String? backgroundRunLeftLine(AppLocalizations l, BackgroundRunRecord r) {
  final counts = <String, int>{};
  r.left.forEach((reason, count) {
    final known =
        BackgroundLeft.all.contains(reason) ? reason : BackgroundLeft.other;
    counts[known] = (counts[known] ?? 0) + count;
  });
  if (counts.isEmpty) return null;
  final parts = [
    for (final reason in BackgroundLeft.all)
      if (counts[reason] case final count?)
        switch (reason) {
          BackgroundLeft.busy => l.diagBgLeftBusy(count),
          BackgroundLeft.unreachable => l.diagBgLeftUnreachable(count),
          BackgroundLeft.deadline => l.diagBgLeftDeadline(count),
          BackgroundLeft.preparing => l.diagBgLeftPreparing(count),
          BackgroundLeft.notOffered => l.diagBgLeftNotOffered(count),
          _ => l.diagBgLeftOther(count),
        },
  ];
  return l.diagBgRunLeftWhy(parts.join(l.diagBgLeftJoin));
}

/// One line on how [r] ended: its stop reason, or — for a run with no end —
/// the step it was on: 'ended by the system' once a later run has labelled
/// it so (BackgroundStop.stoppedBySystem), else 'not finished yet' (the
/// newest may still be running).
String backgroundRunVerdict(AppLocalizations l, BackgroundRunRecord r) {
  if (!r.finished) {
    final step = switch (r.stage) {
      BackgroundRunStage.boot => l.diagBgStageBoot,
      BackgroundRunStage.settings => l.diagBgStageSettings,
      BackgroundRunStage.scan => l.diagBgStageScan,
      BackgroundRunStage.photo => l.diagBgStagePhoto,
      BackgroundRunStage.checkpoint => l.diagBgStageCheckpoint,
      BackgroundRunStage.done => l.diagBgStageDone,
    };
    return r.stopReason == BackgroundStop.stoppedBySystem
        ? l.diagBgRunKilled(step)
        : l.diagBgRunNotFinished(step);
  }
  final stop = r.stopReason ?? BackgroundStop.done;
  return switch (stop) {
    BackgroundStop.done => l.diagBgStopDone,
    BackgroundStop.budget => l.diagBgStopBudget,
    BackgroundStop.paused => l.diagBgStopPaused,
    BackgroundStop.noKey => l.diagBgStopNoKey,
    BackgroundStop.needsHttps => l.diagBgStopNeedsHttps,
    BackgroundStop.watcherOff => l.diagBgStopWatcherOff,
    BackgroundStop.noPermission => l.diagBgStopNoPermission,
    BackgroundStop.noConsent => l.diagBgStopNoConsent,
    BackgroundStop.appOpened => l.diagBgStopAppOpened,
    _ => l.diagBgStopError(
        stop.startsWith('error:') ? stop.substring('error:'.length) : stop),
  };
}

/// SPIKE BUILD ONLY: "Spike log", the mealtime reminder taps, newest first
/// (spike_log.dart spikeEntryLines: a technical form, in English).
class _SpikeLog extends StatelessWidget {
  const _SpikeLog(this.entries);
  final List<SpikeEntry> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      key: const Key('diagSpikeLog'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(l.diagSpikeLogTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(entries.isEmpty ? l.diagSpikeLogNone : l.diagSpikeLogIntro,
            style: muted),
        for (final e in entries) ...[
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SelectableText(spikeEntryLines(e).join('\n'),
                  style: theme.textTheme.bodySmall),
            ),
          ),
        ],
      ],
    );
  }
}

/// SPIKE BUILD ONLY: the food-score survey (food_score_survey.dart): its
/// button, its progress, the last survey's summary, and a share of the
/// scores. Runs only while the app is on screen.
class _SurveyCard extends StatefulWidget {
  const _SurveyCard({required this.survey, this.share, this.removeShared});
  final FoodScoreSurvey survey;
  final Future<void> Function(String csv, String subject)? share;
  final Future<void> Function()? removeShared;

  @override
  State<_SurveyCard> createState() => _SurveyCardState();
}

class _SurveyCardState extends State<_SurveyCard> {
  SurveyResult? _result;
  ({int done, int total})? _progress;

  @override
  void initState() {
    super.initState();
    // The CSV an earlier share left (shareSurveyCsv): its sheet is long
    // closed by now.
    unawaited((widget.removeShared ?? removeSharedSurveyCsv)()
        .then((_) {}, onError: (Object _) {}));
    widget.survey.last().then((r) {
      if (mounted && r != null && _result == null) setState(() => _result = r);
    });
  }

  Future<void> _run() async {
    setState(() => _progress = (done: 0, total: 0));
    final r = await widget.survey.run(
        progress: (done, total) {
          if (mounted) setState(() => _progress = (done: done, total: total));
        },
        keepGoing: () =>
            mounted &&
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);
    if (!mounted) return;
    setState(() {
      _result = r;
      _progress = null;
    });
  }

  Future<void> _share(SurveyResult r) async {
    final l = context.l10n;
    final share = widget.share ?? shareSurveyCsv;
    try {
      await share(surveyCsv(r.photos), l.diagSurveyShareSubject);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final r = _result;
    final progress = _progress;
    final lines = r == null ? const <String>[] : surveySummaryLines(l, r);
    return Column(
      key: const Key('diagSurvey'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(l.diagSurveyTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(l.diagSurveyIntro, style: muted),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key('diagSurveyRun'),
          onPressed: progress == null ? _run : null,
          child: Text(progress == null
              ? l.diagSurveyButton
              : l.diagSurveyProgress(progress.done, progress.total)),
        ),
        if (r != null) ...[
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(localStamp(r.at), style: theme.textTheme.titleSmall),
                  for (final line in lines) ...[
                    const SizedBox(height: 4),
                    Text(line,
                        key: line == lines.first
                            ? const Key('diagSurveyFirstLine')
                            : null,
                        style: theme.textTheme.bodySmall),
                  ],
                  if (r.photos.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    TextButton.icon(
                      key: const Key('diagSurveyShare'),
                      onPressed: () => _share(r),
                      icon: const Icon(Icons.ios_share, size: 18),
                      label: Text(l.diagSurveyShare),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// [r] in the summary's lines (SPIKE BUILD): counts, what was left out,
/// the threshold that would skip no meal, the check's time, and the
/// score table.
List<String> surveySummaryLines(AppLocalizations l, SurveyResult r) {
  if (r.noAccess) return [l.diagSurveyNoAccess];
  final s = summarizeSurvey(r.photos);
  final lowest = s.lowestMealScore;
  return [
    l.diagSurveyCounts(s.total, s.meals, s.notFood, s.unknown),
    l.diagSurveyLeftOut(r.screenshots, r.glasses, s.failed),
    if (lowest == null)
      l.diagSurveyNoMeal
    else
      l.diagSurveyThreshold(
          lowest.toStringAsFixed(3), s.skippedNotFood, s.notFood),
    l.diagSurveyTiming(s.meanMs, s.maxMs),
    for (final b in s.buckets)
      l.diagSurveyBucket(b.range, b.meals, b.notFood, b.unknown),
  ];
}

/// SPIKE BUILD: the survey's CSV file's name in the temporary folder.
const String surveyCsvFileName = 'chopstats-food-scores.csv';

/// SPIKE BUILD: the survey's scores as a CSV file, through the share sheet
/// (as Export does, data_section.dart). The file stays until the survey's
/// card next opens ([removeSharedSurveyCsv]): iOS shares the file itself,
/// and the app it went to may read it after the sheet closes (Export's
/// _share says the same).
Future<void> shareSurveyCsv(String csv, String subject,
    {@visibleForTesting Future<Directory> Function()? tempDir,
    @visibleForTesting Future<void> Function(ShareParams params)? share}) async {
  final dir = await (tempDir ?? getTemporaryDirectory)();
  final file = File('${dir.path}/$surveyCsvFileName');
  await file.writeAsString(csv, flush: true);
  final params = ShareParams(
      files: [XFile(file.path, mimeType: 'text/csv')], subject: subject);
  if (share != null) {
    await share(params);
  } else {
    await SharePlus.instance.share(params);
  }
}

/// SPIKE BUILD: removes the CSV an earlier [shareSurveyCsv] left in the
/// temporary folder (data review, 2026-11-29: it stayed there). Called as
/// the survey's card opens, long after the share sheet closed. Never
/// throws.
Future<void> removeSharedSurveyCsv(
    {@visibleForTesting Future<Directory> Function()? tempDir}) async {
  try {
    final dir = await (tempDir ?? getTemporaryDirectory)();
    final file = File('${dir.path}/$surveyCsvFileName');
    if (await file.exists()) await file.delete();
  } catch (_) {}
}

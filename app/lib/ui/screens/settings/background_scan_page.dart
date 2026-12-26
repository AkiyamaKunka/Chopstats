/// What Watch Camera Roll did while the app was closed: the last background
/// scans, with why they left photos for later; photos other apps added
/// after they were taken; and the glasses check.
///
/// Settings › Photos › Background scan opens it as a page
/// ([BackgroundScanPage]); the "Test AI provider" page shows the same
/// sections under its checks ([BackgroundScanReport]). All of it is read
/// from records on this phone and nothing is sent, so no AI permission is
/// asked for.
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../../../core/mainland_edition.dart';
import '../../../services/photo/background_runs.dart';
import '../../../services/photo/background_schedule.dart';
import '../../../services/photo/glasses_check.dart'
    show GlassesCheckEntry, readGlassesChecks;
import '../../../services/photo/photo_changes.dart'
    show
        LateImportStats,
        PhotoChangeStatus,
        lateImportRescanning,
        lateImportStatsWindow,
        readLateImportStats;
import '../../diagnostics.dart'
    show glassesCheckLines, glassesOutcomeLabel, localStamp;
import '../../l10n.dart';
import '../../outcome_text.dart' show dayTimeLabel;
import '../../widgets/grouped.dart';
import '../../widgets/headings.dart';

/// How many background runs the report lists (20 are kept).
const int diagBackgroundRunsShown = 5;

/// The page behind Settings › Photos › Background scan.
class BackgroundScanPage extends StatelessWidget {
  const BackgroundScanPage({super.key});

  @override
  Widget build(BuildContext context) => GroupedPage(
        title: context.l10n.settingsRowBackgroundScan,
        children: [
          // Why the last scan's time is what it is: iOS alone picks when a
          // background scan runs, and a swipe-away in the app switcher stops
          // them until the next open. Not on Android, where WorkManager
          // survives a swipe-away.
          if (defaultTargetPlatform == TargetPlatform.iOS)
            GroupedSection(
              key: const Key('backgroundScanIosHint'),
              footer: mainlandEdition
                  ? context.l10n.backgroundScanIosHintMainland
                  : context.l10n.backgroundScanIosHint,
              children: const [],
            ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: kGroupInset),
            child: BackgroundScanReport(details: false),
          ),
        ],
      );
}

/// The report's sections, one under the other.
class BackgroundScanReport extends StatefulWidget {
  const BackgroundScanReport({
    super.key,
    this.details = true,
    this.loadRuns,
    this.loadSchedule,
    this.loadLateImports,
    this.loadGlassesChecks,
    this.now = DateTime.now,
  });

  /// The test page's figures: how far a scan got, every count, how each
  /// glasses photo was recognized. Without them, as from Settings, each scan
  /// says when it ran and what came of it, with times as the row there says
  /// them.
  final bool details;

  /// The background-scan history (background_runs.dart), newest first.
  /// Null reads it from the device (readBackgroundRuns).
  final Future<List<BackgroundRunRecord>> Function()? loadRuns;

  /// iOS: what iOS last said about the request for the next background
  /// scan (background_schedule.dart), said above the runs. Null reads it
  /// from the device (lastBackgroundSchedule), which answers nothing on
  /// Android: no line there.
  final Future<BackgroundSchedule?> Function()? loadSchedule;

  /// The late-import record (photo_changes.dart); null reads it from the
  /// device (readLateImportStats). No record, no section: Android never
  /// writes one.
  final Future<LateImportStats?> Function()? loadLateImports;

  /// The Glasses check record (glasses_check.dart), newest first; null
  /// reads it from the device (readGlassesChecks).
  final Future<List<GlassesCheckEntry>> Function()? loadGlassesChecks;

  /// The clock for the late imports' "in 7 days" count.
  final DateTime Function() now;

  @override
  State<BackgroundScanReport> createState() => _BackgroundScanReportState();
}

class _BackgroundScanReportState extends State<BackgroundScanReport>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  late Future<List<BackgroundRunRecord>> _runs;
  late Future<BackgroundSchedule?> _schedule;
  late Future<LateImportStats?> _lateImports;
  late Future<List<GlassesCheckEntry>> _glassesChecks;

  void _readRecords() {
    _runs = (widget.loadRuns ?? readBackgroundRuns)();
    _schedule = _readSchedule();
    _lateImports = (widget.loadLateImports ?? readLateImportStats)();
    _glassesChecks = (widget.loadGlassesChecks ?? readGlassesChecks)();
  }

  @override
  void initState() {
    super.initState();
    _readRecords();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Read again at each return to the app, as the row that led here: a scan
  /// may have run meanwhile, or the phone's settings may let the next one
  /// be scheduled now. Until the records are read, what was shown stays.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_readRecords);
  }

  /// iOS's answer, or null when it cannot be read: its line is left out,
  /// not the runs.
  Future<BackgroundSchedule?> _readSchedule() async {
    try {
      return await (widget.loadSchedule ?? lastBackgroundSchedule)();
    } catch (_) {
      return null;
    }
  }

  // The test page's list drops what is scrolled out of sight. Dropped, the
  // report would read its records again on the way back, and the list would
  // jump while it did.
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context); // required by the mixin above
    // One stop per section for a screen reader: without the container the
    // whole report would be read as one text.
    Widget section(Widget child) => Semantics(container: true, child: child);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        section(FutureBuilder<List<BackgroundRunRecord>>(
          future: _runs,
          builder: (context, snap) => snap.hasData
              ? FutureBuilder<BackgroundSchedule?>(
                  future: _schedule,
                  builder: (context, schedule) =>
                      _BackgroundRuns(snap.data!,
                          schedule: schedule.data,
                          details: widget.details,
                          now: widget.now()),
                )
              : const SizedBox.shrink(),
        )),
        section(FutureBuilder<LateImportStats?>(
          future: _lateImports,
          builder: (context, snap) => snap.data == null
              ? const SizedBox.shrink()
              : _LateImports(snap.data!,
                  now: widget.now(), details: widget.details),
        )),
        section(FutureBuilder<List<GlassesCheckEntry>>(
          future: _glassesChecks,
          builder: (context, snap) => snap.hasData
              ? _GlassesChecks(snap.data!,
                  details: widget.details, now: widget.now())
              : const SizedBox.shrink(),
        )),
      ],
    );
  }
}

/// "Recent background scans": what the last runs did, as recorded by the
/// background engine itself — the only view of a run iOS killed part-way
/// (2026-10-18).
class _BackgroundRuns extends StatelessWidget {
  const _BackgroundRuns(this.runs,
      {this.schedule, required this.details, required this.now});
  final List<BackgroundRunRecord> runs;
  final bool details;
  final DateTime now;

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
        _SectionTitle(l.diagBgRunsTitle),
        const SizedBox(height: 4),
        Text(
            runs.isEmpty
                ? l.diagBgRunsNone
                : details
                    ? l.diagBgRunsIntro
                    : l.diagBgRunsIntroShort,
            style: muted),
        // Whether a next scan can come at all, before what the last ones
        // did: with no request waiting, iOS launches none (2026-11-28).
        if (schedule != null) ...[
          const SizedBox(height: 8),
          Text(
              backgroundScheduleLine(l, schedule!,
                  stamp: _stampFor(l, details: details, now: now)),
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
                children: !details
                    ? _short(theme, l, r, muted)
                    : [
                  Text('${localStamp(r.start)} · ${_took(l, r)}',
                      style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(backgroundRunVerdict(l, r),
                      style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 4),
                  Text(
                      l.diagBgRunCounts(r.enumerated, r.offered, r.analyzed,
                          r.saved, r.released),
                      style: muted),
                  // Listed, but not read again: checked before (a meal,
                  // not food, …). Without the line the counts above would
                  // not add up to the photos listed.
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

  /// A scan as Settings shows it: when, what came of it, and why photos were
  /// left. How it ended is said only when that adds something: not for one
  /// that simply ended, nor, under photos left for the next scan, that its
  /// time was up.
  List<Widget> _short(ThemeData theme, AppLocalizations l,
      BackgroundRunRecord r, TextStyle? muted) {
    final stop = r.stopReason ?? BackgroundStop.done;
    final plain = r.finished &&
        (stop == BackgroundStop.done ||
            stop == BackgroundStop.budget && r.released > 0);
    final result = backgroundRunResultLine(l, r);
    return [
      Text(dayTimeLabel(l, r.start.toLocal(), now: now),
          style: theme.textTheme.titleSmall),
      const SizedBox(height: 4),
      if (result != null) Text(result, style: theme.textTheme.bodyMedium),
      if (!plain || result == null)
        Text(backgroundRunVerdict(l, r),
            style: result == null ? theme.textTheme.bodyMedium : muted),
      if (backgroundRunLeftLine(l, r) case final why?)
        Text(why, style: muted),
    ];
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

/// How the report writes a time inside a sentence: the test page's full date
/// and clock, or "today 2:05 PM", as Settings writes it but for the capital.
String Function(DateTime) _stampFor(AppLocalizations l,
    {required bool details, required DateTime now}) {
  if (details) return localStamp;
  return (t) => dayTimeLabel(l, t.toLocal(), now: now)
      .replaceFirst(RegExp('^Today'), 'today')
      .replaceFirst(RegExp('^Yesterday'), 'yesterday');
}

/// A section's title: a heading, so a screen reader can go from one section
/// to the next.
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        headingLevel: sectionHeadingLevel,
        container: true,
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      );
}

/// What came of [r] in one line: photos logged and left for the next scan,
/// photos checked with nothing to log, or no new photos. Null for a scan
/// that did not get to look at any: how it ended says why.
String? backgroundRunResultLine(AppLocalizations l, BackgroundRunRecord r) {
  final parts = [
    if (r.saved > 0) l.diagBgRunLoggedCount(r.saved),
    if (r.released > 0) l.diagBgRunLaterCount(r.released),
  ];
  if (parts.isNotEmpty) return parts.join(l.diagBgLeftJoin);
  if (r.analyzed > 0) return l.diagBgRunNoneLogged(r.analyzed);
  return r.finished && (r.stopReason ?? BackgroundStop.done) ==
          BackgroundStop.done
      ? l.diagBgRunNoNewPhotos
      : null;
}

/// One line on the request for the next background scan (iOS): held, or
/// refused and why ([BackgroundRefusal]), with when the app last asked.
String backgroundScheduleLine(AppLocalizations l, BackgroundSchedule s,
    {String Function(DateTime) stamp = localStamp}) {
  final checked = stamp(s.at);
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
    BackgroundStop.badAddress => l.diagBgStopBadAddress,
    BackgroundStop.watcherOff => l.diagBgStopWatcherOff,
    BackgroundStop.noPermission => l.diagBgStopNoPermission,
    BackgroundStop.noConsent => l.diagBgStopNoConsent,
    _ => l.diagBgStopError(
        stop.startsWith('error:') ? stop.substring('error:'.length) : stop),
  };
}

/// "Late imports": photos other apps added after they were taken, which
/// the change history caught (G1b) — how many this week, when it last
/// looked, and why it is not working when it is not.
class _LateImports extends StatelessWidget {
  const _LateImports(this.stats, {required this.now, required this.details});
  final bool details;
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
        _SectionTitle(l.diagLateImportsTitle),
        const SizedBox(height: 4),
        Text(
            l.diagLateImportsSummary(
                stats.caughtSince(now.subtract(lateImportStatsWindow)),
                last == null
                    ? l.diagBgRunWatermarkNone
                    : _stampFor(l, details: details, now: now)(last)),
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

/// The line under the late-import count, for the states that need one:
/// a rescan by date in progress, or an iPhone without the change history.
String? lateImportStatusLine(AppLocalizations l, String? status) =>
    switch (status) {
      lateImportRescanning => l.diagLateImportsRescanning,
      final s when s == PhotoChangeStatus.unsupported.name =>
        l.diagLateImportsNeedsIos16,
      _ => null,
    };

/// "Glasses check" (design G3): the last Meta glasses photos and what the
/// automatic intake did with each — the owner's view of an intake that
/// mostly runs with no screen. Never a coordinate: the record has none.
class _GlassesChecks extends StatelessWidget {
  const _GlassesChecks(this.entries,
      {required this.details, required this.now});
  final List<GlassesCheckEntry> entries;
  final bool details;
  final DateTime now;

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
        _SectionTitle(l.diagGlassesTitle),
        const SizedBox(height: 4),
        Text(
            mainlandEdition
                ? (entries.isEmpty
                    ? l.diagGlassesNoneMainland
                    : l.diagGlassesIntroMainland)
                : (entries.isEmpty ? l.diagGlassesNone : l.diagGlassesIntro),
            style: muted),
        if (!details && entries.isNotEmpty) ...[
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  for (final e in entries)
                    Text(
                        '${dayTimeLabel(l, e.at.toLocal(), now: now)} · '
                        '${glassesOutcomeLabel(l, e.outcome)}',
                        style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ),
        ],
        if (details)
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

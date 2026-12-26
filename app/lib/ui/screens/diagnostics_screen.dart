/// The "why doesn't my AI work" page (user request 2026-07-31). One tap
/// runs the staged checks in ui/diagnostics.dart and renders each verdict
/// with the evidence and the user's next move — the debugging session this
/// replaces took an hour of server-log archaeology.
library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../core/app_channel.dart' show AppChannel;
import '../../core/mainland_edition.dart';
import '../../services/android_backup_size.dart';
import '../../services/photo/background_runs.dart' show BackgroundRunRecord;
import '../../services/photo/background_schedule.dart' show BackgroundSchedule;
import '../../services/photo/glasses_check.dart' show GlassesCheckEntry;
import '../../services/photo/photo_changes.dart' show LateImportStats;
import '../backup_sheets.dart' show backupSizeLabel;
import '../diagnostics.dart';
import '../l10n.dart';
import '../unit_text.dart';
import '../restaurant_assist_controls.dart' show RestaurantLookupsDiagnostics;
import '../theme/tokens.dart' show AppThemeContext;
import '../widgets/grouped.dart' show scrollEndInset;
import '../widgets/headings.dart';
import '../widgets/small_spinner.dart';
import 'settings/background_scan_page.dart';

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
  const DiagnosticsScreen(
      {super.key,
      required this.diagnostics,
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
  late final Future<RestaurantLookupsDiagnostics?> _restaurant =
      _quiet(widget.loadRestaurantLookups);
  late final Future<({int low, int medium, int high, int unknown})?>
      _confidence = _quiet(widget.loadConfidence);
  late final Future<int?> _backupSize = _quiet<int?>(widget.loadBackupSize ??
      (Platform.isAndroid ? readAndroidBackupSetBytes : null));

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
      appBar: AppBar(title: PageTitle(l.diagTitle)),
      body: ListView(
        // Its last card scrolls clear of a 3-button bar (scrollEndInset).
        padding: EdgeInsets.fromLTRB(16, 16, 16, scrollEndInset(context, 16)),
        children: [
          Text(
            mainlandEdition ? l.diagIntroMainland : l.diagIntro,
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
          if (mainlandEdition) ...[
            const SizedBox(height: 8),
            Text(
              l.diagEditionMainland,
              key: const Key('diagEdition'),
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
          if (widget.channel != AppChannel.play)
            BackgroundScanReport(
              // The list matches unkeyed children by place: keyed, the
              // report keeps what it read when the checks' results come in
              // above it.
              key: const ValueKey('backgroundScanReport'),
              loadRuns: widget.loadBackgroundRuns,
              loadSchedule: widget.loadBackgroundSchedule,
              loadLateImports: widget.loadLateImports,
              loadGlassesChecks: widget.loadGlassesChecks,
              now: widget.now,
            ),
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
        unitText(
            l,
            newestFirst.isEmpty
                ? l.diagRestaurantNone
                : l.diagRestaurantIntro,
            style: muted),
        for (final e in newestFirst) ...[
          const SizedBox(height: 4),
          unitText(l, restaurantDecisionLine(l, e),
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

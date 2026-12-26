/// Photo-coverage check (spec §9 app-only): a MANUAL audit of "has every
/// photo in the window been through intake?", with one-tap remediation.
///
/// The audit itself never calls a model (it only hashes bytes and reads the
/// ledger); the Log/Retry actions push photos through the app's ONE
/// serialized pipeline, so they queue behind — never race — the watcher.
library;

import 'dart:async' show unawaited;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/contracts.dart';
import '../../core/mainland_edition.dart';
import '../../core/server_transport.dart' show isServerCertificateMessage;
import '../../services/analysis_keep_alive.dart' show AnalysisKeepAlive;
import '../../services/photo/coverage.dart';
import '../../services/photo/photo_library.dart';
import '../app_formats.dart';
import '../backup_sheets.dart' show joinSentences;
import '../format.dart'
    show displayTotalCalories, isoDate, mealDescription;
import '../outcome_text.dart';
import '../photo_pipeline.dart';
import '../l10n.dart';
import '../large_text.dart';
import '../theme/app_dialog.dart';
import '../theme/tokens.dart';
import '../unit_text.dart' show unitText;
import '../widgets/grouped.dart';
import '../widgets/headings.dart';
import '../widgets/message_bar.dart';
import '../widgets/reply_note.dart';
import '../widgets/small_spinner.dart';

bool _always() => true;

class CoverageScreen extends StatefulWidget {
  const CoverageScreen({
    super.key,
    required this.auditor,
    required this.processPhoto,
    required this.requestPhotoPermission,
    required this.initialLookbackDays,
    this.canAnalyze = _always,
    this.watcherOn = _always,
    required this.ensureConsent,
    this.library,
    this.logManually,
    this.mealOf,
    this.openMeal,
    this.keepAlive,
    this.checkNow = false,
    this.onChecked,
  });

  final CoverageAuditor auditor;
  final Future<PhotoOutcome> Function(IntakePhoto photo) processPhoto;
  final Future<bool> Function() requestPhotoPermission;
  final int initialLookbackDays;

  /// Live read of AppSettings.canAnalyze: a key for the ACTIVE provider and
  /// no quota latch. Deliberately NOT canAutoAnalyze: Log/Retry here are
  /// the user's own request, and a retry after fixing the key or the VPN
  /// is how the automatic scan's rejected-key/region latch gets lifted —
  /// the loop below stops at the first such refusal instead. A FUNCTION, not a bool — the latch can arm MID-BATCH
  /// (photo 1's daily-quota 429 sets the pause), and a value captured at
  /// construction would wave photos 2..N into the reserve-then-release
  /// shredder that [_processAll] exists to avoid.
  final bool Function() canAnalyze;

  /// Live read of Watch Camera Roll's switch. Its scans are what retries a
  /// photo that a busy or unreachable service let go, so with it off the
  /// stop message promises no retry ([_CoverageScreenState._stopLine]).
  final bool Function() watcherOn;

  /// Asks for the AI consent (ui/ai_consent.dart ensureAiConsent) before a
  /// bulk Log/Retry sends anything; false = the user said Not now.
  /// Required, so a call site cannot drop the question silently; tests
  /// that are about something else pass one that allows.
  final Future<bool> Function(BuildContext context) ensureConsent;

  /// For missing-photo thumbnails; null degrades to icons.
  final PhotoLibrary? library;

  /// Open the manual editor for a photo the model refused or failed on for
  /// good. Null hides the action (tests / no editor context).
  final Future<bool> Function(IntakePhoto photo)? logManually;

  /// A logged photo's meal as stored now; null: it is gone. Without this
  /// the logged photos are only counted, not listed.
  final Future<Meal?> Function(int mealId)? mealOf;

  /// Opens a logged photo's meal, completing once it is closed; null: its
  /// row opens nothing.
  final Future<void> Function(BuildContext context, Meal meal)? openMeal;

  /// Runs the check as the page opens: it was opened to see the photos
  /// Today counts. (The check itself sends nothing to the AI.)
  final bool checkNow;

  /// A check has finished and its photos are on the page.
  final VoidCallback? onChecked;

  /// Android (UiServices.analysisKeepAlive): a bulk Log/Retry is ONE
  /// analysis from its first photo to its last (owner decision 9). Each
  /// photo is kept alive by the pipeline for its own turn, but between two
  /// of them, while the next original is read, nothing else is in flight:
  /// the shell handed root Back back to Android (where Android finished the
  /// activity, the rest of the batch went with it) and the keep-alive job
  /// was cancelled mid-batch. The run holds one request for the whole
  /// batch: Back stays held until the last photo is done, and the job has a
  /// live request between photos for the batch's first 3 minutes (the
  /// native cap; past it, the next photo's own request starts a job again
  /// at once). Each photo's own requests still get their full cap. Null on
  /// iPhone and in tests that are about something else.
  final AnalysisKeepAlive? keepAlive;

  @override
  State<CoverageScreen> createState() => _CoverageScreenState();
}

enum _Phase { idle, scanning, done, acting }

class _CoverageScreenState extends State<CoverageScreen> {
  static const int _minDays = 1, _maxDays = 30;
  _Phase _phase = _Phase.idle;
  late int _days = widget.initialLookbackDays.clamp(_minDays, _maxDays);
  CoverageReport? _report;
  String? _error;

  /// Why the last bulk run stopped early ([_stopLine]). It stays on the
  /// page, through the check that follows the run too, until Run check or
  /// the next run: a snackbar was gone before its reason could be read.
  String? _stopNote;
  int _progressDone = 0;
  int _progressTotal = 0;
  int _actedOn = 0;
  // FUTURE-cached: dedupes in-flight fetches across rebuilds (the bytes
  // cache alternative re-fired a platform call per rebuild until resolve).
  final Map<String, Future<Uint8List?>> _thumbCache = {};

  /// Tiles rendered per section; an audit can return hundreds of missing
  /// photos and building them all eagerly fires that many thumbnail
  /// fetches in one frame.
  static const int _maxTiles = 60;

  /// How many of a list are shown, by its title's list ([_tileSection]
  /// more); [_maxTiles] until the user asks for more.
  final Map<String, int> _shown = {};

  /// A consent question or a confirmation of a button here is on its way: a
  /// second tap meanwhile sent every photo to the AI twice.
  bool _asking = false;

  /// The photos the user has picked (asset ids), in any of the lists: the
  /// bar at the bottom ([_pickedBar]) is for them. Run check starts without
  /// any; the check after a run keeps those that were not part of it.
  final Set<String> _picked = {};

  /// The photo whose original is being read for the form to enter its meal
  /// by hand, until that form closes. An original in iCloud takes its time:
  /// a second tap meanwhile opened a second form over the first.
  String? _opening;

  /// The list of the logged photos is open.
  bool _loggedShown = false;

  /// FUTURE-cached like [_thumbCache]; read again once a meal was opened.
  final Map<int, Future<Meal?>> _mealCache = {};

  @override
  void initState() {
    super.initState();
    if (widget.auditor.sending.value case final run?) {
      // Started here before the page was left.
      _phase = _Phase.acting;
      _progressDone = run.done;
      _progressTotal = run.total;
      widget.auditor.sending.addListener(_followRun);
    } else if (widget.checkNow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_runAudit());
      });
    }
  }

  @override
  void dispose() {
    widget.auditor.sending.removeListener(_followRun);
    super.dispose();
  }

  /// A run that was going as the page opened: its progress, and once it has
  /// ended a check, for what came of it.
  void _followRun() {
    final run = widget.auditor.sending.value;
    if (run != null) {
      setState(() {
        _progressDone = run.done;
        _progressTotal = run.total;
      });
      return;
    }
    widget.auditor.sending.removeListener(_followRun);
    unawaited(_runAudit());
  }

  /// [ask], unless a question of an earlier tap is still open.
  Future<void> _askOnce(Future<void> Function() ask) async {
    if (_asking || _phase == _Phase.acting) return;
    _asking = true;
    try {
      await ask();
    } finally {
      _asking = false;
    }
  }

  /// The Run check button.
  Future<void> _runCheck() {
    setState(() {
      _stopNote = null;
      _picked.clear();
      _shown.clear();
    });
    return _runAudit();
  }

  Future<void> _runAudit() async {
    final granted = await widget.requestPhotoPermission();
    if (!mounted) return;
    if (!granted) {
      setState(() => _error = context.l10n.covPermissionRequired);
      return;
    }
    setState(() {
      _phase = _Phase.scanning;
      _error = null;
      _report = null;
      _mealCache.clear();
      _progressDone = 0;
      _progressTotal = 0;
    });
    try {
      final report = await widget.auditor.audit(
        lookbackDays: _days,
        shouldContinue: () => mounted,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _progressDone = done;
            _progressTotal = total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _report = report;
        _picked.retainAll({
          for (final list in [
            report.missing,
            report.skippedNonFood,
            report.failed,
          ])
            for (final item in list) item.assetId,
        });
        _phase = _Phase.done;
      });
      widget.onChecked?.call();
    } catch (e) {
      // The raw error is for the log; the page says one translated
      // sentence and Run check runs it again, as Day detail does (L4).
      // sqflite's text is English and carries the statement and its
      // arguments (a photo's md5).
      debugPrint('Coverage: check failed: $e');
      if (!mounted) return;
      setState(() {
        _phase = _Phase.idle;
        _error = context.l10n.covCheckFailed;
      });
    }
  }

  /// Bulk actions are SLOW and spend the user's model budget: each photo is
  /// a full analysis (~20-25 s through the own-server/Claude provider), run
  /// one at a time behind the shared FIFO. Twenty photos is eight minutes.
  /// Ask first, with the real numbers, and let them back out. Not for [one]
  /// photo the user has picked: its button says the same.
  Future<bool> _confirmBulk(List<CoverageItem> items, String verb,
      {required bool one}) async {
    // Refuse when no analysis can succeed. This is not politeness: a paused
    // or key-less run still RESERVES each photo (a deliberate re-add
    // reclaims 'skipped'), then releases it — and releasing a row that
    // reserve had just flipped to 'processing' DELETES it. The tombstones
    // that mark "the model already saw this and said no" would all
    // disappear, without a single model call, and the next full-window
    // catch-up would re-analyze every one of them.
    if (!widget.canAnalyze()) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context)
          .showSnackBar(messageBar(context.l10n.covNoAnalysis));
      return false;
    }
    // App Store 5.1.2(i): these photos go to the AI — permission first.
    if (!await widget.ensureConsent(context)) return false;
    if (!mounted) return false;
    if (one) return true;
    final minutes = (items.length * 22 / 60).ceil();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => appAlertDialog(
        title: Text(ctx.l10n.covBulkTitle(verb, items.length)),
        content: Text(ctx.l10n.covBulkBody(minutes, items.length)),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(ctx.l10n.cancel)),
          FilledButton(
              key: const Key('confirmBulkAction'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(verb)),
        ],
      ),
    );
    return ok ?? false;
  }

  /// Push [items] through the pipeline one at a time, with progress. The
  /// screen re-audits afterwards so the summary reflects reality, not hope.
  ///
  /// The oldest photo first, as the scans do, while the list on screen
  /// stays newest first: leftovers can only be taken off a meal that is
  /// already logged, so the photo of a plate goes before the photo of what
  /// was left of it.
  Future<void> _processAll(List<CoverageItem> items, String label) async {
    // Both captured before the awaits below: the app has one messenger, so
    // it can still say how the run ended once this screen is gone.
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _phase = _Phase.acting;
      _stopNote = null;
      _actedOn = 0;
      _progressDone = 0;
      _progressTotal = items.length;
    });
    var failures = 0;
    var noFood = 0;
    var attempted = 0;
    var stopped = false;
    // The failure that ended the run, when one did. The canAnalyze() stop
    // really is "quota pause or missing key"; a retryable failure is not —
    // on the Claude Plan it is usually a busy or unreachable server — so
    // that stop names its own reason instead of sending the user to a key
    // that is fine.
    PhotoOutcome? stopOutcome;
    final oldestFirst = [...items]
      ..sort((a, b) => a.createDate.compareTo(b.createDate));
    final sending = widget.auditor.sending;
    sending.value = (done: 0, total: items.length);
    Future<void> run() async {
      for (final item in oldestFirst) {
        // Re-checked EVERY iteration, not once up front: photo 1's
        // daily-quota 429 arms the pause latch mid-batch, and every photo
        // pushed after that is reserved (reclaiming its skipped/failed
        // tombstone), makes zero model calls, then released — and releasing
        // a just-reclaimed row DELETES it. Stopping here is what keeps rows
        // 2..N in the ledger.
        if (!widget.canAnalyze()) {
          stopped = true;
          break;
        }
        final photo = await widget.auditor.loadForProcessing(item);
        attempted++;
        if (photo == null) {
          failures++;
        } else {
          final outcome = await widget.processPhoto(photo);
          if (outcome.kind == PhotoOutcomeKind.failed) {
            failures++;
            // The photos behind it would fail the same way (endsPhotoRun),
            // and this one's reservation was released, not burned, so its
            // tombstone is already gone. Cap the damage at one row.
            if (endsPhotoRun(outcome)) {
              stopOutcome = outcome;
              stopped = true;
              if (mounted) setState(() => _progressDone = attempted);
              break;
            }
          } else if (outcome.kind == PhotoOutcomeKind.skipped &&
              (outcome.reason == null ||
                  outcome.reason == notFoodLocalReason)) {
            noFood++;
          }
        }
        // It has its answer. One that a stop let go stays picked, with
        // those behind it: they are what is to be run again.
        _picked.remove(item.assetId);
        sending.value = (done: attempted, total: items.length);
        // Keep going even if the user left: the confirmation promised the
        // work continues, and abandoning photos 4..21 mid-run would leave
        // their ledger rows churned for nothing. Only the UI updates need a
        // mounted screen. (Photos already enqueued are the pipeline's
        // business anyway.)
        if (!mounted) continue;
        setState(() {
          _actedOn++;
          _progressDone = _actedOn;
        });
      }
    }

    // Android: the whole batch is one request kept alive, Back held at the
    // root included, even once the user has left this screen ([keepAlive]).
    final keepAlive = widget.keepAlive;
    try {
      if (keepAlive == null) {
        await run();
      } else {
        await keepAlive.guard(run);
      }
    } finally {
      sending.value = null;
    }
    final stop = stopOutcome;
    final line = stop != null
        ? _stopLine(l, stop, label, attempted, items.length)
        : stopped
            ? l.covStopped(
                label, attempted, items.length, items.length - attempted)
            : failures > 0
                ? l.covDoneFailures(label, failures, items.length)
                : noFood == items.length
                    ? l.covDoneNoFood(noFood)
                    : joinSentences(l, [
                        l.covDone(label, items.length),
                        if (noFood > 0) l.covDoneSomeNoFood(noFood),
                      ]);
    if (!mounted) {
      // The user left, as the confirmation says they may, and nothing else
      // says that the run stopped. The page's name goes first: the line says
      // to run "this" again, or names a list of the page. After a clean
      // finish nothing more is said: its meals were, one by one.
      if (messenger.mounted && (stopped || failures > 0)) {
        final colon = l.localeName.startsWith('zh') ? '：' : ': ';
        messenger.showSnackBar(
            messageBar('${l.settingsRowCoverage}$colon$line'));
      }
      return;
    }
    if (stopped) {
      setState(() => _stopNote = line);
    } else {
      messenger.showSnackBar(messageBar(line));
    }
    await _runAudit();
  }

  /// What is said of the failure [stop] that ended a run at photo
  /// [attempted] of [total].
  String _stopLine(AppLocalizations l, PhotoOutcome stop, String label,
      int attempted, int total) {
    // With Watch Camera Roll off nothing makes the retry that the reason
    // would promise. Said of the last photo too: it was let go, so there
    // is one to run again.
    if (promisesRetry(stop) && !widget.watcherOn()) {
      // The own server's failed handshake fails the same way until its
      // cause is fixed: the likely ones, not "run this again later".
      final certificate = isServerCertificateMessage(stop.message);
      if (certificate || isServerNotHttpsMessage(stop.message)) {
        return l.covStoppedNoRetryHttps(
            label, attempted, total, certificate ? 'certificate' : 'notHttps');
      }
      final reason = retryReason(l, stop);
      if (reason != null) {
        return l.covStoppedNoRetry(label, attempted, total, reason);
      }
    }
    final why = outcomeBody(l, stop);
    // Stopped on the LAST photo: nothing remains, so no "the remaining 0
    // photos … run this again later" (U13).
    return attempted == total
        ? l.covStoppedLast(label, attempted, total, why)
        : l.covStoppedBecause(label, attempted, total, why, total - attempted);
  }

  /// A "not food" tombstone or a permanent failure is otherwise a dead end:
  /// re-analysis repeats the verdict, so the only real remedy is letting the
  /// user enter the meal (the add flow offers the same for both).
  Future<void> _logManually(CoverageItem item) async {
    final open = widget.logManually;
    if (open == null || _opening != null) return;
    setState(() => _opening = item.assetId);
    var saved = false;
    try {
      final photo = await widget.auditor.loadForProcessing(item);
      if (!mounted) return;
      if (photo == null) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.covPhotoUnreadable)));
        return;
      }
      saved = await open(photo);
    } finally {
      if (mounted) setState(() => _opening = null);
    }
    if (saved && mounted) await _runAudit();
  }

  void _pick(CoverageItem item) => setState(() {
        if (!_picked.remove(item.assetId)) _picked.add(item.assetId);
      });

  /// The button of a list, for all of [items].
  Widget _action({
    required Key key,
    required List<CoverageItem> items,
    required bool busy,
    required String all,
    required String verb,
    required String label,
  }) =>
      FilledButton.tonal(
        key: key,
        onPressed: busy
            ? null
            : () => _askOnce(() async {
                  if (await _confirmBulk(items, verb, one: false)) {
                    await _processAll(items, label);
                  }
                }),
        child: Text(all),
      );

  /// While photos are picked: a button for each list's picked ones, at the
  /// bottom of the screen, where it is in reach from any place in the list.
  Widget? _pickedBar(CoverageReport report) {
    final l = context.l10n;
    final buttons = <Widget>[];
    for (final (key, items, picked, verb, label) in [
      (
        const Key('logPicked'),
        report.missing,
        l.covLogPicked,
        l.covVerbLog,
        l.covProgLogging
      ),
      (
        const Key('reanalyzePicked'),
        report.skippedNonFood,
        l.covAnalyzePicked,
        l.covAnalyzeAgain,
        l.covProgReanalyzing
      ),
      (
        const Key('retryPicked'),
        report.failed,
        l.covRetryPicked,
        l.covVerbRetry,
        l.covProgRetrying
      ),
    ]) {
      final some = [
        for (final item in items)
          if (_picked.contains(item.assetId)) item,
      ];
      if (some.isEmpty) continue;
      if (buttons.isNotEmpty) buttons.add(const SizedBox(height: AppSpace.s8));
      buttons.add(FilledButton(
        key: key,
        onPressed: _opening != null
            ? null
            : () => _askOnce(() async {
                  if (await _confirmBulk(some, verb, one: some.length == 1)) {
                    await _processAll(some, label);
                  }
                }),
        child: Text(picked(some.length), textAlign: TextAlign.center),
      ));
    }
    if (buttons.isEmpty) return null;
    final colors = context.colors;
    return DecoratedBox(
      key: const Key('coveragePickedBar'),
      decoration: BoxDecoration(
        color: colors.cell,
        border: Border(
            top: BorderSide(
                color: colors.separator, width: hairlineWidth(context))),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: kGroupInset, vertical: AppSpace.s8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: buttons,
          ),
        ),
      ),
    );
  }

  Future<Meal?> _mealFor(int id) => _mealCache.putIfAbsent(id, () async {
        try {
          return await widget.mealOf?.call(id);
        } catch (_) {
          return null; // the row still shows its photo and time
        }
      });

  Future<void> _openMeal(Meal meal) async {
    await widget.openMeal?.call(context, meal);
    bool gone;
    try {
      gone = await widget.mealOf?.call(meal.id) == null;
    } catch (_) {
      gone = false; // not known: its row is read again below
    }
    if (!mounted) return;
    // Deleted there: its photo is no longer one of the logged ones.
    if (gone) return _runAudit();
    // As it is now: corrected or moved.
    setState(() {
      _mealCache.remove(meal.id);
    });
  }

  /// The photos that became meals, each with its meal: closed at first, so
  /// the ones that need the user stay on top.
  Widget _loggedSection(List<CoverageItem> items, {required bool busy}) {
    final l = context.l10n;
    if (!_loggedShown) {
      return GroupedSection(
        header: l.covLogged(items.length),
        separatorInset: AppSpace.rowH,
        children: [
          GroupedRow(
            key: const Key('coverageShowLogged'),
            title: l.covShowLogged,
            showChevron: false,
            trailing: Icon(Icons.expand_more_rounded,
                color: context.colors.secondaryLabel),
            onTap: () => setState(() => _loggedShown = true),
          ),
        ],
      );
    }
    return _tileSection(
      title: l.covLogged(items.length),
      items: items,
      list: 'logged',
      moreText: l.covMoreNotFood,
      tile: (item) => FutureBuilder<Meal?>(
        future: item.mealId == null ? null : _mealFor(item.mealId!),
        builder: (context, snap) => _PhotoTile(
          item: item,
          thumb: _thumbFor(item),
          meal: snap.data,
          onTap: switch (snap.data) {
            final meal? when !busy && widget.openMeal != null => () =>
                _openMeal(meal),
            _ => null,
          },
        ),
      ),
    );
  }

  Future<Uint8List?> _thumbFor(CoverageItem item) =>
      _thumbCache.putIfAbsent(item.assetId,
          () => widget.library?.thumbnailByAssetId(item.assetId) ??
              Future.value(null));

  /// One list of photos (never scanned / judged not food / failed): a
  /// header with its bulk action, the tiles in a grouped cell, the help
  /// text and the "…and N more" line under it.
  ///
  /// The header, each tile and each line under the tiles are semantics
  /// nodes of their own (container), in the order they are drawn, as in
  /// GroupedSection: the section is one item of the screen's list, and
  /// inside a list item whatever did not conflict merged into the item's
  /// node. With one photo judged not food, the header, the photo and the
  /// help were ONE heading-button with the photo's tap (C29). The action
  /// button is a container of its own already.
  Widget _tileSection({
    required String title,
    Widget? action,
    String? help,
    required List<CoverageItem> items,
    required Widget Function(CoverageItem item) tile,
    String Function(int more)? moreText,
    required String list,
  }) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final shown = items.take(_shown[list] ?? _maxTiles).toList();
    final more = items.length - shown.length;
    final next = more < _maxTiles ? more : _maxTiles;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          kGroupInset, AppSpace.sectionTop, kGroupInset, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(
                left: AppSpace.rowH, bottom: AppSpace.headerToCells),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpace.s8,
              runSpacing: AppSpace.s4,
              children: [
                Semantics(
                  header: true,
                  headingLevel: sectionHeadingLevel,
                  container: true,
                  child: Text(title,
                      style: theme.textTheme.titleSmall
                          ?.copyWith(color: colors.secondaryLabel)),
                ),
                ?action,
              ],
            ),
          ),
          Material(
            color: colors.cell,
            borderRadius: BorderRadius.circular(kCellRadius),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < shown.length; i++) ...[
                  if (i > 0)
                    Padding(
                      // Past the thumbnail and the room beside it.
                      padding: const EdgeInsets.only(
                          left: AppSpace.rowH + _PhotoTile.thumbSize + 16),
                      child: Divider(
                          height: hairlineWidth(context),
                          thickness: hairlineWidth(context),
                          color: colors.separator),
                    ),
                  KeyedSubtree(
                    key: ValueKey('coveragePhoto_${shown[i].assetId}'),
                    child: tile(shown[i]),
                  ),
                ],
                if (more > 0) ...[
                  Divider(
                      height: hairlineWidth(context),
                      thickness: hairlineWidth(context),
                      color: colors.separator),
                  GroupedRow(
                    key: Key('coverageMore_$list'),
                    title: context.l10n.covShowMore(next),
                    showChevron: false,
                    trailing: Icon(Icons.expand_more_rounded,
                        color: colors.secondaryLabel),
                    onTap: () =>
                        setState(() => _shown[list] = shown.length + next),
                  ),
                ],
              ],
            ),
          ),
          for (final line in [
            ?help,
            if (more > 0 && moreText != null) moreText(more),
          ])
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.footerSide,
                  AppSpace.cellsToFooter, AppSpace.footerSide, 0),
              child: Semantics(
                container: true,
                child: Text(line,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: colors.secondaryLabel)),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final l = context.l10n;
    // Only over the days it was made for: with the slider moved on, "All 4
    // photos are accounted for" stood for days nobody had checked. Back on
    // those days it is there again.
    final report = _report?.windowDays == _days ? _report : null;
    final running = _phase == _Phase.scanning || _phase == _Phase.acting;
    final busy = running || _opening != null;
    // A photo to pick for the bar at the bottom; with [manual], also to enter
    // by hand. Not while a bulk run is going: a manual save re-ran the audit
    // mid-run and re-enabled Log all / Retry all under it (B20).
    Widget toPick(CoverageItem item, {bool manual = false}) => _PhotoTile(
          item: item,
          thumb: _thumbFor(item),
          picked: _picked.contains(item.assetId),
          onTap: busy ? null : () => _pick(item),
          opening: _opening == item.assetId,
          onEnter: !manual || busy || widget.logManually == null
              ? null
              : () => _logManually(item),
        );
    final canIncrease = !busy && _days < _maxDays;
    final canDecrease = !busy && _days > _minDays;
    return Scaffold(
      backgroundColor: pageColor(context),
      appBar: AppBar(title: PageTitle(context.l10n.covTitle)),
      bottomNavigationBar:
          report == null || running ? null : _pickedBar(report),
      body: ListView(
        padding: EdgeInsets.only(bottom: scrollEndInset(context)),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(kGroupInset + AppSpace.rowH,
                AppSpace.s8, kGroupInset + AppSpace.rowH, 0),
            child: Text(
              context.l10n.covIntro(_days),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: colors.secondaryLabel),
            ),
          ),
          GroupedCard(
            padding: const EdgeInsets.all(AppSpace.cardPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      // Read as the window and its days: on its own the
                      // slider said '21%' with no name on an iPhone (the
                      // Cupertino slider has no semantic formatter) and
                      // its value label, '7 d', as its name on Android. A
                      // screen reader's swipe up / down moves it a day, as
                      // the lookback sheet's does (settings_screen.dart).
                      child: Semantics(
                        container: true,
                        excludeSemantics: true,
                        slider: true,
                        enabled: !busy,
                        label: context.l10n.covWindowLabel,
                        value: context.l10n.lookbackDays(_days),
                        increasedValue: canIncrease
                            ? context.l10n.lookbackDays(_days + 1)
                            : null,
                        decreasedValue: canDecrease
                            ? context.l10n.lookbackDays(_days - 1)
                            : null,
                        onIncrease:
                            canIncrease ? () => setState(() => _days++) : null,
                        onDecrease:
                            canDecrease ? () => setState(() => _days--) : null,
                        child: Slider.adaptive(
                          key: const Key('coverageWindowSlider'),
                          value: _days.toDouble(),
                          min: _minDays.toDouble(),
                          max: _maxDays.toDouble(),
                          divisions: _maxDays - _minDays,
                          label: context.l10n.covDaysShort(_days),
                          onChanged: busy
                              ? null
                              : (v) => setState(() => _days = v.round()),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpace.s8),
                    // Drawn only: the slider above says its days in full
                    // ('2 days'). Read, '2 d' merged into the card and was
                    // heard first, ahead of the slider and the button.
                    ExcludeSemantics(
                      child: Text(context.l10n.covDaysShort(_days),
                          style: context.nums.value
                              .copyWith(color: colors.label)),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.s12),
                FilledButton.icon(
                  key: const Key('runCoverageCheck'),
                  onPressed: busy ? null : _runCheck,
                  icon: const Icon(Icons.fact_check_outlined),
                  label: Text(_phase == _Phase.scanning
                      ? context.l10n.covChecking
                      : _phase == _Phase.acting
                          ? context.l10n.working
                          : context.l10n.covRun),
                ),
                if (running) ...[
                  const SizedBox(height: AppSpace.s12),
                  // The bar and its count are one stop of their own, read
                  // after the button as drawn: merged into the card, they
                  // were its label and value, read before the slider.
                  Semantics(
                    container: true,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LinearProgressIndicator(
                          key: const Key('coverageProgress'),
                          value: _progressTotal == 0
                              ? null
                              : _progressDone / _progressTotal,
                        ),
                        const SizedBox(height: AppSpace.s4),
                        Text('$_progressDone / $_progressTotal',
                            style: context.nums.inline
                                .copyWith(color: colors.secondaryLabel)),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_stopNote != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  kGroupInset, AppSpace.s12, kGroupInset, 0),
              child: ReplyNote(
                  key: const Key('coverageStopped'), message: _stopNote!),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(kGroupInset + AppSpace.rowH,
                  AppSpace.s12, kGroupInset + AppSpace.rowH, 0),
              child: Text(_error!,
                  key: const Key('coverageError'),
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: colors.danger)),
            ),
          if (report != null) ...[
            _SummaryCard(report: report),
            if (report.missing.isNotEmpty)
              _tileSection(
                title: context.l10n.covNeverScanned(report.missing.length),
                action: _action(
                  key: const Key('logAllMissing'),
                  items: report.missing,
                  busy: busy,
                  all: l.covLogAll,
                  verb: l.covVerbLog,
                  label: l.covProgLogging,
                ),
                help: l.covMissingHelp,
                items: report.missing,
                list: 'missing',
                tile: toPick,
                moreText: l.covMoreLogAll,
              ),
            if (report.skippedNonFood.isNotEmpty)
              _tileSection(
                title: context.l10n
                    .covJudgedNotFood(report.skippedNonFood.length),
                // A 'skipped' tombstone is permanent for the automated
                // path, so improved rules (e.g. now admitting takeout
                // order screenshots) would never revisit these on their
                // own. A DELIBERATE re-add reclaims skipped rows
                // (spec §2.3) — which is exactly what this does.
                action: _action(
                  key: const Key('reanalyzeAllSkipped'),
                  items: report.skippedNonFood,
                  busy: busy,
                  all: l.covAnalyzeAgain,
                  verb: l.covAnalyzeAgain,
                  label: l.covProgReanalyzing,
                ),
                help: context.l10n.covNotFoodHelp,
                items: report.skippedNonFood,
                list: 'skippedNonFood',
                tile: (item) => toPick(item, manual: true),
                moreText: context.l10n.covMoreNotFood,
              ),
            // A ledgered 'failed' is a NON-retryable verdict (decode
            // failure, oversize, a coded 400, "no usable result"), so
            // Retry all usually repeats it at another model call each
            // time. Same escape hatch as the add flow's
            // canLogManually = skipped || failed.
            if (report.failed.isNotEmpty)
              _tileSection(
                title: context.l10n.covFailedEarlier(report.failed.length),
                action: _action(
                  key: const Key('retryAllFailed'),
                  items: report.failed,
                  busy: busy,
                  all: l.covRetryAll,
                  verb: l.covVerbRetry,
                  label: l.covProgRetrying,
                ),
                help: context.l10n.covFailedHelp,
                items: report.failed,
                list: 'failed',
                tile: (item) => toPick(item, manual: true),
                moreText: l.covMoreRetryAll,
              ),
            if (report.logged.isNotEmpty && widget.mealOf != null)
              _loggedSection(report.logged, busy: busy),
          ],
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.report});
  final CoverageReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.colors;
    // A failed photo is not "accounted for": the success check over
    // '… · 1 failed' contradicted itself (U13).
    final ok = report.fullyCovered && report.failed.isEmpty;
    final onlyFailed = report.fullyCovered && report.failed.isNotEmpty;
    final warn = TextStyle(color: colors.danger);
    return GroupedCard(
      key: const Key('coverageSummary'),
      margin: const EdgeInsets.fromLTRB(
          kGroupInset, AppSpace.s16, kGroupInset, 0),
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Icon(
                    ok ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                    size: 22,
                    color: ok ? colors.success : colors.secondaryLabel),
              ),
              const SizedBox(width: AppSpace.s8),
              Expanded(
                child: Text(
                  ok
                      ? context.l10n.covAllAccounted(report.scanned)
                      : onlyFailed
                          ? context.l10n.covSummaryFailed(
                              report.scanned, report.failed.length)
                          : context.l10n.covSummary(
                              report.scanned, report.missing.length),
                  style: theme.textTheme.titleSmall
                      ?.copyWith(color: colors.label),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.s8),
          Text(
            [
              context.l10n.covLoggedAsMeals(report.logged.length),
              context.l10n.covNotFoodCount(report.skippedNonFood.length),
              // Read-only: the deduction already lives on the meal, and a
              // re-analysis would log the remains as a second meal.
              if (report.leftoverApplied > 0)
                  context.l10n.covLeftoverCount(report.leftoverApplied),
              // Kept out by the Meta glasses photos switch, not missed:
              // no tiles and no Log all for them.
              if (report.glassesOff.isNotEmpty)
                  mainlandEdition
                      ? context.l10n.covGlassesOffCountMainland(
                          report.glassesOff.length)
                      : context.l10n
                          .covGlassesOffCount(report.glassesOff.length),
              if (report.failed.isNotEmpty)
                  context.l10n.covFailedCount(report.failed.length),
              if (report.deleted > 0)
                  context.l10n.covDeletedCount(report.deleted),
              if (report.inFlight > 0)
                  context.l10n.covInFlightCount(report.inFlight),
              if (report.unreadable > 0)
                  context.l10n.covUnreadableCount(report.unreadable),
              if (report.tooLargeToAnalyze > 0)
                  context.l10n.covTooLargeCount(report.tooLargeToAnalyze),
            ].join(' · '),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: colors.secondaryLabel),
          ),
          if (report.limitedAccess)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.s8),
              child: Text(
                context.l10n.covLimitedAccess,
                style: theme.textTheme.bodySmall?.merge(warn),
              ),
            ),
          if (report.truncated)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.s8),
              child: Text(
                context.l10n.covTruncated,
                style: theme.textTheme.bodySmall?.merge(warn),
              ),
            ),
        ],
      ),
    );
  }
}

/// One photo: what it shows, large enough to tell a plate from a
/// screenshot, and when it was taken (nobody knows a photo by its file
/// name). A logged one is named by its [meal].
class _PhotoTile extends StatelessWidget {
  const _PhotoTile({
    required this.item,
    required this.thumb,
    this.onTap,
    this.picked,
    this.onEnter,
    this.opening = false,
    this.meal,
  });

  final CoverageItem item;
  final Future<Uint8List?> thumb;
  final VoidCallback? onTap;

  /// Whether the user has picked it; null: it is not one to pick.
  final bool? picked;

  /// Opens the form to enter its meal by hand; null shows no pencil.
  final VoidCallback? onEnter;

  /// The original for that form is on its way.
  final bool opening;

  final Meal? meal;

  /// A one-line [ListTile] gives its leading widget no more height.
  static const double thumbSize = 56;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = context.colors;
    final picked = this.picked;
    final meal = this.meal;
    // In the app's short date and clock ('Jul 26 8:05 AM', '7月26日 08:05'):
    // built by hand it was raw ISO and 24-hour even on a 12-hour English
    // phone.
    final taken =
        '${AppFormats.shortDate(context, isoDate(item.createDate))} '
        '${AppFormats.time(context, TimeOfDay.fromDateTime(item.createDate))}';
    Widget box(Widget child) => ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.m),
          child: SizedBox.square(dimension: thumbSize, child: child),
        );
    final picture = FutureBuilder<Uint8List?>(
      future: thumb,
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) {
          return box(ColoredBox(
            color: colors.fill,
            child: Icon(Icons.photo_outlined,
                size: 22, color: colors.secondaryLabel),
          ));
        }
        return box(Image.memory(bytes, fit: BoxFit.cover));
      },
    );
    final buttons = picked == null
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (opening)
                const SizedBox.square(
                    dimension: kMinInteractiveDimension,
                    child: Center(child: SmallSpinner(size: 20)))
              else if (onEnter != null)
                IconButton(
                  onPressed: onEnter,
                  tooltip: l.covEnterYourself,
                  icon:
                      Icon(Icons.edit_outlined, size: 20, color: colors.accent),
                ),
              Icon(
                picked
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 24,
                color: picked ? colors.accent : colors.tertiaryLabel,
              ),
            ],
          );
    // Beside the picture and the buttons the largest sizes left the words
    // one to a line: there they go under them.
    final large = isLargeText(context);
    final name = unitText(
        l,
        meal == null
            ? taken
            : mealDescription(meal.analysis, fallback: l.nlUnnamedMeal),
        style: theme.textTheme.bodyLarge?.copyWith(color: colors.label),
        maxLines: meal == null || large ? null : 2,
        overflow: meal == null || large ? null : TextOverflow.ellipsis);
    return Semantics(
      container: true,
      checked: picked,
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.rowH),
        // Room above and under the picture, which a one-line tile gives none.
        minTileHeight: thumbSize + 2 * AppSpace.s8,
        minVerticalPadding: AppSpace.s8,
        leading: large ? null : picture,
        title: large
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [picture, const Spacer(), ?buttons]),
                  const SizedBox(height: AppSpace.s4),
                  name,
                ],
              )
            : name,
        subtitle: meal == null
            ? null
            : unitText(
                l,
                '~${l.kcalAmount(displayTotalCalories(meal.analysis))}'
                ' · $taken',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: colors.secondaryLabel)),
        trailing: large ? null : buttons,
      ),
    );
  }
}

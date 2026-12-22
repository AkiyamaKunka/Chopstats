/// The Body tab: weight history + girth measurements (waist / chest / hip).
///
/// Weight rides the parity `body_weight` table (spec §7.1 — one canonical
/// weigh-in per day, which the NL executor has been writing all along with
/// no UI to show for it). Measurements are app-only (spec §9): the server
/// tracks weight, not girth. Under the weight, when it has something to say,
/// stands the log check: the food log next to the scale
/// (core/log_check_logic.dart).
///
/// Design rules follow the app's chart idiom (macro_chart.dart): hand-drawn
/// CustomPainter, one hue per series, recessive axes, selective labels
/// (min / max), identity never colour-alone. Dates are shown short
/// ('Oct 30' / '10月30日'); storage keeps ISO.
library;

import 'dart:async' show Timer;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/coerce.dart' show addCalendarDays, isoDate;
import '../../core/contracts.dart';
import '../../core/history_logic.dart' show HistoryRange;
import '../../core/log_check_logic.dart';
import '../app_formats.dart';
import '../l10n.dart';
import '../large_text.dart';
import '../meal_edit_logic.dart' show isRealIsoDate;
import '../services.dart' show SettingsStore;
import '../theme/app_dialog.dart';
import '../theme/app_theme.dart' show AppButtonStyles;
import '../theme/tokens.dart';
import '../unit_text.dart' show unitText;
import '../units.dart';
import '../widgets/grouped.dart';
import '../widgets/log_check_card.dart';
import '../widgets/pickers.dart';
import '../widgets/range_tabs.dart';
import '../widgets/states.dart';
import '../widgets/weight_trend_painter.dart';
import '../write_failure_text.dart';
import 'log_body_sheet.dart';

/// How far back the Log sheet's date picker reaches at least (U18); it
/// reaches further when an older entry exists, so every entry can be
/// opened. The page therefore loads ALL body data up to today, not a
/// window: every day the picker can reach must be loaded, so its prefill
/// guards the full-row measurements upsert, and a back-filled day shows
/// up in History and the chart. (It was a 365-day window; nothing hides
/// that the last entry is old either way. One row per day, and P2 keeps
/// each history row's lookups O(1).)
const int kBodyBackfillYears = 2;

/// The lower bound that loads everything (ISO dates compare as strings).
const String _kAllTime = '0000-01-01';

class BodyScreen extends StatefulWidget {
  const BodyScreen({super.key, required this.dao, this.settings, this.clock});
  final MealsDao dao;

  /// For the units preference; null (tests that predate it) means metric.
  final SettingsStore? settings;

  /// Test seam; defaults to [DateTime.now].
  final DateTime Function()? clock;

  @override
  State<BodyScreen> createState() => BodyScreenState();
}

class BodyScreenState extends State<BodyScreen> {
  List<WeightEntry> _weights = const [];
  List<BodyMeasurements> _measurements = const [];

  /// Every date carrying any data, newest first, and the per-date lookups.
  /// Computed once per reload (P2): a getter rebuilt and re-sorted the
  /// date set about six times per history row, so a year of weigh-ins
  /// cost 2,191 sorts per build. One row per date (UNIQUE per day) makes
  /// the maps equal to the old first-match scans.
  List<String> _dates = const [];
  Map<String, WeightEntry> _weightBy = const {};
  Map<String, BodyMeasurements> _measurementsBy = const {};
  bool _loading = true;

  /// The last read failed: the page shows the error and Retry instead of
  /// data it may not have, and no Log button (see build).
  bool _loadFailed = false;

  /// What the log check says; null: nothing.
  LogCheck? _logCheck;

  /// How many loads were started, and which of them is on the page, with its
  /// rows or its error. A load that also reads the meals, for the log check,
  /// can end after a newer one that did not have to: it changes nothing then.
  int _loads = 0, _shownLoad = 0;

  /// The weight chart's range, null until one is chosen. The choice stays
  /// while the app is open, as History's does.
  HistoryRange? _range;

  /// The reload a second past the next local midnight ([_armDayRoll]).
  Timer? _dayRoll;

  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    _dayRoll?.cancel();
    super.dispose();
  }

  /// The weight card counts its 7-day average back from today, so a page
  /// left open is read again a second past the next LOCAL midnight, by the
  /// rules of History's roll (history_screen.dart _armDayRoll). Every
  /// reload arms the next one: a tap on the tab, and a return to the app
  /// with Body on screen (app.dart didChangeAppLifecycleState).
  void _armDayRoll(DateTime now) {
    _dayRoll?.cancel();
    if (!mounted) return;
    var wait =
        addCalendarDays(now, 1).difference(now) + const Duration(seconds: 1);
    if (wait < const Duration(seconds: 1)) wait = const Duration(seconds: 1);
    _dayRoll = Timer(wait, () {
      if (!mounted) return;
      final state = WidgetsBinding.instance.lifecycleState;
      if (state != null && state != AppLifecycleState.resumed) return;
      reload();
    });
  }

  /// Re-query both tables. Public: the shell calls this on tab selection,
  /// same as the other data tabs (IndexedStack keeps stale state alive).
  Future<void> reload() async {
    final load = ++_loads;
    final now = _now;
    _armDayRoll(now);
    final end = isoDate(now);
    try {
      final weights = await widget.dao.listBodyWeights(_kAllTime, end);
      final measurements =
          await widget.dao.listBodyMeasurements(_kAllTime, end);
      // Before the page is drawn, so that the card does not push the rest
      // down a moment later.
      final logCheck = await _readLogCheck(weights);
      if (!mounted || load < _shownLoad) return;
      setState(() {
        _shownLoad = load;
        _logCheck = logCheck;
        _weights = weights;
        _measurements = measurements;
        _weightBy = {for (final w in weights) w.date: w};
        _measurementsBy = {for (final m in measurements) m.date: m};
        _dates = {..._weightBy.keys, ..._measurementsBy.keys}.toList()
          ..sort((a, b) => b.compareTo(a));
        _loading = false;
        _loadFailed = false;
      });
    } catch (e) {
      // The raw error is for the log; the page says one sentence and
      // offers Retry, as Today and History do. It was a spinner for good.
      debugPrint('Body: load failed: $e');
      if (!mounted || load < _shownLoad) return;
      setState(() {
        _shownLoad = load;
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  /// The log check. The meals are read only when the weigh-ins can say
  /// something and the card was not hidden. Whatever fails here costs the
  /// card, never the page.
  Future<LogCheck?> _readLogCheck(List<WeightEntry> weights) async {
    // Without settings, Hide could not be kept.
    if (widget.settings?.logCheckHidden ?? true) return null;
    try {
      final weeks = logCheckWeeks(weights, _now);
      if (weeks == null) return null;
      return checkLog(
          weeks,
          await widget.dao.dayIntakes(from: weeks.from, to: weeks.until));
    } catch (e) {
      // The error's type only: sqflite's text carries the statement and its
      // arguments, and debugPrint stays in release builds.
      debugPrint('Body: the log check failed (${e.runtimeType})');
      return null;
    }
  }

  Future<void> _hideLogCheck() async {
    await widget.settings?.update(logCheckHidden: true);
    if (mounted) setState(() {});
  }

  WeightEntry? _weightOn(String date) => _weightBy[date];

  BodyMeasurements? _measurementsOn(String date) => _measurementsBy[date];

  /// Whether THIS build renders imperial (en UI + imperial preference).
  bool get _imperial => widget.settings != null &&
      useImperial(context, widget.settings!);

  String _short(BuildContext context, String iso) =>
      AppFormats.shortDate(context, iso, now: _now);

  /// The date picker's first day: [kBodyBackfillYears] back, or the
  /// earliest entry when that is older.
  DateTime _firstLoggable() {
    final now = _now;
    var first = DateTime(now.year - kBodyBackfillYears, now.month, now.day);
    // _dates is newest first; poison rows (not real dates) are skipped.
    for (final d in _dates.reversed) {
      if (!isRealIsoDate(d)) continue;
      final earliest = DateTime.parse(d.trim());
      if (earliest.isBefore(first)) first = earliest;
      break;
    }
    return first;
  }

  /// Opens the Log sheet on [date] (today from the Log button). The sheet's
  /// date row can move it to another day; the sheet then rebuilds for that
  /// day (see [_BodySheetHost]).
  Future<void> _openSheet({String? date}) async {
    final imperial = _imperial; // resolved before the sheet detaches
    // A save that failed part-way (the weight written, the measurements
    // not) keeps the sheet open, and the page re-reads the day at once:
    // the sheet's Delete and its date row read the page, which kept the
    // values from before the save until the sheet closed (a Delete then
    // left the new weight behind). Closed then with a swipe or a tap
    // outside, the page reloads too.
    var wrote = false;
    // showGroupedSheet's title is fixed when the sheet opens, and this one
    // follows the picked date, so the route builds the same GroupedSheet
    // itself (with showGroupedSheet's route settings).
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // Material's drag-to-dismiss and handle pop the sheet past its
      // PopScope, dropping typed values unasked; the sheet draws its own
      // handle, which closes through maybePop (GroupedSheet dragHandle).
      enableDrag: false,
      showDragHandle: false,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      builder: (_) => _BodySheetHost(
        dao: widget.dao,
        initialDate: date ?? isoDate(_now),
        imperial: imperial,
        clock: widget.clock ?? DateTime.now,
        firstDate: _firstLoggable(),
        weightOn: (day) => _weightOn(day)?.kg,
        measurementsOn: _measurementsOn,
        onDelete: _confirmDelete,
        onWrote: () => wrote = true,
        onPartlySaved: reload,
      ),
    );
    // false: the sheet deleted the day, and the page reloaded then.
    if (saved == true || (saved == null && wrote)) await reload();
  }

  /// Asks, then deletes [date]'s weight and measurements. True when
  /// deleted (the page has already reloaded). A delete that fails is
  /// logged and thrown on, with the page reloaded to what is left: the
  /// sheet says so in place, a history row through [_deleteFromRow].
  Future<bool> _confirmDelete(String date) async {
    final hasWeight = _weightOn(date) != null;
    final hasMeasurements = _measurementsOn(date) != null;
    final l = context.l10n;
    final what = hasWeight && hasMeasurements
        ? l.bodyDeleteBoth
        : hasWeight
            ? l.bodyDeleteWeight
            : l.bodyDeleteMeasurements;
    final title = l.bodyDeleteTitle(_short(context, date));
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => appAlertDialog(
        title: Text(title),
        content: Text(l.bodyDeleteBody(what)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l.cancel)),
          FilledButton(
              key: const Key('confirmDeleteBodyDay'),
              style: AppButtonStyles.destructive(context),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.delete)),
        ],
      ),
    );
    if (ok != true) return false;
    try {
      if (hasWeight) await widget.dao.deleteBodyWeight(date);
      if (hasMeasurements) await widget.dao.deleteBodyMeasurements(date);
    } catch (e) {
      // The error's type only, as a failed save: sqflite's text carries
      // the statement and its arguments, and debugPrint stays in release
      // builds. The weight may be gone while the measurements stayed.
      debugPrint('Body: delete failed (${e.runtimeType})');
      await reload();
      rethrow;
    }
    await reload();
    return true;
  }

  /// A history row's delete (its swipe and its VoiceOver action): a
  /// failure says so on the page and the row stays. It went uncaught, and
  /// the row slid back with nothing said.
  Future<bool> _deleteFromRow(String date) async {
    try {
      return await _confirmDelete(date);
    } catch (e) {
      if (mounted) {
        final l = context.l10n;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(writeFailedText(l, e, l.bodyDeleteFailed))));
      }
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final imperial = _imperial;
    final empty = _weights.isEmpty && _measurements.isEmpty;
    // The cards read rows on calendar days only (C17). A card with none is
    // not drawn and leaves no gap; a row stored under other date text
    // keeps its History row.
    final hasWeightCard = _weights.any((w) => _onCalendarDay(w.date));
    final hasMeasurementsCard =
        _measurements.any((m) => _onCalendarDay(m.date));
    final now = _now;
    // Hidden is read here, not at the load: a load that is under way when Hide
    // is tapped does not bring the card back.
    final logCheck =
        widget.settings?.logCheckHidden == false ? _logCheck : null;
    return Scaffold(
      backgroundColor: Colors.transparent,
      // No Log button until the page has loaded, nor after a failed read:
      // the sheet prefills from the day's values, and one opened without
      // them would save today's measurements as a whole row with the
      // untouched ones blank.
      floatingActionButton: _loading || _loadFailed
          ? null
          : FloatingActionButton.extended(
              key: const Key('logBodyButton'),
              // The IndexedStack keeps Today's FAB alive at the same time;
              // the default shared hero tag makes route animations throw.
              heroTag: 'bodyLogFab',
              onPressed: () => _openSheet(),
              icon: const Icon(Icons.add),
              label: Text(l.fabLog),
            ),
      body: CustomScrollView(slivers: [
        appLargeTitleBar(context, title: l.tabBody),
        if (_loading)
          const SliverFillRemaining(
              hasScrollBody: false, child: LoadingState())
        else if (_loadFailed)
          // InlineError's own 16-pt padding lines it up with the title.
          SliverToBoxAdapter(
            child: InlineError(
              key: const Key('bodyLoadError'),
              message: l.bodyLoadFailed,
              onRetry: reload,
              retryKey: const Key('bodyRetry'),
            ),
          )
        else if (empty)
          // EmptyState.sliver keeps growing to the hint's height, so at
          // the largest text sizes it scrolls instead of overflowing. At
          // those sizes the bottom padding lets the hint's last line scroll
          // clear of the Log button (at AX5 it ended underneath it); at
          // normal sizes the centred block never reaches the button, and
          // the padding would only make an empty page scroll.
          SliverPadding(
            padding: EdgeInsets.only(
                bottom: isLargeText(context) ? AppSpace.fabClearance : 0),
            sliver: EmptyState.sliver(
              key: const Key('bodyEmpty'),
              icon: Icons.monitor_weight_rounded,
              title: l.bodyEmptyTitle,
              message: l.bodyEmptyHint,
            ),
          )
        else ...[
          SliverList.list(children: [
            if (hasWeightCard)
              _WeightCard(
                weights: _weights,
                imperial: imperial,
                now: now,
                range: _range,
                onRange: (range) => setState(() => _range = range),
              ),
            if (logCheck != null)
              LogCheckCard(check: logCheck, now: now, onHide: _hideLogCheck),
            if (hasMeasurementsCard)
              _MeasurementsCard(
                measurements: _measurements,
                imperial: imperial,
                now: now,
                top: hasWeightCard ? AppSpace.cardGap : 0,
              ),
          ]),
          // A row per day logged, all time: built as they near the screen.
          // In one Column every reload and tab tap built and laid out them
          // all — 730 after two years of daily weigh-ins, for the three on
          // screen (C1).
          SliverGroupedSection(
            header: l.bodyHistoryHeader,
            separatorInset: AppSpace.separatorInset,
            itemCount: _dates.length,
            itemBuilder: (context, i) =>
                _historyRow(context, _dates[i], imperial),
            findItemIndex: (key) {
              final i = key is ValueKey<String> &&
                      key.value.startsWith(_dismissKey)
                  ? _dates.indexOf(key.value.substring(_dismissKey.length))
                  : -1;
              return i < 0 ? null : i;
            },
            semanticIndexOffset: (hasWeightCard ? 1 : 0) +
                (logCheck != null ? 1 : 0) +
                (hasMeasurementsCard ? 1 : 0),
          ),
          const SliverToBoxAdapter(
              child: SizedBox(height: AppSpace.fabClearance)),
        ],
      ]),
    );
  }

  /// A history row's key: [_dismissKey] and its date.
  static const _dismissKey = 'dismiss';

  Widget _historyRow(BuildContext context, String date, bool imperial) {
    final l = context.l10n;
    return Dismissible(
      key: ValueKey('$_dismissKey$date'),
      direction: DismissDirection.endToStart,
      // Swipe-to-delete (Apple's per-item idiom). The red is the danger
      // FILL under a white glyph (5.38:1 light, 3.41:1 dark); the old
      // error-role tone measured 1.70:1 in dark.
      background: ColoredBox(
        key: const Key('bodyDeleteBackground'),
        color: context.colors.dangerFill,
        child: const Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: EdgeInsetsDirectional.only(end: AppSpace.s20),
            child: Icon(Icons.delete_rounded, color: Color(0xFFFFFFFF)),
          ),
        ),
      ),
      confirmDismiss: (_) => _deleteFromRow(date),
      // A named 'Delete' in VoiceOver's actions rotor: the swipe is only a
      // three-finger scroll to a screen-reader user (A11).
      child: Semantics(
        customSemanticsActions: {
          CustomSemanticsAction(label: l.delete): () => _deleteFromRow(date),
        },
        child: GroupedRow.custom(
          key: Key('bodyDay$date'),
          onTap: () => _openSheet(date: date),
          child: _HistoryRowContent(
            date: _short(context, date),
            weight: _weightOn(date),
            measurements: _measurementsOn(date),
            imperial: imperial,
          ),
        ),
      ),
    );
  }
}

// ─── log sheet ──────────────────────────────────────────────────────

/// The Log body sheet and the day it logs (U18). The screen owns the date:
/// picking another day in the date row builds a NEW [LogBodySheet] for it
/// (keyed by the date), prefilled with that day's values, and the title
/// follows — 'Edit Oct 28' for a day with data, 'Log body · Oct 26' for
/// one without. A sheet never edits a day it was not prefilled for.
///
/// What the user typed is not dropped silently: it moves to a day with no
/// data, and switching to a day WITH data asks first (that day's own values
/// replace it).
class _BodySheetHost extends StatefulWidget {
  const _BodySheetHost({
    required this.dao,
    required this.initialDate,
    required this.imperial,
    required this.clock,
    required this.firstDate,
    required this.weightOn,
    required this.measurementsOn,
    required this.onDelete,
    required this.onWrote,
    required this.onPartlySaved,
  });
  final MealsDao dao;
  final String initialDate;
  final bool imperial;

  /// The page's clock, not one moment of it: left open overnight, the sheet
  /// can be moved to the new day.
  final DateTime Function() clock;

  /// The picker's first day; its last is today (no future weigh-ins).
  final DateTime firstDate;

  /// The screen's loaded values for a day (it loads every day).
  final double? Function(String date) weightOn;
  final BodyMeasurements? Function(String date) measurementsOn;

  /// The screen's delete confirm for a day; true when it deleted.
  final Future<bool> Function(String date) onDelete;

  /// A write went through, on any day the sheet showed (LogBodySheet).
  final VoidCallback onWrote;

  /// The screen's re-read after a save that failed part-way; the sheet
  /// then re-reads its own day from it (LogBodySheet.onPartlySaved).
  final Future<void> Function() onPartlySaved;

  @override
  State<_BodySheetHost> createState() => _BodySheetHostState();
}

class _BodySheetHostState extends State<_BodySheetHost> {
  late String _day;

  /// [_day]'s stored values, read when the day is chosen — the sheet is
  /// prefilled from these and its title says Edit when there are any.
  double? _weight;
  BodyMeasurements? _measurements;

  /// Typed values carried over from the previous day.
  BodySheetDraft? _draft;

  /// The sheet opened on a day with nothing stored, and no other day was
  /// picked since: the Weight field is ready to type in
  /// ([LogBodySheet.startTyping]).
  late bool _startTyping;

  @override
  void initState() {
    super.initState();
    _load(widget.initialDate);
    _startTyping = !_hasData;
  }

  void _load(String day) {
    _day = day;
    _weight = widget.weightOn(day);
    _measurements = widget.measurementsOn(day);
  }

  bool get _hasData =>
      _weight != null || (_measurements != null && !_measurements!.isEmpty);

  bool _dayHasData(String day) {
    final m = widget.measurementsOn(day);
    return widget.weightOn(day) != null || (m != null && !m.isEmpty);
  }

  Future<void> _changeDate(BodySheetDraft typed) async {
    final today = DateUtils.dateOnly(widget.clock());
    final parsed = isRealIsoDate(_day) ? DateTime.parse(_day.trim()) : null;
    var initial = parsed ?? today;
    if (initial.isAfter(today)) initial = today;
    if (initial.isBefore(widget.firstDate)) initial = widget.firstDate;
    final picked = await showAppDatePicker(
      context: context,
      initialDate: initial,
      firstDate: widget.firstDate,
      lastDate: today,
      currentDate: today,
    );
    if (picked == null || !mounted) return;
    final day = isoDate(picked);
    if (day == _day) return;
    final targetHasData = _dayHasData(day);
    if (targetHasData && !typed.isEmpty && !await _confirmSwitch(day)) return;
    if (!mounted) return;
    setState(() {
      _load(day);
      _draft = targetHasData || typed.isEmpty ? null : typed;
      _startTyping = false;
    });
  }

  /// Typed values and a picked day that has its own: ask before they go.
  Future<bool> _confirmSwitch(String day) async {
    final l = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => appAlertDialog(
        title: Text(l.bodySheetSwitchTitle(
            AppFormats.shortDate(context, day, now: widget.clock()))),
        content: Text(l.bodySheetSwitchBody),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l.cancel)),
          FilledButton(
              key: const Key('bodySheetConfirmSwitch'),
              style: AppButtonStyles.destructive(context),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.bodySheetDiscard)),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final day = _day;
    final shown = AppFormats.shortDate(context, day, now: widget.clock());
    final hasData = _hasData;
    return GroupedSheet(
      dragHandle: true,
      // 'Edit' only when the day already has data — the Log button on a
      // day that was logged earlier edits it too, and a day without data
      // is a new log whichever way it was opened.
      title: hasData ? l.bodySheetEditTitle(shown) : l.bodySheetLogTitle(shown),
      children: [
        LogBodySheet(
          key: ValueKey(day),
          dao: widget.dao,
          date: day,
          existingWeight: _weight,
          existing: _measurements,
          imperial: widget.imperial,
          draft: _draft,
          startTyping: _startTyping,
          dateLabel: shown,
          onChangeDate: _changeDate,
          onDelete: hasData ? () => widget.onDelete(day) : null,
          onWrote: widget.onWrote,
          onPartlySaved: () async {
            await widget.onPartlySaved();
            // The same day as stored now. The sheet keeps what was typed;
            // its title, its Delete and what a cleared field deletes go
            // by the weight that was written (or deleted).
            if (mounted) setState(() => _load(_day));
          },
        ),
      ],
    );
  }
}

// ─── weight card ────────────────────────────────────────────────────

/// [v] as the page prints it: one decimal, rounded the way
/// [double.toStringAsFixed] rounds (fmtBodyValue, the history rows and
/// the chart's labels). Not (v * 10).round() / 10, which takes 72.35 to
/// 72.4 where the page prints 72.3.
double _asPrinted(double v) => double.parse(v.toStringAsFixed(1));

/// [v], a weight in the unit shown, as the card prints it: '78.4 kg'.
String _withUnit(double v, bool imperial) =>
    '${v.toStringAsFixed(1)} ${weightUnitLabel(imperial)}';

/// Whether [date] is a calendar day in isoDate's own form, with a
/// four-digit year: the cards read what the weight chart draws (C17). An
/// import of 1.9.0 or before stored any date text. The parse must
/// round-trip: DateTime takes '20261105' and rolls '2026-11-00' over to
/// Oct 31, and '2026-11-1' does not parse at all. The shape comes first
/// because DateTime also takes 5- and 6-digit years and isoDate prints
/// them back: '20026-11-05' sorts before '2026-10-24' as text, and the
/// cards' first and last are by text.
bool _onCalendarDay(String date) {
  if (!_isoDayShape.hasMatch(date)) return false;
  final d = DateTime.tryParse('${date}T00:00:00Z');
  return d != null && isoDate(d) == date;
}

final _isoDayShape = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// The average weight of the last 7 days, [now]'s the last of them, and of
/// the 7 days before those, in the unit shown and as printed. Null with
/// fewer than three weigh-ins in the 7 days: one or two say no more than
/// the scale did, and a weight moves more from one day to the next than
/// most weeks change it.
({double? week, double? weekBefore}) _weekAverages(
    List<WeightEntry> weights, DateTime now, bool imperial) {
  double? average(DateTime last) {
    final from = isoDate(addCalendarDays(last, -6)), to = isoDate(last);
    final kg = [
      for (final w in weights)
        if (w.date.compareTo(from) >= 0 && w.date.compareTo(to) <= 0) w.kg,
    ];
    if (kg.length < 3) return null;
    final mean = kg.reduce((a, b) => a + b) / kg.length;
    return _asPrinted(weightForDisplay(mean, imperial));
  }

  return (week: average(now), weekBefore: average(addCalendarDays(now, -7)));
}

class _WeightCard extends StatelessWidget {
  const _WeightCard(
      {required this.weights,
      required this.imperial,
      required this.now,
      required this.range,
      required this.onRange});

  /// As stored, ascending by date text; the card reads only those on
  /// calendar days (see build).
  final List<WeightEntry> weights;
  final bool imperial;
  final DateTime now;

  /// The chart's range as chosen, null until one is.
  final HistoryRange? range;
  final ValueChanged<HistoryRange> onRange;

  @override
  Widget build(BuildContext context) {
    // Calendar days only, for everything below (C17). Read as stored, an
    // imported '2026-11-1' (after '2026-10-26' and before '2026-11-10' as
    // text) was the headline and its date, the chip's earlier weigh-in, a
    // chart date label beside a chart that skips it, or a second point
    // whose chart box drew nothing. It keeps its History row.
    final weights =
        this.weights.where((w) => _onCalendarDay(w.date)).toList();
    if (weights.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = context.colors;
    final latest = weights.last;
    final previous = weights.length > 1 ? weights[weights.length - 2] : null;
    String short(String iso) => AppFormats.shortDate(context, iso, now: now);
    // Delta CONVERTS-then-subtracts (not subtract-then-convert): both give
    // the same number for a linear unit, but rounding happens per-value on
    // screen, so the chip must match what the two headlines imply. So it
    // subtracts the two values as PRINTED: rounding the raw difference
    // put 'no change' beside a printed 72.3 and 72.4 (72.34 → 72.36) and
    // '▲ +0.2 lb' beside 154.5 and 154.8 (hunt 2026-12-12).
    final delta = previous == null
        ? null
        : _asPrinted(weightForDisplay(latest.kg, imperial)) -
            _asPrinted(weightForDisplay(previous.kg, imperial));
    final unit = weightUnitLabel(imperial);
    final number = Text(fmtBodyValue(weightForDisplay(latest.kg, imperial)),
        key: const Key('bodyWeightHeadline'),
        style: context.nums.hero.copyWith(color: colors.label));
    final unitLabel = Text(unit,
        key: const Key('bodyWeightUnit'),
        style: theme.textTheme.bodyLarge
            ?.copyWith(color: colors.secondaryLabel));
    final caption = theme.textTheme.bodySmall
        ?.copyWith(color: colors.secondaryLabel);
    final date = Text(context.l10n.bodyOnDate(short(latest.date)),
        key: const Key('bodyWeightDate'), style: caption);
    // The change, and the day it counts from: the last weigh-in can be a
    // day ago or a year.
    final change = previous == null
        ? null
        : (
            chip: _DeltaChip(
                key: const Key('bodyWeightDelta'), delta: delta!, unit: unit),
            since: Text(context.l10n.bodySince(short(previous.date)),
                key: const Key('bodyWeightSince'), style: caption),
          );
    // The number and unit are no node of their own: the card is one stop,
    // read in the order drawn. Merged apart, they were read after the
    // change and the date — a node's own label comes before its children
    // ("Weight, ▼ 0.5 kg, on Nov 13", then "71.9 kg") (C34).
    final value = _headline(number, unitLabel, date, change);
    return GroupedCard(
      key: const Key('bodyWeightCard'),
      margin: const EdgeInsets.symmetric(horizontal: kGroupInset),
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.bodyWeightHeader,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: colors.secondaryLabel)),
          const SizedBox(height: AppSpace.s4),
          value,
          ?_average(context, weights),
          if (weights.length >= 2) ...[
            const SizedBox(height: AppSpace.s16),
            _WeightChart(
              weights: weights,
              imperial: imperial,
              now: now,
              chosen: range,
              onChosen: onRange,
            ),
          ],
        ],
      ),
    );
  }

  /// The latest weight with its day, and the change: at the right edge,
  /// beside the weight, where both fit on one line. Where they do not (a
  /// 320-pt phone at the largest standard text sizes, most phones at the
  /// larger ones) the change goes under the weight and starts at the left
  /// edge, like everything else in the card.
  Widget _headline(Text number, Text unit, Text date,
      ({_DeltaChip chip, Text since})? change) {
    return LayoutBuilder(builder: (context, constraints) {
      final large = isLargeText(context);
      // The hero numeral stops growing at 2x (68 pt): linear Dynamic Type
      // took a 34-pt number to 105 pt at AX5, wider than an iPhone SE card
      // for '102.4'. iOS's own large numerals stop well short of that too.
      final hero =
          MediaQuery.withClampedTextScaling(maxScaleFactor: 2.0, child: number);
      final weight = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Accessibility sizes: the unit may take its own line — in one
          // Row with the chip they overflowed the card by 185 px at AX5
          // (stress shot 40, A5).
          if (large)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: AppSpace.s4,
              children: [hero, unit],
            )
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [hero, const SizedBox(width: AppSpace.s4), unit],
            ),
          const SizedBox(height: AppSpace.s2),
          date,
        ],
      );
      if (change == null) return weight;
      double width(Text text) => textWidth(context, text.data!, text.style);
      final beside = !large &&
          math.max(width(number) + AppSpace.s4 + width(unit), width(date)) +
                  AppSpace.s8 +
                  math.max(change.chip.width(context), width(change.since)) <=
              constraints.maxWidth;
      final changed = Column(
        crossAxisAlignment:
            beside ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          change.chip,
          const SizedBox(height: AppSpace.s2),
          change.since,
        ],
      );
      return beside
          ? Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [weight, changed],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [weight, const SizedBox(height: AppSpace.s8), changed],
            );
    });
  }

  /// '7-day average: 78.4 kg' and 'down 0.4 kg from the 7 days before': the
  /// change is between the two averages as printed, as the chip's is. They
  /// are two texts, so that a line too short for both breaks between them.
  Widget? _average(BuildContext context, List<WeightEntry> weights) {
    final l = context.l10n;
    final style = Theme.of(context).textTheme.bodySmall;
    final (:week, :weekBefore) = _weekAverages(weights, now, imperial);
    if (week == null) return null;
    final change = weekBefore == null ? null : week - weekBefore;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.s8),
      child: Wrap(
        spacing: AppSpace.s8,
        children: [
          unitText(l, l.bodyAverage(_withUnit(week, imperial)),
              key: const Key('bodyWeightAverage'), style: style),
          if (change != null)
            unitText(
              l,
              l.bodyAverageChange(
                  change > 0 ? 'up' : (change < 0 ? 'down' : 'same'),
                  _withUnit(change.abs(), imperial)),
              key: const Key('bodyWeightAverageChange'),
              style: style?.copyWith(color: context.colors.secondaryLabel),
            ),
        ],
      ),
    );
  }
}

/// The weigh-ins as a line. Once the log is longer than 30 days a control
/// above it says how far back the line goes: over a year on one phone's
/// width, the last week is 5 pt wide.
class _WeightChart extends StatelessWidget {
  const _WeightChart(
      {required this.weights,
      required this.imperial,
      required this.now,
      required this.chosen,
      required this.onChosen});

  /// At least two, ascending, each on a calendar day.
  final List<WeightEntry> weights;
  final bool imperial;
  final DateTime now;

  /// Null until the user chooses a range.
  final HistoryRange? chosen;
  final ValueChanged<HistoryRange> onChosen;

  List<WeightEntry> _inside(HistoryRange range) {
    final from = range.window(now).from;
    return from == null
        ? weights
        : weights.where((w) => w.date.compareTo(from) >= 0).toList();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final l = context.l10n;
    final longLog = _inside(HistoryRange.days30).length < weights.length;
    // It opens on 90 days, or on All where they hold fewer than five
    // weigh-ins: someone who steps on the scale once a month sees all of
    // them, not three.
    final range = !longLog
        ? HistoryRange.all
        : chosen ??
            (_inside(HistoryRange.days90).length < 5
                ? HistoryRange.all
                : HistoryRange.days90);
    final shown = _inside(range);
    final labelScaler =
        MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.0);
    final labelStyle = context.type.caption2;
    final height = WeightTrendPainter.preferredHeight(labelStyle, labelScaler);
    String short(WeightEntry w) =>
        AppFormats.shortDate(context, w.date, now: now);
    String most(double Function(double, double) of) => _withUnit(
        weightForDisplay([for (final w in shown) w.kg].reduce(of), imperial),
        imperial);
    return Column(
      children: [
        if (longLog) ...[
          RangeTabs(
            keyPrefix: 'bodyRange',
            selected: range,
            onSelected: (tapped) {
              if (tapped == range) return;
              HapticFeedback.selectionClick();
              onChosen(tapped);
            },
          ),
          const SizedBox(height: AppSpace.s12),
        ],
        // The chart, or the note in its place, is a stop of its own for a
        // screen reader, after the ranges. Without one a tap on another
        // range changes nothing that is heard: the chart is a picture, and
        // the note would be read with the card, before the ranges. The note
        // is also said as soon as it appears.
        if (shown.length < 2)
          Semantics(
            container: true,
            liveRegion: true,
            // As tall as the chart, so that the page stays where it is.
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: Center(
                child: Text(
                  l.bodyRangeFew(shown.length, range.days!),
                  key: const Key('bodyRangeFew'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: colors.secondaryLabel),
                ),
              ),
            ),
          )
        else
          Semantics(
            container: true,
            image: true,
            label: l.bodyChartSemantics(short(shown.first), short(shown.last),
                most(math.max), most(math.min)),
            child: SizedBox(
              height: height,
              width: double.infinity,
              child: CustomPaint(
                key: const Key('weightTrendChart'),
                painter: WeightTrendPainter(
                  entries: shown,
                  // Weight is its own entity — it wears the accent, not
                  // protein's borrowed blue (one hue per entity).
                  line: colors.accent,
                  axis: colors.separator,
                  label: colors.secondaryLabel,
                  dotRing: cellColor(context),
                  labelStyle: labelStyle,
                  textScaler: labelScaler,
                  textDirection: Directionality.of(context),
                  startLabel: short(shown.first),
                  endLabel: short(shown.last),
                  imperial: imperial,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _DeltaChip extends StatelessWidget {
  const _DeltaChip({super.key, required this.delta, required this.unit});
  final double delta;
  final String unit;

  String _text(BuildContext context) {
    // Direction glyph + sign carried in TEXT (never colour-alone); colour is
    // deliberately neutral — for weight, neither direction is universally
    // "good", so green/red would editorialize.
    final sign = delta > 0 ? '▲ +' : (delta < 0 ? '▼ ' : '· ');
    // No-change is judged at DISPLAY precision: a 0.02 delta rendered
    // '▲ +0.0' contradicts itself (arrow says gain, number says none).
    final magnitude = delta.abs().toStringAsFixed(1);
    return magnitude == '0.0'
        ? context.l10n.bodyNoChange
        : '$sign$magnitude $unit';
  }

  TextStyle? _style(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall?.copyWith(
          color: context.colors.label,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()]);

  /// How wide the chip is with its text on one line.
  double width(BuildContext context) =>
      textWidth(context, _text(context), _style(context)) + 2 * AppSpace.s8;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: ShapeDecoration(
          color: context.colors.fill, shape: const StadiumBorder()),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.s8, vertical: AppSpace.s4),
        child: Text(_text(context), style: _style(context)),
      ),
    );
  }
}

// ─── measurements card ──────────────────────────────────────────────

/// One girth metric's latest and previous NON-NULL values — days that
/// logged only the other metrics must not break a series.
class _Metric {
  _Metric(this.label, this.keyName, List<BodyMeasurements> all,
      double? Function(BodyMeasurements) pick)
      : series = [
          for (final m in all)
            if (pick(m) != null) (m.date, pick(m)!),
        ];
  final String label;

  /// 'bodyWaist' → keys bodyWaistLatest (the value) and bodyWaistRow.
  final String keyName;
  final List<(String, double)> series;

  (String, double)? get latest => series.isEmpty ? null : series.last;
  (String, double)? get previous =>
      series.length > 1 ? series[series.length - 2] : null;
}

class _MeasurementsCard extends StatelessWidget {
  const _MeasurementsCard({
    required this.measurements,
    required this.imperial,
    required this.now,
    required this.top,
  });
  /// As stored, ascending by date text; the card reads only those on
  /// calendar days (see build).
  final List<BodyMeasurements> measurements;
  final bool imperial;
  final DateTime now;

  /// Space above the card (the gap under the weight card).
  final double top;

  @override
  Widget build(BuildContext context) {
    // Calendar days only, as the weight card (C17). Read as stored, an
    // imported '2026-11-1' (between '2026-10-26' and '2026-11-10' as text)
    // was a girth's earlier value, flipping its delta, or its latest, and
    // the footnote printed the stored text. It keeps its History row.
    final measurements =
        this.measurements.where((m) => _onCalendarDay(m.date)).toList();
    if (measurements.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final l = context.l10n;
    final metrics = [
      _Metric(l.bodyWaist, 'bodyWaist', measurements, (m) => m.waistCm),
      _Metric(l.bodyChest, 'bodyChest', measurements, (m) => m.chestCm),
      _Metric(l.bodyHip, 'bodyHip', measurements, (m) => m.hipCm),
    ];
    // Usually all three are taken together: then one 'as of Oct 28'
    // footnote replaces three identical dates on the rows.
    final dates = {
      for (final m in metrics)
        if (m.latest != null) m.latest!.$1,
    };
    final shared = dates.length == 1 ? dates.single : null;
    return GroupedCard(
      key: const Key('bodyMeasurementsCard'),
      margin: EdgeInsets.fromLTRB(kGroupInset, top, kGroupInset, 0),
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.bodyMeasurementsHeader,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: context.colors.secondaryLabel)),
          const SizedBox(height: AppSpace.s4),
          for (final m in metrics)
            _metricRow(context, m, showDate: shared == null),
          if (shared != null) ...[
            const SizedBox(height: AppSpace.s4),
            Text(
                l.bodyAsOf(AppFormats.shortDate(context, shared, now: now)),
                key: const Key('bodyMeasurementsAsOf'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: context.colors.secondaryLabel)),
          ],
        ],
      ),
    );
  }

  Widget _metricRow(BuildContext context, _Metric m,
      {required bool showDate}) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final labelText = Text(m.label,
        maxLines: 1,
        softWrap: false,
        style: theme.textTheme.bodyLarge?.copyWith(color: colors.label));
    final latest = m.latest;
    final previous = m.previous;
    final Widget valueText = latest == null
        ? Text('—',
            key: Key('${m.keyName}Latest'),
            style: context.nums.value.copyWith(color: colors.secondaryLabel))
        : Text(
            '${fmtBodyValue(girthForDisplay(latest.$2, imperial))} '
            '${girthUnitLabel(imperial)}',
            key: Key('${m.keyName}Latest'),
            style: context.nums.value.copyWith(color: colors.label));
    // Between the two values as printed (this row, the history row), as
    // the weight chip's is.
    final delta = latest == null || previous == null
        ? null
        : _asPrinted(girthForDisplay(latest.$2, imperial)) -
            _asPrinted(girthForDisplay(previous.$2, imperial));
    // Display-precision gate: a sub-0.05 delta must not render the
    // self-contradictory '▲ +0.0' (same rule as the weight chip). The
    // ▲/▼ carries the direction in text, so it is never the part cut.
    final deltaText =
        delta == null || delta.abs().toStringAsFixed(1) == '0.0'
            ? null
            : Text(
                '${delta > 0 ? '▲ +' : '▼ '}${delta.abs().toStringAsFixed(1)}',
                style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.secondaryLabel,
                    fontFeatures: const [FontFeature.tabularFigures()]));
    final dateString = latest == null || !showDate
        ? null
        : context.l10n.bodyOnDate(
            AppFormats.shortDate(context, latest.$1, now: now));
    final dateStyle =
        theme.textTheme.bodySmall?.copyWith(color: colors.secondaryLabel);

    // Accessibility sizes: the label on its own line, then value, date and
    // delta wrapping as whole pieces — in one row the delta and the unit
    // were clipped at AX4/AX5 (A5).
    if (isLargeText(context)) {
      return Padding(
        key: Key('${m.keyName}Row'),
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            labelText,
            Wrap(
              spacing: AppSpace.s8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                valueText,
                if (dateString != null) Text(dateString, style: dateStyle),
                ?deltaText,
              ],
            ),
          ],
        ),
      );
    }
    return Padding(
      key: Key('${m.keyName}Row'),
      padding: const EdgeInsets.symmetric(vertical: AppSpace.s8),
      child: Row(
        children: [
          // The name column: at least 64 pt so the values line up, never
          // narrower than the word itself (a fixed box broke 'Waist'
          // mid-word at 2x text).
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 2 * AppSpace.s32),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: AppSpace.s8),
              child: labelText,
            ),
          ),
          valueText,
          // The date is the one part that may give way (ellipsis); with a
          // shared footnote there is no date and the delta still sits at
          // the right edge.
          Expanded(
            child: dateString == null
                ? const SizedBox.shrink()
                : Padding(
                    padding:
                        const EdgeInsetsDirectional.only(start: AppSpace.s8),
                    child: Text(dateString,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: dateStyle),
                  ),
          ),
          if (deltaText != null) ...[
            const SizedBox(width: AppSpace.s4),
            deltaText,
          ],
        ],
      ),
    );
  }
}

// ─── history row ────────────────────────────────────────────────────

class _HistoryRowContent extends StatelessWidget {
  const _HistoryRowContent({
    required this.date,
    required this.weight,
    required this.measurements,
    required this.imperial,
  });

  /// Already short ('Oct 30').
  final String date;
  final WeightEntry? weight;
  final BodyMeasurements? measurements;
  final bool imperial;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.colors;
    String girth(double cm) => fmtBodyValue(girthForDisplay(cm, imperial));
    // Short labels come from the ARB (zh 腰/胸/臀) — literal 'W'/'C'/'H'
    // put Latin initials into the Chinese UI.
    final l = context.l10n;
    final m = measurements;
    // A no-break space keeps each short label with its number: at AX5 the
    // zh row broke '胸' from '98.5' across lines.
    const nb = '\u00A0';
    final weightText = weight == null
        ? null
        : '${weightForDisplay(weight!.kg, imperial).toStringAsFixed(1)} '
            '${weightUnitLabel(imperial)}';
    final girths = [
      (m?.waistCm, l.bodyWaistShort, l.bodyWaist),
      (m?.chestCm, l.bodyChestShort, l.bodyChest),
      (m?.hipCm, l.bodyHipShort, l.bodyHip),
    ];
    final parts = <String>[
      ?weightText,
      for (final (cm, short, _) in girths)
        if (cm != null) '$short$nb${girth(cm)}',
    ];
    // The short labels are for the eye. A screen reader hears each girth's
    // name and unit, as the Measurements card reads: 'W 80, C 95' read as
    // letters, and C is Carbs on Today but Chest here (C31).
    final spoken = <String>[
      ?weightText,
      for (final (cm, _, name) in girths)
        if (cm != null) '$name ${girth(cm)} ${girthUnitLabel(imperial)}',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(date,
            style: theme.textTheme.bodyLarge?.copyWith(color: colors.label)),
        if (parts.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s2),
          Text(parts.join('  ·  '),
              semanticsLabel: spoken.join('  ·  '),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: colors.secondaryLabel)),
        ],
      ],
    );
  }
}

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
import '../own_route.dart'
    show IgnoresOpeningTap, OpeningTapShield, closeOwnRoute;
import '../services.dart' show SettingsStore;
import '../theme/app_dialog.dart';
import '../theme/app_theme.dart' show AppButtonStyles;
import '../theme/tokens.dart';
import '../unit_text.dart' show unitText;
import '../units.dart';
import '../widgets/grouped.dart';
import '../widgets/log_check_card.dart';
import '../widgets/headings.dart' show sectionHeadingLevel;
import '../widgets/pickers.dart';
import '../widgets/range_tabs.dart';
import '../widgets/states.dart';
import '../widgets/trend_chart.dart';
import '../widgets/weight_trend_painter.dart';
import '../write_failure_text.dart';
import 'girth_history_page.dart';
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

  /// [_dates] by month, for the list's sections.
  List<_Month> _months = const [];

  /// Goes up with every reload: an open month page draws the new values.
  final ValueNotifier<int> _reloads = ValueNotifier(0);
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

  /// The measurements on calendar days, for the page of one of them, which
  /// stands over this one ([_openGirth]).
  final _measured = ValueNotifier<List<BodyMeasurements>>(const []);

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
    _reloads.dispose();
    _measured.dispose();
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
    // A day more than today: after a flight west the last weigh-in can be
    // dated tomorrow, and Body left it out, or said that there is none.
    final end = isoDate(addCalendarDays(now, 1));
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
        _months = _Month.of(_dates, _weightBy);
        _loading = false;
        _loadFailed = false;
      });
      _reloads.value++;
      _measured.value =
          measurements.where((m) => _onCalendarDay(m.date)).toList();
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

  /// The last weigh-in before [date], of those on calendar days.
  WeightEntry? _weightBefore(String date) => _weights
      .where((w) => _onCalendarDay(w.date) && w.date.compareTo(date) < 0)
      .lastOrNull;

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
        reloads: _reloads,
        firstDate: _firstLoggable(),
        weightOn: (day) => _weightOn(day)?.kg,
        weightBefore: _weightBefore,
        measurementsOn: _measurementsOn,
        onDelete: _confirmDelete,
        onWrote: () => wrote = true,
        onPartlySaved: reload,
      ),
    );
    // false: the sheet deleted the day, and the page reloaded then.
    if (saved == true || (saved == null && wrote)) await reload();
  }

  /// The page of one measurement, over the whole app. It draws what this
  /// one has read, and its days open the same sheet.
  void _openGirth(Girth girth) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => GirthHistoryPage(
          girth: girth,
          measurements: _measured,
          imperial: (context) =>
              widget.settings != null && useImperial(context, widget.settings!),
          clock: widget.clock ?? DateTime.now,
          openDay: (date) => _openSheet(date: date),
        ),
      ));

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
    // The list items before the next section: a screen reader's count.
    var above = (hasWeightCard ? 1 : 0) +
        (logCheck != null ? 1 : 0) +
        (hasMeasurementsCard ? 1 : 0);
    final sections = <Widget>[];
    if (!_loading && !_loadFailed) {
      final (:open, :folded, :undated) = _Month.arranged(_months, now);
      for (final month in open) {
        sections.add(_monthSection(context, month, imperial, above));
        above += month.dates.length;
      }
      if (folded.isNotEmpty) {
        sections.add(_foldedMonths(context, folded, imperial, above));
        above += folded.length;
      }
      if (undated != null) {
        sections.add(_monthSection(context, undated, imperial, above));
      }
    }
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
                onOpen: _openGirth,
              ),
          ]),
          // A row per day logged, all time: built as they near the screen.
          // In one Column every reload and tab tap built and laid out them
          // all — 730 after two years of daily weigh-ins, for the three on
          // screen (C1).
          ...sections,
          const SliverToBoxAdapter(
              child: SizedBox(height: AppSpace.fabClearance)),
        ],
      ]),
    );
  }

  /// The [months] a row each, which opens the month's own page.
  Widget _foldedMonths(BuildContext context, List<_Month> months,
          bool imperial, int above) =>
      SliverGroupedSection(
        header: context.l10n.bodyEarlierHeader,
        separatorInset: AppSpace.separatorInset,
        itemCount: months.length,
        itemBuilder: (context, i) => _monthRow(context, months[i], imperial),
        findItemIndex: (key) {
          final i = months.indexWhere((m) => _monthKey(m) == key);
          return i < 0 ? null : i;
        },
        semanticIndexOffset: above,
      );

  static Key _monthKey(_Month month) =>
      Key('bodyMonth${month.firstDay!.substring(0, 7)}');

  /// One month as History writes it: its name, and its average under it.
  Widget _monthRow(BuildContext context, _Month month, bool imperial) {
    final theme = Theme.of(context);
    final colors = context.colors;
    return GroupedRow.custom(
      key: _monthKey(month),
      onTap: () => _openMonth(month.firstDay!),
      showChevron: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(AppFormats.month(context, month.firstDay!),
              style: theme.textTheme.bodyLarge?.copyWith(
                  color: colors.label, fontWeight: FontWeight.w600)),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: unitText(context.l10n, _monthSummary(month, imperial),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: colors.secondaryLabel)),
          ),
        ],
      ),
    );
  }

  /// 'Average 75.2 kg · 26 weigh-ins'.
  String _monthSummary(_Month month, bool imperial) {
    final l = context.l10n;
    final weighIns = month.dates.where(_weightBy.containsKey).length;
    if (weighIns == 0) return l.bodyMonthMeasured(month.dates.length);
    return [
      if (month.averageKg case final kg?)
        l.bodyMonthMean(_withUnit(weightForDisplay(kg, imperial), imperial)),
      l.bodyMonthWeighIns(weighIns),
    ].join(' · ');
  }

  Future<void> _openMonth(String firstDay) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => _BodyMonthPage(body: this, firstDay: firstDay),
      ));

  /// [month]'s days under its name and the average of its weigh-ins, or
  /// under [header], with [above] list items before them.
  Widget _monthSection(
      BuildContext context, _Month month, bool imperial, int above,
      {String? header}) {
    final l = context.l10n;
    final first = month.firstDay, kg = month.averageKg;
    final name =
        first == null ? l.bodyHistoryHeader : AppFormats.month(context, first);
    return SliverGroupedSection(
      header: header ??
          (kg == null
              ? name
              : l.bodyMonthAverage(
                  name, _withUnit(weightForDisplay(kg, imperial), imperial))),
      separatorInset: AppSpace.separatorInset,
      itemCount: month.dates.length,
      itemBuilder: (context, i) =>
          _historyRow(context, month.dates[i], imperial),
      findItemIndex: (key) {
        final i = key is ValueKey<String> && key.value.startsWith(_dismissKey)
            ? month.dates.indexOf(key.value.substring(_dismissKey.length))
            : -1;
        return i < 0 ? null : i;
      },
      semanticIndexOffset: above,
    );
  }

  /// A history row's key: [_dismissKey] and its date.
  static const _dismissKey = 'dismiss';

  Widget _historyRow(BuildContext context, String date, bool imperial) {
    final l = context.l10n;
    final weight = _weightOn(date);
    // The weight stands at the row's end, where History has its calories;
    // at accessibility text sizes under the date.
    final weightText = weight == null
        ? null
        : Text(_withUnit(weightForDisplay(weight.kg, imperial), imperial),
            style: context.nums.value.copyWith(color: context.colors.label));
    final stacked = isLargeText(context);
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
          showChevron: true,
          trailing: stacked ? null : weightText,
          child: _HistoryRowContent(
            date: date,
            now: _now,
            weight: stacked ? weightText : null,
            measurements: _measurementsOn(date),
            imperial: imperial,
          ),
        ),
      ),
    );
  }
}

/// The days logged in one month, newest first, and the average of its
/// weigh-ins.
class _Month {
  const _Month(this.firstDay, this.dates, this.averageKg);

  /// '2026-12-01'; null for the rows whose stored date text (an old import
  /// kept any) is of no month.
  final String? firstDay;
  final List<String> dates;

  /// Null with fewer than three weigh-ins, as the 7-day average.
  final double? averageKg;

  /// [dates], which are newest first, by month.
  static List<_Month> of(
      List<String> dates, Map<String, WeightEntry> weightBy) {
    final by = <String?, List<String>>{};
    for (final date in dates) {
      final day = _isoMonth.hasMatch(date) ? '${date.substring(0, 7)}-01' : null;
      (by[day] ??= []).add(date);
    }
    return [
      for (final MapEntry(key: day, value: dates) in by.entries)
        _Month(day, dates, _mean([
          for (final date in dates)
            if (weightBy[date] case final weight?) weight.kg,
        ])),
    ];
  }

  static final _isoMonth = RegExp(r'^\d{4}-(0[1-9]|1[0-2])-');

  /// How the list shows [months]: the [open] ones day by day, the [folded]
  /// ones a row each, the [undated] rows last.
  ///
  /// This month and the one before are always open. The months before them
  /// are folded once they hold more than 30 days and more than three a
  /// month: three years of daily weigh-ins were 65 screens of rows, while a
  /// row for each month saves nothing to someone who weighs in twice in it.
  static ({List<_Month> open, List<_Month> folded, _Month? undated}) arranged(
      List<_Month> months, DateTime now) {
    final recent = isoDate(DateTime(now.year, now.month - 1));
    bool isRecent(_Month m) => m.firstDay!.compareTo(recent) >= 0;
    final dated = [for (final m in months) if (m.firstDay != null) m];
    final undated = [for (final m in months) if (m.firstDay == null) m];
    final earlier = [for (final m in dated) if (!isRecent(m)) m];
    final days = earlier.fold(0, (sum, m) => sum + m.dates.length);
    final fold = days > 30 && days > 3 * earlier.length;
    return (
      open: fold ? dated.where(isRecent).toList() : dated,
      folded: fold ? earlier : const [],
      undated: undated.firstOrNull,
    );
  }
}

/// One month's days, on a page of their own: the same rows as on Body, which
/// a tap edits and a swipe deletes.
class _BodyMonthPage extends StatefulWidget {
  const _BodyMonthPage({required this.body, required this.firstDay});

  /// The page's own copy of the data would be a second one to keep right:
  /// it draws what Body has loaded.
  final BodyScreenState body;

  /// [_Month.firstDay].
  final String firstDay;

  @override
  State<_BodyMonthPage> createState() => _BodyMonthPageState();
}

class _BodyMonthPageState extends State<_BodyMonthPage>
    with IgnoresOpeningTap {
  _Month? _month;

  @override
  void initState() {
    super.initState();
    _month = _find();
    widget.body._reloads.addListener(_reloaded);
  }

  @override
  void dispose() {
    widget.body._reloads.removeListener(_reloaded);
    super.dispose();
  }

  _Month? _find() => widget.body._months
      .where((m) => m.firstDay == widget.firstDay)
      .firstOrNull;

  /// The month's last day was deleted: nothing is left to show.
  void _reloaded() {
    final month = _find();
    if (month == null) {
      if (_month != null) closeOwnRoute(context);
      _month = null;
    } else {
      setState(() => _month = month);
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = widget.body;
    final month = _month;
    return Scaffold(
      backgroundColor: pageColor(context),
      // The second tap of a double tap on the month opened a day here.
      body: OpeningTapShield(
        opening: () => opening,
        child: ContentWidthCap(
          child: CustomScrollView(slivers: [
            appLargeTitleBar(context,
                title: AppFormats.month(context, widget.firstDay)),
            if (month != null)
              body._monthSection(context, month, body._imperial, 0,
                  header: body._monthSummary(month, body._imperial)),
            SliverToBoxAdapter(
                child: SizedBox(height: scrollEndInset(context))),
          ]),
        ),
      ),
    );
  }
}

/// The mean of [kg], null with fewer than three: one or two weigh-ins say
/// no more than the scale did.
double? _mean(List<double> kg) =>
    kg.length < 3 ? null : kg.reduce((a, b) => a + b) / kg.length;

// ─── log sheet ──────────────────────────────────────────────────────

/// The Log sheet and the day it logs (U18). The screen owns the date:
/// picking another day in the date row builds a NEW [LogBodySheet] for it
/// (keyed by the date), prefilled with that day's values, and the title
/// follows — 'Edit entry' for a day with data, 'Log weight' for one
/// without. A sheet never edits a day it was not prefilled for.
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
    required this.reloads,
    required this.firstDate,
    required this.weightOn,
    required this.weightBefore,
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

  /// Heard after each reload of the page, one of which comes with a new
  /// day: 'Today' in the sheet's date row is 'Yesterday' then.
  final Listenable reloads;

  /// The picker's first day; its last is today (no future weigh-ins).
  final DateTime firstDate;

  /// The screen's loaded values for a day (it loads every day).
  final double? Function(String date) weightOn;

  /// The last weigh-in before a day, null when there is none.
  final WeightEntry? Function(String date) weightBefore;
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

class _BodySheetHostState extends State<_BodySheetHost>
    with IgnoresOpeningTap {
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

  /// The second tap of a double tap on Log, or on a day in History, lands on
  /// the sheet or on the dimmed area above it: on Save it wrote the day
  /// again and closed the sheet, on the Hip field it moved the cursor there,
  /// and the weight typed next was stored as a hip size. The sheet leaves
  /// taps alone while it is [opening], and one beside it closes it from here
  /// on.
  bool _justOpened = true;
  late final Timer _settled;

  @override
  void initState() {
    super.initState();
    _load(widget.initialDate);
    _startTyping = !_hasData;
    widget.reloads.addListener(_reloaded);
    _settled = Timer(IgnoresOpeningTap.atLeast,
        () => setState(() => _justOpened = false));
  }

  @override
  void dispose() {
    _settled.cancel();
    widget.reloads.removeListener(_reloaded);
    super.dispose();
  }

  void _reloaded() => setState(() {});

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

  /// The line under the Weight field: the weigh-in before this day, and
  /// once a weight stands in the field how it differs from that one, which
  /// is where a slip (127.2 for 172.2) shows before it is saved. It asks
  /// nothing and holds nothing back. Null before the first weigh-in.
  String? _weightNote(double? kg) {
    final before = widget.weightBefore(_day);
    if (before == null) return null;
    final now = widget.clock(), imperial = widget.imperial;
    if (kg != null) {
      return _against(context, kg, before, imperial: imperial, now: now);
    }
    final l = context.l10n;
    final last = _withUnit(weightForDisplay(before.kg, imperial), imperial);
    return _isYesterday(before.date, now)
        ? l.bodyLastYesterday(last)
        : l.bodyLastOn(
            last, AppFormats.shortDate(context, before.date, now: now));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final day = _day;
    final hasData = _hasData;
    return GroupedSheet(
      dragHandle: true,
      // 'Edit' only when the day already has data — the Log button on a
      // day that was logged earlier edits it too, and a day without data
      // is a new log whichever way it was opened.
      title: hasData ? l.bodySheetEditTitle : l.bodySheetLogTitle,
      children: [
        OpeningTapShield(
          opening: () => opening,
          child: LogBodySheet(
            key: ValueKey(day),
            dao: widget.dao,
            date: day,
            existingWeight: _weight,
            existing: _measurements,
            imperial: widget.imperial,
            draft: _draft,
            startTyping: _startTyping,
            justOpened: _justOpened,
            dateLabel: _dayName(context, day, widget.clock()),
            weightNote: _weightNote,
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

/// Whether [date] is the day before [now]'s.
bool _isYesterday(String date, DateTime now) =>
    date == isoDate(addCalendarDays(now, -1));

/// Whether [date] is called 'Today' or 'Yesterday' ([_dayName]).
bool _isNear(String date, DateTime now) =>
    date == isoDate(now) || _isYesterday(date, now);

/// 'Today', 'Yesterday', else the short date.
String _dayName(BuildContext context, String date, DateTime now) =>
    date == isoDate(now)
        ? context.l10n.tabToday
        : _isYesterday(date, now)
            ? context.l10n.bodyYesterday
            : AppFormats.shortDate(context, date, now: now);

/// '1.1 lb more than yesterday': [kg] against the weigh-in [before] it.
///
/// Both CONVERTED, then subtracted, each as PRINTED: rounding happens per
/// value on screen, so the change has to match the two numbers it stands
/// between. Rounding the raw difference put 'no change' beside a printed
/// 72.3 and 72.4 (72.34 → 72.36) (hunt 2026-12-12).
String _against(BuildContext context, double kg, WeightEntry before,
    {required bool imperial, required DateTime now}) {
  final l = context.l10n;
  final change = _asPrinted(weightForDisplay(kg, imperial)) -
      _asPrinted(weightForDisplay(before.kg, imperial));
  final way = _way(change), amount = _withUnit(change.abs(), imperial);
  return _isYesterday(before.date, now)
      ? l.bodyThanYesterday(way, amount)
      : l.bodyThanOn(
          way, amount, AppFormats.shortDate(context, before.date, now: now));
}

/// Which way [change], between two printed values, goes: 'up', 'down' or
/// 'same', as the texts name them.
String _way(double change) =>
    change.abs() < 0.05 ? 'same' : (change > 0 ? 'up' : 'down');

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
    final mean = _mean([
      for (final w in weights)
        if (w.date.compareTo(from) >= 0 && w.date.compareTo(to) <= 0) w.kg,
    ]);
    return mean == null ? null : _asPrinted(weightForDisplay(mean, imperial));
  }

  return (week: average(now), weekBefore: average(addCalendarDays(now, -7)));
}

/// What the weight chart shows of a log: how far back it goes, the
/// weigh-ins in that time, and the 7-day average on each of their days.
class _Charted {
  /// [weights]: ascending, each on a calendar day. [chosen] is null until
  /// the user chooses a range.
  factory _Charted(
      List<WeightEntry> weights, DateTime now, HistoryRange? chosen) {
    List<WeightEntry> inside(HistoryRange range) {
      final from = range.window(now).from;
      return from == null
          ? weights
          : weights.where((w) => w.date.compareTo(from) >= 0).toList();
    }

    final long = inside(HistoryRange.days30).length < weights.length;
    // It opens on 90 days, or on All where they hold fewer than five
    // weigh-ins: someone who steps on the scale once a month sees all of
    // them, not three.
    final range = !long
        ? HistoryRange.all
        : chosen ??
            (inside(HistoryRange.days90).length < 5
                ? HistoryRange.all
                : HistoryRange.days90);
    final shown = inside(range);
    // Over every weigh-in, so that the average is there from the first day
    // shown: the days before it count too.
    double? averageOn(int i) {
      double? upTo(DateTime day) {
        final from = isoDate(addCalendarDays(day, -6));
        return _mean([
          for (var j = i; j >= 0 && weights[j].date.compareTo(from) >= 0; j--)
            weights[j].kg,
        ]);
      }

      // The latest is the card's own number where it has one: that counts
      // up to today, and the line ended in another some days after a
      // weigh-in.
      final own = DateTime.parse(weights[i].date);
      final today = i == weights.length - 1 &&
              weights[i].date.compareTo(isoDate(now)) < 0
          ? upTo(now)
          : null;
      return today ?? upTo(own);
    }

    final first = weights.length - shown.length;
    return _Charted._(long, range, shown, [
      for (var i = first; i < weights.length; i++) averageOn(i),
    ],
        // Over every weigh-in too: what is a break goes by the ones before.
        WeightTrendPainter.pausesIn(weights).sublist(first));
  }
  const _Charted._(
      this.long, this.range, this.shown, this.averages, this.pauses);

  /// The log is longer than 30 days: the range can be chosen.
  final bool long;
  final HistoryRange range;
  final List<WeightEntry> shown;
  final List<double?> averages;

  /// Where the weighing had stopped ([WeightTrendPainter.pausesIn]).
  final List<bool> pauses;

  /// The chart's line is the average.
  bool get drawsAverage =>
      WeightTrendPainter.drawsAverage(shown, averages, pauses);

  /// The line is the average and ends before a break: the weigh-ins since
  /// are too few for one.
  bool get endsBeforePause {
    final back = pauses.lastIndexOf(true);
    return drawsAverage &&
        back > 0 &&
        averages.skip(back).every((average) => average == null);
  }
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
    final l = context.l10n;
    final latest = weights.last;
    final previous = weights.length > 1 ? weights[weights.length - 2] : null;
    String short(String iso) => AppFormats.shortDate(context, iso, now: now);
    final charted = _Charted(weights, now, range);
    // Up to the weigh-in shown, where that is dated tomorrow.
    final (:week, :weekBefore) = _weekAverages(
        weights,
        latest.date.compareTo(isoDate(now)) > 0
            ? DateTime.parse(latest.date)
            : now,
        imperial);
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
    final date = Text(
        _isNear(latest.date, now)
            ? _dayName(context, latest.date, now)
            : l.bodyOnDate(short(latest.date)),
        key: const Key('bodyWeightDate'),
        style: caption);
    // The number and unit are no node of their own: what the card says
    // under its name is one stop, read in the order drawn. Merged apart,
    // they were read after the
    // change and the date — a node's own label comes before its children
    // ("Weight, ▼ 0.5 kg, on Nov 13", then "71.9 kg") (C34).
    final Widget value;
    if (week == null) {
      // The change, and the day it counts from: the last weigh-in can be a
      // day ago or a year. Between the two values as printed ([_against]).
      final change = previous == null
          ? null
          : (
              chip: _DeltaChip(
                  key: const Key('bodyWeightDelta'),
                  delta: _asPrinted(weightForDisplay(latest.kg, imperial)) -
                      _asPrinted(weightForDisplay(previous.kg, imperial)),
                  unit: unit),
              since: Text(l.bodySince(short(previous.date)),
                  key: const Key('bodyWeightSince'), style: caption),
            );
      value = _headline(number, unitLabel, date, change);
    } else {
      // Each number over its own change. The day's was a bold chip, and the
      // week's, which says where the weight is going, a grey line under it.
      final change = weekBefore == null ? null : week - weekBefore;
      value = _WeightAndAverage(
        number: number,
        unit: unitLabel,
        lines: [
          date,
          if (previous != null)
            unitText(l,
                _against(context, latest.kg, previous,
                    imperial: imperial, now: now),
                key: const Key('bodyWeightThan'), style: caption),
        ],
        average: Text(_withUnit(week, imperial),
            key: const Key('bodyWeightAverage'),
            style: context.nums.value
                .copyWith(fontSize: _averageSize, color: colors.label)),
        averageLines: [
          Text(l.bodyAverageLabel,
              key: const Key('bodyWeightAverageLabel'), style: caption),
          if (change != null)
            unitText(
                l,
                l.bodyAverageChange(
                    _way(change), _withUnit(change.abs(), imperial)),
                key: const Key('bodyWeightAverageChange'),
                style: caption),
        ],
        drawn: weights.length > 1 && charted.drawsAverage,
      );
    }
    return GroupedCard(
      key: const Key('bodyWeightCard'),
      margin: const EdgeInsets.symmetric(horizontal: kGroupInset),
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardTitle(context.l10n.bodyWeightHeader),
          const SizedBox(height: AppSpace.s4),
          Semantics(
            container: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                value,
                if (weights.length == 1)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.s8),
                    child: Text(l.bodyChartStarts,
                        key: const Key('bodyChartStarts'), style: caption),
                  ),
              ],
            ),
          ),
          if (weights.length >= 2) ...[
            const SizedBox(height: AppSpace.s16),
            _WeightChart(
              charted: charted,
              named: week != null,
              imperial: imperial,
              now: now,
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
}

/// The average's size on the card: between the weight's and the text's.
const double _averageSize = 22;

/// The scale's number and the 7-day average, each over its own lines: side
/// by side where both fit, the average at the card's right edge, else (a
/// 320-pt phone, accessibility text sizes) one under the other at its left.
class _WeightAndAverage extends StatelessWidget {
  const _WeightAndAverage({
    required this.number,
    required this.unit,
    required this.lines,
    required this.average,
    required this.averageLines,
    required this.drawn,
  });
  final Text number;
  final Text unit;

  /// The day, and the change since the weigh-in before.
  final List<Text> lines;
  final Text average;

  /// The name, and the change in a week.
  final List<Text> averageLines;

  /// The chart below draws the average as its line: its name then has a
  /// dash of that line before it.
  final bool drawn;

  @override
  Widget build(BuildContext context) {
    final large = isLargeText(context);
    double width(Text text) => textWidth(
        context, text.data ?? text.textSpan!.toPlainText(), text.style);
    double widest(Iterable<double> of) => of.reduce(math.max);
    return LayoutBuilder(builder: (context, constraints) {
      final left = widest([
        width(number) + AppSpace.s4 + width(unit),
        for (final line in lines) width(line),
      ]);
      final right = widest([
        width(average),
        width(averageLines.first) + (drawn ? _AverageDash.space : 0),
        for (final line in averageLines.skip(1)) width(line),
      ]);
      final beside =
          !large && left + AppSpace.s12 + right <= constraints.maxWidth;
      // The hero numeral stops growing at 2x, as in [_WeightCard._headline].
      Widget clamped(Widget child) =>
          MediaQuery.withClampedTextScaling(maxScaleFactor: 2.0, child: child);
      final weight = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (large)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: AppSpace.s4,
              children: [clamped(number), unit],
            )
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [number, const SizedBox(width: AppSpace.s4), unit],
            ),
          ...lines,
        ],
      );
      final averaged = Column(
        crossAxisAlignment:
            beside ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (beside)
            // On the weight's own line, so that the lines under the two
            // numbers stand level as well.
            Text(average.data!,
                key: average.key,
                style: average.style,
                strutStyle: StrutStyle.fromTextStyle(number.style!,
                    forceStrutHeight: true))
          else
            clamped(average),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (drawn) const _AverageDash(),
              Flexible(child: averageLines.first),
            ],
          ),
          ...averageLines.skip(1),
        ],
      );
      return beside
          ? Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [weight, averaged],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [weight, const SizedBox(height: AppSpace.s8), averaged],
            );
    });
  }
}

/// A dash of the chart's line, before the name of what the line is.
class _AverageDash extends StatelessWidget {
  const _AverageDash();

  static const double _width = 14;
  static const double _gap = 5;

  /// What it takes from the width of the name's line.
  static const double space = _width + _gap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsetsDirectional.only(end: _gap),
        child: Container(
          key: const Key('bodyAverageDash'),
          width: _width,
          height: 3,
          decoration: BoxDecoration(
              color: context.colors.accent,
              borderRadius: BorderRadius.circular(1.5)),
        ),
      );
}

/// The weigh-ins as a line. Once the log is longer than 30 days a control
/// above it says how far back the line goes: over a year on one phone's
/// width, the last week is 5 pt wide.
class _WeightChart extends StatelessWidget {
  const _WeightChart(
      {required this.charted,
      required this.named,
      required this.imperial,
      required this.now,
      required this.onChosen});

  /// Of a log with at least two weigh-ins.
  final _Charted charted;

  /// The card names the average, with a dash of its line. Else, some days
  /// after the last weigh-in, the dash stands over the chart.
  final bool named;
  final bool imperial;
  final DateTime now;
  final ValueChanged<HistoryRange> onChosen;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final l = context.l10n;
    final _Charted(:long, :range, :shown, :averages, :pauses) = charted;
    final labelScaler =
        MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.0);
    final labelStyle = context.type.caption2;
    final height = WeightTrendPainter.preferredHeight(labelStyle, labelScaler);
    String short(WeightEntry w) =>
        AppFormats.shortDate(context, w.date, now: now);
    String printed(double kg) =>
        _withUnit(weightForDisplay(kg, imperial), imperial);
    final acrossStyle = Theme.of(context)
            .textTheme
            .bodyMedium
            ?.copyWith(color: colors.label) ??
        const TextStyle();
    // Of the line drawn: a heavy day at one end of a week turned the
    // weigh-ins' change against the average's. But a line that ends before a
    // break says nothing of the weight since: then between the weigh-ins.
    final drawn = charted.drawsAverage;
    final average = drawn && !charted.endsBeforePause;
    final ends = [
      for (final (i, w) in shown.indexed)
        if (average ? averages[i] : w.kg case final kg?) (w, kg),
    ];
    final across = ends.isEmpty
        ? 0.0
        : _asPrinted(weightForDisplay(ends.last.$2, imperial)) -
            _asPrinted(weightForDisplay(ends.first.$2, imperial));
    String most(double Function(double, double) of) =>
        printed([for (final w in shown) w.kg].reduce(of));
    return Column(
      children: [
        if (long) ...[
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
            // As tall as the chart and the line over it, so that the page
            // stays where it is.
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  minHeight: height +
                      WeightTrendPainter.labelBand(
                          acrossStyle,
                          MediaQuery.textScalerOf(context))),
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
        else ...[
          // The change between the line's two ends, as printed: over three years
          // the first of them stood nowhere but at the end of the list. Not
          // when that one is the weigh-in the card compares with already,
          // unless the line would come and go with the ranges.
          if (long || shown.length > 2) ...[
            Semantics(
              container: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (average && !named)
                    SizedBox(
                      height: WeightTrendPainter.lineHeight(
                          acrossStyle, MediaQuery.textScalerOf(context)),
                      child: const Center(child: _AverageDash()),
                    ),
                  Expanded(
                    child: unitText(
                        l,
                        (average ? l.bodyRangeAverage : l.bodyRangeChange)(
                            _way(across),
                            _withUnit(across.abs(), imperial),
                            short(ends.first.$1)),
                        key: const Key('bodyRangeChange'),
                        style: acrossStyle),
                  ),
                ],
              ),
            ),
            // The sentence is not about the line then, nor is the card.
            if (drawn && !average)
              Semantics(
                container: true,
                child: Row(
                  children: [
                    const _AverageDash(),
                    Flexible(
                      child: Text(l.bodyAverageLabel,
                          key: const Key('bodyChartLineLabel'),
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: colors.secondaryLabel)),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: AppSpace.s4),
          ],
          Semantics(
            container: true,
            image: true,
            label: average
                ? l.bodyChartSemanticsAverage(
                    short(shown.first),
                    short(shown.last),
                    most(math.max),
                    most(math.min),
                    printed(ends.first.$2),
                    printed(ends.last.$2))
                : l.bodyChartSemantics(short(shown.first), short(shown.last),
                    most(math.max), most(math.min)),
            child: TrendChart(
              entries: shown,
              range: range,
              height: height,
              chartKey: const Key('weightTrendChart'),
              painter: (picked) => WeightTrendPainter(
                entries: shown,
                averages: averages,
                pauses: pauses,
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
                // As History's chart names its last day.
                endLabel: shown.last.date == isoDate(now)
                    ? l.tabToday
                    : short(shown.last),
                imperial: imperial,
                picked: picked,
                pickedColor: colors.label,
                pickedLabels: picked == null
                    ? const []
                    : TrendChart.pickedLabels(
                        context, shown[picked], printed(shown[picked].kg),
                        shortDate: short(shown[picked]), now: now),
              ),
            ),
          ),
        ],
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

  /// 'down 0.4 kg'; null for the text that says it already.
  String? _spoken(BuildContext context) {
    final magnitude = delta.abs().toStringAsFixed(1);
    return magnitude == '0.0'
        ? null
        : context.l10n
            .bodyChangeSpoken(delta > 0 ? 'up' : 'down', '$magnitude $unit');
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
        // A screen reader names the triangle as a shape, or skips it.
        child: Text(_text(context),
            semanticsLabel: _spoken(context), style: _style(context)),
      ),
    );
  }
}

// ─── measurements card ──────────────────────────────────────────────

/// One girth metric's latest and previous NON-NULL values — days that
/// logged only the other metrics must not break a series.
class _Metric {
  _Metric(this.girth, List<BodyMeasurements> all) : series = girth.series(all);
  final Girth girth;
  final List<(String, double)> series;

  /// 'bodyWaist' → keys bodyWaistLatest (the value) and bodyWaistRow.
  String get keyName => girth.keyName;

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
    required this.onOpen,
  });
  /// As stored, ascending by date text; the card reads only those on
  /// calendar days (see build).
  final List<BodyMeasurements> measurements;
  final bool imperial;
  final DateTime now;

  /// Space above the card (the gap under the weight card).
  final double top;

  /// Opens the page of one of them.
  final ValueChanged<Girth> onOpen;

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
      for (final girth in Girth.values) _Metric(girth, measurements),
    ];
    // Usually all three are taken together: then one 'as of Oct 28'
    // footnote replaces three identical dates on the rows.
    final dates = {
      for (final m in metrics)
        if (m.latest != null) m.latest!.$1,
    };
    final shared = dates.length == 1 ? dates.single : null;
    // The changes, too, usually count from one day.
    final earlier = {
      for (final m in metrics)
        if (m.previous != null) m.previous!.$1,
    };
    final since = shared != null && earlier.length == 1 ? earlier.single : null;
    String short(String iso) => AppFormats.shortDate(context, iso, now: now);
    const side = EdgeInsets.symmetric(horizontal: AppSpace.cardPadding);
    return GroupedCard(
      key: const Key('bodyMeasurementsCard'),
      margin: EdgeInsets.fromLTRB(kGroupInset, top, kGroupInset, 0),
      // Not at the sides: a pressed row lights up from edge to edge.
      padding: const EdgeInsets.symmetric(vertical: AppSpace.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: side,
            child: _CardTitle(l.bodyMeasurementsHeader),
          ),
          const SizedBox(height: AppSpace.s4),
          _rows(context, metrics,
              showDate: shared == null, showSince: since == null),
          if (shared != null) ...[
            const SizedBox(height: AppSpace.s4),
            // A stop of its own, after the rows it speaks of.
            Semantics(
              container: true,
              child: Padding(
                padding: side,
                child: Text(
                    since != null
                        ? l.bodyAsOfSince(
                            _dayName(context, shared, now), short(since))
                        : _isNear(shared, now)
                            ? _dayName(context, shared, now)
                            : l.bodyAsOf(short(shared)),
                    key: const Key('bodyMeasurementsAsOf'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: context.colors.secondaryLabel)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// The rows, all in one form: on one line each where every one of them
  /// fits, else (a 320-pt phone, larger text, a date with its year) each
  /// name over its value, date and change. A date is never cut: '2025年1…'
  /// for a day of last year read as one of this year.
  Widget _rows(BuildContext context, List<_Metric> metrics,
      {required bool showDate, required bool showSince}) {
    final texts = [
      for (final m in metrics)
        _texts(context, m, showDate: showDate, showSince: showSince),
    ];
    // Two values make a line to look at ([GirthHistoryPage]).
    final chevrons = metrics.any((m) => m.previous != null);
    return LayoutBuilder(builder: (context, constraints) {
      double width(Text text) => textWidth(context, text.data!, text.style);
      final room = constraints.maxWidth -
          2 * AppSpace.cardPadding -
          (chevrons ? _chevronWidth : 0);
      final stacked = isLargeText(context) ||
          texts.any((t) =>
              math.max(_nameWidth, width(t.name) + AppSpace.s8) +
                  width(t.value) +
                  (t.date == null ? 0 : AppSpace.s8 + width(t.date!)) +
                  (t.change == null ? 0 : AppSpace.s8 + width(t.change!)) +
                  (t.since == null ? 0 : AppSpace.s8 + width(t.since!)) >
              room);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, m) in metrics.indexed)
            _row(context, m, texts[i], stacked: stacked, chevrons: chevrons),
        ],
      );
    });
  }

  /// The name column: at least this wide, so that the values line up.
  static const double _nameWidth = 2 * AppSpace.s32;
  static const double _chevron = 20;
  static const double _chevronWidth = _chevron + 6;

  /// What [m]'s row says; [date], [change] and [since], the day it counts
  /// from, where it has them.
  ({Text name, Text value, Text? date, Text? change, Text? since}) _texts(
      BuildContext context, _Metric m,
      {required bool showDate, required bool showSince}) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final l = context.l10n;
    final latest = m.latest;
    final previous = m.previous;
    final small =
        theme.textTheme.bodySmall?.copyWith(color: colors.secondaryLabel);
    // Between the two values as printed (this row, the history row), as
    // the weight chip's is. A change that prints as 0.0 is not drawn:
    // '▲ +0.0' contradicts itself (same rule as the weight chip).
    final change = latest == null || previous == null
        ? 0.0
        : girthChange(previous.$2, latest.$2, imperial);
    final amount =
        '${change.abs().toStringAsFixed(1)} ${girthUnitLabel(imperial)}';
    return (
      name: Text(m.girth.label(l),
          maxLines: 1,
          softWrap: false,
          style: theme.textTheme.bodyLarge?.copyWith(color: colors.label)),
      value: Text(latest == null ? '—' : girthText(latest.$2, imperial),
          key: Key('${m.keyName}Latest'),
          style: context.nums.value.copyWith(
              color: latest == null ? colors.secondaryLabel : colors.label)),
      date: latest == null || !showDate
          ? null
          : Text(
              _isNear(latest.$1, now)
                  ? _dayName(context, latest.$1, now)
                  : l.bodyOnDate(
                      AppFormats.shortDate(context, latest.$1, now: now)),
              style: small),
      change: change == 0
          ? null
          : Text('${change > 0 ? '▲ +' : '▼ '}$amount',
              semanticsLabel:
                  l.bodyChangeSpoken(change > 0 ? 'up' : 'down', amount),
              style: small?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()])),
      since: change == 0 || !showSince
          ? null
          : Text(
              l.bodySince(
                  AppFormats.shortDate(context, previous!.$1, now: now)),
              style: small),
    );
  }

  Widget _row(BuildContext context, _Metric m,
      ({Text name, Text value, Text? date, Text? change, Text? since}) texts,
      {required bool stacked, required bool chevrons}) {
    final opens = m.previous != null;
    final (:name, :value, :date, :change, :since) = texts;
    final Widget content = stacked
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              name,
              Wrap(
                spacing: AppSpace.s8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [value, ?date, ?change, ?since],
              ),
            ],
          )
        : Row(children: [
            // Never narrower than the word itself: a fixed box broke
            // 'Waist' mid-word at 2x text.
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: _nameWidth),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: AppSpace.s8),
                child: name,
              ),
            ),
            value,
            if (date != null) ...[const SizedBox(width: AppSpace.s8), date],
            const Spacer(),
            ?change,
            if (since != null) ...[const SizedBox(width: AppSpace.s8), since],
          ]);
    final row = ConstrainedBox(
      constraints: BoxConstraints(
          minHeight: chevrons ? AppSpace.tapHeightOf(context) : 0),
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: AppSpace.cardPadding,
            vertical: stacked ? AppSpace.s4 : AppSpace.s8),
        child: Row(
          key: Key('${m.keyName}Row'),
          children: [
            Expanded(child: content),
            if (opens)
              Padding(
                padding: const EdgeInsetsDirectional.only(
                    start: _chevronWidth - _chevron),
                child: Icon(Icons.chevron_right_rounded,
                    size: _chevron, color: context.colors.tertiaryLabel),
              )
            else if (chevrons)
              const SizedBox(width: _chevronWidth),
          ],
        ),
      ),
    );
    // One stop for a screen reader: 'Waist, 84 cm, down 0.5 cm'.
    return Semantics(
      container: true,
      button: opens ? true : null,
      child: opens
          ? InkWell(
              highlightColor: context.colors.highlight,
              onTap: () {
                HapticFeedback.selectionClick();
                onOpen(m.girth);
              },
              child: row,
            )
          : row,
    );
  }
}

/// A card's name: a heading for a screen reader, which jumps from one to
/// the next, and a stop of its own before what the card says.
class _CardTitle extends StatelessWidget {
  const _CardTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        header: true,
        headingLevel: sectionHeadingLevel,
        // One word, on one line: at the largest text 'Measurements' broke
        // inside itself.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(text,
              maxLines: 1,
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(color: context.colors.secondaryLabel)),
        ),
      );
}

// ─── history row ────────────────────────────────────────────────────

/// A day's name as History writes it, its [weight] under it where the row
/// has no room for it at its end, and its girths.
class _HistoryRowContent extends StatelessWidget {
  const _HistoryRowContent({
    required this.date,
    required this.now,
    required this.weight,
    required this.measurements,
    required this.imperial,
  });

  /// As stored.
  final String date;
  final DateTime now;
  final Text? weight;
  final BodyMeasurements? measurements;
  final bool imperial;

  @override
  Widget build(BuildContext context) {
    String girth(double cm) => fmtBodyValue(girthForDisplay(cm, imperial));
    // Short labels come from the ARB (zh 腰/胸/臀) — literal 'W'/'C'/'H'
    // put Latin initials into the Chinese UI.
    final l = context.l10n;
    final m = measurements;
    // A no-break space keeps each short label with its number: at AX5 the
    // zh row broke '胸' from '98.5' across lines.
    const nb = '\u00A0';
    final girths = [
      (m?.waistCm, l.bodyWaistShort, l.bodyWaist),
      (m?.chestCm, l.bodyChestShort, l.bodyChest),
      (m?.hipCm, l.bodyHipShort, l.bodyHip),
    ];
    final parts = <String>[
      for (final (cm, short, _) in girths)
        if (cm != null) '$short$nb${girth(cm)}',
    ];
    // The short labels are for the eye. A screen reader hears each girth's
    // name and unit, as the Measurements card reads: 'W 80, C 95' read as
    // letters, and C is Carbs on Today but Chest here (C31).
    final spoken = <String>[
      for (final (cm, _, name) in girths)
        if (cm != null) '$name ${girth(cm)} ${girthUnitLabel(imperial)}',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        DayName(date, now: now),
        ?weight,
        if (parts.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s2),
          Text(parts.join('  ·  '),
              semanticsLabel: spoken.join('  ·  '),
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: context.colors.secondaryLabel)),
        ],
      ],
    );
  }
}

/// One measurement over time: the waist, the chest or the hip. Opened from
/// its row on Body's Measurements card, which shows only the last value and
/// how it differs from the one before.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/coerce.dart' show addCalendarDays, isoDate;
import '../../core/contracts.dart' show BodyMeasurements, WeightEntry;
import '../../core/history_logic.dart' show HistoryRange;
import '../app_formats.dart';
import '../l10n.dart';
import '../large_text.dart' show isLargeText;
import '../own_route.dart' show IgnoresOpeningTap, closeOwnRoute;
import '../theme/tokens.dart';
import '../unit_text.dart' show unitText;
import '../units.dart';
import '../widgets/grouped.dart';
import '../widgets/range_tabs.dart';
import '../widgets/trend_chart.dart';
import '../widgets/weight_trend_painter.dart';

/// What Body measures besides the weight.
enum Girth {
  waist('bodyWaist'),
  chest('bodyChest'),
  hip('bodyHip');

  const Girth(this.keyName);

  /// Starts the keys of what shows it: bodyWaistRow, bodyWaistLatest.
  final String keyName;

  String label(AppLocalizations l) => switch (this) {
        waist => l.bodyWaist,
        chest => l.bodyChest,
        hip => l.bodyHip,
      };

  /// In cm, null on a day it was not taken.
  double? of(BodyMeasurements m) => switch (this) {
        waist => m.waistCm,
        chest => m.chestCm,
        hip => m.hipCm,
      };

  /// The days it was taken on, in [all]'s order: a day that logged only the
  /// others must not break the series.
  List<(String, double)> series(List<BodyMeasurements> all) => [
        for (final m in all)
          if (of(m) case final cm?) (m.date, cm),
      ];
}

/// [cm] as the page and the card print it: '84 cm', '32.9 in'.
String girthText(double cm, bool imperial) =>
    '${_number(cm, imperial)} ${girthUnitLabel(imperial)}';

String _number(double cm, bool imperial) =>
    fmtBodyValue(girthForDisplay(cm, imperial));

/// From [before] to [after], both in cm, between the two values as printed.
double girthChange(double before, double after, bool imperial) {
  double printed(double cm) =>
      double.parse(girthForDisplay(cm, imperial).toStringAsFixed(1));
  return double.parse((printed(after) - printed(before)).toStringAsFixed(1));
}

class GirthHistoryPage extends StatefulWidget {
  const GirthHistoryPage({
    super.key,
    required this.girth,
    required this.measurements,
    required this.imperial,
    required this.clock,
    required this.openDay,
  });
  final Girth girth;

  /// What Body last read, ascending, on calendar days only: a day edited
  /// from here is in it as soon as Body has read it again.
  final ValueListenable<List<BodyMeasurements>> measurements;

  /// Asked at each build: it follows the language as well as the setting.
  final bool Function(BuildContext context) imperial;
  final DateTime Function() clock;

  /// Opens a day's sheet and returns when it has closed.
  final Future<void> Function(String date) openDay;

  @override
  State<GirthHistoryPage> createState() => _GirthHistoryPageState();
}

class _GirthHistoryPageState extends State<GirthHistoryPage>
    with IgnoresOpeningTap {
  /// Null until one is chosen.
  HistoryRange? _range;

  Future<void> _openDay(String date) async {
    // The second tap of a double tap on the card's row.
    if (opening) return;
    await widget.openDay(date);
    // Its last value deleted: there is nothing left to show.
    if (mounted && widget.girth.series(widget.measurements.value).isEmpty) {
      closeOwnRoute(context);
    }
  }

  void _choose(HistoryRange from, HistoryRange to) {
    if (opening || from == to) return;
    HapticFeedback.selectionClick();
    setState(() => _range = to);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ValueListenableBuilder(
      valueListenable: widget.measurements,
      builder: (context, measurements, _) {
        final series = widget.girth.series(measurements);
        final imperial = widget.imperial(context), now = widget.clock();
        return Scaffold(
          backgroundColor: pageColor(context),
          body: ContentWidthCap(
            child: CustomScrollView(slivers: [
              appLargeTitleBar(context, title: widget.girth.label(l)),
              if (series.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: _GirthCard(
                    girth: widget.girth,
                    series: series,
                    imperial: imperial,
                    now: now,
                    chosen: _range,
                    onChosen: _choose,
                  ),
                ),
                SliverGroupedSection(
                  header: l.bodyHistoryHeader,
                  separatorInset: AppSpace.separatorInset,
                  itemCount: series.length,
                  itemBuilder: (context, i) {
                    final (date, cm) = series[series.length - 1 - i];
                    final value = Text(girthText(cm, imperial),
                        style: context.nums.value
                            .copyWith(color: context.colors.label));
                    final stacked = isLargeText(context);
                    // As Body's own rows. The weekday's wording names no
                    // year, and here no heading does.
                    final name = date.startsWith('${now.year}-')
                        ? DayName(date, now: now)
                        : Text(AppFormats.shortDate(context, date, now: now),
                            style: Theme.of(context)
                                .textTheme
                                .bodyLarge
                                ?.copyWith(color: context.colors.label));
                    return GroupedRow.custom(
                      key: Key('girthDay$date'),
                      onTap: () => _openDay(date),
                      showChevron: true,
                      trailing: stacked ? null : value,
                      child: stacked
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [name, value],
                            )
                          : name,
                    );
                  },
                ),
              ],
              SliverToBoxAdapter(
                  child: SizedBox(height: scrollEndInset(context))),
            ]),
          ),
        );
      },
    );
  }
}

/// The latest value with its day, and the line of all of them.
class _GirthCard extends StatelessWidget {
  const _GirthCard({
    required this.girth,
    required this.series,
    required this.imperial,
    required this.now,
    required this.chosen,
    required this.onChosen,
  });
  final Girth girth;

  /// Ascending, one at least.
  final List<(String, double)> series;
  final bool imperial;
  final DateTime now;
  final HistoryRange? chosen;
  final void Function(HistoryRange from, HistoryRange to) onChosen;

  List<(String, double)> _inside(HistoryRange range) {
    final from = range.window(now).from;
    return from == null
        ? series
        : [
            for (final day in series)
              if (day.$1.compareTo(from) >= 0) day,
          ];
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = context.colors;
    final theme = Theme.of(context);
    final caption =
        theme.textTheme.bodySmall?.copyWith(color: colors.secondaryLabel);
    String short(String date) => AppFormats.shortDate(context, date, now: now);

    // The weight chart's rule: a range to choose once the log is longer
    // than 30 days, opening on 90 days or, where they hold fewer than five
    // values, on All. Most people take a tape once a month.
    final long = _inside(HistoryRange.days30).length < series.length;
    final range = !long
        ? HistoryRange.all
        : chosen ??
            (_inside(HistoryRange.days90).length < 5
                ? HistoryRange.all
                : HistoryRange.days90);
    final shown = _inside(range);
    final (latestDate, latest) = series.last;

    final labelScaler =
        MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.0);
    final labelStyle = context.type.caption2;
    final height = WeightTrendPainter.preferredHeight(labelStyle, labelScaler);
    String most(double Function(double, double) of) =>
        girthText([for (final (_, cm) in shown) cm].reduce(of), imperial);

    // The chart draws dated numbers; these are in cm.
    final entries = [for (final (date, cm) in shown) WeightEntry(date, cm)];
    // As the weight's: what is a break goes by all the days before it.
    final pauses = WeightTrendPainter.pausesIn(
            [for (final (date, cm) in series) WeightEntry(date, cm)])
        .sublist(series.length - shown.length);

    return GroupedCard(
      key: const Key('girthCard'),
      margin: const EdgeInsets.symmetric(horizontal: kGroupInset),
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The numeral stops growing at 2x, as the weight's does.
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 2.0,
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: _number(latest, imperial),
                          style: context.nums.hero
                              .copyWith(color: colors.label)),
                      TextSpan(
                          text: ' ${girthUnitLabel(imperial)}',
                          style: theme.textTheme.bodyLarge
                              ?.copyWith(color: colors.secondaryLabel)),
                    ]),
                    key: const Key('girthLatest'),
                  ),
                ),
                const SizedBox(height: AppSpace.s2),
                Text(
                    latestDate == isoDate(now)
                        ? l.tabToday
                        : latestDate == isoDate(addCalendarDays(now, -1))
                            ? l.bodyYesterday
                            : l.bodyOnDate(short(latestDate)),
                    key: const Key('girthLatestDate'), style: caption),
              ],
            ),
          ),
          if (long) ...[
            const SizedBox(height: AppSpace.s16),
            RangeTabs(
              keyPrefix: 'girthRange',
              selected: range,
              onSelected: (tapped) => onChosen(range, tapped),
            ),
          ],
          // The change and the chart, or the note in the place of both: each
          // a stop of its own for a screen reader, after the ranges. The
          // note is also said as soon as it appears, as the weight's is.
          if (shown.length < 2) ...[
            if (long)
              Semantics(
                container: true,
                liveRegion: true,
                child: ConstrainedBox(
                  // As tall as the chart, so that the list stays where it is.
                  constraints: BoxConstraints(
                      minHeight: height, minWidth: double.infinity),
                  child: Center(
                    child: Text(l.bodyGirthFew(shown.length, range.days!),
                        key: const Key('girthRangeFew'),
                        textAlign: TextAlign.center,
                        style: caption),
                  ),
                ),
              ),
          ] else ...[
            const SizedBox(height: AppSpace.s12),
            Semantics(
              container: true,
              child: _changeText(context, shown, short(shown.first.$1)),
            ),
            const SizedBox(height: AppSpace.s8),
            Semantics(
              container: true,
              image: true,
              label: l.bodyGirthChartSemantics(
                  girth.label(l),
                  short(shown.first.$1),
                  short(shown.last.$1),
                  most(math.max),
                  most(math.min)),
              child: TrendChart(
                entries: entries,
                range: range,
                height: height,
                chartKey: const Key('girthTrendChart'),
                painter: (picked) => WeightTrendPainter(
                  entries: entries,
                  pauses: pauses,
                  valueText: imperial ? _inches : _centimetres,
                  line: colors.accent,
                  axis: colors.separator,
                  label: colors.secondaryLabel,
                  dotRing: cellColor(context),
                  labelStyle: labelStyle,
                  textScaler: labelScaler,
                  textDirection: Directionality.of(context),
                  startLabel: short(shown.first.$1),
                  endLabel: shown.last.$1 == isoDate(now)
                      ? l.tabToday
                      : short(shown.last.$1),
                  picked: picked,
                  pickedColor: colors.label,
                  pickedLabels: picked == null
                      ? const []
                      : TrendChart.pickedLabels(context, entries[picked],
                          girthText(shown[picked].$2, imperial),
                          shortDate: short(shown[picked].$1), now: now),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _centimetres(double cm) => _number(cm, false);
  static String _inches(double cm) => _number(cm, true);

  /// 'Down 3.1 cm since Sep 23': from the first value drawn to the last.
  Widget _changeText(
      BuildContext context, List<(String, double)> shown, String since) {
    final l = context.l10n;
    final change = girthChange(shown.first.$2, shown.last.$2, imperial);
    return unitText(
      l,
      l.bodyRangeChange(
          change > 0 ? 'up' : (change < 0 ? 'down' : 'same'),
          '${fmtBodyValue(change.abs())} ${girthUnitLabel(imperial)}',
          since),
      key: const Key('girthRangeChange'),
      style: Theme.of(context)
          .textTheme
          .bodyMedium
          ?.copyWith(color: context.colors.label),
    );
  }
}

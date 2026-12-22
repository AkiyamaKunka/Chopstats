/// What a page of History draws for a [HistorySummary]: the card (the
/// average day and the chart) and the rows under it. The tab's, and the page
/// of one week or month.
library;

import 'package:flutter/material.dart';

import '../../core/coerce.dart' show isoDate;
import '../../core/history_logic.dart';
import '../app_formats.dart';
import '../format.dart' show formatKcal;
import '../l10n.dart';
import '../large_text.dart';
import '../theme/tokens.dart';
import '../unit_text.dart';
import 'grouped.dart';
import 'macro_chart.dart';

/// Opens a day; [revealMealId] is a meal of it to bring on screen and ring.
typedef OpenDay = Future<void> Function(String date, {int? revealMealId});

class SliverHistoryBody extends StatelessWidget {
  const SliverHistoryBody({
    super.key,
    required this.summary,
    required this.now,
    required this.openDay,
    required this.openPeriod,
  });

  final HistorySummary summary;

  /// The moment [summary] was made for: which day is Today.
  final DateTime now;
  final OpenDay openDay;

  /// Opens the page of a week or month. Null on such a page: it has days
  /// only.
  final ValueChanged<HistoryEntry>? openPeriod;

  void _open(HistoryEntry entry) => entry.step == HistoryStep.day
      ? openDay(entry.first)
      : openPeriod?.call(entry);

  @override
  Widget build(BuildContext context) {
    var above = 0;
    return SliverMainAxisGroup(slivers: [
      SliverToBoxAdapter(child: _card(context)),
      for (final HistorySection(:rows, :month) in summary.sections)
        // One inset grouped section — the same cells as Settings, one tab
        // away; separators align with the text. Its rows are built as they
        // near the screen: a month of them, or three years of months.
        SliverGroupedSection(
          header: month == null ? null : AppFormats.month(context, month),
          separatorInset: AppSpace.separatorInset,
          itemCount: rows.length,
          itemBuilder: (context, i) => rows[i].step == HistoryStep.day
              ? _dayRow(context, rows[i])
              : _monthRow(context, rows[i]),
          findItemIndex: (key) {
            final i = rows.indexWhere((r) => _rowKey(r) == key);
            return i < 0 ? null : i;
          },
          semanticIndexOffset: (above += rows.length) - rows.length,
        ),
      SliverToBoxAdapter(child: SizedBox(height: scrollEndInset(context))),
    ]);
  }

  Widget _card(BuildContext context) {
    final l = context.l10n;
    final quiet = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: context.colors.secondaryLabel);
    final average = summary.average;
    final macros = average?.macros;
    return GroupedCard(
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      child: average == null
          // A week or month without meals, opened from its empty place in
          // the chart, or one whose last meal went (deleted, or dated
          // another day) while its page is open.
          ? Text(l.reportNoMeals, style: quiet)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Spec-pinned string + key, as the card's headline.
                _average(context, average.shown),
                if (average.leavesOutToday)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.s2),
                    child: Text(l.historyAverageWithoutToday, style: quiet),
                  ),
                if (macros != null) ...[
                  const SizedBox(height: AppSpace.s12),
                  MacroBreakdownBar(
                    proteinG: macros.protein,
                    carbsG: macros.carbs,
                    fatG: macros.fat,
                  ),
                ],
                ..._chart(context, average.kcal, quiet),
              ],
            ),
    );
  }

  /// Bars in ascending order with the average as a dashed reference;
  /// tapping one opens what it stands for. A day, week or month without
  /// meals is a 0: it paints nothing (an empty gap) and still opens. The
  /// dashed line keeps the headline's mean over the days with meals (spec
  /// §5.3) instead of diluting it over the gaps. Nothing when no bar has a
  /// place: a month after today, or dates that are none.
  List<Widget> _chart(BuildContext context, num average, TextStyle? quiet) {
    final l = context.l10n;
    final bars = summary.bars;
    if (bars.isEmpty) return const [];
    // Of day bars the chart itself names the first and the last.
    final (start, end, caption) = switch (summary.step) {
      HistoryStep.day => (null, null, null),
      HistoryStep.week => (
          AppFormats.shortDate(context, bars.first.first, now: now),
          l.tabToday,
          l.historyBarsWeekly,
        ),
      HistoryStep.month => (
          AppFormats.month(context, bars.first.first, short: true),
          AppFormats.month(context, bars.last.first, short: true),
          l.historyBarsMonthly,
        ),
    };
    return [
      const SizedBox(height: AppSpace.s12),
      CalorieTrendChart(
        dayTotals: {for (final bar in bars) bar.first: bar.kcal ?? 0},
        average: average,
        startLabel: start,
        endLabel: end,
        onDayTap: (first) => _open(bars.firstWhere((b) => b.first == first)),
      ),
      if (caption != null) ...[
        const SizedBox(height: AppSpace.s8),
        Text(caption, style: quiet),
      ],
    ];
  }

  /// 'Average: ~1,909 kcal / day' with the number as the headline. The
  /// PLAIN text stays exactly the pinned string (spec §5.3).
  Widget _average(BuildContext context, int avg) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final l = context.l10n;
    final number = formatKcal(avg);
    final full = l.historyAverage(number);
    final quiet =
        theme.textTheme.bodySmall?.copyWith(color: colors.secondaryLabel);
    final at = full.indexOf(number);
    if (at < 0) {
      return unitText(l, full, key: const Key('historyAverage'), style: quiet);
    }
    return Text.rich(
      key: const Key('historyAverage'),
      TextSpan(style: quiet, children: [
        TextSpan(text: full.substring(0, at)),
        TextSpan(
            text: number,
            style: context.nums.value.copyWith(color: colors.label)),
        // The unit stays with the number in Chinese (' 千卡 / 天').
        unitSpan(l, full.substring(at + number.length), before: number),
      ]),
    );
  }

  static Key _rowKey(HistoryEntry row) => Key(row.step == HistoryStep.day
      ? 'historyDay${row.first}'
      : 'historyMonth${row.first.substring(0, 7)}');

  /// One day: its calories, and a thin bar that shows the week's shape,
  /// which a list of numbers hides. A day without meals is dimmed text.
  ///
  /// At accessibility text sizes the calories stand UNDER the date: beside
  /// it they keep their full width and leave the date next to none.
  Widget _dayRow(BuildContext context, HistoryEntry day) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final l = context.l10n;
    final kcal = day.kcal;
    final stacked = isLargeText(context);
    final Widget value = kcal != null
        ? kcalValue(context, formatKcal(kcal), stacked: stacked)
        : Text(l.historyNoMeals,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: colors.secondaryLabel));
    return GroupedRow.custom(
      key: _rowKey(day),
      // Gap rows open the day too — its + FAB is the remedy.
      onTap: () => _open(day),
      showChevron: true,
      trailing: stacked ? null : value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _dayTitle(context, day.first, dimmed: kcal == null),
          if (stacked)
            Padding(padding: const EdgeInsets.only(top: 2), child: value),
          if (kcal != null) _magnitudeBar(context, kcal),
        ],
      ),
    );
  }

  /// One month: its average day under its name.
  Widget _monthRow(BuildContext context, HistoryEntry month) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final l = context.l10n;
    final kcal = month.kcal ?? 0;
    return GroupedRow.custom(
      key: _rowKey(month),
      onTap: () => _open(month),
      showChevron: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppFormats.month(context, month.first),
            style: theme.textTheme.bodyLarge
                ?.copyWith(color: colors.label, fontWeight: FontWeight.w600),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: unitText(l, l.historyAverage(formatKcal(kcal)),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: colors.secondaryLabel)),
          ),
          _magnitudeBar(context, kcal),
        ],
      ),
    );
  }

  /// 'Friday, Dec 4' with the weekday in w600 and the rest quiet, so that
  /// the weeks can be scanned. Today's label stands where a weekday would,
  /// so it takes the weight.
  Widget _dayTitle(BuildContext context, String date, {required bool dimmed}) {
    final colors = context.colors;
    final base =
        Theme.of(context).textTheme.bodyLarge?.copyWith(color: colors.label);
    const strong = TextStyle(fontWeight: FontWeight.w600);
    // Drawn with [unitText]: at a larger text size the Chinese date broke
    // inside its weekday.
    final text = context.friendlyDay(date, now: now);
    if (dimmed) {
      return unitText(context.l10n, text,
          style: base?.copyWith(color: colors.secondaryLabel));
    }
    if (date == isoDate(now)) {
      return Text(text, style: base?.merge(strong));
    }
    final comma = text.indexOf(', ');
    if (comma < 0) return unitText(context.l10n, text, style: base);
    return Text.rich(TextSpan(style: base, children: [
      TextSpan(text: text.substring(0, comma), style: strong),
      TextSpan(
          text: text.substring(comma),
          style: TextStyle(color: colors.secondaryLabel)),
    ]));
  }

  /// The thin bar under a row with meals: [kcal] against the list's highest
  /// row. The track is decorative; the accent fill carries the contrast
  /// against it (4.57:1 light, 5.62:1 dark).
  Widget _magnitudeBar(BuildContext context, num kcal) {
    final colors = context.colors;
    final top = summary.topRow;
    final frac = top <= 0 ? 0.0 : (kcal / top).clamp(0.0, 1.0).toDouble();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: ColoredBox(
          color: colors.track,
          child: SizedBox(
            height: 4,
            width: double.infinity,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(
                widthFactor: frac,
                heightFactor: 1,
                child: ColoredBox(color: colors.accent),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// '~1,585 kcal' in a row that opens a day: [number] is what is known of it.
/// Stacked (large text) it may need two lines: the break then falls between
/// the number and the unit only. As one Text, Chinese breaks INSIDE the unit
/// ('~1,751 千' / '卡').
Widget kcalValue(BuildContext context, String number, {required bool stacked}) {
  final style = context.nums.value.copyWith(color: context.colors.label);
  final l = context.l10n;
  final full = '~${l.kcalAmount(number)}';
  final at = full.indexOf(number);
  if (!stacked || at < 0) return unitText(l, full, style: style);
  final head = full.substring(0, at + number.length).trim();
  final unit = full.substring(at + number.length).trim();
  return Semantics(
    label: full,
    excludeSemantics: true,
    child: Wrap(
      spacing: MediaQuery.textScalerOf(context).scale(4),
      children: [
        Text(head, style: style),
        // 千卡 itself never splits either.
        if (unit.isNotEmpty) unitText(l, unit, style: style),
      ],
    ),
  );
}

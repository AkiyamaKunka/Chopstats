/// What a page of History draws for a [HistorySummary]: the card (the
/// average day and the chart) and the rows under it. The tab's, and the page
/// of one week or month.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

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

/// 'March 2026' for a month; a week by its first and last day.
String periodName(BuildContext context, HistoryEntry period, DateTime? now) {
  if (period.step == HistoryStep.month) {
    return AppFormats.month(context, period.first);
  }
  return _span(context, period, now);
}

/// 'Dec 8 – Dec 14'. The year of days of another year is said once, where the
/// language has it: 'Dec 24 – Dec 30, 2026', '2026年12月24日 – 12月30日'.
String _span(BuildContext context, HistoryEntry period, DateTime? now) {
  final HistoryEntry(:first, :last) = period;
  String day(String date, DateTime? now) =>
      AppFormats.shortDate(context, date, now: now);
  if (first == last) return day(first, now);
  if (first.substring(0, 4) != last.substring(0, 4)) {
    return '${day(first, now)} – ${day(last, now)}';
  }
  final year = DateTime.parse(first);
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  return '${day(first, zh ? now : year)} – ${day(last, zh ? year : now)}';
}

/// The most bars that are each as wide as a finger, on a phone: a week, and
/// tomorrow. A tap on one of them opens it. Of more, a tap only chooses one
/// ([_CardWithChart]), which then opens from the line that says what it is.
const int _maxWideBars = 8;

/// The card at the top, with the bar chosen in its chart. A key of the page's
/// range takes the choice away with the range.
class _CardWithChart extends StatefulWidget {
  const _CardWithChart(this.body);

  final SliverHistoryBody body;

  @override
  State<_CardWithChart> createState() => _CardWithChartState();
}

class _CardWithChartState extends State<_CardWithChart> {
  /// By its first day; null: none, and the card says the average.
  String? _chosen;

  void _choose(String? first) {
    HapticFeedback.selectionClick();
    setState(() => _chosen = first);
  }

  @override
  Widget build(BuildContext context) {
    // Another read of the same range can have other bars.
    final chosen = [
      for (final bar in widget.body.summary.bars)
        if (bar.first == _chosen) bar,
    ].firstOrNull;
    return widget.body._card(context, chosen, _choose);
  }
}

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
      SliverToBoxAdapter(child: _CardWithChart(this)),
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

  Widget _card(BuildContext context, HistoryEntry? chosen,
      ValueChanged<String?> choose) {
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
                // As tall as the taller of the two, whichever is shown: the
                // chart stays under the finger that chooses.
                IndexedStack(
                  index: chosen == null ? 0 : 1,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Spec-pinned string + key, as the card's headline.
                        _average(context, average.shown),
                        if (_change(l) case final change?)
                          Padding(
                            padding: const EdgeInsets.only(top: AppSpace.s2),
                            child: unitText(l, change,
                                key: const Key('historyChange'), style: quiet),
                          ),
                        if (average.unfinished case final some?)
                          Padding(
                            padding: const EdgeInsets.only(top: AppSpace.s2),
                            child: unitText(
                                l,
                                l.historyAverageUnfinished(some.days,
                                    l.kcalAmount(formatKcal(some.without))),
                                key: const Key('historyUnfinished'),
                                style: quiet),
                          ),
                        if (average.leavesOutToday)
                          Padding(
                            padding: const EdgeInsets.only(top: AppSpace.s2),
                            child: Text(l.historyAverageWithoutToday,
                                style: quiet),
                          ),
                      ],
                    ),
                    if (summary.bars.length > _maxWideBars)
                      _reading(
                          context, chosen ?? summary.bars.last, quiet, choose),
                  ],
                ),
                ..._chart(context, average.kcal, quiet, chosen, choose),
                if (macros != null) ...[
                  const SizedBox(height: AppSpace.s16),
                  // The average day's: not under the name of a chosen day,
                  // week or month. Their place stays, and the page still.
                  Visibility(
                    visible: chosen == null,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: MacroBreakdownBar(
                      proteinG: macros.protein,
                      carbsG: macros.carbs,
                      fatG: macros.fat,
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  /// How the average differs from that of as many days before: a plain fact,
  /// in the words Body has for the weight.
  String? _change(AppLocalizations l) {
    final change = summary.change;
    if (change == null) return null;
    final (:days, :kcal) = change;
    return l.historyAverageChange(
        kcal == 0 ? 'same' : (kcal > 0 ? 'up' : 'down'),
        formatKcal(kcal.abs()),
        days);
  }

  /// The chosen bar, in the average's place: its day, week or month, its
  /// calories, and what was eaten on that day. A tap opens it; the button
  /// beside it brings the average back.
  ///
  /// It is as tall for each bar: a longer date or number takes another line
  /// on a narrow phone or in large text, and the chart below would jump under
  /// the finger that slides over it.
  Widget _reading(BuildContext context, HistoryEntry bar, TextStyle? quiet,
      ValueChanged<String?> choose) {
    final l = context.l10n;
    final number = _headline(context);
    final reading = Semantics(
      button: true,
      child: InkWell(
        key: const Key('historyChosen'),
        borderRadius: BorderRadius.circular(AppRadius.xs),
        onTap: () {
          HapticFeedback.selectionClick();
          _open(bar);
        },
        child: Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IndexedStack(
                  index: summary.bars.indexOf(bar),
                  children: [
                    for (final each in summary.bars)
                      _whenAndKcal(context, each, quiet, number),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.s2),
                  child: bar.step == HistoryStep.day
                      ? Text(bar.names.join(_between),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          // Chinese names are no taller than English ones.
                          strutStyle: quiet == null
                              ? null
                              : StrutStyle.fromTextStyle(quiet,
                                  forceStrutHeight: true),
                          style: quiet)
                      : Text(l.historyAveragePerDay, style: quiet),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.s8),
          ExcludeSemantics(
            child: Icon(Icons.chevron_right_rounded,
                size: 20, color: context.colors.tertiaryLabel),
          ),
        ]),
      ),
    );
    final close = IconButton(
      key: const Key('historyChosenClose'),
      icon: Icon(Icons.close_rounded,
          size: 20, color: context.colors.secondaryLabel),
      tooltip: l.historyShowAverage,
      onPressed: () => choose(null),
    );
    // Beside it, at the largest text, the number had no room for its digits.
    return isLargeText(context)
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [reading, close],
          )
        : Row(children: [Expanded(child: reading), close]);
  }

  /// A bar's day, week or month, and its calories on the line under it.
  Widget _whenAndKcal(BuildContext context, HistoryEntry bar, TextStyle? quiet,
      TextStyle number) {
    final l = context.l10n;
    final kcal = bar.kcal;
    final when = bar.step == HistoryStep.day
        ? context.friendlyDay(bar.first, now: now)
        : periodName(context, bar, now);
    return Text.rich(TextSpan(style: quiet, children: [
      unitSpan(l, '$when\n'),
      if (kcal == null)
        TextSpan(text: l.dayNoMeals)
      else
        // As in the average: the number large, its unit quiet.
        ..._numberSpans(l, '~${l.kcalAmount(formatKcal(kcal))}',
            formatKcal(kcal), number),
    ]));
  }

  /// The number at the top of the card. At an accessibility text size a row's
  /// number is as large as a line has room for.
  TextStyle _headline(BuildContext context) =>
      (isLargeText(context) ? context.nums.value : context.nums.large)
          .copyWith(color: context.colors.label);

  /// Between the names of a day's meals.
  static const String _between = ' · ';

  /// Those names over lines. A line may end with the dot and not begin with
  /// it, where it read as the bullet of another kind of entry; a screen
  /// reader gets [_between] as it is.
  static TextSpan _names(AppLocalizations l, List<String> names) {
    final said = names.join(_between);
    return TextSpan(
      text: drawnUnits(l, said).replaceAll(_between, '$noBreakSpace· '),
      semanticsLabel: said,
    );
  }

  /// Bars in ascending order with the average as a dashed reference;
  /// tapping one opens what it stands for, or, where the bars are narrow,
  /// reads it first ([_reading]). A day, week or month without
  /// meals is a 0: it paints nothing (an empty gap) and still opens. The
  /// dashed line keeps the headline's mean over the days with meals (spec
  /// §5.3) instead of diluting it over the gaps. Nothing when no bar has a
  /// place: a month after today, or dates that are none.
  List<Widget> _chart(BuildContext context, num average, TextStyle? quiet,
      HistoryEntry? chosen, ValueChanged<String?> choose) {
    final l = context.l10n;
    final bars = summary.bars;
    if (bars.isEmpty) return const [];
    final wide = bars.length <= _maxWideBars;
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
      _said(context, CalorieTrendChart(
        dayTotals: {for (final bar in bars) bar.first: bar.kcal ?? 0},
        average: average,
        startLabel: start,
        endLabel: end,
        barLabels: wide && summary.step == HistoryStep.day
            ? [
                for (final bar in bars)
                  bar.first == isoDate(now)
                      ? l.tabToday
                      : AppFormats.weekday(context, bar.first),
              ]
            : null,
        chosen: chosen?.first,
        onChoose: wide ? null : choose,
        onDayTap: (first) => _open(bars.firstWhere((b) => b.first == first)),
        // A week has no row: its bar is the only way to its page.
        barNames: summary.step != HistoryStep.week
            ? null
            : [for (final week in bars) _weekName(context, week)],
      )),
      if (caption != null) ...[
        const SizedBox(height: AppSpace.s8),
        Text(caption, style: quiet),
      ],
    ];
  }

  /// [chart] as a picture with a sentence for a screen reader: its span and
  /// its highest and lowest bar. Bars of weeks are read one by one
  /// ([_weekName]) and of fewer than two bars the average says it all. Today
  /// is not called the lowest while the average leaves it out: its day is
  /// still going on.
  Widget _said(BuildContext context, Widget chart) {
    if (summary.step == HistoryStep.week) return chart;
    final l = context.l10n;
    final bars = summary.bars;
    final today = summary.average?.leavesOutToday ?? false ? isoDate(now) : null;
    final whole = [
      for (final bar in bars)
        if (bar.kcal != null && bar.first != today) bar,
    ];
    if (whole.length < 2) return chart;
    var high = whole.first, low = whole.first;
    for (final bar in whole) {
      if (bar.kcal! > high.kcal!) high = bar;
      if (bar.kcal! < low.kcal!) low = bar;
    }
    String day(String date) => AppFormats.shortDate(context, date, now: now);
    String kcal(HistoryEntry bar) => '~${l.kcalAmount(formatKcal(bar.kcal!))}';
    return Semantics(
      container: true,
      image: true,
      label: l.historyChartSemantics(
          day(bars.first.first),
          day(bars.last.last),
          kcal(high),
          periodName(context, high, now),
          kcal(low),
          periodName(context, low, now)),
      child: chart,
    );
  }

  /// 'Dec 8 – Dec 14, Average: ~1,107 kcal / day': a week's bar for a screen
  /// reader.
  String _weekName(BuildContext context, HistoryEntry week) {
    final l = context.l10n;
    final kcal = week.kcal;
    return '${_span(context, week, now)}, '
        '${kcal == null ? l.historyNoMeals : l.historyAverage(formatKcal(kcal))}';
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
    return Text.rich(
      key: const Key('historyAverage'),
      TextSpan(
          style: quiet,
          children: _numberSpans(l, full, number, _headline(context))),
    );
  }

  /// [full] with the [number] in it in [large].
  static List<TextSpan> _numberSpans(
      AppLocalizations l, String full, String number, TextStyle large) {
    final at = full.indexOf(number);
    if (at < 0) return [unitSpan(l, full)];
    return [
      TextSpan(text: full.substring(0, at)),
      TextSpan(text: number, style: large),
      // The unit stays with the number in Chinese (' 千卡 / 天').
      unitSpan(l, full.substring(at + number.length), before: number),
    ];
  }

  static Key _rowKey(HistoryEntry row) => Key(row.step == HistoryStep.day
      ? 'historyDay${row.first}'
      : 'historyMonth${row.first.substring(0, 7)}');

  /// One day: its calories, and what was eaten under its date. A day without
  /// meals is dimmed text.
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (stacked) ...[
            _dayTitle(context, day.first, dimmed: kcal == null),
            Padding(padding: const EdgeInsets.only(top: 2), child: value),
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                    child: _dayTitle(context, day.first, dimmed: kcal == null)),
                const SizedBox(width: AppSpace.s8),
                value,
              ],
            ),
          if (day.names.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text.rich(_names(l, day.names),
                  maxLines: stacked ? null : 2,
                  overflow: stacked ? null : TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: colors.secondaryLabel)),
            ),
        ],
      ),
    );
  }

  /// One month: its average day under its name, and a thin bar that shows
  /// the year's shape, which a list of numbers hides.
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
            AppFormats.month(context, month.first, short: isLargeText(context)),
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

  /// The weekday an English date begins with, and its first three letters.
  static final RegExp _englishWeekday = RegExp(r'^([A-Z][a-z]{2})[a-z]*day,');

  /// 'Friday, Dec 4' and '12月4日周五' with the weekday in w600 and the rest
  /// quiet, so that the weeks can be scanned. Today's label stands where a
  /// weekday would, so it takes the weight.
  Widget _dayTitle(BuildContext context, String date, {required bool dimmed}) {
    final colors = context.colors;
    final base =
        Theme.of(context).textTheme.bodyLarge?.copyWith(color: colors.label);
    const strong = TextStyle(fontWeight: FontWeight.w600);
    // Drawn with [unitText]: at a larger text size the Chinese date broke
    // inside its weekday.
    // At an accessibility text size 'Wednesday' alone was wider than the row
    // and cut inside ('Wednesda' / 'y, Dec 23').
    final text = isLargeText(context)
        ? context
            .friendlyDay(date, now: now)
            .replaceFirstMapped(_englishWeekday, (day) => '${day[1]},')
        : context.friendlyDay(date, now: now);
    if (dimmed) {
      return unitText(context.l10n, text,
          style: base?.copyWith(color: colors.secondaryLabel));
    }
    if (date == isoDate(now)) {
      return Text(text, style: base?.merge(strong));
    }
    final comma = text.indexOf(', ');
    if (_chineseWeekday.firstMatch(text)?.start case final at?) {
      return Text.rich(TextSpan(style: base, children: [
        unitSpan(context.l10n, text.substring(0, at),
            style: TextStyle(color: colors.secondaryLabel)),
        unitSpan(context.l10n, text.substring(at), style: strong),
      ]));
    }
    if (comma < 0) return unitText(context.l10n, text, style: base);
    return Text.rich(TextSpan(style: base, children: [
      TextSpan(text: text.substring(0, comma), style: strong),
      TextSpan(
          text: text.substring(comma),
          style: TextStyle(color: colors.secondaryLabel)),
    ]));
  }

  /// It ends a date in Chinese, where English begins with it.
  static final RegExp _chineseWeekday = RegExp(r'周[一二三四五六日]$');

  /// The thin bar under a month's row: [kcal] against the list's highest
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

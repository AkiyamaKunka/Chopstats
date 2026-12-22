/// The range control of History and of Body's weight chart: 7 days, 30 days,
/// 90 days or All, one of them on.
library;

import 'package:flutter/material.dart';

import '../../core/history_logic.dart' show HistoryRange;
import '../l10n.dart';
import '../large_text.dart';
import '../theme/tokens.dart';

/// Four equal segments on one line; two lines of two at large text, or when
/// a label would not fit its quarter. A label is never shrunk or cut.
class RangeTabs extends StatelessWidget {
  const RangeTabs(
      {super.key,
      required this.selected,
      required this.onSelected,
      this.keyPrefix = 'historyRange'});

  final HistoryRange selected;

  /// The segment tapped, the one that is on included.
  final ValueChanged<HistoryRange> onSelected;

  /// What a segment's key starts with; its days, or 'All', follow.
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    // Every label is measured in the weight of the one that is on, so a tap
    // never changes the layout.
    final style = Theme.of(context)
        .textTheme
        .bodyMedium
        ?.copyWith(fontWeight: FontWeight.w600);
    String label(HistoryRange range) => switch (range.days) {
          null => l.historyRangeAll,
          final days => l.lookbackDays(days),
        };
    return LayoutBuilder(builder: (context, constraints) {
      const ranges = HistoryRange.values;
      final colors = context.colors;
      final room = constraints.maxWidth / ranges.length - 2 * AppSpace.s4;
      final oneLine = !isLargeText(context) &&
          ranges.every((r) => textWidth(context, label(r), style) <= room);
      return Material(
        // Whichever stands off the page.
        color: colors.isDark ? colors.fill : colors.track,
        borderRadius: BorderRadius.circular(AppRadius.m),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final line in oneLine
                ? [ranges]
                : [ranges.sublist(0, 2), ranges.sublist(2)])
              // As tall as its tallest label, which may wrap.
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final range in line)
                      Expanded(
                          child: _segment(context, range, label(range), style)),
                  ],
                ),
              ),
          ],
        ),
      );
    });
  }

  Widget _segment(BuildContext context, HistoryRange range, String label,
      TextStyle? style) {
    final colors = context.colors;
    final on = range == selected;
    return Semantics(
      key: Key('$keyPrefix${range.days ?? 'All'}'),
      container: true,
      button: true,
      selected: on,
      inMutuallyExclusiveGroup: true,
      child: Material(
        // The full accent: a tint of it is hardly another colour than the
        // control's own, and with Bold Text on every name is bold.
        color: on ? colors.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.m),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onSelected(range),
          child: ConstrainedBox(
            constraints:
                BoxConstraints(minHeight: AppSpace.tapHeightOf(context)),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.s4, vertical: AppSpace.s8),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: style?.copyWith(
                    color: on ? colors.onAccent : colors.label,
                    fontWeight: on ? null : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

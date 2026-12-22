/// One week or month of History, day by day.
library;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../core/history_logic.dart';
import '../app_formats.dart';
import '../l10n.dart';
import '../widgets/grouped.dart';
import '../widgets/history_body.dart';
import '../widgets/states.dart';

/// Opened by a week's or month's bar, or a month's row. It draws what the
/// tab under it has read, so its numbers are the bar's, and every reload of
/// the tab (a day closed, a meal saved, midnight) reaches it.
class HistoryPeriodScreen extends StatelessWidget {
  const HistoryPeriodScreen({
    super.key,
    required this.period,
    required this.read,
    required this.reload,
    required this.openDay,
  });

  /// The bar or row that was tapped.
  final HistoryEntry period;

  /// What History last read; null when that failed.
  final ValueListenable<HistoryRead?> read;
  final Future<void> Function() reload;
  final OpenDay openDay;

  /// 'March 2026', or a week by its first and last day.
  String _title(BuildContext context, DateTime? now) {
    if (period.step == HistoryStep.month) {
      return AppFormats.month(context, period.first);
    }
    final first = AppFormats.shortDate(context, period.first, now: now);
    if (period.first == period.last) return first;
    return '$first – ${AppFormats.shortDate(context, period.last, now: now)}';
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: read,
        builder: (context, read, _) => Scaffold(
          backgroundColor: pageColor(context),
          body: ContentWidthCap(
            child: RefreshIndicator(
              onRefresh: reload,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  appLargeTitleBar(context, title: _title(context, read?.at)),
                  if (read == null)
                    SliverToBoxAdapter(
                      child: InlineError(
                          key: const Key('historyError'),
                          message: context.l10n.historyLoadFailed,
                          onRetry: reload,
                          retryKey: const Key('historyRetry')),
                    )
                  else
                    SliverHistoryBody(
                      summary: HistorySummary.period(period, read.days, read.at),
                      now: read.at,
                      openDay: openDay,
                      openPeriod: null,
                    ),
                ],
              ),
            ),
          ),
        ),
      );
}

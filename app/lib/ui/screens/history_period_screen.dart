/// One week or month of History, day by day.
library;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../core/history_logic.dart';
import '../l10n.dart';
import '../own_route.dart' show IgnoresOpeningTap;
import '../widgets/grouped.dart';
import '../widgets/history_body.dart';
import '../widgets/states.dart';

/// Opened by a week's or month's bar, or a month's row. It draws what the
/// tab under it has read, so its numbers are the bar's, and every reload of
/// the tab (a day closed, a meal saved, midnight) reaches it.
class HistoryPeriodScreen extends StatefulWidget {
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

  @override
  State<HistoryPeriodScreen> createState() => _HistoryPeriodScreenState();
}

class _HistoryPeriodScreenState extends State<HistoryPeriodScreen>
    with IgnoresOpeningTap<HistoryPeriodScreen> {
  HistoryEntry get period => widget.period;
  Future<void> Function() get reload => widget.reload;

  /// Not for the second tap of a double tap on the month's row: it lands on
  /// whatever day has come up under the finger.
  Future<void> _openDay(String date, {int? revealMealId}) async {
    if (!opening) await widget.openDay(date, revealMealId: revealMealId);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: widget.read,
        builder: (context, read, _) => Scaffold(
          backgroundColor: pageColor(context),
          body: ContentWidthCap(
            child: RefreshIndicator(
              onRefresh: reload,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  appLargeTitleBar(context, title: periodName(context, period, read?.at)),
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
                      openDay: _openDay,
                      openPeriod: null,
                    ),
                ],
              ),
            ),
          ),
        ),
      );
}

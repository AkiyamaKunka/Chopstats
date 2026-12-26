/// The activities logged in words in Fix a meal ("burned 450 calories on my
/// 5 km run"), a row each under the totals of the day they went to: on Today
/// and on a day's page. "Logged activity: 450 kcal · 5 km" was the last that
/// was seen of one before, and a wrong one could not be taken back.
///
/// They change no total and not the ring: Today reports what was eaten.
library;

import 'package:flutter/material.dart';

import '../../core/contracts.dart';
import '../format.dart' show formatKcal;
import '../l10n.dart';
import '../theme/app_dialog.dart';
import '../theme/app_theme.dart' show AppButtonStyles;
import '../theme/tokens.dart';
import '../services.dart' show SettingsStore;
import '../unit_text.dart' show unitText;
import '../units.dart' show distanceText, useImperial;
import '../write_failure_text.dart';
import 'grouped.dart' show GroupedCard, kGroupInset;

/// The activities of [day]; none where the log cannot say. They never fail
/// the meals of the day.
Future<List<LoggedActivity>> loggedActivities(MealsDao dao, String day) async {
  if (dao is! ActivityLog) return const [];
  try {
    return await (dao as ActivityLog).activitiesOn(day);
  } catch (e) {
    debugPrint('Activities: not read (${e.runtimeType})');
    return const [];
  }
}

/// '450 kcal · 8,000 steps · 5 km': the numbers it has, as Fix a meal's
/// answer named them.
String activityNumbers(AppLocalizations l, LoggedActivity activity,
        {bool imperial = false}) =>
    [
      if (activity.kcal case final kcal?) l.kcalAmount(formatKcal(kcal)),
      if (activity.steps case final steps?) l.nlStepsAmount(formatKcal(steps)),
      if (activity.km case final km?) distanceText(l, km, imperial: imperial),
    ].join(' · ');

class LoggedActivityRows extends StatelessWidget {
  const LoggedActivityRows({
    super.key,
    required this.dao,
    required this.activities,
    required this.onDeleted,
    this.settings,
    this.margin = const EdgeInsets.fromLTRB(kGroupInset, 8, kGroupInset, 0),
  });
  final MealsDao dao;
  final List<LoggedActivity> activities;

  /// Distances are in its units; in km without it.
  final SettingsStore? settings;

  /// Reads the day again. The row is gone from it then.
  final Future<void> Function() onDeleted;

  /// Around each row's cell.
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          for (final activity in activities) _row(context, activity),
        ],
      );

  Widget _row(BuildContext context, LoggedActivity activity) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = context.colors;
    final settings = this.settings;
    final numbers = activityNumbers(l, activity,
        imperial: settings != null && useImperial(context, settings));
    return GroupedCard(
      key: Key('activityRow${activity.id}'),
      margin: margin,
      // The button is as large as a finger needs: its own space stands in
      // for the cell's padding on its sides.
      padding: const EdgeInsets.fromLTRB(AppSpace.cardPadding, 4, 4, 4),
      child: Row(
        children: [
          Expanded(
            child: MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.s8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.activityLogged,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: colors.secondaryLabel)),
                    unitText(l, numbers.isEmpty ? '—' : numbers,
                        key: const Key('activityNumbers'),
                        style: theme.textTheme.bodyLarge
                            ?.copyWith(color: colors.label)),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            key: Key('activityDelete${activity.id}'),
            tooltip: l.delete,
            icon: Icon(Icons.delete_outline_rounded,
                color: colors.secondaryLabel),
            onPressed: () => _delete(context, activity, numbers),
          ),
        ],
      ),
    );
  }

  Future<void> _delete(
      BuildContext context, LoggedActivity activity, String numbers) async {
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => appAlertDialog(
        title: Text(l.activityDeleteTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (numbers.isNotEmpty) ...[
              unitText(l, numbers,
                  style: TextStyle(
                      color: context.colors.label,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: AppSpace.s8),
            ],
            Text(l.activityDeleteBody),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l.cancel)),
          FilledButton(
              key: const Key('confirmDeleteActivity'),
              style: AppButtonStyles.destructive(context),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.delete)),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await (dao as ActivityLog).deleteActivity(activity.id);
    } catch (e) {
      debugPrint('Activity: delete failed (${e.runtimeType})');
      messenger.showSnackBar(SnackBar(
          content: Text(writeFailedText(l, e, l.bodyDeleteFailed))));
      return;
    }
    await onDeleted();
  }
}

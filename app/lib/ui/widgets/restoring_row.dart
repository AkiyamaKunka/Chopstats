/// Today's status row while an iCloud backup is being restored, in the look
/// of the photo scan's ([PhotoScanRow]).
///
/// A restore fetches the records, then a file of pictures for every month
/// of the log. Without this row Today read "No meals logged yet today" the
/// whole time, as if Restore had done nothing.
///
/// Screen readers: a live region whose label does not count, so it is said
/// when the row appears and once more when the meals are in.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/backup/backup_coordinator.dart' show RestoreProgress;
import '../backup_sheets.dart' show restoreProgressLine;
import '../l10n.dart';
import '../theme/tokens.dart';
import 'grouped.dart' show GroupedCard, kGroupInset;
import 'small_spinner.dart';

class RestoringRow extends StatelessWidget {
  const RestoringRow({super.key, required this.progress});

  /// Null while no restore runs: no row.
  final ValueListenable<RestoreProgress?> progress;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: progress, builder: (context, p, _) => _row(context, p));

  static Widget _row(BuildContext context, RestoreProgress? p) {
    if (p == null) return const SizedBox(width: double.infinity);
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = context.colors;
    return GroupedCard(
      key: const Key('restoringRow'),
      margin: const EdgeInsets.fromLTRB(kGroupInset, 8, kGroupInset, 0),
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ExcludeSemantics(
            child: SizedBox(
                width: 22,
                height: 22,
                child: Center(child: SmallSpinner(size: 20))),
          ),
          const SizedBox(width: AppSpace.s12),
          Expanded(
            child: Semantics(
              container: true,
              liveRegion: true,
              label: p.mealsIn && p.of > 0
                  ? l.todayRestoringPicturesLabel
                  : '${l.todayRestoring} ${l.todayScanKeepOpen}',
              excludeSemantics: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(restoreProgressLine(l, p),
                      key: const Key('restoringText'),
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: colors.label)),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(l.todayScanKeepOpen,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: colors.secondaryLabel)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Today's row for the photos picked in Recent photos
/// (picked_photo_queue.dart), under the totals.
///
/// That screen says "You can go back" while they are analyzed, which takes a
/// good part of a minute for each. Today had nothing to show for them then:
/// it read "No meals logged yet today", and the photo was picked again. The
/// photos the app finds by itself and the meals described in words have rows
/// here too (photo_scan_row.dart, described_meals_rows.dart).
///
/// A spinner, "Analyzing your photos: 2 of 3" and where the result comes; a
/// tap opens Recent photos, which shows them in their line. What a photo came
/// to is said in the app's snackbar, and the row goes with the last one. A
/// photo of the system picker is in no line, and nothing shows it: its row is
/// no button, as a tap would only open the picker again.
///
/// Screen readers: its name does not count, as with the photo scan's row. A
/// live region is read out again when its name changes, and that would be
/// once for every photo.
library;

import 'package:flutter/material.dart';

import '../l10n.dart';
import '../picked_photo_queue.dart';
import '../theme/tokens.dart';
import '../unit_text.dart' show noBreakSpace;
import 'grouped.dart' show GroupedCard, kGroupInset;
import 'meal_parts.dart' show scaledGlyph;
import 'small_spinner.dart';

class PickedPhotosRow extends StatelessWidget {
  const PickedPhotosRow({super.key, required this.line, this.onShow});

  final PickedPhotoQueue line;

  /// Opens Recent photos, for the photos of the line; null: the row is no
  /// button.
  final VoidCallback? onShow;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: line,
        builder: (context, _) {
          final child = line.checking || line.checkingOutside
              ? _row(context)
              : const SizedBox(width: double.infinity);
          // As the other rows here open and close: the meals under it slide
          // instead of jumping. (An AnimatedSize of zero duration asserts in
          // its layout.)
          final duration = AppMotion.of(context, AppMotion.standard);
          if (duration == Duration.zero) return child;
          return AnimatedSize(
            duration: duration,
            curve: AppMotion.curve,
            alignment: Alignment.topCenter,
            child: child,
          );
        },
      );

  Widget _row(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = context.colors;
    final inLine = line.checking;
    final onShow = inLine ? this.onShow : null;
    final current = inLine ? line.current : 1;
    final total = inLine ? line.total : 1;
    final text = l.todayPickedChecking(current, total);
    // "2 of 3" stays on one line.
    final count = l.todayScanCheckingValue(current, total);
    return GroupedCard(
      key: const Key('pickedPhotosRow'),
      margin: const EdgeInsets.fromLTRB(kGroupInset, 8, kGroupInset, 0),
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      onTap: onShow,
      child: Semantics(
        liveRegion: true,
        label: l.todayPickedChecking(1, 1),
        value: total == 1 ? null : l.todayScanCheckingValue(current, total),
        hint: l.todayPickedNote,
        excludeSemantics: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox.square(
              dimension: 22,
              child: Center(
                child:
                    SmallSpinner(key: Key('pickedPhotosSpinner'), size: 20),
              ),
            ),
            const SizedBox(width: AppSpace.s12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                      TextSpan(
                          text: text.replaceFirst(
                              count, count.replaceAll(' ', noBreakSpace)),
                          semanticsLabel: text),
                      key: const Key('pickedPhotosRowText'),
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: colors.label)),
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.s2),
                    child: Text(l.todayPickedNote,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: colors.secondaryLabel)),
                  ),
                ],
              ),
            ),
            if (onShow != null) ...[
              const SizedBox(width: AppSpace.s4),
              Icon(Icons.chevron_right_rounded,
                  size: scaledGlyph(context, 20), color: colors.tertiaryLabel),
            ],
          ],
        ),
      ),
    );
  }
}

/// What lies on a photo of Recent photos, and the words a screen reader has
/// for it: what became of the photo (core/photo_marks.dart), or where it is
/// in the line of the photos being checked (ui/picked_photo_queue.dart).
library;

import 'package:flutter/material.dart';

import '../../core/coerce.dart' show isoDate;
import '../../core/photo_marks.dart';
import '../l10n.dart';
import '../meal_edit_logic.dart' show formatClock;
import '../screens/day_detail_screen.dart' show dayTitle;
import '../theme/tokens.dart';
import 'small_spinner.dart';

/// The badges' circle, at the standard text size. It grows with the text, by
/// half at most: any larger, it would cover the photo.
double _badgeSize(BuildContext context) =>
    24 *
    MediaQuery.textScalerOf(context)
        .clamp(minScaleFactor: 1, maxScaleFactor: 1.5)
        .scale(1);

/// What became of a photo: a white icon on a dark circle. It lies on the
/// photo and not on one of the app's surfaces, so it looks the same in light
/// and dark mode; and the icon says what it means, not a colour.
///
/// Its tile says it in words ([photoTileLabel]); nothing is read here.
class PhotoMarkBadge extends StatelessWidget {
  const PhotoMarkBadge(this.kind, {super.key});

  final PhotoMarkKind kind;

  @override
  Widget build(BuildContext context) {
    final size = _badgeSize(context);
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Color(0x99000000),
        shape: BoxShape.circle,
      ),
      child: SizedBox.square(
        dimension: size,
        child: Icon(
          switch (kind) {
            PhotoMarkKind.logged ||
            PhotoMarkKind.nearCopy =>
              Icons.check_rounded,
            PhotoMarkKind.leftovers => Icons.restaurant_outlined,
            PhotoMarkKind.noFood => Icons.no_meals_rounded,
            PhotoMarkKind.failed => Icons.error_outline_rounded,
            PhotoMarkKind.analyzing => Icons.hourglass_empty_rounded,
          },
          size: size * 2 / 3,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// The place in the line of a photo that waits: its number, in the app's
/// accent colour, with a white ring that parts it from any photo.
class PhotoPlaceBadge extends StatelessWidget {
  const PhotoPlaceBadge(this.place, {super.key});

  final int place;

  @override
  Widget build(BuildContext context) {
    final size = _badgeSize(context);
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.accent,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 1.5),
      ),
      child: SizedBox.square(
        dimension: size,
        child: Padding(
          padding: EdgeInsets.all(size / 6),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '$place',
              // The circle has grown with the text already.
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: size * 0.54,
                height: 1.1,
                fontWeight: FontWeight.w600,
                color: colors.onAccent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Over the photo that is being checked.
class PhotoCheckingVeil extends StatelessWidget {
  const PhotoCheckingVeil({super.key});

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: Color(0x80000000),
        child: Center(child: SmallSpinner(size: 28, color: Colors.white)),
      );
}

/// [kind] in words.
String photoMarkLabel(AppLocalizations l, PhotoMarkKind kind) =>
    switch (kind) {
      PhotoMarkKind.logged || PhotoMarkKind.nearCopy => l.usualLoggedLabel,
      PhotoMarkKind.leftovers => l.outcomeLeftoverApplied,
      PhotoMarkKind.noFood => l.outcomeSkipped,
      PhotoMarkKind.failed => l.outcomeFailed,
      PhotoMarkKind.analyzing => l.outcomeInFlight,
    };

/// What a screen reader says for photo [index] of [total]: its place, when
/// it was taken (its day as the grid heads it, with the year when that is not
/// [now]'s), and [state], what lies on it in words. Null says nothing more:
/// the app does not know that a photo is not logged.
String photoTileLabel(BuildContext context,
    {required int index,
    required int total,
    required DateTime takenAt,
    required DateTime now,
    String? state}) {
  final l = context.l10n;
  final taken = takenAt.toLocal();
  final when = '${dayTitle(context, isoDate(taken), now)} '
      '${context.clock(formatClock(taken))}';
  if (state == null) return l.photoCellLabel(index + 1, total, when);
  final comma = l.localeName.startsWith('zh') ? '，' : ', ';
  return l.photoCellLabel(index + 1, total, '$when$comma$state');
}

/// The mark on a photo of Recent photos: what became of it
/// (core/photo_marks.dart), as an icon, and as words for a screen reader.
library;

import 'package:flutter/material.dart';

import '../../core/photo_marks.dart';
import '../l10n.dart';

/// A white icon on a dark circle. It lies on the photo and not on one of the
/// app's surfaces, so it looks the same in light and dark mode; and the icon
/// says what it means, not a colour.
///
/// Its tile says it in words ([photoTileLabel]); nothing is read here.
class PhotoMarkBadge extends StatelessWidget {
  const PhotoMarkBadge(this.kind, {super.key});

  final PhotoMarkKind kind;

  /// The circle, at the standard text size. It grows with the text, by half
  /// at most: any larger, it would cover the photo.
  static const double _size = 24;
  static const double _iconSize = 16;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context)
        .clamp(minScaleFactor: 1, maxScaleFactor: 1.5)
        .scale(1);
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Color(0x99000000),
        shape: BoxShape.circle,
      ),
      child: SizedBox.square(
        dimension: _size * scale,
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
          size: _iconSize * scale,
          color: Colors.white,
        ),
      ),
    );
  }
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
/// it was taken, and what became of it when the app knows ([kind]). Nothing
/// is said otherwise: the app does not know that a photo is not logged.
String photoTileLabel(BuildContext context,
    {required int index,
    required int total,
    required DateTime takenAt,
    PhotoMarkKind? kind}) {
  final l = context.l10n;
  final when = context.photoTakenAt(takenAt);
  if (kind == null) return l.photoCellLabel(index + 1, total, when);
  final comma = l.localeName.startsWith('zh') ? '，' : ', ';
  return l.photoCellLabel(
      index + 1, total, '$when$comma${photoMarkLabel(l, kind)}');
}

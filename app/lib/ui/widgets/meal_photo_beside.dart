/// Edit meal's description with the meal's photo beside it, so the numbers
/// can be checked against the picture.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../l10n.dart';
import '../large_text.dart';
import '../screens/meal_photo_screen.dart';
import 'meal_thumb.dart';

/// [child] with the photo at its start, or above it at large text, where a
/// field needs the whole line.
///
/// The photo is the small copy the app keeps, drawn as on the meal's card
/// ([MealThumbView]). A tap shows the photo itself full screen
/// ([MealPhotoScreen]). With no copy of it left there is nothing to open:
/// then it is the card's camera tile, and no button.
class MealPhotoBeside extends StatelessWidget {
  const MealPhotoBeside(
      {super.key,
      required this.small,
      required this.photo,
      required this.gapAbove,
      this.canOpen = true,
      required this.child});

  /// The small copy. Null for a meal with no photo: [child] is then all
  /// that shows.
  final Future<Uint8List?>? small;

  /// Reads the photo itself ([MealPhotoScreen.photo]).
  final Future<Uint8List?> Function() photo;

  /// The space above [child] under the photo.
  final double gapAbove;

  /// False: a tap does nothing now.
  final bool canOpen;

  final Widget child;

  static const double _size = 64;

  @override
  Widget build(BuildContext context) {
    if (small == null) return child;
    final tile = FutureBuilder<Uint8List?>(
      future: small,
      builder: (context, snap) {
        final picture =
            MealThumbView(thumb: small, isPhotoMeal: true, size: _size);
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) return picture;
        return Semantics(
          key: const Key('editorPhoto'),
          container: true,
          button: true,
          enabled: canOpen,
          label: context.l10n.mealPhotoLabel,
          child: Stack(
            children: [
              picture,
              // Over the picture, or it would hide the ink.
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: canOpen
                        ? () => MealPhotoScreen.open(context,
                            small: bytes, photo: photo)
                        : null,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(alignment: AlignmentDirectional.topStart, child: tile),
          SizedBox(height: gapAbove),
          child,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        tile,
        const SizedBox(width: 12),
        Expanded(child: child),
      ],
    );
  }
}

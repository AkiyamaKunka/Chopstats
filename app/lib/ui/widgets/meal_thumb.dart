/// Leading photo square for meal rows: the stored/backfilled thumbnail, or
/// a typed placeholder (camera icon for photo meals whose picture is gone,
/// notes icon for text/manual meals). Fixed size so list rows never jump
/// when the future resolves.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

class MealThumbView extends StatelessWidget {
  const MealThumbView({
    super.key,
    required this.thumb,
    required this.isPhotoMeal,
    this.size = 52,
  });

  /// Resolved thumbnail future (null future value → placeholder).
  final Future<Uint8List?>? thumb;
  final bool isPhotoMeal;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget placeholder() => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            isPhotoMeal ? Icons.photo_camera_outlined : Icons.notes_outlined,
            size: size * 0.45,
            color: scheme.onSurfaceVariant,
          ),
        );
    if (thumb == null) return placeholder();
    return FutureBuilder<Uint8List?>(
      future: thumb,
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) return placeholder();
        // Decoded for the square it is drawn in, not at the size the file
        // has. Twice the square's side leaves room for the part a cover fit
        // cuts off, and leaves the app's own 160 px thumbnails as they are.
        final box = (2 * size * MediaQuery.devicePixelRatioOf(context)).ceil();
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image(
            image: ResizeImage(
              MemoryImage(bytes),
              width: box,
              height: box,
              policy: ResizeImagePolicy.fit,
            ),
            key: const Key('mealThumbImage'),
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true, // no flash on rebuild
            errorBuilder: (_, _, _) => placeholder(),
          ),
        );
      },
    );
  }
}

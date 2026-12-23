/// Whether something in a scroll view can be seen whole where it stands, so
/// that going to it need not move the page, or at all; and the way to the
/// page's top.
library;

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/widgets.dart';

/// Whether the box of [context] lies whole in what its scroll view shows,
/// under a pinned title bar and [below] clear of the end (a button floats
/// there). [inset] is the space around what one sees of the box. False
/// when it is not laid out, or not in a scroll view.
bool wholeInView(BuildContext context,
    {EdgeInsets inset = EdgeInsets.zero, double below = 0}) {
  final box = context.findRenderObject();
  final viewport = RenderAbstractViewport.maybeOf(box);
  final position = Scrollable.maybeOf(context)?.position;
  if (box is! RenderBox ||
      !box.hasSize ||
      viewport == null ||
      position == null) {
    return false;
  }
  final seen = inset.deflateRect(Offset.zero & box.size);
  final needed =
      Rect.fromLTRB(seen.left, seen.top, seen.right, seen.bottom + below);
  // The first place of the list that shows the end of it, and the last that
  // still shows its start: the viewport takes a pinned bar off both.
  return viewport.getOffsetToReveal(box, 1, rect: needed).offset <=
          position.pixels &&
      viewport.getOffsetToReveal(box, 0, rect: needed).offset >=
          position.pixels;
}

/// Whether the box of [context] is longer than what its scroll view shows
/// under a pinned title bar: a long sentence in large text. No place of the
/// list shows it whole then.
bool longerThanView(BuildContext context) {
  final box = context.findRenderObject();
  final viewport = RenderAbstractViewport.maybeOf(box);
  return box is RenderBox &&
      box.hasSize &&
      viewport != null &&
      viewport.getOffsetToReveal(box, 1).offset >
          viewport.getOffsetToReveal(box, 0).offset;
}

/// Puts the scroll view around [inside] at its start, at once: a page over it
/// is still open, or the user has asked to go there. Nothing when it is not
/// built yet.
void scrollToTop(BuildContext? inside) {
  final position =
      inside == null ? null : Scrollable.maybeOf(inside)?.position;
  if (position != null && position.hasPixels) position.jumpTo(0);
}

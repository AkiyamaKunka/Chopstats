/// The scrolling of a multi-line field with a fixed number of lines.
library;

import 'package:flutter/widgets.dart';

/// A multi-line field's own scrolling that takes a drag only when the
/// field has something to scroll: its text runs past its lines, or it is
/// scrolled.
///
/// A multi-line field has a Scrollable of its own, with the app's physics.
/// On iOS those are always scrollable (ui/app.dart), so a field took every
/// vertical drag that started on it, even with all its text in view, and
/// the page under the finger did not scroll. Android's, which clamp, never
/// took a drag from a field that fits. A field that grows with its text
/// (maxLines null) never scrolls inside: [NeverScrollableScrollPhysics]
/// there. Used by Edit meal's note, Settings › Dietary Profile, Describe a
/// meal, Fix a meal and the Import dialog's paste field.
class OverflowScrollPhysics extends ScrollPhysics {
  const OverflowScrollPhysics({super.parent});

  @override
  OverflowScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      OverflowScrollPhysics(parent: buildParent(ancestor));

  /// Flutter's own rule for physics with no parent, which the app's
  /// [AlwaysScrollableScrollPhysics] parent would otherwise overrule.
  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) =>
      allowUserScrolling &&
      (position.pixels != position.minScrollExtent ||
          position.minScrollExtent != position.maxScrollExtent);
}

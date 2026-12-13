/// The scrolling of a multi-line field with a fixed number of lines.
library;

import 'package:flutter/widgets.dart';

/// A multi-line field's own scrolling that takes a drag only when the
/// field has something to scroll: its text runs past its lines.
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

  /// The extents alone, which the app's [AlwaysScrollableScrollPhysics]
  /// parent would otherwise overrule. Not whether the field is scrolled,
  /// as Flutter's own rule for physics with no parent also asks: Flutter
  /// decides this only when the extents change, and when text that ran
  /// past the lines fits again (cut back, or cleared after a send) the
  /// field is still scrolled at that moment. iOS's bouncing physics bring
  /// it back to its first line only afterwards, so the field kept every
  /// drag until its text ran past its lines again (review, 2026-12-13).
  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) =>
      allowUserScrolling &&
      position.minScrollExtent != position.maxScrollExtent;
}

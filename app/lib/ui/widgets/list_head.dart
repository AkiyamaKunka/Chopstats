/// What stands over the meals of Today and of a day in History: the totals,
/// and the rows of what is on its way (photo_scan_row.dart,
/// described_meals_rows.dart).
library;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The parts over a list of meals, as one sliver.
///
/// They are there however far the list is scrolled: a list builds what is
/// near the screen only, and the row of a meal just described has to be
/// there to go to. And they open, change and close without moving what the
/// user looks at once they have scrolled past them.
class ListHead extends StatelessWidget {
  const ListHead({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => _HeadSliver(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final part in children)
              // As a list does for each of its children: one stop for a
              // screen reader, not one for every text in it, and a spinner
              // repaints the part it is in.
              Semantics(
                container: true,
                child: RepaintBoundary(child: part),
              ),
          ],
        ),
      );
}

class _HeadSliver extends SingleChildRenderObjectWidget {
  const _HeadSliver({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHead();
}

class _RenderHead extends RenderSliverToBoxAdapter {
  double _extent = 0;

  @override
  void performLayout() {
    super.performLayout();
    final before = _extent, now = geometry!.scrollExtent;
    _extent = now;
    // All of it is above what one sees, a pinned title bar taken off: the
    // list moves along with its end.
    if (before > 0 &&
        now != before &&
        constraints.scrollOffset + constraints.overlap >= before) {
      geometry = SliverGeometry(scrollOffsetCorrection: now - before);
    }
  }
}

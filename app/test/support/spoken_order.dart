/// What a screen reader moves through, in the order it reads it.
///
/// The iOS engine (SemanticsObject.mm) makes a node with children a
/// container whose first element is the node itself, then its children in
/// traversal order; TalkBack walks the same order. So a parent's own label
/// is read BEFORE its children's: a heading that a row merged into is read
/// as one stop, ahead of the rows it sits above. [spokenNodes] walks the
/// semantics tree that way (pre-order, children in traversal order), and
/// skips what is merged into a parent (it is read as part of that parent)
/// and what is hidden.
library;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every node a screen reader reaches, in its reading order.
List<SemanticsNode> spokenNodes(WidgetTester tester) {
  final out = <SemanticsNode>[];
  void visit(SemanticsNode node) {
    if (node.isInvisible ||
        node.getSemanticsData().flagsCollection.isHidden) {
      return;
    }
    out.add(node);
    if (node.mergeAllDescendantsIntoThisNode) return;
    for (final child in node.debugListChildrenInOrder(
        DebugSemanticsDumpOrder.traversalOrder)) {
      visit(child);
    }
  }

  for (final view in tester.binding.renderViews) {
    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root != null) visit(root);
  }
  return out;
}

/// The label of each stop of [spokenNodes] that has one, as it is read
/// (what merged into it included), lines joined with ' | '.
List<String> spokenLabels(WidgetTester tester) => [
      for (final node in spokenNodes(tester))
        if (node.getSemanticsData().label.isNotEmpty)
          node.getSemanticsData().label.replaceAll('\n', ' | '),
    ];

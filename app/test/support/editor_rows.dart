/// Edit meal's item rows in a widget test.
///
/// An item is one line, its name and kcal (owner 2026-12-04). Its protein,
/// carbs and fat fields (`itemPro$i`, `itemCarb$i`, `itemFat$i`) and Remove
/// (`removeItem$i`) are on the page only while the row is open: a loaded
/// row starts closed, a row Add item made starts open, and every reload of
/// the form (a newer meal, a note's answer, Undo) shows its rows closed
/// again. A test that reads, types into or taps one of those opens the row
/// first.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Whether item row [index] (from 0) shows its protein, carbs and fat.
bool itemRowIsOpen(WidgetTester tester, int index) =>
    find.byKey(Key('itemPro$index')).evaluate().isNotEmpty;

/// Opens item row [index] (from 0) if it is closed, by pressing its button
/// (`itemToggle$index`) without a tap: the page does not scroll, and a row
/// under the Save button opens all the same. One frame is pumped, never
/// pumpAndSettle: a request's spinner may be running.
///
/// The row must be built. On a short surface, scroll to it first.
Future<void> openItemRow(WidgetTester tester, int index) async {
  if (itemRowIsOpen(tester, index)) return;
  await _pressToggle(tester, index);
  expect(itemRowIsOpen(tester, index), isTrue,
      reason: 'item row $index did not open');
}

/// Closes item row [index] (from 0) if it is open, as [openItemRow] opens
/// it.
Future<void> closeItemRow(WidgetTester tester, int index) async {
  if (!itemRowIsOpen(tester, index)) return;
  await _pressToggle(tester, index);
  expect(itemRowIsOpen(tester, index), isFalse,
      reason: 'item row $index did not close');
}

/// Opens every item row the page has built ([openItemRow]); how many rows
/// that was.
Future<int> openAllItemRows(WidgetTester tester) async {
  var index = 0;
  while (find.byKey(Key('itemToggle$index')).evaluate().isNotEmpty) {
    await openItemRow(tester, index);
    index++;
  }
  return index;
}

/// Taps Remove on item row [index] (from 0): the row is opened first
/// ([openItemRow]) and Remove brought clear of the Save button, which
/// floats over the same edge of the page. Pump after it as the test needs.
Future<void> tapRemoveItem(WidgetTester tester, int index) async {
  await openItemRow(tester, index);
  final remove = find.byKey(Key('removeItem$index'));
  await tester.ensureVisible(remove);
  await tester.pump();
  await tester.tap(remove);
}

Future<void> _pressToggle(WidgetTester tester, int index) async {
  final toggle = find.byKey(Key('itemToggle$index'));
  expect(toggle, findsOneWidget,
      reason: 'item row $index is not on the page: no such row, or the '
          'list has not built it yet');
  tester.widget<IconButton>(toggle).onPressed!();
  await tester.pump();
}

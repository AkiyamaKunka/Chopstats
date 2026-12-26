/// A tap on the tab that is open takes its page back to the top, as in the
/// iPhone's own apps: History's search and range stand there, 90 days of
/// rows further up. It only read the list again. Going from one tab to
/// another still leaves each page where it was.
library;

import 'package:calorie_tracker/core/coerce.dart' show addCalendarDays;
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

Finder _tab(String label) => find.descendant(
    of: find.byType(NavigationBar), matching: find.text(label));

/// The up and down scroll view of the tab on screen.
ScrollPosition _page(WidgetTester tester) => tester
    .stateList<ScrollableState>(find.byType(Scrollable))
    .firstWhere((s) => s.position.axis == Axis.vertical)
    .position;

void main() {
  Future<void> open(WidgetTester tester, {Size size = const Size(390, 700)}) {
    final now = DateTime.now();
    final dao = FakeDao();
    var id = 0;
    for (var n = 0; n < 14; n++) {
      dao.seed(foodMeal(
          id: ++id, date: isoDate(now), items: [foodItem('Rice', 100)]));
    }
    for (var n = 1; n < 28; n++) {
      dao.seed(foodMeal(
          id: ++id,
          date: isoDate(addCalendarDays(now, -n)),
          items: [foodItem('Rice', 100)]));
    }
    return pumpApp(tester, HomeShell(services: makeServices(dao: dao)),
        size: size, padding: const EdgeInsets.only(top: 47, bottom: 34));
  }

  Future<double> scrollDown(WidgetTester tester) async {
    _page(tester).jumpTo(_page(tester).maxScrollExtent * 0.8);
    await tester.pumpAndSettle();
    return _page(tester).pixels;
  }

  for (final tab in ['Today', 'History', 'Body', 'Settings']) {
    testWidgets('$tab: a second tap on it goes to the top', (tester) async {
      await open(tester, size: const Size(390, 480));
      await tester.tap(_tab(tab));
      await tester.pumpAndSettle();
      final down = await scrollDown(tester);
      expect(down, greaterThan(20));

      final other = tab == 'Settings' ? 'Today' : 'Settings';
      await tester.tap(_tab(other));
      await tester.pumpAndSettle();
      await tester.tap(_tab(tab));
      await tester.pumpAndSettle();
      expect(_page(tester).pixels, down,
          reason: 'coming back from $other, the page stands where it was');

      await tester.tap(_tab(tab));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(_page(tester).pixels, inExclusiveRange(0, down),
          reason: 'it glides');
      await tester.pumpAndSettle();
      expect(_page(tester).pixels, 0);

      // At the top a tap moves nothing.
      await tester.tap(_tab(tab));
      await tester.pumpAndSettle();
      expect(_page(tester).pixels, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('with animations off it is there at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester);
    expect(await scrollDown(tester), greaterThan(20));
    await tester.tap(_tab('Today'));
    await tester.pump();
    expect(_page(tester).pixels, 0);
    await tester.pumpAndSettle();
  });
}

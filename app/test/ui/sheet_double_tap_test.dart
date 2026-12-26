/// A double tap on the button that opens a grouped sheet (Log on Today)
/// opens the sheet and nothing else. Its second tap landed on whatever had
/// come up under the finger: 100 ms apart it opened Describe a meal, 250 to
/// 400 ms apart Fix a meal; or it met the dimmed area around the sheet,
/// which closed it again, so the button seemed to do nothing.
library;

import 'dart:async';

import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/widgets/grouped.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

const _frame = Duration(milliseconds: 16);

/// Frames of [each] until [ms] have passed.
Future<void> _wait(WidgetTester tester, int ms,
    {Duration each = _frame}) async {
  for (var t = 0; t < ms; t += each.inMilliseconds) {
    await tester.pump(each);
  }
}

void main() {
  Future<Offset> today(WidgetTester tester) async {
    final dao = FakeDao()
      ..seed(foodMeal(
          id: 1,
          date: isoDate(DateTime.now()),
          items: [foodItem('Rice', 200)]));
    await pumpApp(tester, HomeShell(services: makeServices(dao: dao)),
        padding: const EdgeInsets.only(top: 47, bottom: 34));
    return tester.getCenter(find.byKey(const Key('addMealFab')));
  }

  void expectLogSheet(WidgetTester tester, String when) {
    expect(find.byType(GroupedSheet), findsOneWidget, reason: when);
    expect(find.byKey(const Key('addFromText')).hitTestable(), findsOneWidget,
        reason: when);
    // No page over the shell, and no second sheet.
    expect(ModalRoute.of(tester.element(find.byType(GroupedSheet)))!.isCurrent,
        isTrue,
        reason: when);
  }

  for (final (name, frame) in [
    ('60 frames a second', _frame),
    ('a phone that drops frames', const Duration(milliseconds: 50)),
  ]) {
    for (final gap in const [60, 100, 150, 200, 250, 300, 350]) {
      testWidgets('two taps on Log $gap ms apart, $name: the Log sheet',
          (tester) async {
        final log = await today(tester);
        await tester.tapAt(log);
        await _wait(tester, gap, each: frame);
        await tester.tapAt(log);
        await tester.pumpAndSettle();
        expectLogSheet(tester, 'after a second tap at $gap ms');

        // The sheet is no longer deaf: a row opens its page.
        await tester.tap(find.byKey(const Key('addFromText')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('addTextField')), findsOneWidget);
      });
    }
  }

  testWidgets('the area around the sheet closes it once it has stood',
      (tester) async {
    await today(tester);
    await tester.tap(find.byKey(const Key('addMealFab')));
    await _wait(tester, 200);
    await tester.tapAt(const Offset(20, 80));
    await tester.pumpAndSettle();
    expectLogSheet(tester, 'a tap around it as it comes up');

    await tester.tapAt(const Offset(20, 80));
    await tester.pumpAndSettle();
    expect(find.byType(GroupedSheet), findsNothing);
  });

  testWidgets('with animations off the sheet stands at once, and the second '
      'tap still does nothing', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    var picked = 0;
    await pumpApp(
        tester,
        Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => unawaited(showGroupedSheet<void>(context,
                        builder: (_) => SizedBox(
                            height: 600,
                            child: TextButton(
                                onPressed: () => picked++,
                                child: const Text('row'))))),
                    child: const SizedBox.expand(child: Text('open'))))));
    const at = Offset(195, 600);
    await tester.tapAt(at);
    await _wait(tester, 200);
    expect(find.text('row').hitTestable(at: Alignment.center), findsNothing);
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(picked, 0);
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(picked, 1);
  });
}

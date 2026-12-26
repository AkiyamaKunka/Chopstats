// A double tap on what opens the Body log sheet. The second tap lands on a
// sheet that nobody has seen yet, 180 to 350 ms after the first: on Save it
// wrote the day again and closed the sheet, so Log looked dead; on the Hip
// field it took the cursor from Weight, and the weight typed next was
// stored as a hip size. From an upper day in History it hit the dimmed area
// and closed the sheet too.
//
// The whole shell is drawn: where the second tap lands depends on where the
// Log button stands above the tab bar.
import 'package:calorie_tracker/core/coerce.dart' show addCalendarDays, isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

void main() {
  setUpAll(loadIphoneFonts);

  final today = isoDate(DateTime.now());
  final save = find.byKey(const Key('bodySheetSave'));

  Future<FakeDao> openBody(WidgetTester tester,
      {int days = 0, Size size = const Size(390, 844)}) async {
    final dao = FakeDao();
    for (var i = 0; i < days; i++) {
      final d = isoDate(addCalendarDays(DateTime.now(), -i));
      dao.weightsByDate[d] = WeightEntry(d, 72.5 + i / 10);
    }
    await pumpApp(
      tester,
      HomeShell(
        services: UiServices(
          dao: dao,
          analyzer: FakeAnalyzer(),
          executor: FakeExecutor(),
          settings: FakeSettings(apiKey: 'k'),
          picker: FakePicker(),
          requestPhotoPermission: () async => true,
        ),
      ),
      size: size,
      padding: const EdgeInsets.only(top: 47, bottom: 34),
    );
    await tester.tap(find.text('Body'));
    await tester.pumpAndSettle();
    return dao;
  }

  /// Two taps at the middle of [target], [ms] apart, with the frames a
  /// phone draws in between.
  Future<void> doubleTap(WidgetTester tester, Finder target, int ms) async {
    final at = tester.getCenter(target);
    await tester.tapAt(at);
    await tester.pump();
    for (var t = 0; t < ms; t += 20) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.tapAt(at);
    await tester.pumpAndSettle();
  }

  bool focused(WidgetTester tester, String key) => tester
      .widget<EditableText>(find.descendant(
          of: find.byKey(Key(key)), matching: find.byType(EditableText)))
      .focusNode
      .hasFocus;

  final log = find.byKey(const Key('logBodyButton'));

  for (final ms in [100, 200, 300]) {
    testWidgets('two taps on Log $ms ms apart, nothing stored today: the '
        'cursor stays in Weight', (tester) async {
      final dao = await openBody(tester);
      await doubleTap(tester, log, ms);
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(save, findsOneWidget);
      expect(find.byKey(const Key('bodySheetError')), findsNothing);
      expect(focused(tester, 'bodyWeightField'), isTrue);

      tester.testTextInput.enterText('72.5');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(dao.weightsByDate[today]?.kg, 72.5);
      expect(dao.measurementsByDate, isEmpty);
    });

    testWidgets('two taps on Log $ms ms apart with a weight today: the sheet '
        'stays open and writes nothing', (tester) async {
      final dao = await openBody(tester, days: 1);
      await doubleTap(tester, log, ms);
      expect(save, findsOneWidget);
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(dao.savedWeights, isEmpty);
    });
  }

  testWidgets('two taps on a day in History: its sheet stays open, and a tap '
      'beside it closes it as before', (tester) async {
    final dao = await openBody(tester, days: 12);
    // The day stands in the upper half of the screen, over the sheet.
    await tester.drag(find.byType(CustomScrollView).last, const Offset(0, -500));
    await tester.pumpAndSettle();
    final day = find.byKey(
        Key('bodyDay${isoDate(addCalendarDays(DateTime.now(), -2))}'));
    expect(tester.getCenter(day).dy, lessThan(400));
    await doubleTap(tester, day, 200);
    expect(save, findsOneWidget);

    await tester.pump(const Duration(milliseconds: 400));
    await tester.tapAt(const Offset(195, 80));
    await tester.pumpAndSettle();
    expect(save, findsNothing);
    expect(dao.savedWeights, isEmpty);
  });
}

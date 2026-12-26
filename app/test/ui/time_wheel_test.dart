// Choosing a time: the system's wheel in a sheet on an iPhone, Material's
// clock face on Android.
import 'package:calorie_tracker/ui/widgets/pickers.dart';
import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  late List<TimeOfDay?> answers;

  Future<void> open(WidgetTester tester,
      {String lang = 'en',
      Size size = const Size(390, 844),
      double scale = 1}) async {
    answers = [];
    await pumpApp(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answers.add(await showAppTimePicker(
                context: context,
                initialTime: const TimeOfDay(hour: 21, minute: 0),
                title: 'Summary Time')),
            child: const Text('open'),
          ),
        ),
      ),
      size: size,
      locale: Locale(lang),
      scale: scale,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  final wheel = find.byType(CupertinoDatePicker);
  final done = find.byKey(const Key('timeWheelDone'));

  testWidgets('iPhone: Done returns the time the wheel shows', (tester) async {
    await open(tester);
    expect(find.byType(TimePickerDialog), findsNothing);
    expect(find.text('Summary Time'), findsOneWidget);
    expect(find.text('PM'), findsOneWidget);
    // One notch up on the minutes, then Done.
    await tester.drag(find.text('00').first, const Offset(0, -32),
        touchSlopY: 0, warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(answers, [const TimeOfDay(hour: 21, minute: 1)]);
  }, variant: ios);

  testWidgets('iPhone: Done without a turn keeps the time, a tap outside '
      'changes nothing', (tester) async {
    await open(tester);
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(answers, [const TimeOfDay(hour: 21, minute: 0)]);

    await open(tester);
    await tester.tapAt(const Offset(200, 60));
    await tester.pumpAndSettle();
    expect(wheel, findsNothing);
    expect(answers, [null]);
  }, variant: ios);

  // Flutter's own texts for the wheel write '09'.
  testWidgets('iPhone, English on a 12-hour phone: the hour is 9, not 09',
      (tester) async {
    await open(tester);
    expect(find.descendant(of: wheel, matching: find.text('9')),
        findsOneWidget);
    expect(find.descendant(of: wheel, matching: find.text('09')),
        findsNothing);
    expect(tester.getCenter(find.text('PM')).dx,
        greaterThan(tester.getCenter(find.text('00').first).dx));
  }, variant: ios);

  testWidgets('iPhone, Chinese: 24 hours, as the app writes its times',
      (tester) async {
    await open(tester, lang: 'zh');
    expect(tester.widget<CupertinoDatePicker>(wheel).use24hFormat, isTrue);
    expect(find.text('完成'), findsOneWidget);
  }, variant: ios);

  for (final lang in const ['en', 'zh']) {
    testWidgets('iPhone, $lang: at the largest text on the smallest phone '
        'Done can be reached', (tester) async {
      await open(tester,
          lang: lang, size: const Size(320, 568), scale: 53 / 17);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(done);
      await tester.pumpAndSettle();
      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(answers, [const TimeOfDay(hour: 21, minute: 0)]);
    }, variant: ios);
  }

  testWidgets('Android keeps the clock face', (tester) async {
    await open(tester);
    expect(find.byType(TimePickerDialog), findsOneWidget);
    expect(wheel, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

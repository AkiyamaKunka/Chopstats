// Weight is a one-number job: the Log sheet of a day with nothing stored
// opens ready to type, the Weight field focused and the number pad up, so
// it is Body, Log, the number, Save.
//
// Not where a keyboard is in the way: on a day that already has numbers
// (they are what the user came to see), after the date row or its picker,
// with a screen reader on (it reads the sheet's title first), and at the
// accessibility text sizes, where the pad covers the hint and Save. And
// only as the sheet opens: a keyboard that comes up later, because the text
// size or the screen reader changed, answers nothing the user did.
//
// The iPhone's decimal pad has no Return key, so Save has to show above it,
// on the smallest phones too.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/screens/log_body_sheet.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart' show SheetDragHandle;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/body_sheet.dart';
import 'fakes.dart';

void main() {
  setUpAll(loadIphoneFonts);

  final clock = DateTime(2026, 8, 2, 10);

  Future<void> show(WidgetTester tester, Widget body,
          {Size size = const Size(390, 844),
          String lang = 'en',
          double scale = 1.0}) =>
      pumpApp(tester, body,
          size: size,
          locale: Locale(lang),
          scale: scale,
          padding: const EdgeInsets.only(top: 20));

  BodyScreen bodyWith(FakeDao dao,
      {Map<String, double> weights = const {},
      List<BodyMeasurements> measurements = const []}) {
    weights.forEach((date, kg) =>
        dao.weightsByDate[date] = WeightEntry(date, kg, source: 'manual'));
    for (final m in measurements) {
      dao.measurementsByDate[m.date] = m;
    }
    return BodyScreen(dao: dao, clock: () => clock);
  }

  final logButton = find.byKey(const Key('logBodyButton'));
  final weightField = find.byKey(const Key('bodyWeightField'));
  final save = find.byKey(const Key('bodySheetSave'));

  Future<void> openLog(WidgetTester tester) async {
    await tester.tap(logButton);
    await tester.pumpAndSettle();
    expect(find.byType(LogBodySheet), findsOneWidget);
  }

  Future<void> openPicker(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('bodySheetDateRow')));
    await tester.pumpAndSettle();
  }

  Future<void> pickDay(WidgetTester tester, String day) async {
    await openPicker(tester);
    await tester.tap(find.text(day));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }

  bool focused(WidgetTester tester, String key) => tester
      .widget<EditableText>(find.descendant(
          of: find.byKey(Key(key)), matching: find.byType(EditableText)))
      .focusNode
      .hasFocus;

  void expectReady(WidgetTester tester) {
    expect(focused(tester, 'bodyWeightField'), isTrue);
    expect(tester.testTextInput.isVisible, isTrue, reason: 'the pad is up');
  }

  void expectNoKeyboard(WidgetTester tester, String reason) {
    for (final key in const [
      'bodyWeightField',
      'bodyWaistField',
      'bodyChestField',
      'bodyHipField',
    ]) {
      expect(focused(tester, key), isFalse, reason: '$key: $reason');
    }
    expect(tester.testTextInput.isVisible, isFalse, reason: reason);
  }

  void screenReader(WidgetTester tester, {required bool on}) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(accessibleNavigation: on);
    addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }

  testWidgets('Log on a day with nothing stored: type, Save, done',
      (tester) async {
    final dao = FakeDao();
    await show(tester, bodyWith(dao));
    await openLog(tester);
    expectReady(tester);
    expect(tester.testTextInput.setClientArgs!['inputType'],
        containsPair('name', 'TextInputType.number'));
    // Typed on the pad that is up, with no tap on the field.
    tester.testTextInput.enterText('81.2');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byType(LogBodySheet), findsNothing);
    expect(dao.weightsByDate.keys, ['2026-08-02']);
    expect(dao.weightsByDate['2026-08-02']!.kg, 81.2);
    expect(tester.testTextInput.isVisible, isFalse,
        reason: 'the pad leaves with the sheet');
  });

  testWidgets('the other days\' entries do not matter, today is empty',
      (tester) async {
    await show(tester, bodyWith(FakeDao(), weights: {'2026-08-01': 81.9}));
    await openLog(tester);
    expect(bodySheet('Log weight', 'Today'), findsOneWidget);
    expectReady(tester);
  });

  group('no keyboard on a day that already has numbers:', () {
    testWidgets('a weight', (tester) async {
      await show(tester, bodyWith(FakeDao(), weights: {'2026-08-02': 81.6}));
      await openLog(tester);
      expect(bodySheet('Edit entry', 'Today'), findsOneWidget);
      expectNoKeyboard(tester, 'the day has a weight');
    });

    testWidgets('measurements and no weight', (tester) async {
      await show(
          tester,
          bodyWith(FakeDao(), measurements: [
            const BodyMeasurements('2026-08-02', waistCm: 84),
          ]));
      await openLog(tester);
      expect(bodySheet('Edit entry', 'Today'), findsOneWidget);
      expectNoKeyboard(tester, 'the day has measurements');
    });

    testWidgets('opened from History', (tester) async {
      await show(tester, bodyWith(FakeDao(), weights: {'2026-07-28': 82.4}));
      await tester.tap(find.byKey(const Key('bodyDay2026-07-28')));
      await tester.pumpAndSettle();
      expect(bodySheet('Edit entry', 'Jul 28'), findsOneWidget);
      expectNoKeyboard(tester, 'the day has a weight');
    });
  });

  group('the date row puts the pad away for good:', () {
    testWidgets('its picker cancelled', (tester) async {
      await show(tester, bodyWith(FakeDao()));
      await openLog(tester);
      expectReady(tester);
      await openPicker(tester);
      expect(tester.testTextInput.isVisible, isFalse,
          reason: 'the pad does not sit over the picker');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(bodySheet('Log weight', 'Today'), findsOneWidget);
      expectNoKeyboard(tester, 'the picker was cancelled');
    });

    testWidgets('another empty day picked, and then the first one again',
        (tester) async {
      await show(tester, bodyWith(FakeDao()));
      await openLog(tester);
      await pickDay(tester, '1');
      expect(bodySheet('Log weight', 'Yesterday'), findsOneWidget);
      expectNoKeyboard(tester, 'an empty day was picked');
      await pickDay(tester, '2');
      expect(bodySheet('Log weight', 'Today'), findsOneWidget);
      expectNoKeyboard(tester, 'the first day was picked again');
    });

    testWidgets('from a day with numbers to an empty one', (tester) async {
      await show(tester, bodyWith(FakeDao(), weights: {'2026-08-02': 81.6}));
      await openLog(tester);
      await pickDay(tester, '1');
      expect(bodySheet('Log weight', 'Yesterday'), findsOneWidget);
      expectNoKeyboard(tester, 'an empty day was picked');
    });
  });

  testWidgets('no keyboard with a screen reader on, nor when it goes off '
      'with the sheet open', (tester) async {
    screenReader(tester, on: true);
    await show(tester, bodyWith(FakeDao()));
    await openLog(tester);
    expectNoKeyboard(tester, 'the title is read first');
    screenReader(tester, on: false);
    await tester.pumpAndSettle();
    expectNoKeyboard(tester, 'the sheet was open already');
  });

  for (final scale in const [1.65, 3.12]) {
    testWidgets('no keyboard at ${scale}x text, nor when the text gets '
        'smaller with the sheet open', (tester) async {
      final body = bodyWith(FakeDao());
      await show(tester, body, scale: scale);
      await openLog(tester);
      expectNoKeyboard(tester, 'the pad would cover the hint and Save');
      await show(tester, body);
      expect(find.byType(LogBodySheet), findsOneWidget);
      expectNoKeyboard(tester, 'the sheet was open already');
    });
  }

  testWidgets('the pad put away stays away while the sheet is open',
      (tester) async {
    final body = bodyWith(FakeDao());
    await show(tester, body);
    await openLog(tester);
    expectReady(tester);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await show(tester, body, scale: 1.2);
    expectNoKeyboard(tester, 'the user put it away');
  });

  testWidgets('closing the sheet untouched asks nothing', (tester) async {
    final dao = FakeDao();
    await show(tester, bodyWith(dao));
    for (final (how, close) in <(String, Future<void> Function())>[
      ('a tap outside', () => tester.tapAt(const Offset(195, 60))),
      ('back', () => tester.binding.handlePopRoute()),
    ]) {
      await openLog(tester);
      expectReady(tester);
      await close();
      await tester.pumpAndSettle();
      expect(find.byType(LogBodySheet), findsNothing, reason: how);
      expect(find.byType(AlertDialog), findsNothing, reason: how);
      expect(tester.testTextInput.isVisible, isFalse, reason: how);
    }
    expect(dao.weightsByDate, isEmpty);
    expect(dao.measurementsByDate, isEmpty);
  });

  /// The pad rises over the sheet in steps, as on the phone.
  Future<void> raisePad(WidgetTester tester, double height) async {
    for (var i = 1; i <= 5; i++) {
      tester.view.viewInsets = FakeViewPadding(bottom: height * i / 5);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  void expectSaveAndWeightInView(WidgetTester tester, double pad, String when) {
    expect(tester.takeException(), isNull);
    expect(tester.getRect(save).bottom,
        lessThanOrEqualTo(tester.view.physicalSize.height - pad),
        reason: '$when: Save is above the pad');
    expect(
        tester.getRect(weightField).top,
        greaterThanOrEqualTo(
            tester.getRect(find.byType(SheetDragHandle)).bottom),
        reason: '$when: the whole Weight field is in view');
  }

  group('Save and the Weight field show above the pad:', () {
    for (final (name, size, pad) in const [
      ('375x667', Size(375, 667), 260.0),
      ('320x568', Size(320, 568), 216.0),
      ('360x640', Size(360, 640), 260.0),
    ]) {
      for (final lang in const ['en', 'zh']) {
        // 1.5x is the largest size below the accessibility ones.
        for (final scale in const [1.0, 1.353, 1.5]) {
          testWidgets('$name $lang ${scale}x', (tester) async {
            await show(tester, bodyWith(FakeDao()),
                size: size, lang: lang, scale: scale);
            await tester.tap(logButton);
            await tester.pump();
            await raisePad(tester, pad); // while the sheet still opens
            expectReady(tester);
            expectSaveAndWeightInView(tester, pad, 'on open');
            // How many lines the message takes depends on the glyphs.
            if (!haveIphoneFonts) return;
            // A number out of bounds: the message pushes Save down, and
            // typing the right one brings it back.
            tester.testTextInput.enterText('5');
            await tester.pumpAndSettle();
            await tester.tap(save);
            await tester.pumpAndSettle();
            expect(find.byKey(const Key('bodySheetError')), findsOneWidget);
            tester.testTextInput.enterText('81.2');
            await tester.pumpAndSettle();
            expectSaveAndWeightInView(tester, pad, 'after an error');
          });
        }
      }
    }

    testWidgets('also when the field is tapped, on a day with a weight',
        (tester) async {
      await show(tester, bodyWith(FakeDao(), weights: {'2026-08-02': 81.6}),
          size: const Size(375, 667), scale: 1.353);
      await openLog(tester);
      await tester.tap(weightField);
      await raisePad(tester, 260);
      expectReady(tester);
      expectSaveAndWeightInView(tester, 260, 'on a tap');
    });
  });
}

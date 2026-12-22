// Edit meal's form and its Save button (widgets/save_room.dart). With no
// keyboard up the form ends above Save, which is as wide as the form:
// nothing of the form is ever under it. A keyboard covers that room first,
// then Save floats over the keyboard in its own width, as
// meal_editor_save_clear_test.dart and fab_clearance_test.dart pin it.
import 'dart:math' show max, min;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_correction.dart' show kUserNotesKey;
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/editor_rows.dart';
import 'fakes.dart';

Finder _key(String k) => find.byKey(Key(k));

Rect _rect(WidgetTester tester, String key) => tester.getRect(_key(key));

const _phone = Size(390, 844);
const _keyboard = 336.0;

Meal _meal() => Meal(
      id: 1,
      date: '2026-12-04',
      time: '12:10 PM',
      timestamp: '2026-12-04T12:10:00.000',
      source: MealSource.appPhoto,
      imageHash: 'h1',
      analysis: {
        'is_food': true,
        'meal_description': 'Chicken rice bowl with broccoli',
        'total_calories': 582,
        'total_protein_g': 53,
        'total_carbs_g': 61,
        'total_fat_g': 9,
        'food_items': [
          for (final (name, kcal, p, c, f) in [
            ('Grilled chicken (~150 g)', 248, 46, 0, 5),
            ('Steamed rice (~180 g)', 234, 4, 51, 0),
            ('Broccoli (~90 g)', 50, 2, 5, 2),
            ('Teriyaki sauce (1 tbsp)', 50, 1, 5, 2),
          ])
            {
              'name': name,
              'estimated_calories': kcal,
              'protein_g': p,
              'carbs_g': c,
              'fat_g': f,
            },
        ],
        kUserNotesKey: const [
          {'text': 'only half the rice', 'at': '2026-12-04T12:00:00.000Z'},
          {'text': 'no sauce', 'at': '2026-12-04T12:05:00.000Z'},
        ],
      },
    );

Future<FakeDao> _open(
  WidgetTester tester, {
  Size size = _phone,
  Locale locale = const Locale('en'),
  double scale = 1.0,
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  final dao = FakeDao()..seed(_meal());
  await pumpApp(
    tester,
    MealEditorScreen(
      dao: dao,
      meal: dao.meals.first,
      settings: FakeSettings(),
      noteCorrector: FakeExecutor(),
      now: () => DateTime(2026, 12, 4, 19),
    ),
    size: size,
    locale: locale,
    scale: scale,
    padding: padding,
  );
  return dao;
}

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(find
        .descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable))
        .first)
    .position;

Rect _list(WidgetTester tester) => tester.getRect(find.byType(ListView));

/// Scrolls to the form's very end: a lazy list's extent grows as the
/// children at its end are built.
Future<void> _toEnd(WidgetTester tester) async {
  final position = _position(tester);
  var extent = -1.0;
  for (var i = 0; i < 40 && position.maxScrollExtent != extent; i++) {
    extent = position.maxScrollExtent;
    position.jumpTo(extent);
    await tester.pump();
  }
  expect(position.pixels, position.maxScrollExtent);
}

/// Opens the first food's row, wherever the text size puts it.
Future<void> _openFirstRow(WidgetTester tester) async {
  final position = _position(tester);
  while (_key('itemToggle0').evaluate().isEmpty) {
    expect(position.pixels, lessThan(position.maxScrollExtent));
    position.jumpTo(min(position.pixels + 200, position.maxScrollExtent));
    await tester.pump();
  }
  await openItemRow(tester, 0);
}

/// The fields, buttons, cards and texts of the form as they show: what the
/// list lays out, cut at its edges.
Iterable<(String, Rect)> _parts(WidgetTester tester) sync* {
  final shown = _list(tester);
  final parts = find.descendant(
      of: find.byType(ListView),
      matching: find.byWidgetPredicate((w) =>
          w is TextField ||
          w is ButtonStyleButton ||
          w is IconButton ||
          w is Card ||
          w is Text));
  for (final e in parts.evaluate()) {
    final box = e.renderObject! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (rect.overlaps(shown)) yield ('${e.widget}', rect.intersect(shown));
  }
}

/// The keyboard [height] pt up, as an iPhone or an Android phone reports
/// it: it takes the bottom inset [bar] as it covers it.
Future<void> _keyboardAt(WidgetTester tester, double height,
    {double bar = 0}) async {
  tester.view.viewInsets = FakeViewPadding(bottom: height);
  tester.view.padding =
      FakeViewPadding(top: 47, bottom: max(0, bar - height));
  await tester.pump(const Duration(milliseconds: 16));
}

/// The editor on a phone whose own insets change with its keyboard
/// ([_keyboardAt]); [pumpApp] keeps them fixed.
Future<FakeDao> _openOnPhone(WidgetTester tester, {double bar = 34}) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1.0;
  tester.view.viewPadding = FakeViewPadding(top: 47, bottom: bar);
  tester.view.padding = FakeViewPadding(top: 47, bottom: bar);
  addTearDown(tester.view.reset);
  final dao = FakeDao()..seed(_meal());
  await tester.pumpWidget(MaterialApp(
    theme: iphoneAppTheme(Brightness.light),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MealEditorScreen(
      dao: dao,
      meal: dao.meals.first,
      settings: FakeSettings(),
      noteCorrector: FakeExecutor(),
      now: () => DateTime(2026, 12, 4, 19),
    ),
  ));
  await tester.pumpAndSettle();
  return dao;
}

void main() {
  setUpAll(loadIphoneFonts);

  group('no keyboard up', () {
    for (final locale in const [Locale('en'), Locale('zh')]) {
      for (final (scale, size) in const [
        (1.0, _phone),
        (2.0, _phone),
        (53 / 17, _phone), // AX5
        (1.0, Size(320, 568)),
      ]) {
        for (final (name, bottom) in const [
          ('no bottom inset', 0.0),
          ('a home indicator', 34.0),
          ('3-button navigation', 48.0),
        ]) {
          testWidgets(
              '${locale.languageCode} at ${scale.toStringAsFixed(2)}x on '
              '${size.width.round()} pt with $name: wherever the form is '
              'scrolled, nothing of it is under Save', (tester) async {
            await _open(tester,
                size: size,
                locale: locale,
                scale: scale,
                padding: EdgeInsets.only(top: 47, bottom: bottom));
            await _openFirstRow(tester);
            _position(tester).jumpTo(0);
            await tester.pump();
            final save = _rect(tester, 'saveMealButton');
            expect(save.left, closeTo(16, 0.01),
                reason: 'as wide as the form');
            expect(save.right, closeTo(size.width - 16, 0.01));
            expect(size.height - save.bottom, closeTo(16 + bottom, 0.01),
                reason: 'where Save always stands');

            final position = _position(tester);
            var parts = 0;
            for (var at = 0.0;; at += 60) {
              position.jumpTo(min(at, position.maxScrollExtent));
              await tester.pump();
              for (final (what, rect) in _parts(tester)) {
                parts++;
                expect(rect.overlaps(save), isFalse,
                    reason: '$what $rect is under Save $save');
              }
              if (at >= position.maxScrollExtent) break;
            }
            expect(parts, greaterThan(20));

            // Its end shows whole, and not far above Save.
            await _toEnd(tester);
            for (final k in ['mealNoteSaved1', 'mealNoteRemove1']) {
              expect(_rect(tester, k).bottom, lessThanOrEqualTo(save.top),
                  reason: k);
            }
            expect(save.top - _rect(tester, 'mealNoteSaved1').bottom,
                lessThan(40));
            expect(tester.takeException(), isNull);
          });
        }
      }
    }

    testWidgets('with insets at the sides (a camera cutout, a bar) Save '
        'stands between them', (tester) async {
      await _open(tester,
          size: const Size(844, 390),
          padding: const EdgeInsets.only(left: 47, right: 59, bottom: 21));
      final save = _rect(tester, 'saveMealButton');
      expect(save.left, closeTo(47 + 16, 0.01));
      expect(save.right, closeTo(844 - 59 - 16, 0.01));
    });

    testWidgets('Save is pressed at either end', (tester) async {
      for (final atStart in [true, false]) {
        final dao = await _open(tester);
        await tester.enterText(_key('editorCalories'), '600');
        final save = _rect(tester, 'saveMealButton');
        await tester.tapAt(Offset(
            atStart ? save.left + 24 : save.right - 24, save.center.dy));
        await tester.pumpAndSettle();
        expect(dao.fieldUpdates, hasLength(1), reason: 'at start: $atStart');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a larger text size makes Save taller: the form still ends '
        'above it', (tester) async {
      await _openOnPhone(tester);
      final before = _rect(tester, 'saveMealButton');
      expect(_list(tester).bottom, lessThanOrEqualTo(before.top));
      tester.platformDispatcher.textScaleFactorTestValue = 53 / 17;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      final after = _rect(tester, 'saveMealButton');
      expect(after.height, greaterThan(before.height));
      expect(_list(tester).bottom, lessThanOrEqualTo(after.top));
    });

    // A snackbar shows over the end of the form for a moment: the app's
    // own floats above Save, the framework's plain one lifts Save. Neither
    // moves the form.
    for (final behavior in SnackBarBehavior.values) {
      testWidgets('a ${behavior.name} snackbar does not move the form',
          (tester) async {
        await _openOnPhone(tester);
        await _toEnd(tester);
        final list = _list(tester);
        final last = _rect(tester, 'mealNoteSaved1');
        final save = _rect(tester, 'saveMealButton');
        tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
            .showSnackBar(
                SnackBar(content: const Text('Hello'), behavior: behavior));
        await tester.pumpAndSettle();
        expect(find.text('Hello'), findsOneWidget);
        expect(_list(tester), list);
        expect(_rect(tester, 'mealNoteSaved1'), last);
        if (behavior == SnackBarBehavior.floating) {
          expect(_rect(tester, 'saveMealButton'), save);
          expect(tester.getRect(find.text('Hello')).bottom,
              lessThan(save.top));
        }
      });
    }
  });

  group('the keyboard', () {
    testWidgets('up, Save floats over it in its own width, and the form runs '
        'on beside it', (tester) async {
      await _openOnPhone(tester);
      for (var i = 1; i <= 14; i++) {
        await _keyboardAt(tester, _keyboard * i / 14, bar: 34);
      }
      await tester.pumpAndSettle();
      final save = _rect(tester, 'saveMealButton');
      expect(save.width, lessThan(140));
      expect(save.right, closeTo(_phone.width - 16, 0.01));
      expect(save.bottom, closeTo(_phone.height - _keyboard - 16, 0.01));
      expect(_list(tester).bottom, closeTo(_phone.height - _keyboard, 0.01));
      // The form's end still scrolls clear of it.
      await _toEnd(tester);
      final end = _rect(tester, 'mealNoteSaved1').bottom;
      expect(end, lessThanOrEqualTo(save.top));
      expect(save.top - end, lessThan(40));
    });

    testWidgets('coming up, it covers the room under the form before it '
        'moves the form\'s edge', (tester) async {
      await _openOnPhone(tester);
      final rest = _list(tester).bottom;
      expect(rest, lessThan(_phone.height));
      for (var height = 7.0; height <= _keyboard; height += 7) {
        await _keyboardAt(tester, height, bar: 34);
        expect(_list(tester).bottom,
            closeTo(min(rest, _phone.height - height), 0.01),
            reason: '$height pt up');
      }
    });

    // The note, at the form's end, is typed with the keyboard up; a drag
    // of the form puts it away.
    testWidgets('going down, it takes the form\'s end with it: no jump',
        (tester) async {
      await _openOnPhone(tester);
      await _keyboardAt(tester, _keyboard, bar: 34);
      await _toEnd(tester);
      var bottom = _rect(tester, 'mealNoteSaved1').bottom;
      for (var height = _keyboard - 7; height >= 0; height -= 7) {
        await _keyboardAt(tester, height, bar: 34);
        final now = _rect(tester, 'mealNoteSaved1').bottom;
        expect(now - bottom, inInclusiveRange(-0.01, 7.01),
            reason: '$height pt up');
        bottom = now;
      }
      final save = _rect(tester, 'saveMealButton');
      expect(bottom, lessThanOrEqualTo(save.top));
      expect(save.top - bottom, lessThan(40));
    });

    testWidgets('moving, it does not build the form again', (tester) async {
      await _openOnPhone(tester);
      await _keyboardAt(tester, 7, bar: 34);
      final field = tester.widget(_key('editorCalories'));
      for (final height in [40.0, 80.0, 200.0, _keyboard, 200.0, 40.0]) {
        await _keyboardAt(tester, height, bar: 34);
        expect(tester.widget(_key('editorCalories')), same(field),
            reason: '$height pt up');
      }
    });
  });
}

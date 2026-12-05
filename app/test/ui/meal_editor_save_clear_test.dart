// Edit meal: Save never covers the field being typed (design L4).
//
// The framework brings a focused field's line to 20 pt above the keyboard,
// which is where the Save button floats: with the keyboard up, Save sat on
// an item's last number field (iPhone simulator, 2026-12-04), and with an
// item on one line it would sit on its kcal. Each field of the form now
// asks for the room Save takes, measured where Save floats, so a field
// ends whole above Save: when the focus arrives, as the keyboard comes up,
// and at each keystroke.
import 'dart:math' show max, min;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/editor_rows.dart';
import 'fakes.dart';

DateTime _clock() => DateTime(2026, 12, 4, 19, 5);

Map<String, dynamic> _item(String name, num kcal, num p, num c, num f) => {
      'name': name,
      'estimated_calories': kcal,
      'protein_g': p,
      'carbs_g': c,
      'fat_g': f,
    };

const _bowl = 'Chicken rice bowl with broccoli';

/// A meal of [items] foods: with eight, taller than a phone's screen.
Meal _meal({int items = 2, String description = _bowl}) => Meal(
      id: 1,
      date: '2026-12-04',
      time: '10:04 AM',
      timestamp: '2026-12-04T10:04:00.000',
      source: MealSource.appPhoto,
      imageHash: 'h1',
      analysis: {
        'is_food': true,
        'meal_description': description,
        'total_calories': 382 + 50 * items,
        'total_protein_g': 48 + items,
        'total_carbs_g': 41 + 5 * items,
        'total_fat_g': 1 + 2 * items,
        'food_items': [
          _item('Grilled chicken (~150 g)', 248, 46, 0, 5),
          _item('Steamed rice (~180 g)', 234, 4, 51, 0),
          for (var i = 3; i <= items; i++) _item('Side dish $i', 50, 1, 5, 2),
        ],
      },
    );

Finder _key(String k) => find.byKey(Key(k));

Rect _rect(WidgetTester tester, String key) => tester.getRect(_key(key));

Future<void> _open(
  WidgetTester tester, {
  required Size size,
  int items = 2,
  Locale locale = const Locale('en'),
  double scale = 1.0,
  EdgeInsets padding = EdgeInsets.zero,
  String description = _bowl,
}) async {
  final dao = FakeDao()..seed(_meal(items: items, description: description));
  await pumpApp(
    tester,
    MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
    size: size,
    locale: locale,
    scale: scale,
    padding: padding,
  );
}

ScrollableState _list(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable).first);

/// Scrolls the form until [key] is built.
Future<void> _build(WidgetTester tester, String key) async {
  final position = _list(tester).position;
  while (_key(key).evaluate().isEmpty) {
    expect(position.pixels, lessThan(position.maxScrollExtent),
        reason: '$key is not in the form');
    position.jumpTo(min(position.pixels + 200, position.maxScrollExtent));
    await tester.pump();
  }
}

/// Puts [key] at the list's bottom edge: where Save floats, and where the
/// keyboard comes up.
Future<void> _toBottomEdge(WidgetTester tester, String key) async {
  await _build(tester, key);
  await Scrollable.ensureVisible(tester.element(_key(key)), alignment: 1);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadIphoneFonts);

  const keyboard = 336.0;
  const phone = Size(390, 844); // 6.1-inch
  const small = Size(375, 667); // an SE

  /// [field] is whole between the app bar and the Save button, and so
  /// above the keyboard.
  void expectClear(WidgetTester tester, String field, Size size,
      {double inset = 0, required String when}) {
    final rect = _rect(tester, field);
    final save = _rect(tester, 'saveMealButton');
    final top = tester.getRect(find.byType(AppBar)).bottom;
    expect(save.bottom, lessThanOrEqualTo(size.height - inset + 0.01),
        reason: '$when: Save floats over the keyboard');
    expect(rect.bottom, lessThanOrEqualTo(save.top + 0.01),
        reason: '$when: Save covers $field ($rect under $save)');
    expect(rect.top, greaterThanOrEqualTo(top - 0.01),
        reason: '$when: $field is under the app bar');
  }

  for (final (locale, scale, size, home, steps) in [
    (const Locale('en'), 1.0, phone, false, 1),
    (const Locale('en'), 1.0, phone, true, 8),
    (const Locale('zh'), 1.0, small, false, 1),
    (const Locale('zh'), 1.0, phone, true, 1),
    (const Locale('en'), 1.35, phone, true, 8),
    (const Locale('en'), 53 / 17, phone, true, 1), // AX5
    (const Locale('zh'), 53 / 17, phone, false, 8),
    (const Locale('zh'), 2.0, small, false, 1),
  ]) {
    // The 6th of 8 items' kcal, and the last field of an open row: its
    // fat (the 5th row's, opened).
    for (final (field, row) in [('itemCal5', null), ('itemFat4', 4)]) {
      testWidgets(
          '${locale.languageCode} at ${scale.toStringAsFixed(2)}x on '
          '${size.width.round()} pt${home ? ' with a home indicator' : ''}'
          ', the keyboard up ${steps == 1 ? 'at once' : 'over $steps frames'}'
          ': $field shows whole above Save', (tester) async {
        await _open(tester,
            items: 8,
            locale: locale,
            scale: scale,
            size: size,
            padding: home
                ? const EdgeInsets.only(top: 59, bottom: 34)
                : EdgeInsets.zero);
        if (row != null) {
          await _build(tester, 'itemToggle$row');
          await openItemRow(tester, row);
        }
        await _toBottomEdge(tester, field);
        // Where a tap finds it: at the list's end, under Save.
        final before = _rect(tester, field);
        final save = _rect(tester, 'saveMealButton');
        expect(before.bottom, greaterThan(save.top),
            reason: 'the field starts under Save');
        expect(before.right > save.left && save.right > before.left, isTrue,
            reason: 'the field is under Save, not beside it');

        // The focus alone (a hardware keyboard): clear of Save where it
        // floats over the screen's end.
        await tester.showKeyboard(_key(field));
        await tester.pumpAndSettle();
        expectClear(tester, field, size, when: 'focused, no keyboard');

        // The keyboard comes up.
        final keys = size == small ? 260.0 : keyboard;
        for (var i = 1; i <= steps; i++) {
          tester.view.viewInsets = FakeViewPadding(bottom: keys * i / steps);
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expectClear(tester, field, size, inset: keys, when: 'keyboard up');

        // Scrolled back under Save by hand, the next keystroke brings it
        // up again.
        final position = _list(tester).position;
        final under = _rect(tester, 'saveMealButton').top -
            _rect(tester, field).top -
            4;
        position.jumpTo(position.pixels - under);
        await tester.pump();
        expect(_rect(tester, field).bottom,
            greaterThan(_rect(tester, 'saveMealButton').top));
        await tester.enterText(_key(field), '12');
        await tester.pumpAndSettle();
        expectClear(tester, field, size, inset: keys, when: 'typed');

        // The keyboard goes: still clear.
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        expectClear(tester, field, size, when: 'keyboard down');
      });
    }
  }

  testWidgets("on a small phone the totals' last field clears Save too",
      (tester) async {
    await _open(tester, size: small);
    // The keyboard is up already, on the description: Save floats over
    // the totals' Fat.
    await tester.showKeyboard(_key('editorDescription'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    expect(_rect(tester, 'editorFat').bottom,
        greaterThan(_rect(tester, 'saveMealButton').top),
        reason: 'Fat starts under Save');
    // The focus moves to it.
    await tester.showKeyboard(_key('editorFat'));
    await tester.pumpAndSettle();
    expectClear(tester, 'editorFat', small, inset: 320, when: 'focused');
  });

  // The screen as an iPhone with a home indicator reports it, frame by
  // frame: the keyboard's height grows, and the safe area under the page
  // shrinks as the keyboard covers the home indicator. Save floats 50 pt
  // over the screen's end, then 16 pt over the keyboard. (The tests above
  // keep the safe area fixed, as the harness does.)
  for (final (field, row) in [('itemCal5', null), ('itemFat4', 4)]) {
    testWidgets(
        'as an iPhone reports its screen, the keyboard rising over 14 '
        'frames: $field ends just clear of Save', (tester) async {
      const safe = FakeViewPadding(top: 59, bottom: 34);
      tester.view.physicalSize = phone;
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewPadding = safe;
      tester.view.padding = safe;
      addTearDown(tester.view.reset);
      final dao = FakeDao()..seed(_meal(items: 8));
      await tester.pumpWidget(MaterialApp(
        theme: iphoneAppTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
      ));
      await tester.pumpAndSettle();
      if (row != null) {
        await _build(tester, 'itemToggle$row');
        await openItemRow(tester, row);
      }
      await _toBottomEdge(tester, field);
      final save = _rect(tester, 'saveMealButton');
      expect(phone.height - save.bottom, moreOrLessEquals(50, epsilon: 0.01),
          reason: 'Save floats over the home indicator');
      expect(_rect(tester, field).bottom, greaterThan(save.top),
          reason: 'the field starts under Save');

      await tester.showKeyboard(_key(field));
      await tester.pumpAndSettle();
      expectClear(tester, field, phone, when: 'focused, no keyboard');

      const frames = 14;
      for (var i = 1; i <= frames; i++) {
        final inset = keyboard * i / frames;
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        tester.view.padding =
            FakeViewPadding(top: 59, bottom: max(0, 34 - inset));
        await tester.pump(const Duration(milliseconds: 16));
      }
      // (On the way up the field trails the keyboard by a frame: the
      // framework scrolls after it has laid the frame out.)
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final up = _rect(tester, 'saveMealButton');
      expect(phone.height - keyboard - up.bottom,
          moreOrLessEquals(16, epsilon: 0.01),
          reason: 'Save floats over the keyboard');
      expectClear(tester, field, phone, inset: keyboard, when: 'keyboard up');
      // Measured where Save floats now: the field is brought just clear of
      // it, not the 34 pt further the home indicator's room would add.
      expect(up.top - _rect(tester, field).bottom, lessThan(24),
          reason: 'the field is pushed further up the page than Save needs');
    });
  }

  // At large text a name has the whole line, so Save floats over it too.
  // The focus puts the caret at the name's end: its last line shows, and
  // the field's end with it.
  testWidgets("at 2.00x an item's name clears Save", (tester) async {
    await _open(tester, items: 8, scale: 2.0, size: phone);
    await _toBottomEdge(tester, 'itemName5');
    expect(_rect(tester, 'itemName5').bottom,
        greaterThan(_rect(tester, 'saveMealButton').top));
    await tester.showKeyboard(_key('itemName5'));
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    await tester.pumpAndSettle();
    expectClear(tester, 'itemName5', phone,
        inset: keyboard, when: 'keyboard up');
  });

  // The fields at the top of the form ask for the same room. A small phone
  // at 2.00x, with its keyboard up, has under 300 pt between the app bar
  // and Save: the total Calories then lies under the keyboard.
  testWidgets('at 2.00x on a small phone the total Calories clears Save',
      (tester) async {
    const keys = 260.0;
    await _open(tester, scale: 2.0, size: small);
    await tester.showKeyboard(_key('editorCalories'));
    await tester.pumpAndSettle();
    final before = _rect(tester, 'editorCalories');
    tester.view.viewInsets = const FakeViewPadding(bottom: keys);
    await tester.pumpAndSettle();
    expect(before.bottom, greaterThan(_rect(tester, 'saveMealButton').top),
        reason: 'left where it was, Calories would be under Save');
    expectClear(tester, 'editorCalories', small,
        inset: keys, when: 'keyboard up');
  });

  // A description of eight lines is taller than that room, so its first
  // lines go under the app bar. The focus puts the caret at its end: the
  // line being typed shows whole, and the field ends above Save.
  testWidgets('at 2.00x on a small phone a long description ends above Save',
      (tester) async {
    const keys = 260.0;
    await _open(tester,
        scale: 2.0,
        size: small,
        description: 'Grilled chicken over steamed rice with broccoli, a '
            'fried egg, pickled radish and a spoon of chili oil on the '
            'side, from the canteen');
    final before = _rect(tester, 'editorDescription');
    await tester.showKeyboard(_key('editorDescription'));
    tester.view.viewInsets = const FakeViewPadding(bottom: keys);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final save = _rect(tester, 'saveMealButton');
    expect(save.bottom, lessThanOrEqualTo(small.height - keys + 0.01),
        reason: 'Save floats over the keyboard');
    expect(before.bottom, greaterThan(save.top),
        reason: 'left where it was, the description would end under Save');
    final field = _rect(tester, 'editorDescription');
    expect(field.bottom, lessThanOrEqualTo(save.top + 0.01),
        reason: 'Save covers the end of the description ($field under $save)');
    // The caret's line, the last one.
    final text = tester.state<EditableTextState>(find.descendant(
        of: _key('editorDescription'), matching: find.byType(EditableText)));
    final caret = text.renderEditable.getLocalRectForCaret(
        TextPosition(offset: text.textEditingValue.text.length));
    final line = MatrixUtils.transformRect(
        text.renderEditable.getTransformTo(null), caret);
    expect(line.top,
        greaterThanOrEqualTo(tester.getRect(find.byType(AppBar)).bottom),
        reason: 'the line being typed is under the app bar');
    expect(line.bottom, lessThan(save.top),
        reason: 'the line being typed is under Save');
  });
}

// Edit meal on an iPhone: a vertical drag that starts on a multi-line field
// (the description, an item's name, the note) scrolls the form, as a drag
// anywhere else on it does (the editor lane's probe, 2026-12-12: an open
// meal at 390 × 844, a drag of 200 pt from the description's centre left
// the form where it was; Android was not affected).
//
// The app's iOS physics are always scrollable (ui/app.dart
// appScrollBehavior), and each multi-line field has a Scrollable of its own
// that took those physics, so it accepted every vertical drag that started
// on it, even with all its text in view, and the form did not move. The
// description and an item's name grow with their text (maxLines null) and
// never scroll inside; the note is four lines high at the standard text
// sizes and still scrolls inside itself once its text is longer than that.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/app.dart' show appScrollBehavior;
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

final _iPhone = TargetPlatformVariant.only(TargetPlatform.iOS);

DateTime _clock() => DateTime(2026, 12, 4, 19, 5);

Finder _key(String k) => find.byKey(Key(k));

/// Two foods, so the form runs past the screen on a phone.
const _bowl = Meal(
  id: 1,
  date: '2026-12-04',
  time: '10:04 AM',
  timestamp: '2026-12-04T10:04:00.000',
  source: MealSource.appPhoto,
  imageHash: 'h1',
  analysis: {
    'is_food': true,
    'meal_description': 'Chicken rice bowl with broccoli',
    'total_calories': 482,
    'total_protein_g': 50,
    'total_carbs_g': 51,
    'total_fat_g': 5,
    'food_items': [
      {
        'name': 'Grilled chicken (~150 g)',
        'estimated_calories': 248,
        'protein_g': 46,
        'carbs_g': 0,
        'fat_g': 5,
      },
      {
        'name': 'Steamed rice (~180 g)',
        'estimated_calories': 234,
        'protein_g': 4,
        'carbs_g': 51,
        'fat_g': 0,
      },
    ],
  },
);

/// The form's own scroll position.
ScrollPosition _form(WidgetTester tester) => tester
    .state<ScrollableState>(find
        .descendant(
            of: find.byType(MealEditorScreen),
            matching: find.byType(Scrollable))
        .first)
    .position;

/// The scroll position inside the field [key].
ScrollPosition _inside(WidgetTester tester, String key) => tester
    .state<ScrollableState>(
        find.descendant(of: _key(key), matching: find.byType(Scrollable)))
    .position;

/// [_bowl] open on a 390 × 844 phone at 3x, with the app's own scrolling
/// for the platform under test, and the note section offered.
Future<void> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final dao = FakeDao()..seed(_bowl);
  await tester.pumpWidget(MaterialApp(
    scrollBehavior: appScrollBehavior(defaultTargetPlatform),
    home: MealEditorScreen(
      dao: dao,
      meal: dao.meals.first,
      now: _clock,
      settings: FakeSettings(apiKey: 'k'),
      noteCorrector: FakeExecutor(),
    ),
  ));
  await tester.pumpAndSettle();
  expect(_form(tester).maxScrollExtent, greaterThan(300),
      reason: 'the form runs past the screen');
}

/// The centre of the text in the field [key]: where its own Scrollable
/// is. (A field's box can be taller: the note's hint, hidden once there is
/// text, is still laid out under it.)
Offset _textCentre(WidgetTester tester, String key) => tester.getCenter(
    find.descendant(of: _key(key), matching: find.byType(EditableText)));

/// A drag of [by] from the centre of the text in [key]; how far the form
/// moved.
Future<double> _dragFrom(WidgetTester tester, String key, Offset by) async {
  final before = _form(tester).pixels;
  await tester.dragFrom(_textCentre(tester, key), by);
  await tester.pumpAndSettle();
  return _form(tester).pixels - before;
}

/// The form scrolled to its end, the note on screen above Save.
Future<void> _toNote(WidgetTester tester) async {
  final form = _form(tester);
  // Its end is known only once the rows down to it are built.
  while (form.pixels < form.maxScrollExtent) {
    form.jumpTo(form.maxScrollExtent);
    await tester.pumpAndSettle();
  }
  expect(_textCentre(tester, 'mealNoteField').dy, lessThan(700),
      reason: 'the note is on screen, above Save');
}

void main() {
  testWidgets('a drag from the description scrolls the form', (tester) async {
    await _open(tester);
    expect(_form(tester).pixels, 0);
    expect(await _dragFrom(tester, 'editorDescription', const Offset(0, -200)),
        greaterThan(100));
  }, variant: _iPhone);

  testWidgets('a drag from an item\'s name scrolls the form', (tester) async {
    await _open(tester);
    // The Quick check card on top of the form is out of the way.
    _form(tester).jumpTo(150);
    await tester.pump();
    expect(_textCentre(tester, 'itemName1').dy, lessThan(700),
        reason: 'on screen, above Save');
    expect(await _dragFrom(tester, 'itemName1', const Offset(0, -200)),
        greaterThan(100));
  }, variant: _iPhone);

  testWidgets('a drag from a note that fits scrolls the form',
      (tester) async {
    await _open(tester);
    await _toNote(tester);
    await tester.enterText(_key('mealNoteField'), 'no sauce');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await _toNote(tester);
    expect(await _dragFrom(tester, 'mealNoteField', const Offset(0, 200)),
        lessThan(-100));
  }, variant: _iPhone);

  testWidgets('a note longer than its four lines still scrolls inside '
      'itself, and the form stays', (tester) async {
    await _open(tester);
    await _toNote(tester);
    await tester.enterText(_key('mealNoteField'),
        [for (var i = 1; i <= 12; i++) 'Line $i of a long note'].join('\n'));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await _toNote(tester);
    final note = _inside(tester, 'mealNoteField');
    expect(note.maxScrollExtent, greaterThan(100), reason: 'it overflows');
    note.jumpTo(0);
    await tester.pump();
    final form = _form(tester).pixels;
    await tester.dragFrom(
        _textCentre(tester, 'mealNoteField'), const Offset(0, -60));
    await tester.pumpAndSettle();
    expect(note.pixels, greaterThan(20), reason: 'the note scrolled');
    expect(_form(tester).pixels, form, reason: 'the form did not');
  }, variant: _iPhone);

  testWidgets('with the keyboard up, a drag from the description scrolls the '
      'form and puts the keyboard away, as a drag of the form does (N0)',
      (tester) async {
    await _open(tester);
    await tester.showKeyboard(_key('editorDescription'));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    expect(await _dragFrom(tester, 'editorDescription', const Offset(0, -200)),
        greaterThan(100));
    expect(tester.testTextInput.isVisible, isFalse);
    _form(tester).jumpTo(0);
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextField>(_key('editorDescription')).controller!.text,
        'Chicken rice bowl with broccoli');
  }, variant: _iPhone);

  // Android's own scrolling never let a field that fits take the drag: as
  // before.
  testWidgets('Android: the same drags scroll the form', (tester) async {
    await _open(tester);
    expect(await _dragFrom(tester, 'editorDescription', const Offset(0, -200)),
        greaterThan(100));
    expect(await _dragFrom(tester, 'itemName1', const Offset(0, 150)),
        lessThan(-100));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

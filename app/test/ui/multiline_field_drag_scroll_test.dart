// iPhone: a vertical drag that starts on a multi-line field whose text
// fits scrolls the page the field is on, as a drag anywhere else on the
// page does: Settings › Dietary Profile, Describe a meal, Fix a meal and
// the Import dialog's paste field (the h3-mlscroll lane, 2026-12-13; the
// same cause as Edit meal's fields, meal_editor_drag_scroll_test).
//
// The app's iOS physics are always scrollable (ui/app.dart
// appScrollBehavior), and a multi-line field has a Scrollable of its own
// that took those physics, so it accepted every vertical drag that
// started on it, even with all its text in view, and the page under the
// finger did not move. Each page here runs past the screen the way it
// does on a phone: the keyboard up on an iPhone SE (Dietary Profile, Fix
// a meal), a four-paragraph refusal under Describe's field, the Import
// dialog with the keyboard up on a 390 × 844 phone. A field whose text
// runs past its lines still scrolls inside itself. Android's scrolling,
// which clamps, never let a field that fits take the drag: as before.
//
// A field whose text ran past its lines and then fit again (cut back, or
// cleared: Fix a meal and Edit meal's note clear theirs after a send)
// takes no drag either (the lane's review, 2026-12-13): it used to keep
// every drag until its text overflowed again.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/app.dart' show appScrollBehavior;
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/fix_meal_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/data_section.dart';
import 'package:calorie_tracker/ui/screens/settings/profile_page.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

final _iPhone = TargetPlatformVariant.only(TargetPlatform.iOS);
final _android = TargetPlatformVariant.only(TargetPlatform.android);

Finder _key(String k) => find.byKey(Key(k));

const _se = Size(375, 667);
const _phone = Size(390, 844);

/// Twelve short lines: more than any of these fields shows.
final _longText =
    [for (var i = 1; i <= 12; i++) 'Line $i of a long text'].join('\n');

/// A refusal as long as the quota pause's four paragraphs.
final _refusal = [
  for (var i = 1; i <= 4; i++)
    'Paragraph $i of a long refusal: the estimate could not be made, and '
        'this sentence says why at some length, as the real one does.'
].join('\n\n');

/// [home] on a phone of [size] at 3x with [keyboard] pt of keyboard up,
/// with the app's own scrolling for the platform under test.
Future<void> _pump(WidgetTester tester, Widget home,
    {required Size size, required double keyboard}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard * 3);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    scrollBehavior: appScrollBehavior(defaultTargetPlatform),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: home,
  ));
  await tester.pumpAndSettle();
}

/// The Scrollable of the page (or dialog) the field [key] is on: the
/// nearest one above it.
Finder _pageOf(String key) =>
    find.ancestor(of: _key(key), matching: find.byType(Scrollable)).first;

ScrollPosition _page(WidgetTester tester, String key) =>
    tester.state<ScrollableState>(_pageOf(key)).position;

/// The scroll position inside the field [key].
ScrollPosition _inside(WidgetTester tester, String key) => tester
    .state<ScrollableState>(
        find.descendant(of: _key(key), matching: find.byType(Scrollable)))
    .position;

/// The centre of the text in the field [key]: where its own Scrollable is.
Offset _textCentre(WidgetTester tester, String key) => tester.getCenter(
    find.descendant(of: _key(key), matching: find.byType(EditableText)));

/// A page with a multi-line field on it, opened so that it runs past the
/// screen. The field is at the top of the page, or at its end ([atEnd]:
/// the Import dialog's, under the dialog's buttons).
typedef _Case = ({
  String name,
  String field,
  bool atEnd,
  Future<void> Function(WidgetTester tester) open,
});

final List<_Case> _cases = [
  (
    name: 'Settings › Dietary Profile on an SE, keyboard up',
    field: 'dietaryProfileField',
    atEnd: false,
    open: (tester) => _pump(
        tester,
        ProfileSettingsPage(
            settings: FakeSettings(
                dietaryProfile: 'Vegetarian, no peanuts.\nLow salt.')),
        size: _se,
        keyboard: 260),
  ),
  (
    name: 'Describe a meal with a long refusal, keyboard up',
    field: 'addTextField',
    atEnd: false,
    open: (tester) async {
      final executor = FakeExecutor()
        ..nextDescribe = DescribeOutcome(error: _refusal);
      await _pump(
          tester,
          AddTextScreen(
              executor: executor, dao: FakeDao(), settings: FakeSettings()),
          size: _phone,
          keyboard: 336);
      await tester.enterText(_key('addTextField'), 'a rock');
      await tester.tap(_key('addTextSend'));
      await tester.pumpAndSettle();
      // Scrolled into view under the field: the page runs past the
      // screen.
      expect(_key('addTextError'), findsOneWidget);
    },
  ),
  (
    name: 'Fix a meal on an SE, keyboard up',
    field: 'fixMealField',
    atEnd: false,
    open: (tester) => _pump(
        tester,
        FixMealScreen(executor: FakeExecutor(), settings: FakeSettings()),
        size: _se,
        keyboard: 260),
  ),
  (
    name: 'the Import dialog, keyboard up',
    field: 'importField',
    atEnd: true,
    open: (tester) async {
      await _pump(
          tester,
          Scaffold(
            body: ListView(children: [
              DataSection(dao: FakeDao(), onOpenPrivacyPolicy: () {}),
            ]),
          ),
          size: _phone,
          keyboard: 336);
      await tester.tap(_key('importButton'));
      await tester.pumpAndSettle();
    },
  ),
];

/// The page of [c] scrolled to where the field is: its top or its end.
Future<void> _toField(WidgetTester tester, _Case c) async {
  final page = _page(tester, c.field);
  page.jumpTo(c.atEnd ? page.maxScrollExtent : 0);
  await tester.pumpAndSettle();
  final text = _textCentre(tester, c.field);
  expect(tester.getRect(_pageOf(c.field)).contains(text), isTrue,
      reason: 'the text is on the page, in view');
}

/// A drag of [distance] from the centre of the text in the field of [c],
/// toward the rest of the page (up from a field at the top, down from one
/// at the end): how far the page moved.
Future<double> _dragFrom(WidgetTester tester, _Case c, double distance) async {
  final page = _page(tester, c.field);
  expect(page.maxScrollExtent, greaterThan(40),
      reason: 'the page runs past the screen');
  await _toField(tester, c);
  final before = page.pixels;
  await tester.dragFrom(_textCentre(tester, c.field),
      Offset(0, c.atEnd ? distance : -distance));
  await tester.pumpAndSettle();
  return (_page(tester, c.field).pixels - before).abs();
}

/// Text in the field of [c] longer than its lines, scrolled inside to its
/// last line, then [fit] (text that fits again). The field's own offset is
/// still past its new end when Flutter decides whether the field takes
/// drags (ScrollPosition.applyNewDimensions); it bounces back to the
/// first line only after that.
Future<void> _overflowThenFit(
    WidgetTester tester, _Case c, Future<void> Function() fit) async {
  await tester.enterText(_key(c.field), _longText);
  await tester.pumpAndSettle();
  final inside = _inside(tester, c.field);
  inside.jumpTo(inside.maxScrollExtent);
  await tester.pumpAndSettle();
  expect(inside.pixels, greaterThan(60), reason: 'scrolled inside');
  await fit();
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  expect(inside.maxScrollExtent, 0, reason: 'its text fits again');
  expect(inside.pixels, moreOrLessEquals(0, epsilon: 0.5),
      reason: 'back at its first line');
}

/// Two foods, so Edit meal's form runs past a 390 × 844 screen (as in
/// meal_editor_drag_scroll_test).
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

/// Edit meal's note, at the end of the meal's form.
final _Case _editMealNote = (
  name: 'Edit meal\'s note',
  field: 'mealNoteField',
  atEnd: true,
  open: (tester) async {
    final dao = FakeDao()..seed(_bowl);
    await _pump(
        tester,
        MealEditorScreen(
          dao: dao,
          meal: dao.meals.first,
          now: () => DateTime(2026, 12, 4, 19, 5),
          settings: FakeSettings(apiKey: 'sk-test-note'),
          noteCorrector: FakeExecutor(),
        ),
        size: _phone,
        keyboard: 0);
    // The form builds its end once it is scrolled there.
    final form =
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    form.jumpTo(form.maxScrollExtent);
    await tester.pumpAndSettle();
  },
);

void main() {
  for (final c in _cases) {
    testWidgets('${c.name}: a drag from the field scrolls the page',
        (tester) async {
      await c.open(tester);
      expect(_inside(tester, c.field).maxScrollExtent, 0,
          reason: 'its text fits');
      expect(await _dragFrom(tester, c, 200), greaterThan(40));
    }, variant: _iPhone);

    testWidgets('${c.name}: text longer than the field\'s lines still '
        'scrolls inside it, and the page stays', (tester) async {
      await c.open(tester);
      await tester.enterText(_key(c.field), _longText);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _toField(tester, c);
      final page = _page(tester, c.field).pixels;
      final inside = _inside(tester, c.field);
      expect(inside.maxScrollExtent, greaterThan(60), reason: 'it overflows');
      // The drag goes toward the rest of the page, as above: the field's
      // text from its first line up, or from its last line down.
      inside.jumpTo(c.atEnd ? inside.maxScrollExtent : 0);
      await tester.pumpAndSettle();
      final at = inside.pixels;
      await tester.dragFrom(
          _textCentre(tester, c.field), Offset(0, c.atEnd ? 60 : -60));
      await tester.pumpAndSettle();
      expect((inside.pixels - at).abs(), greaterThan(20),
          reason: 'the field scrolled');
      expect(_page(tester, c.field).pixels, page, reason: 'the page did not');
    }, variant: _iPhone);

    testWidgets('${c.name}: text that ran past the field\'s lines and was '
        'cut back to fit: a drag from the field scrolls the page again',
        (tester) async {
      await c.open(tester);
      await _overflowThenFit(tester, c,
          () => tester.enterText(_key(c.field), 'Line 1 of a long text'));
      expect(await _dragFrom(tester, c, 200), greaterThan(40));
    }, variant: _iPhone);

    // Android's own scrolling never let a field that fits take the drag:
    // as before.
    testWidgets('Android, ${c.name}: a drag from the field scrolls the page',
        (tester) async {
      await c.open(tester);
      expect(await _dragFrom(tester, c, 200), greaterThan(40));
    }, variant: _android);
  }

  // Fix a meal clears its field once a request changed something, and the
  // "Applied this session" list it adds makes the page longer still.
  testWidgets('Fix a meal on an SE, keyboard up: a request longer than the '
      'field, applied and cleared: a drag from the field scrolls the page',
      (tester) async {
    final c = _cases.firstWhere((c) => c.field == 'fixMealField');
    final executor = FakeExecutor()
      ..nextReplies = const [NlReply('Lunch is now 600 kcal.', applied: true)];
    await _pump(
        tester, FixMealScreen(executor: executor, settings: FakeSettings()),
        size: _se, keyboard: 260);
    final request = [
      'The rice was a small bowl,',
      'about half of what it says,',
      'and the chicken had no sauce,',
      'so take the sauce out.',
    ].join('\n');
    await tester.enterText(_key(c.field), request);
    await tester.pumpAndSettle();
    expect(_inside(tester, c.field).pixels, greaterThan(10),
        reason: 'the field scrolled to show its fourth line');
    await tester.ensureVisible(_key('fixMealSend'));
    await tester.pumpAndSettle();
    await tester.tap(_key('fixMealSend'));
    await tester.pumpAndSettle();
    expect(executor.handledTexts, [request]);
    expect(tester.widget<TextField>(_key(c.field)).controller!.text, isEmpty,
        reason: 'applied, so cleared');
    expect(_inside(tester, c.field).maxScrollExtent, 0);
    expect(await _dragFrom(tester, c, 200), greaterThan(40));
  }, variant: _iPhone);

  // Edit meal clears its note when the AI's change is applied
  // (_note.clear() in the editor): the same call here.
  testWidgets('Edit meal: a note that ran past its lines and was cleared, as '
      'a send clears it: a drag from the note scrolls the form',
      (tester) async {
    final c = _editMealNote;
    await c.open(tester);
    await _overflowThenFit(tester, c, () async {
      tester.widget<TextField>(_key(c.field)).controller!.clear();
    });
    expect(await _dragFrom(tester, c, 200), greaterThan(40));
  }, variant: _iPhone);
}

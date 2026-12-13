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
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/app.dart' show appScrollBehavior;
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/fix_meal_screen.dart';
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

    // Android's own scrolling never let a field that fits take the drag:
    // as before.
    testWidgets('Android, ${c.name}: a drag from the field scrolls the page',
        (tester) async {
      await c.open(tester);
      expect(await _dragFrom(tester, c, 200), greaterThan(40));
    }, variant: _android);
  }
}

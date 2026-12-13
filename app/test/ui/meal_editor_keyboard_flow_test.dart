// The meal editor's keyboard (review N0, 2026-12-12, checked again on the
// editor as #127/#128 left it).
//
// On an iPhone the number fields bring up the decimal pad, which has no
// Return key; a tap outside a field does not put the keyboard away, and
// neither does scrolling the form. Once Calories has the focus, the
// keyboard stays up until the meal is saved or the screen is left. A blank
// new meal also opens with nothing focused, a tap before any typing.
//
// The change is in meal_editor_screen.dart and widgets/grouped.dart (the
// h1212 tests-lane report hands it off). Until it lands:
// - the first group runs: what the editor does today that the change must
//   keep;
// - the second group is skipped ([_awaitsKeyboardFix]): what the change
//   adds. Set it to false with the change, and update
//   meal_editor_large_text_test's description pin from
//   TextInputAction.done to .next (Return still never adds a line).
import 'package:calorie_tracker/ui/app.dart' show appScrollBehavior;
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'meal_editor_screen_test.dart' show meal, useTallSurface;

/// The tests of what the keyboard change adds wait for it.
const bool _awaitsKeyboardFix = true;

/// iPhone only: the app's own scrolling (bounce, always scrollable) and
/// the iOS keyboard rules.
final _iPhone = TargetPlatformVariant.only(TargetPlatform.iOS);

Widget _app(Widget home) => MaterialApp(
    scrollBehavior: appScrollBehavior(TargetPlatform.iOS), home: home);

DateTime _clock() => DateTime(2026, 7, 24, 19, 5);

FocusNode _focusOf(WidgetTester tester, String key) => tester
    .widget<EditableText>(find.descendant(
        of: find.byKey(Key(key)), matching: find.byType(EditableText)))
    .focusNode;

String _textOf(WidgetTester tester, String key) => tester
    .widget<EditableText>(find.descendant(
        of: find.byKey(Key(key)), matching: find.byType(EditableText)))
    .controller
    .text;

/// A vertical drag on the form itself, in the list's side margin where no
/// field is.
Future<void> _dragForm(WidgetTester tester, Offset by) async {
  final list = find.byType(ListView).first;
  await tester.dragFrom(tester.getTopLeft(list) + const Offset(4, 300), by);
  await tester.pumpAndSettle();
}

void main() {
  group('today, kept by the change', () {
    testWidgets('an open meal opens with nothing focused', (tester) async {
      useTallSurface(tester);
      final dao = FakeDao()..seed(meal());
      await tester.pumpWidget(_app(
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock)));
      await tester.pumpAndSettle();
      expect(_focusOf(tester, 'editorDescription').hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    }, variant: _iPhone);

    testWidgets('a described meal to check opens with nothing focused',
        (tester) async {
      useTallSurface(tester);
      await tester.pumpWidget(_app(MealEditorScreen(
          dao: FakeDao(),
          initialAnalysis: const {
            'is_food': true,
            'meal_description': 'Bowl of congee',
            'total_calories': 320,
          },
          now: _clock)));
      await tester.pumpAndSettle();
      expect(_focusOf(tester, 'editorDescription').hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    }, variant: _iPhone);

    testWidgets('a sideways drag inside a long description keeps the '
        'keyboard and the text', (tester) async {
      useTallSurface(tester);
      final dao = FakeDao();
      await tester.pumpWidget(_app(
          MealEditorScreen(dao: dao, initialDate: '2026-07-20', now: _clock)));
      await tester.pumpAndSettle();
      final desc = find.byKey(const Key('editorDescription'));
      await tester.showKeyboard(desc);
      const long = 'Pan-fried pork dumplings with black vinegar, chili oil '
          'and a side of smashed cucumber salad';
      await tester.enterText(desc, long);
      await tester.pump();
      await tester.drag(desc, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(_focusOf(tester, 'editorDescription').hasFocus, isTrue);
      expect(_textOf(tester, 'editorDescription'), long);
    }, variant: _iPhone);

    testWidgets('what was typed stays through a drag of the form',
        (tester) async {
      useTallSurface(tester);
      await tester.pumpWidget(_app(MealEditorScreen(
          dao: FakeDao(), initialDate: '2026-07-20', now: _clock)));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('editorDescription')), 'Bowl of congee');
      final cal = find.byKey(const Key('editorCalories'));
      await tester.showKeyboard(cal);
      await tester.enterText(cal, '320');
      await tester.pump();
      await _dragForm(tester, const Offset(0, -200));
      expect(_textOf(tester, 'editorDescription'), 'Bowl of congee');
      expect(_textOf(tester, 'editorCalories'), '320');
    }, variant: _iPhone);
  });

  group('what the change adds', () {
    testWidgets('a blank new meal opens on the description, keyboard up',
        (tester) async {
      useTallSurface(tester);
      await tester.pumpWidget(_app(MealEditorScreen(
          dao: FakeDao(), initialDate: '2026-07-20', now: _clock)));
      await tester.pumpAndSettle();
      expect(_focusOf(tester, 'editorDescription').hasPrimaryFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    }, variant: _iPhone);

    testWidgets('Next on the description goes on to Calories, keyboard up',
        (tester) async {
      useTallSurface(tester);
      final dao = FakeDao()..seed(meal());
      await tester.pumpWidget(_app(
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock)));
      await tester.pumpAndSettle();
      await tester.showKeyboard(find.byKey(const Key('editorDescription')));
      expect(tester.testTextInput.setClientArgs!['inputAction'],
          'TextInputAction.next');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(_focusOf(tester, 'editorCalories').hasPrimaryFocus, isTrue,
          reason: 'not the date pill next in reading order');
      expect(tester.testTextInput.isVisible, isTrue);
      expect(_textOf(tester, 'editorDescription'), 'Chicken salad');
    }, variant: _iPhone);

    testWidgets('a drag of the form puts the decimal pad away, even when '
        'the whole form fits', (tester) async {
      useTallSurface(tester);
      await tester.pumpWidget(_app(MealEditorScreen(
          dao: FakeDao(), initialDate: '2026-07-20', now: _clock)));
      await tester.pumpAndSettle();
      final cal = find.byKey(const Key('editorCalories'));
      await tester.showKeyboard(cal);
      await tester.enterText(cal, '320');
      await tester.pump();
      await _dragForm(tester, const Offset(0, -200));
      expect(tester.testTextInput.isVisible, isFalse);
      expect(_focusOf(tester, 'editorCalories').hasFocus, isFalse);
      expect(_textOf(tester, 'editorCalories'), '320');
    }, variant: _iPhone);

    testWidgets('a drag of the Body log sheet puts the keyboard away and '
        'the sheet stays open', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(BodyScreen(
          dao: FakeDao(), clock: () => DateTime(2026, 8, 2, 10))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('logBodyButton')));
      await tester.pumpAndSettle();
      final weight = find.byKey(const Key('bodyWeightField'));
      await tester.showKeyboard(weight);
      await tester.enterText(weight, '81.2');
      await tester.pump();
      final title = find.text('Log body · Aug 2');
      await tester.dragFrom(tester.getCenter(title), const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(title, findsOneWidget);
      expect(_textOf(tester, 'bodyWeightField'), '81.2');
    }, variant: _iPhone);
  }, skip: _awaitsKeyboardFix);
}

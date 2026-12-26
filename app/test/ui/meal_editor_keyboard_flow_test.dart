// The meal editor's keyboard (review N0, 2026-12-12, checked again on the
// editor as #127/#128 left it).
//
// On an iPhone the number fields bring up the decimal pad, which has no
// Return key; a tap outside a field does not put the keyboard away, and
// neither did scrolling the form. Once Calories had the focus, the
// keyboard stayed up until the meal was saved or the screen was left. A
// blank new meal also opened with nothing focused, a tap before any
// typing.
//
// The change (meal_editor_screen.dart, widgets/grouped.dart):
// - the first group: what the editor did before that the change keeps;
// - the second group: what the change adds. A blank new meal opens on the
//   description; Next there goes on to Calories, the keyboard staying up;
//   a drag of the form or of a grouped sheet puts the keyboard away;
// - the third group: a refused Save. The error card goes in above the
//   form and the totals are made again under it. Calories now holds the
//   form's focus node (Next goes there) and still gives the focus up as it
//   did with a node of its own, as Protein does: back to the field focused
//   before it, or to none. Never a field drawn focused with no keyboard
//   and no caret (review of the change, 2026-12-12).
// With it, meal_editor_large_text_test pins the description's Return as
// Next (Return still never adds a line), and large_text_overflow_test's
// 'new meal number labels rest uncut' takes the focus away before it
// measures the description: with autofocus its label floats on open, and
// a floating label is laid out a third wider, so a resting label cut at
// AX5 would pass unseen (write-up condition 6). The last group here
// measures the resting label that way too.
import 'package:calorie_tracker/ui/app.dart' show appScrollBehavior;
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart'
    show haveIphoneFonts, loadIphoneFonts, pumpApp;
import '../support/body_sheet.dart';
import 'fakes.dart';
import 'meal_editor_screen_test.dart' show meal, useTallSurface;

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

/// An open meal ('Chicken salad', 450 kcal), nothing focused.
Future<void> _openMeal(WidgetTester tester) async {
  useTallSurface(tester);
  final dao = FakeDao()..seed(meal());
  await tester.pumpWidget(
      _app(MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock)));
  await tester.pumpAndSettle();
}

/// 99999 typed into the total [key], over its cap, and Save, which refuses
/// it: the error card goes in first in the form.
Future<void> _refusedSave(WidgetTester tester, String key) async {
  final field = find.byKey(Key(key));
  await tester.showKeyboard(field);
  await tester.enterText(field, '99999');
  await tester.pump();
  await tester.tap(find.byKey(const Key('saveMealButton')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('editorErrors')), findsOneWidget);
  expect(_textOf(tester, key), '99999');
}

void main() {
  group('as before, kept by the change', () {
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
      final title = bodySheet('Log weight', 'Today');
      await tester.dragFrom(tester.getCenter(title), const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(title, findsOneWidget);
      expect(_textOf(tester, 'bodyWeightField'), '81.2');
    }, variant: _iPhone);
  });

  // Protein's node is its own, as Calories' was before the change: these
  // pin what Calories must still do with the form's node.
  group('a refused Save: the totals are made again under the error card',
      () {
    for (final total in const ['editorCalories', 'editorProtein']) {
      testWidgets('$total, the only field used: no field keeps the focus, '
          'the keyboard goes', (tester) async {
        await _openMeal(tester);
        await _refusedSave(tester, total);
        expect(_focusOf(tester, total).hasFocus, isFalse,
            reason: 'drawn focused, with no keyboard and no caret');
        expect(_focusOf(tester, 'editorDescription').hasFocus, isFalse);
        expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
        expect(tester.testTextInput.isVisible, isFalse);
      }, variant: _iPhone);

      testWidgets('$total after the description: the description takes the '
          'focus back, and the keyboard types there', (tester) async {
        await _openMeal(tester);
        await tester.showKeyboard(find.byKey(const Key('editorDescription')));
        await _refusedSave(tester, total);
        expect(_focusOf(tester, total).hasFocus, isFalse);
        expect(_focusOf(tester, 'editorDescription').hasPrimaryFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        tester.testTextInput.enterText('Chicken soup');
        await tester.pump();
        expect(_textOf(tester, 'editorDescription'), 'Chicken soup');
        expect(_textOf(tester, total), '99999');
      }, variant: _iPhone);
    }

    testWidgets('a new meal, Next on to Calories: the description takes the '
        'focus back, and the keyboard types there', (tester) async {
      useTallSurface(tester);
      await tester.pumpWidget(_app(MealEditorScreen(
          dao: FakeDao(), initialDate: '2026-07-20', now: _clock)));
      await tester.pumpAndSettle();
      tester.testTextInput.enterText('Soup');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(_focusOf(tester, 'editorCalories').hasPrimaryFocus, isTrue);
      await _refusedSave(tester, 'editorCalories');
      expect(_focusOf(tester, 'editorCalories').hasFocus, isFalse);
      expect(_focusOf(tester, 'editorDescription').hasPrimaryFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('Pea soup');
      await tester.pump();
      expect(_textOf(tester, 'editorDescription'), 'Pea soup');
      expect(_textOf(tester, 'editorCalories'), '99999');
    }, variant: _iPhone);
  });

  // At the largest text size a new meal's empty description rests its
  // label at full size, and the label must show whole. A blank new meal
  // opens on the description, its label floated, so the focus is taken
  // away first: what is measured is the resting label (write-up condition
  // 6).
  group('the largest text size, 390 pt (SF + Hiragino)', () {
    setUpAll(loadIphoneFonts);
    for (final lang in const ['en', 'zh']) {
      testWidgets('$lang: a blank new meal\'s description label, resting, '
          'shows whole', (tester) async {
        await pumpApp(
            tester,
            MealEditorScreen(
                dao: FakeDao(), initialDate: '2026-07-20', now: _clock),
            locale: Locale(lang),
            scale: 3.1);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        final field = find.byKey(const Key('editorDescription'));
        await tester.scrollUntilVisible(field, 200,
            scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        expect(_focusOf(tester, 'editorDescription').hasFocus, isFalse);
        final decorator = tester.widget<InputDecorator>(
            find.descendant(of: field, matching: find.byType(InputDecorator)));
        expect((decorator.isFocused, decorator.isEmpty), (false, true),
            reason: 'unfocused and empty: the label rests');
        final paragraphs = tester.renderObjectList<RenderParagraph>(
            find.descendant(of: field, matching: find.byType(RichText)));
        expect(paragraphs.map((p) => p.text.toPlainText()),
            contains(decorator.decoration.labelText));
        for (final p in paragraphs) {
          expect(p.didExceedMaxLines, isFalse,
              reason: '"${p.text.toPlainText()}" is cut to an ellipsis');
        }
      }, variant: _iPhone, skip: !haveIphoneFonts);
    }
  });
}

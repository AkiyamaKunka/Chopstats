// Edit meal, a food given another name: "Roast duck" typed over a grilled
// chicken breast left the chicken's 225 kcal under it, and nothing said so.
// The row now says whose numbers it still shows, and Estimate again asks the
// AI for the new food's, by the path of a note typed in Edit meal: the same
// question first, the same locked form, the same card of changes with Undo,
// and nothing written before Save.
//
// Which names are another food's, what the note says and what its answer may
// change are pinned without widgets in item_rename_test.dart.
import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

const _chicken = 'Grilled chicken breast (~140 g)';
const _rice = 'Steamed rice (~180 g)';
const _duck = 'Roast duck (~140 g)';

Map<String, dynamic> _analysis(List<Map<String, dynamic>> items) => {
      'is_food': true,
      'meal_description': 'Lunch',
      for (final (total, key) in [
        ('total_calories', 'estimated_calories'),
        ('total_protein_g', 'protein_g'),
        ('total_carbs_g', 'carbs_g'),
        ('total_fat_g', 'fat_g'),
      ])
        total: items.fold<num>(0, (sum, item) => sum + (item[key] as num)),
      'food_items': items,
    };

Meal _meal(List<Map<String, dynamic>> items) => Meal(
      id: 1,
      date: '2026-12-04',
      time: '10:04 AM',
      timestamp: '2026-12-04T10:04:00.000',
      source: MealSource.appPhoto,
      imageHash: 'h1',
      analysis: _analysis(items),
    );

List<Map<String, dynamic>> _lunch() =>
    [_item(_chicken, 225, 42, 0, 5), _item(_rice, 234, 4, 51, 1)];

/// What the AI answers for the duck, and for [others] of the meal's foods.
MealNoteOutcome _duckFor(int id,
        {Map<int, MealCorrectionItem> others = const {}}) =>
    MealNoteOutcome(
        reply: MealCorrected(MealCorrectionProposal(
      changed: {
        id: const MealCorrectionItem(
            name: _duck, calories: 470, protein: 26, carbs: 0, fat: 40),
        ...others,
      },
      reason: 'Roast duck has far more fat.',
    )));

/// How long a name rests, typed or left, before its row says anything, and
/// how long the button that comes with it then takes no tap.
const _rest = Duration(milliseconds: 700);
const _still = Duration(milliseconds: 500);

final _phones = TargetPlatformVariant(
    const {TargetPlatform.android, TargetPlatform.iOS});

Finder _key(String k) => find.byKey(Key(k));

String _text(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

/// Row [i]'s name and kcal.
(String, String) _row(WidgetTester tester, int i) =>
    (_text(tester, 'itemName$i'), _text(tester, 'itemCal$i'));

/// What row [i] says of the old food; null while it says nothing.
String? _line(WidgetTester tester, int i) {
  final line = _key('itemOldNumbers$i');
  return line.evaluate().isEmpty ? null : tester.widget<Text>(line).data;
}

bool _canEstimate(WidgetTester tester, int i) =>
    tester.widget<TextButton>(_key('itemEstimate$i')).enabled;

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(_key(key), text);
  await tester.pump();
}

/// The focus leaves the form's fields, and whatever the row then says is
/// there, its button ready for a tap.
Future<void> _leaveField(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
  await tester.pump(_rest);
  await tester.pump(_still);
}

/// Row [i] is given the name [name], and its field is left.
Future<void> _rename(WidgetTester tester, int i, String name) async {
  await _type(tester, 'itemName$i', name);
  await _leaveField(tester);
}

Future<void> _tap(WidgetTester tester, String key) async {
  // A row made again (an answer, Undo) has a new button.
  if (key.startsWith('itemEstimate')) await tester.pump(_still);
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

/// A store that is busy: a save takes it a second.
class _SlowDao extends FakeDao {
  @override
  Future<bool> updateMealFieldsIfUnchanged(int mealId,
      {required String expectedRaw,
      Map<String, dynamic>? analysis,
      String? date,
      String? time}) async {
    await Future<void>.delayed(const Duration(seconds: 1));
    return super.updateMealFieldsIfUnchanged(mealId,
        expectedRaw: expectedRaw, analysis: analysis, date: date, time: time);
  }
}

class _Rig {
  _Rig(this.dao, this.ai, this.settings);
  final FakeDao dao;
  final FakeExecutor ai;
  final FakeSettings settings;
}

/// The editor on a stored meal of [items], as Today opens it.
Future<_Rig> _open(
  WidgetTester tester, {
  List<Map<String, dynamic>>? items,
  FakeDao? dao,
  MealNoteOutcome? answer,
  bool corrector = true,
  Locale locale = const Locale('en'),
  // Tall: every row is built and on screen, clear of the Save button.
  Size size = const Size(390, 2400),
  double scale = 1.0,
  Brightness brightness = Brightness.light,
}) async {
  final rig = _Rig((dao ?? FakeDao())..seed(_meal(items ?? _lunch())),
      FakeExecutor(), FakeSettings(apiKey: 'k'));
  if (answer != null) rig.ai.nextNoteOutcome = answer;
  await pumpApp(
    tester,
    MealEditorScreen(
      dao: rig.dao,
      meal: rig.dao.meals.first,
      now: _clock,
      settings: rig.settings,
      noteCorrector: corrector ? rig.ai : null,
    ),
    size: size,
    locale: locale,
    scale: scale,
    brightness: brightness,
  );
  return rig;
}

void main() {
  setUpAll(loadIphoneFonts);

  group('whose numbers a renamed food shows', () {
    testWidgets('is said once the name is left, and until a number is typed',
        (tester) async {
      final rig = await _open(tester);
      await _type(tester, 'itemName0', _duck);
      expect(_line(tester, 0), isNull, reason: 'the name is being typed');
      await _leaveField(tester);
      expect(_line(tester, 0), 'Still the numbers for Grilled chicken breast.');
      expect(find.text('Estimate again'), findsOneWidget);
      expect(_line(tester, 1), isNull);
      // A name changes no number, and nothing goes out by itself.
      expect(_row(tester, 0), (_duck, '225'));
      expect(rig.ai.correctedNotes, isEmpty);

      await _type(tester, 'itemCal0', '4');
      expect(_line(tester, 0), isNull);
      expect(find.text('Estimate again'), findsNothing);
      await _type(tester, 'itemCal0', '225');
      expect(_line(tester, 0), isNotNull, reason: 'the chicken\'s again');
      // The same protein, now typed by hand: no other number moves.
      await openItemRow(tester, 0);
      await _type(tester, 'itemPro0', '42.0');
      expect((_text(tester, 'editorProtein'), _row(tester, 0).$2),
          ('46', '225'));
      expect(_line(tester, 0), isNull);
    });

    testWidgets('goes as the old name is put back, and waits again for the '
        'next one to be typed', (tester) async {
      await _open(tester);
      await _rename(tester, 0, _duck);
      // Back in the field the line stays where it is: the rows under it do
      // not jump under the finger.
      await tester.tap(_key('itemName0'));
      await tester.pump();
      expect(_line(tester, 0), isNotNull);
      await _type(tester, 'itemName0', 'Roast goose (~140 g)');
      expect(_line(tester, 0), isNotNull);
      await _type(tester, 'itemName0', _chicken);
      expect(_line(tester, 0), isNull);
      await _type(tester, 'itemName0', _duck);
      expect(_line(tester, 0), isNull);
      await _leaveField(tester);
      expect(_line(tester, 0), isNotNull);
    });

    testWidgets('is said with the cursor still in the name too, once the '
        'typing pauses', (tester) async {
      await _open(tester);
      // Letter by letter, each just before the pause would be one.
      const almost = Duration(milliseconds: 650);
      for (var n = 1; n <= _duck.length; n++) {
        await _type(tester, 'itemName0', _duck.substring(0, n));
        await tester.pump(almost);
        expect(_line(tester, 0), isNull, reason: _duck.substring(0, n));
      }
      await tester.pump(_rest - almost);
      expect(_line(tester, 0), 'Still the numbers for Grilled chicken breast.');
      final name = find.descendant(
          of: _key('itemName0'), matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(name).focusNode.hasFocus, isTrue);
      // It stays while another food is typed, and no pause brings it back
      // over the old one.
      await _type(tester, 'itemName0', 'Roast goose');
      expect(_line(tester, 0), isNotNull);
      await _type(tester, 'itemName0', _chicken);
      await tester.pump(_rest);
      expect(_line(tester, 0), isNull);
    });

    testWidgets('does not come up on a page that is closing: Save tapped as '
        'soon as the name is typed', (tester) async {
      final dao = _SlowDao()..seed(_meal(_lunch()));
      await pumpApp(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<bool>(
                builder: (_) => MealEditorScreen(
                      dao: dao,
                      meal: dao.meals.first,
                      now: _clock,
                      settings: FakeSettings(apiKey: 'k'),
                      noteCorrector: FakeExecutor(),
                    ))),
            child: const Text('Open'),
          ),
        ),
        size: const Size(390, 2400),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await _type(tester, 'itemName0', _duck);
      await tester.tap(_key('saveMealButton'));
      var frames = 0;
      while (find.byType(MealEditorScreen).evaluate().isNotEmpty) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(_line(tester, 0), isNull, reason: 'frame ${++frames}');
        expect(frames, lessThan(200));
      }
      expect(frames, greaterThan(70), reason: 'a second, and the page closing');
      final saved = dao.fieldUpdates.single.$2!;
      expect(((saved['food_items'] as List).first as Map)['name'], _duck);
    }, variant: _phones);

    testWidgets('comes up once a save has failed', (tester) async {
      await _open(tester, dao: _SlowDao()..throwOnUpdate = true);
      await _type(tester, 'itemName0', _duck);
      await tester.tap(_key('saveMealButton'));
      await tester.pump(const Duration(milliseconds: 900));
      expect(_line(tester, 0), isNull);
      await tester.pump(_rest);
      await tester.pump(_rest);
      expect(_line(tester, 0), isNotNull);
    });

    // The line and its button push down what is under them.
    for (final key in const ['itemName1', 'itemPortion0']) {
      testWidgets('leaves a double tap on $key, right after a name was typed, '
          'in that field: nothing is sent', (tester) async {
        for (final gap in const [80, 290]) {
          final rig = await _open(tester, answer: _duckFor(0));
          if (key == 'itemPortion0') await openItemRow(tester, 0);
          await _type(tester, 'itemName0', _duck);
          final field = tester.getRect(_key(key));
          final finger = Offset(field.left + 30, field.center.dy);
          await tester.tapAt(finger);
          await tester.pump(Duration(milliseconds: gap));
          await tester.tapAt(finger);
          await tester.pump();
          await tester.pump();
          expect(rig.ai.correctedNotes, isEmpty, reason: '$gap ms apart');
          final text = tester.widget<TextField>(_key(key)).controller!;
          expect(text.selection.isCollapsed, isFalse,
              reason: 'a word of it is selected, $gap ms apart');
          await tester.pump(_rest);
          expect(_line(tester, 0), isNotNull);
          await tester.pumpWidget(const SizedBox());
        }
      }, variant: _phones);
    }

    // With the keyboard up there is little room, and Save floats over it.
    for (final scale in const [1.0, 2.0]) {
      testWidgets('leaves the field typed in next where it is, clear of Save, '
          'at ${scale}x', (tester) async {
        await _open(tester, size: const Size(390, 844), scale: scale);
        await tester.scrollUntilVisible(_key('itemName0'), 100,
            scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        tester.view.viewInsets = const FakeViewPadding(bottom: 336);
        await _type(tester, 'itemName0', _duck);
        await tester.showKeyboard(_key('itemCal1'));
        // The framework brings it above Save.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final field = tester.getRect(_key('itemCal1'));
        expect(_line(tester, 0), isNull);
        await tester.pump(_rest);
        await tester.pump();
        expect(_line(tester, 0), isNotNull);
        expect(tester.getRect(_key('itemCal1')), field);
        expect(field.bottom,
            lessThanOrEqualTo(tester.getRect(_key('saveMealButton')).top));
      }, variant: _phones);
    }

    testWidgets('names the old food with its bracket where only that tells '
        'the two apart', (tester) async {
      await _open(tester,
          items: [_item('Bubble tea (500 ml, full sugar)', 330, 3, 72, 4)]);
      await _rename(tester, 0, 'Bubble tea (500 ml, no sugar)');
      expect(_line(tester, 0),
          'Still the numbers for Bubble tea (500 ml, full sugar).');
    });

    testWidgets('is not said of the same food in another portion, nor of a '
        'food whose numbers a typed total rewrote', (tester) async {
      await _open(tester);
      await _rename(tester, 0, 'Grilled chicken breast (~200 g)');
      expect(_line(tester, 0), isNull);
      await _rename(tester, 0, _duck);
      expect(_line(tester, 0), isNotNull);
      await _type(tester, 'editorCalories', '918');
      await _leaveField(tester);
      expect(_row(tester, 0).$2, '450');
      expect(_line(tester, 0), isNull);
    });

    testWidgets('is said without the button where no note can be sent: with '
        'no AI at hand, and of a meal not saved yet', (tester) async {
      await _open(tester, corrector: false);
      await _rename(tester, 0, _duck);
      expect(_line(tester, 0), 'Still the numbers for Grilled chicken breast.');
      expect(_key('itemEstimate0'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await pumpApp(
        tester,
        MealEditorScreen(
          dao: FakeDao(),
          now: _clock,
          initialAnalysis: _analysis(_lunch()),
          newMealSource: MealSource.manualText,
          settings: FakeSettings(apiKey: 'k'),
          noteCorrector: FakeExecutor(),
        ),
        size: const Size(390, 2400),
      );
      await _rename(tester, 0, _duck);
      expect(_line(tester, 0), isNotNull);
      expect(_key('itemEstimate0'), findsNothing);
      // The numbers of a row the user added are the user's.
      await _tap(tester, 'addItemRow');
      await _type(tester, 'itemName2', 'Tea');
      await _type(tester, 'itemCal2', '20');
      await _rename(tester, 2, 'Coffee');
      expect(_line(tester, 2), isNull);
    });
  });

  group('Estimate again', () {
    testWidgets('sends one note about the old food, and its answer fills the '
        'row: nothing is written', (tester) async {
      final rig = await _open(tester, answer: _duckFor(0));
      await _rename(tester, 0, _duck);
      await _tap(tester, 'itemEstimate0');

      final (sent, note) = rig.ai.correctedNotes.single;
      expect(note, 'Grilled chicken breast was actually $_duck');
      expect([
        for (final i in sent.items) [i.name, ...i.numbers]
      ], [
        [_chicken, 225, 42, 0, 5],
        [_rice, 234, 4, 51, 1],
      ]);
      expect(sent.earlierNotes, isEmpty);

      await openItemRow(tester, 0);
      expect(_row(tester, 0), (_duck, '470'));
      expect([
        for (final k in ['itemPro0', 'itemCarb0', 'itemFat0']) _text(tester, k)
      ], ['26', '0', '40']);
      expect(_text(tester, 'editorCalories'), '704');
      expect(_line(tester, 0), isNull, reason: 'they are the duck\'s now');
      expect(find.text('Your note: $note'), findsOneWidget);
      expect(find.text('$_chicken → $_duck: 225 → 470 kcal'), findsOneWidget);
      expect(_text(tester, 'mealNoteField'), isEmpty);
      expect(rig.dao.fieldUpdates, isEmpty);
    });

    testWidgets('takes no tap in its first half second: the finger may have '
        'been on its way to what stood there', (tester) async {
      final rig = await _open(tester, answer: _duckFor(0));
      await _type(tester, 'itemName0', _duck);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pump(_rest);
      expect(_line(tester, 0), isNotNull);
      await tester.tap(_key('itemEstimate0'), warnIfMissed: false);
      await tester.pump(_still);
      expect(rig.ai.correctedNotes, isEmpty);
      await tester.tap(_key('itemEstimate0'));
      await tester.pumpAndSettle();
      expect(rig.ai.correctedNotes, hasLength(1));
    });

    testWidgets('Save keeps the new numbers, and the sentence as the meal\'s '
        'note', (tester) async {
      final rig = await _open(tester, answer: _duckFor(0));
      await _rename(tester, 0, _duck);
      await _tap(tester, 'itemEstimate0');
      await _tap(tester, 'saveMealButton');
      final saved = rig.dao.fieldUpdates.single.$2!;
      final item = (saved['food_items'] as List).first as Map;
      expect((item['name'], item['estimated_calories']), (_duck, 470));
      expect(readUserNotes(saved).single.text,
          'Grilled chicken breast was actually $_duck');
    });

    testWidgets('leaves every other food as it is, and the portion as typed',
        (tester) async {
      await _open(tester,
          answer: _duckFor(0, others: {
            1: const MealCorrectionItem(
                name: _rice, calories: 111, protein: 2, carbs: 24, fat: 0)
          }));
      await _type(tester, 'itemCal1', '300');
      // Another portion than the one the answer is for.
      await _rename(tester, 0, 'Roast duck (~280 g)');
      await _tap(tester, 'itemEstimate0');
      expect(_row(tester, 0), ('Roast duck (~280 g)', '940'));
      expect(_row(tester, 1), (_rice, '300'));
    });

    testWidgets('asks about the food in the portion its field scaled the '
        'numbers to', (tester) async {
      final rig = await _open(tester);
      await openItemRow(tester, 0);
      await _rename(tester, 0, 'Roast duck');
      // One amount over another: both scale the numbers the row came with.
      await _type(tester, 'itemPortion0', '2');
      await _type(tester, 'itemPortion0', '0.5');
      await _leaveField(tester);
      expect(_row(tester, 0), ('Roast duck (0.5 serving)', '113'));
      expect(_line(tester, 0), 'Still the numbers for Grilled chicken breast.');
      await _tap(tester, 'itemEstimate0');
      final (sent, note) = rig.ai.correctedNotes.single;
      expect((sent.items[0].name, sent.items[0].calories),
          ('Grilled chicken breast (~70 g)', 113));
      expect(note,
          'Grilled chicken breast was actually Roast duck (0.5 serving)');
    });

    testWidgets('Undo gives the typed name back over the old numbers; Save '
        'then asks about no note', (tester) async {
      final rig = await _open(tester, answer: _duckFor(0));
      await _rename(tester, 0, _duck);
      await _tap(tester, 'itemEstimate0');
      await _tap(tester, 'mealNoteUndo');
      expect(_row(tester, 0), (_duck, '225'));
      expect(_line(tester, 0), 'Still the numbers for Grilled chicken breast.');
      expect(_text(tester, 'mealNoteField'), isEmpty);
      await _tap(tester, 'saveMealButton');
      expect(_key('mealNoteUnsentDialog'), findsNothing);
      final saved = rig.dao.fieldUpdates.single.$2!;
      final item = (saved['food_items'] as List).first as Map;
      expect((item['name'], item['estimated_calories']), (_duck, 225));
      expect(readUserNotes(saved), isEmpty);
    });

    testWidgets('a half-typed note stays in its field, through the answer '
        'and Undo', (tester) async {
      final rig = await _open(tester, answer: _duckFor(0));
      await _type(tester, 'mealNoteField', 'only half the');
      await _rename(tester, 0, _duck);
      await _tap(tester, 'itemEstimate0');
      expect(rig.ai.correctedNotes.single.$2,
          'Grilled chicken breast was actually $_duck');
      expect(_row(tester, 0).$2, '470');
      expect(_text(tester, 'mealNoteField'), 'only half the');
      await _tap(tester, 'mealNoteUndo');
      expect(_text(tester, 'mealNoteField'), 'only half the');
    });

    testWidgets('a newer meal in the form\'s place: the sentence is in the '
        'empty note field, to be sent again', (tester) async {
      final rig = await _open(tester, answer: _duckFor(0));
      await _rename(tester, 0, _duck);
      await _tap(tester, 'itemEstimate0');
      rig.dao.meals[0] =
          _meal([_item(_chicken, 180, 34, 0, 4), _item(_rice, 234, 4, 51, 1)]);
      await _tap(tester, 'saveMealButton');
      await _tap(tester, 'editorSaveConflictOk');
      expect(rig.dao.fieldUpdates, isEmpty);
      expect(_row(tester, 0), (_chicken, '180'));
      expect(_text(tester, 'mealNoteField'),
          'Grilled chicken breast was actually $_duck');
    });

    testWidgets('two renamed foods are asked about one after the other, the '
        'first as already applied', (tester) async {
      final rig = await _open(tester, answer: _duckFor(0));
      await _rename(tester, 0, _duck);
      await _rename(tester, 1, 'Quinoa (~180 g)');
      await _tap(tester, 'itemEstimate0');
      expect(_line(tester, 0), isNull);
      expect(_line(tester, 1), 'Still the numbers for Steamed rice.');
      await _tap(tester, 'itemEstimate1');
      final (sent, note) = rig.ai.correctedNotes.last;
      expect(note, 'Steamed rice was actually Quinoa (~180 g)');
      expect([for (final i in sent.items) i.name], [_duck, _rice]);
      expect(sent.earlierNotes, ['Grilled chicken breast was actually $_duck']);
    });

    testWidgets('asks the note\'s question first: Not now sends nothing, and '
        'the button stays', (tester) async {
      final rig = await _open(tester, answer: _duckFor(0));
      rig.settings.aiConsentVersions = {'gemini': 2};
      await _rename(tester, 0, _duck);
      await _tap(tester, 'itemEstimate0');
      expect(_key('mealNoteConsentDialog'), findsOneWidget);
      expect(rig.ai.correctedNotes, isEmpty);
      await _tap(tester, 'mealNoteConsentNotNow');
      expect(rig.ai.correctedNotes, isEmpty);
      expect(_row(tester, 0), (_duck, '225'));
      expect(_canEstimate(tester, 0), isTrue);
      await _tap(tester, 'itemEstimate0');
      await _tap(tester, 'mealNoteConsentAllow');
      expect(rig.ai.correctedNotes, hasLength(1));
      expect(_row(tester, 0).$2, '470');
    });

    testWidgets('what stops a note is said where the note says it, in view',
        (tester) async {
      final rig = await _open(tester, size: const Size(390, 844));
      Future<void> expectSaid(String reply) async {
        await tester.scrollUntilVisible(_key('itemEstimate0'), -200,
            scrollable: find.byType(Scrollable).first);
        // Clear of Save, which lies over the end of the form.
        await Scrollable.ensureVisible(tester.element(_key('itemEstimate0')),
            alignment: 0.5);
        await tester.pump();
        await _tap(tester, 'itemEstimate0');
        expect(tester.widget<Text>(_key('mealNoteReply')).data, reply);
        expect(_key('mealNoteReply').hitTestable(), findsOneWidget);
      }

      await _rename(tester, 0, _duck);
      // No AI set up: said with no question and nothing sent.
      rig.ai.noteRefusalText = 'Set up an AI provider first.';
      await expectSaid('Set up an AI provider first.');
      expect(rig.ai.correctedNotes, isEmpty);
      rig.ai.noteRefusalText = null;
      // Offline.
      rig.ai.nextNoteOutcome = const MealNoteOutcome(error: 'No connection.');
      await expectSaid('No connection.');
      // An answer with nothing about this food.
      rig.ai.nextNoteOutcome = const MealNoteOutcome(
          reply: MealCorrected(MealCorrectionProposal(removed: {1})));
      await expectSaid('❌ The AI\'s answer could not be used, so nothing '
          'changed. Try saying it another way.');
      await tester.scrollUntilVisible(_key('itemEstimate0'), -200,
          scrollable: find.byType(Scrollable).first);
      expect(_row(tester, 0), (_duck, '225'));
      expect(_canEstimate(tester, 0), isTrue);
      expect(rig.dao.fieldUpdates, isEmpty);
    });

    testWidgets('while the AI answers, the row says so with Stop and the '
        'form is locked; a stopped answer changes nothing', (tester) async {
      final rig = await _open(tester, answer: _duckFor(0));
      final gate = Completer<void>();
      rig.ai.onCorrect = () => gate.future;
      await _rename(tester, 0, _duck);
      await _rename(tester, 1, 'Quinoa (~180 g)');
      await tester.tap(_key('itemEstimate0'));
      await tester.pump();
      // In the button's place, and nowhere else on the page.
      expect(_key('itemEstimate0'), findsNothing);
      final asking = tester.getRect(_key('mealNoteAsking'));
      expect(asking.top, greaterThan(tester.getRect(_key('itemName0')).bottom));
      expect(asking.bottom, lessThan(tester.getRect(_key('itemName1')).top));
      expect(_canEstimate(tester, 1), isFalse);
      expect(tester.widget<ButtonStyleButton>(_key('mealNoteSend')).enabled,
          isFalse);
      expect(tester.widget<TextField>(_key('itemCal0')).readOnly, isTrue);
      expect(
          tester
              .widget<FloatingActionButton>(_key('saveMealButton'))
              .onPressed,
          isNull);

      await tester.tap(_key('mealNoteStop'));
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(_row(tester, 0), (_duck, '225'));
      expect(_canEstimate(tester, 0), isTrue);
      expect(_key('mealNoteChanges'), findsNothing);
    });

    testWidgets('waits while a typed note is being answered', (tester) async {
      final rig = await _open(tester);
      final gate = Completer<void>();
      rig.ai.onCorrect = () => gate.future;
      await _rename(tester, 0, _duck);
      await _type(tester, 'mealNoteField', 'only half the rice');
      await tester.tap(_key('mealNoteSend'));
      await tester.pump();
      expect(_canEstimate(tester, 0), isFalse);
      // The note's own progress is under the note.
      expect(tester.getRect(_key('mealNoteAsking')).top,
          greaterThan(tester.getRect(_key('mealNoteField')).bottom));
      gate.complete();
      await tester.pumpAndSettle();
      expect(_canEstimate(tester, 0), isTrue);
    });
  });

  group('how it reads and looks', () {
    testWidgets('a screen reader hears the line as it comes, and the button '
        'with the food\'s name, after the row\'s own button', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      await _rename(tester, 0, _duck);
      expect(
          tester.getSemantics(_key('itemOldNumbers0')),
          isSemantics(
              label: 'Still the numbers for Grilled chicken breast.',
              isLiveRegion: true));
      expect(tester.getSemantics(_key('itemEstimate0')),
          isSemantics(label: 'Estimate again, Roast duck', isButton: true));
      await _type(tester, 'itemName0', 'Roast goose (~140 g)');
      expect(tester.getSemantics(_key('itemEstimate0')),
          isSemantics(label: 'Estimate again, Roast goose'));
      final order = [
        for (final k in ['itemToggle0', 'itemOldNumbers0', 'itemEstimate0'])
          tester.getTopLeft(_key(k)).dy
      ];
      expect(order, orderedEquals([...order]..sort()));
      semantics.dispose();
    });

    testWidgets('Chinese', (tester) async {
      final semantics = tester.ensureSemantics();
      final rig = await _open(tester,
          locale: const Locale('zh'),
          items: [_item('烤鸡胸肉（约140克）', 225, 42, 0, 5)]);
      await _rename(tester, 0, '烤鸭（约140克）');
      expect(_line(tester, 0), '数值仍是「烤鸡胸肉」的。');
      expect(find.text('重新估算'), findsOneWidget);
      expect(tester.getSemantics(_key('itemEstimate0')),
          isSemantics(label: '重新估算，烤鸭'));
      await _tap(tester, 'itemEstimate0');
      expect(rig.ai.correctedNotes.single.$2, '「烤鸡胸肉」其实是「烤鸭（约140克）」');
      semantics.dispose();
    });

    // The line starts where the text of the field above it starts, and at
    // every size both take the room they need inside the row.
    for (final (locale, name, typed) in [
      (const Locale('en'), 'Grilled boneless chicken breast (~140 g)', _duck),
      (const Locale('zh'), '香煎去皮鸡胸肉（约140克）', '烤鸭（约140克）'),
    ]) {
      for (final scale in [1.0, 53 / 17]) {
        testWidgets('${locale.languageCode} at ${scale.toStringAsFixed(1)}x: '
            'whole, in line with the name', (tester) async {
          await _open(tester,
              locale: locale,
              scale: scale,
              brightness: Brightness.dark,
              size: const Size(375, 5000),
              items: [_item(name, 225, 42, 0, 5)]);
          await _rename(tester, 0, typed);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final field = tester.getRect(_key('itemName0'));
          final words = tester.getRect(find.descendant(
              of: _key('itemName0'), matching: find.byType(EditableText)));
          final line = tester.getRect(_key('itemOldNumbers0'));
          final button = tester.getRect(_key('itemEstimate0'));
          final label = tester.getRect(find.descendant(
              of: _key('itemEstimate0'), matching: find.byType(RichText)));
          expect(line.top, greaterThanOrEqualTo(field.bottom));
          expect(button.top, greaterThanOrEqualTo(line.bottom));
          expect(line.left, moreOrLessEquals(words.left, epsilon: 1));
          expect(label.left, moreOrLessEquals(words.left, epsilon: 1));
          expect(button.height, greaterThanOrEqualTo(44));
          for (final r in [line, button]) {
            expect(r.right, lessThanOrEqualTo(375 - 16));
          }
          for (final k in ['itemOldNumbers0', 'itemEstimate0']) {
            final text = tester.renderObject<RenderParagraph>(find
                .descendant(of: _key(k), matching: find.byType(RichText))
                .first);
            expect(text.didExceedMaxLines, isFalse);
            expect(text.size.width, lessThanOrEqualTo(text.constraints.maxWidth));
          }
          final context = tester.element(_key('itemOldNumbers0'));
          expect(tester.widget<Text>(_key('itemOldNumbers0')).style!.color,
              context.colors.secondaryLabel);
        });
      }
    }
  });
}

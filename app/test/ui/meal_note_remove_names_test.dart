// Edit meal's notes kept on a meal (C33, a11y-2): the × beside each one
// was named only by its tooltip, 'Remove this note' / '删除这条说明', the
// same for every note, so VoiceOver read the same button again and again
// and Voice Control could not tell them apart. Each is named by its note's
// first words now, as an item row's Remove is named by its item
// (editorRemoveItemNamed): about 24 characters as written, cut where a
// word ends, or between two characters in Chinese, with no ellipsis.
import 'package:calorie_tracker/core/meal_correction.dart' show kUserNotesKey;
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'meal_editor_screen_test.dart' show meal, useTallSurface;

DateTime _clock() => DateTime(2026, 11, 24, 19, 5);

Finder _key(String k) => find.byKey(Key(k));

/// An open meal with [notes] kept on it, the note section offered.
Future<void> _open(WidgetTester tester, String lang, List<String> notes) async {
  useTallSurface(tester);
  final dao = FakeDao()
    ..seed(meal(analysis: {
      'is_food': true,
      'meal_description': 'Braised pork with rice',
      'total_calories': 660,
      kUserNotesKey: [
        for (final n in notes) {'text': n, 'at': '2026-11-20T12:00:00.000Z'},
      ],
    }));
  await tester.pumpWidget(MaterialApp(
    locale: Locale(lang),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MealEditorScreen(
      dao: dao,
      meal: dao.meals.first,
      now: _clock,
      settings: FakeSettings(apiKey: 'k'),
      noteCorrector: FakeExecutor(),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  group('noteNameStart', () {
    test('a short note is its own name, as written', () {
      expect(noteNameStart('the pork was lean'), 'the pork was lean');
      expect(noteNameStart('猪肉是瘦的'), '猪肉是瘦的');
      // 24 characters exactly.
      expect(noteNameStart('no sauce and a small one'),
          'no sauce and a small one');
    });

    test('a longer one is cut where a word ends', () {
      // 'the pork was lean and th' would split 'the'.
      expect(noteNameStart('the pork was lean and the rice was half'),
          'the pork was lean and');
      // A cut right before a space keeps the last word.
      expect(noteNameStart('only half of the rice is eaten today'),
          'only half of the rice is');
    });

    test('Chinese is cut between two characters', () {
      expect(noteNameStart('米饭只吃了一半，猪肉是瘦的，没有酱汁，另外加了一个煎蛋和一碗汤'),
          '米饭只吃了一半，猪肉是瘦的，没有酱汁，另外加了一');
      // Latin words in a Chinese note are not split.
      expect(noteNameStart('米饭只吃了一半，另外加了一个 Burger King 的薯条'),
          '米饭只吃了一半，另外加了一个 Burger');
    });

    test('one word longer than the cut is cut between two characters', () {
      expect(noteNameStart('Supercalifragilisticexpialidocious'),
          'Supercalifragilisticexpi');
    });

    test('never in the middle of a character a screen reader reads as one',
        () {
      // 23 letters, then a family emoji: one character, eight UTF-16
      // code units.
      final note = '${'a' * 23}👨‍👩‍👧 and more';
      expect(noteNameStart(note), '${'a' * 23}👨‍👩‍👧');
    });
  });

  for (final (lang, first, second, long) in const [
    (
      'en',
      'Remove note: the pork was lean',
      'Remove note: no sauce',
      'Remove note: the rice was about half',
    ),
    (
      'zh',
      '删除说明「猪肉是瘦的」',
      '删除说明「没有酱汁」',
      '删除说明「米饭只吃了一半，猪肉是瘦的，没有酱汁，另外加了一」',
    ),
  ]) {
    testWidgets('$lang: two notes, two names (C33)', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(
          tester,
          lang,
          lang == 'en'
              ? const ['the pork was lean', 'no sauce']
              : const ['猪肉是瘦的', '没有酱汁']);
      for (final (key, name) in [
        ('mealNoteRemove0', first),
        ('mealNoteRemove1', second),
      ]) {
        expect(tester.widget<IconButton>(_key(key)).tooltip, name);
        expect(tester.getSemantics(_key(key)),
            isSemantics(tooltip: name, isButton: true, hasTapAction: true));
      }
      expect(first, isNot(second));

      // The first gone, the other keeps its own name.
      await tester.tap(_key('mealNoteRemove0'));
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(_key('mealNoteRemove1')).tooltip,
          second);
      semantics.dispose();
    });

    testWidgets('$lang: a long note is named by its first words',
        (tester) async {
      await _open(tester, lang, [
        lang == 'en'
            ? 'the rice was about half a bowl, and no sauce'
            : '米饭只吃了一半，猪肉是瘦的，没有酱汁，另外加了一个煎蛋',
      ]);
      expect(tester.widget<IconButton>(_key('mealNoteRemove0')).tooltip, long);
    });
  }
}

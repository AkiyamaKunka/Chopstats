// Edit meal on a meal saved with no description. Save stores 'Meal' for
// one (meal_edit_logic.dart toAnalysis), the word every other screen reads
// as unnamed (未命名的一餐 / Unnamed meal: unnamed_meal_l10n_test). The
// editor's description field showed the English word, also in the Chinese
// UI, and a note went with it as the meal's name (bug hunt 2026-12-12,
// link-2).
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'fakes.dart';

DateTime _clock() => DateTime(2026, 12, 12, 19, 5);

Finder _key(String k) => find.byKey(Key(k));

String _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

Future<void> _pump(WidgetTester tester, Locale locale, Widget home) async {
  tester.view.physicalSize = const Size(1400, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  // A fresh tree each time.
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('zh'));

  for (final locale in const [Locale('zh'), Locale('en')]) {
    testWidgets('${locale.languageCode}: a meal typed by hand and saved with '
        'no description opens with none, a note goes with none, and Save '
        'stores it as it was', (tester) async {
      final dao = FakeDao();
      // Add > type by hand: calories only, Save.
      await _pump(tester, locale, MealEditorScreen(dao: dao, now: _clock));
      await tester.enterText(_key('editorCalories'), '300');
      await tester.pump();
      await tester.tap(_key('saveMealButton'));
      await tester.pumpAndSettle();
      final stored = dao.meals.single;
      expect(stored.analysis['meal_description'], 'Meal');

      final executor = FakeExecutor()
        ..nextNoteOutcome =
            const MealNoteOutcome(reply: MealNoChange('Nothing to change.'));
      await _pump(
          tester,
          locale,
          MealEditorScreen(
            dao: dao,
            meal: stored,
            now: _clock,
            settings: FakeSettings(apiKey: 'k'),
            noteCorrector: executor,
          ));
      expect(_field(tester, 'editorDescription'), '');
      expect(find.text('Meal'), findsNothing);

      await tester.enterText(_key('mealNoteField'), 'it was a big bowl');
      await tester.pump();
      await tester.tap(_key('mealNoteSend'));
      await tester.pumpAndSettle();
      expect(executor.correctedNotes.single.$1.description, '');

      await tester.tap(_key('saveMealButton'));
      await tester.pumpAndSettle();
      expect(dao.fieldUpdates.single.$2!['meal_description'], 'Meal');
    });
  }
}

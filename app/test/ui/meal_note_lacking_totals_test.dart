// Edit meal's "Correct with a note" over a meal whose totals hold a number
// none of its foods holds: typed by hand in 1.8.0 (each food's kcal typed,
// the meal's protein, carbs and fat typed into the totals), or a provider
// that gives each food's calories only. The answer makes the totals the
// rows' sums, so such a total is shared between the rows first, as Remove
// shares it, and the note goes with the shares (bug hunt 2026-12-12,
// link-1: "also had a coke" saved the meal's protein and fat as 0, and a
// slice of toast added to 500 kcal of soup and bread saved 80 kcal).
//
// The rules are pinned without widgets in meal_edit_logic_test.dart ("a
// note over foods that lack a total"). Here: the real editor, what is
// sent, what the form and the card show, and what Save stores.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/editor_rows.dart';
import 'fakes.dart';

DateTime _clock() => DateTime(2026, 12, 12, 19, 5);

Meal _meal(List<num> totals, List<Map<String, dynamic>> items,
        {String source = MealSource.appPhoto}) =>
    Meal(
      id: 1,
      date: '2026-12-12',
      time: '12:30 PM',
      timestamp: '2026-12-12T12:30:00.000',
      source: source,
      imageHash: source == MealSource.appPhoto ? 'h1' : '',
      analysis: {
        'is_food': true,
        'meal_description': 'Lunch',
        'total_calories': totals[0],
        'total_protein_g': totals[1],
        'total_carbs_g': totals[2],
        'total_fat_g': totals[3],
        'food_items': items,
      },
    );

/// A hand entry as the 1.8.0 editor stored it: each food's calories typed,
/// the meal's protein, carbs and fat typed into the totals, the foods'
/// blank macros written as 0.
Meal _handPlate() => _meal([
      600,
      40,
      70,
      20
    ], [
      {
        'name': 'Chicken',
        'estimated_calories': 350,
        'protein_g': 0,
        'carbs_g': 0,
        'fat_g': 0,
      },
      {
        'name': 'Rice',
        'estimated_calories': 250,
        'protein_g': 0,
        'carbs_g': 0,
        'fat_g': 0,
      },
    ], source: MealSource.appManual);

/// Two foods with their names only, under 500 / 20 / 30 / 10.
Meal _soupAndBread() => _meal([
      500,
      20,
      30,
      10
    ], [
      {'name': 'Soup'},
      {'name': 'Bread'},
    ]);

MealNoteOutcome _corrected(MealCorrectionProposal p) =>
    MealNoteOutcome(reply: MealCorrected(p));

/// "also had a coke": an answer that names only the food the note concerns.
final _coke = _corrected(const MealCorrectionProposal(
  added: [
    MealCorrectionItem(
        name: 'Coca-Cola (1 can)', calories: 140, protein: 0, carbs: 39, fat: 0),
  ],
  reason: 'Added a can of coke.',
));

class _Rig {
  _Rig(this.dao, this.executor);
  final FakeDao dao;
  final FakeExecutor executor;
}

Finder _key(String k) => find.byKey(Key(k));

String _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

/// The four totals as the form shows them.
List<String> _totals(WidgetTester tester) => [
      for (final k in [
        'editorCalories',
        'editorProtein',
        'editorCarbs',
        'editorFat',
      ])
        _field(tester, k),
    ];

/// Item row [i]'s four numbers (the row opened to read the three it hides).
Future<List<String>> _row(WidgetTester tester, int i) async {
  await openItemRow(tester, i);
  return [
    for (final k in ['itemCal', 'itemPro', 'itemCarb', 'itemFat'])
      _field(tester, '$k$i'),
  ];
}

List<Object?> _savedTotals(Map<String, dynamic> a) => [
      a['total_calories'],
      a['total_protein_g'],
      a['total_carbs_g'],
      a['total_fat_g'],
    ];

Future<_Rig> _open(WidgetTester tester, Meal meal) async {
  tester.view.physicalSize = const Size(1400, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  // A fresh tree: a route an earlier call pushed must not stay on top.
  await tester.pumpWidget(const SizedBox());
  final dao = FakeDao()..seed(meal);
  final executor = FakeExecutor();
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push<bool>(MaterialPageRoute(
              builder: (_) => MealEditorScreen(
                    dao: dao,
                    meal: dao.meals.first,
                    now: _clock,
                    settings: FakeSettings(apiKey: 'k'),
                    noteCorrector: executor,
                  ))),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return _Rig(dao, executor);
}

/// Types [note] and sends it; the AI answers [outcome].
Future<void> _sendNote(WidgetTester tester, _Rig rig, String note,
    MealNoteOutcome outcome) async {
  rig.executor.nextNoteOutcome = outcome;
  await tester.enterText(_key('mealNoteField'), note);
  await tester.pump();
  await tester.tap(_key('mealNoteSend'));
  await tester.pumpAndSettle();
}

/// Taps Save (and, when it asks about a note no answer put into the form,
/// Save anyway); what it stored.
Future<Map<String, dynamic>> _save(WidgetTester tester, _Rig rig) async {
  await tester.tap(_key('saveMealButton'));
  await tester.pumpAndSettle();
  if (_key('mealNoteUnsentSave').evaluate().isNotEmpty) {
    await tester.tap(_key('mealNoteUnsentSave'));
    await tester.pumpAndSettle();
  }
  return rig.dao.fieldUpdates.single.$2!;
}

/// What Save stores for [meal] opened with nothing typed.
Future<Map<String, dynamic>> _savedAsOpened(
    WidgetTester tester, Meal meal) async {
  final rig = await _open(tester, meal);
  return _save(tester, rig);
}

void main() {
  testWidgets('"also had a coke" over a 1.8.0 hand entry: sent with each '
      'food holding its share, the protein and fat kept on the form, the '
      'card and at Save', (tester) async {
    final rig = await _open(tester, _handPlate());
    await _sendNote(tester, rig, 'also had a coke', _coke);
    final sent = rig.executor.correctedNotes.single.$1;
    expect([for (final i in sent.items) [i.name, ...i.numbers]], [
      ['Chicken', 350, 23.3, 40.8, 11.7],
      ['Rice', 250, 16.7, 29.2, 8.3],
    ]);
    expect(sent.totals.numbers, [600, 40, 70, 20]);
    expect(_totals(tester), ['740', '40', '109', '20']);
    expect(await _row(tester, 0), ['350', '23.3', '40.8', '11.7']);
    expect(await _row(tester, 2), ['140', '0', '39', '0']);
    expect(find.text('Total: 600 → 740 kcal'), findsOneWidget);
    expect(find.text('Carbs: 70 → 109 g'), findsOneWidget);
    expect(find.textContaining('Protein:'), findsNothing,
        reason: 'the protein did not change');
    expect(find.textContaining('Fat:'), findsNothing);
    // Counted as sent: each food went with its share and the answer left
    // it (core/meal_correction.dart MealCorrectionDiff.unchangedCount).
    expect(find.text('2 other foods unchanged'), findsOneWidget);
    final a = await _save(tester, rig);
    expect(_savedTotals(a), [740, 40, 109, 20]);
    expect([
      for (final i in a['food_items'] as List)
        [i['estimated_calories'], i['protein_g'], i['carbs_g'], i['fat_g']]
    ], [
      [350, 23.3, 40.8, 11.7],
      [250, 16.7, 29.2, 8.3],
      [140, 0, 39, 0],
    ]);
  });

  testWidgets('a slice of toast added to soup and bread with their names '
      'only: 580 kcal saved, not 80', (tester) async {
    final rig = await _open(tester, _soupAndBread());
    await _sendNote(
        tester,
        rig,
        'plus one more slice of toast',
        _corrected(const MealCorrectionProposal(added: [
          MealCorrectionItem(
              name: 'Toast (1 slice)',
              calories: 80,
              protein: 3,
              carbs: 15,
              fat: 1),
        ])));
    expect([for (final i in rig.executor.correctedNotes.single.$1.items) i.numbers],
        [
          [250, 10, 15, 5],
          [250, 10, 15, 5],
        ]);
    expect(find.text('Total: 500 → 580 kcal'), findsOneWidget);
    // The rows now show the 250 kcal each went with; counted as sent.
    expect([_field(tester, 'itemCal0'), _field(tester, 'itemCal1')],
        ['250', '250']);
    expect(find.text('2 other foods unchanged'), findsOneWidget);
    expect(_savedTotals(await _save(tester, rig)), [580, 23, 45, 11]);
  });

  testWidgets('an answer that changes nothing, or none, leaves every row as '
      'loaded: the shares went only into what was sent', (tester) async {
    final control = await _savedAsOpened(tester, _handPlate());
    for (final outcome in [
      const MealNoteOutcome(reply: MealNoChange('Nothing to change.')),
      const MealNoteOutcome(error: 'Error contacting AI'),
    ]) {
      final rig = await _open(tester, _handPlate());
      await _sendNote(tester, rig, 'was it fried?', outcome);
      expect(rig.executor.correctedNotes.single.$1.items.first.numbers,
          [350, 23.3, 40.8, 11.7]);
      expect(await _row(tester, 0), ['350', '0', '0', '0']);
      expect(await _row(tester, 1), ['250', '0', '0', '0']);
      expect(_totals(tester), ['600', '40', '70', '20']);
      expect(await _save(tester, rig), control);
    }
  });

  testWidgets('Undo puts back the form as it was before the note, with no '
      'share in a row', (tester) async {
    final control = await _savedAsOpened(tester, _handPlate());
    final rig = await _open(tester, _handPlate());
    await _sendNote(tester, rig, 'also had a coke', _coke);
    await tester.tap(_key('mealNoteUndo'));
    await tester.pumpAndSettle();
    expect(await _row(tester, 0), ['350', '0', '0', '0']);
    expect(await _row(tester, 1), ['250', '0', '0', '0']);
    expect(_key('itemCal2'), findsNothing);
    expect(_totals(tester), ['600', '40', '70', '20']);
    expect(await _save(tester, rig), control);
  });
}

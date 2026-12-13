// Edit meal (L4, as Day detail and Photo Coverage): a Save or a Delete
// that throws says one translated sentence in the form's error card. The
// card printed editorSaveFailed('$e') and editorDeleteFailed('$e'):
// sqflite's English text with the statement and its arguments (here the
// meal's description and numbers), in the Chinese UI too. The error goes
// to the debug log as its type only: its text carries what was typed, and
// debugPrint stays in release builds.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'meal_editor_screen_test.dart' show meal, useTallSurface;

DateTime _clock() => DateTime(2026, 7, 24, 19, 5);

/// sqflite's text for a full disk: the statement and its arguments, the
/// meal's description and numbers among them.
class _DiskFull implements Exception {
  const _DiskFull();

  @override
  String toString() =>
      'DatabaseException(database or disk is full (code 13)) '
      "sql 'UPDATE meals SET analysis = ?, date = ?, time = ? WHERE id = ?' "
      'args [{"meal_description":"Chicken soup","total_calories":520}, '
      '2026-07-24, 01:30 PM, 1]';
}

class _FailingDao extends FakeDao {
  /// Inserts, updates and deletes throw.
  bool failWrites = false;

  /// A meal's read throws (the editor's open-time read is done by then).
  bool failReads = false;

  @override
  Future<MealSaveResult> saveMealWithOutcome(Meal meal,
      {IngestionStatus? markStatus, String? ownerStamp}) async {
    if (failWrites) throw const _DiskFull();
    return super.saveMealWithOutcome(meal,
        markStatus: markStatus, ownerStamp: ownerStamp);
  }

  @override
  Future<bool> updateMealFieldsIfUnchanged(int mealId,
      {required String expectedRaw,
      Map<String, dynamic>? analysis,
      String? date,
      String? time}) async {
    if (failWrites) throw const _DiskFull();
    return super.updateMealFieldsIfUnchanged(mealId,
        expectedRaw: expectedRaw, analysis: analysis, date: date, time: time);
  }

  @override
  Future<MealSnapshot?> mealSnapshot(int mealId) async {
    if (failReads) throw const _DiskFull();
    return super.mealSnapshot(mealId);
  }

  @override
  Future<void> deleteMeal(int mealId) async {
    if (failWrites) throw const _DiskFull();
    return super.deleteMeal(mealId);
  }
}

Widget _host(Widget child, String lang) => MaterialApp(
      locale: Locale(lang),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    );

/// What the debug log got while [body] ran.
Future<String> _logOf(Future<void> Function() body) async {
  final logged = <String>[];
  final debugPrintBefore = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) logged.add(message);
  };
  try {
    await body();
  } finally {
    debugPrint = debugPrintBefore;
  }
  return logged.join('\n');
}

/// The error card shows [sentence] and nothing of the raw error, and the
/// log has the failure without what was typed.
void _expectSaid(WidgetTester tester, String sentence, String log,
    {required String logged}) {
  final card = find.byKey(const Key('editorErrors'));
  expect(card, findsOneWidget);
  expect(find.descendant(of: card, matching: find.text(sentence)),
      findsOneWidget);
  for (final raw in const [
    'DatabaseException',
    'disk is full',
    'UPDATE',
    'args',
    '_DiskFull',
  ]) {
    expect(find.textContaining(raw), findsNothing,
        reason: 'the raw exception is for the debug log only: $raw');
  }
  expect(log, contains(logged), reason: 'the failure is still logged');
  expect(log, isNot(contains('Chicken soup')),
      reason: 'no typed text in the log: $log');
  expect(log, isNot(contains('UPDATE')), reason: 'nor the statement: $log');
}

/// A meal of eight foods: on a phone the form runs well past the screen.
Meal _longMeal() => meal(analysis: {
      'is_food': true,
      'meal_description': 'Chicken salad',
      'total_calories': 400,
      'total_protein_g': 48,
      'total_carbs_g': 8,
      'total_fat_g': 24,
      'food_items': [
        for (var i = 1; i <= 8; i++)
          {
            'name': 'Side dish $i',
            'estimated_calories': 50,
            'protein_g': 6,
            'carbs_g': 1,
            'fat_g': 3,
          },
      ],
    });

/// A 6.1-inch iPhone's screen.
const _phone = Size(390, 844);

void _usePhone(WidgetTester tester) {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// The form's scroll position.
ScrollPosition _form(WidgetTester tester) =>
    tester.widget<ListView>(find.byType(ListView).first).controller!.position;

/// What each live region on screen says, its own label and those of the
/// nodes inside it: a screen reader reads a live region as it appears.
List<String> _liveText(WidgetTester tester) {
  final out = <String>[];
  void collect(SemanticsNode node, List<String> into) {
    final label = node.getSemanticsData().label;
    if (label.isNotEmpty) into.add(label);
    node.visitChildren((child) {
      collect(child, into);
      return true;
    });
  }

  bool visit(SemanticsNode node) {
    if (node.getSemanticsData().flagsCollection.isLiveRegion) {
      final said = <String>[];
      collect(node, said);
      out.add(said.join('\n'));
    } else {
      node.visitChildren(visit);
    }
    return true;
  }

  for (final view in tester.binding.renderViews) {
    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root != null) visit(root);
  }
  return out;
}

/// [sentence] was said as a refused Save says its errors: in a snackbar
/// where the finger is, which a screen reader reads as it appears, and in
/// the error card, which the form is back at the top to show.
void _expectShown(WidgetTester tester, String sentence) {
  expect(
      find.descendant(
          of: find.byType(SnackBar), matching: find.text(sentence)),
      findsOneWidget,
      reason: 'said where the finger is');
  expect(_liveText(tester), contains(contains(sentence)),
      reason: 'a screen reader hears it');
  expect(_form(tester).pixels, 0, reason: 'the form is back at the top');
  final card = find.byKey(const Key('editorErrors'));
  expect(find.descendant(of: card, matching: find.text(sentence)),
      findsOneWidget);
  final shown = tester.getRect(card);
  expect(shown.top,
      greaterThanOrEqualTo(tester.getRect(find.byType(AppBar)).bottom),
      reason: 'the card is under the app bar, on screen');
  expect(shown.bottom, lessThan(_phone.height));
}

void main() {
  for (final (lang, save, delete) in const [
    (
      'en',
      "Couldn't save this meal. Try again.",
      "Couldn't delete this meal. Try again.",
    ),
    ('zh', '没能保存这一餐，请再试一次。', '没能删除这一餐，请再试一次。'),
  ]) {
    group('[$lang] L4', () {
      testWidgets('a new meal whose save fails: one translated sentence, '
          'and Save works again', (tester) async {
        useTallSurface(tester);
        final dao = _FailingDao()..failWrites = true;
        await tester.pumpWidget(_host(
            MealEditorScreen(
                dao: dao, initialDate: '2026-07-24', now: _clock),
            lang));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('editorDescription')), 'Chicken soup');
        await tester.enterText(find.byKey(const Key('editorCalories')), '520');
        await tester.pump();
        final log = await _logOf(() async {
          await tester.tap(find.byKey(const Key('saveMealButton')));
          await tester.pumpAndSettle();
        });
        _expectSaid(tester, save, log,
            logged: 'Meal editor: save failed (_DiskFull)');
        expect(dao.saved, isEmpty);

        dao.failWrites = false;
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        expect(dao.saved.single.analysis['meal_description'], 'Chicken soup');
      });

      testWidgets('an open meal whose save fails: one translated sentence',
          (tester) async {
        useTallSurface(tester);
        final dao = _FailingDao()..seed(meal());
        await tester.pumpWidget(_host(
            MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
            lang));
        await tester.pumpAndSettle();
        dao.failWrites = true;
        await tester.enterText(
            find.byKey(const Key('editorDescription')), 'Chicken soup');
        await tester.pump();
        final log = await _logOf(() async {
          await tester.tap(find.byKey(const Key('saveMealButton')));
          await tester.pumpAndSettle();
        });
        _expectSaid(tester, save, log,
            logged: 'Meal editor: save failed (_DiskFull)');
        expect(dao.fieldUpdates, isEmpty);
      });

      testWidgets('a meal changed meanwhile that cannot be read again: the '
          'same sentence', (tester) async {
        useTallSurface(tester);
        final dao = _FailingDao()..seed(meal());
        await tester.pumpWidget(_host(
            MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
            lang));
        await tester.pumpAndSettle();
        // A restaurant lookup lands while the editor is open: the save is
        // a conflict, and the form is read again after the notice.
        final snap = (await dao.mealSnapshot(1))!;
        await dao.applyAssist(1,
            expectedRaw: snap.rawAnalysis,
            analysis: {...snap.meal.analysis, 'total_calories': 610});
        dao.failReads = true;
        await tester.enterText(
            find.byKey(const Key('editorDescription')), 'Chicken soup');
        await tester.pump();
        final log = await _logOf(() async {
          await tester.tap(find.byKey(const Key('saveMealButton')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('editorSaveConflictOk')));
          await tester.pumpAndSettle();
        });
        _expectSaid(tester, save, log,
            logged: 'Meal editor: reading the meal again failed (_DiskFull)');
        expect(dao.fieldUpdates, isEmpty);
      });

      testWidgets('a delete that fails: one translated sentence, the editor '
          'stays open', (tester) async {
        useTallSurface(tester);
        final dao = _FailingDao()..seed(meal());
        await tester.pumpWidget(_host(
            MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
            lang));
        await tester.pumpAndSettle();
        dao.failWrites = true;
        final log = await _logOf(() async {
          await tester.tap(find.byKey(const Key('deleteMealButton')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
          await tester.pumpAndSettle();
        });
        final card = find.byKey(const Key('editorErrors'));
        expect(find.descendant(of: card, matching: find.text(delete)),
            findsOneWidget);
        expect(find.textContaining('DatabaseException'), findsNothing);
        expect(find.textContaining('disk is full'), findsNothing);
        expect(log, contains('Meal editor: delete failed (_DiskFull)'));
        expect(dao.meals, hasLength(1));
        expect(find.byType(MealEditorScreen), findsOneWidget);
        expect(
            tester
                .widget<IconButton>(find.byKey(const Key('deleteMealButton')))
                .onPressed,
            isNotNull,
            reason: 'Delete can be tapped again');
      });
    });

    // A failed Save or Delete only filled the error card, the form's
    // first child: on a scrolled form nothing on screen changed, and a
    // screen reader heard nothing. They are said now as a refused Save
    // says its errors.
    group('[$lang] a failure on a scrolled form', () {
      /// The long meal open on a phone, the form scrolled to its end.
      Future<_FailingDao> openScrolled(WidgetTester tester) async {
        _usePhone(tester);
        final dao = _FailingDao()..seed(_longMeal());
        await tester.pumpWidget(_host(
            MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
            lang));
        await tester.pumpAndSettle();
        final form = _form(tester);
        expect(form.maxScrollExtent, greaterThan(300),
            reason: 'the form is longer than the screen');
        form.jumpTo(form.maxScrollExtent);
        await tester.pumpAndSettle();
        return dao;
      }

      testWidgets('a save that fails', (tester) async {
        final semantics = tester.ensureSemantics();
        final dao = await openScrolled(tester);
        dao.failWrites = true;
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        _expectShown(tester, save);
        expect(dao.fieldUpdates, isEmpty);
        semantics.dispose();
      });

      testWidgets('a meal changed meanwhile that cannot be read again',
          (tester) async {
        final semantics = tester.ensureSemantics();
        final dao = await openScrolled(tester);
        final snap = (await dao.mealSnapshot(1))!;
        await dao.applyAssist(1,
            expectedRaw: snap.rawAnalysis,
            analysis: {...snap.meal.analysis, 'total_calories': 610});
        dao.failReads = true;
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('editorSaveConflictOk')));
        await tester.pumpAndSettle();
        _expectShown(tester, save);
        expect(dao.fieldUpdates, isEmpty);
        semantics.dispose();
      });

      testWidgets('a delete that fails', (tester) async {
        final semantics = tester.ensureSemantics();
        final dao = await openScrolled(tester);
        dao.failWrites = true;
        await tester.tap(find.byKey(const Key('deleteMealButton')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
        await tester.pumpAndSettle();
        _expectShown(tester, delete);
        expect(dao.meals, hasLength(1));
        semantics.dispose();
      });
    });
  }
}

// Edit meal (L4, as Day detail and Photo Coverage): a Save or a Delete
// that throws says one translated sentence in the form's error card. The
// card printed editorSaveFailed('$e') and editorDeleteFailed('$e'):
// sqflite's English text with the statement and its arguments (here the
// meal's description and numbers), in the Chinese UI too. The error goes
// to the debug log as its type only: its text carries what was typed, and
// debugPrint stays in release builds.
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';

import '../support/editor_rows.dart';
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

/// A meal of eight foods, or [foods]: on a phone the form runs well past
/// the screen.
Meal _longMeal({int foods = 8, num protein = 6}) => meal(analysis: {
      'is_food': true,
      'meal_description': 'Chicken salad',
      'total_calories': 50 * foods,
      'total_protein_g': 48,
      'total_carbs_g': foods,
      'total_fat_g': 3 * foods,
      'food_items': [
        for (var i = 1; i <= foods; i++)
          {
            'name': 'Side dish $i',
            'estimated_calories': 50,
            'protein_g': protein,
            'carbs_g': 1,
            'fat_g': 3,
          },
      ],
    });

/// The meal the background scan logged from the photo [bytes].
Meal _loggedByScan(Uint8List bytes) => Meal(
      id: 7,
      date: '2026-07-24',
      time: '12:00 PM',
      timestamp: '2026-07-24T12:00:00.000',
      source: 'app_watch',
      imageHash: md5.convert(bytes).toString(),
      analysis: const {'is_food': true, 'total_calories': 500},
    );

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

/// Scrolls the form to its end. How long it is, the list knows only once
/// it has laid the last rows out.
Future<void> _toFormEnd(WidgetTester tester) async {
  for (var i = 0; i < 10 && _form(tester).extentAfter > 0; i++) {
    _form(tester).jumpTo(_form(tester).maxScrollExtent);
    await tester.pump();
  }
  expect(_form(tester).extentAfter, 0);
}

/// Types [protein] into food [index] (from 0) of the form, whose row is
/// opened for it and closed again.
Future<void> _typeProtein(
    WidgetTester tester, int index, String protein) async {
  final list = find.byType(Scrollable).first;
  await tester.scrollUntilVisible(
      find.byKey(Key('itemToggle$index')), 150, scrollable: list);
  await openItemRow(tester, index);
  final field = find.byKey(Key('itemPro$index'));
  await tester.scrollUntilVisible(field, 150, scrollable: list);
  await tester.enterText(field, protein);
  await tester.pump();
  await closeItemRow(tester, index);
}

/// The form is at its top, and the error card starts right there.
void _expectAtTop(WidgetTester tester) {
  expect(_form(tester).pixels, 0, reason: 'the form is at its top');
  final card = tester.getRect(find.byKey(const Key('editorErrors')));
  expect(card.top,
      greaterThanOrEqualTo(tester.getRect(find.byType(AppBar)).bottom));
  expect(card.top, lessThan(_phone.height / 4));
}

/// Each platform with its motion on, and with its own switch for it off.
const _phones = [
  ('Android', TargetPlatform.android, FakeAccessibilityFeatures()),
  (
    'Android, Remove animations',
    TargetPlatform.android,
    FakeAccessibilityFeatures(disableAnimations: true)
  ),
  ('iPhone', TargetPlatform.iOS, FakeAccessibilityFeatures()),
  (
    'iPhone, Reduce Motion',
    TargetPlatform.iOS,
    FakeAccessibilityFeatures(reduceMotion: true)
  ),
];

/// The phone's motion setting, and its text at [scale] times the usual size.
void _setPhone(WidgetTester tester, FakeAccessibilityFeatures motion,
    {required double scale}) {
  final platform = tester.platformDispatcher
    ..accessibilityFeaturesTestValue = motion
    ..textScaleFactorTestValue = scale;
  addTearDown(platform.clearAccessibilityFeaturesTestValue);
  addTearDown(platform.clearTextScaleFactorTestValue);
}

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

/// Today: a screen with its own Scaffold under the app's one messenger,
/// which opens the editor [editor] builds over it, as the app does.
Widget _today(String lang, WidgetBuilder editor) => MaterialApp(
      locale: Locale(lang),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Today')),
          body: Center(
            child: TextButton(
              key: const Key('openEditor'),
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute<bool>(builder: editor)),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

/// The editor closed, and for the next 12 s nothing on Today says
/// [sentence]: not a snackbar, not a live region a screen reader reads.
Future<void> _expectNotSaidAfter(WidgetTester tester, String sentence) async {
  await tester.pumpAndSettle();
  expect(find.byType(MealEditorScreen), findsNothing,
      reason: 'the write worked: the editor closed');
  for (var i = 0; i < 24; i++) {
    expect(find.textContaining(sentence), findsNothing,
        reason: 'the failure is not said after the write worked '
            '(${i * 500} ms after the editor closed)');
    expect(_liveText(tester), isNot(contains(contains(sentence))),
        reason: 'nor read out to a screen reader (${i * 500} ms)');
    await tester.pump(const Duration(milliseconds: 500));
  }
}

/// The failure snackbar [sentence] is up in the editor.
void _expectSnack(WidgetTester tester, String sentence) => expect(
    find.descendant(
        of: find.byType(SnackBar), matching: find.text(sentence)),
    findsOneWidget,
    reason: 'the failure was said where the finger is');

void main() {
  for (final (lang, save, delete, noteUnsent, photoLogged) in const [
    (
      'en',
      "Couldn't save this meal. Try again.",
      "Couldn't delete this meal. Try again.",
      "Couldn't load the updated meal, so your note wasn't sent. Try again.",
      'This photo was already logged — your numbers were not saved; open that '
          'meal from Today to edit it.',
    ),
    (
      'zh',
      '没能保存这一餐，请再试一次。',
      '没能删除这一餐，请再试一次。',
      '没能读取这一餐的最新内容，你的说明没有发送，请再试一次。',
      '这张照片已经记录过了，你填的数字没有保存。可以在「今天」里打开那一餐修改。',
    ),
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

      // h4-flows2: Correct with AI on a form typed over a meal that changed
      // meanwhile is the save's conflict, and the newer meal is read again
      // after the notice. That read failing said editorSaveFailed ("Couldn't
      // save this meal") though the user never tapped Save: it now says the
      // note was not sent. The note stays, nothing is sent or written, and
      // once the read works the newer meal is shown (and the line goes).
      testWidgets('a note sent on a meal changed meanwhile that cannot be '
          'read again: says the note was not sent, not that a save failed',
          (tester) async {
        useTallSurface(tester);
        final dao = _FailingDao()..seed(meal());
        final changed = ValueNotifier<int>(0);
        final executor = FakeExecutor();
        await tester.pumpWidget(_host(
            MealEditorScreen(
                dao: dao,
                meal: dao.meals.first,
                now: _clock,
                settings: FakeSettings(apiKey: 'sk-test-note'),
                noteCorrector: executor,
                mealsChanged: changed),
            lang));
        await tester.pumpAndSettle();
        // Typed over the meal; a restaurant lookup then changes it, and the
        // editor learns of it from the meals signal.
        await tester.enterText(
            find.byKey(const Key('editorDescription')), 'Chicken soup');
        await tester.pump();
        final snap = (await dao.mealSnapshot(1))!;
        await dao.applyAssist(1,
            expectedRaw: snap.rawAnalysis,
            analysis: {...snap.meal.analysis, 'total_calories': 610});
        changed.value++;
        await tester.pumpAndSettle();
        dao.failReads = true;
        await tester.enterText(
            find.byKey(const Key('mealNoteField')), 'only half the rice');
        await tester.pump();
        await tester.ensureVisible(find.byKey(const Key('mealNoteSend')));
        await tester.pumpAndSettle();
        final log = await _logOf(() async {
          await tester.tap(find.byKey(const Key('mealNoteSend')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('editorSaveConflict')), findsOneWidget);
          await tester.tap(find.byKey(const Key('editorSaveConflictOk')));
          await tester.pumpAndSettle();
        });
        _expectSaid(tester, noteUnsent, log,
            logged: 'Meal editor: reading the meal again failed (_DiskFull)');
        _expectSnack(tester, noteUnsent);
        expect(find.text(save), findsNothing,
            reason: 'Save was never tapped');
        expect(executor.correctedNotes, isEmpty, reason: 'nothing was sent');
        expect(dao.fieldUpdates, isEmpty, reason: 'nothing was written');
        expect(
            tester
                .widget<TextField>(find.byKey(const Key('mealNoteField')))
                .controller!
                .text,
            'only half the rice',
            reason: 'the note stays, to be sent again');

        // Again, the read working: the newer meal is shown, the line goes.
        dao.failReads = false;
        await tester.ensureVisible(find.byKey(const Key('mealNoteSend')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('mealNoteSend')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('editorSaveConflictOk')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editorErrors')), findsNothing);
        expect(
            tester
                .widget<TextField>(find.byKey(const Key('editorCalories')))
                .controller!
                .text,
            '610');
        expect(executor.correctedNotes, isEmpty);
        changed.dispose();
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

      for (final (name, phone) in const [
        ("Android's Remove animations",
            FakeAccessibilityFeatures(disableAnimations: true)),
        ("the iPhone's Reduce Motion",
            FakeAccessibilityFeatures(reduceMotion: true)),
      ]) {
        testWidgets('under $name the form is at its top at once',
            (tester) async {
          tester.platformDispatcher.accessibilityFeaturesTestValue = phone;
          addTearDown(
              tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
          final dao = await openScrolled(tester);
          dao.failWrites = true;
          await tester.tap(find.byKey(const Key('saveMealButton')));
          for (var frame = 0; frame < 3; frame++) {
            await tester.pump(); // no time passes
          }
          expect(_form(tester).pixels, 0);
          expect(find.byKey(const Key('editorErrors')), findsOneWidget);
          await tester.pumpAndSettle();
          expect(_form(tester).pixels, 0);
        });
      }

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

    // A refused Save opens each closed food with an error in its protein,
    // carbs or fat. Above the screen the list lays them out only as it gets
    // to them, and each moves the form down by what it has grown: at large
    // text one scroll ended hundreds of points below the top, under a
    // snackbar that says to look there.
    group('[$lang] a refused Save, the foods in error closed above the screen',
        () {
      for (final (name, platform, motion) in _phones) {
        testWidgets('$name: the form ends at its top', (tester) async {
          _usePhone(tester);
          _setPhone(tester, motion, scale: 1.94);
          final dao = _FailingDao()..seed(_longMeal());
          await tester.pumpWidget(_host(
              MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
              lang));
          await tester.pumpAndSettle();
          await _typeProtein(tester, 0, '25000');
          await _typeProtein(tester, 1, '25000');
          await _toFormEnd(tester);
          await tester.tap(find.byKey(const Key('saveMealButton')));
          await tester.pumpAndSettle();
          _expectAtTop(tester);
          expect(dao.fieldUpdates, isEmpty);
        }, variant: TargetPlatformVariant.only(platform));
      }

      // One jump takes in one more row or a few: this form needs many.
      testWidgets('twenty foods, all in error, at the largest text',
          (tester) async {
        _usePhone(tester);
        _setPhone(tester, const FakeAccessibilityFeatures(reduceMotion: true),
            scale: 53 / 17);
        final dao = _FailingDao()..seed(_longMeal(foods: 20, protein: 25000));
        await tester.pumpWidget(_host(
            MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
            lang));
        await tester.pumpAndSettle();
        await _toFormEnd(tester);
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        _expectAtTop(tester);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    });

    testWidgets('[$lang] a finger on the form stops its scroll to the errors',
        (tester) async {
      _usePhone(tester);
      final dao = _FailingDao()
        ..seed(_longMeal())
        ..failWrites = true;
      await tester.pumpWidget(_host(
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
          lang));
      await tester.pumpAndSettle();
      await _toFormEnd(tester);
      final end = _form(tester).pixels;
      await tester.tap(find.byKey(const Key('saveMealButton')));
      for (var i = 0; i < 10 && _form(tester).pixels >= end; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_form(tester).pixels, inExclusiveRange(0, end),
          reason: 'on its way');
      final finger = await tester
          .startGesture(tester.getCenter(find.byType(ListView).first));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(_form(tester).pixels, greaterThan(0));
      await finger.up();
      await tester.pumpAndSettle();
      expect(_form(tester).pixels, greaterThan(0));
    }, variant: const TargetPlatformVariant(
        {TargetPlatform.android, TargetPlatform.iOS}));

    // The failure's snackbar is the app's (one messenger): it outlived the
    // editor, and a Save or a Delete that worked on a second try closed
    // the editor under "Couldn't save this meal": the screen underneath,
    // and a screen reader there, said the write had failed.
    group('[$lang] a write that works after one that failed', () {
      testWidgets('Save fails, then works: Today does not say it failed',
          (tester) async {
        useTallSurface(tester);
        final semantics = tester.ensureSemantics();
        final dao = _FailingDao()..seed(meal());
        await tester.pumpWidget(_today(
            lang,
            (_) => MealEditorScreen(
                dao: dao, meal: dao.meals.first, now: _clock)));
        await tester.tap(find.byKey(const Key('openEditor')));
        await tester.pumpAndSettle();
        dao.failWrites = true;
        await tester.enterText(
            find.byKey(const Key('editorDescription')), 'Chicken soup');
        await tester.pump();
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        _expectSnack(tester, save);
        dao.failWrites = false;
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await _expectNotSaidAfter(tester, save);
        expect(dao.fieldUpdates, isNotEmpty, reason: 'the meal was saved');
        semantics.dispose();
      });

      testWidgets('Save fails twice, then works: the second failure is said '
          'at once, and neither after', (tester) async {
        useTallSurface(tester);
        final semantics = tester.ensureSemantics();
        final dao = _FailingDao()..seed(meal());
        await tester.pumpWidget(_today(
            lang,
            (_) => MealEditorScreen(
                dao: dao, meal: dao.meals.first, now: _clock)));
        await tester.tap(find.byKey(const Key('openEditor')));
        await tester.pumpAndSettle();
        dao.failWrites = true;
        await tester.enterText(
            find.byKey(const Key('editorDescription')), 'Chicken soup');
        await tester.pump();
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        _expectSnack(tester, save);
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        // The second replaces the first (which would have stayed its 4 s)
        // rather than waiting behind it: it is up now, and only it.
        _expectSnack(tester, save);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing,
            reason: 'no second copy waited behind the first');
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        _expectSnack(tester, save);
        dao.failWrites = false;
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await _expectNotSaidAfter(tester, save);
        expect(dao.fieldUpdates, isNotEmpty);
        semantics.dispose();
      });

      testWidgets('a failure that waited behind another snackbar is not '
          'said once Save worked', (tester) async {
        useTallSurface(tester);
        final semantics = tester.ensureSemantics();
        final dao = _FailingDao()..seed(meal());
        await tester.pumpWidget(_today(
            lang,
            (_) => MealEditorScreen(
                dao: dao, meal: dao.meals.first, now: _clock)));
        // An app message is up (a photo's "Logged" line, say).
        ScaffoldMessenger.of(tester.element(find.byKey(const Key('openEditor'))))
            .showSnackBar(const SnackBar(
                duration: Duration(seconds: 8), content: Text('Logged')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('openEditor')));
        await tester.pumpAndSettle();
        dao.failWrites = true;
        await tester.enterText(
            find.byKey(const Key('editorDescription')), 'Chicken soup');
        await tester.pump();
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        expect(find.text('Logged'), findsOneWidget);
        dao.failWrites = false;
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        expect(find.byType(MealEditorScreen), findsNothing);
        // "Logged" has its time, and then nothing comes up in its place:
        // not the failure, not an empty snackbar it was emptied to.
        do {
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.textContaining(save), findsNothing);
          expect(_liveText(tester), isNot(contains(contains(save))));
        } while (find.text('Logged').evaluate().isNotEmpty);
        await tester.pump();
        expect(find.byType(SnackBar), findsNothing,
            reason: 'the failure that waited is gone as it comes up');
        expect(_liveText(tester), isNot(contains(contains(save))));
        await _expectNotSaidAfter(tester, save);
        expect(dao.fieldUpdates, isNotEmpty);
        expect(find.byType(SnackBar), findsNothing);
        semantics.dispose();
      });

      testWidgets('a new meal: Save fails, then works', (tester) async {
        useTallSurface(tester);
        final semantics = tester.ensureSemantics();
        final dao = _FailingDao()..failWrites = true;
        await tester.pumpWidget(_today(
            lang,
            (_) => MealEditorScreen(
                dao: dao, initialDate: '2026-07-24', now: _clock)));
        await tester.tap(find.byKey(const Key('openEditor')));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('editorDescription')), 'Chicken soup');
        await tester.enterText(find.byKey(const Key('editorCalories')), '520');
        await tester.pump();
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        _expectSnack(tester, save);
        dao.failWrites = false;
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await _expectNotSaidAfter(tester, save);
        expect(dao.saved, hasLength(1), reason: 'the meal was saved');
        semantics.dispose();
      });

      testWidgets('a photo: Save fails, then finds the photo logged '
          'meanwhile: Today says that, not the failure', (tester) async {
        useTallSurface(tester);
        final semantics = tester.ensureSemantics();
        final bytes = Uint8List.fromList([1, 2, 3, 4]);
        final dao = _FailingDao()..failWrites = true;
        await tester.pumpWidget(_today(
            lang,
            (_) => MealEditorScreen(
                dao: dao,
                fromPhoto:
                    IntakePhoto(bytes, 'asset-7', 'IMG_7.JPG', deliberate: true),
                now: _clock)));
        await tester.tap(find.byKey(const Key('openEditor')));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('editorDescription')), 'Noodles');
        await tester.enterText(find.byKey(const Key('editorCalories')), '321');
        await tester.pump();
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        _expectSnack(tester, save);
        // The background scan logs the photo meanwhile.
        dao
          ..failWrites = false
          ..seed(_loggedByScan(bytes));
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editorPhotoAlreadyLogged')),
            findsOneWidget,
            reason: 'said at once, not after the failure had its 4 s');
        await _expectNotSaidAfter(tester, save);
        expect(dao.saved, isEmpty);
        semantics.dispose();
      });

      testWidgets('Delete fails, then works: Today does not say it failed',
          (tester) async {
        useTallSurface(tester);
        final semantics = tester.ensureSemantics();
        final dao = _FailingDao()..seed(meal());
        await tester.pumpWidget(_today(
            lang,
            (_) => MealEditorScreen(
                dao: dao, meal: dao.meals.first, now: _clock)));
        await tester.tap(find.byKey(const Key('openEditor')));
        await tester.pumpAndSettle();
        dao.failWrites = true;
        await tester.tap(find.byKey(const Key('deleteMealButton')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
        await tester.pumpAndSettle();
        _expectSnack(tester, delete);
        dao.failWrites = false;
        await tester.tap(find.byKey(const Key('deleteMealButton')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
        await _expectNotSaidAfter(tester, delete);
        expect(dao.meals, isEmpty, reason: 'the meal was deleted');
        semantics.dispose();
      });
    });

    // A failure's snackbar waits behind one already up: a held Undo (with
    // a screen reader on, a snackbar with an action stays until it is
    // used or closed). A screen reader heard nothing of the failure until
    // the Undo went, the same for a refused Save. It is announced at once
    // now, and its snackbar, when it comes up, is not read out again.
    group('[$lang] a failure behind a held Undo snackbar', () {
      /// The editor open over Today, under a held Undo snackbar: a stored
      /// meal's, or [photo]'s.
      Future<(_FailingDao, ScaffoldMessengerState)> openUnderUndo(
          WidgetTester tester, {IntakePhoto? photo}) async {
        useTallSurface(tester);
        final dao = _FailingDao()..seed(meal());
        await tester.pumpWidget(_today(
            lang,
            (_) => MealEditorScreen(
                dao: dao,
                meal: photo == null ? dao.meals.first : null,
                fromPhoto: photo,
                now: _clock)));
        final messenger = ScaffoldMessenger.of(
            tester.element(find.byKey(const Key('openEditor'))));
        messenger.showSnackBar(SnackBar(
            duration: const Duration(hours: 1),
            content: const Text('Used your usual numbers'),
            action: SnackBarAction(label: 'Undo', onPressed: () {})));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('openEditor')));
        await tester.pumpAndSettle();
        tester.takeAnnouncements();
        return (dao, messenger);
      }

      /// When [sentence]'s snackbar comes up after the Undo, it shows but
      /// is not said again.
      Future<void> expectNotSaidAgain(WidgetTester tester,
          ScaffoldMessengerState messenger, String sentence) async {
        expect(
            find.descendant(
                of: find.byType(SnackBar), matching: find.text(sentence)),
            findsNothing,
            reason: 'the Undo is still up');
        messenger.hideCurrentSnackBar();
        await tester.pumpAndSettle();
        expect(
            find.descendant(
                of: find.byType(SnackBar), matching: find.text(sentence)),
            findsOneWidget,
            reason: 'its snackbar shows once the Undo goes');
        expect(_liveText(tester), isNot(contains(contains(sentence))),
            reason: 'and is not read out a second time');
        expect(tester.takeAnnouncements(), isEmpty);
      }

      /// [sentence] was announced once, at once, and not again later.
      Future<void> expectSaidOnce(WidgetTester tester,
          ScaffoldMessengerState messenger, String sentence) async {
        expect(tester.takeAnnouncements().map((a) => a.message), [sentence],
            reason: 'announced at once, while its snackbar waits');
        await expectNotSaidAgain(tester, messenger, sentence);
      }

      testWidgets('a Save that fails', (tester) async {
        final semantics = tester.ensureSemantics();
        final (dao, messenger) = await openUnderUndo(tester);
        dao.failWrites = true;
        await tester.enterText(
            find.byKey(const Key('editorDescription')), 'Chicken soup');
        await tester.pump();
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        await expectSaidOnce(tester, messenger, save);
        semantics.dispose();
      });

      testWidgets('a Delete that fails', (tester) async {
        final semantics = tester.ensureSemantics();
        final (dao, messenger) = await openUnderUndo(tester);
        dao.failWrites = true;
        await tester.tap(find.byKey(const Key('deleteMealButton')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
        await tester.pumpAndSettle();
        await expectSaidOnce(tester, messenger, delete);
        semantics.dispose();
      });

      testWidgets('a refused Save', (tester) async {
        final semantics = tester.ensureSemantics();
        final (dao, messenger) = await openUnderUndo(tester);
        await tester.enterText(
            find.byKey(const Key('editorCalories')), 'abc');
        await tester.pump();
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editorErrors')), findsOneWidget);
        final said = tester.takeAnnouncements().map((a) => a.message).toList();
        expect(said, hasLength(1),
            reason: 'announced at once, while its snackbar waits');
        expect(said.single, isNot(anyOf(save, delete)),
            reason: 'the form\'s own error');
        await expectNotSaidAgain(tester, messenger, said.single);
        expect(dao.fieldUpdates, isEmpty);
        semantics.dispose();
      });

      // The background scan logged the photo while it was typed in here:
      // Save says so and closes the editor. What says it to a screen reader
      // must outlast the editor's page, and wait for the screen below to be
      // read out, which cuts off what is said as the page goes.
      group('a photo logged meanwhile', () {
        final phones = TargetPlatformVariant(
            const {TargetPlatform.android, TargetPlatform.iOS});

        /// Saves it, with the Undo up: the editor is closing.
        Future<ScaffoldMessengerState> savePhoto(WidgetTester tester) async {
          // Android takes no announcements: a live region says it there.
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              FakeAccessibilityFeatures(
                  supportsAnnounce:
                      defaultTargetPlatform == TargetPlatform.iOS);
          addTearDown(
              tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
          final bytes = Uint8List.fromList([1, 2, 3, 4]);
          final (dao, messenger) = await openUnderUndo(tester,
              photo:
                  IntakePhoto(bytes, 'asset-7', 'IMG_7.JPG', deliberate: true));
          dao.seed(_loggedByScan(bytes));
          await tester.enterText(
              find.byKey(const Key('editorDescription')), 'Noodles');
          await tester.enterText(
              find.byKey(const Key('editorCalories')), '321');
          await tester.pump();
          await tester.tap(find.byKey(const Key('saveMealButton')));
          await tester.pump();
          expect(dao.saved, isEmpty);
          return messenger;
        }

        /// The announcements made since the last call, and the live regions
        /// there are now, that say it.
        List<String> said(WidgetTester tester) => [
              for (final a in tester.takeAnnouncements()) a.message,
              ..._liveText(tester).where((line) => line.contains(photoLogged)),
            ];

        testWidgets('is said once, when the editor has closed, and not again '
            'by its snackbar', (tester) async {
          final semantics = tester.ensureSemantics();
          final messenger = await savePhoto(tester);
          await tester.pumpAndSettle();
          expect(find.byType(MealEditorScreen), findsNothing);
          expect(said(tester), isEmpty,
              reason: 'the screen below is read out first');
          await tester.pump(const Duration(seconds: 1));
          await tester.pump();
          expect(find.text('Used your usual numbers'), findsOneWidget);
          expect(said(tester), [photoLogged],
              reason: 'said while its snackbar waits');
          await tester.pump(const Duration(seconds: 10));
          await tester.pump();
          expect(said(tester), isEmpty, reason: 'nothing is left of it');
          await expectNotSaidAgain(tester, messenger, photoLogged);
          semantics.dispose();
        }, variant: phones);

        testWidgets('is left to its snackbar when that comes up first',
            (tester) async {
          for (final undoGoes in ['as the editor closes', 'right after']) {
            final semantics = tester.ensureSemantics();
            final messenger = await savePhoto(tester);
            if (undoGoes == 'right after') await tester.pumpAndSettle();
            messenger.hideCurrentSnackBar();
            await tester.pumpAndSettle();
            expect(find.byType(MealEditorScreen), findsNothing);
            expect(find.byKey(const Key('editorPhotoAlreadyLogged')),
                findsOneWidget);
            expect(said(tester), [photoLogged],
                reason: '$undoGoes: the snackbar reads itself out');
            await tester.pump(const Duration(seconds: 4));
            await tester.pumpAndSettle();
            expect(find.byType(SnackBar), findsNothing);
            expect(said(tester), isEmpty,
                reason: '$undoGoes: and nothing else did');
            semantics.dispose();
          }
        }, variant: phones);
      });

      testWidgets('nothing ahead of it: its snackbar says it, and it is not '
          'announced too', (tester) async {
        useTallSurface(tester);
        final semantics = tester.ensureSemantics();
        final dao = _FailingDao()..seed(meal());
        await tester.pumpWidget(_today(
            lang,
            (_) => MealEditorScreen(
                dao: dao, meal: dao.meals.first, now: _clock)));
        await tester.tap(find.byKey(const Key('openEditor')));
        await tester.pumpAndSettle();
        tester.takeAnnouncements();
        dao.failWrites = true;
        await tester.tap(find.byKey(const Key('saveMealButton')));
        await tester.pumpAndSettle();
        _expectSnack(tester, save);
        expect(_liveText(tester), contains(contains(save)));
        expect(tester.takeAnnouncements(), isEmpty);
        semantics.dispose();
      });
    });
  }
}

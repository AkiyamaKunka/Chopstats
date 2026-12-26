// Android push (ui lane, 2026-11-13): a back gesture used to close Edit
// meal and the Body log sheet and drop what had been typed, with no
// question (UX run screenshots 30, 33, 68). Back now asks 'Discard
// changes?' while something is unsaved, and only then: a clean screen
// leaves at once, so iOS keeps its swipe-back there (but waits while its
// own Save or Delete runs, h1213 r3life-1). Save and Delete pop as
// before. System back is driven through the binding, as Android's back
// gesture and button arrive.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart'
    show AddTextScreen, openAddFlow;
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/screens/fix_meal_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/profile_page.dart';
import 'package:calorie_tracker/ui/theme/app_theme.dart';
import 'package:calorie_tracker/ui/widgets/discard_guard.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';

import '../support/back_gesture.dart';
import 'fakes.dart';

Meal _meal() => Meal(
      id: 1,
      date: '2026-07-24',
      time: '01:30 PM',
      timestamp: '2026-07-24T13:30:00.000',
      source: 'app_photo',
      imageHash: 'h1',
      analysis: const {
        'is_food': true,
        'meal_description': 'Chicken salad',
        'total_calories': 450,
        'total_protein_g': 50,
        'total_carbs_g': 12,
        'total_fat_g': 22,
      },
    );

DateTime _clock() => DateTime(2026, 7, 24, 19, 5);

const _open = Key('openScreen');
const _dialog = Key('discardChangesDialog');
const _keep = Key('discardChangesKeep');
const _discard = Key('discardChangesDiscard');

/// [screen] pushed over a home page, so a pop has somewhere to go.
Future<void> _push(WidgetTester tester, Widget screen,
    {ThemeData? theme, void Function(Object?)? onResult}) async {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: theme,
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            key: _open,
            onPressed: () async {
              final r = await Navigator.of(context)
                  .push(MaterialPageRoute<Object?>(builder: (_) => screen));
              onResult?.call(r);
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.byKey(_open));
  await tester.pumpAndSettle();
}

/// Android's back gesture or button.
Future<void> _systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

/// The same while a spinner runs (a save under way never settles): long
/// enough for a question's dialog to have come up.
Future<void> _systemBackBusy(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Android's back while a write runs, then 60 ms: a screen let go is
/// still mounted for its exit transition when the write finishes then.
Future<void> _backDuringWrite(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 60));
}

/// Whether the screen [finder] finds is still the route on top: not
/// popped and only mounted for its exit transition.
bool _onTop(WidgetTester tester, Finder finder) =>
    ModalRoute.of(tester.element(finder))?.isCurrent ?? false;

void main() {
  group('Edit meal', () {
    testWidgets('back with an edit asks; Keep editing stays with the typing',
        (tester) async {
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await tester.enterText(
          find.byKey(const Key('editorDescription')), 'Chicken salad, no dressing');
      await tester.pump();

      await _systemBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      expect(find.text('Discard changes?'), findsOneWidget);
      // Sentence case, like 'Not now' (review 2026-11-13).
      expect(find.text('Keep editing'), findsOneWidget);
      expect(find.text('Discard'), findsOneWidget);

      await tester.tap(find.byKey(_keep));
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(MealEditorScreen), findsOneWidget);
      expect(find.text('Chicken salad, no dressing'), findsOneWidget);
      expect(dao.meals.first.analysis['meal_description'], 'Chicken salad',
          reason: 'nothing is saved by asking');
    });

    testWidgets('Discard leaves without saving', (tester) async {
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await tester.enterText(find.byKey(const Key('editorCalories')), '600');
      await tester.pump();

      await _systemBack(tester);
      await tester.tap(find.byKey(_discard));
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byKey(_open), findsOneWidget);
      expect(dao.meals.first.analysis['total_calories'], 450);
    });

    testWidgets('the app bar back button asks too', (tester) async {
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await tester.enterText(find.byKey(const Key('editorFat')), '30');
      await tester.pump();

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsOneWidget);
    });

    testWidgets('an untouched meal leaves at once', (tester) async {
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(MealEditorScreen), findsNothing);
    });

    testWidgets('typing undone is no change: back leaves at once',
        (tester) async {
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await tester.enterText(find.byKey(const Key('editorCalories')), '451');
      await tester.pump();
      await tester.enterText(find.byKey(const Key('editorCalories')), '450');
      await tester.pump();
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(MealEditorScreen), findsNothing);
    });

    testWidgets('manual entry: typed numbers ask, an empty form does not',
        (tester) async {
      final dao = FakeDao();
      await _push(tester, MealEditorScreen(dao: dao, now: _clock));
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(MealEditorScreen), findsNothing);

      await tester.tap(find.byKey(_open));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('editorCalories')), '320');
      await tester.pump();
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_discard));
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(dao.meals, isEmpty);
    });

    testWidgets('a picked date counts as a change', (tester) async {
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await tester.tap(find.byKey(const Key('editorDateButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('23'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
    });

    // Review 2026-11-13: Save waits for the open-time read of the row
    // first, and that wait did not mark the editor busy. Back then asked;
    // Save's own pop closed the question instead of the editor, the guard
    // took that for Discard and popped again: the caller got null.
    testWidgets('back while Save waits for the row: no question, the editor '
        'closes with true', (tester) async {
      final dao = _GatedSnapDao()..seed(_meal());
      final gate = Completer<void>();
      dao.gate = gate;
      Object? result = 'unset';
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
          onResult: (r) => result = r);
      await tester.enterText(find.byKey(const Key('editorCalories')), '520');
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pump();
      await _systemBackBusy(tester);
      expect(find.byKey(_dialog), findsNothing,
          reason: 'a save under way is not asked about');
      expect(find.byType(MealEditorScreen), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(result, isTrue);
      expect(dao.meals.first.analysis['total_calories'], 520);
    });

    testWidgets('back while the write itself runs: no question either',
        (tester) async {
      final dao = _GatedWriteDao()..seed(_meal());
      Object? result = 'unset';
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
          onResult: (r) => result = r);
      await tester.pumpAndSettle(); // the open-time read is done
      await tester.enterText(find.byKey(const Key('editorCalories')), '520');
      await tester.pump();
      final gate = Completer<void>();
      dao.gate = gate;
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pump();
      await _systemBackBusy(tester);
      expect(find.byKey(_dialog), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(result, isTrue);
    });

    // h1213 r3life-1: a clean editor let Back through while its own Save or
    // Delete ran. The write's pop(true) then ran on the popped editor and
    // took the route below it: from Today, the tabs, and the screen went
    // black. A clean editor now waits for the write too.
    testWidgets('a clean editor: back while the unchanged meal is saved '
        'waits for the save; the screen below stays', (tester) async {
      final dao = _GatedWriteDao()..seed(_meal());
      Object? result = 'unset';
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
          onResult: (r) => result = r);
      await tester.pumpAndSettle(); // the open-time read is done
      final gate = Completer<void>();
      dao.gate = gate;
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pump();
      await _backDuringWrite(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(_onTop(tester, find.byType(MealEditorScreen)), isTrue,
          reason: 'Back waits for the save');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byKey(_open), findsOneWidget,
          reason: 'the save closed the editor only');
      expect(result, isTrue);
      expect(dao.updates.map((u) => u.$1), [1], reason: 'the save landed');
    });

    testWidgets('a clean editor: back while the meal is deleted waits for '
        'the delete; the screen below stays', (tester) async {
      final dao = _GatedWriteDao()..seed(_meal());
      Object? result = 'unset';
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
          onResult: (r) => result = r);
      await tester.pumpAndSettle();
      final gate = Completer<void>();
      dao.deleteGate = gate;
      await tester.tap(find.byKey(const Key('deleteMealButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // dialog gone
      await _backDuringWrite(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(_onTop(tester, find.byType(MealEditorScreen)), isTrue,
          reason: 'Back waits for the delete');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byKey(_open), findsOneWidget,
          reason: 'the delete closed the editor only');
      expect(result, isTrue);
      expect(dao.meals, isEmpty);
    });

    // A pop no PopScope holds (a meal reveal's popUntil from a notification
    // tap): the editor is gone when its write finishes, so the write's own
    // pop is dropped, as on a disposed editor.
    testWidgets('a pop past the guard during the delete: the screen below '
        'stays', (tester) async {
      final dao = _GatedWriteDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await tester.pumpAndSettle();
      final gate = Completer<void>();
      dao.deleteGate = gate;
      await tester.tap(find.byKey(const Key('deleteMealButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      Navigator.of(tester.element(find.byType(MealEditorScreen)))
          .popUntil((route) => route.isFirst);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(MealEditorScreen), findsOneWidget,
          reason: 'premise: still mounted for its exit transition');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byKey(_open), findsOneWidget);
      expect(dao.meals, isEmpty);
    });

    // The same for the save: a pop past the guard while the unchanged meal
    // is written, and the save's own pop is dropped.
    testWidgets('a pop past the guard during the save: the screen below '
        'stays', (tester) async {
      final dao = _GatedWriteDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await tester.pumpAndSettle();
      final gate = Completer<void>();
      dao.gate = gate;
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pump();
      Navigator.of(tester.element(find.byType(MealEditorScreen)))
          .popUntil((route) => route.isFirst);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(MealEditorScreen), findsOneWidget,
          reason: 'premise: still mounted for its exit transition');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byKey(_open), findsOneWidget);
      expect(dao.updates.map((u) => u.$1), [1], reason: 'the save landed');
    });

    // And a save that finds the meal changed: its "changed while you
    // edited" would open over the screen below.
    testWidgets('a pop past the guard during a save that conflicts: no '
        'dialog over the screen below', (tester) async {
      final dao = _GatedWriteDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await tester.pumpAndSettle();
      await dao.updateMealAnalysis(
          1, {..._meal().analysis, 'total_calories': 500});
      final gate = Completer<void>();
      dao.gate = gate;
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pump();
      Navigator.of(tester.element(find.byType(MealEditorScreen)))
          .popUntil((route) => route.isFirst);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(MealEditorScreen), findsOneWidget,
          reason: 'premise: still mounted for its exit transition');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editorSaveConflict')), findsNothing);
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byKey(_open), findsOneWidget);
      expect(dao.byId(1).analysis['total_calories'], 500,
          reason: 'the newer meal is left alone');
    });

    // And a photo typed in by hand that a scan logged meanwhile: its
    // "already logged" pop would take the screen below.
    testWidgets('a pop past the guard during a photo save that finds the '
        'photo logged: the screen below stays', (tester) async {
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      final dao = _GatedWriteDao()
        ..seed(Meal(
          id: 7,
          date: '2026-07-24',
          time: '12:00 PM',
          timestamp: '2026-07-24T12:00:00.000',
          source: 'app_watch',
          imageHash: md5.convert(bytes).toString(),
          analysis: const {'is_food': true, 'total_calories': 500},
        ));
      await _push(
          tester,
          MealEditorScreen(
              dao: dao,
              fromPhoto:
                  IntakePhoto(bytes, 'asset-7', 'IMG_7.JPG', deliberate: true),
              now: _clock));
      await tester.enterText(
          find.byKey(const Key('editorDescription')), 'Noodles');
      await tester.enterText(find.byKey(const Key('editorCalories')), '321');
      final gate = Completer<void>();
      dao.insertGate = gate;
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pump();
      Navigator.of(tester.element(find.byType(MealEditorScreen)))
          .popUntil((route) => route.isFirst);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(MealEditorScreen), findsOneWidget,
          reason: 'premise: still mounted for its exit transition');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byKey(_open), findsOneWidget);
      expect(dao.meals.single.analysis['total_calories'], 500);
    });

    // h3-life review: after "changed while you edited" the editor reads
    // the meal again, and no write holds Back then. A clean editor let go
    // during that read, for a meal deleted meanwhile, popped once more and
    // took the screen below.
    testWidgets('a clean editor: back during the re-read after a save '
        'conflict, the meal deleted meanwhile: the screen below stays',
        (tester) async {
      final dao = _GatedWriteDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await tester.pumpAndSettle();
      // Another writer changes the meal: the unchanged form's save is a
      // conflict.
      await dao.updateMealAnalysis(
          1, {..._meal().analysis, 'total_calories': 500});
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editorSaveConflict')), findsOneWidget);
      final gate = Completer<void>();
      dao.snapshotGate = gate;
      await tester.tap(find.byKey(const Key('editorSaveConflictOk')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // dialog gone
      await _backDuringWrite(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(MealEditorScreen), findsOneWidget,
          reason: 'premise: still mounted for its exit transition');
      expect(_onTop(tester, find.byType(MealEditorScreen)), isFalse,
          reason: 'premise: Back let the clean editor go');
      await dao.deleteMeal(1);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byKey(_open), findsOneWidget,
          reason: 'the re-read popped nothing more');
    });

    // The same after an answer's write found the meal changed (Use my
    // numbers here; a restaurant answer and a note's fix take the same
    // path): nothing holds Back while that write and its re-read run.
    testWidgets('a clean editor: back during Use my numbers, the meal '
        'deleted meanwhile: the screen below stays', (tester) async {
      final dao = _GatedWriteDao()
        ..seed(foodMeal(
          id: 2,
          date: '2026-07-22',
          source: MealSource.appManual,
          items: [foodItem('Oatmeal (~250 g)', 350, p: 12, c: 50, f: 14)],
        ))
        ..seed(foodMeal(
          id: 1,
          date: '2026-07-24',
          items: [foodItem('Oatmeal (~260 g)', 300, p: 10, c: 45, f: 8)],
        ));
      final usual = await makeUsualFoods(dao, clock: _clock);
      await _push(
          tester,
          MealEditorScreen(
              dao: dao, meal: dao.byId(1), now: _clock, usual: usual));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('usualOfferCard')), findsOneWidget);
      final gate = Completer<void>();
      dao.beforeCompareAndSet = (id) async {
        await gate.future;
        await dao.deleteMeal(id); // deleted elsewhere meanwhile
      };
      await tester.tap(find.byKey(const Key('usualUseMine')));
      await tester.pump();
      await _backDuringWrite(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(MealEditorScreen), findsOneWidget,
          reason: 'premise: still mounted for its exit transition');
      expect(_onTop(tester, find.byType(MealEditorScreen)), isFalse,
          reason: 'premise: Back let the clean editor go');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byKey(_open), findsOneWidget,
          reason: 'the re-read popped nothing more');
      expect(dao.meals.where((m) => m.id == 1), isEmpty);
    });

    // Only the description typed in a new meal: no number changed, so no
    // other listener rebuilt the form, and back left without asking.
    testWidgets('a new meal with only a description typed asks',
        (tester) async {
      await _push(tester, MealEditorScreen(dao: FakeDao(), now: _clock));
      await tester.enterText(
          find.byKey(const Key('editorDescription')), 'Pho with brisket');
      await tester.pump();
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
    });

    testWidgets('Save with an edit still closes the editor, no question',
        (tester) async {
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await tester.enterText(find.byKey(const Key('editorCalories')), '520');
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(dao.meals.first.analysis['total_calories'], 520);
    });

    testWidgets('Delete still closes the editor, no question',
        (tester) async {
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock));
      await tester.enterText(find.byKey(const Key('editorCalories')), '520');
      await tester.pump();
      await tester.tap(find.byKey(const Key('deleteMealButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(dao.meals, isEmpty);
    });

    // PopScope(canPop: false) switches the iOS edge swipe off. It is held
    // only while something is unsaved, so a clean editor still swipes back.
    testWidgets('iOS: a clean editor still swipes back; an edited one asks '
        'from the back button', (tester) async {
      final ios = ThemeData(platform: TargetPlatform.iOS);
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
          theme: ios);
      await tester.dragFrom(const Offset(4, 600), const Offset(900, 0));
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing,
          reason: 'the swipe-back works on a clean editor');

      await tester.tap(find.byKey(_open));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('editorCalories')), '520');
      await tester.pump();
      await tester.dragFrom(const Offset(4, 600), const Offset(900, 0));
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsOneWidget,
          reason: 'a swipe never drops an edit');
      expect(find.byKey(_dialog), findsNothing);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsOneWidget);
    });
  });

  group('Fix meals', () {
    testWidgets('a typed request asks; an empty field leaves at once',
        (tester) async {
      final executor = FakeExecutor();
      await _push(tester,
          FixMealScreen(executor: executor, settings: FakeSettings()));
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(FixMealScreen), findsNothing);

      await tester.tap(find.byKey(_open));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('fixMealField')), 'the latte was oat milk');
      await tester.pump();
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_keep));
      await tester.pumpAndSettle();
      expect(find.text('the latte was oat milk'), findsOneWidget);

      await _systemBack(tester);
      await tester.tap(find.byKey(_discard));
      await tester.pumpAndSettle();
      expect(find.byType(FixMealScreen), findsNothing);
      expect(executor.handledTexts, isEmpty, reason: 'nothing was sent');
    });

    // The request is on its way: nothing typed is lost by leaving, and the
    // answer can take a server's 20 s. Back leaves, as before the guard.
    testWidgets('while a request is sending, back leaves at once',
        (tester) async {
      final reply = Completer<List<NlReply>>();
      final executor = _SlowExecutor(reply.future);
      await _push(tester,
          FixMealScreen(executor: executor, settings: FakeSettings()));
      await tester.enterText(
          find.byKey(const Key('fixMealField')), 'the latte was oat milk');
      await tester.pump(); // the button waits for words
      await tester.tap(find.byKey(const Key('fixMealSend')));
      await tester.pump();
      expect(executor.handledTexts, ['the latte was oat milk']);
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(FixMealScreen), findsNothing);
      reply.complete(const [NlReply('✏️ Corrected.', applied: true)]);
      await tester.pumpAndSettle();
    });

    // Android QA Q3: the fix still landed after Back, but the Log sheet
    // reloaded Today as the screen closed, before it landed, so Today
    // showed the old totals until a tab switch. It reloads again when a
    // request left that way has changed a meal.
    for (final (applied, reloads) in const [(true, 2), (false, 1)]) {
      testWidgets('a request left with Back ${applied ? 'reloads Today again '
          'when its fix lands' : 'that changed nothing reloads nothing more'}',
          (tester) async {
        tester.view.physicalSize = const Size(1200, 2600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final reply = Completer<List<NlReply>>();
        final services =
            makeServices(executor: _SlowExecutor(reply.future));
        var reloaded = 0;
        await tester.pumpWidget(MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  key: _open,
                  // As the Today FAB opens it: the meals signal on close.
                  onPressed: () => openAddFlow(context, services,
                      onChanged: () async => reloaded++),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ));
        await tester.tap(find.byKey(_open));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('addFixMeal')));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('fixMealField')), 'the latte was oat milk');
        await tester.pump(); // the button waits for words
        await tester.tap(find.byKey(const Key('fixMealSend')));
        await tester.pump();
        await _systemBack(tester);
        expect(find.byType(FixMealScreen), findsNothing);
        expect(reloaded, 1, reason: 'reloaded as the screen closed');

        reply.complete([
          applied
              ? const NlReply('✏️ Corrected.', applied: true)
              : const NlReply('❌ Could not reach the AI. Try again.'),
        ]);
        await tester.pumpAndSettle();
        expect(reloaded, reloads);
      });
    }

    // The same, for a reply that lands while the screen is still sliding
    // out: Back completes the push at once (Today reloads then), but the
    // screen stays mounted through its exit transition: 450 ms with the
    // app's Android one (the predictive-back builder, which slides and
    // fades the page out for a Back that is not a gesture), 500 ms with
    // the iOS Cupertino one. Such a reply was presented over Today (its
    // snackbar, a staged delete's question) and never reloaded it.
    for (final staged in [false, true]) {
      testWidgets('a ${staged ? 'staged delete' : 'fix'} landing during the '
          'exit transition ${staged ? 'asks nothing over Today' : 'reloads '
          'Today, with no snackbar over it'}', (tester) async {
        tester.view.physicalSize = const Size(1200, 2600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final reply = Completer<List<NlReply>>();
        final executor = _SlowExecutor(reply.future);
        final services = makeServices(executor: executor);
        var reloaded = 0;
        await tester.pumpWidget(MaterialApp(
          // The app's own page transitions, each platform's.
          theme: AppTheme.build(Brightness.light, cjk: false),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  key: _open,
                  onPressed: () => openAddFlow(context, services,
                      onChanged: () async => reloaded++),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ));
        await tester.tap(find.byKey(_open));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('addFixMeal')));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('fixMealField')), 'the latte was oat milk');
        await tester.pump(); // the button waits for words
        await tester.tap(find.byKey(const Key('fixMealSend')));
        await tester.pump();
        // Back, and one frame of the exit transition only.
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.byType(FixMealScreen), findsOneWidget,
            reason: 'still mounted, sliding out');
        expect(reloaded, 1, reason: 'reloaded as Back completed the push');

        reply.complete([
          staged
              ? const NlReply('Delete Latte?',
                  needsDeleteConfirmation: true,
                  pendingDeleteIds: [1],
                  pendingDeleteLabels: ['Latte'])
              : const NlReply('✏️ Corrected.', applied: true),
        ]);
        await tester.pump();
        expect(reloaded, staged ? 1 : 2);
        await tester.pumpAndSettle();
        expect(find.byType(FixMealScreen), findsNothing);
        expect(reloaded, staged ? 1 : 2);
        expect(find.text('✏️ Corrected.'), findsNothing);
        expect(find.byKey(const Key('nlDeleteConfirm')), findsNothing);
        expect(executor.confirmedDeletes, isEmpty);
      },
          variant: TargetPlatformVariant(
              const {TargetPlatform.android, TargetPlatform.iOS}));
    }

    testWidgets('an applied request clears the field: back leaves at once',
        (tester) async {
      final executor = FakeExecutor()
        ..nextReplies = const [NlReply('✏️ Corrected.', applied: true)];
      await _push(tester,
          FixMealScreen(executor: executor, settings: FakeSettings()));
      await tester.enterText(
          find.byKey(const Key('fixMealField')), 'the latte was oat milk');
      await tester.pump(); // the button waits for words
      await tester.tap(find.byKey(const Key('fixMealSend')));
      await tester.pumpAndSettle();
      expect(executor.handledTexts, ['the latte was oat milk']);
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(FixMealScreen), findsNothing);
    });
  });

  group('Describe a meal', () {
    testWidgets('typed text asks; an empty field leaves at once',
        (tester) async {
      final executor = FakeExecutor();
      await _push(tester, describePage(executor: executor));
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(AddTextScreen), findsNothing);

      await tester.tap(find.byKey(_open));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('addTextField')), 'two eggs and toast');
      await tester.pump();
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_keep));
      await tester.pumpAndSettle();
      expect(find.text('two eggs and toast'), findsOneWidget);
      await _systemBack(tester);
      await tester.tap(find.byKey(_discard));
      await tester.pumpAndSettle();
      expect(find.byType(AddTextScreen), findsNothing);
      expect(executor.describedTexts, isEmpty);
    });

    testWidgets('sent text is not lost: the page closes, no question',
        (tester) async {
      final executor = FakeExecutor();
      await _push(tester, describePage(executor: executor));
      await tester.enterText(
          find.byKey(const Key('addTextField')), 'two eggs and toast');
      await tester.tap(find.byKey(const Key('addTextSend')));
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(AddTextScreen), findsNothing);
      expect(find.byKey(_open), findsOneWidget);
      expect(executor.describedTexts, ['two eggs and toast']);
    });
  });

  group('Body log sheet', () {
    final clock = DateTime(2026, 8, 2, 10);

    Future<T> openSheet<T extends FakeDao>(WidgetTester tester,
        {T? dao}) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      dao ??= FakeDao() as T;
      // The app's theme: its sheets show a drag handle.
      await tester.pumpWidget(MaterialApp(
          theme: AppTheme.build(Brightness.light, cjk: false),
          home: BodyScreen(dao: dao, clock: () => clock)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('logBodyButton')));
      await tester.pumpAndSettle();
      return dao;
    }

    testWidgets('back with a typed weight asks; Keep keeps it, Discard drops '
        'it', (tester) async {
      final dao = await openSheet(tester);
      await tester.enterText(find.byKey(const Key('bodyWeightField')), '72.5');
      await tester.pump();

      await _systemBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_keep));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsOneWidget,
          reason: 'the sheet is still open');
      expect(find.text('72.5'), findsOneWidget);

      await _systemBack(tester);
      await tester.tap(find.byKey(_discard));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
      expect(dao.weightsByDate, isEmpty);
    });

    testWidgets('a tap outside the sheet asks too', (tester) async {
      await openSheet(tester);
      await tester.enterText(find.byKey(const Key('bodyWaistField')), '83');
      await tester.pump();
      await tester.tapAt(const Offset(400, 20));
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_keep));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsOneWidget);
    });

    // Review 2026-11-13 (HIGH): Material's handle and drag-to-dismiss pop
    // the sheet with Navigator.pop, past the question: 72.5 typed, a fling
    // down, and the sheet was gone with nothing saved.
    Future<void> flingHandle(WidgetTester tester) async {
      final handle = tester.getRect(find.byKey(const Key('sheetDragHandle')));
      await tester.flingFrom(handle.center, const Offset(0, 600), 3000);
      await tester.pumpAndSettle();
    }

    testWidgets('a fling down on the handle asks too', (tester) async {
      final dao = await openSheet(tester);
      await tester.enterText(find.byKey(const Key('bodyWeightField')), '72.5');
      await tester.pump();
      await flingHandle(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_keep));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsOneWidget);
      expect(find.text('72.5'), findsOneWidget);

      await flingHandle(tester);
      await tester.tap(find.byKey(_discard));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
      expect(dao.weightsByDate, isEmpty);
    });

    testWidgets('a clean sheet: a fling down on the handle closes it',
        (tester) async {
      await openSheet(tester);
      await flingHandle(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
    });

    testWidgets('a short nudge on the handle does nothing', (tester) async {
      await openSheet(tester);
      final handle = tester.getRect(find.byKey(const Key('sheetDragHandle')));
      await tester.dragFrom(handle.center, const Offset(0, 8));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsOneWidget);
    });

    testWidgets("the handle's screen-reader Dismiss asks too", (tester) async {
      final handle = tester.ensureSemantics();
      await openSheet(tester);
      // The handle's own: the area around the sheet says Dismiss as well.
      final dismiss = find.semantics.byPredicate((n) =>
          n.label == 'Dismiss' &&
          n.id ==
              tester.getSemantics(find.byKey(const Key('sheetDragHandle'))).id &&
          n.getSemanticsData().hasAction(SemanticsAction.tap));
      expect(dismiss, findsOne);
      await tester.enterText(find.byKey(const Key('bodyHipField')), '95');
      await tester.pump();
      tester.semantics.tap(dismiss);
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_discard));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);

      // Clean: it just closes.
      await tester.tap(find.byKey(const Key('logBodyButton')));
      await tester.pumpAndSettle();
      tester.semantics.tap(dismiss);
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
      handle.dispose();
    });

    testWidgets('an untouched sheet closes at once', (tester) async {
      await openSheet(tester);
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
    });

    testWidgets('back while the weight is being saved: no question, the '
        'sheet closes saved', (tester) async {
      final dao = await openSheet(tester, dao: _GatedBodyDao());
      await tester.enterText(find.byKey(const Key('bodyWeightField')), '72.5');
      await tester.pump();
      final gate = Completer<void>();
      dao.saveGate = gate;
      await tester.tap(find.byKey(const Key('bodySheetSave')));
      await tester.pump();
      await _systemBackBusy(tester);
      expect(find.byKey(_dialog), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
      expect(dao.weightsByDate['2026-08-02']?.kg, 72.5);
    });

    // Review 2026-11-13: a delete did not mark the sheet busy. Back during
    // it asked; the delete's own pop closed the question instead of the
    // sheet, which stayed on the deleted day, and Save then wrote the
    // deleted weight back.
    testWidgets('back while the day is being deleted: no question, the sheet '
        'closes, nothing comes back', (tester) async {
      final dao = _GatedBodyDao();
      dao.weightsByDate['2026-08-02'] =
          const WeightEntry('2026-08-02', 72.5, source: 'manual');
      await openSheet(tester, dao: dao);
      await tester.enterText(find.byKey(const Key('bodyWaistField')), '83');
      await tester.pump();
      final gate = Completer<void>();
      dao.deleteGate = gate;
      await tester.tap(find.byKey(const Key('bodySheetDelete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDeleteBodyDay')));
      await tester.pump();
      await _systemBackBusy(tester);
      expect(find.byKey(_dialog), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byKey(const Key('bodySheetSave')), findsNothing,
          reason: 'the sheet closed with the delete');
      expect(dao.weightsByDate, isEmpty);
      expect(dao.measurementsByDate, isEmpty);
    });

    // h1213 r3life-1, the sheet's twin: Back closed the sheet during its
    // write, and the write's own pop then took the page under it. An
    // unchanged day writes nothing now, so a weight is typed first.
    _GatedBodyDao loggedDay() => _GatedBodyDao()
      ..weightsByDate['2026-08-02'] =
          const WeightEntry('2026-08-02', 72.5, source: 'manual');

    testWidgets('an unchanged day: Save writes nothing and closes the sheet '
        'only', (tester) async {
      final dao = await openSheet(tester, dao: loggedDay());
      await tester.tap(find.byKey(const Key('bodySheetSave')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
      expect(find.byKey(const Key('logBodyButton')), findsOneWidget);
      expect(dao.savedWeights, isEmpty);
      expect(dao.weightsByDate['2026-08-02']!.kg, 72.5);
    });

    testWidgets('back while a day is saved waits for the save; the page stays',
        (tester) async {
      final dao = await openSheet(tester, dao: loggedDay());
      await tester.enterText(find.byKey(const Key('bodyWeightField')), '72.4');
      await tester.pump();
      final gate = Completer<void>();
      dao.saveGate = gate;
      await tester.tap(find.byKey(const Key('bodySheetSave')));
      await tester.pump();
      await _backDuringWrite(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(_onTop(tester, find.byKey(const Key('bodyWeightField'))), isTrue,
          reason: 'Back waits for the save');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
      expect(find.byKey(const Key('logBodyButton')), findsOneWidget,
          reason: 'the save closed the sheet only');
      expect(dao.savedWeights, [('2026-08-02', 72.4)]);
    });

    testWidgets('a clean day: back while it is deleted waits for the '
        'delete; the page stays', (tester) async {
      final dao = await openSheet(tester, dao: loggedDay());
      final gate = Completer<void>();
      dao.deleteGate = gate;
      await tester.tap(find.byKey(const Key('bodySheetDelete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDeleteBodyDay')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // dialog gone
      await _backDuringWrite(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(_onTop(tester, find.byKey(const Key('bodyWeightField'))), isTrue,
          reason: 'Back waits for the delete');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
      expect(find.byKey(const Key('logBodyButton')), findsOneWidget,
          reason: 'the delete closed the sheet only');
      expect(dao.weightsByDate, isEmpty);
    });

    // A pop no PopScope holds: the sheet is gone when its write finishes,
    // so the write's own pop is dropped, as on a disposed sheet.
    testWidgets('a pop past the guard during the save: the page stays',
        (tester) async {
      final dao = await openSheet(tester, dao: loggedDay());
      await tester.enterText(find.byKey(const Key('bodyWeightField')), '72.4');
      await tester.pump();
      final gate = Completer<void>();
      dao.saveGate = gate;
      await tester.tap(find.byKey(const Key('bodySheetSave')));
      await tester.pump();
      Navigator.of(tester.element(find.byKey(const Key('bodyWeightField'))))
          .pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const Key('bodyWeightField')), findsOneWidget,
          reason: 'premise: still mounted for its exit transition');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
      expect(find.byKey(const Key('logBodyButton')), findsOneWidget);
      expect(dao.savedWeights, [('2026-08-02', 72.4)]);
    });

    testWidgets('a pop past the guard during the delete: the page stays',
        (tester) async {
      final dao = await openSheet(tester, dao: loggedDay());
      final gate = Completer<void>();
      dao.deleteGate = gate;
      await tester.tap(find.byKey(const Key('bodySheetDelete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDeleteBodyDay')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // dialog gone
      Navigator.of(tester.element(find.byKey(const Key('bodyWeightField'))))
          .pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const Key('bodyWeightField')), findsOneWidget,
          reason: 'premise: still mounted for its exit transition');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
      expect(find.byKey(const Key('logBodyButton')), findsOneWidget);
      expect(dao.weightsByDate, isEmpty);
    });

    testWidgets('Save with a typed weight closes it, no question',
        (tester) async {
      final dao = await openSheet(tester);
      await tester.enterText(find.byKey(const Key('bodyWeightField')), '72.5');
      await tester.tap(find.byKey(const Key('bodySheetSave')));
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
      expect(dao.weightsByDate['2026-08-02']?.kg, 72.5);
    });
  });

  // Owner decision 6 (2026-11-20): Android pages move with the predictive
  // back gesture (the app theme's PredictiveBackPageTransitionsBuilder and
  // android:enableOnBackInvokedCallback). A held pop turns the preview
  // off, and the gesture's end reaches the guard as a system back, so
  // every screen above still asks before it drops what was typed. A clean
  // screen follows the finger and closes.
  group('Android predictive back', () {
    final android = TargetPlatformVariant.only(TargetPlatform.android);
    ThemeData appTheme() => AppTheme.build(Brightness.light);

    testWidgets('Edit meal, untouched: the gesture shows the page underneath '
        'and closes it, no question', (tester) async {
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
          theme: appTheme());
      await backGestureStart(tester);
      await backGestureProgress(tester, 0.35);
      expect(predictiveBackTransition, findsWidgets);
      expect(tester.getTopLeft(find.byType(MealEditorScreen)).dx,
          greaterThan(0));
      await backGestureCommit(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byKey(_open), findsOneWidget);
    }, variant: android);

    testWidgets('Edit meal, edited: no preview, the gesture\'s end asks; '
        'Keep editing keeps the typing, Discard leaves without saving',
        (tester) async {
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
          theme: appTheme());
      await tester.enterText(find.byKey(const Key('editorCalories')), '600');
      await tester.pump();

      await backGestureStart(tester);
      await backGestureProgress(tester, 0.35);
      expect(predictiveBackTransition, findsNothing,
          reason: 'a held pop shows no preview');
      expect(tester.getTopLeft(find.byType(MealEditorScreen)).dx, 0);
      await backGestureCommit(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_keep));
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsOneWidget);
      expect(find.text('600'), findsOneWidget);

      await predictiveBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_discard));
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(dao.meals.first.analysis['total_calories'], 450,
          reason: 'nothing saved');
    }, variant: android);

    testWidgets('a gesture let go early asks nothing and keeps the typing',
        (tester) async {
      final dao = FakeDao()..seed(_meal());
      await _push(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first, now: _clock),
          theme: appTheme());
      await tester.enterText(
          find.byKey(const Key('editorDescription')), 'Chicken salad, no dressing');
      await tester.pump();
      await backGestureStart(tester);
      await backGestureProgress(tester, 0.2);
      await backGestureCancel(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byType(MealEditorScreen), findsOneWidget);
      expect(find.text('Chicken salad, no dressing'), findsOneWidget);
    }, variant: android);

    testWidgets('manual entry: typed numbers ask', (tester) async {
      final dao = FakeDao();
      await _push(tester, MealEditorScreen(dao: dao, now: _clock),
          theme: appTheme());
      await tester.enterText(find.byKey(const Key('editorCalories')), '320');
      await tester.pump();
      await predictiveBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_discard));
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(dao.meals, isEmpty);
    }, variant: android);

    testWidgets('Fix meals: an empty field follows the gesture out; a typed '
        'request asks', (tester) async {
      final executor = FakeExecutor();
      await _push(tester,
          FixMealScreen(executor: executor, settings: FakeSettings()),
          theme: appTheme());
      await backGestureStart(tester);
      await backGestureProgress(tester, 0.35);
      expect(predictiveBackTransition, findsWidgets);
      await backGestureCommit(tester);
      expect(find.byType(FixMealScreen), findsNothing);

      await tester.tap(find.byKey(_open));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('fixMealField')), 'the latte was oat milk');
      await tester.pump();
      await predictiveBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_keep));
      await tester.pumpAndSettle();
      expect(find.text('the latte was oat milk'), findsOneWidget);
      expect(executor.handledTexts, isEmpty, reason: 'nothing was sent');
    }, variant: android);

    testWidgets('Describe a meal: typed text asks', (tester) async {
      final executor = FakeExecutor();
      await _push(tester, describePage(executor: executor),
          theme: appTheme());
      await tester.enterText(
          find.byKey(const Key('addTextField')), 'two eggs and toast');
      await tester.pump();
      await predictiveBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_discard));
      await tester.pumpAndSettle();
      expect(find.byType(AddTextScreen), findsNothing);
      expect(executor.describedTexts, isEmpty);
    }, variant: android);

    testWidgets('the Body log sheet: a typed weight asks; an untouched sheet '
        'closes', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final dao = FakeDao();
      await tester.pumpWidget(MaterialApp(
          theme: appTheme(),
          home: BodyScreen(dao: dao, clock: () => DateTime(2026, 8, 2, 10))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('logBodyButton')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('bodyWeightField')), '72.5');
      await tester.pump();

      await predictiveBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      await tester.tap(find.byKey(_keep));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsOneWidget);
      expect(find.text('72.5'), findsOneWidget);

      await predictiveBack(tester);
      await tester.tap(find.byKey(_discard));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodySheetSave')), findsNothing);
      expect(dao.weightsByDate, isEmpty);

      await tester.tap(find.byKey(const Key('logBodyButton')));
      await tester.pumpAndSettle();
      await predictiveBack(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.byKey(const Key('bodySheetSave')), findsNothing,
          reason: 'an untouched sheet closes at once');
    }, variant: android);
  });

  group('DiscardChangesGuard', () {
    Future<BuildContext> pushGuarded(WidgetTester tester,
        {void Function(Object?)? onResult}) async {
      late BuildContext screen;
      await _push(
          tester,
          DiscardChangesGuard(
            dirty: true,
            child: Builder(builder: (context) {
              screen = context;
              return const Scaffold(body: Text('guarded'));
            }),
          ),
          onResult: onResult);
      return screen;
    }

    // Two pops reaching the guard before the question is up (a back
    // gesture and another pop in the same frame) ask once.
    testWidgets('one question at a time', (tester) async {
      await pushGuarded(tester);
      final scope = tester.widget<PopScope<Object?>>(find.byWidgetPredicate(
          (w) => w is PopScope<Object?> && !w.canPop));
      scope.onPopInvokedWithResult!(false, null);
      scope.onPopInvokedWithResult!(false, null);
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsOneWidget);
    });

    // Discard pops the guarded screen only while it is the screen on top:
    // a route that came up meanwhile is not popped in its place.
    testWidgets('Discard pops nothing once another route is on top',
        (tester) async {
      final screen = await pushGuarded(tester);
      await _systemBack(tester);
      final dialog = tester.element(find.byKey(_dialog));
      Navigator.of(dialog).pop(DiscardAnswer.discard);
      Navigator.of(screen).push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('on top'))));
      await tester.pumpAndSettle();
      expect(find.text('on top'), findsOneWidget);
      expect(find.text('guarded', skipOffstage: false), findsOneWidget);
    });

    // A screen that pops itself while its question is open (a save that
    // finished) closes the question with its result; the guard hands that
    // result on, so the screen closes and its caller gets it.
    testWidgets("a screen's own pop during the question reaches its caller",
        (tester) async {
      Object? result = 'unset';
      final screen = await pushGuarded(tester, onResult: (r) => result = r);
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsOneWidget);
      Navigator.of(screen).pop(true);
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
      expect(find.text('guarded'), findsNothing);
      expect(result, isTrue);
    });

    // A clean screen leaves at once, except while its own Save or Delete
    // runs: the screen closes itself when that finishes (h1213 r3life-1).
    testWidgets('clean: back is held while busy, and pops at once once not',
        (tester) async {
      final busy = ValueNotifier<bool>(true);
      addTearDown(busy.dispose);
      await _push(
          tester,
          ValueListenableBuilder<bool>(
            valueListenable: busy,
            builder: (_, b, _) => DiscardChangesGuard(
                dirty: false,
                busy: b,
                child: const Scaffold(body: Text('guarded'))),
          ));
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.text('guarded'), findsOneWidget);
      busy.value = false;
      await tester.pump();
      await _systemBack(tester);
      expect(find.byKey(_dialog), findsNothing);
      expect(find.text('guarded'), findsNothing);
      expect(find.byKey(_open), findsOneWidget);
    });

    testWidgets('Keep editing and a tap outside both stay', (tester) async {
      await pushGuarded(tester);
      await _systemBack(tester);
      await tester.tap(find.byKey(_keep));
      await tester.pumpAndSettle();
      expect(find.text('guarded'), findsOneWidget);
      await _systemBack(tester);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
      expect(find.text('guarded'), findsOneWidget);
    });
  });

  // The dietary profile is saved as it is typed (settings.update on every
  // change), so there is nothing to discard and back never asks.
  testWidgets('Dietary profile: saved as typed, so back leaves at once',
      (tester) async {
    final settings = FakeSettings();
    await _push(tester, ProfileSettingsPage(settings: settings));
    await tester.enterText(
        find.byKey(const Key('dietaryProfileField')), 'vegetarian');
    await tester.pump();
    await _systemBack(tester);
    expect(find.byKey(_dialog), findsNothing);
    expect(find.byType(ProfileSettingsPage), findsNothing);
    expect(settings.dietaryProfile, 'vegetarian');
  });
}

class _SlowExecutor extends FakeExecutor {
  _SlowExecutor(this._reply);
  final Future<List<NlReply>> _reply;

  @override
  Future<List<NlReply>> handleText(String userText) {
    handledTexts.add(userText);
    return _reply;
  }
}

/// The open-time read of the row waits for [gate].
class _GatedSnapDao extends FakeDao {
  Completer<void>? gate;

  @override
  Future<MealSnapshot?> mealSnapshot(int mealId) async {
    final g = gate;
    if (g != null) await g.future;
    return super.mealSnapshot(mealId);
  }
}

/// The save's compare-and-set write waits for [gate], a delete for
/// [deleteGate].
class _GatedWriteDao extends FakeDao {
  Completer<void>? gate;
  Completer<void>? deleteGate;

  /// Every meal read waits for this while it is set.
  Completer<void>? snapshotGate;

  /// A new meal's save waits for this while it is set.
  Completer<void>? insertGate;

  @override
  Future<MealSaveResult> saveMealWithOutcome(Meal meal,
      {IngestionStatus? markStatus, String? ownerStamp}) async {
    final g = insertGate;
    if (g != null) await g.future;
    return super.saveMealWithOutcome(meal,
        markStatus: markStatus, ownerStamp: ownerStamp);
  }

  @override
  Future<MealSnapshot?> mealSnapshot(int mealId) async {
    final g = snapshotGate;
    if (g != null) await g.future;
    return super.mealSnapshot(mealId);
  }

  @override
  Future<void> deleteMeal(int mealId) async {
    final g = deleteGate;
    if (g != null) await g.future;
    return super.deleteMeal(mealId);
  }

  @override
  Future<bool> updateMealFieldsIfUnchanged(int mealId,
      {required String expectedRaw,
      Map<String, dynamic>? analysis,
      String? date,
      String? time}) async {
    final g = gate;
    if (g != null) await g.future;
    return super.updateMealFieldsIfUnchanged(mealId,
        expectedRaw: expectedRaw, analysis: analysis, date: date, time: time);
  }
}

/// The Body sheet's weight write and delete wait for their gates.
class _GatedBodyDao extends FakeDao {
  Completer<void>? saveGate;
  Completer<void>? deleteGate;

  @override
  Future<void> saveBodyWeight(String date, double kg,
      {String source = 'nl'}) async {
    final g = saveGate;
    if (g != null) await g.future;
    return super.saveBodyWeight(date, kg, source: source);
  }

  @override
  Future<void> deleteBodyWeight(String date) async {
    final g = deleteGate;
    if (g != null) await g.future;
    return super.deleteBodyWeight(date);
  }
}

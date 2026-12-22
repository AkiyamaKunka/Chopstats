// Describe-a-meal screen: text → estimate → PREVIEW in the editor → save.
// The preview step is the point: a text estimate is a guess about a meal the
// model never saw, so nothing may reach the log unreviewed.
import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/describe_draft.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// The kept words (services/describe_draft.dart), in memory.
class _Draft implements DescribeDraft {
  _Draft([this.kept]);
  String? kept;
  String? day;

  /// Holds a read until it completes.
  Completer<void>? slowRead;

  @override
  Future<String?> read() async => (await words())?.text;

  @override
  Future<({String text, String? day})?> words() async {
    await slowRead?.future;
    final text = kept;
    return text == null ? null : (text: text, day: day);
  }

  @override
  Future<void> keep(String text, {String? day}) async {
    kept = text.trim().isEmpty ? null : text;
    this.day = day;
  }

  @override
  Future<void> delete() async => kept = null;
}

void main() {
  late FakeDao dao;
  late FakeExecutor executor;

  setUp(() {
    dao = FakeDao();
    executor = FakeExecutor();
  });

  Widget host() =>
      MaterialApp(home: AddTextScreen(
          executor: executor, dao: dao, settings: FakeSettings()));

  testWidgets('estimate opens the editor prefilled; save inserts the meal',
      (tester) async {
    await tester.pumpWidget(host());
    await tester.enterText(
        find.byKey(const Key('addTextField')), '  beef noodle soup  ');
    await tester.tap(find.byKey(const Key('addTextSend')));
    await tester.pumpAndSettle();

    // Trimmed text reached the describe path…
    expect(executor.describedTexts.single, 'beef noodle soup');
    // …and the editor opened with the estimate, having saved NOTHING yet.
    expect(find.byKey(const Key('editorCalories')), findsOneWidget);
    expect(dao.saved, isEmpty, reason: 'preview must not persist');
    expect(find.text('650'), findsOneWidget); // prefilled total

    await tester.tap(find.byKey(const Key('saveMealButton')));
    await tester.pumpAndSettle();

    expect(dao.saved, hasLength(1));
    final meal = dao.saved.single;
    expect(meal.source, 'manual_text'); // server parity, spec §4.6
    expect(meal.imageHash, isEmpty); // text meals carry no photo identity
    expect(meal.analysis['total_calories'], 650);
    expect(meal.analysis['meal_description'], 'Beef noodle soup');
    expect(dao.fieldUpdates, isEmpty, reason: 'insert, never an in-place edit');
  });

  testWidgets('the user can correct the estimate before it is saved',
      (tester) async {
    await tester.pumpWidget(host());
    await tester.enterText(find.byKey(const Key('addTextField')), 'noodles');
    await tester.tap(find.byKey(const Key('addTextSend')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('editorCalories')), '520');
    await tester.tap(find.byKey(const Key('saveMealButton')));
    await tester.pumpAndSettle();

    expect(dao.saved.single.analysis['total_calories'], 520);
  });

  testWidgets('a failed estimate shows the reason and opens no editor',
      (tester) async {
    executor.nextDescribe =
        const DescribeOutcome(error: "🚫 I couldn't detect food in that.");
    await tester.pumpWidget(host());
    await tester.enterText(find.byKey(const Key('addTextField')), 'a rock');
    await tester.tap(find.byKey(const Key('addTextSend')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('addTextError')), findsOneWidget);
    expect(find.byKey(const Key('editorCalories')), findsNothing);
    expect(dao.saved, isEmpty);
  });

  testWidgets('empty input never calls the model', (tester) async {
    await tester.pumpWidget(host());
    await tester.tap(find.byKey(const Key('addTextSend')));
    await tester.pumpAndSettle();
    expect(executor.describedTexts, isEmpty);
  });

  testWidgets('the primary button stays reachable with the keyboard up AND a '
      'long error (small phone)', (tester) async {
    // The old fixed Column pushed the button off-screen, where Flutter does
    // not even hit-test it: the user could neither retry nor read the error.
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: 336); // keyboard
    addTearDown(tester.view.reset);

    executor.nextDescribe = const DescribeOutcome(
        error: '⏸️ Gemini is paused right now.\n\n'
            'Gemini daily free-tier quota is paused until 3:00 PM.\n\n'
            'Text corrections and manual meal parsing need Gemini too, so I '
            'did not send this request.');
    await tester.pumpWidget(host());
    await tester.enterText(find.byKey(const Key('addTextField')), 'eggs');
    await tester.tap(find.byKey(const Key('addTextSend')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: 'no RenderFlex overflow');
    expect(find.byKey(const Key('addTextError')), findsOneWidget);
    // Scroll the page (not the field's own scroller) and tap the button —
    // proof it is reachable at all, which the fixed Column made impossible.
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addTextSend')));
    await tester.pumpAndSettle();
    expect(executor.describedTexts, hasLength(2));
  });

  testWidgets('a compound description warns that only the first meal is shown',
      (tester) async {
    executor.nextDescribe = const DescribeOutcome(
      analysis: {'is_food': true, 'total_calories': 300},
      warning: 'That described 2 meals — only the first is shown. '
          'Describe the others one at a time.',
    );
    await tester.pumpWidget(host());
    await tester.enterText(find.byKey(const Key('addTextField')),
        'eggs for breakfast, then a salad for lunch');
    await tester.tap(find.byKey(const Key('addTextSend')));
    await tester.pump(const Duration(milliseconds: 300));
    // Silence here would under-count the day with nothing to notice.
    expect(find.textContaining('only the first is shown'), findsOneWidget);
  });

  testWidgets('cancelling the editor leaves the log untouched', (tester) async {
    await tester.pumpWidget(host());
    await tester.enterText(find.byKey(const Key('addTextField')), 'eggs');
    await tester.tap(find.byKey(const Key('addTextSend')));
    await tester.pumpAndSettle();

    // Back out of the editor without saving.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(dao.saved, isEmpty);
    // Still on the describe screen, text intact for another try.
    expect(find.byKey(const Key('addTextField')), findsOneWidget);
  });

  // The phone may close the app while the user is in another one, to read
  // a menu, say. The words typed here were gone then.
  group('the typed words outlive the app', () {
    final field = find.byKey(const Key('addTextField'));
    String shown(WidgetTester tester) =>
        tester.widget<TextField>(field).controller!.text;

    Future<void> open(WidgetTester tester, DescribeDraft draft) async {
      await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: Text('home'))));
      unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(
          MaterialPageRoute<void>(
              builder: (_) => AddTextScreen(
                  executor: executor,
                  dao: dao,
                  settings: FakeSettings(),
                  draft: draft))));
      await tester.pumpAndSettle();
    }

    /// To another app and back, as Flutter reports it.
    Future<void> away(WidgetTester tester) async {
      for (final state in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
    }

    Future<void> back(WidgetTester tester) async {
      for (final state in const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
    }

    testWidgets('kept as the user leaves the app, and as they stand then',
        (tester) async {
      final draft = _Draft();
      await open(tester, draft);
      await tester.enterText(field, 'half a roast duck');
      expect(draft.kept, isNull, reason: 'the app is still there');
      await away(tester);
      expect(draft.kept, 'half a roast duck');
      await back(tester);
      expect(shown(tester), 'half a roast duck');
      await tester.enterText(field, 'half a roast duck, rice');
      await away(tester);
      expect(draft.kept, 'half a roast duck, rice');
      await back(tester);
      await tester.enterText(field, '');
      await away(tester);
      expect(draft.kept, isNull);
      await back(tester);
    });

    testWidgets('put back when Describe opens, ready to go on; Discard '
        'deletes them', (tester) async {
      final draft = _Draft('half a roast duck');
      await open(tester, draft);
      expect(shown(tester), 'half a roast duck');
      expect(tester.widget<TextField>(field).controller!.selection,
          const TextSelection.collapsed(offset: 17));
      await tester.pageBack();
      await tester.pumpAndSettle();
      // Words put back are words to lose, like typed ones.
      await tester.tap(find.byKey(const Key('discardChangesDiscard')));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(draft.kept, isNull);
    });

    testWidgets('kept while the estimate is open too; a saved meal deletes '
        'them', (tester) async {
      final draft = _Draft();
      await open(tester, draft);
      await tester.enterText(field, 'beef noodle soup');
      await tester.tap(find.byKey(const Key('addTextSend')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editorCalories')), findsOneWidget);
      await away(tester);
      expect(draft.kept, 'beef noodle soup');
      await back(tester);
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(dao.saved, hasLength(1));
      expect(draft.kept, isNull);
    });

    // The saved screen stays for its slide out (about 300 ms). Leaving the
    // app in that moment kept the words of a meal already in the log, and
    // Describe offered them again after the phone had closed the app.
    testWidgets('the app left right after Save: the words are not kept again',
        (tester) async {
      final draft = _Draft();
      await open(tester, draft);
      await tester.enterText(field, 'beef noodle soup');
      await tester.tap(find.byKey(const Key('addTextSend')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pump(); // the save, the editor's pop, this screen's pop
      await tester.pump(const Duration(milliseconds: 60));
      expect(dao.saved, hasLength(1));
      expect(field, findsOneWidget, reason: 'still sliding out');
      await away(tester);
      expect(draft.kept, isNull);
      await back(tester);
      expect(field, findsNothing);
      expect(draft.kept, isNull);
    });

    testWidgets('never put back over what is typed already', (tester) async {
      final draft = _Draft('half a roast duck')..slowRead = Completer<void>();
      await open(tester, draft);
      await tester.enterText(field, 'eggs');
      draft.slowRead!.complete();
      await tester.pumpAndSettle();
      expect(shown(tester), 'eggs');
    });

    testWidgets('openAddFlow hands Describe the app\'s', (tester) async {
      final draft = _Draft('half a roast duck');
      final services = makeServices(describeDraft: draft);
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      key: const Key('fab'),
                      onPressed: () => openAddFlow(context, services),
                      child: const Text('+'))))));
      await tester.tap(find.byKey(const Key('fab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addFromText')));
      await tester.pumpAndSettle();
      expect(shown(tester), 'half a roast duck');
    });
  });
}

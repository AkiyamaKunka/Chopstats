// Describe-a-meal screen: the words go in the line of described meals and
// the page closes at once. Nobody waits for the estimate; the meal comes into
// the list by itself (owner, 2026-12-22). What becomes of the words then is
// described_meals_test.dart's and described_meals_rows_test.dart's.
import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/describe_draft.dart';
import 'package:calorie_tracker/ui/described_meals.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'fakes.dart';

/// The kept words (services/describe_draft.dart), in memory.
class _Draft implements DescribeDraft {
  _Draft([this.kept]);
  String? kept;
  String? day;
  String? time;

  /// Holds a read until it completes.
  Completer<void>? slowRead;

  @override
  Future<String?> read() async => (await words())?.text;

  @override
  Future<({String text, String? day, String? time})?> words() async {
    await slowRead?.future;
    final text = kept;
    return text == null ? null : (text: text, day: day, time: time);
  }

  @override
  Future<void> keep(String text, {String? day, String? time}) async {
    kept = text.trim().isEmpty ? null : text;
    this.day = day;
    this.time = time;
  }

  @override
  Future<void> delete() async => kept = null;
}

final _field = find.byKey(const Key('addTextField'));
final _send = find.byKey(const Key('addTextSend'));

void main() {
  late FakeDao dao;
  late FakeExecutor executor;
  late DescribedMeals line;
  late FakeLocalStore store;
  late DateTime now;

  setUpAll(() => initializeDateFormatting());

  setUp(() {
    dao = FakeDao();
    executor = FakeExecutor();
    store = FakeLocalStore();
    now = DateTime(2026, 12, 22, 19, 5);
  });

  String shown(WidgetTester tester) =>
      tester.widget<TextField>(_field).controller!.text;

  /// Opens the page over another, as the app does.
  Future<void> open(WidgetTester tester,
      {DescribeDraft? draft, String? day, DescribedMeal? edit}) async {
    if (edit == null) {
      line = DescribedMeals(
          executor: executor,
          dao: dao,
          settings: FakeSettings(),
          store: store,
          clock: () => now);
    }
    await tester
        .pumpWidget(const MaterialApp(home: Scaffold(body: Text('home'))));
    unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(
        MaterialPageRoute<void>(
            builder: (_) => AddTextScreen(
                line: line,
                settings: FakeSettings(),
                draft: draft,
                initialDate: day,
                edit: edit,
                now: () => now))));
    await tester.pumpAndSettle();
  }

  testWidgets('the page closes at once, and the meal is logged when its '
      'estimate comes', (tester) async {
    final answer = Completer<void>();
    executor.onDescribe = () => answer.future;
    await open(tester);
    await tester.enterText(_field, '  beef noodle soup  ');
    await tester.tap(_send);
    await tester.pumpAndSettle();

    expect(find.byType(AddTextScreen), findsNothing);
    expect(find.text('home'), findsOneWidget);
    expect(executor.describedTexts, ['beef noodle soup']);
    expect(line.entries.single.state, DescribedState.estimating);
    expect(dao.saved, isEmpty);

    answer.complete();
    await tester.pumpAndSettle();
    final meal = dao.saved.single;
    expect(meal.source, 'manual_text'); // server parity, spec §4.6
    expect(meal.imageHash, isEmpty); // text meals carry no photo identity
    expect((meal.date, meal.time), ('2026-12-22', '07:05 PM'));
    expect(meal.analysis['total_calories'], 650);
    expect(meal.analysis['meal_description'], 'Beef noodle soup');
    expect(find.text('home'), findsOneWidget, reason: 'nothing opens by itself');
  });

  testWidgets('a double tap on the button is one meal', (tester) async {
    await open(tester);
    await tester.enterText(_field, 'eggs');
    await tester.tap(_send);
    await tester.tap(_send);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(_send, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(executor.describedTexts, ['eggs']);
    expect(dao.saved, hasLength(1));
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('empty input never calls the model', (tester) async {
    await open(tester);
    await tester.tap(_send);
    await tester.enterText(_field, '  \n ');
    await tester.tap(_send);
    await tester.pumpAndSettle();
    expect(executor.describedTexts, isEmpty);
    expect(_field, findsOneWidget);
  });

  testWidgets('nothing can be sent (no key, the day\'s limit): the page says '
      'why and keeps the words', (tester) async {
    executor.noteRefusalText = '❌ No Gemini API key yet.';
    await open(tester);
    await tester.enterText(_field, 'eggs');
    await tester.tap(_send);
    await tester.pumpAndSettle();
    expect(find.text('❌ No Gemini API key yet.'), findsOneWidget);
    expect(shown(tester), 'eggs');
    expect(line.entries, isEmpty);

    executor.noteRefusalText = null; // set up meanwhile
    await tester.tap(_send);
    await tester.pumpAndSettle();
    expect(dao.saved, hasLength(1));
  });

  testWidgets('the primary button stays reachable with the keyboard up AND a '
      'long refusal (small phone)', (tester) async {
    // The old fixed Column pushed the button off-screen, where Flutter does
    // not even hit-test it: the user could neither retry nor read the error.
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: 336); // keyboard
    addTearDown(tester.view.reset);

    executor.noteRefusalText = '⏸️ Gemini is paused right now.\n\n'
        'Gemini daily free-tier quota is paused until 3:00 PM.\n\n'
        'Text corrections and manual meal parsing need Gemini too, so I '
        'did not send this request.';
    await open(tester);
    await tester.enterText(_field, 'eggs');
    await tester.tap(_send);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: 'no RenderFlex overflow');
    expect(find.byKey(const Key('addTextError')), findsOneWidget);
    // Scroll the page (not the field's own scroller) and tap the button —
    // proof it is reachable at all, which the fixed Column made impossible.
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    executor.noteRefusalText = null;
    await tester.tap(_send);
    await tester.pumpAndSettle();
    expect(executor.describedTexts, ['eggs']);
  });

  testWidgets('a meal of another day: the page names the day, today it does '
      'not', (tester) async {
    String help() =>
        tester.widget<Text>(find.byKey(const Key('addTextHelp'))).data!;
    await open(tester, day: '2026-12-20');
    expect(find.text('Will be logged on Sunday, Dec 20.'), findsOneWidget);
    expect(help(), isNot(contains('today')));
    await tester.enterText(_field, 'eggs');
    await tester.tap(_send);
    await tester.pumpAndSettle();
    expect((dao.saved.single.date, dao.saved.single.time),
        ('2026-12-20', '07:05 PM'));

    // Words that name another day ("last night: dumplings") are not read
    // for it: that it goes on today is said, and that its day can be changed.
    for (final day in ['2026-12-22', null]) {
      await open(tester, day: day);
      expect(find.byKey(const Key('addTextDay')), findsNothing);
      expect(help(), allOf(contains("today's list"), contains('its day')));
    }
  });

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

  group('the words of one that failed', () {
    Future<DescribedMeal> failed(WidgetTester tester) async {
      executor.nextDescribe =
          const DescribeOutcome(error: "🚫 I couldn't detect food in that.");
      await open(tester, day: '2026-12-20');
      await tester.enterText(_field, 'a rock');
      await tester.tap(_send);
      await tester.pumpAndSettle();
      executor.nextDescribe = FakeExecutor().nextDescribe;
      final entry = line.entries.single;
      expect(entry.state, DescribedState.failed);
      return entry;
    }

    testWidgets('changed and sent again, for the same day', (tester) async {
      final entry = await failed(tester);
      await open(tester, edit: entry);
      expect(shown(tester), 'a rock');
      expect(find.text('Will be logged on Sunday, Dec 20.'), findsOneWidget);
      await tester.enterText(_field, 'a rock cake');
      now = DateTime(2026, 12, 23, 9);
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(executor.describedTexts, ['a rock', 'a rock cake']);
      expect((dao.saved.single.date, dao.saved.single.time),
          ('2026-12-20', '07:05 PM'));
      expect(line.entries, isEmpty);
    });

    testWidgets('Back leaves them in the line; changed ones ask first',
        (tester) async {
      final entry = await failed(tester);
      await open(tester, edit: entry);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(line.entries, [entry]);

      await open(tester, edit: entry);
      await tester.enterText(_field, 'a rock cake');
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('discardChangesDiscard')));
      await tester.pumpAndSettle();
      expect(line.entries.single.text, 'a rock');
      expect(executor.describedTexts, ['a rock']);
    });

    testWidgets('changed while the phone closes the app: the new ones are '
        'there at the next start', (tester) async {
      String kept() => ((store.documents[DescribedMeals.document]!['meals']!
          as List).single as Map)['text'] as String;
      final entry = await failed(tester);
      await open(tester, edit: entry);
      await tester.enterText(_field, 'a rock cake');
      await tester.pump();
      expect(kept(), 'a rock', reason: 'the app is still there');
      await away(tester);
      expect(kept(), 'a rock cake');

      // It did not: Discard means what it says.
      await back(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('discardChangesDiscard')));
      await tester.pumpAndSettle();
      expect(kept(), 'a rock');
      expect(entry.text, 'a rock');
    });
  });

  // The phone may close the app while the user is in another one, to read
  // a menu, say. The words typed here were gone then.
  group('the typed words outlive the app', () {
    testWidgets('kept as the user leaves the app, and as they stand then',
        (tester) async {
      final draft = _Draft();
      await open(tester, draft: draft);
      await tester.enterText(_field, 'half a roast duck');
      expect(draft.kept, isNull, reason: 'the app is still there');
      await away(tester);
      expect(draft.kept, 'half a roast duck');
      await back(tester);
      expect(shown(tester), 'half a roast duck');
      await tester.enterText(_field, 'half a roast duck, rice');
      await away(tester);
      expect(draft.kept, 'half a roast duck, rice');
      await back(tester);
      await tester.enterText(_field, '');
      await away(tester);
      expect(draft.kept, isNull);
      await back(tester);
    });

    testWidgets('put back when Describe opens, ready to go on; Discard '
        'deletes them', (tester) async {
      final draft = _Draft('half a roast duck');
      await open(tester, draft: draft);
      expect(shown(tester), 'half a roast duck');
      expect(tester.widget<TextField>(_field).controller!.selection,
          const TextSelection.collapsed(offset: 17));
      await tester.pageBack();
      await tester.pumpAndSettle();
      // Words put back are words to lose, like typed ones.
      await tester.tap(find.byKey(const Key('discardChangesDiscard')));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(draft.kept, isNull);
    });

    testWidgets('sent the next morning, they are still last night\'s meal; '
        'other words are not', (tester) async {
      final draft = _Draft();
      await open(tester, draft: draft);
      await tester.enterText(_field, 'half a roast duck');
      await away(tester);
      now = DateTime(2026, 12, 23, 8, 30);
      await back(tester);
      expect(find.text('Will be logged on Tuesday, Dec 22.'), findsOneWidget);
      await tester.enterText(_field, 'half a roast duck, rice');
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect((dao.saved.single.date, dao.saved.single.time),
          ('2026-12-22', '07:05 PM'));

      draft
        ..kept = 'half a roast duck'
        ..day = '2026-12-22'
        ..time = '07:05 PM';
      await open(tester, draft: draft);
      expect(find.byKey(const Key('addTextDay')), findsOneWidget);
      await tester.enterText(_field, '');
      await tester.pump();
      expect(find.byKey(const Key('addTextDay')), findsNothing);
      await tester.enterText(_field, 'porridge');
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect((dao.saved.last.date, dao.saved.last.time),
          ('2026-12-23', '08:30 AM'));
    });

    // The page stays for its slide out (about 300 ms). Leaving the app in
    // that moment must not keep words that are in line already: Describe
    // would offer them again.
    testWidgets('once sent, they are the line\'s to keep', (tester) async {
      final draft = _Draft();
      await open(tester, draft: draft);
      await tester.enterText(_field, 'beef noodle soup');
      await tester.tap(_send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(_field, findsOneWidget, reason: 'still sliding out');
      await away(tester);
      expect(draft.kept, isNull);
      await back(tester);
      expect(_field, findsNothing);
      expect(draft.kept, isNull);
      expect(dao.saved, hasLength(1));
    });

    testWidgets('never put back over what is typed already', (tester) async {
      final draft = _Draft('half a roast duck')..slowRead = Completer<void>();
      await open(tester, draft: draft);
      await tester.enterText(_field, 'eggs');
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
      expect(tester.widget<AddTextScreen>(find.byType(AddTextScreen)).line,
          services.describedMeals);
    });
  });
}

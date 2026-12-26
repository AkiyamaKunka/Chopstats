// Describe-a-meal screen: the words go in the line of described meals and
// the page closes at once. Nobody waits for the estimate; the meal comes into
// the list by itself (owner, 2026-12-22). What becomes of the words then is
// described_meals_test.dart's and described_meals_rows_test.dart's; which day
// they name, sentence by sentence, meal_when_test.dart's.
import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/describe_draft.dart';
import 'package:calorie_tracker/ui/described_meals.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/widgets/meal_day_choice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

/// The kept words (services/describe_draft.dart), in memory.
class _Draft implements DescribeDraft {
  _Draft([this.kept]);
  String? kept;
  String? day;
  String? time;
  DateTime? begun;
  String? setBack;

  /// Holds a read until it completes.
  Completer<void>? slowRead;

  @override
  Future<String?> read() async => (await words())?.text;

  @override
  Future<KeptWords?> words() async {
    await slowRead?.future;
    final text = kept;
    return text == null
        ? null
        : (text: text, day: day, time: time, begun: begun, setBack: setBack);
  }

  @override
  Future<void> keep(String text,
      {String? day, String? time, DateTime? begun, String? setBack}) async {
    kept = text.trim().isEmpty ? null : text;
    this.day = day;
    this.time = time;
    this.begun = begun;
    this.setBack = setBack;
  }

  @override
  Future<void> delete() async => kept = null;
}

final _field = find.byKey(const Key('addTextField'));
final _send = find.byKey(const Key('addTextSend'));

/// One of the two days to choose from, once the words name one.
Finder _choice(String day) => find.byKey(Key('mealDay_$day'));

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

    for (final day in ['2026-12-22', null]) {
      await open(tester, day: day);
      expect(find.byKey(const Key('addTextDay')), findsNothing);
      expect(help(), allOf(contains("today's list"), contains('its day')));
    }
  });

  group('words that name a day', () {
    /// The names of the days to choose from, the chosen one with a tick.
    List<String> choices(WidgetTester tester) => [
          for (final text in tester.widgetList<Text>(find.descendant(
              of: find.byType(Wrap), matching: find.byType(Text))))
            text.data ?? text.textSpan!.toPlainText(),
        ];
    bool chosen(WidgetTester tester, String day) => tester
        .widget<Semantics>(_choice(day))
        .properties
        .selected!;
    Future<(String, String)> sent(WidgetTester tester) async {
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect(find.byType(AddTextScreen), findsNothing);
      return (dao.saved.last.date, dao.saved.last.time);
    }

    testWidgets('are shown while they are typed, and the meal goes there, at '
        'the time they say', (tester) async {
      await open(tester);
      await tester.enterText(_field, 'yester');
      await tester.pumpAndSettle();
      expect(find.byType(MealDayChoice), findsNothing);
      await tester.enterText(_field, 'yesterday I had ramen');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Yesterday, Dec 21, 7:05 PM', 'Today']);
      await tester.enterText(_field, 'yesterday I had ramen for dinner');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Yesterday, Dec 21, 7:00 PM', 'Today']);
      expect(chosen(tester, '2026-12-21'), isTrue);
      expect(chosen(tester, '2026-12-22'), isFalse);
      expect(find.byKey(const Key('addTextDay')), findsNothing,
          reason: 'said once');
      expect(dao.saved, isEmpty);
      expect(executor.describedTexts, isEmpty, reason: 'read on the phone');
      expect(await sent(tester), ('2026-12-21', '07:00 PM'));
      expect(executor.describedTexts, ['yesterday I had ramen for dinner'],
          reason: 'what is sent is what was typed');
    });

    testWidgets('with no time in them: the clock of the page', (tester) async {
      await open(tester);
      await tester.enterText(_field, 'on Sunday I had ramen');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Sunday, Dec 20, 7:05 PM', 'Today']);
      expect(await sent(tester), ('2026-12-20', '07:05 PM'));
    });

    testWidgets('today is one tap away, and so is the way back',
        (tester) async {
      await open(tester);
      await tester.enterText(_field, 'last night: dumplings');
      await tester.pumpAndSettle();
      await tester.tap(_choice('2026-12-22'));
      await tester.pumpAndSettle();
      expect(chosen(tester, '2026-12-22'), isTrue);
      expect(chosen(tester, '2026-12-21'), isFalse);
      await tester.tap(_choice('2026-12-21'));
      await tester.pumpAndSettle();
      expect(chosen(tester, '2026-12-21'), isTrue);
      await tester.tap(_choice('2026-12-22'));
      await tester.pumpAndSettle();
      // Typed on, it stays as the user set it.
      await tester.enterText(_field, 'last night: dumplings and a beer');
      await tester.pumpAndSettle();
      expect(chosen(tester, '2026-12-22'), isTrue);
      expect(await sent(tester), ('2026-12-22', '07:05 PM'),
          reason: "today's meal has the clock of the moment");
    });

    testWidgets('set back, and then another day is named: that one is offered',
        (tester) async {
      await open(tester);
      await tester.enterText(_field, 'yesterday: dumplings');
      await tester.pumpAndSettle();
      await tester.tap(_choice('2026-12-22'));
      await tester.enterText(_field, 'on Sunday: dumplings');
      await tester.pumpAndSettle();
      expect(chosen(tester, '2026-12-20'), isTrue);
      // Words without a day: nothing to choose, and today.
      await tester.enterText(_field, 'dumplings');
      await tester.pumpAndSettle();
      expect(find.byType(MealDayChoice), findsNothing);
      expect(await sent(tester), ('2026-12-22', '07:05 PM'));
    });

    testWidgets('on the page of a past day: its day stays unless they clearly '
        'name another', (tester) async {
      await open(tester, day: '2026-12-18');
      expect(find.text('Will be logged on Friday, Dec 18.'), findsOneWidget);
      // From today, or from that Friday?
      await tester.enterText(_field, 'yesterday I had ramen for dinner');
      await tester.pumpAndSettle();
      expect(find.byType(MealDayChoice), findsNothing);
      expect(find.text('Will be logged on Friday, Dec 18, 7:00 PM.'),
          findsOneWidget);
      await tester.enterText(_field, 'on Sunday I had ramen for dinner');
      await tester.pumpAndSettle();
      expect(choices(tester),
          ['Sunday, Dec 20, 7:00 PM', 'Friday, Dec 18, 7:00 PM']);
      expect(find.byKey(const Key('addTextDay')), findsNothing);
      expect(await sent(tester), ('2026-12-20', '07:00 PM'));

      await open(tester, day: '2026-12-18');
      await tester.enterText(_field, 'on Sunday I had ramen for dinner');
      await tester.pumpAndSettle();
      await tester.tap(_choice('2026-12-18'));
      await tester.pumpAndSettle();
      expect(await sent(tester), ('2026-12-18', '07:00 PM'));
    });

    testWidgets('a day in doubt stays in view, and the page on its own; it is '
        'one tap away', (tester) async {
      await open(tester);
      await tester.enterText(_field, 'yesterday I had a burrito');
      await tester.pumpAndSettle();
      expect(chosen(tester, '2026-12-21'), isTrue);
      await tester.enterText(_field, 'yesterday I had a burrito, same place');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Yesterday, Dec 21, 7:05 PM', 'Today']);
      expect(chosen(tester, '2026-12-22'), isTrue);
      await tester.tap(_choice('2026-12-21'));
      await tester.pumpAndSettle();
      expect(chosen(tester, '2026-12-21'), isTrue);
      await tester.tap(_choice('2026-12-22'));
      await tester.pumpAndSettle();
      expect(chosen(tester, '2026-12-22'), isTrue);
      await tester.tap(_choice('2026-12-21'));
      await tester.enterText(
          _field, 'yesterday I had a burrito, same place, and a coke');
      await tester.pumpAndSettle();
      expect(chosen(tester, '2026-12-21'), isTrue, reason: 'as it was set');
      expect(await sent(tester), ('2026-12-21', '07:05 PM'));

      await open(tester);
      await tester.enterText(_field, 'only coffee, I ate too much yesterday');
      await tester.pumpAndSettle();
      expect(await sent(tester), ('2026-12-22', '07:05 PM'));
    });

    testWidgets('a time earlier today is chosen, and now is one tap away',
        (tester) async {
      await open(tester);
      await tester.enterText(_field, 'an apple at 3 pm');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Today, 3:00 PM', 'Now']);
      expect(chosen(tester, 'then'), isTrue);
      expect(await sent(tester), ('2026-12-22', '03:00 PM'));

      await open(tester);
      await tester.enterText(_field, 'dumplings for lunch');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Today, 12:30 PM', 'Now']);
      await tester.tap(_choice('now'));
      await tester.enterText(_field, 'dumplings for lunch and a coke');
      await tester.pumpAndSettle();
      expect(chosen(tester, 'now'), isTrue, reason: 'as it was set');
      expect(await sent(tester), ('2026-12-22', '07:05 PM'));
    });

    testWidgets('several meals of another day: the time of each is shown, and '
        'each gets its own', (tester) async {
      await open(tester);
      await tester.enterText(_field,
          'yesterday: eggs for breakfast, a burger for lunch, pizza for dinner');
      await tester.pumpAndSettle();
      expect(choices(tester),
          ['Yesterday, Dec 21, 8:00 AM, 12:30 PM, 7:00 PM', 'Today']);
      // One meal in the answer: the first time.
      expect(await sent(tester), ('2026-12-21', '08:00 AM'));
    });

    testWidgets('several meals of today, told in the evening: each gets its '
        'own time, and none one that is to come', (tester) async {
      now = DateTime(2026, 12, 22, 18);
      Map<String, dynamic> mealOf(int kcal) => {
            'is_food': true,
            'description': 'Meal of $kcal',
            'food_items': [foodItem('Food', kcal)],
            'total_calories': kcal,
          };
      DescribeOutcome meals(int count) => DescribeOutcome(
          analysis: mealOf(300),
          more: [for (var i = 1; i < count; i++) mealOf(500)]);
      executor.nextDescribe = meals(3);
      await open(tester);
      await tester.enterText(
          _field, 'eggs for breakfast, a burger for lunch, pizza for dinner');
      await tester.pumpAndSettle();
      expect(choices(tester),
          ['Today, 8:00 AM, 12:30 PM, 6:00 PM', 'Now']);
      expect(find.text('Log these meals on'), findsOneWidget);
      expect(chosen(tester, 'then'), isTrue);
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect([for (final meal in dao.saved) (meal.date, meal.time)], [
        ('2026-12-22', '08:00 AM'),
        ('2026-12-22', '12:30 PM'),
        ('2026-12-22', '06:00 PM'),
      ]);

      // Now, for all of them.
      dao.saved.clear();
      executor.nextDescribe = meals(2);
      await open(tester);
      await tester.enterText(_field, '中午吃了面，晚上吃了火锅');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Today, 12:30 PM, 6:00 PM', 'Now']);
      await tester.tap(_choice('now'));
      await tester.pumpAndSettle();
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect([for (final meal in dao.saved) meal.time],
          ['06:00 PM', '06:00 PM']);
    });

    testWidgets('dinner told after midnight: the evening before is offered',
        (tester) async {
      now = DateTime(2027, 1, 1, 0, 30);
      await open(tester);
      await tester.enterText(_field, '晚饭吃了火锅');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Yesterday, Dec 31, 2026, 7:00 PM', 'Today']);
      expect(chosen(tester, '2027-01-01'), isTrue);
      await tester.tap(_choice('2026-12-31'));
      await tester.pumpAndSettle();
      expect(await sent(tester), ('2026-12-31', '07:00 PM'));
    });

    testWidgets('a whole day told the next morning: the day before is offered, '
        'each meal at its time', (tester) async {
      now = DateTime(2026, 12, 22, 9, 59);
      await open(tester);
      await tester.enterText(_field,
          'oatmeal for breakfast, a burrito at noon, pasta for dinner');
      await tester.pumpAndSettle();
      expect(choices(tester),
          ['Yesterday, Dec 21, 8:00 AM, 12:00 PM, 7:00 PM', 'Today']);
      expect(chosen(tester, '2026-12-22'), isTrue);
      await tester.tap(_choice('2026-12-21'));
      await tester.pumpAndSettle();
      expect(await sent(tester), ('2026-12-21', '08:00 AM'));
    });

    testWidgets('a time that may not be the meal\'s is only offered',
        (tester) async {
      await open(tester);
      await tester.enterText(_field, 'skipped breakfast, a big burger');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Today, 8:00 AM', 'Now']);
      expect(chosen(tester, 'now'), isTrue);
      expect(await sent(tester), ('2026-12-22', '07:05 PM'));
    });

    testWidgets('a time to come, or of the last hour, changes nothing; nor '
        'does it later, unseen', (tester) async {
      now = DateTime(2026, 12, 22, 15, 55);
      await open(tester);
      for (final words in ['ramen for dinner', 'an apple at 3 pm']) {
        await tester.enterText(_field, words);
        await tester.pumpAndSettle();
        expect(find.byType(MealDayChoice), findsNothing, reason: words);
      }
      now = DateTime(2026, 12, 22, 16, 5);
      expect(await sent(tester), ('2026-12-22', '04:05 PM'));
    });

    testWidgets('a meal named within two hours of its usual time is now, a '
        'clock is not', (tester) async {
      now = DateTime(2026, 12, 22, 20, 15);
      await open(tester);
      await tester.enterText(_field, 'dinner: steak and salad');
      await tester.pumpAndSettle();
      expect(find.byType(MealDayChoice), findsNothing);
      await tester.enterText(_field, 'dinner at 7: steak and salad');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Today, 7:00 PM', 'Now']);
      now = DateTime(2026, 12, 22, 21, 5);
      await open(tester);
      await tester.enterText(_field, 'dinner: steak and salad');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Today, 7:00 PM', 'Now']);
    });

    testWidgets('a time of the day before, sent past midnight, stays there',
        (tester) async {
      now = DateTime(2026, 12, 22, 23, 58);
      await open(tester);
      await tester.enterText(_field, 'ramen at 9 pm');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Today, 9:00 PM', 'Now']);
      now = DateTime(2026, 12, 23, 0, 1);
      expect(await sent(tester), ('2026-12-22', '09:00 PM'));
    });

    testWidgets("on yesterday's page, yesterday is that page's day",
        (tester) async {
      await open(tester, day: '2026-12-21');
      await tester.enterText(_field, 'last night: dumplings');
      await tester.pumpAndSettle();
      expect(find.byType(MealDayChoice), findsNothing);
      expect(find.text('Will be logged on Monday, Dec 21, 7:00 PM.'),
          findsOneWidget);
      expect(await sent(tester), ('2026-12-21', '07:00 PM'));
    });

    testWidgets('begun before midnight and sent after it: still the day the '
        'page showed', (tester) async {
      now = DateTime(2026, 12, 22, 23, 55);
      await open(tester);
      await tester.enterText(_field, 'yesterday: ramen for lunch');
      await tester.pumpAndSettle();
      now = DateTime(2026, 12, 23, 0, 5);
      await tester.enterText(_field, 'yesterday: ramen for lunch, a coke');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Monday, Dec 21, 12:30 PM', 'Today']);
      expect(await sent(tester), ('2026-12-21', '12:30 PM'));
    });

    testWidgets('typed over in one go, they are counted from now',
        (tester) async {
      now = DateTime(2026, 12, 22, 23, 55);
      await open(tester);
      await tester.enterText(_field, 'yesterday: ramen');
      await tester.pump();
      final field = tester.widget<TextField>(_field).controller!;
      field.selection =
          TextSelection(baseOffset: 0, extentOffset: field.text.length);
      now = DateTime(2026, 12, 23, 8);
      await tester.enterText(_field, 'yesterday: soup');
      await tester.pumpAndSettle();
      expect(choices(tester), ['Yesterday, Dec 22, 8:00 AM', 'Today']);
    });

    testWidgets('a screen reader is told the day, and which one is chosen',
        (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await tester.enterText(_field, 'yesterday I had ramen for dinner');
      await tester.pumpAndSettle();
      final said = find.byKey(const Key('mealDaySaid'));
      expect(
          tester.getSemantics(said),
          isSemantics(
              label: 'Will be logged on Monday, Dec 21, 7:00 PM.',
              isLiveRegion: true));
      expect(
          tester.getSemantics(_choice('2026-12-21')),
          isSemantics(
              label: 'Yesterday, Dec 21, 7:00 PM',
              isButton: true,
              isSelected: true,
              hasSelectedState: true,
              isInMutuallyExclusiveGroup: true,
              hasTapAction: true));
      expect(tester.getSemantics(_choice('2026-12-22')),
          isSemantics(label: 'Today', isButton: true, hasSelectedState: true));
      await tester.tap(_choice('2026-12-22'));
      await tester.pumpAndSettle();
      expect(tester.getSemantics(said),
          isSemantics(label: "Goes on today's list.", isLiveRegion: true));
      handle.dispose();
    });

    for (final (locale, words, label) in const [
      (Locale('en'), 'the day before yesterday I had ramen for dinner',
          'Sunday, Dec 20, 7:00 PM'),
      (Locale('zh'), '前天晚上吃了一碗牛肉面', '12月20日周日 19:00'),
    ]) {
      testWidgets('$locale: at 320 pt and the largest text both days are whole '
          'and in reach', (tester) async {
        line = DescribedMeals(
            executor: executor,
            dao: dao,
            settings: FakeSettings(),
            clock: () => now);
        await pumpApp(
            tester,
            AddTextScreen(
                line: line, settings: FakeSettings(), now: () => now),
            size: const Size(320, 568),
            scale: 53 / 17,
            locale: locale);
        await tester.enterText(_field, words);
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
        await tester.ensureVisible(_choice('2026-12-22'));
        await tester.pumpAndSettle();
        await tester.tap(_choice('2026-12-22'));
        await tester.pumpAndSettle();
        expect(chosen(tester, '2026-12-22'), isTrue);
        expect(tester.takeException(), isNull);
      });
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

    for (final (page, words, other) in [
      ('2026-12-20', 'Sunday lunch: roast', 'roast beef'),
      ('2026-12-21', "Yesterday's dinner: ramen", 'ramen'),
      ('2026-12-21', '昨晚吃了一碗面', '吃了一碗牛肉面'),
    ]) {
      testWidgets('"$words" on the page of that day, changed to name none: '
          'still its day, also after a restart', (tester) async {
        for (final restart in [false, true]) {
          dao = FakeDao();
          executor.nextDescribe =
              const DescribeOutcome(error: "🚫 I couldn't detect food in that.");
          await open(tester, day: page);
          await tester.enterText(_field, words);
          await tester.tap(_send);
          await tester.pumpAndSettle();
          executor.nextDescribe = FakeExecutor().nextDescribe;
          if (restart) {
            line = DescribedMeals(
                executor: executor,
                dao: dao,
                settings: FakeSettings(),
                store: store,
                clock: () => now);
            await line.resume();
          }
          await open(tester, edit: line.entries.single);
          await tester.enterText(_field, other);
          await tester.tap(_send);
          await tester.pumpAndSettle();
          expect((dao.saved.last.date, dao.saved.last.time), (page, '07:05 PM'));
        }
      });
    }

    testWidgets('in doubt, and chosen: Edit text shows the day as it was '
        'chosen', (tester) async {
      executor.nextDescribe =
          const DescribeOutcome(error: "🚫 I couldn't detect food in that.");
      for (final day in ['2026-12-21', '2026-12-22']) {
        store = FakeLocalStore();
        await open(tester);
        await tester.enterText(_field, 'yesterday I had a rock, same place');
        await tester.pumpAndSettle();
        if (day == '2026-12-21') await tester.tap(_choice(day));
        await tester.tap(_send);
        await tester.pumpAndSettle();
        expect(line.entries.single.day, day);
        await open(tester, edit: line.entries.single);
        expect(tester.widget<Semantics>(_choice(day)).properties.selected,
            isTrue);
      }
    });

    testWidgets('with a time earlier on their day: Edit text has it, or now, '
        'as it was chosen, the next morning too', (tester) async {
      executor.nextDescribe =
          const DescribeOutcome(error: "🚫 I couldn't detect food in that.");
      for (final (words, chosen, time) in [
        ('a rock for lunch', 'then', '12:30 PM'),
        ('a rock for lunch', 'now', '07:05 PM'),
        ('skipped lunch, a rock', 'then', '12:30 PM'),
        ('skipped lunch, a rock', 'now', '07:05 PM'),
      ]) {
        now = DateTime(2026, 12, 22, 19, 5);
        store = FakeLocalStore();
        await open(tester);
        await tester.enterText(_field, words);
        await tester.pumpAndSettle();
        await tester.tap(_choice(chosen));
        await tester.pumpAndSettle();
        await tester.tap(_send);
        await tester.pumpAndSettle();
        final entry = line.entries.single;
        expect((entry.day, entry.time), ('2026-12-22', time));
        now = DateTime(2026, 12, 23, 9);
        await open(tester, edit: entry);
        expect(find.text('Yesterday, Dec 22, 12:30 PM'), findsOneWidget);
        expect(find.text('Yesterday, Dec 22, 7:05 PM'), findsOneWidget);
        expect(tester.widget<Semantics>(_choice(chosen)).properties.selected,
            isTrue, reason: '$words, $chosen');
        await tester.enterText(_field, '$words cake');
        await tester.tap(_send);
        await tester.pumpAndSettle();
        expect((entry.day, entry.time), ('2026-12-22', time));
      }
    });

    testWidgets('a dinner added to them in the evening is not at the hour '
        'they were first sent, also after a restart', (tester) async {
      for (final restart in [false, true]) {
        now = DateTime(2026, 12, 22, 14);
        dao = FakeDao();
        store = FakeLocalStore();
        executor.nextDescribe = const DescribeOutcome(error: 'No connection.');
        await open(tester);
        await tester.enterText(_field, 'eggs for breakfast, soup for lunch');
        await tester.tap(_send);
        await tester.pumpAndSettle();
        now = DateTime(2026, 12, 22, 21);
        await open(tester, edit: line.entries.single);
        expect(find.text('Today, 8:00 AM, 12:30 PM'), findsOneWidget);
        await tester.enterText(_field,
            'eggs for breakfast, soup for lunch, pizza for dinner');
        await tester.pumpAndSettle();
        expect(find.text('Today, 8:00 AM, 12:30 PM, 7:00 PM'),
            findsOneWidget);
        if (restart) {
          await away(tester);
          line = DescribedMeals(
              executor: executor,
              dao: dao,
              settings: FakeSettings(),
              store: store,
              clock: () => now);
          await line.resume();
          await back(tester);
        }
        const meal = {
          'is_food': true,
          'description': 'Meal',
          'food_items': <Object>[],
          'total_calories': 300,
        };
        executor.nextDescribe =
            const DescribeOutcome(analysis: meal, more: [meal, meal]);
        if (restart) {
          line.retry(line.entries.single);
        } else {
          await tester.tap(_send);
        }
        await tester.pumpAndSettle();
        expect([for (final meal in dao.saved) meal.time],
            ['08:00 AM', '12:30 PM', '07:00 PM'], reason: 'restart: $restart');
      }
    });

    testWidgets('changed to name a day: it is offered, and the meal goes '
        'there', (tester) async {
      executor.nextDescribe =
          const DescribeOutcome(error: "🚫 I couldn't detect food in that.");
      await open(tester);
      await tester.enterText(_field, 'a rock');
      await tester.tap(_send);
      await tester.pumpAndSettle();
      final entry = line.entries.single;
      await open(tester, edit: entry);
      expect(find.byType(MealDayChoice), findsNothing);
      await tester.enterText(_field, 'yesterday, a rock cake at breakfast');
      await tester.pumpAndSettle();
      expect(find.text('Yesterday, Dec 21, 8:00 AM'), findsOneWidget);
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect((entry.day, entry.time), ('2026-12-21', '08:00 AM'));

      // A day later the words are still those of then.
      now = DateTime(2026, 12, 23, 9);
      expect(entry.state, DescribedState.failed);
      await open(tester, edit: entry);
      expect(find.text('Monday, Dec 21, 8:00 AM'), findsOneWidget);
      expect(find.text('Yesterday, Dec 22, 7:05 PM'), findsOneWidget,
          reason: 'the day they were sent');
      await tester.tap(_choice('2026-12-22'));
      await tester.pumpAndSettle();
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect((entry.day, entry.time), ('2026-12-22', '07:05 PM'));

      // And so is what the user chose.
      executor.nextDescribe = FakeExecutor().nextDescribe;
      await open(tester, edit: entry);
      expect(tester.widget<Semantics>(_choice('2026-12-22')).properties.selected,
          isTrue);
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect((dao.saved.single.date, dao.saved.single.time),
          ('2026-12-22', '07:05 PM'));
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

    testWidgets('the day they name comes back with them, or the one the user '
        'set it back to', (tester) async {
      for (final setBack in [false, true]) {
        now = DateTime(2026, 12, 22, 22);
        final draft = _Draft();
        await open(tester, draft: draft);
        await tester.enterText(_field, 'yesterday: half a roast duck');
        await tester.pumpAndSettle();
        if (setBack) await tester.tap(_choice('2026-12-22'));
        await away(tester);
        now = DateTime(2026, 12, 23, 8, 30);
        // The phone has closed the app meanwhile.
        final kept = _Draft(draft.kept)
          ..day = draft.day
          ..time = draft.time
          ..begun = draft.begun
          ..setBack = draft.setBack;
        await tester.pumpWidget(const SizedBox());
        await back(tester);
        await open(tester, draft: kept);
        expect(shown(tester), 'yesterday: half a roast duck');
        expect(find.text('Monday, Dec 21, 10:00 PM'), findsOneWidget);
        expect(find.text('Yesterday, Dec 22, 10:00 PM'), findsOneWidget);
        // Changed, they are still counted from the evening before.
        await tester.enterText(_field, 'yesterday: half a roast duck, rice');
        await tester.pumpAndSettle();
        await tester.tap(_send);
        await tester.pumpAndSettle();
        expect((dao.saved.last.date, dao.saved.last.time),
            (setBack ? '2026-12-22' : '2026-12-21', '10:00 PM'));
      }
    });

    testWidgets('an earlier time in them, or now, comes back as it was chosen',
        (tester) async {
      for (final (chosen, time) in [('then', '12:30 PM'), ('now', '10:00 PM')]) {
        now = DateTime(2026, 12, 22, 22);
        final draft = _Draft();
        await open(tester, draft: draft);
        await tester.enterText(_field, 'half a roast duck for lunch');
        await tester.pumpAndSettle();
        await tester.tap(_choice(chosen));
        await away(tester);
        now = DateTime(2026, 12, 23, 8, 30);
        final kept = _Draft(draft.kept)
          ..day = draft.day
          ..time = draft.time
          ..begun = draft.begun
          ..setBack = draft.setBack;
        await tester.pumpWidget(const SizedBox());
        await back(tester);
        await open(tester, draft: kept);
        expect(find.text('Yesterday, Dec 22, 12:30 PM'), findsOneWidget);
        expect(find.byKey(const Key('addTextDay')), findsNothing);
        expect(tester.widget<Semantics>(_choice(chosen)).properties.selected,
            isTrue);
        await tester.tap(_send);
        await tester.pumpAndSettle();
        expect((dao.saved.last.date, dao.saved.last.time), ('2026-12-22', time));
      }
    });

    testWidgets('a day typed into them the next morning is counted from that '
        'morning', (tester) async {
      now = DateTime(2026, 12, 22, 22);
      final draft = _Draft();
      await open(tester, draft: draft);
      await tester.enterText(_field, 'half a roast duck');
      await away(tester);
      now = DateTime(2026, 12, 23, 8, 30);
      await back(tester);
      expect(find.text('Will be logged on Tuesday, Dec 22.'), findsOneWidget);
      // That is their day already.
      await tester.enterText(_field, 'last night: half a roast duck');
      await tester.pumpAndSettle();
      expect(find.byType(MealDayChoice), findsNothing);
      expect(find.text('Will be logged on Tuesday, Dec 22, 7:00 PM.'),
          findsOneWidget);
      await tester.enterText(
          _field, 'the day before yesterday: half a roast duck');
      await tester.pumpAndSettle();
      expect(find.text('Monday, Dec 21, 10:00 PM'), findsOneWidget);
      expect(find.text('Yesterday, Dec 22, 10:00 PM'), findsOneWidget);
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect(dao.saved.last.date, '2026-12-21');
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

// The line of the meals described in words (lib/ui/described_meals.dart):
// each is estimated and logged while the user goes on. No meal is lost and
// none is logged twice, whatever the network, the phone or the user does in
// between.
import 'dart:async';
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/local_store.dart';
import 'package:calorie_tracker/ui/described_meals.dart';
import 'package:calorie_tracker/ui/lighter_model.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../support/full_phone.dart';
import 'fakes.dart';

final _en = AppLocalizationsEn();
final _zh = AppLocalizationsZh();

/// What [DescribedMeals] keeps on the phone.
extension on FakeLocalStore {
  List<Map<String, Object?>> get line => [
        for (final e in documents[DescribedMeals.document]?['meals'] as List? ??
            const [])
          e as Map<String, Object?>,
      ];
}

/// Answers each text from [answers], else like [FakeExecutor]. A text in
/// [held] waits for its completer, and one in [breaks] throws.
class _Ai extends FakeExecutor {
  final Map<String, List<DescribeOutcome>> answers = {};
  final Map<String, Completer<void>> held = {};
  final Set<String> breaks = {};

  /// Of the last request: whether the line still wants an answer.
  bool Function()? wanted;

  @override
  Future<DescribeOutcome> describeMeal(String text,
      {bool Function()? stillWanted}) async {
    describedTexts.add(text);
    wanted = stillWanted;
    if (breaks.contains(text)) throw StateError('a bug');
    final outcomes = answers[text];
    final outcome = outcomes == null || outcomes.isEmpty
        ? nextDescribe
        : outcomes.removeAt(0);
    await held[text]?.future;
    return outcome;
  }
}

/// A log that cannot be written while [fails], nor read while [unreadable].
class _Dao extends FakeDao {
  /// Thrown in place of a write, or with [afterWriting] once it has landed.
  Object? fails;
  bool afterWriting = false;
  bool unreadable = false;

  /// Holds a write until it completes.
  Completer<void>? writing;

  @override
  Future<List<int>> saveMeals(List<Meal> meals) async {
    await writing?.future;
    if (fails case final error? when !afterWriting) throw error;
    final ids = await super.saveMeals(meals);
    if (fails case final error?) throw error;
    return ids;
  }

  @override
  Future<List<Meal>> mealsBetween(String fromDate, String toDate) async {
    if (unreadable) throw StateError('disk I/O error');
    return super.mealsBetween(fromDate, toDate);
  }
}

DescribeOutcome _meal(String name, num kcal,
        [List<(String, num)> more = const []]) =>
    DescribeOutcome(
        analysis: {
          'is_food': true,
          'meal_description': name,
          'total_calories': kcal,
        },
        more: [
          for (final (name, kcal) in more)
            {
              'is_food': true,
              'meal_description': name,
              'total_calories': kcal,
            },
        ]);

const _offline = DescribeOutcome(
    error: '❌ Error contacting AI. Please try again.', passing: true);
const _noFood =
    DescribeOutcome(error: "🚫 I couldn't detect food in that description.");
const _dayLimit = DescribeOutcome(
    error: "❌ Gemini's daily limit was reached …", quotaPaused: true);

void main() {
  late Object phoneFull;
  late _Dao dao;
  late _Ai ai;
  late FakeSettings settings;
  late FakeLocalStore store;
  late List<(DescribedMeal, DescribedState)> told;
  late DateTime now;
  late DescribedMeals last;

  setUpAll(() async {
    await initializeDateFormatting();
    phoneFull = await storageFullError();
  });

  setUp(() {
    dao = _Dao();
    ai = _Ai();
    settings = FakeSettings();
    store = FakeLocalStore();
    told = [];
    now = DateTime(2026, 12, 22, 19, 5);
  });

  /// A line over the same phone: a second one is the app started again.
  DescribedMeals open() {
    final line = DescribedMeals(
        executor: ai,
        dao: dao,
        settings: settings,
        store: store,
        announce: (_, entry) => told.add((entry, entry.state)),
        clock: () => now);
    addTearDown(line.dispose);
    return last = line;
  }

  /// What the row of [entry] says of it now.
  String? reason(DescribedMeal entry, [AppLocalizations? l]) =>
      last.reasonOf(entry, l ?? _en, now: now);

  /// The app started again, over what the last one left.
  Future<DescribedMeals> start(WidgetTester tester) async {
    final line = open();
    await line.resume();
    await tester.pump();
    await tester.pump();
    return line;
  }

  /// The work goes on, and what comes of it is drawn, and then told.
  Future<void> drawn(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  /// To another app and back, as the framework reports it.
  void away(WidgetTester tester) {
    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  Future<void> back(WidgetTester tester) async {
    for (final state in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await drawn(tester);
  }

  group('a description becomes a meal by itself', () {
    testWidgets('of the moment it was submitted, with the numbers of the '
        'answer; the pages are told', (tester) async {
      var changes = 0;
      void changed() => changes++;
      mealsChangedSignal.addListener(changed);
      addTearDown(() => mealsChangedSignal.removeListener(changed));
      final line = open();
      ai.held['beef noodle soup'] = Completer();

      final entry = line.add('  beef noodle soup  ');
      await tester.pump();
      expect(ai.describedTexts, ['beef noodle soup']);
      expect(entry.state, DescribedState.estimating);
      expect(dao.meals, isEmpty, reason: 'no meal before its estimate');

      now = now.add(const Duration(minutes: 1));
      ai.held['beef noodle soup']!.complete();
      await drawn(tester);
      final meal = dao.meals.single;
      expect(meal.date, '2026-12-22');
      expect(meal.time, '07:05 PM');
      expect(meal.timestamp, '2026-12-22T19:05:00.000');
      expect(meal.source, MealSource.manualText);
      expect(meal.imageHash, isEmpty);
      expect(meal.analysis['meal_description'], 'Beef noodle soup');
      expect(meal.analysis['total_calories'], 650);
      expect(changes, 1);
      expect(told, [(entry, DescribedState.logged)]);
      expect(entry.meals.single.id, meal.id);
      expect(line.entries, isEmpty);
      expect(store.documents, isEmpty, reason: 'the words are not kept on');
    });

    testWidgets('on the day and time asked for', (tester) async {
      open().add('dumplings', day: '2026-12-20', time: '08:30 AM');
      await tester.pump();
      expect(dao.meals.single.date, '2026-12-20');
      expect(dao.meals.single.time, '08:30 AM');
    });

    testWidgets('one at a time, in their order', (tester) async {
      final line = open();
      ai.held['eggs'] = Completer();
      line
        ..add('eggs')
        ..add('salad');
      await tester.pump();
      expect(ai.describedTexts, ['eggs']);
      ai.held['eggs']!.complete();
      await tester.pump();
      expect(ai.describedTexts, ['eggs', 'salad']);
      expect(dao.meals, hasLength(2));
      expect({for (final m in dao.meals) m.timestamp}, hasLength(2),
          reason: 'each meal is told apart by it');
    });

    testWidgets('words that describe several meals are all of them',
        (tester) async {
      ai.nextDescribe = _meal('Eggs', 200, [('Salad', 300), ('Pizza', 900)]);
      final entry = open().add('eggs, later a salad, then pizza');
      await tester.pump();
      expect({for (final m in dao.meals) m.analysis['meal_description']},
          {'Eggs', 'Salad', 'Pizza'});
      expect({for (final m in dao.meals) m.timestamp}, hasLength(3));
      expect([for (final m in entry.meals) m.analysis['total_calories']],
          [200, 300, 900]);
      expect(describedLoggedLine(_en, entry, now: now),
          '3 meals logged — ~1,400 kcal');
    });
  });

  group('a request that fails', () {
    testWidgets('of another day, named meal by meal: each at its usual time',
        (tester) async {
      const words = 'yesterday: eggs for breakfast, a burger for lunch';
      ai.answers[words] = [
        _meal('Eggs', 200, [('Burger', 600)]),
        // More meals than the words name: the time they were sent with.
        _meal('Eggs', 200, [('Burger', 600), ('Coke', 90)]),
      ];
      final line = open();
      line.add(words, day: '2026-12-21', time: '08:00 AM');
      await tester.pumpAndSettle();
      expect([for (final meal in dao.saved) (meal.date, meal.time)],
          [('2026-12-21', '08:00 AM'), ('2026-12-21', '12:30 PM')]);
      line.add(words, day: '2026-12-21', time: '08:00 AM');
      await tester.pumpAndSettle();
      expect({for (final meal in dao.saved.skip(2)) meal.time}, {'08:00 AM'});
    });

    testWidgets('for the network goes out again by itself, twice',
        (tester) async {
      ai.answers['eggs'] = [_offline, _offline, _meal('Eggs', 200)];
      final line = open();
      final entry = line.add('eggs');
      await tester.pump();
      expect(ai.describedTexts, hasLength(1));
      expect(entry.state, DescribedState.estimating);
      expect(told, isEmpty, reason: 'nothing to do for the user yet');
      await tester.pump(DescribedMeals.pauses[0]);
      expect(ai.describedTexts, hasLength(2));
      await tester.pump(DescribedMeals.pauses[1]);
      expect(ai.describedTexts, hasLength(3));
      expect(dao.meals, hasLength(1));
    });

    testWidgets('three times is up to the user, who has the words and why',
        (tester) async {
      ai.nextDescribe = _offline;
      final line = open();
      final entry = line.add('eggs');
      for (final pause in DescribedMeals.pauses) {
        await tester.pump();
        await tester.pump(pause);
      }
      expect(ai.describedTexts, hasLength(3));
      expect(told, [(entry, DescribedState.failed)]);
      expect(line.entries.single.text, 'eggs');
      expect(reason(entry), _offline.error);
      expect(reason(entry, _zh), isNull,
          reason: 'worded in the language of then');
      await tester.pump(const Duration(minutes: 5));
      expect(ai.describedTexts, hasLength(3));

      // Retry gives it three tries again.
      line.retry(entry);
      await tester.pump();
      expect(ai.describedTexts, hasLength(4));
      expect(entry.state, DescribedState.estimating);
      expect(store.line.single['sends'], 1);
      await tester.pump(DescribedMeals.pauses[0]);
      expect(ai.describedTexts, hasLength(5));
      await tester.pump(DescribedMeals.pauses[1]);
      await drawn(tester);
      expect(ai.describedTexts, hasLength(6));
      expect(told, [
        (entry, DescribedState.failed),
        (entry, DescribedState.failed),
      ]);

      ai.nextDescribe = _meal('Eggs', 200);
      line.retry(entry);
      await drawn(tester);
      expect(ai.describedTexts, hasLength(7));
      expect(dao.meals, hasLength(1));
      expect(line.entries, isEmpty);
    });

    testWidgets('for a reason that stays is not sent again', (tester) async {
      ai.nextDescribe = _noFood;
      final entry = open().add('a rock');
      await tester.pump();
      await tester.pump(const Duration(minutes: 5));
      expect(ai.describedTexts, hasLength(1));
      expect(entry.state, DescribedState.failed);
      expect(last.waiting, 1, reason: 'its words are no meal yet');
      expect(dao.meals, isEmpty);
    });

    // The pause ends at 2:05 AM: in the evening that is tomorrow, after
    // midnight it is today, and then it is over.
    testWidgets('for the daily limit says when it ends, as of the moment it '
        'is read', (tester) async {
      now = DateTime(2026, 12, 22, 20, 30);
      settings
        ..isQuotaPaused = true
        ..quotaPauseUntil = DateTime(2026, 12, 23, 2, 5);
      ai.nextDescribe = _dayLimit;
      open().add('eggs');
      await tester.pump();
      expect(ai.describedTexts, hasLength(1));
      expect(reason(last.entries.single),
          _en.describedQuotaPausedLighter(
              'Tomorrow 2:05 AM', lighterGeminiModel));
      expect(reason(last.entries.single, _zh),
          _zh.describedQuotaPausedLighter('明天 02:05', lighterGeminiModel),
          reason: 'in any language');

      now = DateTime(2026, 12, 23, 0, 30);
      final entry = (await start(tester)).entries.single;
      expect(entry.state, DescribedState.failed);
      settings.model = lighterGeminiModel; // its own limit: nothing to offer
      settings.isQuotaPaused = true;
      expect(reason(entry), _en.errQuotaPausedText('Today 2:05 AM'));
      settings.isQuotaPaused = false; // it is over, or there is a new key
      expect(reason(entry), isNull, reason: 'nothing holds it any more');

      ai.nextDescribe = _noFood;
      last.retry(entry);
      await tester.pump();
      settings.isQuotaPaused = true;
      expect(reason(entry), _noFood.error);
      expect(store.line.single['paused'], isNull);
    });

    testWidgets('for the daily limit, or the key: they all go on together '
        'once that is put right', (tester) async {
      const badKey = DescribeOutcome(
          error: '❌ The provider rejected the API key.',
          help: DescribeHelp.settings);
      settings
        ..isQuotaPaused = true
        ..quotaPauseUntil = DateTime(2026, 12, 23, 2, 5);
      ai.answers
        ..['eggs'] = [_dayLimit]
        ..['salad'] = [badKey]
        ..['a rock'] = [_noFood];
      open()
        ..add('eggs')
        ..add('salad')
        ..add('a rock');
      await drawn(tester);
      // Also after a restart.
      final line = await start(tester);
      expect([for (final e in line.entries) e.help],
          [DescribeHelp.again, DescribeHelp.settings, DescribeHelp.again]);
      expect(ai.describedTexts, ['eggs', 'salad', 'a rock']);

      ai.describedTexts.clear();
      settings.isQuotaPaused = false;
      line.retryHeld();
      await drawn(tester);
      expect(ai.describedTexts, ['eggs', 'salad']);
      expect(line.entries.single.text, 'a rock');
      expect(dao.meals, hasLength(2));
    });

    testWidgets('after a minute of nothing is not sent again by itself: the '
        'user has read "Estimating…" for long enough', (tester) async {
      Future<int> sends({required bool left}) async {
        ai
          ..describedTexts.clear()
          ..answers['eggs'] = [_offline]
          ..held['eggs'] = Completer();
        final line = open();
        final entry = line.add('eggs');
        await tester.pump();
        if (left) {
          away(tester);
          await back(tester);
        }
        now = now.add(DescribedMeals.longSend);
        ai.held.remove('eggs')!.complete();
        await tester.pump();
        expect(entry.state,
            left ? DescribedState.estimating : DescribedState.failed);
        await tester.pump(DescribedMeals.pauses[0]);
        return ai.describedTexts.length;
      }

      expect(await sends(left: false), 1);
      // Away for a while, it is the phone that took the network.
      expect(await sends(left: true), 2);
    });

    testWidgets('with an error of the app itself stops nobody else',
        (tester) async {
      ai.breaks.add('eggs');
      final line = open();
      final eggs = line.add('eggs');
      line.add('salad');
      await drawn(tester);
      expect(eggs.state, DescribedState.failed);
      expect(reason(eggs), _en.nlSomethingWrong);
      expect(dao.meals, hasLength(1));
      expect(line.entries, [eggs]);
    });

    testWidgets('does not hold up the others', (tester) async {
      ai.answers['eggs'] = [_offline, _meal('Eggs', 200)];
      final line = open();
      line
        ..add('eggs')
        ..add('salad');
      await tester.pump();
      expect(ai.describedTexts, ['eggs', 'salad']);
      expect(dao.meals, hasLength(1));
      await tester.pump(DescribedMeals.pauses[0]);
      expect(dao.meals, hasLength(2));
    });

    testWidgets('while the app is away waits for its return', (tester) async {
      ai.answers['eggs'] = [_offline, _meal('Eggs', 200)];
      final line = open();
      ai.held['eggs'] = Completer();
      line.add('eggs');
      await tester.pump();
      away(tester);
      ai.held['eggs']!.complete();
      await tester.pump();
      await tester.pump(const Duration(minutes: 10));
      expect(ai.describedTexts, hasLength(1));
      await back(tester);
      expect(ai.describedTexts, hasLength(2));
      expect(dao.meals, hasLength(1));
    });

    testWidgets('while the app is away, where it began: it is sent again '
        'however long it took', (tester) async {
      ai.answers['salad'] = [_offline, _meal('Salad', 300)];
      ai.held['eggs'] = Completer();
      ai.held['salad'] = Completer();
      final line = open();
      line.add('eggs');
      final salad = line.add('salad');
      await tester.pump();
      away(tester);
      ai.held['eggs']!.complete();
      await tester.pump();
      expect(ai.describedTexts, ['eggs', 'salad'], reason: 'premise');
      now = now.add(DescribedMeals.longSend);
      ai.held.remove('salad')!.complete();
      await tester.pump();
      expect(salad.state, DescribedState.estimating);
      await back(tester);
      await tester.pump(DescribedMeals.pauses[0]);
      await drawn(tester);
      expect(ai.describedTexts, ['eggs', 'salad', 'salad']);
      expect(dao.meals, hasLength(2));
      expect([for (final (_, state) in told) state],
          everyElement(DescribedState.logged));
    });

    testWidgets('other words, for the same day and time', (tester) async {
      ai.answers['a rock'] = [_noFood];
      final line = open();
      final entry = line.add('a rock', day: '2026-12-20', time: '08:30 AM');
      await tester.pump();
      line.replace(entry, ' a rock cake ');
      expect(line.entries.single.state, DescribedState.estimating);
      await tester.pump();
      expect(ai.describedTexts, ['a rock', 'a rock cake']);
      expect(dao.meals.single.date, '2026-12-20');
      expect(dao.meals.single.time, '08:30 AM');
    });

    testWidgets('other words, for another day than before', (tester) async {
      ai.answers['a rock'] = [_noFood];
      ai.answers['yesterday: a stone'] = [_noFood];
      final line = open();
      final entry = line.add('a rock');
      await tester.pump();
      line.replace(entry, 'yesterday: a stone',
          day: '2026-12-21', time: '08:00 AM');
      await tester.pump();
      expect(entry.state, DescribedState.failed);
      expect((entry.day, entry.time), ('2026-12-21', '08:00 AM'));
      expect(line.hasOn('2026-12-21'), isTrue);
      expect(line.hasOn('2026-12-22'), isFalse);
      // Nothing that is no day or no clock is taken for one.
      line.replace(entry, 'yesterday: a stone cake',
          day: '2026-13-40', time: 'noonish');
      await tester.pump();
      expect((dao.meals.single.date, dao.meals.single.time),
          ('2026-12-21', '08:00 AM'));
    });
  });

  group('no answer of the AI is logged that cannot be right', () {
    Map<String, dynamic>? logged(Map<String, dynamic> answer) =>
        describedMealToLog(answer,
            day: '2026-12-22', time: '07:05 PM', now: now);

    test('without a calorie number', () {
      expect(logged({'meal_description': 'Tea'}), isNull);
      expect(
          logged({
            'meal_description': 'Tea',
            'total_calories': 'unknown',
            'food_items': [
              {'name': 'Tea', 'estimated_portion': '1 cup'},
            ],
          }),
          isNull);
    });

    test('with a number no meal has', () {
      expect(logged({'total_calories': 45000}), isNull);
      expect(logged({'total_calories': -5}), isNull);
      expect(logged({'total_calories': 400, 'total_fat_g': 9000}), isNull);
    });

    test('a 0 is one: water has none', () {
      expect(
          logged({'meal_description': 'Water', 'total_calories': 0})![
              'total_calories'],
          0);
    });

    test('totals it left out are those of its foods', () {
      final meal = logged({
        'meal_description': 'Lunch',
        'food_items': [
          {
            'name': 'Rice',
            'estimated_calories': 200,
            'protein_g': 4,
            'carbs_g': 45,
            'fat_g': 0,
          },
          {
            'name': 'Egg',
            'estimated_calories': 80,
            'protein_g': 6,
            'carbs_g': 0,
            'fat_g': 5.5,
          },
        ],
      })!;
      expect(meal['total_calories'], 280);
      expect(meal['total_protein_g'], 10);
      expect(meal['total_carbs_g'], 45);
      expect(meal['total_fat_g'], 5.5);
    });

    test('but never the sum of only some of them', () {
      for (final (total, soup) in [
        (null, null),
        (0, null),
        ('500-600', '300-400'),
      ]) {
        final foods = [
          {'name': 'Rice', 'estimated_calories': 200},
          {'name': 'Beef soup', 'estimated_calories': soup},
        ];
        expect(
            logged({
              'meal_description': 'Rice and soup',
              'total_calories': total,
              'food_items': foods,
            }),
            isNull,
            reason: '$total, soup $soup');
        // A total of its own is the meal's, whatever its foods lack.
        expect(
            logged({
              'meal_description': 'Rice and soup',
              'total_calories': 550,
              'food_items': foods,
            })!['total_calories'],
            550);
      }
    });

    test('a macro that only some of them have is not the meal\'s', () {
      final meal = logged({
        'meal_description': 'Chicken and rice',
        'total_calories': 650,
        'total_fat_g': 12,
        'food_items': [
          {'name': 'Chicken', 'estimated_calories': 400},
          {
            'name': 'Rice',
            'estimated_calories': 250,
            'protein_g': 4,
            'carbs_g': 44,
            'fat_g': 1,
          },
        ],
      })!;
      expect(meal['total_calories'], 650);
      expect(meal, isNot(contains('total_protein_g')));
      expect(meal, isNot(contains('total_carbs_g')));
      expect(meal['total_fat_g'], 12, reason: 'given');
    });

    test('and so is a total of 0 over foods that have some', () {
      expect(
          logged({
            'total_calories': 0,
            'food_items': [
              {'name': 'Rice', 'estimated_calories': 200},
              {'name': 'Egg', 'estimated_calories': 80},
            ],
          })!['total_calories'],
          280);
    });

    test('numbers in quotes are numbers; a long name is cut, not refused', () {
      // Each cook is five units long: the 300th is inside one.
      final meal = logged(
          {'meal_description': 'a${'👩‍🍳' * 200}', 'total_calories': '650'})!;
      expect(meal['total_calories'], 650);
      expect(meal['meal_description'], 'a${'👩‍🍳' * 59}');
    });

    test('nothing that only a photo, a lookup or the user can say', () {
      final meal = logged({
        'total_calories': 650,
        'capture': {'device': 'x'},
        'assist': {'brand': 'x'},
        'leftover': {'fraction': 0.5},
        'user_notes': [
          {'text': 'x'},
        ],
        'food_items': [
          {
            'name': 'Soup',
            'estimated_calories': 650,
            'published': true,
            'user': {'set': true},
          },
        ],
      })!;
      expect(meal.keys.toSet().intersection(
          {'capture', 'assist', 'leftover', 'user_notes'}), isEmpty);
      final food = (meal['food_items'] as List).single as Map;
      expect(food.keys.toSet().intersection({'published', 'user'}), isEmpty);
      expect(meal['total_calories'], 650);
    });

    testWidgets('one unusable meal of several: none of them, and the words '
        'stay', (tester) async {
      ai.answers['eggs, then cake'] = [
        _meal('Eggs', 200, [('Cake', 99999)]),
        _meal('Eggs', 200, [('Cake', 400)]),
      ];
      final line = open();
      final entry = line.add('eggs, then cake');
      await tester.pump();
      expect(dao.meals, isEmpty);
      expect(reason(entry), _en.describedUnusable);
      line.retry(entry);
      await tester.pump();
      expect(dao.meals, hasLength(2));
    });
  });

  group('a log that cannot be written', () {
    testWidgets('keeps the answer: Retry asks for no second one',
        (tester) async {
      dao.fails = phoneFull;
      final line = open();
      final entry = line.add('eggs');
      await tester.pump();
      expect(entry.state, DescribedState.failed);
      expect(reason(entry), _en.errStorageFull,
          reason: 'what the user can do about it');
      dao.fails = StateError('database is locked');
      line.retry(entry);
      await tester.pump();
      expect(reason(entry), _en.editorSaveFailed);
      dao.fails = null;
      line.retry(entry);
      await tester.pump();
      expect(ai.describedTexts, hasLength(1));
      expect(dao.meals, hasLength(1));
    });

    testWidgets('can be left: the x takes it out, and Undo brings it back '
        'with its answer', (tester) async {
      dao.fails = phoneFull;
      final line = open();
      final entry = line.add('eggs');
      await tester.pump();
      dao.fails = null;
      expect(line.remove(entry), isTrue);
      line.putBack(entry);
      expect(entry.state, DescribedState.failed);
      line.retry(entry);
      await tester.pump();
      expect(ai.describedTexts, hasLength(1));
      expect(dao.meals, hasLength(1));
    });

    testWidgets('and was all the same: the meal is not logged twice',
        (tester) async {
      dao
        ..fails = StateError('the answer to the write was lost')
        ..afterWriting = true;
      final line = open();
      final entry = line.add('eggs');
      await tester.pump();
      expect(entry.state, DescribedState.failed);
      expect(dao.meals, hasLength(1), reason: 'premise');
      dao.fails = null;
      line.retry(entry);
      await tester.pump();
      expect(ai.describedTexts, hasLength(1));
      expect(entry.meals.single.id, dao.meals.single.id);
    });

    testWidgets('and was all the same, and the day is changed: not logged '
        'twice either, also after a new start', (tester) async {
      dao
        ..fails = StateError('disk')
        ..afterWriting = true;
      final line = open();
      final entry = line.add('eggs');
      await tester.pump();
      expect(entry.state, DescribedState.failed);
      expect(dao.meals, hasLength(1));
      dao.unreadable = true;
      line.replace(entry, 'yesterday: eggs', day: '2026-12-21');
      await drawn(tester);
      expect(entry.state, DescribedState.failed);
      expect(store.line.single['before'], ['2026-12-22']);
      dao
        ..fails = null
        ..unreadable = false;
      final next = await start(tester);
      if (next.entries.isNotEmpty) next.retry(next.entries.single);
      await drawn(tester);
      expect(next.entries, isEmpty);
      expect(dao.meals, hasLength(1));
    });

    testWidgets('writes several meals together: none of them, then each once',
        (tester) async {
      ai.nextDescribe = _meal('Eggs', 200, [('Salad', 300), ('Pizza', 900)]);
      dao.fails = phoneFull;
      final line = open();
      final entry = line.add('eggs, later a salad, then pizza');
      await tester.pump();
      expect(dao.meals, isEmpty);
      expect(entry.state, DescribedState.failed);
      dao.fails = null;
      line.retry(entry);
      await tester.pump();
      expect([for (final m in dao.meals) m.analysis['meal_description']],
          ['Eggs', 'Salad', 'Pizza']);
      expect([for (final m in entry.meals) m.id],
          [for (final m in dao.meals) m.id]);
      expect(ai.describedTexts, hasLength(1));
    });

    testWidgets('its answer is not that of other words', (tester) async {
      dao.fails = phoneFull;
      final line = open();
      final entry = line.add('eggs');
      await tester.pump();
      dao.fails = null;
      ai.nextDescribe = _meal('Ham and eggs', 450);
      line.replace(entry, 'ham and eggs');
      await tester.pump();
      expect(dao.meals.single.analysis['total_calories'], 450);
    });
  });

  group('the AI consent', () {
    testWidgets('withdrawn since: nothing is sent', (tester) async {
      final line = open();
      ai.held['eggs'] = Completer();
      line.add('eggs');
      final second = line.add('salad');
      await tester.pump();
      settings.aiConsent = {};
      ai.held['eggs']!.complete();
      await tester.pump();
      expect(ai.describedTexts, ['eggs']);
      expect(second.state, DescribedState.failed);
      expect(reason(second), _en.aiConsentDeclined);
    });

    testWidgets('withdrawn before a failed one is sent again', (tester) async {
      ai.nextDescribe = _offline;
      final entry = open().add('eggs');
      await tester.pump();
      settings.aiConsent = {};
      await tester.pump(DescribedMeals.pauses[0]);
      expect(ai.describedTexts, hasLength(1));
      expect(entry.state, DescribedState.failed);
      // "Nothing was sent." would not be true: the words went out before.
      expect(reason(entry), isNull);
      expect(store.line.single['sent'], isTrue);

      final line = await start(tester);
      line.retry(line.entries.single);
      await tester.pump();
      expect(reason(line.entries.single), isNull);
      line.replace(line.entries.single, 'ham and eggs');
      await tester.pump();
      expect(reason(line.entries.single), _en.aiConsentDeclined,
          reason: 'these words never did');
      expect(ai.describedTexts, hasLength(1));
    });
  });

  group('taken out of the line', () {
    testWidgets('while it is estimated: no meal, whatever the answer',
        (tester) async {
      final line = open();
      ai.held['eggs'] = Completer();
      final entry = line.add('eggs');
      await tester.pump();
      expect(line.remove(entry), isTrue);
      expect(line.entries, isEmpty);
      ai.held['eggs']!.complete();
      await tester.pump();
      expect(dao.meals, isEmpty);
      expect(told, isEmpty);
      expect(store.documents, isEmpty);

      // Undo: the answer is there already.
      line.putBack(entry);
      await tester.pump();
      expect(ai.describedTexts, hasLength(1));
      expect(dao.meals, hasLength(1));
    });

    testWidgets('while it is estimated, and it fails: nothing is said of it, '
        'and Undo has the reason', (tester) async {
      final line = open();
      ai
        ..answers['a rock'] = [_noFood]
        ..held['a rock'] = Completer();
      final entry = line.add('a rock');
      await tester.pump();
      expect(line.remove(entry), isTrue);
      ai.held['a rock']!.complete();
      await drawn(tester);
      expect(told, isEmpty);
      expect(store.documents, isEmpty);
      line.putBack(entry);
      await drawn(tester);
      expect(entry.state, DescribedState.failed);
      expect(reason(entry), _noFood.error);
      expect(ai.describedTexts, hasLength(1));
      expect(store.line.single['failed'], isTrue);
    });

    // The own server is asked again for as long as it is busy.
    testWidgets('while it is estimated: the request is told that nobody waits '
        'for it, until Undo', (tester) async {
      final line = open();
      ai.held['eggs'] = Completer();
      final entry = line.add('eggs');
      await tester.pump();
      expect(ai.wanted!(), isTrue);
      line.remove(entry);
      expect(ai.wanted!(), isFalse);
      line.putBack(entry);
      expect(ai.wanted!(), isTrue);
      ai.held['eggs']!.complete();
      await drawn(tester);
    });

    testWidgets('not while its meal is being written: it is logged',
        (tester) async {
      dao.writing = Completer();
      final line = open();
      final entry = line.add('eggs');
      await tester.pump();
      expect(line.remove(entry), isFalse);
      expect(line.entries, [entry]);
      dao.writing!.complete();
      await drawn(tester);
      expect(dao.meals, hasLength(1));
      expect(told, [(entry, DescribedState.logged)]);
    });

    testWidgets('while it is estimated: the next one does not wait for it',
        (tester) async {
      final line = open();
      ai.held['eggs'] = Completer();
      final entry = line.add('eggs');
      line.add('salad');
      await tester.pump();
      expect(ai.describedTexts, ['eggs']);
      line.remove(entry);
      await tester.pump();
      expect(ai.describedTexts, ['eggs', 'salad']);
      expect(dao.meals, hasLength(1));

      // Undo joins the request that is still on its way.
      line.putBack(entry);
      await tester.pump();
      ai.held['eggs']!.complete();
      await tester.pump();
      expect(ai.describedTexts, ['eggs', 'salad']);
      expect(dao.meals, hasLength(2));
    });

    testWidgets('on a full phone: it is not back at the next start',
        (tester) async {
      ai.nextDescribe = _noFood;
      final line = open();
      final rock = line.add('a rock');
      line.add('a stone');
      await tester.pump();
      store.full = true;
      line.remove(rock);
      await tester.pump();
      expect([for (final e in store.line) e['text']], ['a stone']);
    });

    testWidgets('and back before the answer: one request, one meal',
        (tester) async {
      final line = open();
      ai.held['eggs'] = Completer();
      final entry = line.add('eggs');
      final after = line.add('salad');
      await tester.pump();
      line
        ..remove(entry)
        ..putBack(entry);
      expect(line.entries, [entry, after], reason: 'in its old place');
      ai.held['eggs']!.complete();
      await tester.pump();
      expect(ai.describedTexts, ['eggs', 'salad']);
      expect(dao.meals, hasLength(2));
    });

    testWidgets('and back: for the day and the time it had', (tester) async {
      ai.held['last night: eggs'] = Completer();
      final line = open();
      final entry = line.add('last night: eggs',
          day: '2026-12-21', time: '07:00 PM');
      await tester.pump();
      line
        ..remove(entry)
        ..putBack(entry);
      ai.held['last night: eggs']!.complete();
      await tester.pump();
      expect((dao.meals.single.date, dao.meals.single.time),
          ('2026-12-21', '07:00 PM'));
    });

    testWidgets('while it waits to go out again: it does not', (tester) async {
      ai.answers['eggs'] = [_offline];
      final line = open();
      final entry = line.add('eggs');
      await tester.pump();
      line.remove(entry);
      await tester.pump(const Duration(minutes: 1));
      expect(ai.describedTexts, hasLength(1));
      line.putBack(entry);
      await tester.pump();
      expect(ai.describedTexts, hasLength(2));
      expect(dao.meals, hasLength(1));
    });
  });

  group('the phone closes the app', () {
    testWidgets('over a description: it goes on at the next start',
        (tester) async {
      ai.held['eggs'] = Completer();
      open().add('eggs', day: '2026-12-20', time: '08:30 AM');
      await tester.pump();
      expect(store.line.single, {
        'text': 'eggs',
        'day': '2026-12-20',
        'time': '08:30 AM',
        'at': '2026-12-22T19:05:00.000',
        'sends': 1,
      });

      ai.held.clear();
      now = now.add(const Duration(hours: 9));
      await start(tester);
      final meal = dao.meals.single;
      expect(meal.date, '2026-12-20');
      expect(meal.time, '08:30 AM');
      expect(meal.timestamp, '2026-12-22T19:05:00.000');
      expect(store.documents, isEmpty);
    });

    testWidgets('right after a meal was written: it is not logged again',
        (tester) async {
      final kept = FakeLocalStore();
      ai.held['eggs'] = Completer();
      open().add('eggs');
      await tester.pump();
      kept.documents.addAll(store.documents);
      ai.held['eggs']!.complete();
      await tester.pump();
      expect(dao.meals, hasLength(1));

      store = kept; // the last write never landed
      final line = await start(tester);
      expect(line.entries, isEmpty);
      expect(ai.describedTexts, hasLength(1));
      expect(dao.meals, hasLength(1));
      expect(store.documents, isEmpty);
    });

    // The log writes over room it has; the line's document needs new room.
    testWidgets('on a full phone, after Retry has logged one: it is not back '
        'as failed', (tester) async {
      ai.nextDescribe = _noFood;
      final line = open();
      final eggs = line.add('eggs');
      line.add('a rock');
      await tester.pump();
      store.full = true;
      ai.nextDescribe = _meal('Eggs', 200);
      line.retry(eggs);
      await tester.pump();
      expect(dao.meals, hasLength(1));
      expect([for (final e in store.line) e['text']], ['eggs', 'a rock'],
          reason: 'premise: what is kept is what was');

      final again = await start(tester);
      expect([for (final e in again.entries) e.text], ['a rock']);
      expect(ai.describedTexts, ['eggs', 'a rock', 'eggs']);
    });

    testWidgets('right after several were written, and the log cannot be read '
        'at the start: none of them is logged again', (tester) async {
      ai.nextDescribe = _meal('Eggs', 200, [('Salad', 300), ('Pizza', 900)]);
      final kept = FakeLocalStore();
      ai.held['three'] = Completer();
      open().add('three');
      await tester.pump();
      kept.documents.addAll(store.documents);
      ai.held['three']!.complete();
      await tester.pump();
      expect(dao.meals, hasLength(3));

      dao.unreadable = true;
      store = kept;
      final line = await start(tester);
      final entry = line.entries.single;
      expect(entry.state, DescribedState.failed);
      expect(dao.meals, hasLength(3));
      dao.unreadable = false;
      line.retry(entry);
      await tester.pump();
      expect(dao.meals, hasLength(3));
      expect([for (final m in entry.meals) m.id],
          [for (final m in dao.meals) m.id]);
    });

    testWidgets('and the log cannot be read at the start: nothing is lost',
        (tester) async {
      ai.held['eggs'] = Completer();
      open().add('eggs');
      await tester.pump();
      dao.unreadable = true;
      final line = await start(tester);
      line.add('salad');
      await tester.pump();
      expect([for (final e in line.entries) e.text], ['eggs', 'salad']);
      expect([for (final e in store.line) e['text']], ['eggs', 'salad']);
    });

    testWidgets('each time over the same words: they are not sent at every '
        'start', (tester) async {
      ai.held['eggs'] = Completer();
      open().add('eggs');
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await start(tester);
      }
      expect(ai.describedTexts, hasLength(DescribedMeals.maxSends));
      final line = await start(tester);
      expect(line.entries.single.state, DescribedState.failed);
      expect(reason(line.entries.single), isNull);
    });

    testWidgets('one that failed is still there, with its reason',
        (tester) async {
      ai.nextDescribe = _noFood;
      open().add('a rock');
      await tester.pump();
      final line = open();
      var drawnAgain = 0;
      line.addListener(() => drawnAgain++);
      await line.resume();
      await tester.pump();
      expect(drawnAgain, greaterThan(0), reason: 'Today is there before it');
      final entry = line.entries.single;
      expect(entry.state, DescribedState.failed);
      expect(reason(entry), _noFood.error);
      await tester.pump(const Duration(minutes: 1));
      expect(ai.describedTexts, hasLength(1));
    });

    testWidgets('while the user changes its words: the new ones are kept, '
        'until they are sent or let go', (tester) async {
      ai.nextDescribe = _noFood;
      final first = open();
      final entry = first.add('a rock');
      await tester.pump();
      first.keepEdit(entry, 'a rock cake');
      await tester.pump();
      expect(entry.text, 'a rock', reason: 'the row says what was sent');
      expect(store.line.single['sent'], isNull, reason: 'these never were');

      var line = await start(tester);
      expect(line.entries.single.text, 'a rock cake');
      expect(line.entries.single.state, DescribedState.failed);
      expect(reason(line.entries.single), isNull,
          reason: 'that was about the old words');

      for (final none in [null, '  ', 'a rock']) {
        first
          ..keepEdit(entry, 'a rock cake')
          ..keepEdit(entry, none);
        await tester.pump();
        line = await start(tester);
        expect(line.entries.single.text, 'a rock');
        expect(reason(line.entries.single), _noFood.error);
      }
      // With the day the page showed for them.
      first.keepEdit(entry, 'yesterday: a rock cake',
          day: '2026-12-21', time: '08:00 AM');
      await tester.pump();
      expect(entry.day, '2026-12-22', reason: 'not sent yet');
      line = await start(tester);
      expect((line.entries.single.day, line.entries.single.time),
          ('2026-12-21', '08:00 AM'));

      ai.nextDescribe = _meal('Rock cake', 240);
      first
        ..keepEdit(entry, 'a rock cake')
        ..replace(entry, 'a rock cake')
        ..keepEdit(entry, null);
      await tester.pump();
      expect(dao.meals, hasLength(1));
      expect(store.documents, isEmpty);
    });

    testWidgets('a new one before the old ones are read: all are kept',
        (tester) async {
      ai.held['eggs'] = Completer();
      open().add('eggs');
      await tester.pump();
      store.slowRead = Completer();
      ai.held['salad'] = Completer();
      final line = open()..add('salad');
      await tester.pump();
      store.slowRead!.complete();
      await tester.pump();
      expect([for (final e in line.entries) e.text], ['eggs', 'salad']);
      expect([for (final e in store.line) e['text']], ['eggs', 'salad']);
    });

    testWidgets('a document that is none: an empty line, and it goes',
        (tester) async {
      for (final meals in [
        [1, null, {}, {'text': ' '}, {'text': 'eggs', 'day': '2026-02-31'}],
        [
          {'text': 'eggs', 'day': '2026-12-22', 'time': 'noon', 'at': 'x'},
        ],
      ]) {
        store.documents[DescribedMeals.document] = {
          'v': DescribedMeals.documentVersion,
          'meals': meals,
        };
        final line = await start(tester);
        expect(line.entries, isEmpty);
        expect(store.line, isEmpty);
      }
      expect(ai.describedTexts, isEmpty);
    });

    // Over the phone's own store, which refuses what it cannot keep.
    test('both one on its way and one that failed are in a real file',
        () async {
      final folder = Directory.systemTemp.createTempSync('described_meals_');
      addTearDown(() => folder.deleteSync(recursive: true));
      DescribedMeals phone() {
        final line = DescribedMeals(
            executor: ai,
            dao: dao,
            settings: settings,
            store: LocalNoBackupStore(
                root: () async => folder, createMissingDirectory: true),
            clock: () => now);
        addTearDown(line.dispose);
        return last = line;
      }

      ai
        ..answers['a rock'] = [_noFood]
        ..held['eggs'] = Completer();
      final first = phone()
        ..add('a rock', day: '2026-12-20', time: '08:30 AM')
        ..add('eggs');
      while (ai.describedTexts.length < 2) {
        await first.resume(); // each write has its turn
      }

      final kept = phone();
      await kept.resume();
      final [rock, eggs] = kept.entries;
      expect((rock.text, rock.day, rock.time),
          ('a rock', '2026-12-20', '08:30 AM'));
      expect(rock.state, DescribedState.failed);
      expect(reason(rock), _noFood.error);
      expect((eggs.text, eggs.day), ('eggs', '2026-12-22'));
      expect(eggs.state, DescribedState.estimating);
    });
  });

  group('what the user hears', () {
    testWidgets('nothing while a row in view says it; a logged one stays '
        'there for a moment', (tester) async {
      final line = open();
      ai.held['eggs'] = Completer();
      final entry = line.add('eggs');
      bool inView() => true;
      line.enter(entry, inView);
      await tester.pump();
      expect(line.waiting, 1);
      ai.held['eggs']!.complete();
      await drawn(tester);
      expect(told, isEmpty);
      expect(line.entries.single.state, DescribedState.logged);
      expect(store.documents, isEmpty, reason: 'nothing left to go on with');
      expect(line.waiting, 0);
      await tester.pump(DescribedMeals.loggedFor);
      expect(line.entries, isEmpty);
    });

    testWidgets('a logged row behind a question of the phone has its whole '
        'time after the answer', (tester) async {
      final line = open();
      final entry = line.add('eggs');
      line.enter(entry, () => true);
      await drawn(tester);
      expect(line.entries.single.state, DescribedState.logged);
      // The question for notifications, at the first meal.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(DescribedMeals.loggedFor * 3);
      expect(line.entries, [entry]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(DescribedMeals.loggedFor - const Duration(seconds: 1));
      expect(line.entries, [entry]);
      await tester.pump(const Duration(seconds: 1));
      expect(line.entries, isEmpty);
    });

    testWidgets('a row out of view says nothing: it is told', (tester) async {
      final line = open();
      final entry = line.add('eggs');
      line.enter(entry, () => false);
      await drawn(tester);
      expect(told, [(entry, DescribedState.logged)]);
      expect(line.entries, isEmpty);
    });

    testWidgets('nor does its row, which a screen reader would read out as '
        'well', (tester) async {
      final line = open();
      ai.held['eggs'] = Completer();
      final entry = line.add('eggs');
      line.enter(entry, () => false);
      await tester.pump();
      final shown = <DescribedState>[];
      line.addListener(
          () => shown.addAll([for (final e in line.entries) e.state]));
      ai.held['eggs']!.complete();
      await drawn(tester);
      expect(told, [(entry, DescribedState.logged)]);
      expect(shown, isEmpty);
    });

    // It stays: it is only not read out as well.
    testWidgets('the row of one that failed says it only where it is in view',
        (tester) async {
      ai.nextDescribe = _noFood;
      final line = open();
      var visible = false;
      final entry = line.add('a rock');
      line.enter(entry, () => visible);
      await drawn(tester);
      expect(told, [(entry, DescribedState.failed)]);
      expect(entry.saidElsewhere, isTrue);
      visible = true;
      line.retry(entry);
      expect(entry.saidElsewhere, isFalse);
      await drawn(tester);
      expect(entry.state, DescribedState.failed);
      expect(told, hasLength(1));
      expect(entry.saidElsewhere, isFalse);
    });

    testWidgets('its last row gone, a logged one goes too', (tester) async {
      final line = open();
      final entry = line.add('eggs');
      bool inView() => true;
      line.enter(entry, inView);
      await tester.pump();
      line.leave(entry, inView);
      expect(line.entries, isEmpty);
    });

    testWidgets('of what happened while the app was away: once it is back',
        (tester) async {
      ai.answers['a rock'] = [_noFood];
      final line = open();
      ai.held['eggs'] = Completer();
      final eggs = line.add('eggs');
      final rock = line.add('a rock');
      await tester.pump();
      away(tester);
      ai.held['eggs']!.complete();
      await tester.pump();
      expect(dao.meals, hasLength(1), reason: 'the work goes on');
      expect(told, isEmpty);
      await back(tester);
      expect(told,
          [(eggs, DescribedState.logged), (rock, DescribedState.failed)]);
    });

    testWidgets('a meal of another day is said with its day', (tester) async {
      final line = open();
      final today = line.add('eggs');
      final past = line.add('eggs', day: '2026-12-20');
      await tester.pump();
      expect(describedLoggedLine(_en, today, now: now),
          'Meal logged: Beef noodle soup — ~650 kcal');
      expect(describedLoggedLine(_en, past, now: now),
          'Meal logged for Sunday, Dec 20: Beef noodle soup — ~650 kcal');
      // Also when the words were several meals.
      ai.nextDescribe = _meal('Eggs', 200, [('Salad', 300)]);
      final several = line.add('eggs and a salad', day: '2026-12-20');
      await tester.pump();
      expect(describedLoggedLine(_en, several, now: now),
          '2 meals logged for Sunday, Dec 20 — ~500 kcal');
      expect(describedLoggedLine(_zh, several, now: now),
          '已记到12月20日周日：2 餐 —— 共约 500 千卡');
    });
  });

  testWidgets('an answer with another number of meals than the words name: '
      'the one time they all got is said', (tester) async {
    now = DateTime(2026, 12, 21, 21);
    const words = 'eggs for breakfast, soup for lunch, pizza for dinner';
    for (final (more, en, zh) in [
      (const <(String, int)>[],
        'Meal logged: Eggs — ~200 kcal', '已记录：Eggs —— 约 200 千卡'),
      (const [('Soup', 300), ('Pizza', 600), ('Chips', 100)],
        '4 meals logged — ~1,200 kcal', '已记录 4 餐 —— 共约 1,200 千卡'),
    ]) {
      final line = open();
      ai.nextDescribe = _meal('Eggs', 200, more);
      final entry = line.add(words, day: '2026-12-21', time: '08:00 AM');
      await tester.pump();
      expect({for (final meal in entry.meals) meal.time}, {'08:00 AM'});
      expect(describedLoggedLine(_en, entry, now: now), startsWith(en));
      expect(describedLoggedLine(_en, entry, now: now),
          endsWith('Could not match the times: logged at 8:00 AM.'));
      expect(describedLoggedLine(_zh, entry, now: now), startsWith(zh));
      expect(describedLoggedLine(_zh, entry, now: now),
          endsWith('没能分清各餐的时间，都记在 08:00。'));
    }
    // Nothing of it where each has its own, or the user chose Now.
    ai.nextDescribe = _meal('Eggs', 200, [('Soup', 300), ('Pizza', 600)]);
    final each = open().add(words, day: '2026-12-21', time: '08:00 AM');
    final atOnce = open().add('$words, chips');
    await tester.pump();
    for (final entry in [each, atOnce]) {
      expect(describedLoggedLine(_en, entry, now: now),
          '3 meals logged — ~1,100 kcal');
    }
  });

  group('the time the phone gives an app that is left', () {
    late List<String> runs;
    late Object? armFails;
    DescribedMeals guarded() {
      runs = [];
      armFails = null;
      final line = DescribedMeals(
          executor: ai,
          dao: dao,
          settings: settings,
          guard: (run) async {
            runs.add('begin');
            await run();
            runs.add('end');
          },
          afterLog: () async {
            await null;
            runs.add('summary of ${dao.meals.length}');
            if (armFails case final error?) throw error;
          },
          clock: () => now);
      addTearDown(line.dispose);
      return line;
    }

    testWidgets('is asked for each one and for the run, not for the pauses',
        (tester) async {
      ai.answers['eggs'] = [_offline, _meal('Eggs', 200)];
      final line = guarded()..add('eggs');
      await tester.pump();
      expect(runs, ['begin', 'begin', 'end', 'end'],
          reason: 'nothing logged, no summary to write');
      runs.clear();
      line.add('salad');
      await tester.pump();
      expect(runs, ['begin', 'begin', 'end', 'summary of 1', 'end']);
      runs.clear();
      await tester.pump(DescribedMeals.pauses[0]);
      expect(runs, ['begin', 'begin', 'end', 'summary of 2', 'end']);
    });

    testWidgets('a summary that cannot be written holds nothing up',
        (tester) async {
      final line = guarded();
      armFails = StateError('no notifications');
      line.add('eggs');
      await tester.pump();
      line.add('salad');
      await tester.pump();
      expect(dao.meals, hasLength(2));
      expect(runs.last, 'end');
    });
  });

  testWidgets('with no key, or past the day\'s limit, the page is told why',
      (tester) async {
    final line = open();
    expect(line.refusal(), isNull);
    ai.noteRefusalText = 'Add a key first.';
    expect(line.refusal(), 'Add a key first.');
  });
}

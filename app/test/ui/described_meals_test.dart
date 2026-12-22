// The line of the meals described in words (lib/ui/described_meals.dart):
// each is estimated and logged while the user goes on. No meal is lost and
// none is logged twice, whatever the network, the phone or the user does in
// between.
import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/local_store.dart';
import 'package:calorie_tracker/ui/described_meals.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'fakes.dart';

final _en = AppLocalizationsEn();
final _zh = AppLocalizationsZh();

/// The phone's store, in memory: it outlives a line, as a file outlives the
/// app. A document comes back as JSON gives it.
class _Store implements LocalNoBackupStore {
  final Map<String, Map<String, Object?>> documents = {};

  /// Holds a read until it completes.
  Completer<void>? slowRead;

  List<Map<String, Object?>> get line => [
        for (final e in documents[DescribedMeals.document]?['meals'] as List? ??
            const [])
          e as Map<String, Object?>,
      ];

  @override
  Future<Map<String, Object?>> read(String name, {int? version}) async {
    await slowRead?.future;
    return documents[name] ?? {};
  }

  @override
  Future<bool> write(String name, Map<String, Object?> document,
      {required int version}) async {
    documents[name] = document;
    return true;
  }

  @override
  Future<bool> delete(String name) async {
    documents.remove(name);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Answers each text from [answers], else like [FakeExecutor]. A text in
/// [held] waits for its completer.
class _Ai extends FakeExecutor {
  final Map<String, List<DescribeOutcome>> answers = {};
  final Map<String, Completer<void>> held = {};

  @override
  Future<DescribeOutcome> describeMeal(String text) async {
    describedTexts.add(text);
    final outcomes = answers[text];
    final outcome = outcomes == null || outcomes.isEmpty
        ? nextDescribe
        : outcomes.removeAt(0);
    await held[text]?.future;
    return outcome;
  }
}

/// A log whose writes fail while [full], from the [from]-th on.
class _Dao extends FakeDao {
  bool full = false;
  int from = 0;
  int writes = 0;

  @override
  Future<MealSaveResult> saveMealWithOutcome(Meal meal,
      {IngestionStatus? markStatus, String? ownerStamp}) async {
    if (full && writes++ >= from) throw StateError('database or disk is full');
    return super.saveMealWithOutcome(meal,
        markStatus: markStatus, ownerStamp: ownerStamp);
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

void main() {
  late _Dao dao;
  late _Ai ai;
  late FakeSettings settings;
  late _Store store;
  late List<(DescribedMeal, DescribedState)> told;
  late DateTime now;

  setUpAll(() => initializeDateFormatting());

  setUp(() {
    dao = _Dao();
    ai = _Ai();
    settings = FakeSettings();
    store = _Store();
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
    return line;
  }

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
      expect(entry.reasonIn(_en), _offline.error);
      expect(entry.reasonIn(AppLocalizationsZh()), isNull,
          reason: 'worded in the language of then');
      await tester.pump(const Duration(minutes: 5));
      expect(ai.describedTexts, hasLength(3));

      ai.nextDescribe = _meal('Eggs', 200);
      line.retry(entry);
      await drawn(tester);
      expect(ai.describedTexts, hasLength(4));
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
      expect(dao.meals, isEmpty);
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
          },
          {
            'name': 'Egg',
            'estimated_calories': 80,
            'protein_g': 6,
            'fat_g': 5.5,
          },
        ],
      })!;
      expect(meal['total_calories'], 280);
      expect(meal['total_protein_g'], 10);
      expect(meal['total_carbs_g'], 45);
      expect(meal['total_fat_g'], 5.5);
    });

    test('numbers in quotes are numbers; a long name is cut, not refused', () {
      final meal = logged(
          {'meal_description': '👩‍🍳' * 200, 'total_calories': '650'})!;
      expect(meal['total_calories'], 650);
      final name = meal['meal_description'] as String;
      expect(name.length, lessThanOrEqualTo(300));
      expect(name.characters.toSet(), {'👩‍🍳'}, reason: 'no torn character');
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
      expect(entry.reasonIn(_en), _en.describedUnusable);
      line.retry(entry);
      await tester.pump();
      expect(dao.meals, hasLength(2));
    });
  });

  group('a log that cannot be written', () {
    testWidgets('keeps the answer: Retry asks for no second one',
        (tester) async {
      dao.full = true;
      final line = open();
      final entry = line.add('eggs');
      await tester.pump();
      expect(entry.state, DescribedState.failed);
      expect(entry.reasonIn(_en), isNot(contains('database')));
      dao.full = false;
      line.retry(entry);
      await tester.pump();
      expect(ai.describedTexts, hasLength(1));
      expect(dao.meals, hasLength(1));
    });

    testWidgets('full halfway through several meals: each once in the end',
        (tester) async {
      ai.nextDescribe = _meal('Eggs', 200, [('Salad', 300), ('Pizza', 900)]);
      dao
        ..full = true
        ..from = 1;
      final line = open();
      final entry = line.add('eggs, later a salad, then pizza');
      await tester.pump();
      expect(dao.meals, hasLength(1));
      expect(entry.state, DescribedState.failed);
      dao.full = false;
      line.retry(entry);
      await tester.pump();
      expect([for (final m in dao.meals) m.analysis['meal_description']],
          unorderedEquals(['Eggs', 'Salad', 'Pizza']));
      expect(entry.meals, hasLength(3));
      expect(ai.describedTexts, hasLength(1));
    });

    testWidgets('its answer is not that of other words', (tester) async {
      dao.full = true;
      final line = open();
      final entry = line.add('eggs');
      await tester.pump();
      dao.full = false;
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
      expect(second.reasonIn(_en), _en.aiConsentDeclined);
    });

    testWidgets('withdrawn before a failed one is sent again', (tester) async {
      ai.nextDescribe = _offline;
      final entry = open().add('eggs');
      await tester.pump();
      settings.aiConsent = {};
      await tester.pump(DescribedMeals.pauses[0]);
      expect(ai.describedTexts, hasLength(1));
      expect(entry.state, DescribedState.failed);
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
      final kept = _Store();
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

    testWidgets('halfway through several meals: the rest are logged, once',
        (tester) async {
      ai.nextDescribe = _meal('Eggs', 200, [('Salad', 300), ('Pizza', 900)]);
      final kept = _Store();
      ai.held['three'] = Completer();
      open().add('three');
      await tester.pump();
      kept.documents.addAll(store.documents);
      dao
        ..full = true
        ..from = 2;
      ai.held['three']!.complete();
      await tester.pump();
      expect(dao.meals, hasLength(2));

      dao.full = false;
      store = kept;
      await start(tester);
      expect([for (final m in dao.meals) m.analysis['meal_description']],
          unorderedEquals(['Eggs', 'Salad', 'Pizza']));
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
      expect(line.entries.single.reasonIn(_en), isNull);
    });

    testWidgets('one that failed is still there, with its reason',
        (tester) async {
      ai.nextDescribe = _noFood;
      open().add('a rock');
      await tester.pump();
      final line = await start(tester);
      final entry = line.entries.single;
      expect(entry.state, DescribedState.failed);
      expect(entry.reasonIn(_en), _noFood.error);
      await tester.pump(const Duration(minutes: 1));
      expect(ai.describedTexts, hasLength(1));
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
        store.documents[DescribedMeals.document] = {'meals': meals};
        final line = await start(tester);
        expect(line.entries, isEmpty);
        expect(store.line, isEmpty);
      }
      expect(ai.describedTexts, isEmpty);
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
      ai.held['eggs']!.complete();
      await drawn(tester);
      expect(told, isEmpty);
      expect(line.entries.single.state, DescribedState.logged);
      expect(store.documents, isEmpty, reason: 'nothing left to go on with');
      expect(line.waiting, 0);
      await tester.pump(DescribedMeals.loggedFor);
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

  testWidgets('the run has the time the phone gives, not the pauses',
      (tester) async {
    final runs = <String>[];
    ai.answers['eggs'] = [_offline, _meal('Eggs', 200)];
    final line = DescribedMeals(
        executor: ai,
        dao: dao,
        settings: settings,
        guard: (run) async {
          runs.add('begin');
          await run();
          runs.add('end');
        },
        clock: () => now);
    addTearDown(line.dispose);
    line.add('eggs');
    await tester.pump();
    expect(runs, ['begin', 'end']);
    await tester.pump(DescribedMeals.pauses[0]);
    expect(runs, ['begin', 'end', 'begin', 'end']);
    expect(dao.meals, hasLength(1));
  });

  testWidgets('with no key, or past the day\'s limit, the page is told why',
      (tester) async {
    final line = open();
    expect(line.refusal(), isNull);
    ai.noteRefusalText = 'Add a key first.';
    expect(line.refusal(), 'Add a key first.');
  });
}

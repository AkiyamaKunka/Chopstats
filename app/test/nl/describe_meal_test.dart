// describeMeal (spec §9 app-only): free text → the analyses of NEW meals.
// The guarantees that matter:
//   * the prompt carries an EMPTY meals list, so the shared prompt's own
//     rule makes the intent deterministic — a description can never be
//     applied as a correction to an existing meal;
//   * nothing is saved (ui/described_meals.dart does that);
//   * nobody looks at the answer before it is logged, so a meal of it is
//     never left out without a word;
//   * every hostile reply shape degrades to a message, never a throw.
import 'package:calorie_tracker/services/nl/executor.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

Map<String, dynamic> foodAnalysis({num cal = 650}) => {
      'is_food': true,
      'meal_description': 'Beef noodle soup and two eggs',
      'total_calories': cal,
      'total_protein_g': 35,
      'total_carbs_g': 78,
      'total_fat_g': 20,
      'food_items': [
        {'name': 'Beef noodle soup', 'estimated_calories': 520},
        {'name': 'Boiled egg', 'estimated_calories': 130},
      ],
    };

void main() {
  late FakeDao dao;
  late FakeAnalyzer analyzer;
  late DefaultNlExecutor executor;

  setUp(() async {
    dao = FakeDao();
    analyzer = FakeAnalyzer();
    executor = DefaultNlExecutor(dao, analyzer, await testSettings());
  });

  test('returns the analysis WITHOUT saving anything', () async {
    analyzer.next = {'intent': 'new_meal', 'analysis': foodAnalysis()};
    final out = await executor.describeMeal('beef noodle soup and two eggs');
    expect(out.ok, isTrue);
    expect(out.analysis!['total_calories'], 650);
    expect(dao.savedMeals, isEmpty);
    expect(dao.meals, isEmpty);
  });

  test('the prompt carries an EMPTY meals list — never a correction target',
      () async {
    // Seed real meals: handleText would offer these as correction targets.
    dao.seed('Existing lunch', 700);
    dao.seed('Existing dinner', 900);
    analyzer.next = {'intent': 'new_meal', 'analysis': foodAnalysis()};
    await executor.describeMeal('a latte');
    final prompt = analyzer.lastPrompt!;
    expect(prompt, contains('a latte'));
    expect(prompt, isNot(contains('Existing lunch')),
        reason: 'a described meal must not be matchable to an existing one');
    expect(prompt, isNot(contains('Existing dinner')));
  });

  test('works with non-English input (prompt is multilingual)', () async {
    analyzer.next = {'intent': 'new_meal', 'analysis': foodAnalysis(cal: 480)};
    final out = await executor.describeMeal('一碗牛肉面加一个鸡蛋');
    expect(out.ok, isTrue);
    expect(analyzer.lastPrompt, contains('一碗牛肉面加一个鸡蛋'));
    expect(out.analysis!['total_calories'], 480);
  });

  test('food_items are sanitized (§3.5)', () async {
    analyzer.next = {
      'intent': 'new_meal',
      'analysis': {
        'is_food': true,
        'total_calories': 100,
        'food_items': [
          {'name': 'ok'},
          'not a map',
          42,
        ],
      },
    };
    final out = await executor.describeMeal('something');
    expect(out.analysis!['food_items'], hasLength(1));
  });

  test('a bare-array reply still yields the new meal (§4.1 normalization)',
      () async {
    analyzer.next = {
      'actions': [
        {'intent': 'chat', 'message': 'hmm'},
        {'intent': 'new_meal', 'analysis': foodAnalysis(cal: 300)},
      ],
    };
    final out = await executor.describeMeal('two eggs');
    expect(out.analysis!['total_calories'], 300);
  });

  test('non-food, empty text, and unusable replies give messages not throws',
      () async {
    expect((await executor.describeMeal('   ')).error, contains('what you ate'));

    analyzer.next = {
      'intent': 'new_meal',
      'analysis': {'is_food': false}
    };
    expect((await executor.describeMeal('a rock')).error,
        contains("couldn't detect food"));

    analyzer.next = {'intent': 'chat', 'message': 'hello'};
    expect((await executor.describeMeal('hi')).ok, isFalse);

    analyzer.next = null; // analyzer folds transport/parse failures to null
    expect((await executor.describeMeal('eggs')).error, contains('Error'));

    analyzer.throwOnText = true; // belt and braces: never propagates
    expect((await executor.describeMeal('eggs')).error, contains('Error'));
  });

  test('several described meals: every one of them',
      () async {
    analyzer.next = {
      'intent': 'multi',
      'actions': [
        {'intent': 'new_meal', 'analysis': foodAnalysis(cal: 400)},
        {'intent': 'new_meal', 'analysis': foodAnalysis(cal: 250)},
      ],
    };
    final out = await executor.describeMeal(
        'eggs for breakfast, then a salad for lunch');
    expect([for (final m in out.meals) m['total_calories']], [400, 250],
        reason: 'dropping one silently under-counts the day');
  });

  group('no meal of the answer is left out without a word', () {
    Map<String, dynamic> meals(int n) => {
          'intent': 'multi',
          'actions': <Map<String, dynamic>>[
            for (var i = 1; i <= n; i++)
              {'intent': 'new_meal', 'analysis': foodAnalysis(cal: 100 + i)},
          ],
        };

    test('six are six (Fix meals takes five changes at once)', () async {
      analyzer.next = meals(6);
      final out = await executor.describeMeal('what I ate on the trip');
      expect(out.meals, hasLength(6));
    });

    test('one that cannot be read makes the answer unusable', () async {
      for (final broken in <Object?>[
        null,
        'eggs, about 200 kcal',
        {'meal_description': 'Eggs', 'total_calories': 200},
      ]) {
        final reply = meals(1);
        (reply['actions'] as List)
            .add({'intent': 'new_meal', 'analysis': broken});
        analyzer.next = reply;
        final out = await executor.describeMeal('a soup, then eggs');
        expect(out.ok, isFalse, reason: '$broken');
        expect(out.error, contains('could not be used'), reason: '$broken');
        expect(out.passing, isFalse, reason: 'paid for once');
      }
    });

    // The shared prompt allows five actions a message, for the chat.
    test('and the AI is told that five are not the most', () async {
      analyzer.next = meals(6);
      await executor.describeMeal('what I ate on the trip');
      expect(analyzer.lastPrompt,
          contains('return a "new_meal" action for every one of them, up to 20.'));
      await executor.handleText('what I ate on the trip');
      expect(analyzer.lastPrompt, isNot(contains('up to 20')),
          reason: 'Fix meals still takes five');
    });

    test('nor one the AI gave in another shape', () async {
      final meal = {'intent': 'new_meal', 'analysis': foodAnalysis()};
      for (final (what, reply) in <(String, Map<String, dynamic>)>[
        (
          'the first meal, and all of them in a list',
          {
            ...meal,
            'actions': [
              meal,
              {'intent': 'new_meal', 'analysis': foodAnalysis(cal: 250)},
            ],
          }
        ),
        (
          'the first meal, and the other one alone in a list',
          {
            ...meal,
            'actions': [
              {'intent': 'new_meal', 'analysis': foodAnalysis(cal: 250)},
            ],
          }
        ),
        (
          'one of two equal meals, and both in a list',
          {
            ...meal,
            'actions': [meal, meal],
          }
        ),
        (
          'a weight, and the meal in a list',
          {
            'intent': 'log_weight',
            'weight_kg': 70,
            'actions': [meal],
          }
        ),
        (
          'a list with a sentence in it',
          {
            'intent': 'multi',
            'actions': [meal, 'and two eggs, about 200 kcal'],
          }
        ),
        for (final intent in [null, 'new_meals', 'correction'])
          (
            'a meal that is called $intent',
            {
              'intent': 'multi',
              'actions': [
                meal,
                {'intent': ?intent, 'analysis': foodAnalysis(cal: 250)},
              ],
            }
          ),
        (
          'a meal under another name that does not say it is food',
          {
            'intent': 'multi',
            'actions': [
              meal,
              {
                'intent': 'correction',
                'analysis': {...foodAnalysis(cal: 250)}..remove('is_food'),
              },
            ],
          }
        ),
      ]) {
        analyzer.next = reply;
        final out = await executor.describeMeal('a soup, then eggs');
        expect(out.ok, isFalse, reason: what);
        expect(out.error, contains('could not be used'), reason: what);
      }
    });

    test('what is there twice, or is no meal, takes none away', () async {
      final meal = {'intent': 'new_meal', 'analysis': foodAnalysis()};
      for (final (what, reply) in <(String, Map<String, dynamic>)>[
        (
          'the meal, and it alone in a list',
          {
            ...meal,
            'actions': [meal],
          }
        ),
        (
          'the meal, and a weight with an empty meal in a list',
          {
            ...meal,
            'actions': [
              {
                'intent': 'log_weight',
                'weight_kg': 70,
                'analysis': {'is_food': false, 'food_items': []},
              },
            ],
          }
        ),
        (
          'steps the AI took',
          {
            ...meal,
            'actions': ['read the words', 'summed them up'],
          }
        ),
        (
          'a weight beside it',
          {
            'intent': 'multi',
            'actions': [
              meal,
              {'intent': 'log_weight', 'weight_kg': 70},
              {'intent': 'chat', 'reply': 'Enjoy!'},
            ],
          }
        ),
      ]) {
        analyzer.next = reply;
        final out = await executor.describeMeal('a soup; I weigh 70 kg');
        expect(out.meals, hasLength(1), reason: what);
      }
    });

    // A service without a JSON mode may put the answer in quotes.
    test('what is no food is none, also when that is said in quotes',
        () async {
      for (final no in [false, 'false', 'No']) {
        for (final intent in ['new_meal', 'correction']) {
          final reply = meals(1);
          (reply['actions'] as List).add({
            'intent': intent,
            'analysis': {'is_food': no},
          });
          analyzer.next = reply;
          final out = await executor.describeMeal('a soup and a rock');
          expect(out.meals, hasLength(1), reason: '$intent $no');
        }

        analyzer.next = {
          'intent': 'new_meal',
          'analysis': {...foodAnalysis(cal: 0), 'is_food': no},
        };
        final none = await executor.describeMeal('skipped breakfast');
        expect(none.ok, isFalse, reason: '$no');
        expect(none.error, contains("couldn't detect food"), reason: '$no');
      }
      analyzer.next = {
        'intent': 'new_meal',
        'analysis': {...foodAnalysis(), 'is_food': 'true'},
      };
      expect((await executor.describeMeal('eggs')).ok, isTrue);
    });

    test('an answer that ran away is none', () async {
      analyzer.next = meals(40);
      expect((await executor.describeMeal('eggs')).error,
          contains('could not be used'));
    });
  });

  test('a single meal comes alone', () async {
    analyzer.next = {'intent': 'new_meal', 'analysis': foodAnalysis()};
    final out = await executor.describeMeal('eggs');
    expect(out.meals, [out.analysis]);
  });

  test('a quota pause refuses BEFORE any model call', () async {
    final settings = await testSettings();
    await settings.setQuotaPauseUntil(
        DateTime.now().add(const Duration(hours: 3)));
    final paused = DefaultNlExecutor(dao, analyzer, settings);
    final out = await paused.describeMeal('eggs');
    expect(out.ok, isFalse);
    expect(out.passing, isFalse, reason: 'not before the limit ends');
    expect(out.quotaPaused, isTrue, reason: 'its end is worded again later');
    expect(out.error, isNot(contains('\n')), reason: 'a row shows it');
    expect(analyzer.lastPrompt, isNull, reason: 'no model call while paused');
  });

  // What may work a moment later is sent again by the line of described
  // meals (ui/described_meals.dart); what would fail again is not.
  test('a failure says whether it may pass', () async {
    analyzer.next = null;
    final lost = await executor.describeMeal('eggs');
    expect(lost.passing, isTrue,
        reason: 'no answer: the network, a busy service');
    expect(lost.quotaPaused, isFalse);
    analyzer.next = {'intent': 'chat', 'reply': 'hi'};
    expect((await executor.describeMeal('a rock')).passing, isFalse,
        reason: 'no food in the words');
  });
}

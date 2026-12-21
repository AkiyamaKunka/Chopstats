/// NL executor pins (spec §4.10): Dart mirrors of the named Python tests in
/// tests/test_telegram_bot.py. The compound pins reproduce the exact
/// 2026-07-16 production crash-loop payloads.
library;

import 'package:calorie_tracker/core/coerce.dart'
    show finiteAnalysis, formatClock, isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart'
    show applyLeftover, leftoverBase;
import 'package:calorie_tracker/services/nl/executor.dart';
import 'package:calorie_tracker/services/photo/coverage.dart'
    show CoverageAuditor;
import 'package:calorie_tracker/services/photo/glasses.dart'
    show isMetaGlassesAnalysis, metaGlassesDevice;
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/units.dart'
    show fmtBodyValue, kgToLb, lbToKg, weightForDisplay;
import 'package:flutter_test/flutter_test.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary, bytesOf;
import 'fakes.dart';

const Map<String, dynamic> roastDuckAnalysis = {
  'is_food': true,
  'meal_description': '烧鸭饭',
  'total_calories': 780,
  'total_protein_g': 35,
  'total_carbs_g': 90,
  'total_fat_g': 28,
  'food_items': [
    {'name': '烧鸭饭', 'estimated_calories': 780, 'protein_g': 35, 'carbs_g': 90, 'fat_g': 28},
  ],
};

/// A model whose answer comes back after [duringCall] ran: a write that
/// lands while the request is out.
class _AnswersAfter extends FakeAnalyzer {
  _AnswersAfter(this.duringCall);
  final Future<void> Function() duringCall;

  @override
  Future<Map<String, dynamic>?> textIntent(String prompt) async {
    final answer = await super.textIntent(prompt);
    await duringCall();
    return answer;
  }
}

/// A store where [write] lands just before the [at]th read of a meal's
/// row: a writer that gets in between two actions of one reply.
class _WritesBeforeRead extends FakeDao {
  _WritesBeforeRead(this.at, this.write);
  final int at;
  final Future<void> Function() write;
  int reads = 0;

  @override
  Future<MealSnapshot?> mealSnapshot(int mealId) async {
    if (++reads == at) await write();
    return super.mealSnapshot(mealId);
  }
}

/// A weight as the reply prints it: '68', '74.8'.
String _shownKg(double kg) =>
    kg == kg.truncateToDouble() ? '${kg.toInt()}' : '$kg';

void main() {
  late FakeDao dao;
  late FakeAnalyzer analyzer;
  late AppSettings settings;
  late DefaultNlExecutor exec;

  setUp(() async {
    dao = FakeDao();
    analyzer = FakeAnalyzer();
    settings = await testSettings();
    exec = createExecutor(dao, analyzer, settings) as DefaultNlExecutor;
  });

  /// Breakfast/lunch/dinner; returns (breakfastId, lunchId, dinnerId).
  (int, int, int) seedThreeMeals() => (
        dao.seed('白粥', 150, time: '08:00 AM'),
        dao.seed('面条', 550, time: '12:30 PM'),
        dao.seed('米饭', 400, time: '07:00 PM'),
      );

  group('normalizeActions (spec §4.1)', () {
    test('single object becomes a one-action list', () {
      final actions = normalizeActions({'intent': 'chat', 'reply': 'hi'});
      expect(actions, hasLength(1));
      expect(actions.single['reply'], 'hi');
    });

    test('multi object uses its actions list', () {
      final actions = normalizeActions({
        'intent': 'multi',
        'actions': [
          {'intent': 'chat', 'reply': 'a'},
          {'intent': 'chat', 'reply': 'b'},
        ],
      });
      expect(actions.map((a) => a['reply']), ['a', 'b']);
    });

    test('bare array is used as the items (production regression shape)', () {
      final actions = normalizeActions([
        {'intent': 'correction', 'meal_index': 1},
        {'intent': 'delete', 'meal_indices': [2]},
      ]);
      expect(actions.map((a) => a['intent']), ['correction', 'delete']);
    });

    test('dict with actions and an UNRECOGNIZED intent uses the actions', () {
      final actions = normalizeActions({
        'intent': 'do_stuff',
        'actions': [
          {'intent': 'chat', 'reply': 'x'},
        ],
      });
      expect(actions.single['reply'], 'x');
    });

    test('real single intent wins over hallucinated actions', () {
      // Mirrors test_nl_single_intent_wins_over_hallucinated_actions.
      final actions = normalizeActions({
        'intent': 'correction',
        'meal_index': 1,
        'actions': [
          {'step': 'recalculate'},
          {'step': 'update'},
        ],
      });
      expect(actions, hasLength(1));
      expect(actions.single['intent'], 'correction');
    });

    test('list/map-valued intent must not throw (unhashable-intent guard)', () {
      final actions = normalizeActions({
        'intent': [1, 2],
        'actions': [
          {'intent': 'chat', 'reply': 'from actions'},
        ],
      });
      expect(actions.single['reply'], 'from actions');
    });

    test('unusable shapes yield [] and non-map entries are dropped', () {
      expect(normalizeActions('just a string'), isEmpty);
      expect(normalizeActions(42), isEmpty);
      expect(normalizeActions(null), isEmpty);
      expect(normalizeActions([]), isEmpty);
      expect(normalizeActions(['a', 3]), isEmpty);
      expect(
        normalizeActions([
          'junk',
          {'intent': 'chat', 'reply': 'kept'},
          7,
        ]).single['reply'],
        'kept',
      );
    });

    test('caps at NL_MAX_ACTIONS keeping the first 5', () {
      // Mirrors test_nl_compound_caps_at_max_actions.
      final actions = normalizeActions({
        'intent': 'multi',
        'actions': [for (var i = 0; i < 8; i++) {'intent': 'chat', 'reply': 'reply $i'}],
      });
      expect(actions.map((a) => a['reply']),
          [for (var i = 0; i < nlMaxActions; i++) 'reply $i']);
    });

    test('duplicate delete actions merge meal_indices into the first', () {
      // Mirrors test_nl_compound_duplicate_delete_actions_merge_into_one.
      final actions = normalizeActions({
        'intent': 'multi',
        'actions': [
          {'intent': 'delete', 'meal_indices': [0], 'reason': '第一顿'},
          {'intent': 'chat', 'reply': 'hi'},
          {'intent': 'delete', 'meal_indices': [2], 'reason': '第三顿'},
          {'intent': 'delete', 'meal_indices': 'not-a-list'},
        ],
      });
      final deletes = actions.where((a) => a['intent'] == 'delete');
      expect(deletes, hasLength(1));
      expect(deletes.single['meal_indices'], [0, 2]);
      expect(actions, hasLength(2)); // merged delete + chat
    });
  });

  group('coerceMealIndex (spec §4.3)', () {
    test('hostile index shapes coerce or reject, never throw', () {
      expect(coerceMealIndex(true), isNull);
      expect(coerceMealIndex(false), isNull);
      expect(coerceMealIndex(2), 2);
      expect(coerceMealIndex(2.0), 2);
      expect(coerceMealIndex(2.5), isNull);
      expect(coerceMealIndex(double.nan), isNull);
      expect(coerceMealIndex(double.infinity), isNull);
      expect(coerceMealIndex(' 3 '), 3);
      expect(coerceMealIndex('-1'), -1);
      expect(coerceMealIndex('abc'), isNull);
      expect(coerceMealIndex([1]), isNull);
      expect(coerceMealIndex({'i': 1}), isNull);
      expect(coerceMealIndex(null), isNull);
    });
  });

  group('compound execution (spec §4.1/§4.2/§4.9)', () {
    test('bare-array correction+delete crash regression executes both', () async {
      // Mirrors test_nl_compound_bare_array_crash_regression: the exact
      // 2026-07-16 payload shape for「我是说第二顿饭是烧鸭饭 你重新准确算一下
      // 第二顿饭 删除第三顿饭」.
      final (_, lunchId, dinnerId) = seedThreeMeals();
      final snapshot = await dao.recentMeals();

      final replies = await exec.executeParsed([
        {'intent': 'correction', 'meal_index': 1, 'reason': '第二顿饭改为烧鸭饭', 'analysis': roastDuckAnalysis},
        {'intent': 'delete', 'meal_indices': [2], 'reason': '用户要求删除第三顿饭'},
      ], '我是说第二顿饭是烧鸭饭 你重新准确算一下第二顿饭 删除第三顿饭', snapshot);

      // Lunch corrected in-place by DB id.
      expect(dao.byId(lunchId).analysis['meal_description'], '烧鸭饭');
      expect(dao.byId(lunchId).analysis['total_calories'], 780);
      expect(dao.byId(lunchId).corrected, isTrue);
      // Nothing deleted before the user confirms.
      expect(dao.meals, hasLength(3));
      expect(dao.deletedIds, isEmpty);
      // Correction reply, then the delete confirmation staging.
      expect(replies, hasLength(2));
      expect(replies[0].text, contains('✏️'));
      expect(replies[0].text, contains('烧鸭饭'));
      expect(replies[0].text, contains('(+230)'));
      expect(replies[1].needsDeleteConfirmation, isTrue);
      expect(replies[1].pendingDeleteIds, [dinnerId]);
    });

    test('multi object shape end-to-end through handleText', () async {
      // Mirrors test_nl_compound_multi_object_shape.
      final (_, lunchId, dinnerId) = seedThreeMeals();
      analyzer.next = {
        'intent': 'multi',
        'actions': [
          {'intent': 'correction', 'meal_index': 1, 'reason': '改为烧鸭饭', 'analysis': roastDuckAnalysis},
          {'intent': 'delete', 'meal_indices': [2], 'reason': '删除第三顿'},
        ],
        'reply': '正在更正第二顿并删除第三顿',
      };

      final replies = await exec.handleText('第二顿是烧鸭饭，删除第三顿');

      expect(dao.byId(lunchId).analysis['meal_description'], '烧鸭饭');
      expect(dao.meals, hasLength(3));
      expect(replies.last.needsDeleteConfirmation, isTrue);
      expect(replies.last.pendingDeleteIds, [dinnerId]);
      expect(replies.last.pendingDeleteLabels.single, contains('米饭'));
    });

    test('caps runaway actions at 5 replies', () async {
      analyzer.next = {
        'intent': 'multi',
        'actions': [for (var i = 0; i < 8; i++) {'intent': 'chat', 'reply': 'reply $i'}],
      };
      final replies = await exec.handleText('hello hello');
      expect(replies.map((r) => r.text), [for (var i = 0; i < 5; i++) 'reply $i']);
    });

    test('duplicate deletes stage ONE confirmation holding both meals', () async {
      // Mirrors test_nl_compound_duplicate_delete_actions_merge_into_one.
      final (breakfastId, _, dinnerId) = seedThreeMeals();
      analyzer.next = {
        'intent': 'multi',
        'actions': [
          {'intent': 'delete', 'meal_indices': [0], 'reason': '第一顿'},
          {'intent': 'delete', 'meal_indices': [2], 'reason': '第三顿'},
        ],
      };
      final replies = await exec.handleText('删除第一顿和第三顿');
      final confirms = replies.where((r) => r.needsDeleteConfirmation).toList();
      expect(confirms, hasLength(1));
      expect(confirms.single.pendingDeleteIds..sort(),
          [breakfastId, dinnerId]..sort());
      expect(dao.meals, hasLength(3)); // nothing deleted before confirm
    });

    test('partial failure continues and reports k of N', () async {
      // Mirrors test_nl_compound_partial_failure_continues.
      seedThreeMeals();
      dao.throwOnUpdate = true;
      analyzer.next = {
        'intent': 'multi',
        'actions': [
          {'intent': 'correction', 'meal_index': 0, 'analysis': roastDuckAnalysis},
          {'intent': 'chat', 'reply': 'still here'},
        ],
      };
      final replies = await exec.handleText('fix and chat');
      final texts = replies.map((r) => r.text).toList();
      expect(texts, contains('still here'));
      expect(texts.last,
          '⚠️ 1 of 2 requested action(s) failed — the rest were applied.');
    });

    test('all-failed wording never claims partial success', () async {
      // Mirrors test_nl_compound_all_failed_wording_never_claims_partial_success.
      seedThreeMeals();
      dao.throwOnUpdate = true;
      analyzer.next = {
        'intent': 'multi',
        'actions': [
          {'intent': 'correction', 'meal_index': 0, 'analysis': roastDuckAnalysis},
          {'intent': 'correction', 'meal_index': 1, 'analysis': roastDuckAnalysis},
        ],
      };
      final replies = await exec.handleText('fix them both');
      expect(replies, hasLength(1));
      expect(replies.single.text, contains('All 2 requested actions failed'));
      expect(replies.single.text, isNot(contains('the rest were applied')));
    });

    test('a single failing action uses the singular wording', () async {
      seedThreeMeals();
      dao.throwOnUpdate = true;
      analyzer.next = {'intent': 'correction', 'meal_index': 0, 'analysis': roastDuckAnalysis};
      final replies = await exec.handleText('fix it');
      expect(replies.single.text, '❌ That request failed. Please try again.');
    });

    test('unusable response shapes reply gracefully', () async {
      // Mirrors test_nl_unusable_response_shapes_reply_gracefully.
      for (final payload in ['just a string', 42, <dynamic>[], ['a', 3], null]) {
        final replies = await exec.executeParsed(payload, 'gibberish request', []);
        expect(replies.single.text, contains("couldn't work out what to do"));
      }
    });

    test('unrecognized or non-string intents fall back to chat', () async {
      // Mirrors test_nl_unhashable_or_nonstring_intent_falls_back_to_chat.
      for (final intent in ['muse', [1, 2], {'x': 1}, 7, null]) {
        final replies = await exec.executeParsed(
            {'intent': intent, 'reply': 'fallback reply'}, 'hm', []);
        expect(replies.single.text, 'fallback reply');
      }
    });
  });

  group('correction (spec §4.4)', () {
    test('updates the exact snapshot row by DB id', () async {
      // Mirrors test_correction_by_index_updates_the_exact_five_day_old_row.
      final (_, lunchId, _) = seedThreeMeals();
      analyzer.next = {'intent': 'correction', 'meal_index': 1, 'analysis': roastDuckAnalysis};
      await exec.handleText('第二顿是烧鸭饭');
      expect(dao.updates.single.$1, lunchId);
      expect(dao.byId(lunchId).analysis['total_calories'], 780);
    });

    test('empty database refuses', () async {
      analyzer.next = {'intent': 'correction', 'meal_index': 0, 'analysis': roastDuckAnalysis};
      final replies = await exec.handleText('fix meal 0');
      expect(replies.single.text,
          '❌ Cannot correct because no meals are logged recently.');
    });

    test('hostile index shapes never crash, reply shows the raw value', () async {
      // Mirrors test_nl_correction_hostile_index_never_crashes and
      // test_nl_correction_invalid_index_reply_escapes_model_meal_index.
      seedThreeMeals();
      for (final bad in ['abc', 99, -1, 2.5, true, null, [0], {'i': 0}]) {
        final replies = await exec.executeParsed(
            {'intent': 'correction', 'meal_index': bad, 'analysis': roastDuckAnalysis},
            'fix', await dao.recentMeals());
        expect(replies.single.text, contains('Invalid meal index'));
        expect(replies.single.text, contains('You have 3 recent meals'));
        expect(dao.updates, isEmpty);
      }
    });

    test('invalid-index reply truncates the model value to 40 chars', () async {
      seedThreeMeals();
      final hostile = '<b>${'x' * 100}</b>';
      final replies = await exec.executeParsed(
          {'intent': 'correction', 'meal_index': hostile, 'analysis': roastDuckAnalysis},
          'fix', await dao.recentMeals());
      expect(replies.single.text, contains(hostile.substring(0, 40)));
      expect(replies.single.text, isNot(contains(hostile)));
    });

    test('refuses empty, non-food, or non-map analysis (silent-delete guard)', () async {
      // Mirrors test_nl_correction_refuses_empty_or_nonfood_analysis.
      final (_, lunchId, _) = seedThreeMeals();
      for (final bad in [
        <String, dynamic>{},
        {'is_food': false, 'meal_description': 'x'},
        null,
        'not a map',
      ]) {
        final replies = await exec.executeParsed(
            {'intent': 'correction', 'meal_index': 1, 'analysis': bad},
            '改一下第二顿', await dao.recentMeals());
        expect(replies.single.text, contains('left the meal unchanged'));
      }
      expect(dao.updates, isEmpty);
      expect(dao.byId(lunchId).analysis['meal_description'], '面条');
      expect(dao.byId(lunchId).analysis['total_calories'], 550);
    });

    test('string calories: diff computed via safeNumber BEFORE the write', () async {
      // Mirrors test_correction_reply_escapes_hostile_meal_and_gemini_text:
      // a hallucinated string calorie must not throw after the row was
      // rewritten; safeNumber coerces it to 0 for the reply arithmetic.
      final (_, lunchId, _) = seedThreeMeals();
      final replies = await exec.executeParsed({
        'intent': 'correction',
        'meal_index': 1,
        'analysis': {'is_food': true, 'meal_description': '烧鸭饭', 'total_calories': '七百八'},
        'reason': '<img src=x onerror=alert(1)>',
      }, 'fix that meal', await dao.recentMeals());
      expect(dao.updates.single.$1, lunchId); // the write DID happen
      expect(replies.single.text, contains('🔥 550 kcal → 0 kcal (-550)'));
      expect(replies.single.text, contains('<img src=x onerror=alert(1)>'));
    });

    test('sanitizes hostile food_items before persisting', () async {
      seedThreeMeals();
      await exec.executeParsed({
        'intent': 'correction',
        'meal_index': 0,
        'analysis': {
          'is_food': true,
          'meal_description': 'fixed',
          'total_calories': 200,
          'food_items': ['scalar', {'name': 'kept'}, 7],
        },
      }, 'fix', await dao.recentMeals());
      expect(dao.updates.single.$2['food_items'], [{'name': 'kept'}]);
    });

    test('reply shape includes diff and reason', () async {
      seedThreeMeals();
      final replies = await exec.executeParsed(
          {'intent': 'correction', 'meal_index': 1, 'analysis': roastDuckAnalysis, 'reason': '改为烧鸭饭'},
          'fix', await dao.recentMeals());
      expect(replies.single.text, '✏️ Corrected meal 2!\n📅 2026-07-17 12:30 PM\n\n'
          '面条 → 烧鸭饭\n🔥 550 kcal → 780 kcal (+230)\n\n💬 改为烧鸭饭');
    });

    // A total with a decimal (typed in Edit meal, or as a model answered
    // it) made the change a raw double difference: '(-32.39999999999998)'
    // (h1213 r4math-2). It is rounded to 0.1 kcal, half to even as
    // telegram_bot.py's round() does, and a whole change prints bare.
    test('the kcal change reads to 0.1 kcal, never float noise', () async {
      Future<String> change(num from, num to) async {
        final d = FakeDao();
        final e = createExecutor(d, analyzer, settings) as DefaultNlExecutor;
        d.seed('面条', from);
        final replies = await e.executeParsed({
          'intent': 'correction',
          'meal_index': 0,
          'analysis': {
            'is_food': true,
            'meal_description': '牛肉面',
            'total_calories': to,
          },
        }, '那碗面其实是牛肉面', await d.recentMeals());
        return replies.single.text;
      }

      expect(await change(612.4, 580),
          contains('🔥 612.4 kcal → 580 kcal (-32.4)'));
      expect(await change(452.5, 380.1),
          contains('🔥 452.5 kcal → 380.1 kcal (-72.4)'));
      expect(await change(100.25, 100),
          contains('🔥 100.2 kcal → 100 kcal (-0.2)'));
      expect(await change(100, 100.25),
          contains('🔥 100 kcal → 100.2 kcal (+0.2)'));
      expect(await change(33.3, 66.6),
          contains('🔥 33.3 kcal → 66.6 kcal (+33.3)'));
      expect(await change(550.0, 300.0),
          contains('🔥 550 kcal → 300 kcal (-250)'));
      expect(await change(100.04, 100),
          contains('🔥 100 kcal → 100 kcal (0)'));
    });

    test('the old and new totals read like the change: to 0.1, a whole one bare',
        () async {
      // r4math-2 made the change bare, so a total the model answered as a
      // whole double read '550.0 kcal → 300.0 kcal (-250)', and a total
      // summed with float noise read raw (h1213 review of r4math-2).
      Future<String> line(num from, num to) async {
        final d = FakeDao();
        final e = createExecutor(d, analyzer, settings) as DefaultNlExecutor;
        d.seed('面条', from);
        final replies = await e.executeParsed({
          'intent': 'correction',
          'meal_index': 0,
          'analysis': {
            'is_food': true,
            'meal_description': '牛肉面',
            'total_calories': to,
          },
        }, '那碗面其实是牛肉面', await d.recentMeals());
        return replies.single.text.split('\n').firstWhere(
            (l) => l.startsWith('🔥'));
      }

      expect(await line(550.0, 300.0), '🔥 550 kcal → 300 kcal (-250)');
      expect(await line(612.4000000000001, 580.0),
          '🔥 612.4 kcal → 580 kcal (-32.4)');
      expect(await line(23.7 + 69.4 + 14.9, 100),
          '🔥 108 kcal → 100 kcal (-8)');
      expect(await line(550, 780), '🔥 550 kcal → 780 kcal (+230)');
      expect(await line(-100.25, 0), '🔥 -100.2 kcal → 0 kcal (+100.2)');
    });

    test('a corrected glasses meal keeps its capture block', () async {
      // analysis.capture comes from the photo's bytes (design G2a); the
      // chat model never sees it. Losing it would drop the Meta glasses
      // badge and blind the duplicate-capture guard to this shutter press
      // (a later file of the same press would become a second meal).
      const key = '0123456789abcdef';
      final capture = {
        'device': metaGlassesDevice,
        'signal': 'exif_model',
        'has_gps': true,
        'gps_acc_m': 12,
        'shutter_key': key,
      };
      final id = dao.seed('面条', 550, time: '12:30 PM', analysis: {
        'is_food': true,
        'meal_description': '面条',
        'total_calories': 550,
        'capture': capture,
      });
      expect(await dao.mealIdsWithShutterKey(key, '2026-07-17', '2026-07-17'),
          [id]);
      final replies = await exec.executeParsed({
        'intent': 'correction',
        'meal_index': 0,
        'analysis': {
          ...roastDuckAnalysis,
          // A model that invents a capture block never gets to keep it.
          'capture': {'device': 'other', 'shutter_key': 'fedcba9876543210'},
        },
      }, '改成烧鸭饭', await dao.recentMeals());
      expect(replies.single.applied, isTrue);
      final stored = dao.byId(id).analysis;
      expect(stored['meal_description'], '烧鸭饭');
      expect(stored['capture'], capture);
      expect(isMetaGlassesAnalysis(stored), isTrue);
      expect(await dao.mealIdsWithShutterKey(key, '2026-07-17', '2026-07-17'),
          [id]);
      expect(
          await dao.mealIdsWithShutterKey(
              'fedcba9876543210', '2026-07-17', '2026-07-17'),
          isEmpty);
    });

    test('a meal without a capture block gets none from the model', () async {
      final (_, lunchId, _) = seedThreeMeals();
      await exec.executeParsed({
        'intent': 'correction',
        'meal_index': 1,
        'analysis': {
          ...roastDuckAnalysis,
          'capture': {'device': metaGlassesDevice},
        },
      }, 'fix', await dao.recentMeals());
      expect(dao.byId(lunchId).analysis.containsKey('capture'), isFalse);
    });

    // The leftover record (analysis.leftover: the leftover photo's md5,
    // what the cut left, and the meal before it) is the leftover flow's,
    // never a model's: the chat model never sees it (buildMealsList leaves
    // it out). Dropped, the leftover photo read as 'not food' in Photo
    // Coverage, a second leftover photo cut from the remainder, and the
    // guards that keep a lookup or Log again off an eaten-in-part meal
    // stopped firing (hunt r2nlchat-1, r2leftovers-4).
    group('a correction keeps the leftover record', () {
      Map<String, dynamic> bowl() => {
            'is_food': true,
            'meal_description': '牛肉面',
            'total_calories': 800,
            'total_protein_g': 30,
            'total_carbs_g': 100,
            'total_fat_g': 20,
            'food_items': [
              {
                'name': '牛肉面',
                'estimated_calories': 800,
                'protein_g': 30,
                'carbs_g': 100,
                'fat_g': 20,
              },
            ],
          };
      // Half of the bowl was left: the production cut, from photo h2.
      Map<String, dynamic> cut(Map<String, dynamic> meal, double left,
              {String md5 = 'h2'}) =>
          applyLeftover(meal, {'leftover_fraction': left},
                  leftoverPhotoMd5: md5,
                  appliedAtIso: '2026-12-12T13:00:00.000')!
              .adjusted;
      // What a model answers from the one line the prompt shows of the
      // meal ('牛肉面 (~400 kcal) — Items: 牛肉面').
      Map<String, dynamic> fix(num kcal, {Map<String, dynamic>? leftover}) => {
            'intent': 'correction',
            'meal_index': 0,
            'analysis': {
              'is_food': true,
              'meal_description': '红烧牛肉面',
              'total_calories': kcal,
              'total_protein_g': 20,
              'food_items': [
                {'name': '红烧牛肉面', 'estimated_calories': kcal},
              ],
              'leftover': ?leftover,
            },
          };
      late int id;
      late Map<String, dynamic> record;

      setUp(() {
        final deducted = cut(bowl(), 0.5);
        expect(deducted['total_calories'], 400);
        record = finiteAnalysis(deducted['leftover'] as Map);
        id = dao.put(Meal(
          id: 0,
          date: '2026-12-12',
          time: '12:00 PM',
          timestamp: '2026-12-12T12:00:00.000',
          source: 'app_watch',
          imageHash: 'h1',
          analysis: deducted,
        ));
        dao.ledger['h1'] = IngestionStatus.saved;
        dao.ledger['h2'] = IngestionStatus.skipped; // the leftover photo
      });

      test('the stored record stays, and the correction lands', () async {
        analyzer.next = fix(400);
        final replies = await exec.handleText('那碗面其实是红烧牛肉面');
        expect(replies.single.applied, isTrue, reason: replies.single.text);
        expect(analyzer.lastPrompt, contains('牛肉面 (~400 kcal)'));
        expect(analyzer.lastPrompt, isNot(contains('leftover_photo_md5')));
        final stored = dao.byId(id).analysis;
        expect(stored['meal_description'], '红烧牛肉面');
        expect(stored['total_protein_g'], 20);
        expect(stored['leftover'], record);
      });

      test("the model's own leftover key is never stored", () async {
        final forged = {
          'applied_total': 400,
          'leftover_photo_md5': 'h9',
          'original': {...bowl(), 'total_calories': 5000},
        };
        // On the deducted meal the stored record wins.
        analyzer.next = fix(400, leftover: forged);
        await exec.handleText('那碗面其实是红烧牛肉面');
        expect(dao.byId(id).analysis['leftover'], record);
        // A meal with none gets none.
        final plain = dao.seed('白粥', 150, date: '2026-12-11');
        final replies = await exec.executeParsed(fix(150, leftover: forged),
            'fix', [dao.byId(plain)]);
        expect(replies.single.applied, isTrue);
        expect(dao.byId(plain).analysis.containsKey('leftover'), isFalse);
      });

      test('a correction that only renames keeps cutting a second leftover '
          'photo from the whole bowl', () async {
        // The model repeats the cut meal's numbers under the new name: the
        // stamp (total, rows, macros) still matches, so the record still
        // speaks for the meal and the label is carried over.
        final renamed = Map<String, dynamic>.from(dao.byId(id).analysis)
          ..remove('leftover')
          ..['meal_description'] = '红烧牛肉面'
          ..['food_items'] = [
            for (final it in (dao.byId(id).analysis['food_items'] as List))
              {...(it as Map).cast<String, dynamic>(), 'name': '红烧牛肉面'},
          ];
        analyzer.next = {
          'intent': 'correction',
          'meal_index': 0,
          'analysis': renamed,
        };
        await exec.handleText('那碗面其实是红烧牛肉面');
        final stored = dao.byId(id).analysis;
        expect(stored['leftover'], record);
        expect(leftoverBase(stored)['total_calories'], 800);
        final again = cut(stored, 0.2, md5: 'h3');
        expect(again['total_calories'], 640);
        expect(again['meal_description'], '红烧牛肉面');
      });

      test('a correction that rewrites the numbers is the newer truth, as an '
          'Edit meal save is (h1212 r2leftovers-5); so is a new total',
          () async {
        // fix(400) keeps the total but writes other macros and a row
        // without its macros: a later photo cuts from the meal as
        // corrected, never from the old snapshot that would undo the fix.
        analyzer.next = fix(400);
        await exec.handleText('那碗面其实是红烧牛肉面');
        var stored = dao.byId(id).analysis;
        expect(stored['leftover'], record);
        expect(leftoverBase(stored)['total_calories'], 400);
        expect(leftoverBase(stored)['total_protein_g'], 20);
        analyzer.next = fix(550);
        await exec.handleText('那碗面其实有550千卡');
        stored = dao.byId(id).analysis;
        expect(stored['leftover'], record);
        expect(leftoverBase(stored)['total_calories'], 550);
      });

      test('Photo Coverage still counts the leftover photo as deducted, '
          'not "not food"', () async {
        final auditor = CoverageAuditor(
          library: FakePhotoLibrary()
            ..assets = [
              FakeAsset('a1', 'IMG_1.jpg', DateTime(2026, 12, 12, 12),
                  bytesOf(1)),
              FakeAsset('a2', 'IMG_2.jpg', DateTime(2026, 12, 12, 13),
                  bytesOf(2)),
            ],
          dao: dao,
          hasher: (bytes) async => 'h${bytes.first}',
          clock: () => DateTime(2026, 12, 12, 20),
        );
        final before = await auditor.audit(lookbackDays: 2);
        expect(before.leftoverApplied, 1);
        expect(before.skippedNonFood, isEmpty);
        analyzer.next = fix(400);
        await exec.handleText('那碗面其实是红烧牛肉面');
        final after = await auditor.audit(lookbackDays: 2);
        expect(after.leftoverApplied, 1);
        expect(after.skippedNonFood.map((i) => i.assetId), isEmpty);
      });

      test('a second leftover photo applied while the request is out '
          'stays, and the fix is not applied', () async {
        final snapshot = await dao.recentMeals(); // the prompt's view
        final again = cut(dao.byId(id).analysis, 0.25, md5: 'h3');
        await dao.updateMealAnalysis(id, again);
        final replies = await exec.executeParsed(fix(400), 'fix', snapshot);
        expect(replies.single.applied, isFalse);
        expect(replies.single.text,
            '❌ That meal changed while I was working on your fix, so I left '
            'it as it is. Please send the fix again.');
        final stored = dao.byId(id).analysis;
        // The second cut starts from the whole meal: 800 × 0.75.
        expect(stored['meal_description'], '牛肉面');
        expect(stored['total_calories'], 600);
        expect((stored['leftover'] as Map)['leftover_photo_md5'], 'h3');
      });

      test('a record holding a number JSON cannot carry does not stop the '
          'correction', () async {
        // An imported row can hold 1e999, which decodes as Infinity.
        ((dao.byId(id).analysis['leftover'] as Map)['original']
            as Map)['total_fat_g'] = double.infinity;
        analyzer.next = fix(400);
        final replies = await exec.handleText('那碗面其实是红烧牛肉面');
        expect(replies.single.applied, isTrue, reason: replies.single.text);
        final block = dao.byId(id).analysis['leftover'] as Map;
        expect((block['original'] as Map)['total_fat_g'], 0);
        expect(block['leftover_photo_md5'], 'h2');
      });
    });

    // Design R6a: a chat correction replaces the numbers a restaurant
    // lookup stamped, so the stored block is kept as provenance only, and
    // the model (which never sees it) writes none of its own.
    group('the restaurant assist block', () {
      const applied = {
        'v': 2,
        'status': 'applied',
        'trigger': 'auto_branding',
        'evidence': 'item_brand',
        'chain_key': 'chipotle',
        'brand_name': 'Chipotle',
        'matches': [
          {
            'item_index': 0,
            'menu_item': 'Burrito Bowl',
            'match_type': 'exact_item',
            'published': {'calories': 1050},
            'before': {'estimated_calories': 900},
            'applied': {'estimated_calories': 1050},
          }
        ],
        'applied_total': 1050,
        'totals': {
          'before': {'total_calories': 900},
          'applied': {'total_calories': 1050},
        },
        'source': {'url': 'https://chipotle.com/nutrition', 'host': 'chipotle.com'},
        'grounded': true,
        'provider': 'anthropic',
        'decided_on': '2026-07-17',
        'reason': 'ok',
      };
      Map<String, dynamic> bowl({Map<String, dynamic>? assist}) => {
            'is_food': true,
            'meal_description': 'Burrito bowl',
            'total_calories': 1050,
            'food_items': [
              {
                'name': 'Burrito bowl',
                'estimated_calories': 1050,
                'published': true,
              },
            ],
            'assist': ?assist,
            'capture': {'has_gps': false},
          };
      final forged = {
        ...roastDuckAnalysis,
        'assist': {'v': 2, 'status': 'applied', 'chain_key': 'mcdonalds'},
        'food_items': [
          {'name': '烧鸭饭', 'estimated_calories': 780, 'published': true},
        ],
      };

      test('an applied block becomes superseded: provenance only, nothing '
          'the model wrote', () async {
        final id = dao.seed('Burrito bowl', 1050,
            time: '12:30 PM', analysis: bowl(assist: applied));
        final replies = await exec.executeParsed({
          'intent': 'correction',
          'meal_index': 0,
          'analysis': forged,
        }, '改成烧鸭饭', await dao.recentMeals());
        expect(replies.single.applied, isTrue);
        final stored = dao.byId(id).analysis;
        final block = stored['assist'] as Map;
        expect(block['status'], 'superseded');
        expect(block['reason'], 'nl_correction');
        expect(block['chain_key'], 'chipotle', reason: 'not the forged chain');
        expect(block['provider'], 'anthropic');
        // Why the lookup ran is provenance too: kept as stored — here the
        // trigger of a When unsure lookup of a fairly sure, branded meal.
        expect(block['trigger'], 'auto_branding');
        expect(block['evidence'], 'item_brand');
        for (final k in ['matches', 'totals', 'applied_total', 'source']) {
          expect(block.containsKey(k), isFalse, reason: k);
        }
        expect((stored['food_items'] as List).single,
            {'name': '烧鸭饭', 'estimated_calories': 780},
            reason: "the model's published flag is dropped");
        expect(stored['capture'], {'has_gps': false});
      });

      test('carried from the row as it is NOW, not the prompt snapshot',
          () async {
        final id = dao.seed('Burrito bowl', 900,
            time: '12:30 PM', analysis: bowl()..['total_calories'] = 900);
        final snapshot = await dao.recentMeals(); // the prompt's view
        // A lookup lands during the model call.
        final snap = (await dao.mealSnapshot(id))!;
        await dao.applyAssist(id,
            expectedRaw: snap.rawAnalysis, analysis: bowl(assist: applied));
        await exec.executeParsed({
          'intent': 'correction',
          'meal_index': 0,
          'analysis': roastDuckAnalysis,
        }, 'fix', snapshot);
        final block = dao.byId(id).analysis['assist'] as Map;
        expect(block['status'], 'superseded');
        expect(block['chain_key'], 'chipotle');
      });

      test('a meal without one gets none from the model', () async {
        final (_, lunchId, _) = seedThreeMeals();
        await exec.executeParsed({
          'intent': 'correction',
          'meal_index': 1,
          'analysis': forged,
        }, 'fix', await dao.recentMeals());
        expect(dao.byId(lunchId).analysis.containsKey('assist'), isFalse);
      });

      test('a new_meal keeps no capture, leftover or assist block a model '
          'wrote', () async {
        await exec.executeParsed({
          'intent': 'new_meal',
          'analysis': {
            ...forged,
            'capture': {'device': metaGlassesDevice, 'has_gps': true},
            // A text meal was never photographed half-eaten: a leftover
            // record read it as eaten in part everywhere (no lookup, no
            // Log again), and a later cut started from its 'original'.
            'leftover': {
              'leftover_photo_md5': 'h9',
              'applied_total': forged['total_calories'],
              'original': {'is_food': true, 'total_calories': 5000},
            },
          },
        }, 'I had roast duck rice', const []);
        final saved = dao.saved.single.analysis;
        expect(saved.containsKey('assist'), isFalse);
        expect(saved.containsKey('capture'), isFalse);
        expect(saved.containsKey('leftover'), isFalse);
        expect(leftoverBase(saved)['total_calories'], forged['total_calories']);
        expect((saved['food_items'] as List).single.containsKey('published'),
            isFalse);
      });

      // Usual foods D25/D26: a `user` mark says the user set an item's
      // numbers. The chat model never sees item numbers (buildMealsList),
      // so whatever marks its reply carries are forged, and a correction
      // re-estimates every item: the meal's marks are reset.
      group('user marks', () {
        Map<String, dynamic> mark(List<num> n) => {
              'set': true,
              'at': '2026-11-06T13:40:12.345Z',
              'n': n,
              'qty': 1,
            };
        final marked = {
          ...roastDuckAnalysis,
          'food_items': [
            {
              'name': '烧鸭饭',
              'estimated_calories': 780,
              'protein_g': 35,
              'carbs_g': 90,
              'fat_g': 28,
              'user': mark([780, 35, 90, 28]),
            },
            {
              'name': '例汤',
              'estimated_calories': 60,
              'user': {'ai_name': 'Soup'},
            },
          ],
        };

        test('a new_meal is saved without any', () async {
          await exec.executeParsed({
            'intent': 'new_meal',
            'analysis': marked,
          }, 'I had roast duck rice and soup', const []);
          final items = dao.saved.single.analysis['food_items'] as List;
          expect(items, hasLength(2));
          for (final item in items) {
            expect((item as Map).containsKey('user'), isFalse,
                reason: '${item['name']}');
          }
        });

        test('a correction drops every one from its rewrite, and the '
            "row's own marks are not carried", () async {
          final id = dao.seed('面条', 550, time: '12:30 PM', analysis: {
            'is_food': true,
            'meal_description': '面条',
            'total_calories': 550,
            'food_items': [
              {
                'name': '面条',
                'estimated_calories': 550,
                'protein_g': 18,
                'carbs_g': 90,
                'fat_g': 12,
                'user': mark([550, 18, 90, 12]),
              },
            ],
          });
          final replies = await exec.executeParsed({
            'intent': 'correction',
            'meal_index': 0,
            'analysis': marked,
          }, '改成烧鸭饭和例汤', await dao.recentMeals());
          expect(replies.single.applied, isTrue);
          final items = dao.byId(id).analysis['food_items'] as List;
          expect(items.map((e) => (e as Map)['name']), ['烧鸭饭', '例汤']);
          for (final item in items) {
            expect((item as Map).containsKey('user'), isFalse,
                reason: '${item['name']}');
          }
        });
      });
    });

    test('reply names the rewritten row\'s day when the dish recurs', () async {
      // Corrections have no confirmation step, and over the seven-day window
      // the same dish recurs: the reply must say WHICH day's row changed
      // (from the snapshot row the write targets), or a wrong-day hit is
      // invisible.
      final olderId = dao.seed('白粥', 150, date: '2026-07-15', time: '08:00 AM');
      dao.seed('白粥', 150, date: '2026-07-17', time: '08:30 AM');
      final replies = await exec.executeParsed({
        'intent': 'correction',
        'meal_index': 0,
        'analysis': {'is_food': true, 'meal_description': '小米粥', 'total_calories': 120},
      }, 'fix the porridge', await dao.recentMeals());
      expect(dao.updates.single.$1, olderId);
      expect(replies.single.text, contains('📅 2026-07-15 8:00 AM'));
      expect(replies.single.text, isNot(contains('2026-07-17')));
    });

    // Every other analysis writer is compare-and-set (meal_in_use.dart): a
    // correction the model built from the prompt's older line wrote over a
    // leftover deduction, an Edit meal save or another fix that landed
    // while the request was out, and said '800 kcal → 800 kcal (0)' (hunt
    // r2nlchat-4). A restaurant lookup that landed meanwhile is still
    // superseded (design R6a, 'carried from the row as it is NOW' above).
    group('a meal changed while the request was out', () {
      const changed = '❌ That meal changed while I was working on your fix, '
          'so I left it as it is. Please send the fix again.';
      const deleted = '❌ That meal was deleted while I was working on your '
          'fix, so nothing was changed.';
      Map<String, dynamic> noodles(num kcal) => {
            'is_food': true,
            'meal_description': '面条',
            'total_calories': kcal,
            'food_items': [
              {'name': '面条', 'estimated_calories': kcal},
            ],
          };
      // What a model answers from the prompt's line '面条 (~800 kcal)'.
      final beefNoodles = {
        'intent': 'correction',
        'meal_index': 0,
        'analysis': {
          'is_food': true,
          'meal_description': '牛肉面',
          'total_calories': 800,
          'food_items': [
            {'name': '牛肉面', 'estimated_calories': 800},
          ],
        },
      };
      late int id;
      setUp(() => id = dao.seed('面条', 800, analysis: noodles(800)));

      Future<NlReply> fixWhile(Future<void> Function() write) async {
        final model = _AnswersAfter(write)..next = beefNoodles;
        final replies = await createExecutor(dao, model, settings)
            .handleText('那碗面其实是牛肉面');
        expect(model.lastPrompt, contains('面条 (~800 kcal)'));
        return replies.single;
      }

      test('a leftover deduction stays, and the reply says the fix was '
          'not applied', () async {
        final reply = await fixWhile(() async {
          final snap = (await dao.mealSnapshot(id))!;
          final cut = applyLeftover(
              snap.meal.analysis, const {'leftover_fraction': 0.5},
              leftoverPhotoMd5: 'b2',
              appliedAtIso: '2026-07-17T13:00:00.000')!;
          expect(
              await dao.applyLeftoverVerdict('b2', id, cut.adjusted,
                  expectedRaw: snap.rawAnalysis),
              isTrue);
        });
        expect(reply.applied, isFalse);
        expect(reply.text, changed);
        final stored = dao.byId(id).analysis;
        expect(stored['total_calories'], 400);
        expect(stored['leftover'], isA<Map>());
        expect(stored['meal_description'], '面条');
      });

      test('an Edit meal save stays', () async {
        final reply = await fixWhile(() async {
          final snap = (await dao.mealSnapshot(id))!;
          expect(
              await dao.updateMealFieldsIfUnchanged(id,
                  expectedRaw: snap.rawAnalysis, analysis: noodles(650)),
              isTrue);
        });
        expect(reply.applied, isFalse);
        expect(reply.text, changed);
        expect(dao.byId(id).analysis['total_calories'], 650);
      });

      test('a meal deleted meanwhile is not called corrected, and the '
          'reply says it was deleted', () async {
        final reply = await fixWhile(() => dao.deleteMeal(id));
        expect(reply.applied, isFalse);
        // Not 'send the fix again': the meal it was for is gone, and the
        // same words would now fix another day's 面条.
        expect(reply.text, deleted);
        expect(dao.meals, isEmpty);
        expect(dao.updates, isEmpty);
      });

      test('a meal deleted between its read and its write says so too',
          () async {
        dao.beforeCompareAndSet = (mealId) => dao.deleteMeal(mealId);
        final reply = await fixWhile(() async {});
        expect(reply.applied, isFalse);
        expect(reply.text, deleted);
        expect(dao.meals, isEmpty);
      });

      // '那碗面是牛肉面，而且只有600千卡': one reply, two corrections of one
      // meal in the order the user said them. Only this reply changed the
      // meal between them, so the second builds on the first.
      Map<String, dynamic> beef(num kcal) => {
            'intent': 'correction',
            'meal_index': 0,
            'analysis': {
              'is_food': true,
              'meal_description': '牛肉面',
              'total_calories': kcal,
              'food_items': [
                {'name': '牛肉面', 'estimated_calories': kcal},
              ],
            },
          };
      final twoFixes = {
        'intent': 'multi',
        'actions': [beef(800), beef(600)],
      };

      test('two corrections of one meal in one reply both land', () async {
        analyzer.next = twoFixes;
        final replies = await exec.handleText('那碗面是牛肉面，而且只有600千卡');
        expect(replies, hasLength(2));
        for (final r in replies) {
          expect(r.applied, isTrue, reason: r.text);
        }
        // Each line measures from the meal the prompt showed, as before
        // compare-and-set (and as telegram_bot.py does).
        expect(replies[0].text, contains('面条 → 牛肉面\n🔥 800 kcal → 800 kcal (0)'));
        expect(replies[1].text, contains('面条 → 牛肉面\n🔥 800 kcal → 600 kcal (-200)'));
        final stored = dao.byId(id).analysis;
        expect(stored['meal_description'], '牛肉面');
        expect(stored['total_calories'], 600);
        expect(dao.updates, hasLength(2));
      });

      test('a write that lands between them still stops the second',
          () async {
        // An Edit meal save lands just before the second action reads the
        // row (the first action's read is read 1).
        late final _WritesBeforeRead store;
        late final int seeded;
        store = _WritesBeforeRead(
            2, () => store.updateMealAnalysis(seeded, noodles(650)));
        seeded = store.seed('面条', 800, analysis: noodles(800));
        analyzer.next = twoFixes;
        final replies = await createExecutor(store, analyzer, settings)
            .handleText('那碗面是牛肉面，而且只有600千卡');
        expect(replies, hasLength(2));
        expect(replies[0].applied, isTrue, reason: replies[0].text);
        expect(replies[1].applied, isFalse);
        expect(replies[1].text, changed);
        expect(store.byId(seeded).analysis['total_calories'], 650);
      });

      test('a write between its read of the row and its write stays',
          () async {
        dao.beforeCompareAndSet =
            (mealId) => dao.updateMealAnalysis(mealId, noodles(650));
        final reply = await fixWhile(() async {});
        expect(reply.applied, isFalse);
        expect(reply.text, changed);
        expect(dao.byId(id).analysis['total_calories'], 650);
        expect(dao.compareMisses, 1);
      });

      test('with nothing changed meanwhile the fix lands', () async {
        final reply = await fixWhile(() async {});
        expect(reply.applied, isTrue, reason: reply.text);
        expect(dao.byId(id).analysis['meal_description'], '牛肉面');
        expect(dao.byId(id).corrected, isTrue);
      });
    });
  });

  group('delete (spec §4.5)', () {
    test('requires confirmation, then confirmPendingDelete deletes', () async {
      // Mirrors test_b7_nl_delete_requires_confirmation_then_deletes.
      final (breakfastId, _, _) = seedThreeMeals();
      analyzer.next = {
        'intent': 'delete',
        'meal_indices': [0],
        'reason': 'user asked',
      };
      final replies = await exec.handleText('delete the porridge');
      final r = replies.single;
      expect(r.needsDeleteConfirmation, isTrue);
      expect(r.pendingDeleteIds, [breakfastId]);
      expect(r.pendingDeleteLabels.single, '白粥 (2026-07-17 8:00 AM, ~150 kcal)');
      expect(r.text, contains('Delete 1 meal(s)?'));
      expect(r.text, contains('This cannot be undone.'));
      expect(dao.meals, hasLength(3)); // NOTHING deleted yet

      final confirmText = await exec.confirmPendingDelete(r.pendingDeleteIds);
      expect(dao.deletedIds, [breakfastId]);
      expect(dao.meals, hasLength(2));
      expect(confirmText, contains('Deleted 1 meal(s)'));
      expect(confirmText, contains('白粥'));
    });

    test('a whole double total reads bare in the label (550, not 550.0)',
        () async {
      // A model's total answered as a whole double ("total_calories":
      // 550.0) printed '~550.0 kcal' in the staging label, beside a Fix
      // meals line that says 550 (h1213 review of r4math-2). Mirrors
      // test_nl_delete_label_prints_whole_float_total_bare.
      dao.seed('白粥', 150, time: '08:00 AM');
      dao.seed('面条', 550.0, time: '12:30 PM');
      dao.seed('米饭', 612.4, time: '07:00 PM');
      analyzer.next = {
        'intent': 'delete',
        'meal_indices': [0, 1, 2],
        'reason': 'user asked',
      };
      final r = (await exec.handleText('delete all three')).single;
      expect(r.needsDeleteConfirmation, isTrue);
      expect(
          r.pendingDeleteLabels,
          unorderedEquals([
            '白粥 (2026-07-17 8:00 AM, ~150 kcal)',
            '面条 (2026-07-17 12:30 PM, ~550 kcal)',
            '米饭 (2026-07-17 7:00 PM, ~612.4 kcal)',
          ]));
      expect(r.text, isNot(contains('550.0')));
    });

    test('cancel (never confirming) keeps every meal', () async {
      // Mirrors test_nl_delete_cancel_keeps_meals: the modal dialog's Cancel
      // is simply "confirmPendingDelete never called".
      seedThreeMeals();
      analyzer.next = {'intent': 'delete', 'meal_indices': [0, 1, 2]};
      await exec.handleText('delete everything');
      expect(dao.meals, hasLength(3));
      expect(dao.deletedIds, isEmpty);
    });

    test('empty database refuses', () async {
      // Mirrors test_b12_delete_intent_with_empty_database.
      analyzer.next = {'intent': 'delete', 'meal_indices': [0]};
      final replies = await exec.handleText('delete it');
      expect(replies.single.text,
          '❌ Cannot delete because no meals are logged recently.');
    });

    test('all-invalid indices never crash or stash', () async {
      // Mirrors test_nl_delete_all_invalid_indices_never_crash_or_stash.
      seedThreeMeals();
      final replies = await exec.executeParsed(
          {'intent': 'delete', 'meal_indices': ['abc', null, true, 9.5, 99, -1]},
          'delete', await dao.recentMeals());
      expect(replies.single.needsDeleteConfirmation, isFalse);
      expect(replies.single.text, "❌ Couldn't match those meals to the recent list.");
      expect(dao.deletedIds, isEmpty);
    });

    test('mixed indices honor only the valid in-range ones', () async {
      // Mirrors test_nl_delete_mixed_indices_honors_only_the_valid_ones.
      final (breakfastId, lunchId, _) = seedThreeMeals();
      final replies = await exec.executeParsed(
          {'intent': 'delete', 'meal_indices': [0, '1', 'x', null, true, 7.5, -1, 99, 0]},
          'delete', await dao.recentMeals());
      expect(replies.single.pendingDeleteIds, [breakfastId, lunchId]);
    });

    test('scalar meal_indices: bare int honored, string "12" is NOT split per char', () async {
      final (_, lunchId, _) = seedThreeMeals();
      final honored = await exec.executeParsed(
          {'intent': 'delete', 'meal_indices': 1}, 'delete', await dao.recentMeals());
      expect(honored.single.pendingDeleteIds, [lunchId]);

      final refused = await exec.executeParsed(
          {'intent': 'delete', 'meal_indices': '12'}, 'delete', await dao.recentMeals());
      expect(refused.single.needsDeleteConfirmation, isFalse);
      expect(refused.single.text, contains("Didn't catch which meals to delete"));
    });

    test('missing indices ask for specifics', () async {
      seedThreeMeals();
      final replies = await exec.executeParsed(
          {'intent': 'delete'}, 'delete', await dao.recentMeals());
      expect(replies.single.text, contains("Didn't catch which meals to delete"));
    });
  });

  group('new_meal (spec §4.6)', () {
    test('is_food gate: saves with source manual_text', () async {
      analyzer.next = {'intent': 'new_meal', 'analysis': roastDuckAnalysis, 'reply': 'ok'};
      final replies = await exec.handleText('I ate roast duck rice');
      final saved = dao.savedMeals.single;
      expect(saved.source, 'manual_text');
      expect(saved.imageHash, '');
      expect(saved.analysis['meal_description'], '烧鸭饭');
      expect(replies.single.text, startsWith('✅ Added new manual meal:'));
      expect(replies.single.text, contains('~780 kcal'));
      expect(replies.single.text, contains('  • 烧鸭饭: ~780 kcal\n'
          '    P: 35g | C: 90g | F: 28g'));
      expect(replies.single.text, contains('📊 This meal: ~780 kcal\n'
          '🥩 P: 35g | 🍞 C: 90g | 🧈 F: 28g'));
    });

    test('is stored at the hh:mm AM/PM clock of the moment it was sent',
        () async {
      final sent = DateTime(2026, 7, 17, 13, 5, 30);
      await exec.executeParsed(
          {'intent': 'new_meal', 'analysis': roastDuckAnalysis}, 'duck', [],
          now: sent);
      final saved = dao.savedMeals.single;
      expect(saved.time, matches(RegExp(r'^(0[1-9]|1[0-2]):[0-5]\d [AP]M$')));
      expect(saved.time, formatClock(sent));
      expect(saved.time, '01:05 PM');
      expect(saved.date, isoDate(sent));
      expect(DateTime.tryParse(saved.timestamp), isNotNull);
    });

    test('an item sum that misses the total warns without Telegram wording',
        () async {
      final replies = await exec.executeParsed([
        {
          'intent': 'new_meal',
          'analysis': {
            'is_food': true,
            'meal_description': 'apple',
            'total_calories': 300,
            'food_items': [
              {'name': 'apple', 'estimated_calories': 95},
            ],
          },
        }
      ], 'x', const []);
      expect(
          replies.single.text,
          contains('⚠️ Item calories sum to ~95 kcal but the meal total is '
              '~300 kcal — if this looks wrong, open the meal on Today to '
              'fix it.'));
      expect(replies.single.text, isNot(contains('reply')));
    });

    test('non-food or missing analysis refuses', () async {
      for (final bad in [
        null,
        <String, dynamic>{},
        {'is_food': false},
        'nonsense',
      ]) {
        final replies = await exec.executeParsed(
            {'intent': 'new_meal', 'analysis': bad}, 'hm', []);
        expect(replies.single.text, "🚫 I couldn't detect food in that description.");
      }
      expect(dao.savedMeals, isEmpty);
    });

    test('hostile food_items sanitized before save', () async {
      await exec.executeParsed({
        'intent': 'new_meal',
        'analysis': {
          'is_food': true,
          'meal_description': 'soup',
          'total_calories': 90,
          'food_items': 'not-a-list',
        },
      }, 'soup', []);
      expect(dao.savedMeals.single.analysis['food_items'], isEmpty);
    });
  });

  group('log_weight (spec §4.7)', () {
    test('parses kg from the raw text and saves', () async {
      // Mirrors test_nl_log_weight_saves.
      analyzer.next = {'intent': 'log_weight', 'weight_kg': 0, 'reply': 'ok'};
      final replies = await exec.handleText('I weigh 72.5 kg this morning');
      expect(dao.savedWeights.single.$2, 72.5);
      expect(replies.single.text, contains('Logged 72.5 kg for'));
    });

    // Rounded to 0.1 kg, 165 lb would read 164.9 lb on the Body tab, whose
    // own form keeps the pounds typed there.
    test('pounds are stored exactly, and the reply shows one decimal',
        () async {
      analyzer.next = {'intent': 'log_weight', 'reply': 'ok'};
      final replies = await exec.handleText('weighed 159 lb today');
      expect(dao.savedWeights.single.$2, lbToKg(159));
      expect(replies.single.text, contains('Logged 72.1 kg for'));
    });

    test('the pounds typed are the pounds the Body tab shows', () async {
      final wrong = <String>[];
      // Every whole pound from 70 to 660, and one in seven of the tenths.
      for (final tenths in {
        for (var lb = 70; lb <= 660; lb++) lb * 10,
        for (var t = 700; t <= 6600; t += 7) t,
      }) {
        final lb = fmtBodyValue(tenths / 10);
        dao.savedWeights.clear();
        analyzer.next = {'intent': 'log_weight', 'weight_kg': null};
        await exec.handleText('I weigh $lb lb');
        final shown = fmtBodyValue(
            weightForDisplay(dao.savedWeights.single.$2, true));
        if (shown != lb) wrong.add('$lb shows as $shown');
      }
      expect(wrong, isEmpty);
    });

    test('pounds that round into 30 to 300 kg are stored inside it', () async {
      // As the Body form: 66.1 lb is 29.98 kg, and its field says 66.1 is
      // the least it takes.
      for (final (text, kg) in [
        ('I weigh 66.1 lb', 30.0),
        ('I weigh 661.4 lbs', 300.0),
      ]) {
        dao.savedWeights.clear();
        analyzer.next = {'intent': 'log_weight', 'weight_kg': null};
        await exec.handleText(text);
        expect(dao.savedWeights.single.$2, kg, reason: text);
      }
    });

    test('kilograms are stored to one decimal, as nutrition.py reads them',
        () async {
      analyzer.next = {'intent': 'log_weight', 'weight_kg': null};
      await exec.handleText('I weigh 72.25 kg');
      expect(dao.savedWeights.single.$2, 72.2);
    });

    test('one weight typed in both units is stored in the one the Body tab '
        'shows', () async {
      for (final (units, stored) in [
        ('metric', 81.6),
        ('imperial', lbToKg(180)),
      ]) {
        await settings.setUnits(units);
        for (final text in const [
          'I weigh 180 lbs (81.6 kg)',
          'I weigh 81.6 kg, 180 lbs',
        ]) {
          dao.savedWeights.clear();
          analyzer.next = {'intent': 'log_weight', 'weight_kg': null};
          final replies = await exec.handleText(text);
          expect(dao.savedWeights.single.$2, stored, reason: '$units: $text');
          expect(replies.single.text, contains('Logged 81.6 kg for'),
              reason: '$units: $text');
        }
      }
    });

    // The pounds beside it are a loose conversion of it, or another weight.
    // Stored in its place, they made Body show 72.6 kg after a reply of
    // 72.5 kg.
    test('a weight typed in kilograms is stored as typed, whatever pounds '
        'are beside it', () async {
      for (final (text, kg) in const [
        ('I weigh 72.5 kg (160 lb)', 72.5),
        ('160 lb, so 72.5 kg this morning', 72.5),
        ('I weigh 74.9 kg, 165 lb', 74.9),
        ('goal is 160 lb, I weigh 72.5 kg now', 72.5),
        ('weighed 72.5 today, my goal is 160 lb', 72.5), // bare: kilograms
      ]) {
        expect(parseWeightKg(text), isNull, reason: text);
        dao.savedWeights.clear();
        analyzer.next = {'intent': 'log_weight', 'weight_kg': kg};
        final replies = await exec.handleText(text);
        expect(dao.savedWeights.single.$2, kg, reason: text);
        expect(replies.single.text, contains('Logged $kg kg for'),
            reason: text);
      }
    });

    test('the Body tab shows the kilograms the reply names, for every weight '
        'typed beside its whole pounds', () async {
      final wrong = <String>[];
      for (var tenths = 450; tenths <= 1500; tenths++) {
        final kg = fmtBodyValue(tenths / 10);
        final text = 'I weigh $kg kg (${kgToLb(tenths / 10).round()} lb)';
        dao.savedWeights.clear();
        analyzer.next = {'intent': 'log_weight', 'weight_kg': tenths / 10};
        final reply = (await exec.handleText(text)).single.text;
        final shown = fmtBodyValue(dao.savedWeights.single.$2);
        if (shown != kg || !reply.contains('Logged $kg kg for')) {
          wrong.add('$text: $reply; Body $shown');
        }
      }
      expect(wrong, isEmpty);
    });

    test('hostile weight_kg fields save nothing', () async {
      // Mirrors test_nl_log_weight_hostile_field_saves_nothing — string
      // numerics are deliberately NOT trusted.
      for (final bad in ['72.5', [72.5], -50, double.infinity, null]) {
        analyzer.next = {'intent': 'log_weight', 'weight_kg': bad, 'reply': 'ok'};
        final replies = await exec.handleText('please log my weight');
        expect(replies.single.text, contains("couldn't read a valid body weight"));
      }
      expect(dao.savedWeights, isEmpty);
    });

    test('bounded numeric field is the fallback that saves', () async {
      // Mirrors test_nl_log_weight_numeric_field_fallback_saves.
      analyzer.next = {'intent': 'log_weight', 'weight_kg': 72.5, 'reply': 'ok'};
      await exec.handleText('log my usual morning weight');
      expect(dao.savedWeights.single.$2, 72.5);
    });

    test('kilometers and scientific notation are not weights', () {
      expect(parseWeightKg('ran 42 kilometers today'), isNull);
      expect(parseWeightKg('the dataset weighs 1e72 units'), isNull);
      expect(parseWeightKg('I weigh 72.5kg'), 72.5);
      expect(parseWeightKg('weight: 500 kg'), isNull); // out of 30..300
      expect(parseWeightKg(null), isNull);
    });

    // The parser reads no decimal comma ('72,5 kg' is pinned unread in
    // shared/vectors/weight.json): such a number is the model's. But the
    // keyword path took the '72' of '72,5' and saved 72 kg, and the unit
    // path read the digits after the comma ('72,50 kg' as 50 kg); the
    // model's 72.5 was never used (r171 C20). nutrition.py is the same.
    test('a weight with a decimal comma saves the model\'s number, never '
        'a part of the typed one', () async {
      for (final text in const [
        'I weigh 72,5 kg',
        'weighed 72,5 this morning',
        'weight 72,5kg',
        'my weight is 72,5',
        'weight: 72,50 kg',
      ]) {
        dao.savedWeights.clear();
        analyzer.next = {'intent': 'log_weight', 'weight_kg': 72.5, 'reply': 'ok'};
        final replies = await exec.handleText(text);
        expect(dao.savedWeights.single.$2, 72.5, reason: text);
        expect(replies.single.text, contains('Logged 72.5 kg for'),
            reason: text);
      }
    });

    test('no number is read from either side of a decimal comma', () {
      for (final text in const [
        'I weigh 72,5 kg', // not 72
        'weight: 72,9 kg', // not 72
        'I weigh 160,5 lbs', // not 160 kg
        '72,50 kg', // not 50
        '80,75 kg', // not 75
        '1,075 kg', // a thousands separator: not 75
      ]) {
        expect(parseWeightKg(text), isNull, reason: text);
      }
      // A comma that ends a clause still ends the number before it.
      expect(parseWeightKg('weighed 72, ate 1,200 kcal'), 72.0);
      expect(parseWeightKg('weighed 72,'), 72.0);
      expect(parseWeightKg('ran 5,5 km, weighed 72.5kg'), 72.5);
    });

    // Passing over a decimal-comma number was not enough: the scan went on
    // and read a later number in its place, so 'Weighed 72,5 this morning,
    // weighed 73 yesterday' saved 73 kg (C20 review). The candidate the
    // parser would read with dots decides; with a decimal comma it is the
    // model's. nutrition.py is the same.
    test('a decimal-comma weight is not passed over for a later number',
        () async {
      for (final text in const [
        'Weighed 72,5 this morning, weighed 73 yesterday',
        'I weigh 72,5 kg, was 74 kg last week',
        'weighed 72,5 kg, 160 lb last month',
      ]) {
        dao.savedWeights.clear();
        analyzer.next = {'intent': 'log_weight', 'weight_kg': 72.5, 'reply': 'ok'};
        final replies = await exec.handleText(text);
        expect(dao.savedWeights.single.$2, 72.5, reason: text);
        expect(replies.single.text, contains('Logged 72.5 kg for'),
            reason: text);
      }
    });

    test('a number with a decimal comma is chosen as its dot twin would be',
        () {
      for (final text in const [
        'weighed 72,5 weighed 73',
        'weighed 72,5,3 then weighed 73',
        'weighed 72.5.3 then weighed 73', // nor a run that is no number
        // The unit path comes first, as for '... 72.5 kg yesterday' (72.5).
        'weighed 72 this morning; 72,5 kg yesterday',
      ]) {
        expect(parseWeightKg(text), isNull, reason: text);
      }
      // One its dot twin puts out of range is passed over, as '1.5kg of
      // chicken, I weigh 72 kg' passes over 1.5 kg.
      expect(parseWeightKg('1,5kg of chicken, I weigh 72 kg'), 72.0);
      expect(parseWeightKg('not 20,5kg but really 72kg'), 72.0);
      expect(parseWeightKg('1,075 kg of flour, weighed 72'), 72.0);
    });

    // A weigh-in told with an old weight, a goal or the amount lost: the
    // first weight typed was saved as today's, over the model's answer
    // ('went from 90kg to 75kg' logged 90 kg). Two different weights read
    // as none, and the model's weight_kg decides, as for a decimal comma
    // (hunt r2nlchat-2). nutrition.py is the same.
    const twoWeights = <(String, double)>[
      ('went from 90kg to 75kg since March', 75),
      ('lost 30 kg so far, now at 95 kg', 95),
      ('目标60kg，现在68kg', 68),
      ('从90kg降到75kg了', 75),
      ('my weight goal is 65, I weigh 72 now', 72),
      ('was 74 kg last week, I weigh 72 kg now', 72),
      ('my weight goal is 65 kg, I weigh 72', 72),
      ('weighed my 100g steak, I weigh 72', 72),
      ('I weigh 72 kg, was 74 kg last week', 72),
    ];

    test("a sentence with two different weights saves the model's", () async {
      for (final (text, today) in twoWeights) {
        expect(parseWeightKg(text), isNull, reason: text);
        dao.savedWeights.clear();
        analyzer.next = {
          'intent': 'log_weight',
          'weight_kg': today,
          'reply': 'ok',
        };
        final replies = await exec.handleText(text);
        expect(dao.savedWeights.single.$2, today, reason: text);
        final shown = today == today.truncateToDouble()
            ? '${today.toInt()}'
            : '$today';
        expect(replies.single.text, contains('Logged $shown kg for'),
            reason: text);
      }
    });

    test('of two weights in pounds, the one the model means is stored as '
        'typed', () async {
      const text = 'down from 200 lbs to 180 lbs!';
      expect(parseWeightKg(text), isNull);
      // 180 lb is 81.6466 kg: the model's own rounding can end on either
      // side of it. The reply names the weight stored, as Body shows it.
      for (final said in const [81.6, 81.65, 81.6466]) {
        dao.savedWeights.clear();
        analyzer.next = {'intent': 'log_weight', 'weight_kg': said};
        final replies = await exec.handleText(text);
        expect(dao.savedWeights.single.$2, lbToKg(180), reason: '$said');
        expect(replies.single.text, contains('Logged 81.6 kg for'),
            reason: '$said');
      }
      // A weight that was not typed is the model's own number.
      dao.savedWeights.clear();
      analyzer.next = {'intent': 'log_weight', 'weight_kg': 83.2};
      await exec.handleText(text);
      expect(dao.savedWeights.single.$2, 83.2);
    });

    test('with no usable weight_kg from the model it saves nothing', () async {
      for (final (text, _) in [
        ...twoWeights,
        ('down from 200 lbs to 180 lbs!', null),
      ]) {
        analyzer.next = {'intent': 'log_weight', 'weight_kg': null};
        final replies = await exec.handleText(text);
        expect(replies.single.text,
            contains("couldn't read a valid body weight"),
            reason: text);
      }
      expect(dao.savedWeights, isEmpty);
    });

    test('one weight is read, said once or twice', () {
      // A keyword's number that is a unit's own number is that weight,
      // read with its unit; a number out of range is no weight.
      expect(parseWeightKg('weighed in at 159 lbs'), 72.1);
      expect(parseWeightKg('weighed 80kg'), 80.0);
      expect(parseWeightKg('my dog weighs 8 kg, I weigh 72'), 72.0);
      expect(parseWeightKg('I weigh 72 kg, yes, 72 kg'), 72.0);
    });

    test('a unit number out of range is never read again as kg', () async {
      // '45 lbs' is 20.4 kg, out of range; after 'weighs' it was read as
      // a 45 kg second weight, and the one real weight read as none.
      expect(parseWeightKg('the suitcase weighs 45 lbs, I weigh 80 kg'), 80.0);
      expect(parseWeightKg('my dog weighs 66 lbs, I weigh 72 kg'), 72.0);
      expect(parseWeightKg('the bag weighs 1,5 kg, I weigh 80 kg'), 80.0);
      expect(parseWeightKg('my bag weighs 50 lbs'), isNull);
      // With no usable weight_kg from the model, the one weight is saved.
      analyzer.next = {'intent': 'log_weight', 'weight_kg': null};
      await exec.handleText('the suitcase weighs 45 lbs, I weigh 80 kg');
      expect(dao.savedWeights.single.$2, 80.0);
    });
  });

  group('imperial (English UI): a bare weigh-in number is pounds', () {
    // With Body in pounds, 'weighed 165 this morning' was saved as 165 kg
    // (363.8 lb) over the model's 74.8: the text parse read a bare number
    // as kg whatever the unit setting (hunt r4input2-1). Bounds are
    // checked after converting; a number with its unit reads as written.
    setUp(() => settings.setUnits('imperial'));

    for (final (text, kg, stored) in [
      ('weighed 165 this morning', 74.8, lbToKg(165)),
      ('I weigh 180 today', 81.6, lbToKg(180)),
      ('weight 150', 68.0, lbToKg(150)),
      ('weighed 310', 140.6, lbToKg(310)),
      ('weighed 72.5 kg', 72.5, 72.5),
      ('weighed 159 lb today', 72.1, lbToKg(159)),
      ('weighed in at 159 lbs', 72.1, lbToKg(159)),
    ]) {
      test('"$text" is $kg kg', () async {
        // No weight_kg from the model: the text alone decides.
        analyzer.next = {'intent': 'log_weight', 'weight_kg': null};
        final replies = await exec.handleText(text);
        expect(dao.savedWeights.single.$2, stored);
        // The reply stays in kg (documented: NL replies are metric).
        expect(replies.single.text, contains('Logged ${_shownKg(kg)} kg for'));
      });
    }

    test("a bare number past 300 kg once converted is the model's", () async {
      expect(parseWeightKg('weighed 700', bareInPounds: true), isNull);
      // 700 lb is 317.5 kg: no parse, and the model's bounded weight_kg
      // decides; one past the bounds saves nothing.
      analyzer.next = {'intent': 'log_weight', 'weight_kg': 70.0};
      await exec.handleText('weighed 700');
      expect(dao.savedWeights.single.$2, 70.0);
      dao.savedWeights.clear();
      analyzer.next = {'intent': 'log_weight', 'weight_kg': 317.5};
      final replies = await exec.handleText('weighed 700');
      expect(replies.single.text,
          contains("couldn't read a valid body weight"));
      expect(dao.savedWeights, isEmpty);
    });

    test('a weight typed in kilograms is stored as typed, not as pounds that '
        'do not round to it', () async {
      for (final (text, kg) in const [
        ('I weigh 72.5 kg (160 lb)', 72.5),
        ('my weight goal is 160, I weigh 72.5 kg now', 72.5),
        ('weighed 165 this morning, 74.9 kg', 74.9),
      ]) {
        dao.savedWeights.clear();
        analyzer.next = {'intent': 'log_weight', 'weight_kg': kg};
        final replies = await exec.handleText(text);
        expect(dao.savedWeights.single.$2, kg, reason: text);
        expect(replies.single.text, contains('Logged $kg kg for'),
            reason: text);
      }
    });

    test('of two different weights in pounds, the model says which', () async {
      expect(
          parseWeightKg('my weight goal is 150, I weigh 165 now',
              bareInPounds: true),
          isNull);
      analyzer.next = {'intent': 'log_weight', 'weight_kg': 74.8};
      await exec.handleText('my weight goal is 150, I weigh 165 now');
      expect(dao.savedWeights.single.$2, lbToKg(165));
    });

    test('a metric user\'s bare number is still kg', () async {
      await settings.setUnits('metric');
      analyzer.next = {'intent': 'log_weight', 'weight_kg': null};
      await exec.handleText('weighed 165');
      expect(dao.savedWeights.single.$2, 165.0);
      // The parser's default reads kg: the shared vectors and nutrition.py
      // (metric only) are unchanged.
      expect(parseWeightKg('weighed 165 this morning'), 165.0);
      expect(parseWeightKg('weighed 165 this morning', bareInPounds: true),
          74.8);
    });
  });

  group('log_activity (spec §4.8)', () {
    test('saves and formats the non-zero parts', () async {
      // Mirrors test_nl_log_activity_saves.
      analyzer.next = {
        'intent': 'log_activity',
        'active_calories': 450,
        'steps': 8000,
        'distance_km': 5,
        'reply': 'ok',
      };
      final replies = await exec.handleText('burned 450 on my 5 km run, 8000 steps');
      final row = dao.savedActivities.single;
      expect(row['active_calories'], 450);
      expect(row['steps'], 8000);
      expect(row['distance_km'], 5.0);
      expect(replies.single.text, contains('450 kcal · 8,000 steps · 5 km'));
    });

    test('hostile payloads save nothing', () async {
      // Mirrors test_nl_log_activity_hostile_payload_saves_nothing.
      for (final payload in [
        {'active_calories': double.infinity, 'steps': 'many', 'distance_km': -3},
        {'active_calories': double.nan, 'steps': -5, 'distance_km': 'far'},
        {'active_calories': null, 'steps': null, 'distance_km': null},
        {'active_calories': [450], 'steps': {'n': 1}, 'distance_km': false},
      ]) {
        analyzer.next = {'intent': 'log_activity', 'reply': 'ok', ...payload};
        final replies = await exec.handleText('log my workout from earlier');
        expect(replies.single.text, contains("couldn't find any activity numbers"));
      }
      expect(dao.savedActivities, isEmpty);
    });

    test('keeps valid fields and drops junk', () async {
      // Mirrors test_nl_log_activity_keeps_valid_fields_and_drops_junk.
      analyzer.next = {
        'intent': 'log_activity',
        'active_calories': 450,
        'steps': 'many',
        'distance_km': -3,
        'reply': 'ok',
      };
      final replies = await exec.handleText('gym session done');
      final row = dao.savedActivities.single;
      expect(row['active_calories'], 450);
      expect(row['steps'], isNull);
      expect(row['distance_km'], isNull);
      expect(replies.single.text, contains('450 kcal'));
      expect(replies.single.text.split('(').first, isNot(contains('km')));
    });
  });

  group('chat fallback + prompt build (spec §1.2/§4.9)', () {
    test('blank or non-string reply falls back to the default text', () async {
      for (final bad in [null, '', '   ', 42, ['x']]) {
        final replies =
            await exec.executeParsed({'intent': 'chat', 'reply': bad}, 'hm', []);
        expect(replies.single.text,
            "I'm not sure what you mean. Try describing a meal or correction!");
      }
    });

    test('prompt injects relative date context and server-format meal lines', () async {
      // Mirrors test_text_handler_injects_relative_date_context.
      final now = DateTime.now();
      final today = '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      final y = DateTime(now.year, now.month, now.day - 1);
      final yesterday = '${y.year.toString().padLeft(4, '0')}-'
          '${y.month.toString().padLeft(2, '0')}-'
          '${y.day.toString().padLeft(2, '0')}';
      const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

      dao.seed('白粥', 150);
      analyzer.next = {'intent': 'chat', 'reply': 'hi'};
      await exec.handleText('what did I eat yesterday?');

      expect(analyzer.lastPrompt,
          contains('today is $today (${weekdays[now.weekday - 1]}); yesterday was $yesterday'));
      expect(analyzer.lastPrompt,
          contains('[0] Date: 2026-07-17 | Time: 12:00 PM | '
              'Meal: 白粥 (~150 kcal) — Items: '));
      expect(analyzer.lastPrompt, contains('The user says: "what did I eat yesterday?"'));
      expect(dao.lastRecentDays, textEditWindowDays);
    });

    test('empty snapshot renders the no-meals sentinel line', () async {
      analyzer.next = {'intent': 'chat', 'reply': 'hi'};
      await exec.handleText('hello');
      expect(analyzer.lastPrompt, contains('No meals logged recently.'));
    });

    test('poison stored analysis cannot break prompt building', () async {
      dao.seed('x', 0, analysis: {
        'is_food': true,
        'food_items': ['scalar', 42, {'name': null}],
        // meal_description and total_calories missing entirely
      });
      analyzer.next = {'intent': 'chat', 'reply': 'hi'};
      final replies = await exec.handleText('hello');
      expect(replies.single.text, 'hi');
      expect(analyzer.lastPrompt,
          contains('[0] Date: 2026-07-17 | Time: 12:00 PM | '
              'Meal: Unknown (~0 kcal) — Items: ?'));
    });

    test('snapshot is in meal-clock order, the order the screens show', () async {
      // A catch-up scan ingests the backdated 08:00 breakfast photo AFTER
      // the 12:30 lunch that was shared directly: timestamp order is
      // [lunch, breakfast], but Today shows breakfast first — and "第一顿"
      // must mean the meal the owner sees first (spec §9).
      final lunchId = dao.seed('面条', 550, time: '12:30 PM');
      final breakfastId = dao.seed('白粥', 150, time: '08:00 AM');
      final dinnerYesterdayId =
          dao.seed('米饭', 400, date: '2026-07-16', time: '07:00 PM');
      analyzer.next = {
        'intent': 'correction',
        'meal_index': 1,
        'analysis': roastDuckAnalysis,
      };
      await exec.handleText('第一顿其实是烧鸭饭');

      final prompt = analyzer.lastPrompt!;
      expect(prompt, contains('[0] Date: 2026-07-16 | Time: 07:00 PM | Meal: 米饭'));
      expect(prompt, contains('[1] Date: 2026-07-17 | Time: 08:00 AM | Meal: 白粥'));
      expect(prompt, contains('[2] Date: 2026-07-17 | Time: 12:30 PM | Meal: 面条'));
      // The index resolves against the SAME sorted list the prompt showed.
      expect(dao.byId(breakfastId).analysis['meal_description'], '烧鸭饭');
      expect(dao.byId(lunchId).analysis['meal_description'], '面条');
      expect(dao.byId(dinnerYesterdayId).analysis['meal_description'], '米饭');
    });
  });

  group('safety wrappers (spec §3.3/§4.9)', () {
    test('null from the analyzer reports an AI-contact error', () async {
      analyzer.next = null;
      final replies = await exec.handleText('anything');
      expect(replies.single.text, '❌ Error contacting AI. Please try again.');
    });

    test('a throwing analyzer reports an AI-contact error', () async {
      analyzer.throwOnText = true;
      final replies = await exec.handleText('anything');
      expect(replies.single.text, '❌ Error contacting AI. Please try again.');
    });

    test('handleText contains ANY crash (safe-dispatcher parity)', () async {
      // Mirrors test_handle_text_message_safe_contains_any_crash.
      final exploding = _ExplodingDao();
      final safeExec =
          createExecutor(exploding, analyzer, settings) as DefaultNlExecutor;
      final replies = await safeExec.handleText('anything');
      expect(replies.single.text,
          '❌ Something went wrong handling that message. Please try again.');
    });

    test('quota pause refuses without a model call', () async {
      await settings
          .setQuotaPauseUntil(DateTime.now().add(const Duration(hours: 6)));
      final replies = await exec.handleText('log my lunch');
      expect(replies.single.text, contains('Gemini is paused right now.'));
      expect(replies.single.text, contains('did not send this request'));
      // dayTimeLabel's day and the phone's clock, as the add flow's pause
      // (executor_zh_test pins both clocks and both days).
      expect(replies.single.text, matches(RegExp(r'paused until '
          r'(Today|Tomorrow) \d{1,2}:\d\d( [AP]M)? '
          r'\(about [56]h\d\dm remaining\)')));
      expect(analyzer.lastPrompt, isNull); // NO model call during the pause
    });
  });

  // NlReply.applied drives the fix screen's "Applied this session" list: it
  // must be true ONLY for a change already written (loop find 2026-10-07).
  group('applied flag', () {
    Future<NlReply> one(dynamic action, String text) async =>
        (await exec.executeParsed(action, text, await dao.recentMeals())).single;

    test('true for every write the executor performs', () async {
      seedThreeMeals();
      expect(
          (await one({'intent': 'correction', 'meal_index': 1, 'analysis': roastDuckAnalysis},
                  '第二顿是烧鸭饭'))
              .applied,
          isTrue);
      expect(
          (await one({'intent': 'new_meal', 'analysis': roastDuckAnalysis}, 'roast duck'))
              .applied,
          isTrue);
      expect((await one({'intent': 'log_weight'}, 'I weigh 72.5 kg')).applied, isTrue);
      expect(
          (await one({'intent': 'log_activity', 'steps': 8000}, '8000 steps')).applied,
          isTrue);
    });

    test('false for refusals, chat and a delete that is only staged', () async {
      seedThreeMeals();
      final notApplied = <NlReply>[
        await one({'intent': 'correction', 'meal_index': 9, 'analysis': roastDuckAnalysis},
            'fix meal 9'),
        await one({'intent': 'correction', 'meal_index': 0, 'analysis': {}}, 'fix it'),
        await one({'intent': 'delete'}, 'delete'),
        await one({'intent': 'delete', 'meal_indices': [99]}, 'delete'),
        await one({'intent': 'delete', 'meal_indices': [0]}, 'delete the porridge'),
        await one({'intent': 'new_meal', 'analysis': {'is_food': false}}, 'a rock'),
        await one({'intent': 'log_weight'}, 'weigh me'),
        await one({'intent': 'log_activity'}, 'I moved'),
        await one({'intent': 'chat', 'reply': 'hi'}, 'hello'),
      ];
      expect(notApplied.map((r) => r.applied), everyElement(isFalse));
      expect(dao.deletedIds, isEmpty);

      analyzer.next = null;
      expect((await exec.handleText('anything')).single.applied, isFalse);
    });
  });
}

class _ExplodingDao extends FakeDao {
  @override
  Future<List<Meal>> recentMeals({int days = 7}) async =>
      throw StateError('db exploded');
}

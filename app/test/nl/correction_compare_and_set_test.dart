/// Fix a meal's correction is compare-and-set, on the real SQLite DAO (hunt
/// r2nlchat-4). The model answers from the prompt's line ('面条 (~800
/// kcal)'); a leftover deduction made the way the photo pipeline's
/// automatic check makes it, or an Edit meal save, that lands while the
/// request is out stays, and the reply says the fix was not applied. It
/// used to be overwritten with '800 kcal → 800 kcal (0)', and the leftover
/// photo, already set aside, was never checked again.
library;

import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart' show applyLeftover;
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/nl/executor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fakes.dart';

/// A model whose answer comes back after [duringCall] ran.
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late SqfliteMealsDao dao;
  setUp(() async {
    db = await openAppDatabase(path: inMemoryDatabasePath);
    dao = SqfliteMealsDao(db);
  });
  tearDown(() async => db.close());

  final today = isoDate(DateTime.now());
  Map<String, dynamic> noodles(num kcal) => {
        'is_food': true,
        'meal_description': '面条',
        'total_calories': kcal,
        'food_items': [
          {'name': '面条', 'estimated_calories': kcal},
        ],
      };
  final beefNoodles = <String, dynamic>{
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

  Future<int> saveNoodles() => dao.saveMeal(Meal(
        id: 0,
        date: today,
        time: '12:00 PM',
        timestamp: '${today}T12:00:00.000',
        source: MealSource.appWatch,
        imageHash: 'a1',
        analysis: noodles(800),
      ));

  Future<NlReply> fixWhile(Future<void> Function() write) async {
    final model = _AnswersAfter(write)..next = beefNoodles;
    final exec = createExecutor(dao, model, await testSettings());
    final replies = await exec.handleText('那碗面其实是牛肉面');
    expect(model.lastPrompt, contains('面条 (~800 kcal)'));
    return replies.single;
  }

  test('the automatic leftover deduction stays', () async {
    final id = await saveNoodles();
    // The automatic check holds the leftover photo, re-reads the meal,
    // re-bases and writes compare-and-set (photo_pipeline _applyAutoLeftover).
    final held = await dao.reservePhotoHash('b2', source: MealSource.appWatch);
    expect(held.stamp, isNotNull);
    final reply = await fixWhile(() async {
      final snap = (await dao.mealSnapshot(id))!;
      final cut = applyLeftover(snap.meal.analysis, const {
        'leftover_of': 0,
        'confidence': 0.9,
        'leftover_fraction': 0.5,
      }, leftoverPhotoMd5: 'b2', appliedAtIso: '${today}T13:00:00.000')!;
      expect(
          await dao.applyLeftoverVerdict('b2', id, cut.adjusted,
              ownerStamp: held.stamp, expectedRaw: snap.rawAnalysis),
          isTrue);
    });
    expect(reply.applied, isFalse);
    expect(reply.text, contains('That meal changed'));
    final stored = (await dao.mealSnapshot(id))!.meal.analysis;
    expect(stored['total_calories'], 400);
    expect((stored['leftover'] as Map)['leftover_photo_md5'], 'b2');
    expect((await dao.photoStatus('b2'))?.status, IngestionStatus.skipped);
  });

  test('an Edit meal save made after leaving Fix stays', () async {
    final id = await saveNoodles();
    final reply = await fixWhile(() async {
      final snap = (await dao.mealSnapshot(id))!;
      expect(
          await dao.updateMealFieldsIfUnchanged(id,
              expectedRaw: snap.rawAnalysis, analysis: noodles(650)),
          isTrue);
    });
    expect(reply.applied, isFalse);
    expect((await dao.mealSnapshot(id))!.meal.analysis['total_calories'], 650);
  });

  test('a meal deleted meanwhile is not called corrected', () async {
    final id = await saveNoodles();
    final reply = await fixWhile(() => dao.deleteMeal(id));
    expect(reply.applied, isFalse);
    expect(reply.text, isNot(contains('Corrected')));
    expect(reply.text, contains('That meal was deleted'));
    expect(await dao.mealSnapshot(id), isNull);
  });

  test('two corrections of one meal in one reply both land', () async {
    // '那碗面是牛肉面，而且只有600千卡': the second builds on what the
    // first wrote, as read back from the analysis column (a fraction, and
    // a number JSON cannot carry, which is stored as 0, included).
    final id = await saveNoodles();
    final first = {
      ...beefNoodles,
      'analysis': {
        ...beefNoodles['analysis'] as Map,
        'total_calories': 600.5,
        'food_items': [
          {'name': '牛肉面', 'estimated_calories': 600.5, 'protein_g': 1e999},
        ],
      },
    };
    final model = FakeAnalyzer()
      ..next = {
        'intent': 'multi',
        'actions': [first, beefNoodles],
      };
    final exec = createExecutor(dao, model, await testSettings());
    final replies = await exec.handleText('那碗面是牛肉面，而且只有600千卡');
    expect(replies.map((r) => r.applied), [isTrue, isTrue],
        reason: replies.map((r) => r.text).join('\n'));
    final snap = (await dao.mealSnapshot(id))!;
    expect(snap.meal.analysis['meal_description'], '牛肉面');
    expect(snap.meal.analysis['total_calories'], 800);
  });

  test('with nothing changed meanwhile the fix lands', () async {
    final id = await saveNoodles();
    final reply = await fixWhile(() async {});
    expect(reply.applied, isTrue, reason: reply.text);
    final snap = (await dao.mealSnapshot(id))!;
    expect(snap.meal.analysis['meal_description'], '牛肉面');
    expect(snap.corrected, isTrue);
  });
}

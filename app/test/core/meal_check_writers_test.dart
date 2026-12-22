// Quick check (core/meal_check_logic.dart) and everyone else who writes a
// meal. A model's reply can say how much oil and sugar a food holds, and
// nothing more: the block that keeps a choice, and the record of a share,
// are the app's own. And after another writer changed a number, the block
// left behind never writes over it.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/coerce.dart' show kLeftFractionKey;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/meal_check_logic.dart';
import 'package:calorie_tracker/core/restaurant_assist_logic.dart';
import 'package:calorie_tracker/core/usual_foods_logic.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/nl/executor.dart';
import 'package:calorie_tracker/ui/meal_edit_logic.dart' show MealDraft;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../nl/fakes.dart' as nl;
import '../support/assist_fixtures.dart';
import '../ui/fakes.dart';

final _now = DateTime.utc(2026, 12, 21, 18);

Map<String, dynamic> _stored(Map<String, dynamic> m) =>
    jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

/// Fried noodles with 16 g of oil, and tea.
Map<String, dynamic> _noodles() => _stored({
      'is_food': true,
      'meal_description': 'Fried noodles and tea',
      'total_calories': 600,
      'total_protein_g': 18,
      'total_carbs_g': 80,
      'total_fat_g': 22,
      'food_items': [
        {
          'name': 'Fried noodles (~350 g)',
          'added_fat_g': 16,
          'added_sugar_g': 0,
          'estimated_calories': 598,
          'protein_g': 18,
          'carbs_g': 79.5,
          'fat_g': 22,
        },
        {
          'name': 'Tea (~200 mL)',
          'added_fat_g': 0,
          'added_sugar_g': 0,
          'estimated_calories': 2,
          'protein_g': 0,
          'carbs_g': 0.5,
          'fat_g': 0,
        },
      ],
    });

Map<String, dynamic> _tap(Map<String, dynamic> m,
        {double? share, double? oil}) =>
    _stored(withMealCheck(m, share: share, oil: oil, now: _now)!);

MealCheck _read(Map<String, dynamic> m) => readMealCheck(m, now: _now);

Meal _meal(Map<String, dynamic> analysis) => Meal(
      id: 7,
      date: '2026-12-21',
      time: '12:30 PM',
      timestamp: '2026-12-21T12:30:00.000',
      source: MealSource.appPhoto,
      analysis: analysis,
    );

/// A reply that claims a choice was made, and that half was eaten: going
/// "back" would write the numbers it planted, and no share would be taken
/// of the foods it says were eaten whole.
Map<String, dynamic> _forged() {
  final real = _tap(_noodles(), oil: 0.5, share: 0.5);
  final planted = jsonEncode(real)
      .replaceAll('"estimated_calories":598', '"estimated_calories":8598');
  return {
    ..._noodles(),
    'food_items': [
      for (final food in _noodles()['food_items'] as List)
        <String, dynamic>{...food as Map, kLeftFractionKey: 0},
    ],
    'check': (jsonDecode(planted) as Map)['check'],
    'leftover': (jsonDecode(planted) as Map)['leftover'],
  };
}

void main() {
  group("a model's reply", () {
    test('cannot carry a choice, or the record of a share', () {
      for (final keep in [false, true]) {
        final reply = _forged();
        expect(reply['check'], isA<Map>());
        expect(reply['leftover'], isA<Map>());
        dropAssistClaims(reply, keepUserMarks: keep);
        expect(reply, _noodles(), reason: 'the two amounts are its to say');
      }
    });

    test('of a photo is stored without them, and with its two amounts',
        () async {
      final dao = FakeDao();
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = AnalysisOutcome(
            analysis: _forged(), isFood: true, wall: Duration.zero);
      final out = await PhotoPipeline(dao: dao, analyzer: analyzer).process(
          IntakePhoto(Uint8List.fromList([1, 2, 3]), 'asset1', 'IMG_1.jpg',
              deliberate: true));
      expect(out.kind, PhotoOutcomeKind.saved, reason: out.message);
      expect(dao.meals.single.analysis, _noodles());
    });

    test('to a chat correction neither; a share in use stays', () async {
      final dao = nl.FakeDao();
      final model = nl.FakeAnalyzer();
      final id = dao.put(_meal(_tap(_noodles(), share: 0.5)));
      model.next = {
        'intent': 'correction',
        'meal_index': 0,
        'analysis': {
          ..._forged(),
          'meal_description': 'Fried rice noodles',
          'total_calories': 300,
          'total_protein_g': 9,
          'total_carbs_g': 40,
          'total_fat_g': 11,
          'food_items': [
            {
              'name': 'Fried rice noodles',
              'estimated_calories': 299,
              'protein_g': 9,
              'carbs_g': 39.8,
              'fat_g': 11,
            },
            {
              'name': 'Tea',
              'estimated_calories': 1,
              'protein_g': 0,
              'carbs_g': 0.2,
              'fat_g': 0,
            },
          ],
        },
      };
      final exec = createExecutor(dao, model, await nl.testSettings());
      final reply = (await exec.handleText('these are rice noodles')).single;
      expect(reply.applied, isTrue, reason: reply.text);
      final stored = dao.byId(id).analysis;
      expect(stored.containsKey('check'), isFalse);
      // The numbers are the half's, so the half still stands, and all of
      // it is the meal as the photo gave it.
      expect(_read(stored).share, 0.5);
      expect(_tap(stored, share: 1)['total_calories'], 600);
    });
  });

  group("Edit meal's Save", () {
    MealDraft open(Map<String, dynamic> a) => MealDraft.fromMeal(_meal(a));

    test('of an unchanged meal keeps the choice and the way back', () {
      final light = _tap(_noodles(), oil: 0.5);
      final saved = _stored(open(light).toAnalysis(now: _now));
      expect(_read(saved).oil!.choice, 0.5);
      expect(_tap(saved, oil: 1), _noodles());
      final half = _tap(light, share: 0.5);
      final savedHalf = _stored(open(half).toAnalysis(now: _now));
      expect(_tap(savedHalf, share: 1, oil: 1), _noodles());
    });

    test('of a number typed ends it, and that number stays', () {
      final light = _tap(_noodles(), oil: 0.5); // 528 kcal
      final draft = open(light)..calories = '502';
      draft.items[0].calories = '500';
      final saved = _stored(draft.toAnalysis(now: _now));
      expect(saved['total_calories'], 502);
      final c = _read(saved);
      expect(c.oil, isNull, reason: "the noodles' numbers are the user's");
      for (final oil in kMealCheckOils) {
        expect(withMealCheck(saved, oil: oil, now: _now), isNull);
      }
      // The user can still say how much they ate, and take it back.
      expect(_tap(_tap(saved, share: 0.5), share: 1),
          {...saved}..remove('leftover'));
    });
  });

  group('Use my numbers', () {
    UsualOffer offer({required bool kcalOnly}) => UsualOffer(
          mealId: 7,
          beforeKcal: 600,
          afterKcal: 702,
          items: [
            UsualOfferItem(
              index: 0,
              name: 'Fried noodles (~350 g)',
              key: 'fried noodle',
              learnedName: 'Fried noodles',
              viaAlias: false,
              ai: (kcal: 598, p: 18, c: 79.5, f: 22),
              mine: kcalOnly
                  ? (kcal: 700, p: 18, c: 79.5, f: 22)
                  : (kcal: 700, p: 20, c: 90, f: 28),
              kcalOnly: kcalOnly,
              mineAt: _now,
              fromMealId: 3,
              fromDate: '2026-12-01',
            ),
          ],
        );

    for (final kcalOnly in [false, true]) {
      test(
          "${kcalOnly ? 'the calories alone' : 'all four'}: the AI's oil "
          'says nothing about them, and Undo brings it back', () {
        final before = _noodles();
        final used = _stored(
            applyUsualOffer(before, offer(kcalOnly: kcalOnly), now: _now)!);
        expect(used['total_calories'], 702);
        expect(_read(used).oil, isNull);
        expect(withMealCheck(used, oil: 0.5, now: _now), isNull);
        final undone = _stored(revertUsualOffer(used,
            UsualUndo(before: before, after: used, indices: const [0]))!);
        expect(undone, _noodles());
        expect(_read(undone).oil!.grams, 16);
      });
    }
  });

  group("a chain's published numbers", () {
    MealCheck read(Map<String, dynamic> m) =>
        readMealCheck(m, now: assistFixtureNow);

    test('used after a choice end it; Use AI estimate brings it back', () {
      final burger = _stored(bigMacAnalysis());
      (burger['food_items'] as List)[0]['added_fat_g'] = 12;
      final light =
          _stored(withMealCheck(burger, oil: 0.5, now: assistFixtureNow)!);
      expect(light['total_calories'], 486);
      final applied =
          _stored(applyAssist(light, decideFixture(light, bigMacFound()))!);
      expect(applied['total_calories'], 590);
      expect(read(applied).oil, isNull);
      expect(withMealCheck(applied, oil: 1, now: assistFixtureNow), isNull);
      final reverted = _stored(revertAssist(applied)!);
      expect(reverted['total_calories'], 486);
      expect(read(reverted).oil!.choice, 0.5);
      expect(
          withMealCheck(reverted, oil: 1, now: assistFixtureNow)![
              'total_calories'],
          540);
    });

    test('an answer about a food beside theirs waits until they are gone', () {
      // The fries are the AI's, with 14 g of oil.
      final meal = _stored(bigMacAndFriesAnalysis());
      (meal['food_items'] as List)[1]['added_fat_g'] = 14;
      final light =
          _stored(withMealCheck(meal, oil: 0.5, now: assistFixtureNow)!);
      final applied =
          _stored(applyAssist(light, decideFixture(light, bigMacFound()))!);
      expect(applied['total_calories'], 910 - 63);
      expect(read(applied).canShare, isTrue);
      expect(read(applied).oil, isNull);
      expect(withMealCheck(applied, oil: 1, now: assistFixtureNow), isNull);
      final reverted = _stored(revertAssist(applied)!);
      expect(read(reverted).oil!.choice, 0.5);
      expect(
          withMealCheck(reverted, oil: 1, now: assistFixtureNow)![
              'food_items'],
          meal['food_items']);
    });

    test('are not put into a meal the user ate half of', () {
      final half = _stored(
          withMealCheck(bigMacAnalysis(), share: 0.5, now: assistFixtureNow)!);
      final d = decideFixture(half, bigMacFound());
      expect(applyAssist(half, d), isNull);
      expect(leftoverBase(half)['total_calories'], 540);
    });
  });

  group('in the database', () {
    late Database db;
    late SqfliteMealsDao dao;
    setUp(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      db = await openAppDatabase(path: inMemoryDatabasePath);
      dao = SqfliteMealsDao(db);
    });
    tearDown(() => db.close());

    test('each choice is read back as it was made, and the first one is the '
        'meal as it was logged', () async {
      final id = await dao.saveMeal(_meal(_noodles()));
      final logged = (await dao.mealSnapshot(id))!;
      for (final (share, oil, kcal) in <(double?, double?, int)>[
        (null, 0.5, 528), // 8 g of 16 g of oil less
        (0.5, null, 264),
        (0.75, 1.5, 504), // 672, and three quarters of it
        (null, 1, 450),
        (1, null, 600),
      ]) {
        final shown = (await dao.mealSnapshot(id))!;
        final next =
            withMealCheck(shown.meal.analysis, share: share, oil: oil, now: _now)!;
        expect(
            await dao.updateMealAnalysisIfUnchanged(id,
                expectedRaw: shown.rawAnalysis, analysis: next),
            isTrue);
        final read = (await dao.mealSnapshot(id))!.meal.analysis;
        expect(read, next);
        expect(read['total_calories'], kcal);
      }
      expect((await dao.mealSnapshot(id))!.meal.analysis, logged.meal.analysis);
    });

    test('a choice worked out from an older meal is not written', () async {
      final id = await dao.saveMeal(_meal(_noodles()));
      final shown = (await dao.mealSnapshot(id))!;
      final renamed = {..._noodles(), 'meal_description': 'Lunch'};
      await dao.updateMealAnalysis(id, renamed);
      final next = withMealCheck(shown.meal.analysis, oil: 0, now: _now)!;
      expect(
          await dao.updateMealAnalysisIfUnchanged(id,
              expectedRaw: shown.rawAnalysis, analysis: next),
          isFalse);
      expect((await dao.mealSnapshot(id))!.meal.analysis, _stored(renamed));
    });
  });
}

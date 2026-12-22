// AUTOMATIC leftover detection (2026-08-05): the watcher's own analysis
// call carries today's meals; a confident leftover_of reply ADJUSTS the
// original instead of logging a double-count. These pin the gate, the
// application, and every fall-through.
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/meal_check_logic.dart' show withMealCheck;
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/model_reply.dart'
    show photoOutcomeFromReply;
import 'package:calorie_tracker/ui/background_glue.dart' show mealCardBody;
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/meal_edit_logic.dart' show MealDraft;
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

Meal _meal(int id, String time, num kcal) => Meal(
      id: id,
      date: isoDate(DateTime.now()),
      time: time,
      timestamp: '${isoDate(DateTime.now())}T08:00:0$id',
      source: 'app_watch',
      imageHash: 'orig-$id',
      analysis: {
        'is_food': true,
        'meal_description': 'Cafeteria tray $id',
        'total_calories': kcal,
        'total_protein_g': 40,
        'total_carbs_g': 90,
        'total_fat_g': 40,
        'food_items': [
          {'name': 'Rice (~200 g)', 'estimated_calories': 300},
          {'name': 'Pork (~150 g)', 'estimated_calories': kcal - 300},
        ],
      },
    );

/// When these tests' photos are taken: late on the day [_meal]'s meals are
/// on, so every one of them was eaten before it. Only meals eaten before a
/// photo ride along to the leftover check (B14), and a photo dated by the
/// real clock would make each test depend on the time of day it runs at.
DateTime _lateToday() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, 23, 59);
}

Map<String, dynamic> _leftoverReply(
        {num index = 0, double confidence = 0.9}) =>
    {
      'is_food': true,
      'leftover_of': index,
      'confidence': confidence,
      'leftover_fraction': 0.4,
      'items': [
        {'name': 'Rice (~200 g)', 'left_fraction': 1.0},
        {'name': 'Pork (~150 g)', 'left_fraction': 0.0},
      ],
      'note': 'same tray, rice untouched',
    };

/// A reply that names a leftover AND carries a full meal of its own: when
/// the gate refuses the leftover, the meal is still a meal.
Map<String, dynamic> _dualReply({num index = 0, double confidence = 0.9}) =>
    {
      ..._leftoverReply(index: index, confidence: confidence),
      'meal_description': 'Fried rice',
      'total_calories': 520,
      'food_items': [
        {'name': 'Fried rice (~300 g)', 'estimated_calories': 520},
      ],
    };

void main() {
  late FakeDao dao;
  late FakeAnalyzer analyzer;
  late PhotoPipeline pipeline;
  final notifications = <PhotoOutcome>[];

  setUp(() {
    dao = FakeDao();
    analyzer = FakeAnalyzer();
    notifications.clear();
    pipeline = PhotoPipeline(
        dao: dao,
        analyzer: analyzer,
        hasher: (_) async => 'leftover-hash-1',
        notify: notifications.add);
  });

  IntakePhoto photo() => IntakePhoto(
      Uint8List.fromList([7]), 'w1', 'IMG_7.jpg',
      capturedAt: _lateToday());

  test('a confident leftover_of ADJUSTS the original — no new meal',
      () async {
    dao.put(_meal(1, '01:34 PM', 965));
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
    final out = await pipeline.process(photo());
    expect(out.kind, PhotoOutcomeKind.leftoverApplied);
    expect(dao.meals, hasLength(1), reason: 'no double-count row');
    final updated = dao.meals.single;
    expect(updated.analysis['total_calories'], 665); // pork eaten, rice left
    expect(updated.analysis['leftover']['original']['total_calories'], 965);
    expect(dao.ledger['leftover-hash-1'], IngestionStatus.skipped);
    expect(notifications.single.kind, PhotoOutcomeKind.leftoverApplied);
    expect(notifications.single.message, contains('Leftovers deducted'));
    // The prompt data really carried the candidate.
    expect(analyzer.lastRecentMeals, hasLength(1));
    expect(analyzer.lastRecentMeals!.single['meal_description'],
        'Cafeteria tray 1');
  });

  // Android, view-after-share lane: a shared photo's leftover deduction
  // offers View on the meal it cut (meal_reveal.dart revealForShared).
  test("a shared photo's deduction is flagged shared and names the meal it "
      'cut; an automatic one is not', () async {
    dao.put(_meal(1, '01:34 PM', 965));
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
    final out = await pipeline.process(IntakePhoto(
        Uint8List.fromList([7]), '', 'IMG_7.jpg',
        capturedAt: _lateToday(), deliberate: true, shareDelivery: 3));
    expect(out.kind, PhotoOutcomeKind.leftoverApplied);
    expect(out.shared, isTrue);
    expect(out.mealId, 1);
    expect(notifications.single.shared, isTrue);

    // The same plate seen by the automatic scan: not shared.
    final watched = await PhotoPipeline(
            dao: FakeDao()..put(_meal(1, '01:34 PM', 965)),
            analyzer: analyzer,
            hasher: (_) async => 'leftover-hash-2')
        .process(photo());
    expect(watched.kind, PhotoOutcomeKind.leftoverApplied);
    expect(watched.shared, isFalse);
  });

  // Write safety (design R6a): the candidate list is as old as the model
  // call; the deduction is re-based on the meal as stored at write time and
  // written compare-and-set.
  group('a meal that changed during the analysis', () {
    /// A restaurant lookup lands: published pork, totals moved with it.
    Future<void> landLookup(int id) async {
      final snap = (await dao.mealSnapshot(id))!;
      final a = snap.meal.analysis;
      final items = [
        for (final it in a['food_items'] as List) Map<String, dynamic>.from(it),
      ];
      items[1]['estimated_calories'] = 865;
      items[1]['published'] = true;
      expect(
          await dao.applyAssist(id, expectedRaw: snap.rawAnalysis, analysis: {
            ...a,
            'food_items': items,
            'total_calories': 1165,
          }),
          isTrue);
    }

    /// Rewrites meal [id] directly, as some other writer would.
    void rewrite(int id, Object marker) {
      final i = dao.meals.indexWhere((m) => m.id == id);
      final m = dao.meals[i];
      dao.meals[i] = Meal(
          id: m.id,
          date: m.date,
          time: m.time,
          timestamp: m.timestamp,
          source: m.source,
          imageHash: m.imageHash,
          analysis: {...m.analysis, 'rewritten': marker});
    }

    test('the deduction is re-based on it, same fractions', () async {
      dao.put(_meal(1, '01:34 PM', 965));
      analyzer
        ..nextPhotoOutcome = AnalysisOutcome(
            analysis: _leftoverReply(), isFood: true, wall: Duration.zero)
        ..onAnalyze = () => landLookup(1);
      final out = await pipeline.process(photo());
      expect(out.kind, PhotoOutcomeKind.leftoverApplied);
      final m = dao.byId(1);
      expect(m.analysis['total_calories'], 865,
          reason: 'rice left, the published pork eaten');
      expect(m.analysis['leftover']['original']['total_calories'], 1165);
      expect(out.previousAnalysis!['total_calories'], 1165,
          reason: 'the undo restores the meal as this deduction found it');
      expect(out.kcal, '865');
      expect(out.deductedKcal, 300);
      expect(dao.ledger['leftover-hash-1'], IngestionStatus.skipped);
    });

    test('a write between the re-read and the write gets one re-based retry',
        () async {
      dao.put(_meal(1, '01:34 PM', 965));
      analyzer.nextPhotoOutcome = AnalysisOutcome(
          analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
      var landed = false;
      dao.beforeCompareAndSet = (id) async {
        if (landed) return;
        landed = true;
        await landLookup(id);
      };
      final out = await pipeline.process(photo());
      expect(out.kind, PhotoOutcomeKind.leftoverApplied);
      expect(dao.compareMisses, 1);
      expect(dao.byId(1).analysis['total_calories'], 865);
    });

    test('a second miss releases the photo: nothing deducted, no meal '
        'logged, nothing announced', () async {
      dao.put(_meal(1, '01:34 PM', 965));
      analyzer.nextPhotoOutcome = AnalysisOutcome(
          analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
      var n = 0;
      dao.beforeCompareAndSet = (id) async => rewrite(id, ++n);
      final out = await pipeline.process(photo());
      expect(out.kind, PhotoOutcomeKind.failed);
      expect(out.retryable, isTrue,
          reason: 'the next scan asks again, against the day as it is then');
      expect(out.reason, leftoverConflictReason);
      expect(dao.compareMisses, 2);
      expect(dao.meals, hasLength(1), reason: 'never logged as its own meal');
      expect(dao.byId(1).analysis.containsKey('leftover'), isFalse);
      expect(dao.byId(1).analysis['total_calories'], 965);
      expect(dao.ledger.containsKey('leftover-hash-1'), isFalse,
          reason: 'released, not tombstoned');
      expect(notifications, isEmpty);
    });

    test('a meal deleted meanwhile: released, and the leftovers are not '
        'logged as a meal', () async {
      dao.put(_meal(1, '01:34 PM', 965));
      analyzer
        ..nextPhotoOutcome = AnalysisOutcome(
            analysis: _leftoverReply(), isFood: true, wall: Duration.zero)
        ..onAnalyze = () => dao.deleteMeal(1);
      final out = await pipeline.process(photo());
      expect(out.kind, PhotoOutcomeKind.failed);
      expect(out.reason, leftoverConflictReason);
      expect(dao.meals, isEmpty);
      expect(dao.ledger.containsKey('leftover-hash-1'), isFalse);
    });

    test('the add flow says why, in en and zh, and a backed-out pick keeps '
        'the reason', () async {
      dao.put(_meal(1, '01:34 PM', 965));
      analyzer.nextPhotoOutcome = AnalysisOutcome(
          analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
      var n = 0;
      dao.beforeCompareAndSet = (id) async => rewrite(id, ++n);
      final out = await pipeline.process(
          IntakePhoto(Uint8List.fromList([7]), 'w1', 'IMG_7.jpg',
              capturedAt: _lateToday(), deliberate: true));
      expect(out.reason, leftoverConflictReason);
      final en = AppLocalizationsEn(), zh = AppLocalizationsZh();
      expect(outcomeBody(en, out, deliberate: true),
          'That meal changed while the leftovers were being estimated, so '
          'nothing was deducted. Try again.');
      expect(outcomeBody(zh, out, deliberate: true),
          '估算剩菜期间那一餐被修改了，所以没有扣除。请重试。');
      final picked = unannouncedOutcome(out, picked: true)!;
      expect(picked.reason, leftoverConflictReason);
      expect(outcomeSnackbar(zh, picked), contains('它所属的那一餐刚被修改'));
      expect(outcomeSnackbar(en, picked),
          contains('the meal it belongs to changed meanwhile'));
    });
  });

  test('low confidence falls through to a NORMAL new meal', () async {
    dao.put(_meal(1, '01:34 PM', 965));
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _dualReply(confidence: 0.4),
        isFood: true,
        wall: Duration.zero);
    final out = await pipeline.process(photo());
    expect(out.kind, PhotoOutcomeKind.saved);
    expect(dao.meals, hasLength(2),
        reason: 'uncertain verdicts must not silently shrink a real meal');
    expect(dao.meals.first.analysis['total_calories'], 965,
        reason: 'the original is untouched');
    // What was stored is the reply's own meal, not an empty shell.
    expect(dao.meals.last.analysis['meal_description'], 'Fried rice');
    expect(dao.meals.last.analysis['total_calories'], 520);
    expect(out.message, 'Meal logged: Fried rice — ~520 kcal');
  });

  // docs/ARCHITECTURE.md: applied "only when the model's confidence is at
  // least 0.75". 0.74 is refused in 'a leftover reply nothing could be
  // applied from' below.
  test('a confidence of exactly 0.75 is applied', () async {
    dao.put(_meal(1, '01:34 PM', 965));
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _leftoverReply(confidence: 0.75),
        isFood: true,
        wall: Duration.zero);
    final out = await pipeline.process(photo());
    expect(out.kind, PhotoOutcomeKind.leftoverApplied);
    expect(dao.meals, hasLength(1));
    expect(dao.meals.single.analysis['total_calories'], 665);
  });

  // Models omit the overall fraction, and the server sends a NaN one as
  // null with the items kept: the rows alone are the answer, and a food
  // the reply does not name was eaten ("items not visible count as eaten").
  test('a reply with item fractions only is applied; a food it does not '
      'name was eaten', () async {
    dao.put(_meal(1, '01:34 PM', 965));
    final reply = Map<String, dynamic>.of(_leftoverReply())
      ..remove('leftover_fraction')
      ..['items'] = [
        {'name': 'Rice (~200 g)', 'left_fraction': 1.0},
      ];
    analyzer.nextPhotoOutcome =
        AnalysisOutcome(analysis: reply, isFood: true, wall: Duration.zero);
    final out = await pipeline.process(photo());
    expect(out.kind, PhotoOutcomeKind.leftoverApplied);
    expect(dao.meals, hasLength(1), reason: 'no double-count row');
    final adjusted = dao.meals.single.analysis;
    expect(adjusted['total_calories'], 665);
    final rows = (adjusted['food_items'] as List).cast<Map>();
    expect(rows[0]['estimated_calories'], 0, reason: 'the rice was left');
    expect(rows[1]['estimated_calories'], 665, reason: 'the pork was eaten');
  });

  test('the save and the deduction snackbars say 千卡 in Chinese, English '
      'word for word as before', () async {
    // The summary was English inside the zh frame: '已记录：… — ~485 kcal'
    // (simulator 2026-10-12).
    final en = AppLocalizationsEn(), zh = AppLocalizationsZh();
    dao.put(_meal(1, '01:34 PM', 965));
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
    final cut = await pipeline.process(photo());
    expect(cut.kind, PhotoOutcomeKind.leftoverApplied);
    expect(outcomeSnackbar(en, cut), cut.message);
    expect(outcomeSnackbar(zh, cut),
        '已扣除剩菜：Cafeteria tray 1 —— 减 300 千卡，现约 665 千卡');

    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: {
          'is_food': true,
          'meal_description': '红烧肉',
          'total_calories': 485,
        },
        isFood: true,
        wall: Duration.zero);
    final saved = await PhotoPipeline(
            dao: dao, analyzer: analyzer, hasher: (_) async => 'new-hash-2')
        .process(photo());
    expect(saved.kind, PhotoOutcomeKind.saved);
    expect(saved.message, 'Meal logged: 红烧肉 — ~485 kcal');
    expect(outcomeSnackbar(en, saved), saved.message);
    expect(outcomeSnackbar(zh, saved), '已记录：红烧肉 —— 约 485 千卡');
  });

  // The L3 rule (format.dart displayTotalCalories): '1,300', as the saved
  // meal's card, Today's header and the daily summary print it. The
  // deduction's line said '−1200 kcal, now ~1300 kcal' (h1212 notif-5).
  test('a deduction over a thousand kcal is said with separators, like '
      'every other total, in both languages', () async {
    final en = AppLocalizationsEn(), zh = AppLocalizationsZh();
    dao.put(Meal(
      id: 1,
      date: isoDate(DateTime.now()),
      time: '01:34 PM',
      timestamp: '${isoDate(DateTime.now())}T08:00:01',
      source: 'app_watch',
      imageHash: 'orig-1',
      analysis: {
        'is_food': true,
        'meal_description': 'Party platter',
        'total_calories': 2500,
        'total_protein_g': 90,
        'total_carbs_g': 250,
        'total_fat_g': 110,
        'food_items': [
          {'name': 'Fried rice (~800 g)', 'estimated_calories': 1200},
          {'name': 'Ribs (~600 g)', 'estimated_calories': 1300},
        ],
      },
    ));
    analyzer.nextPhotoOutcome = AnalysisOutcome(analysis: {
      'is_food': true,
      'leftover_of': 0,
      'confidence': 0.9,
      'leftover_fraction': 0.48,
      'items': [
        {'name': 'Fried rice (~800 g)', 'left_fraction': 1.0},
        {'name': 'Ribs (~600 g)', 'left_fraction': 0.0},
      ],
      'note': 'rice untouched',
    }, isFood: true, wall: Duration.zero);
    final out = await pipeline.process(photo());
    expect(out.kind, PhotoOutcomeKind.leftoverApplied, reason: out.message);
    expect(dao.meals.single.analysis['total_calories'], 1300);
    expect(out.deductedKcal, 1200, reason: 'the number itself stays a number');
    expect(out.message,
        'Leftovers deducted: Party platter — −1,200 kcal, now ~1,300 kcal');
    expect(out.detail, 'Party platter — −1,200 kcal, now ~1,300 kcal');
    expect(out.kcal, '1,300');
    expect(outcomeSnackbar(en, out), out.message);
    expect(outcomeBody(zh, out),
        '已扣除剩菜：Party platter —— 减 1,200 千卡，现约 1,300 千卡');
  });

  // h1212 r2reports-1: a second leftover photo of a meal already cut is
  // re-based on the original plate. The line measured from that hidden
  // original said "−150 kcal, now ~815 kcal" on a meal that went from 665
  // UP to 815, and "−300 kcal" on one it left at 665. It now says the
  // change to the meal as the user saw it.
  group('a second leftover photo of a meal already cut', () {
    final en = AppLocalizationsEn(), zh = AppLocalizationsZh();

    Future<PhotoOutcome> secondPhoto(double riceLeft,
        {double porkLeft = 0.0}) async {
      dao.put(_meal(1, '01:34 PM', 965));
      analyzer.nextPhotoOutcome = AnalysisOutcome(
          analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
      final first = await pipeline.process(photo());
      expect(first.deductedKcal, 300);
      expect(first.message,
          'Leftovers deducted: Cafeteria tray 1 — −300 kcal, now ~665 kcal');
      analyzer.nextPhotoOutcome = AnalysisOutcome(analysis: {
        ..._leftoverReply(),
        'items': [
          {'name': 'Rice (~200 g)', 'left_fraction': riceLeft},
          {'name': 'Pork (~150 g)', 'left_fraction': porkLeft},
        ],
      }, isFood: true, wall: Duration.zero);
      return PhotoPipeline(
              dao: dao,
              analyzer: analyzer,
              hasher: (_) async => 'leftover-hash-2',
              notify: notifications.add)
          .process(IntakePhoto(Uint8List.fromList([8]), 'w2', 'IMG_8.jpg',
              capturedAt: _lateToday()));
    }

    test('more eaten since: the meal goes up, and every line says so',
        () async {
      final out = await secondPhoto(0.5);
      expect(out.kind, PhotoOutcomeKind.leftoverApplied);
      expect(dao.byId(1).analysis['total_calories'], 815);
      expect(out.deductedKcal, -150);
      expect(out.kcal, '815');
      expect(out.message,
          'Leftovers updated: Cafeteria tray 1 — +150 kcal, now ~815 kcal');
      expect(out.detail, 'Cafeteria tray 1 — +150 kcal, now ~815 kcal');
      expect(outcomeSnackbar(en, out), out.message);
      expect(outcomeBody(zh, out),
          '剩菜扣除已更新：Cafeteria tray 1 —— 加 150 千卡，现约 815 千卡');
      expect(mealCardBody(en, out), out.detail);
      expect(mealCardBody(zh, out), 'Cafeteria tray 1 —— 加 150 千卡，现约 815 千卡');
      expect(notifications.last.message, out.message);
    });

    test('the same remains again: no change, said as none', () async {
      final out = await secondPhoto(1.0);
      expect(dao.byId(1).analysis['total_calories'], 665);
      expect(out.deductedKcal, 0);
      expect(out.message,
          'Leftovers updated: Cafeteria tray 1 — no change, still ~665 kcal');
      expect(outcomeSnackbar(en, out), out.message);
      expect(outcomeBody(zh, out), '剩菜扣除已更新：Cafeteria tray 1 —— 没有变化，仍约 665 千卡');
      expect(mealCardBody(zh, out), 'Cafeteria tray 1 —— 没有变化，仍约 665 千卡');
    });

    test('more left than the first photo said: the cut from the meal as it '
        'was', () async {
      final out = await secondPhoto(1.0, porkLeft: 0.4);
      // Rice all left, 40% of the pork: 399 of 965 eaten, 266 below 665.
      expect(dao.byId(1).analysis['total_calories'], 399);
      expect(out.deductedKcal, 266);
      expect(out.message,
          'Leftovers deducted: Cafeteria tray 1 — −266 kcal, now ~399 kcal');
      expect(outcomeBody(zh, out),
          '已扣除剩菜：Cafeteria tray 1 —— 减 266 千卡，现约 399 千卡');
    });
  });

  // Quick check: the user said how much of the food on the table they ate.
  // What a photo shows is left there was mostly not theirs.
  group('a meal the user gave their share of', () {
    late Map<String, dynamic> quarter;
    setUp(() async {
      dao.put(_meal(1, '01:34 PM', 1060));
      quarter = withMealCheck(dao.byId(1).analysis,
          share: 0.25, now: DateTime.now())!;
      await dao.updateMealAnalysis(1, quarter);
      expect(dao.byId(1).analysis['total_calories'], 265);
      analyzer.nextPhotoOutcome = AnalysisOutcome(
          analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
    });

    test('keeps its numbers, and the leftovers are no meal of their own',
        () async {
      final out = await pipeline.process(photo());
      expect(out.kind, PhotoOutcomeKind.leftoverApplied);
      final meal = dao.meals.single.analysis;
      expect(meal, {...quarter, 'leftover': meal['leftover']});
      expect(eatenShareOf(meal), 0.25);
      expect(leftoverPhotoOf(meal), 'leftover-hash-1');
      expect(dao.ledger['leftover-hash-1'], IngestionStatus.skipped);
      expect(out.message,
          'Leftovers updated: Cafeteria tray 1 — no change, still ~265 kcal');
      expect(outcomeBody(AppLocalizationsZh(), out),
          '剩菜扣除已更新：Cafeteria tray 1 —— 没有变化，仍约 265 千卡');
    });

    test('is as it was once the photo was not leftovers after all', () async {
      final out = await pipeline.process(IntakePhoto(
          Uint8List.fromList([7]), 'w1', 'IMG_7.jpg',
          capturedAt: _lateToday(), deliberate: true));
      expect(out.kind, PhotoOutcomeKind.leftoverApplied);
      expect(
          revertedLeftover(dao.byId(1).analysis,
              applied: out.analysis!, before: out.previousAnalysis!),
          quarter);
    });
  });

  test('an out-of-range index falls through to a normal meal', () async {
    dao.put(_meal(1, '01:34 PM', 965));
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _dualReply(index: 7),
        isFood: true,
        wall: Duration.zero);
    final out = await pipeline.process(photo());
    expect(out.kind, PhotoOutcomeKind.saved);
    expect(dao.meals, hasLength(2));
    expect(dao.meals.last.analysis['total_calories'], 520);
  });

  test('an overflowing index (1e999 reads as Infinity) falls through to a '
      'normal meal, not a failed photo', () async {
    // r3parse-3: autoLeftoverIndex threw on Infinity.toInt(), and the
    // photo failed with raw English exception text.
    dao.put(_meal(1, '01:34 PM', 965));
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _dualReply(index: double.infinity),
        isFood: true,
        wall: Duration.zero);
    final out = await pipeline.process(photo());
    expect(out.kind, PhotoOutcomeKind.saved, reason: out.message);
    expect(dao.meals, hasLength(2));
    expect(dao.meals.first.analysis['total_calories'], 965,
        reason: 'the original is untouched');
    expect(dao.meals.last.analysis['total_calories'], 520);
    expect(dao.ledger['leftover-hash-1'], IngestionStatus.saved);
  });

  // A direct provider's reply is decoded on the phone, where a literal
  // 1e999 reads as Infinity. The gate threw on it: the photo failed with
  // 'Photo intake failed: Unsupported operation: …' and the reply's own
  // meal was never logged.
  test('an index no number can be falls through to a normal meal', () async {
    dao.put(_meal(1, '01:34 PM', 965));
    analyzer.nextPhotoOutcome = photoOutcomeFromReply(
        '{"is_food": true, "leftover_of": 1e999, "confidence": 0.9, '
        '"leftover_fraction": 0.4, "meal_description": "Fried rice", '
        '"total_calories": 520, "food_items": [{"name": "Fried rice '
        '(~300 g)", "estimated_calories": 520}]}',
        Stopwatch());
    expect(analyzer.nextPhotoOutcome.analysis!['leftover_of'],
        double.infinity);
    final out = await pipeline.process(photo());
    expect(out.kind, PhotoOutcomeKind.saved);
    expect(dao.meals, hasLength(2));
    expect(dao.meals.first.analysis['total_calories'], 965,
        reason: 'the original is untouched');
    expect(dao.meals.last.analysis['meal_description'], 'Fried rice');
    expect(out.message, 'Meal logged: Fried rice — ~520 kcal');
    expect(dao.ledger['leftover-hash-1'], IngestionStatus.saved);
  });

  test('an empty day sends no candidates and a leftover_of reply cannot '
      'match anything', () async {
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
    final out = await pipeline.process(photo());
    expect(analyzer.lastRecentMeals, isEmpty);
    // Nothing to deduct from and no meal of its own: kept as failed, not
    // stored as a nameless "~? kcal" meal (B4, run 7).
    expect(out.kind, PhotoOutcomeKind.failed);
    expect(out.errorKind, AnalysisErrorKind.leftoverUnsure);
    expect(dao.meals, isEmpty);
    expect(dao.ledger['leftover-hash-1'], IngestionStatus.failed);
  });

  test('only the LAST five meals ride along, newest last', () async {
    for (var i = 1; i <= 7; i++) {
      dao.put(_meal(i, '0$i:00 AM', 400));
    }
    analyzer.nextPhotoOutcome =
        const AnalysisOutcome(analysis: {'is_food': false}, wall: Duration.zero);
    await pipeline.process(photo());
    expect(analyzer.lastRecentMeals, hasLength(5));
    expect(analyzer.lastRecentMeals!.last['meal_description'],
        'Cafeteria tray 7');
    expect(analyzer.lastRecentMeals!.first['meal_description'],
        'Cafeteria tray 3');
  });

  // h1212 r2leftovers-3: a meal already cut once rode along with its EATEN
  // numbers (rice 300 inside 'Lunch (~700 kcal)'), and the reply's
  // fractions, judged against those, were applied to the original plate
  // (rice 600): eating half of what was left changed nothing, and the same
  // remains photographed again cut the meal once more.
  group('a meal already cut once', () {
    Map<String, dynamic> lunch() => {
          'is_food': true,
          'meal_description': 'Lunch',
          'total_calories': 1000,
          'total_protein_g': 50,
          'total_carbs_g': 100,
          'total_fat_g': 40,
          'food_items': [
            {'name': 'Fried rice (~300 g)', 'estimated_calories': 600},
            {'name': 'Chicken wings (~150 g)', 'estimated_calories': 400},
          ],
        };

    /// Half the rice left, the wings eaten: 700 kcal.
    setUp(() {
      final cut = applyLeftover(
              lunch(),
              {
                'leftover_fraction': 0.3,
                'items': [
                  {'name': 'Fried rice (~300 g)', 'left_fraction': 0.5},
                  {'name': 'Chicken wings (~150 g)', 'left_fraction': 0.0},
                ],
              },
              leftoverPhotoMd5: 'leftover-0',
              appliedAtIso: '2026-12-12T13:00:00')!
          .adjusted;
      expect(cut['total_calories'], 700);
      dao.put(Meal(
          id: 1,
          date: isoDate(DateTime.now()),
          time: '12:30 PM',
          timestamp: '${isoDate(DateTime.now())}T12:30:00',
          source: 'app_watch',
          imageHash: 'orig-1',
          corrected: true,
          analysis: cut));
    });

    /// A reply judged against the numbers the model was told: [riceLeft]
    /// kcal of rice on the plate, no wings.
    AnalysisOutcome judged(Map<String, dynamic> told, num riceLeft) {
      final rice = (told['food_items'] as List).first as Map;
      return AnalysisOutcome(analysis: {
        'is_food': true,
        'leftover_of': 0,
        'confidence': 0.9,
        'leftover_fraction': riceLeft / (told['total_calories'] as num),
        'items': [
          {
            'name': rice['name'],
            'left_fraction': riceLeft / (rice['estimated_calories'] as num),
          },
          {'name': 'Chicken wings (~150 g)', 'left_fraction': 0.0},
        ],
      }, isFood: true, wall: Duration.zero);
    }

    test('rides along by the numbers its fractions are applied to',
        () async {
      analyzer.nextPhotoOutcome = const AnalysisOutcome(
          analysis: {'is_food': false}, wall: Duration.zero);
      await pipeline.process(photo());
      final told = analyzer.lastRecentMeals!.single;
      expect(told['total_calories'], 1000);
      expect((told['food_items'] as List).map((i) => i['estimated_calories']),
          [600, 400]);
      expect(
          formatRecentMealsBlock([told]),
          '\nRECENT MEALS (today, for the leftover check):\n'
          '[0] 12:30 PM — Lunch (~1000 kcal): Fried rice (~300 g) '
          '(~600 kcal), Chicken wings (~150 g) (~400 kcal)');
    });

    for (final (what, riceLeft, after) in const [
      ('half of what was left eaten since', 150, 850),
      ('the same remains photographed again', 300, 700),
    ]) {
      test('$what: the meal stands at $after', () async {
        final told = recentMealCompact(
            time: '12:30 PM', analysis: dao.byId(1).analysis);
        analyzer.nextPhotoOutcome = judged(told, riceLeft);
        final out = await pipeline.process(photo());
        expect(out.kind, PhotoOutcomeKind.leftoverApplied);
        expect(analyzer.lastRecentMeals!.single, told);
        expect(dao.byId(1).analysis['total_calories'], after);
      });
    }

    test('a meal-level fraction alone is judged against the same total',
        () async {
      final told =
          recentMealCompact(time: '12:30 PM', analysis: dao.byId(1).analysis);
      analyzer.nextPhotoOutcome = AnalysisOutcome(analysis: {
        'is_food': true,
        'leftover_of': 0,
        'confidence': 0.9,
        // The same 300 kcal of rice still on the plate, of the total told.
        'leftover_fraction': 300 / (told['total_calories'] as num),
      }, isFood: true, wall: Duration.zero);
      await pipeline.process(photo());
      expect(dao.byId(1).analysis['total_calories'], 700,
          reason: 'unchanged remains leave the meal as it was');
    });

    // h1212 r2leftovers-5: a rename in Edit meal kept the total, so the
    // next photo re-based on the snapshot from before it: the model was
    // told "Chicken wings", its fraction for the user's "Fried tofu"
    // matched no row (840, not 880) and the rename was gone.
    test('a row renamed in Edit meal since: told, cut and kept by the '
        "user's name", () async {
      final draft = MealDraft.fromMeal(dao.byId(1))
        ..items[1].name = 'Fried tofu (~150 g)';
      final i = dao.meals.indexWhere((m) => m.id == 1);
      final m = dao.meals[i];
      dao.meals[i] = Meal(
          id: m.id,
          date: m.date,
          time: m.time,
          timestamp: m.timestamp,
          source: m.source,
          imageHash: m.imageHash,
          corrected: true,
          analysis: draft.toAnalysis());
      analyzer.nextPhotoOutcome = AnalysisOutcome(analysis: {
        'is_food': true,
        'leftover_of': 0,
        'confidence': 0.9,
        'leftover_fraction': 0.1,
        'items': [
          {'name': 'Fried rice (~300 g)', 'left_fraction': 0.2},
          {'name': 'Fried tofu (~150 g)', 'left_fraction': 0.0},
        ],
      }, isFood: true, wall: Duration.zero);
      final out = await pipeline.process(photo());
      expect(out.kind, PhotoOutcomeKind.leftoverApplied);
      final told = analyzer.lastRecentMeals!.single;
      expect(told['total_calories'], 1000);
      expect((told['food_items'] as List).map((r) => r['name']),
          ['Fried rice (~300 g)', 'Fried tofu (~150 g)']);
      final after = dao.byId(1).analysis;
      expect(after['total_calories'], 880);
      final rows = after['food_items'] as List;
      expect(rows.map((r) => r['name']),
          ['Fried rice (~300 g)', 'Fried tofu (~150 g)']);
      expect(rows[1]['user'], containsPair('ai_name', 'Chicken wings (~150 g)'));
    });
  });

  test('the Dart block format matches the server byte-for-byte', () {
    final block = formatRecentMealsBlock([
      recentMealCompact(time: '08:05 AM', analysis: {
        'meal_description': 'Soy milk',
        'total_calories': 110.4,
        'food_items': [
          {'name': 'Soy milk (~250 mL)', 'estimated_calories': 110},
        ],
      }),
    ]);
    expect(
        block,
        '\nRECENT MEALS (today, for the leftover check):\n'
        '[0] 08:05 AM — Soy milk (~110 kcal): '
        'Soy milk (~250 mL) (~110 kcal)');
  });

  test("candidates come from the PHOTO's day, never from today (loop find "
      '2026-10-07)', () async {
    // A backfilled / re-scanned photo from yesterday used to be offered
    // TODAY's meals as leftover candidates and could deduct from the wrong
    // one. The HEIC repair re-offered ~70 old photos exactly this way.
    // Yesterday as a CALENDAR day (the constructor): 24 elapsed hours back
    // is still today at 23:xx on the 25-hour day DST ends, and then both
    // meals sit on one day and both ride along.
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final today = _meal(1, '01:34 PM', 965);
    final old = Meal(
      id: 2,
      date: isoDate(yesterday),
      time: '12:10 PM',
      timestamp: '${isoDate(yesterday)}T12:10:00',
      source: 'app_watch',
      imageHash: 'orig-2',
      analysis: {
        ...today.analysis,
        'meal_description': 'Yesterday tray',
      },
    );
    dao.put(today);
    dao.put(old);
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _dualReply(confidence: 0.4), // falls through to save
        isFood: true,
        wall: Duration.zero);
    final shotYesterday = IntakePhoto(Uint8List.fromList([7]), 'w2', 'y.jpg',
        capturedAt: DateTime(
            yesterday.year, yesterday.month, yesterday.day, 13, 0));
    final out = await pipeline.process(shotYesterday);
    expect(out.kind, PhotoOutcomeKind.saved);
    expect(analyzer.lastRecentMeals!.map((m) => m['meal_description']),
        ['Yesterday tray'],
        reason: "only the photo's own day rides along");
    // And the saved meal lands on that day too.
    expect(dao.meals.last.date, isoDate(yesterday));
  });
  // UNDO (2026-10-09): a wrong automatic verdict used to be permanent —
  // the earlier meal stayed cut until its numbers were retyped, and
  // re-picking the photo repeated the verdict.
  test('the leftoverApplied outcome names the meal and its analysis as '
      'it stood BEFORE the deduction', () async {
    dao.put(_meal(1, '01:34 PM', 965));
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
    final out = await pipeline.process(photo());
    expect(out.kind, PhotoOutcomeKind.leftoverApplied);
    expect(out.mealId, 1);
    expect(out.mealDate, isoDate(DateTime.now()));
    expect(out.previousAnalysis!['total_calories'], 965);
    expect(out.previousAnalysis!.containsKey('leftover'), isFalse);
    expect(out.analysis!['leftover']['leftover_photo_md5'],
        'leftover-hash-1');
  });

  test('undo restores the meal, keeps corrected=1, and keeps an EARLIER '
      'correct deduction', () async {
    dao.put(_meal(1, '01:34 PM', 965));
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
    final first = await pipeline.process(photo());
    expect(dao.byId(1).analysis['total_calories'], 665);

    // A SECOND photo the model wrongly calls leftovers of the same meal.
    final second = PhotoPipeline(
        dao: dao, analyzer: analyzer, hasher: (_) async => 'leftover-hash-2');
    analyzer.nextPhotoOutcome = AnalysisOutcome(analysis: {
      ..._leftoverReply(),
      'items': [
        {'name': 'Rice (~200 g)', 'left_fraction': 0.0},
        {'name': 'Pork (~150 g)', 'left_fraction': 0.5},
      ],
    }, isFood: true, wall: Duration.zero);
    final wrong = await second.process(
        IntakePhoto(Uint8List.fromList([8]), 'w2', 'IMG_8.jpg',
            capturedAt: _lateToday()));
    expect(wrong.kind, PhotoOutcomeKind.leftoverApplied);
    expect(dao.byId(1).analysis['total_calories'], isNot(665));

    final restored = revertedLeftover(dao.byId(1).analysis,
        applied: wrong.analysis!, before: wrong.previousAnalysis!);
    expect(restored, isNotNull);
    await dao.updateMealAnalysis(1, restored!);
    final meal = dao.byId(1);
    expect(meal.analysis['total_calories'], 665,
        reason: 'only the wrong deduction is undone');
    expect(meal.analysis['leftover']['leftover_photo_md5'], 'leftover-hash-1');
    expect(meal.analysis['leftover']['applied_at'],
        first.analysis!['leftover']['applied_at']);
    expect(meal.corrected, isTrue,
        reason: 'spec §2.4: every analysis rewrite sets corrected=1');
  });

  test('undo is refused once the meal was fixed after the deduction, or '
      'for a different deduction', () async {
    dao.put(_meal(1, '01:34 PM', 965));
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
    final out = await pipeline.process(photo());
    final deducted = dao.byId(1).analysis;

    // A chat or editor fix after the deduction is the user's newer truth.
    final fixed = {...deducted, 'total_calories': 700};
    expect(
        revertedLeftover(fixed,
            applied: out.analysis!, before: out.previousAnalysis!),
        isNull);

    // Another photo's deduction (or a re-application) is not this one.
    final other = {
      ...out.analysis!,
      'leftover': {
        ...(out.analysis!['leftover'] as Map),
        'leftover_photo_md5': 'someone-else',
      },
    };
    expect(
        revertedLeftover(deducted,
            applied: other, before: out.previousAnalysis!),
        isNull);
    final reapplied = {
      ...deducted,
      'leftover': {
        ...(deducted['leftover'] as Map),
        'applied_at': '2099-01-01T00:00:00',
      },
    };
    expect(
        revertedLeftover(reapplied,
            applied: out.analysis!, before: out.previousAnalysis!),
        isNull);
    // A meal with no deduction at all.
    expect(
        revertedLeftover(out.previousAnalysis!,
            applied: out.analysis!, before: out.previousAnalysis!),
        isNull);

    // Untouched since: allowed.
    expect(
        revertedLeftover(deducted,
            applied: out.analysis!,
            before: out.previousAnalysis!)!['total_calories'],
        965);
  });

  // h1212 r2leftovers-1: the photo the undo is for had cut the meal once
  // already (the scan, then a pick; or a pick closed with OK, then picked
  // again). The row as the repeat found it is that same photo's own cut,
  // and writing it back left the meal cut by the photo the user had just
  // called not leftovers, under "the earlier meal is back as it was".
  group('undo of a photo that had already cut the meal', () {
    IntakePhoto picked() => IntakePhoto(
        Uint8List.fromList([7]), 'w1', 'IMG_7.jpg',
        capturedAt: _lateToday(), deliberate: true);

    /// add_flow.dart _undoLeftover: the row re-read, written back
    /// compare-and-set.
    Future<bool> undo(PhotoOutcome out) async {
      final snap = (await dao.mealSnapshot(out.mealId!))!;
      final restored = revertedLeftover(snap.meal.analysis,
          applied: out.analysis!, before: out.previousAnalysis!);
      if (restored == null) return false;
      return dao.updateMealAnalysisIfUnchanged(out.mealId!,
          expectedRaw: snap.rawAnalysis, analysis: restored);
    }

    void expectWhole(Meal meal) {
      expect(meal.analysis['total_calories'], 965);
      expect(meal.analysis.containsKey('leftover'), isFalse);
      expect(
          (meal.analysis['food_items'] as List)
              .map((i) => i['estimated_calories']),
          [300, 665]);
      expect(meal.analysis['total_protein_g'], 40);
      expect(meal.analysis['total_carbs_g'], 90);
      expect(meal.analysis['total_fat_g'], 40);
      expect(meal.corrected, isTrue,
          reason: 'spec §2.4: every analysis rewrite sets corrected=1');
    }

    setUp(() {
      dao.put(_meal(1, '01:34 PM', 965));
      analyzer.nextPhotoOutcome = AnalysisOutcome(
          analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
    });

    test('the scan cut it, the user picks it: the meal before the photo '
        'comes back', () async {
      final auto = await pipeline.process(photo());
      expect(auto.kind, PhotoOutcomeKind.leftoverApplied);
      expect(dao.byId(1).analysis['total_calories'], 665);

      final out = await pipeline.process(picked());
      expect(out.kind, PhotoOutcomeKind.leftoverApplied,
          reason: 'the dialog offers "Not leftovers, log as a new meal"');
      expect(await undo(out), isTrue);
      expectWhole(dao.byId(1));
      expect(dao.ledger['leftover-hash-1'], IngestionStatus.skipped,
          reason: "the editor's photo save turns it into 'saved'");
    });

    test('picked, closed with OK, picked again: the same', () async {
      final first = await pipeline.process(picked());
      expect(first.kind, PhotoOutcomeKind.leftoverApplied);
      final again = await pipeline.process(picked());
      expect(again.kind, PhotoOutcomeKind.leftoverApplied);
      expect(await undo(again), isTrue);
      expectWhole(dao.byId(1));
    });

    test("a cut the user edited since is theirs: their numbers come back",
        () async {
      await pipeline.process(photo());
      final cut = dao.byId(1).analysis;
      await dao.updateMealAnalysis(1, {...cut, 'total_calories': 700});

      final out = await pipeline.process(picked());
      expect(out.kind, PhotoOutcomeKind.leftoverApplied);
      expect(await undo(out), isTrue);
      final meal = dao.byId(1);
      expect(meal.analysis['total_calories'], 700,
          reason: 'the edit no longer matches that cut: it is newer truth');
      expect(meal.analysis['leftover']['applied_total'], 665,
          reason: 'restored as the user left it');
    });

    test('a note added after the deduction stays, and one the user removed '
        'stays removed', () async {
      final i = dao.meals.indexWhere((m) => m.id == 1);
      final m = dao.meals[i];
      dao.meals[i] = Meal(
          id: m.id,
          date: m.date,
          time: m.time,
          timestamp: m.timestamp,
          source: m.source,
          imageHash: m.imageHash,
          analysis: {
            ...m.analysis,
            'user_notes': ['old note'],
          });
      await pipeline.process(photo());
      final out = await pipeline.process(picked());
      final snap = (await dao.mealSnapshot(1))!;
      expect(
          await dao.updateMealAnalysisIfUnchanged(1,
              expectedRaw: snap.rawAnalysis,
              analysis: {...snap.meal.analysis, 'user_notes': ['no sauce']}),
          isTrue);
      expect(await undo(out), isTrue);
      final meal = dao.byId(1);
      expect(meal.analysis['total_calories'], 965);
      expect(meal.analysis['user_notes'], ['no sauce']);
    });

    // The known limit: a second photo's cut REPLACES the first one's block
    // (both are re-based on the same original), so once the second photo
    // is repeated and undone, the first photo's cut is no longer in the
    // row to come back to. Before, the second photo's wrong cut stayed.
    test('a second photo that replaced the first one\'s cut, then repeated: '
        'the meal before any leftovers comes back', () async {
      await pipeline.process(photo());
      final second = PhotoPipeline(
          dao: dao,
          analyzer: analyzer,
          hasher: (_) async => 'leftover-hash-2');
      analyzer.nextPhotoOutcome = AnalysisOutcome(analysis: {
        ..._leftoverReply(),
        'items': [
          {'name': 'Rice (~200 g)', 'left_fraction': 0.0},
          {'name': 'Pork (~150 g)', 'left_fraction': 0.5},
        ],
      }, isFood: true, wall: Duration.zero);
      final secondPhoto = IntakePhoto(Uint8List.fromList([8]), 'w2',
          'IMG_8.jpg',
          capturedAt: _lateToday(), deliberate: true);
      await second.process(secondPhoto);
      expect(dao.byId(1).analysis['total_calories'], 633);
      final out = await second.process(secondPhoto);
      expect(out.kind, PhotoOutcomeKind.leftoverApplied);
      expect(await undo(out), isTrue);
      expectWhole(dao.byId(1));
    });
  });

  // B14 (run 7): remains shot just after midnight were only ever compared
  // with the NEW day's meals, so the late dinner they came from was never
  // offered and the remains were logged as a meal of their own.
  Meal lateDinner() => const Meal(
        id: 21,
        date: '2026-10-29',
        time: '11:20 PM',
        timestamp: '2026-10-29T23:21:00',
        source: 'app_watch',
        imageHash: 'orig-21',
        analysis: {
          'is_food': true,
          'meal_description': 'Hotpot',
          'total_calories': 1200,
          'food_items': [
            {'name': 'Rice (~200 g)', 'estimated_calories': 300},
            {'name': 'Pork (~150 g)', 'estimated_calories': 900},
          ],
        },
      );

  test('remains shot at 00:10 are checked against the 23:20 dinner the '
      'night before', () async {
    dao.put(lateDinner());
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
    // Allowed under the consent text that says so (aiConsentPreviousDayVersion).
    final out = await PhotoPipeline(
            dao: dao,
            analyzer: analyzer,
            hasher: (_) async => 'leftover-hash-1',
            previousDayContext: () => true)
        .process(IntakePhoto(
        Uint8List.fromList([7]), 'w3', 'IMG_9.jpg',
        capturedAt: DateTime(2026, 10, 30, 0, 10)));
    expect(analyzer.lastRecentMeals!.map((m) => m['meal_description']),
        ['Hotpot']);
    expect(out.kind, PhotoOutcomeKind.leftoverApplied);
    expect(out.mealId, 21);
    expect(out.mealDate, '2026-10-29');
    expect(dao.meals, hasLength(1), reason: 'no meal of their own');
    // The rice was left: 1200 − 300.
    expect(dao.byId(21).analysis['total_calories'], 900);
  });

  test("a daytime photo still sees only its own day's meals", () async {
    dao.put(lateDinner());
    analyzer.nextPhotoOutcome =
        const AnalysisOutcome(analysis: {'is_food': false}, wall: Duration.zero);
    // Even under the updated consent.
    await PhotoPipeline(
            dao: dao,
            analyzer: analyzer,
            hasher: (_) async => 'leftover-hash-1',
            previousDayContext: () => true)
        .process(IntakePhoto(
        Uint8List.fromList([7]), 'w3', 'IMG_9.jpg',
        capturedAt: DateTime(2026, 10, 30, 13, 0)));
    expect(analyzer.lastRecentMeals, isEmpty,
        reason: "yesterday's dinner is not offered at 1 PM");
    // 04:00 is already morning: the previous night is not offered either.
    await PhotoPipeline(
            dao: dao,
            analyzer: analyzer,
            hasher: (_) async => 'other-hash',
            previousDayContext: () => true)
        .process(IntakePhoto(Uint8List.fromList([8]), 'w4', 'IMG_10.jpg',
            capturedAt: DateTime(2026, 10, 30, 4, 0)));
    expect(analyzer.lastRecentMeals, isEmpty);
  });

  // B14 reached late (review r171): a photo is not always analysed when it
  // is taken — the launch catch-up in the evening, a glasses import hours
  // later, a pick from the grid. Every food meal of its day rode along,
  // the ones eaten AFTER it included, and the cap of five then dropped the
  // dinner the night before: the remains were logged as a meal of their
  // own, or cut from a later meal that merely looked alike.
  Meal onThe30th(int id, String time, String name) => Meal(
        id: id,
        date: '2026-10-30',
        time: time,
        timestamp: '2026-10-30T20:00:0$id',
        source: 'app_watch',
        imageHash: 'orig-$id',
        analysis: {
          'is_food': true,
          'meal_description': name,
          'total_calories': 300,
        },
      );

  test('a 00:10 photo analysed that evening is offered the dinner the night '
      'before, not the meals eaten after it', () async {
    dao.put(lateDinner());
    for (final m in [
      onThe30th(31, '08:00 AM', 'Breakfast'),
      onThe30th(32, '10:30 AM', 'Coffee'),
      onThe30th(33, '12:30 PM', 'Lunch'),
      onThe30th(34, '04:00 PM', 'Snack'),
      onThe30th(35, '07:00 PM', 'Dinner'),
    ]) {
      dao.put(m);
    }
    analyzer.nextPhotoOutcome = AnalysisOutcome(
        analysis: _leftoverReply(), isFood: true, wall: Duration.zero);
    final out = await PhotoPipeline(
            dao: dao,
            analyzer: analyzer,
            hasher: (_) async => 'leftover-hash-1',
            previousDayContext: () => true)
        .process(IntakePhoto(Uint8List.fromList([7]), 'w3', 'IMG_9.jpg',
            capturedAt: DateTime(2026, 10, 30, 0, 10)));
    expect(analyzer.lastRecentMeals!.map((m) => m['meal_description']),
        ['Hotpot']);
    expect(out.kind, PhotoOutcomeKind.leftoverApplied);
    expect(out.mealId, 21);
    expect(dao.byId(35).analysis['total_calories'], 300,
        reason: 'the evening dinner is not what the 00:10 photo shows');
  });

  test('a daytime photo analysed later is offered the meals before it, with '
      'a few minutes for a clock that runs fast', () async {
    for (final m in [
      onThe30th(41, '12:00 PM', 'Lunch'),
      onThe30th(42, '01:04 PM', 'Coffee'), // the meal's clock 4 min ahead
      onThe30th(43, '01:30 PM', 'Cake'),
      onThe30th(44, '07:00 PM', 'Dinner'),
    ]) {
      dao.put(m);
    }
    analyzer.nextPhotoOutcome =
        const AnalysisOutcome(analysis: {'is_food': false}, wall: Duration.zero);
    await pipeline.process(IntakePhoto(
        Uint8List.fromList([7]), 'w6', 'IMG_12.jpg',
        capturedAt: DateTime(2026, 10, 30, 13, 0)));
    expect(analyzer.lastRecentMeals!.map((m) => m['meal_description']),
        ['Lunch', 'Coffee']);
  });

  // Review r171: a meal whose clock cannot be read (no time, a 24-hour
  // clock the stored 12-hour format never has) cannot be placed before or
  // after the photo. It keeps riding along, as before B14: dropped, a
  // photo of its remains would be logged as a meal of its own.
  test('a meal of the day whose clock cannot be read still rides along',
      () async {
    for (final m in [
      onThe30th(51, '12:00 PM', 'Lunch'),
      onThe30th(52, '', 'Tray with no time'),
      onThe30th(53, '19:30', 'Bento on a 24-hour clock'),
      onThe30th(54, '01:30 PM', 'Cake'),
    ]) {
      dao.put(m);
    }
    analyzer.nextPhotoOutcome =
        const AnalysisOutcome(analysis: {'is_food': false}, wall: Duration.zero);
    await pipeline.process(IntakePhoto(
        Uint8List.fromList([7]), 'w7', 'IMG_13.jpg',
        capturedAt: DateTime(2026, 10, 30, 13, 0)));
    expect(analyzer.lastRecentMeals!.map((m) => m['meal_description']),
        ['Lunch', 'Tray with no time', 'Bento on a 24-hour clock']);
  });

  // Re-consent (run 7): a grant from before the consent text mentioned the
  // previous night keeps sending exactly what it agreed to.
  test('without the updated consent the 00:10 photo sees only its own day',
      () async {
    dao.put(lateDinner());
    for (final pre in <bool Function()?>[null, () => false]) {
      analyzer.nextPhotoOutcome = const AnalysisOutcome(
          analysis: {'is_food': false}, wall: Duration.zero);
      await PhotoPipeline(
              dao: dao,
              analyzer: analyzer,
              hasher: (_) async => 'v1-${pre == null}',
              previousDayContext: pre)
          .process(IntakePhoto(Uint8List.fromList([9]), 'w5', 'IMG_11.jpg',
              capturedAt: DateTime(2026, 10, 30, 0, 10)));
      expect(analyzer.lastRecentMeals, isEmpty,
          reason: "the day before's dinner is not sent under a v1 grant");
    }
    expect(dao.byId(21).analysis['total_calories'], 1200);
  });

  // B4 (run 7): a leftover-shaped reply the gate turned down (or that
  // applyLeftover could not use) was stored AS a meal — no description, no
  // total, no items: "Meal logged: Meal — ~? kcal", ledgered as done.
  group('a leftover reply nothing could be applied from', () {
    final refused = <String, Map<String, dynamic>>{
      'low confidence': _leftoverReply(confidence: 0.4),
      'confidence just under the line': _leftoverReply(confidence: 0.74),
      'an index outside the list': _leftoverReply(index: 7),
      'a 1-based index for the only meal': _leftoverReply(index: 1),
      // A direct provider's literal 1e999 decodes to Infinity.
      'an index no number can be': _leftoverReply(index: double.infinity),
      'a confidence given as text': {..._leftoverReply(), 'confidence': '0.9'},
      'fractions applyLeftover cannot use': {
        ..._leftoverReply(),
        'leftover_fraction': null,
        'items': [
          {'name': 'Rice (~200 g)', 'left_fraction': 'most'},
        ],
      },
    };
    for (final MapEntry(key: why, value: reply) in refused.entries) {
      test('$why: kept as failed, nothing stored, nothing cut', () async {
        dao.put(_meal(1, '01:34 PM', 965));
        analyzer.nextPhotoOutcome =
            AnalysisOutcome(analysis: reply, isFood: true, wall: Duration.zero);
        final out = await pipeline.process(photo());
        expect(out.kind, PhotoOutcomeKind.failed);
        expect(out.errorKind, AnalysisErrorKind.leftoverUnsure);
        expect(out.retryable, isFalse,
            reason: 'the model answered; asking again unattended would '
                'upload the photo on every scan');
        expect(dao.meals, hasLength(1), reason: 'no contentless meal row');
        expect(dao.meals.single.analysis['total_calories'], 965,
            reason: 'the original is untouched');
        expect(dao.ledger['leftover-hash-1'], IngestionStatus.failed,
            reason: 'kept for a deliberate retry, not marked done');
        expect(notifications.single.kind, PhotoOutcomeKind.failed);
      });
    }

    test('says why in both languages, English word for word', () async {
      dao.put(_meal(1, '01:34 PM', 965));
      analyzer.nextPhotoOutcome = AnalysisOutcome(
          analysis: _leftoverReply(confidence: 0.4),
          isFood: true,
          wall: Duration.zero);
      final out = await pipeline.process(photo());
      final en = AppLocalizationsEn(), zh = AppLocalizationsZh();
      expect(outcomeBody(en, out), out.message);
      expect(out.message, en.errLeftoverUnsure);
      // Alone: it says that nothing was logged, and what to do.
      expect(outcomeSnackbar(zh, out), zh.errLeftoverUnsure);
      expect(outcomeSnackbar(zh, out), contains('「扣除剩菜」'));
      expect(RegExp(r'[a-z]{4,}').hasMatch(outcomeSnackbar(zh, out)), isFalse,
          reason: 'no English leaking into the Chinese UI');
    });

    test('a deliberate add of such a photo is refused the same way',
        () async {
      dao.put(_meal(1, '01:34 PM', 965));
      analyzer.nextPhotoOutcome = AnalysisOutcome(
          analysis: _leftoverReply(confidence: 0.4),
          isFood: true,
          wall: Duration.zero);
      final out = await pipeline.process(IntakePhoto(
          Uint8List.fromList([7]), '', 'picked.jpg',
          deliberate: true));
      expect(out.kind, PhotoOutcomeKind.failed);
      expect(out.errorKind, AnalysisErrorKind.leftoverUnsure);
      expect(dao.meals, hasLength(1));
    });
  });
}

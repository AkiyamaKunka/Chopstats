// h1212 r2leftovers-4 (the delete half), on the real stack: the real
// SQLite DAO, the real PhotoPipeline making the deduction (applyLeftover
// Verdict: the deduction and the remains photo's 'skipped' row in one
// transaction) and the real CoverageAuditor. Only the model and the photo
// library are fakes.
//
// Deleting a meal that leftovers were deducted from took the record of
// its remains photo with it (the meal's leftover block): Photo Coverage
// then listed that photo as "not food", and its bulk Analyze again logged
// the uneaten remains as a meal of their own.
import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary, bytesOf;
import '../ui/fakes.dart' show FakeAnalyzer;

Future<String> _hash(List<int> bytes) async => 'h${bytes.first}';

const _lunch = {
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

/// The model's answer for the remains photo while lunch is a candidate.
const _leftoverVerdict = {
  'is_food': true,
  'leftover_of': 0,
  'confidence': 0.9,
  'leftover_fraction': 0.3,
  'items': [
    {'name': 'Fried rice (~300 g)', 'left_fraction': 0.5},
    {'name': 'Chicken wings (~150 g)', 'left_fraction': 0.0},
  ],
};

/// The model's answer for the remains photo with no lunch to match.
const _remainsAsMeal = {
  'is_food': true,
  'meal_description': 'Fried rice (leftover)',
  'total_calories': 300,
  'food_items': [
    {'name': 'Fried rice (~150 g)', 'estimated_calories': 300},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  // The pipeline dates photos by DateTime.now(): lunch 30 min ago, the
  // remains 10 min ago, a second shot of them (h3) 9 min ago.
  final now = DateTime.now();
  final lunchAt = now.subtract(const Duration(minutes: 30));
  final remainsAt = now.subtract(const Duration(minutes: 10));

  late Database db;
  late SqfliteMealsDao dao;
  late FakeAnalyzer model;
  late PhotoPipeline pipeline;
  late CoverageAuditor auditor;
  late int lunchId;

  setUp(() async {
    db = await openAppDatabase(path: inMemoryDatabasePath);
    dao = SqfliteMealsDao(db);
    final library = FakePhotoLibrary()
      ..assets = [
        FakeAsset('lunch', 'IMG_lunch.jpg', lunchAt, bytesOf(1)),
        FakeAsset('remains', 'IMG_remains.jpg', remainsAt, bytesOf(2)),
        FakeAsset('remains2', 'IMG_remains2.jpg',
            remainsAt.add(const Duration(minutes: 1)), bytesOf(3)),
      ];
    model = FakeAnalyzer();
    pipeline = PhotoPipeline(
      dao: dao,
      analyzer: model,
      hasher: _hash,
      thumbnailer: (_) async => null,
      previousDayContext: () => true,
    );
    auditor = CoverageAuditor(
        library: library,
        dao: dao,
        hasher: _hash,
        clock: () => now,
        // remains2 is a recorded near-copy of the remains photo.
        nearCopyOriginalOf: (h) async => h == 'h3' ? 'h2' : null);

    // The automatic scan: lunch, then the remains as leftovers of lunch,
    // and the near-copy's own row as the near-copy rule leaves it.
    model.nextPhotoOutcome = AnalysisOutcome(
        analysis: Map.of(_lunch), isFood: true, wall: Duration.zero);
    final first = await pipeline.process(IntakePhoto(
        bytesOf(1), 'lunch', 'IMG_lunch.jpg',
        capturedAt: lunchAt, deliberate: false));
    expect(first.kind, PhotoOutcomeKind.saved);
    lunchId = first.mealId!;
    model.nextPhotoOutcome = AnalysisOutcome(
        analysis: Map.of(_leftoverVerdict), isFood: true, wall: Duration.zero);
    final second = await pipeline.process(IntakePhoto(
        bytesOf(2), 'remains', 'IMG_remains.jpg',
        capturedAt: remainsAt, deliberate: false));
    expect(second.kind, PhotoOutcomeKind.leftoverApplied);
    await dao.markPhotoHash('h3', IngestionStatus.skipped);
    final premise = await auditor.audit(lookbackDays: 2);
    expect(premise.leftoverApplied, 2,
        reason: 'the remains and their near-copy, both counted apart');
    expect(premise.skippedNonFood, isEmpty);
  });

  tearDown(() async => db.close());

  test('a deleted meal\'s remains photo is counted as deleted with it, '
      'never as "not food"', () async {
    await dao.deleteMeal(lunchId);
    final r = await auditor.audit(lookbackDays: 2);
    expect(r.skippedNonFood.map((i) => i.assetId), isEmpty,
        reason: 'nothing is offered to Analyze again in bulk');
    expect(r.deleted, 3, reason: 'lunch, the remains and their near-copy');
    expect(r.leftoverApplied, 0);
    expect((await dao.photoStatus('h2'))!.mealId, isNull);
    expect(
        await dao.mealsBetween(
            isoDate(now.subtract(const Duration(days: 1))), isoDate(now)),
        isEmpty);
  });

  test('the scan still refuses the remains, and a deliberate pick still '
      'logs them', () async {
    await dao.deleteMeal(lunchId);
    model.nextPhotoOutcome = AnalysisOutcome(
        analysis: Map.of(_remainsAsMeal), isFood: true, wall: Duration.zero);
    final auto = await pipeline.process(IntakePhoto(
        bytesOf(2), 'remains', 'IMG_remains.jpg',
        capturedAt: remainsAt, deliberate: false));
    expect(auto.kind, isNot(PhotoOutcomeKind.saved));
    final picked = await pipeline.process(IntakePhoto(
        bytesOf(2), 'remains', 'IMG_remains.jpg',
        capturedAt: remainsAt, deliberate: true));
    expect(picked.kind, PhotoOutcomeKind.saved);
  });
}

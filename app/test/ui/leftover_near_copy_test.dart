// The Leftovers flow and the second shot of the leftovers (h1212
// r2leftovers-2). The user photographs what is left twice, seconds apart.
// The camera-roll scan logs shot 1 as a meal of its own (the incident the
// Leftovers flow repairs) and records shot 2 as shot 1's near-copy
// (core/near_copy.dart): 'skipped', with no meal. Edit meal and Photo
// Coverage count shot 2 as shot 1's photo. The flow read only the picked
// photo's own row, so picking shot 2 (the first of the two in the grid,
// newest first) cut the tray and kept the 690 kcal meal the scan logged:
// the day read 1,355 kcal instead of 665.
//
// Everything real except the model and the photo library: the SQLite DAO
// over an in-memory database, the scan's PhotoPipeline with the near-copy
// rule and the real thumbnail comparison over the generated corpus
// (test/support/near_copy_corpus.dart), and the Leftovers screen, all
// over ONE database as di.dart wires them.
import 'dart:convert' show utf8;
import 'dart:typed_data';

import 'package:calorie_tracker/core/coerce.dart' show isoDate, safeNumber;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart' show openAppDatabase;
import 'package:calorie_tracker/data/meals_dao_impl.dart' show SqfliteMealsDao;
import 'package:calorie_tracker/services/photo/near_print.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/leftover_flow.dart';
import 'package:calorie_tracker/ui/services.dart' show UiServices;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show
        Database,
        createDatabaseFactoryFfi,
        databaseFactoryOrNull,
        inMemoryDatabasePath,
        sqfliteFfiInit;

import '../support/near_copy_corpus.dart';
import 'fakes.dart';

/// The library's thumbnails, by asset id.
final Map<String, Uint8List> _thumbs = {};

/// A photo's original bytes: its own key, so each has its own md5.
Uint8List _bytes(String key) => Uint8List.fromList(utf8.encode('photo:$key'));
String _md5(String key) => originalBytesMd5(_bytes(key));

/// The Leftovers estimate: the rice is left, the pork eaten.
const _leftoverReply = {
  'same_meal': true,
  'confidence': 0.9,
  'leftover_fraction': 0.4,
  'items': [
    {'name': 'Rice (~200 g)', 'left_fraction': 1.0},
    {'name': 'Pork (~150 g)', 'left_fraction': 0.0},
  ],
};

/// What the scan's model answered for leftover shot 1: a plain meal, no
/// leftover_of.
const _plainMeal = AnalysisOutcome(
  analysis: {
    'is_food': true,
    'meal_description': 'Chinese cafeteria meal (mostly eaten)',
    'total_calories': 690,
    'total_protein_g': 20,
    'total_carbs_g': 80,
    'total_fat_g': 30,
    'food_items': [
      {'name': 'Rice (~200 g)', 'estimated_calories': 300},
      {'name': 'Pork (~60 g)', 'estimated_calories': 390},
    ],
  },
  isFood: true,
  wall: Duration.zero,
);

void main() {
  setUpAll(() {
    final plate = CorpusScene(3);
    // Two shots of the leftovers from the same spot, seconds apart.
    _thumbs['left1'] = libraryThumb(
        cameraJpeg(plate, firstShot, extra: CorpusExtra.leftovers));
    _thumbs['left2'] = libraryThumb(
        cameraJpeg(plate, duplicateShots[13], extra: CorpusExtra.leftovers));
  });

  late Database db;
  late SqfliteMealsDao dao;
  late int trayId;
  late int scanMealId;
  late DateTime takenAt;

  /// The tray, then the scan over both shots, before Leftovers opens.
  Future<void> scanBothShots(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      sqfliteFfiInit();
      databaseFactoryOrNull = createDatabaseFactoryFfi(noIsolate: true);
      db = await openAppDatabase(path: inMemoryDatabasePath);
      takenAt = DateTime.now().subtract(const Duration(minutes: 5));
      dao = SqfliteMealsDao(db);
      final day = isoDate(takenAt);
      trayId = await dao.saveMeal(
          Meal(
            id: 0,
            date: day,
            time: '00:00',
            timestamp: '${day}T00:00:00',
            source: MealSource.appWatch,
            imageHash: _md5('tray'),
            analysis: const {
              'is_food': true,
              'meal_description': 'Cafeteria tray',
              'total_calories': 965,
              'total_protein_g': 40,
              'total_carbs_g': 90,
              'total_fat_g': 40,
              'food_items': [
                {'name': 'Rice (~200 g)', 'estimated_calories': 300},
                {'name': 'Pork (~150 g)', 'estimated_calories': 665},
              ],
            },
          ),
          markStatus: IngestionStatus.saved);
      // The app's scan pipeline with the near-copy rule on (the default).
      final scan = PhotoPipeline(
        dao: dao,
        analyzer: FakeAnalyzer()..nextPhotoOutcome = _plainMeal,
        hasher: (b) async => originalBytesMd5(b),
        thumbnailer: (_) async => null,
        nearCopies: NearCopyGuard(
            store: dao,
            looks: LibraryNearLooks((id) async => _thumbs[id],
                scorer: (job) async => nearCopyScores(job)),
            enabled: () => true),
      );
      IntakePhoto shot(String key, Duration after) =>
          IntakePhoto(_bytes(key), key, 'IMG_$key.JPG',
              capturedAt: takenAt.add(after));
      final first = await scan.process(shot('left1', Duration.zero));
      final second =
          await scan.process(shot('left2', const Duration(seconds: 6)));
      // The premise: shot 1 a meal of its own, shot 2 its near-copy.
      expect(first.kind, PhotoOutcomeKind.saved);
      scanMealId = first.mealId!;
      expect(second.kind, PhotoOutcomeKind.skipped);
      expect(second.reason, nearCopyReason);
      expect(await dao.nearCopyOriginalOf(_md5('left2')), _md5('left1'));
    });
    addTearDown(() => tester.runAsync(db.close));
  }

  /// Log › Leftovers: the tray, then [asset], to the confirm.
  Future<void> toConfirm(WidgetTester tester, String asset) async {
    final services = UiServices(
      dao: dao,
      analyzer: FakeAnalyzer()..nextLeftover = Map.of(_leftoverReply),
      executor: FakeExecutor(),
      settings: FakeSettings(),
      // Newest first, as the library lists them.
      picker: FakePicker()
        ..photos = [
          IntakePhoto(_bytes('left2'), 'left2', 'IMG_left2.JPG',
              capturedAt: takenAt.add(const Duration(seconds: 6))),
          IntakePhoto(_bytes('left1'), 'left1', 'IMG_left1.JPG',
              capturedAt: takenAt),
        ],
      requestPhotoPermission: () async => true,
      photoIntake: FakeIntake(),
      hashPhoto: hashPhotoHere,
    );
    await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: LeftoverScreen(key: UniqueKey(), services: services)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('leftoverMeal-$trayId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('leftoverPhoto-$asset')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('leftoverConfirm')), findsOneWidget);
  }

  Future<List<Meal>> day() =>
      dao.mealsBetween(isoDate(takenAt), isoDate(takenAt));

  Future<num> dayTotal() async => (await day())
      .fold<num>(0, (s, m) => s + safeNumber(m.analysis['total_calories']));

  Future<IngestionStatus?> ledger(String key) async =>
      (await dao.photoStatus(_md5(key)))?.status;

  const dupLine = 'This photo was also logged as its own 690 kcal meal — '
      'that duplicate will be removed.';

  testWidgets('shot 1, the photo the scan logged: its meal is removed with '
      'the deduction', (tester) async {
    await scanBothShots(tester);
    await toConfirm(tester, 'left1');
    expect(find.text(dupLine), findsOneWidget);
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pumpAndSettle();
    expect(await dayTotal(), 665);
    expect(await ledger('left1'), IngestionStatus.deleted);
  });

  testWidgets('shot 2, its near-copy: the same meal is named and removed',
      (tester) async {
    await scanBothShots(tester);
    await toConfirm(tester, 'left2');
    expect(find.text(dupLine), findsOneWidget);
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pumpAndSettle();
    final meals = await day();
    expect(meals.map((m) => m.id), [trayId],
        reason: 'the meal the scan logged from shot 1 is gone');
    expect(await dayTotal(), 665);
    expect(await ledger('left1'), IngestionStatus.deleted);
    expect(await ledger('left2'), IngestionStatus.skipped,
        reason: "the tray's leftovers photo, which no scan offers again");
    expect(meals.single.analysis['leftover']['leftover_photo_md5'],
        _md5('left2'));
  });

  testWidgets('shot 2, then Cancel: nothing is written', (tester) async {
    await scanBothShots(tester);
    await toConfirm(tester, 'left2');
    expect(find.text(dupLine), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect((await day()).map((m) => m.id), unorderedEquals([trayId, scanMealId]));
    expect(await dayTotal(), 965 + 690);
    expect(await ledger('left1'), IngestionStatus.saved);
    expect(await ledger('left2'), IngestionStatus.skipped);
  });
}

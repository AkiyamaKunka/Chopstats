// The Leftovers flow and the automatic scan on the SAME leftover photo
// (h1212 race-1). The user photographs what is left, opens the app (the
// resume catch-up starts on that photo) and deducts it in Log › Leftovers.
// The flow read the photo's ledger row once, before its confirm dialog,
// and every write after Save went by that read: a meal the scan logged
// from the photo meanwhile stayed counted beside the deduction (the day
// at 965 kcal, not 665), and its 'saved' row was rewritten 'skipped' with
// no meal, so picking the photo again could no longer find it.
//
// Everything real except the model and the photo library: the SQLite DAO
// over an in-memory database, the Leftovers screen, and the photo
// pipeline the app's scan feeds, both over ONE database as di.dart wires
// them.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/coerce.dart' show isoDate, safeNumber;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart' show openAppDatabase;
import 'package:calorie_tracker/data/meals_dao_impl.dart' show SqfliteMealsDao;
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

import 'fakes.dart';

final _leftoverBytes = Uint8List.fromList([7, 7, 7, 7, 7]);
final _leftoverHash = originalBytesMd5(_leftoverBytes);
final _lunchHash = originalBytesMd5(Uint8List.fromList([1, 2, 3]));

const _busyLine =
    'This photo is still being analyzed, so nothing was deducted. Try again '
    'in a moment.';

String _today() => isoDate(DateTime.now());

/// The lunch: 965 kcal, rice 300 + pork 665.
Meal _lunch() => Meal(
      id: 0,
      date: _today(),
      time: '00:00',
      timestamp: '${_today()}T00:00:00',
      source: MealSource.appWatch,
      imageHash: _lunchHash,
      analysis: {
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
    );

/// The Leftovers estimate: the rice is left, the pork eaten.
const _leftoverReply = {
  'same_meal': true,
  'confidence': 0.9,
  'leftover_fraction': 0.4,
  'items': [
    {'name': 'Rice (~200 g)', 'left_fraction': 1.0},
    {'name': 'Pork (~150 g)', 'left_fraction': 0.0},
  ],
  'note': 'rice untouched',
};

/// The scan's model answer for the leftover photo: a plain meal, no
/// leftover_of (the case the Leftovers flow exists to repair).
const _riceMeal = AnalysisOutcome(
  analysis: {
    'is_food': true,
    'meal_description': 'Rice',
    'total_calories': 300,
    'total_protein_g': 5,
    'total_carbs_g': 65,
    'total_fat_g': 1,
    'food_items': [
      {'name': 'Rice (~200 g)', 'estimated_calories': 300},
    ],
  },
  isFood: true,
  wall: Duration.zero,
);

void main() {
  late Database db;
  late SqfliteMealsDao dao;
  late int lunchId;
  late Completer<void> scanModel;
  late PhotoPipeline scan;

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    sqfliteFfiInit();
    databaseFactoryOrNull = createDatabaseFactoryFfi(noIsolate: true);
    db = await openAppDatabase(path: inMemoryDatabasePath);
    addTearDown(db.close);
    dao = SqfliteMealsDao(db);
    lunchId = await dao.saveMeal(_lunch(), markStatus: IngestionStatus.saved);
    scanModel = Completer<void>();
    // The app's scan pipeline (di.dart), over the same database; its model
    // call is held open until [scanModel] completes.
    scan = PhotoPipeline(
        dao: dao,
        analyzer: FakeAnalyzer()
          ..nextPhotoOutcome = _riceMeal
          ..onAnalyze = (() => scanModel.future),
        hasher: (b) async => originalBytesMd5(b),
        thumbnailer: (_) async => null);
  }

  /// The scan takes the leftover photo from the camera roll; the returned
  /// getter reads its verdict once it has one.
  PhotoOutcome? Function() startScan() {
    PhotoOutcome? out;
    scan
        .process(IntakePhoto(_leftoverBytes, 'lp1', 'IMG_L.jpg',
            capturedAt: DateTime.now()))
        .then((o) => out = o);
    return () => out;
  }

  Future<PhotoOutcome> scanVerdict(
      WidgetTester tester, PhotoOutcome? Function() out) async {
    for (var i = 0; i < 100 && out() == null; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(out(), isNotNull, reason: 'the scan run finished');
    return out()!;
  }

  Future<void> pumpLeftovers(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: LeftoverScreen(
            key: UniqueKey(),
            services: UiServices(
              dao: dao,
              analyzer: FakeAnalyzer()..nextLeftover = Map.of(_leftoverReply),
              executor: FakeExecutor(),
              settings: FakeSettings(),
              picker: FakePicker()
                ..photos = [IntakePhoto(_leftoverBytes, 'lp1', 'IMG_L.jpg')],
              requestPhotoPermission: () async => true,
              photoIntake: FakeIntake(),
            ))));
    await tester.pumpAndSettle();
  }

  /// Log › Leftovers: the lunch, then the leftover photo, to the confirm.
  Future<void> pickToConfirm(WidgetTester tester) async {
    await tester.tap(find.byKey(Key('leftoverMeal-$lunchId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('leftoverConfirm')), findsOneWidget);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pumpAndSettle();
  }

  Future<num> dayTotal() async => (await dao.mealsBetween(_today(), _today()))
      .fold<num>(0, (s, m) => s + safeNumber(m.analysis['total_calories']));

  Future<List<Meal>> photoMeals() async => [
        for (final m in await dao.mealsBetween(_today(), _today()))
          if (m.imageHash == _leftoverHash) m,
      ];

  Future<num> lunchKcal() async =>
      (await dao.mealSnapshot(lunchId))!.meal.analysis['total_calories'];

  // The order the flow was built for: the scan logged the photo before the
  // user opened Leftovers, and the confirm removes that meal.
  testWidgets('the scan logged the photo first: the confirm removes its '
      'meal (day = 665)', (tester) async {
    await open(tester);
    scanModel.complete();
    expect((await scanVerdict(tester, startScan())).kind,
        PhotoOutcomeKind.saved);
    await pumpLeftovers(tester);
    await pickToConfirm(tester);
    expect(find.byKey(const Key('leftoverDupLine')), findsOneWidget);
    await save(tester);
    expect(await dayTotal(), 665);
    expect(await photoMeals(), isEmpty);
  });

  // The scan holds the photo, its model call open, when the user saves:
  // the deduction waits. Written then, the scan's answer (a plain meal)
  // was logged beside it.
  testWidgets('the scan is analyzing the photo at Save: nothing is deducted, '
      'the user is told, and Leftovers later removes the scan\'s meal',
      (tester) async {
    await open(tester);
    final out = startScan();
    await tester.pump();
    expect((await dao.photoStatus(_leftoverHash))?.status,
        IngestionStatus.processing,
        reason: 'premise: the scan holds the photo');
    await pumpLeftovers(tester);
    await pickToConfirm(tester);
    expect(find.byKey(const Key('leftoverDupLine')), findsNothing);
    await save(tester);
    expect(find.text(_busyLine), findsOneWidget);
    expect(await lunchKcal(), 965, reason: 'nothing deducted yet');
    expect((await dao.photoStatus(_leftoverHash))?.status,
        IngestionStatus.processing,
        reason: "the scan's reservation is left alone");
    expect(find.byKey(const Key('leftoverPhoto-lp1')), findsOneWidget,
        reason: 'the screen stays for another try');

    scanModel.complete();
    expect((await scanVerdict(tester, out)).kind, PhotoOutcomeKind.saved);
    await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('leftoverDupLine')), findsOneWidget);
    await save(tester);
    expect(await dayTotal(), 665);
    expect(await photoMeals(), isEmpty);
  });

  // The scan's meal lands while the confirm is open, from a photo it held
  // (processing) or had not reached (no row) when the dialog was built:
  // Save asks again, naming the meal that goes, and the day ends at 665
  // with no ledger row orphaned.
  for (final scanFirst in const [true, false]) {
    testWidgets(
        'the scan logs the photo while the confirm is open '
        '(${scanFirst ? 'it held the photo' : 'no row yet'}): Save asks '
        'again, naming the meal it removes', (tester) async {
      await open(tester);
      final PhotoOutcome? Function() out;
      if (scanFirst) {
        out = startScan();
        await tester.pump();
        await pumpLeftovers(tester);
        await pickToConfirm(tester);
      } else {
        await pumpLeftovers(tester);
        await pickToConfirm(tester);
        expect(await dao.photoStatus(_leftoverHash), isNull,
            reason: 'premise: the confirm was built with no row');
        out = startScan();
      }
      expect(find.byKey(const Key('leftoverDupLine')), findsNothing);
      scanModel.complete();
      expect((await scanVerdict(tester, out)).kind, PhotoOutcomeKind.saved);

      await save(tester);
      expect(find.byKey(const Key('leftoverDupLine')), findsOneWidget,
          reason: 'the confirm is shown again with the meal it removes');
      expect(await lunchKcal(), 965, reason: 'nothing written yet');
      expect((await dao.photoStatus(_leftoverHash))?.status,
          IngestionStatus.saved,
          reason: "the scan's meal keeps its row");
      await save(tester);
      expect(await dayTotal(), 665);
      expect(await photoMeals(), isEmpty);
      expect((await dao.photoStatus(_leftoverHash))?.status,
          IngestionStatus.deleted);
    });
  }

  // Cancel on the second confirm leaves everything as the scan left it.
  testWidgets('Cancel on the second confirm writes nothing', (tester) async {
    await open(tester);
    await pumpLeftovers(tester);
    await pickToConfirm(tester);
    final out = startScan();
    scanModel.complete();
    await scanVerdict(tester, out);
    await save(tester);
    expect(find.byKey(const Key('leftoverDupLine')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await lunchKcal(), 965);
    expect(await photoMeals(), hasLength(1));
    final row = await dao.photoStatus(_leftoverHash);
    expect(row?.status, IngestionStatus.saved);
    expect(row?.mealId, (await photoMeals()).single.id);
  });

  // No run holds the photo at Save: the deduction and the photo's
  // 'skipped' row land in one write under the flow's own reservation, and
  // a scan that comes to the photo afterwards leaves it alone.
  testWidgets('no run holds the photo: deducted and settled at once; a '
      'later scan logs nothing', (tester) async {
    await open(tester);
    await pumpLeftovers(tester);
    await pickToConfirm(tester);
    await save(tester);
    expect(await lunchKcal(), 665);
    expect((await dao.photoStatus(_leftoverHash))?.status,
        IngestionStatus.skipped);
    scanModel.complete();
    expect((await scanVerdict(tester, startScan())).kind,
        PhotoOutcomeKind.alreadyTracked);
    expect(await dayTotal(), 665);
  });
}

// A write that fails because the phone's storage is full.
//
// "Couldn't save. Try again." does not help then: every try ends the same
// way until there is room. The screens say that the storage is full, and
// what to do. The error is SQLite's own (support/full_phone.dart).
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/services/backup/file_pick_channel.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/screens/leftover_flow.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/data_section.dart';
import 'package:calorie_tracker/ui/screens/usual_foods_screen.dart';
import 'package:calorie_tracker/ui/write_failure_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/full_phone.dart';
import 'fakes.dart';
import 'meal_editor_screen_test.dart' show meal, useTallSurface;

class _Dao extends FakeDao {
  /// What every write below ends with; null while there is room.
  Object? full;

  Future<T> _write<T>(Future<T> Function() write) async {
    if (full case final error?) throw error;
    return write();
  }

  @override
  Future<MealSaveResult> saveMealWithOutcome(Meal meal,
          {IngestionStatus? markStatus, String? ownerStamp}) =>
      _write(() => super.saveMealWithOutcome(meal,
          markStatus: markStatus, ownerStamp: ownerStamp));

  @override
  Future<void> deleteMeal(int mealId) =>
      _write(() => super.deleteMeal(mealId));

  @override
  Future<void> saveBodyWeight(String date, double kg,
          {String source = 'nl'}) =>
      _write(() => super.saveBodyWeight(date, kg, source: source));

  @override
  Future<void> deleteBodyWeight(String date) =>
      _write(() => super.deleteBodyWeight(date));

  @override
  Future<ImportSummary> importJson(String json) =>
      _write(() => super.importJson(json));

  @override
  Future<PhotoReservationResult> reservePhotoHash(String imageHash,
          {required String source,
          bool reclaimDeliberate = false,
          bool separateMeal = false,
          String assetId = '',
          DateTime? capturedAt}) =>
      _write(() => super.reservePhotoHash(imageHash,
          source: source,
          reclaimDeliberate: reclaimDeliberate,
          separateMeal: separateMeal,
          assetId: assetId,
          capturedAt: capturedAt));

  @override
  Future<bool> applyLeftoverVerdict(
          String imageHash, int mealId, Map<String, dynamic> analysis,
          {String? ownerStamp, String? expectedRaw}) =>
      _write(() => super.applyLeftoverVerdict(imageHash, mealId, analysis,
          ownerStamp: ownerStamp, expectedRaw: expectedRaw));
}

/// The files the user chose; none for the sheet's paste field.
class _Picker implements FilePicker {
  const _Picker([this.paths = const []]);
  final List<String> paths;
  @override
  Future<PickedFiles> pickJsonFiles() async => PickedFiles(paths);
}

const _export = '{"format":"calorie_tracker_export","version":1,'
    '"tables":{"meals":[{"date":"2026-07-30"}]}}';

void main() {
  final clock = DateTime(2026, 8, 2, 10);
  late Object full;
  setUpAll(() async => full = await storageFullError());

  test("only full storage takes the place of the screen's own sentence", () {
    final l = AppLocalizationsEn();
    expect(writeFailedText(l, full, l.bodySaveFailed), l.errStorageFull);
    expect(writeFailedText(l, StateError('locked'), l.bodySaveFailed),
        l.bodySaveFailed);
  });

  for (final (lang, sentence) in const [
    ('en', "Your phone's storage is full. Free some space, then try again."),
    ('zh', '手机存储空间已满。请清理一些空间，然后再试一次。'),
  ]) {
    group('[$lang] a full phone', () {
      Future<void> pump(WidgetTester tester, Widget screen) async {
        useTallSurface(tester);
        await tester.pumpWidget(MaterialApp(
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: screen,
        ));
        await tester.pumpAndSettle();
      }

      Future<void> tap(WidgetTester tester, String key) async {
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }

      Finder said(String key) => find.descendant(
          of: find.byKey(Key(key)),
          matching: find.text(sentence),
          matchRoot: true);

      Finder snackSays() => find.descendant(
          of: find.byType(SnackBar), matching: find.text(sentence));

      testWidgets('Edit meal: Save says it, and saves once there is room',
          (tester) async {
        final dao = _Dao()..full = full;
        await pump(
            tester,
            MealEditorScreen(
                dao: dao, initialDate: '2026-08-02', now: () => clock));
        await tester.enterText(
            find.byKey(const Key('editorDescription')), 'Chicken soup');
        await tester.enterText(find.byKey(const Key('editorCalories')), '520');
        await tester.pump();
        await tap(tester, 'saveMealButton');
        expect(said('editorErrors'), findsOneWidget);
        expect(dao.saved, isEmpty);

        dao.full = null;
        await tap(tester, 'saveMealButton');
        expect(dao.saved, hasLength(1));
      });

      testWidgets('Edit meal: Delete says it', (tester) async {
        final dao = _Dao()..seed(meal());
        await pump(
            tester,
            MealEditorScreen(
                dao: dao, meal: dao.meals.first, now: () => clock));
        dao.full = full;
        await tap(tester, 'deleteMealButton');
        await tap(tester, 'confirmDeleteMeal');
        expect(said('editorErrors'), findsOneWidget);
        expect(dao.meals, hasLength(1));
      });

      group('Body', () {
        const day = 'bodyDay2026-07-28';
        late _Dao dao;
        Future<void> open(WidgetTester tester) async {
          dao = _Dao();
          dao.weightsByDate['2026-07-28'] =
              const WeightEntry('2026-07-28', 82.4);
          await pump(tester, BodyScreen(dao: dao, clock: () => clock));
          dao.full = full;
        }

        testWidgets('Save says it', (tester) async {
          await open(tester);
          await tap(tester, day);
          await tester.enterText(
              find.byKey(const Key('bodyWeightField')), '81.6');
          await tap(tester, 'bodySheetSave');
          expect(said('bodySheetError'), findsOneWidget);
          expect(dao.weightsByDate['2026-07-28']?.kg, 82.4);
        });

        testWidgets("the sheet's Delete says it", (tester) async {
          await open(tester);
          await tap(tester, day);
          await tap(tester, 'bodySheetDelete');
          await tap(tester, 'confirmDeleteBodyDay');
          expect(said('bodySheetError'), findsOneWidget);
          expect(dao.weightsByDate, hasLength(1));
        });

        testWidgets("a row's Delete says it", (tester) async {
          await open(tester);
          await tester.drag(find.byKey(const Key(day)), const Offset(-900, 0));
          await tester.pumpAndSettle();
          await tap(tester, 'confirmDeleteBodyDay');
          expect(snackSays(), findsOneWidget);
          expect(dao.weightsByDate, hasLength(1));
        });
      });

      group('Settings: Import', () {
        Future<void> open(WidgetTester tester, FilePicker picker) async {
          await pump(
              tester,
              Scaffold(
                body: ListView(children: [
                  DataSection(
                      dao: _Dao()..full = full,
                      onOpenPrivacyPolicy: () {},
                      filePicker: picker),
                ]),
              ));
          await tap(tester, 'importButton');
        }

        testWidgets('of pasted text says it', (tester) async {
          await open(tester, const _Picker());
          await tester.enterText(find.byKey(const Key('importField')), _export);
          await tester.pump();
          await tap(tester, 'importConfirm');
          expect(snackSays(), findsOneWidget);
        });

        testWidgets('of a chosen file says it', (tester) async {
          final dir = Directory.systemTemp.createTempSync('ct_full_import');
          addTearDown(() => dir.deleteSync(recursive: true));
          final file = File('${dir.path}/chopstats-2026-07-30.json')
            ..writeAsStringSync(_export);
          await open(tester, _Picker([file.path]));
          await tester.tap(find.byKey(const Key('importChooseFile')));
          // The file is read for real: each await needs the real event
          // loop, then a pump for what follows it here.
          for (var i = 0;
              i < 40 && find.byType(SnackBar).evaluate().isEmpty;
              i++) {
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 10)));
            await tester.pump();
          }
          await tester.pumpAndSettle();
          expect(snackSays(), findsOneWidget);
        });
      });

      testWidgets('Leftovers: Save says it, and the meal stays as it was',
          (tester) async {
        final today = isoDate(DateTime.now());
        final dao = _Dao()
          ..seed(Meal(
              id: 1,
              date: today,
              time: '12:30',
              timestamp: '${today}T12:30:00',
              source: MealSource.appPhoto,
              imageHash: 'lunch',
              analysis: const {
                'is_food': true,
                'meal_description': 'Rice and pork',
                'total_calories': 965,
                'food_items': [
                  {'name': 'Rice', 'estimated_calories': 300},
                  {'name': 'Pork', 'estimated_calories': 665},
                ],
              }));
        await pump(
            tester,
            LeftoverScreen(
                services: makeServices(
                    dao: dao,
                    analyzer: FakeAnalyzer()
                      ..nextLeftover = {
                        'same_meal': true,
                        'confidence': 0.9,
                        'leftover_fraction': 0.3,
                        'items': [
                          {'name': 'Rice', 'left_fraction': 1.0},
                          {'name': 'Pork', 'left_fraction': 0.0},
                        ],
                      },
                    picker: FakePicker()
                      ..photos = [
                        IntakePhoto(
                            Uint8List.fromList([9, 9, 9]), 'lp1', 'IMG_L.jpg'),
                      ])));
        await tap(tester, 'leftoverMeal-1');
        await tap(tester, 'leftoverPhoto-lp1');
        dao.full = full;
        await tap(tester, 'leftoverConfirm');
        expect(snackSays(), findsOneWidget);
        expect(dao.meals.single.analysis['total_calories'], 965);
      });

      testWidgets('My usual foods: logging one again says it', (tester) async {
        final dao = _Dao();
        for (final (i, date) in const ['2026-07-28', '2026-07-30'].indexed) {
          dao.seed(foodMeal(
              id: i + 1, date: date, items: [foodItem('Oatmeal', 320)]));
        }
        await pump(
            tester,
            UsualFoodsScreen(
                usual: await makeUsualFoods(dao, clock: () => clock),
                now: () => clock));
        dao.full = full;
        await tester.tap(find.text('Oatmeal'));
        await tester.pumpAndSettle();
        expect(snackSays(), findsOneWidget);
        expect(dao.saved, isEmpty);
      });
    });
  }
}

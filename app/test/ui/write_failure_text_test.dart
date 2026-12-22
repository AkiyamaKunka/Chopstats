// A write that fails because the phone's storage is full.
//
// "Couldn't save. Try again." does not help then: every try ends the same
// way until there is room. The screens say that the storage is full, and
// what to do. The error is SQLite's own (support/full_phone.dart).
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/services/backup/file_pick_channel.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/data_section.dart';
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
}

class _NoPicker implements FilePicker {
  @override
  Future<PickedFiles> pickJsonFiles() async => const PickedFiles([]);
}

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
          expect(
              find.descendant(
                  of: find.byType(SnackBar), matching: find.text(sentence)),
              findsOneWidget);
          expect(dao.weightsByDate, hasLength(1));
        });
      });

      testWidgets('Settings: Import says it', (tester) async {
        final dao = _Dao()..full = full;
        await pump(
            tester,
            Scaffold(
              body: ListView(children: [
                DataSection(
                    dao: dao,
                    onOpenPrivacyPolicy: () {},
                    filePicker: _NoPicker()),
              ]),
            ));
        await tap(tester, 'importButton');
        await tester.enterText(
            find.byKey(const Key('importField')),
            '{"format":"calorie_tracker_export","version":1,'
            '"tables":{"meals":[{"date":"2026-07-30"}]}}');
        await tap(tester, 'importConfirm');
        expect(
            find.descendant(
                of: find.byType(SnackBar), matching: find.text(sentence)),
            findsOneWidget);
      });
    });
  }
}

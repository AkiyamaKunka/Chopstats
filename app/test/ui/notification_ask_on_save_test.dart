/// The notification permission (Android 13+, iPhone) after the first meal
/// saved, by any path (review 2026-11-19, R2/R3): Describe, Enter manually, a
/// refused photo's Log manually and My usual foods save without the photo
/// pipeline, so its hook never asked, and the daily summary — on by
/// default — was dropped by the OS every night. Driven through the real
/// shell, with the trigger on the meals-changed signal as di.dart puts it
/// (production_wiring_test pins that line); Settings › Photo coverage's
/// Log manually through the real Settings screen.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/services/report/notification_permission.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/picked_photo_queue.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary, bytesOf;
import 'fakes.dart';

void main() {
  late int requests;
  VoidCallback? trigger;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    requests = 0;
    debugRequestNotificationPermission = () async {
      requests++;
      return false;
    };
  });

  tearDown(() {
    debugRequestNotificationPermission = null;
    final t = trigger;
    if (t != null) mealsChangedSignal.removeListener(t);
    trigger = null;
  });

  /// The trigger as di.dart wires it.
  void wireAsDiDart(BaseFakeDao dao, FakeSettings settings) {
    final t = trigger = () => unawaited(
      askNotificationPermissionAfterMealSaved(
        notifies: () => settings.summaryEnabled || settings.watcherEnabled,
        hasMeal: () async => (await dao.backupCounts()).meals > 0,
      ),
    );
    mealsChangedSignal.addListener(t);
  }

  Future<void> boot(WidgetTester tester, UiServices services) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    wireAsDiDart(
      services.dao as BaseFakeDao,
      services.settings as FakeSettings,
    );
    await tester.pumpWidget(CalorieTrackerApp(services: services));
    await tester.pumpAndSettle();
  }

  Future<void> openSheetAndTap(WidgetTester tester, String row) async {
    await tester.tap(find.byKey(const Key('addMealFab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(row)));
    await tester.pumpAndSettle();
  }

  Future<void> enterManually(WidgetTester tester, {String kcal = '650'}) async {
    await openSheetAndTap(tester, 'addManually');
    await tester.enterText(find.byKey(const Key('editorCalories')), kcal);
    await tester.tap(find.byKey(const Key('saveMealButton')));
    await tester.pumpAndSettle();
  }

  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('Enter manually → Save asks once', (tester) async {
    final dao = FakeDao();
    await boot(tester, makeServices(dao: dao, settings: FakeSettings()));
    expect(requests, 0, reason: 'never at launch');
    await enterManually(tester);
    expect(dao.saved, hasLength(1));
    expect(requests, 1);
  }, variant: android);

  testWidgets('Describe asks once, when the meal is in the log', (
    tester,
  ) async {
    final dao = FakeDao();
    final answer = Completer<void>();
    await boot(
      tester,
      makeServices(
        dao: dao,
        settings: FakeSettings(),
        executor: FakeExecutor()..onDescribe = () => answer.future,
      ),
    );
    await openSheetAndTap(tester, 'addFromText');
    await tester.enterText(
      find.byKey(const Key('addTextField')),
      'beef noodle soup',
    );
    await tester.tap(find.byKey(const Key('addTextSend')));
    for (var t = 0; t < 1000; t += 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Estimating…'), findsOneWidget);
    expect(requests, 0, reason: 'nothing is logged yet');
    answer.complete();
    await tester.pumpAndSettle();
    expect(dao.saved.single.source, MealSource.manualText);
    expect(requests, 1);
  }, variant: android);

  testWidgets('a photo the AI refused → Log manually → Save asks once', (
    tester,
  ) async {
    final dao = FakeDao();
    await boot(
      tester,
      makeServices(
        dao: dao,
        settings: FakeSettings(),
        picker: FakePicker()
          ..photos = [
            IntakePhoto(
              Uint8List.fromList(List.filled(16, 3)),
              'a0',
              'a0.jpg',
              capturedAt: DateTime.now(),
            ),
          ],
        processPhoto: (_) async =>
            const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food'),
      ),
    );
    await openSheetAndTap(tester, 'addFromPhotos');
    await tester.tap(find.byKey(const Key('recentPhoto0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('logManuallyButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('editorCalories')), '420');
    await tester.tap(find.byKey(const Key('saveMealButton')));
    // The save makes the meal's thumbnail from the photo: real decoding.
    for (
      var i = 0;
      i < 100 && find.byKey(const Key('addMealFab')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(dao.saved, hasLength(1));
    expect(requests, 1);
  }, variant: android);

  // The system's dialog would come over the grid, on a user who is still
  // picking.
  testWidgets('several photos picked: asked once, after the grid is left', (
    tester,
  ) async {
    final dao = FakeDao();
    final settings = FakeSettings();
    final picker = FakePicker()
      ..photos = [
        for (final id in ['a0', 'a1'])
          IntakePhoto(
            Uint8List.fromList(List.filled(16, 3)),
            id,
            '$id.jpg',
            capturedAt: DateTime.now(),
          ),
      ];
    final turns = <Completer<void>>[];
    // The pipeline: a save signals the change before its answer is given.
    Future<PhotoOutcome> process(IntakePhoto photo) async {
      final turn = Completer<void>();
      turns.add(turn);
      await turn.future;
      dao.seed(
        foodMeal(
          id: 20 + turns.length,
          date: isoDate(DateTime.now()),
          items: [foodItem('Ramen', 600)],
        ),
      );
      signalMealsChanged();
      return PhotoOutcome(
        PhotoOutcomeKind.saved,
        'Meal logged',
        mealId: 20 + turns.length,
      );
    }

    await boot(
      tester,
      makeServices(
        dao: dao,
        settings: settings,
        picker: picker,
        processPhoto: process,
        pickedPhotos: PickedPhotoQueue(
          loadOriginal: picker.loadOriginal,
          process: process,
          settings: settings,
        ),
      ),
    );
    await openSheetAndTap(tester, 'addFromPhotos');
    // The bar's spinner never settles.
    Future<void> frames() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    for (final i in [0, 1]) {
      await tester.tap(find.byKey(Key('recentPhoto$i')));
      await frames();
    }
    turns[0].complete();
    await frames();
    expect(turns, hasLength(2), reason: 'premise: the first is saved');
    expect(requests, 0);
    turns[1].complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pickedPhotosView')), findsOneWidget);
    expect(requests, 0, reason: 'the user may pick another one');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(requests, 1);
  }, variant: android);

  // Android's dialog came up at once over the result of a photo, and hid
  // the total and the macros a new user was waiting for: the pipeline
  // sends the meals-changed signal as it saves, before the photo screen has
  // opened the result sheet.
  group('a picked photo', () {
    UiServices services(FakeDao dao, {Future<void>? answer}) => makeServices(
      dao: dao,
      settings: FakeSettings(),
      picker: FakePicker()
        ..photos = [
          IntakePhoto(
            Uint8List.fromList(List.filled(16, 3)),
            'a0',
            'a0.jpg',
            capturedAt: DateTime.now(),
          ),
        ],
      // As the pipeline does: saved, the signal, then the answer.
      processPhoto: (_) async {
        await answer;
        dao.seed(
          foodMeal(
            id: 7,
            date: isoDate(DateTime.now()),
            description: 'Beef noodles',
            items: [foodItem('Beef noodles', 650, p: 30, c: 80, f: 20)],
          ),
        );
        signalMealsChanged();
        return const PhotoOutcome(
          PhotoOutcomeKind.saved,
          'Meal logged',
          mealId: 7,
        );
      },
    );

    testWidgets('is asked about once its result is closed, not over it', (
      tester,
    ) async {
      await boot(tester, services(FakeDao()));
      await openSheetAndTap(tester, 'addFromPhotos');
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mealResultSheet')), findsOneWidget);
      expect(requests, 0, reason: 'the dialog would cover the numbers');
      await tester.tap(find.byKey(const Key('mealResultDone')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addMealFab')), findsOneWidget);
      expect(requests, 1);
    }, variant: android);

    testWidgets('left with Back while it is analyzed: asked once it is saved', (
      tester,
    ) async {
      final answer = Completer<void>();
      await boot(tester, services(FakeDao(), answer: answer.future));
      await openSheetAndTap(tester, 'addFromPhotos');
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('photoAnalyzing')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(requests, 0, reason: 'no meal yet');
      answer.complete();
      await tester.pumpAndSettle();
      expect(requests, 1);
    }, variant: android);
  });

  testWidgets('My usual foods → one tap asks once', (tester) async {
    final dao = FakeDao();
    final now = DateTime.now();
    for (final (id, daysAgo) in [(10, 3), (11, 5)]) {
      dao.seed(
        foodMeal(
          id: id,
          date: isoDate(now.subtract(Duration(days: daysAgo))),
          description: 'Greek yogurt',
          items: [foodItem('Greek yogurt', 150, p: 8, c: 12, f: 4)],
        ),
      );
    }
    // As di.dart builds it: a log signals the meals changed.
    final usual = await makeUsualFoods(
      dao,
      clock: DateTime.now,
      signal: mealsChangedSignal,
    );
    await boot(
      tester,
      makeServices(dao: dao, settings: FakeSettings(), usualFoods: usual),
    );
    await openSheetAndTap(tester, 'addUsual');
    expect(requests, 0);
    await tester.tap(find.text('Greek yogurt').first);
    await tester.pumpAndSettle();
    expect(
      dao.meals.where((m) => m.source == MealSource.appRepeat),
      hasLength(1),
    );
    expect(requests, 1);
  }, variant: android);

  // Review of the fix: the coverage screen's editor saved the meal and
  // sent no meals-changed signal, so nothing was asked (and the shell
  // neither reloaded nor re-armed the summary with it).
  testWidgets('Settings › Photo coverage › a not-food photo › Log manually '
      '→ Save signals the change and asks once', (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dao = FakeDao();
    final settings = FakeSettings();
    wireAsDiDart(dao, settings);
    var signals = 0;
    void count() => signals++;
    mealsChangedSignal.addListener(count);
    addTearDown(() => mealsChangedSignal.removeListener(count));
    final library = FakePhotoLibrary()
      ..assets = [
        FakeAsset('s3', 'S3.jpg', DateTime(2026, 7, 26, 9), bytesOf(3)),
      ];
    dao.ledger['h3'] = IngestionStatus.skipped; // judged not food
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SettingsScreen(
            settings: settings,
            analyzer: FakeAnalyzer(),
            dao: dao,
            photoIntake: FakeIntake(),
            requestPhotoPermission: () async => true,
            coverage: CoverageAuditor(
              library: library,
              dao: dao,
              hasher: (b) async => 'h${b.first}',
              clock: () => DateTime(2026, 7, 26, 12),
            ),
            processPhoto: (_) async =>
                const PhotoOutcome(PhotoOutcomeKind.saved, 'ok'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('coverageCheckTile')));
    await tester.tap(find.byKey(const Key('coverageCheckTile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('editorCalories')), '420');
    await tester.tap(find.byKey(const Key('saveMealButton')));
    // The save makes the meal's thumbnail from the photo: real decoding.
    for (
      var i = 0;
      i < 100 && find.byKey(const Key('saveMealButton')).evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(dao.saved, hasLength(1));
    expect(find.byKey(const Key('runCoverageCheck')), findsOneWidget,
        reason: 'back on the coverage screen');
    expect(signals, 1, reason: 'Today, History and the summary re-query');
    expect(requests, 1);
  }, variant: android);

  testWidgets('a second save asks nothing more', (tester) async {
    final dao = FakeDao();
    await boot(tester, makeServices(dao: dao, settings: FakeSettings()));
    await enterManually(tester);
    await enterManually(tester, kcal: '300');
    expect(dao.saved, hasLength(2));
    expect(requests, 1, reason: 'two denials would be permanent');
  }, variant: android);

  testWidgets('an add screen left without saving asks nothing', (tester) async {
    final dao = FakeDao();
    await boot(tester, makeServices(dao: dao, settings: FakeSettings()));
    await openSheetAndTap(tester, 'addManually');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('discardChangesDialog')),
      findsNothing,
      reason: 'nothing typed, nothing to discard',
    );
    expect(dao.saved, isEmpty);
    expect(requests, 0, reason: 'no meal was saved');
  }, variant: android);

  testWidgets('with the summary and the watcher off nothing is asked', (
    tester,
  ) async {
    final dao = FakeDao();
    await boot(
      tester,
      makeServices(
        dao: dao,
        settings: FakeSettings(summaryEnabled: false, watcherEnabled: false),
      ),
    );
    await enterManually(tester);
    expect(dao.saved, hasLength(1));
    expect(requests, 0);
  }, variant: android);

  testWidgets(
    'iOS asks at the first meal too, once',
    (tester) async {
      final dao = FakeDao();
      await boot(tester, makeServices(dao: dao, settings: FakeSettings()));
      await enterManually(tester);
      expect(dao.saved, hasLength(1));
      expect(requests, 1);
      await enterManually(tester);
      expect(dao.saved, hasLength(2));
      expect(requests, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}

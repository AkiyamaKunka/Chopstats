// The recent-photos grid's MEMORY contract (rewritten 2026-07-31).
//
// It used to read up to THIRTY originals (25 MB each) before showing
// anything, hold them all alive for the screen's lifetime, and decode
// every 12 MP image full-res into a ~120 px cell. On a mid-range phone
// that is hundreds of MB for a screen that ends up using exactly ONE
// photo. These tests pin the new shape: list assets, thumbnail per cell,
// original bytes only for the tapped photo.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// Only the access check is reachable from the grid; everything else says
/// so loudly if that changes.
class _AccessLibrary implements PhotoLibrary {
  _AccessLibrary({required this.full});
  final bool full;
  @override
  Future<bool> hasFullAccess() async => full;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId, {int size = 160}) =>
      throw UnimplementedError();
  @override
  Future<Uint8List?> originBytesByAssetId(String assetId) =>
      throw UnimplementedError();
  @override
  Future<List<LibraryAsset>> imagesCreatedAfter(DateTime cutoff,
          {int limit = 500}) =>
      throw UnimplementedError();
  @override
  Future<List<LibraryAsset>> recentImages(int limit) =>
      throw UnimplementedError();
  @override
  Future<Map<String, LibraryAsset?>> imagesByIds(List<String> ids) =>
      throw UnimplementedError();
  @override
  Future<void> startChangeNotify(void Function() onChange) =>
      throw UnimplementedError();
  @override
  Future<void> stopChangeNotify() => throw UnimplementedError();
}

IntakePhoto _photo(String id) => IntakePhoto(
    Uint8List.fromList(List.filled(16, 3)), id, '$id.jpg',
    capturedAt: DateTime(2026, 7, 30, 12));

/// Takes every photo for the leftovers of a meal it is shown; shown none, it
/// says what is on the photo ([alone]).
class _SeesLeftovers extends FakeAnalyzer {
  _SeesLeftovers({required this.riceLeft});
  final double riceLeft;

  AnalysisOutcome alone = const AnalysisOutcome(analysis: {
    'is_food': true,
    'meal_description': 'Beef noodles',
    'total_calories': 620,
    'food_items': [
      {'name': 'Beef noodles', 'estimated_calories': 620},
    ],
  }, isFood: true, wall: Duration.zero);

  /// How many earlier meals each request showed.
  final shown = <int>[];

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    shown.add(recentMeals?.length ?? 0);
    if (shown.last == 0) return alone;
    return AnalysisOutcome(analysis: {
      'is_food': true,
      'leftover_of': 0,
      'confidence': 0.9,
      'leftover_fraction': 0.4,
      'items': [
        {'name': 'Rice (~200 g)', 'left_fraction': riceLeft},
        {'name': 'Pork (~150 g)', 'left_fraction': 0.0},
      ],
    }, isFood: true, wall: Duration.zero);
  }
}

void main() {
  testWidgets('the grid reads THUMBNAILS only — no originals until a tap',
      (tester) async {
    final picker = FakePicker()
      ..photos = [for (var i = 0; i < 12; i++) _photo('a$i')];
    final services = makeServices(picker: picker);

    await tester.pumpWidget(
        MaterialApp(home: AddPhotoScreen(services: services)));
    await tester.pumpAndSettle();

    expect(picker.loadedOriginals, isEmpty,
        reason: 'showing the grid must not read a single original');
    expect(picker.thumbnailed, isNotEmpty,
        reason: 'cells render from thumbnails');
    expect(find.byKey(const Key('recentPhoto0')), findsOneWidget);
  });

  testWidgets('tapping reads exactly ONE original and runs it through the '
      'app pipeline as a DELIBERATE add', (tester) async {
    final picker = FakePicker()..photos = [_photo('a0'), _photo('a1')];
    final processed = <IntakePhoto>[];
    final services = makeServices(
        picker: picker,
        processPhoto: (photo) async {
          processed.add(photo);
          return const PhotoOutcome(
              PhotoOutcomeKind.saved, 'Meal logged: ok');
        });

    await tester.pumpWidget(
        MaterialApp(home: AddPhotoScreen(services: services)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recentPhoto1')));
    await tester.pumpAndSettle();

    expect(picker.loadedOriginals, ['a1'],
        reason: 'ONLY the tapped photo costs an original read');
    expect(processed.single.assetId, 'a1');
    expect(processed.single.deliberate, isTrue,
        reason: 'user-picked adds reclaim skipped/failed ledger rows '
            '(spec §2.3)');
    expect(processed.single.capturedAt, isNotNull,
        reason: '§6.3 dating must survive the lazy path');
  });

  testWidgets('a double tap runs ONE analysis, not two', (tester) async {
    // onTap reads the state of the last BUILD, so two taps in the same
    // frame both got past it — two model calls and two ledger reservations
    // for one meal.
    final picker = FakePicker()..photos = [_photo('a0')];
    final processed = <IntakePhoto>[];
    final services = makeServices(
        picker: picker,
        processPhoto: (photo) async {
          processed.add(photo);
          return const PhotoOutcome(PhotoOutcomeKind.saved, 'ok');
        });
    await tester.pumpWidget(
        MaterialApp(home: AddPhotoScreen(services: services)));
    await tester.pumpAndSettle();

    // Two taps with NO pump between them: the same frame.
    final cell = find.byKey(const Key('recentPhoto0'));
    await tester.tap(cell);
    await tester.tap(cell);
    await tester.pumpAndSettle();

    expect(picker.loadedOriginals, hasLength(1));
    expect(processed, hasLength(1),
        reason: 'one photo, one model call, one ledger reservation');
  });

  testWidgets('a photo still being analyzed elsewhere says so — not '
      '"Already logged" — and can be logged by hand', (tester) async {
    // The watcher (or an iOS background run cut off mid-analysis) holds
    // this photo's reservation; the user picks the same photo. It is not
    // logged yet, so "Already logged" was wrong (2026-10-07). The holder
    // may be a run iOS killed, and its row stays in the way for up to
    // 30 min: OK alone was a dead end for a meal the user is looking at
    // (2026-10-12), so the dialog offers the manual log — without the
    // "if this IS food" hint, which presumes a verdict.
    final picker = FakePicker()..photos = [_photo('a0')];
    final services = makeServices(
        picker: picker,
        processPhoto: (photo) async => const PhotoOutcome(
            PhotoOutcomeKind.inFlight,
            'This photo is still being analyzed — check back in a moment.',
            retryable: true));
    await tester.pumpWidget(
        MaterialApp(home: AddPhotoScreen(services: services)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recentPhoto0')));
    await tester.pumpAndSettle();

    expect(find.text('Still analyzing'), findsOneWidget);
    expect(find.text('Already logged'), findsNothing);
    expect(find.textContaining('still being analyzed'), findsOneWidget);
    expect(find.textContaining('If this IS food'), findsNothing);
    await tester.tap(find.byKey(const Key('logManuallyButton')));
    await tester.pumpAndSettle();
    final editor =
        tester.widget<MealEditorScreen>(find.byType(MealEditorScreen));
    expect(editor.fromPhoto?.assetId, 'a0',
        reason: 'the manual log keeps the photo attached');
  });

  testWidgets('a transient failure promises no automatic retry and offers '
      'Retry, which runs the SAME photo once more', (tester) async {
    // The picked photo is released on a 429; only the automatic scan (off
    // by default, window-bound) could re-offer it, so "照片已保留，稍后会自动
    // 重试" promised a retry that never came (2026-10-12).
    final picker = FakePicker()..photos = [_photo('a0')];
    final processed = <IntakePhoto>[];
    final services = makeServices(
        picker: picker,
        processPhoto: (photo) async {
          processed.add(photo);
          return processed.length == 1
              ? const PhotoOutcome(PhotoOutcomeKind.failed,
                  'Provider rate/spend limit hit — will retry later.',
                  retryable: true,
                  errorKind: AnalysisErrorKind.rateLimited,
                  detail: 'Provider rate/spend limit hit — will retry later.')
              : const PhotoOutcome(PhotoOutcomeKind.saved, 'ok');
        });
    await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AddPhotoScreen(services: services)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recentPhoto0')));
    await tester.pumpAndSettle();

    expect(find.text('分析失败'), findsOneWidget);
    expect(find.textContaining('自动重试'), findsNothing);
    // In the dialog, and in the bar under it, which keeps it.
    expect(find.textContaining('AI 服务暂时限制了请求次数'), findsNWidgets(2));
    await tester.tap(find.byKey(const Key('retryAnalysisButton')));
    await tester.pumpAndSettle();

    expect(processed, hasLength(2), reason: 'Retry re-enqueues exactly once');
    expect(identical(processed[0], processed[1]), isTrue,
        reason: 'the same IntakePhoto — no second original read');
    expect(picker.loadedOriginals, ['a0']);
    expect(find.byKey(const Key('retryAnalysisButton')), findsNothing);
  });

  testWidgets('an unreadable original says so instead of hanging on the '
      'spinner', (tester) async {
    // loadOriginal returns null for a photo that vanished or exceeds the
    // 25 MB cap — the old eager path silently dropped those from the grid.
    final picker = FakePicker()..photos = [_photo('gone')];
    final services = makeServices(picker: picker);
    await tester.pumpWidget(
        MaterialApp(home: AddPhotoScreen(services: services)));
    await tester.pumpAndSettle();
    picker.photos = const []; // the asset disappears before the tap
    await tester.tap(find.byKey(const Key('recentPhoto0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be read'), findsOneWidget);
    expect(find.byKey(const Key('photoAnalyzing')), findsNothing);
  });
  group('a wrong automatic leftover verdict (2026-10-09)', () {
    // The model called a NEW meal leftovers of an earlier one: that meal
    // was cut in place and the dialog offered only OK. Re-picking the
    // photo repeated the verdict, so the photo could never be logged.
    Meal tray() => Meal(
          id: 1,
          date: '2026-07-30',
          time: '11:30 AM',
          timestamp: '2026-07-30T11:30:00',
          source: 'app_watch',
          imageHash: 'orig-1',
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

    ({
      FakeDao dao,
      FakePicker picker,
      UiServices services,
      _SeesLeftovers model,
      PhotoPipeline pipeline
    }) setUpFlow(
        {Meal? meal,
        double riceLeft = 1.0,
        MealReveals? reveals,
        FakeSettings? settings}) {
      final dao = FakeDao()
        ..seed(meal ?? tray())
        ..nextId = 2; // the tray is meal 1
      final model = _SeesLeftovers(riceLeft: riceLeft);
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: model,
          thumbnailer: (_) async => null,
          hasher: (b) async => originalBytesMd5(b));
      final picker = FakePicker()..photos = [_photo('a0')];
      return (
        dao: dao,
        picker: picker,
        services: makeServices(
            dao: dao,
            picker: picker,
            settings: settings,
            mealReveals: reveals,
            hashPhoto: (b) async => originalBytesMd5(b),
            processPhoto: pipeline.process),
        model: model,
        pipeline: pipeline,
      );
    }

    // OK left the user on the photo grid, with the meal that had just been
    // cut nowhere on screen.
    group('when it was right,', () {
      Future<MealReveals> cut(WidgetTester tester) async {
        final reveals = MealReveals();
        final f = setUpFlow(reveals: reveals);
        await tester.pumpWidget(const MaterialApp(home: Text('home')));
        unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(
            MaterialPageRoute<void>(
                builder: (_) => AddPhotoScreen(services: f.services))));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('recentPhoto0')));
        await tester.pumpAndSettle();
        expect(find.text('Leftovers deducted'), findsOneWidget);
        expect(reveals.waiting, isNull);
        return reveals;
      }

      for (final (name, leave)
          in <(String, Future<void> Function(WidgetTester))>[
        ('OK', (t) => t.tap(find.text('OK'))),
        ('a tap outside the dialog', (t) => t.tapAt(const Offset(5, 5))),
      ]) {
        testWidgets('$name closes the photo screen and goes to the meal that '
            'was cut', (tester) async {
          final reveals = await cut(tester);
          await leave(tester);
          await tester.pumpAndSettle();
          expect(find.byType(AddPhotoScreen), findsNothing);
          expect(find.text('home'), findsOneWidget);
          expect(reveals.waiting, const MealReveal(1));
        });
      }

      testWidgets('OK twice in one frame closes the dialog and the photo '
          'screen, and nothing under them', (tester) async {
        await cut(tester);
        // A screen reader's activation is no touch: the navigator lets no
        // second touch through before the next frame.
        final ok = tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'OK'))
            .onPressed!;
        ok();
        ok();
        await tester.pumpAndSettle();
        expect(find.byType(AddPhotoScreen), findsNothing);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('a card tapped meanwhile wins over it', (tester) async {
        final reveals = await cut(tester);
        reveals.request(const MealReveal(3));
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.text('home'), findsOneWidget);
        expect(reveals.waiting, const MealReveal(3));
      });
    });

    // The photo is sent once more, so the consent is checked once more.
    testWidgets('"not leftovers" with the consent withdrawn: asked before the '
        'photo is sent again; Not now opens the form, and Back from it the '
        'photos', (tester) async {
      final reveals = MealReveals();
      final settings = FakeSettings()..apiKey = 'test-key';
      final f = setUpFlow(reveals: reveals, settings: settings);
      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: f.services)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();
      settings.aiConsent = {};
      await tester.tap(find.byKey(const Key('undoLeftoverButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('aiConsentDialog')), findsOneWidget);
      expect(f.model.shown, [1], reason: 'nothing is sent before the answer');

      await tester.tap(find.byKey(const Key('aiConsentNotNow')));
      await tester.pumpAndSettle();
      expect(f.model.shown, [1]);
      expect(f.dao.byId(1).analysis['total_calories'], 965,
          reason: 'the undo stands');
      expect(find.byType(MealEditorScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byKey(const Key('recentPhoto0')), findsOneWidget,
          reason: 'the photo is not logged yet, so its screen stays');
      expect(reveals.waiting, isNull);
    });

    testWidgets('"not leftovers" puts the meal back and logs the photo as '
        'its own meal', (tester) async {
      final f = setUpFlow();
      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: f.services)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();

      expect(find.text('Leftovers deducted'), findsOneWidget);
      expect(f.dao.byId(1).analysis['total_calories'], 665);
      final hash = originalBytesMd5(_photo('a0').bytes);
      expect(f.dao.ledger[hash], IngestionStatus.skipped);

      await tester.tap(find.byKey(const Key('undoLeftoverButton')));
      await tester.pumpAndSettle();

      final restored = f.dao.byId(1);
      expect(restored.analysis['total_calories'], 965);
      expect(restored.analysis.containsKey('leftover'), isFalse);
      expect(restored.corrected, isTrue,
          reason: 'spec §2.4: every analysis rewrite sets corrected=1');
      expect(find.textContaining('Deduction undone'), findsOneWidget);
      expect(f.model.shown, [1, 0],
          reason: 'sent again with no meal it could be the leftovers of');
      expect(find.byType(MealEditorScreen), findsNothing,
          reason: 'nothing to type: the AI read the photo');
      expect(find.byKey(const Key('mealResultSheet')), findsOneWidget);
      expect(find.text('Beef noodles'), findsWidgets);

      final day = await f.dao.mealsBetween('2026-07-30', '2026-07-30');
      expect(day.map((m) => m.analysis['total_calories']),
          unorderedEquals([965, 620]),
          reason: 'both meals count, neither cut');
      expect(f.dao.ledger[hash], IngestionStatus.saved,
          reason: 'the photo is attached to its new meal');
    });

    /// Taps "not leftovers" on the picked photo, with [alone] the answer to
    /// it sent on its own.
    Future<
        ({
          FakeDao dao,
          _SeesLeftovers model,
          PhotoPipeline pipeline,
          String hash
        })> notLeftovers(WidgetTester tester, AnalysisOutcome alone) async {
      final f = setUpFlow();
      f.model.alone = alone;
      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: f.services)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('undoLeftoverButton')));
      await tester.pumpAndSettle();
      expect(f.dao.byId(1).analysis['total_calories'], 965);
      return (
        dao: f.dao,
        model: f.model,
        pipeline: f.pipeline,
        hash: originalBytesMd5(_photo('a0').bytes)
      );
    }

    const noNetwork = AnalysisOutcome(
        error: 'Network error', retryable: true, wall: Duration.zero);

    testWidgets('"not leftovers", and the AI cannot be reached: Retry sends '
        'it as a meal of its own again', (tester) async {
      final f = await notLeftovers(tester, noNetwork);
      expect(find.text('Analysis failed'), findsOneWidget);
      f.model.alone = const AnalysisOutcome(
          analysis: {'is_food': true, 'total_calories': 620},
          isFood: true,
          wall: Duration.zero);
      await tester.tap(find.byKey(const Key('retryAnalysisButton')));
      await tester.pumpAndSettle();
      expect(f.model.shown, [1, 0, 0]);
      expect(find.byKey(const Key('mealResultSheet')), findsOneWidget);
      expect(f.dao.byId(1).analysis['total_calories'], 965);
    });

    testWidgets('"not leftovers", and the AI cannot be reached: Log manually '
        'opens the form with the photo', (tester) async {
      final f = await notLeftovers(tester, noNetwork);
      await tester.tap(find.byKey(const Key('logManuallyButton')));
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsOneWidget);
      await tester.enterText(
          find.byKey(const Key('editorDescription')), 'Noodles');
      await tester.enterText(find.byKey(const Key('editorCalories')), '600');
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pump();
      final day = await f.dao.mealsBetween('2026-07-30', '2026-07-30');
      expect(day.map((m) => m.analysis['total_calories']),
          unorderedEquals([965, 600]));
      expect(f.dao.ledger[f.hash], IngestionStatus.saved);
    });

    // A failed try lets its photo go, and the scan of the library takes
    // what no run has settled: with the day's meals, so the same wrong
    // verdict, and nobody there to undo it.
    testWidgets('"not leftovers", and the AI cannot be reached: the scan '
        'does not take the photo for leftovers again', (tester) async {
      final f = await notLeftovers(tester, noNetwork);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(f.dao.ledger[f.hash], IngestionStatus.failed);
      final scanned = await f.pipeline.process(_photo('a0'));
      expect(scanned.kind, PhotoOutcomeKind.alreadyTracked);
      expect(f.model.shown, [1, 0]);
      expect(f.dao.byId(1).analysis['total_calories'], 965);
    });

    // h1212 r2leftovers-1: picking the photo again is the only way to say
    // "not leftovers" about a cut the scan made, and the repeat found the
    // tray already cut by that same photo: the undo restored that cut and
    // said the meal was back as it was.
    testWidgets('a cut the scan made from the photo: picking it and "not '
        'leftovers" puts the meal back as it was before the photo',
        (tester) async {
      final f = setUpFlow();
      final hash = originalBytesMd5(_photo('a0').bytes);
      await tester.runAsync(() async {
        // The scan's own photo: automatic, not picked.
        final auto = await f.pipeline.process(_photo('a0'));
        expect(auto.kind, PhotoOutcomeKind.leftoverApplied);
      });
      expect(f.dao.byId(1).analysis['total_calories'], 665);
      expect(f.dao.ledger[hash], IngestionStatus.skipped);

      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: f.services)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();
      // The same remains again change nothing, and the dialog says so,
      // not "deducted" (h1212 r2reports-1).
      expect(find.text('Leftovers updated'), findsOneWidget);
      expect(find.textContaining('— no change, still ~665 kcal'),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('undoLeftoverButton')));
      await tester.pumpAndSettle();

      final restored = f.dao.byId(1);
      expect(restored.analysis['total_calories'], 965);
      expect(restored.analysis.containsKey('leftover'), isFalse);
      expect(find.textContaining('Deduction undone'), findsOneWidget);
      expect(find.byKey(const Key('mealResultSheet')), findsOneWidget);
    });

    // h1212 r2reports-1 review: undoing a photo that put calories back
    // on a meal another photo had cut said "Deduction undone".
    testWidgets('undoing an update that put calories back says the update '
        'was undone, and the earlier cut stays', (tester) async {
      final cut = applyLeftover(tray().analysis, {
        'items': [
          {'name': 'Rice (~200 g)', 'left_fraction': 1.0},
          {'name': 'Pork (~150 g)', 'left_fraction': 0.0},
        ],
      }, leftoverPhotoMd5: 'other-photo', appliedAtIso: 't0')!
          .adjusted;
      final t = tray();
      final f = setUpFlow(
          meal: Meal(
              id: t.id,
              date: t.date,
              time: t.time,
              timestamp: t.timestamp,
              source: t.source,
              imageHash: t.imageHash,
              analysis: cut),
          riceLeft: 0.5);
      expect(f.dao.byId(1).analysis['total_calories'], 665);
      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: f.services)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();
      expect(find.text('Leftovers updated'), findsOneWidget);
      expect(find.textContaining('— +150 kcal, now ~815 kcal'),
          findsOneWidget);
      expect(f.dao.byId(1).analysis['total_calories'], 815);

      await tester.tap(find.byKey(const Key('undoLeftoverButton')));
      await tester.pumpAndSettle();

      final restored = f.dao.byId(1).analysis;
      expect(restored['total_calories'], 665);
      expect(restored['leftover']['leftover_photo_md5'], 'other-photo',
          reason: 'the earlier, correct cut survives the undo');
      expect(
          find.text('Update undone — the earlier meal is back as it was.'),
          findsOneWidget);
      expect(find.textContaining('Deduction undone'), findsNothing);
      expect(find.byKey(const Key('mealResultSheet')), findsOneWidget);
      expect(AppLocalizationsZh().outcomeUndoLeftoverUpdateDone,
          '已撤销更新，之前那一餐已恢复原样。');
    });

    testWidgets('a meal changed since the deduction is left alone',
        (tester) async {
      final f = setUpFlow();
      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: f.services)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();

      // A fix lands while the dialog is up (e.g. a background run).
      await f.dao.updateMealAnalysis(
          1, {...f.dao.byId(1).analysis, 'total_calories': 700});
      await tester.tap(find.byKey(const Key('undoLeftoverButton')));
      await tester.pumpAndSettle();

      expect(f.dao.byId(1).analysis['total_calories'], 700);
      expect(find.textContaining('changed or deleted'), findsOneWidget);
    });

    // Design R6a: the undo writes compare-and-set against the text it
    // re-read, so a write landing between its read and its write (a
    // restaurant lookup, a chat fix) is never undone along with it.
    testWidgets('a write racing the undo wins; the undo says it left the '
        'meal alone', (tester) async {
      final f = setUpFlow();
      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: f.services)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();

      f.dao.beforeCompareAndSet = (id) async {
        final snap = (await f.dao.mealSnapshot(id))!;
        expect(
            await f.dao.updateMealAnalysisIfUnchanged(id,
                expectedRaw: snap.rawAnalysis,
                analysis: {...snap.meal.analysis, 'note': 'landed in between'}),
            isTrue);
      };
      await tester.tap(find.byKey(const Key('undoLeftoverButton')));
      await tester.pumpAndSettle();

      final meal = f.dao.byId(1);
      expect(meal.analysis['note'], 'landed in between');
      expect(meal.analysis['total_calories'], 665,
          reason: 'still the deduction: the undo did not write');
      expect(find.textContaining('changed or deleted'), findsOneWidget);
    });

    // h3-life review: Back while the undo is written popped the screen,
    // which stays mounted for its exit transition, and Edit meal then
    // opened over the screen below; a meal saved there popped back to the
    // disposed screen, so the screen below never reloaded for it.
    testWidgets('Back while the undo is written: the undo lands, the photo is '
        'not sent again, and nothing opens over the screen below',
        (tester) async {
      final f = setUpFlow();
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('openAddPhoto'),
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => AddPhotoScreen(services: f.services))),
                child: const Text('home'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.byKey(const Key('openAddPhoto')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();
      expect(find.text('Leftovers deducted'), findsOneWidget);

      final gate = Completer<void>();
      f.dao.beforeCompareAndSet = (_) => gate.future;
      await tester.tap(find.byKey(const Key('undoLeftoverButton')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // dialog gone
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(AddPhotoScreen), findsOneWidget,
          reason: 'premise: popped, still mounted for its exit transition');

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(find.byType(MealEditorScreen), findsNothing,
          reason: 'no editor over the screen the user went back to');
      expect(f.model.shown, [1]);
      expect(find.byKey(const Key('mealResultSheet')), findsNothing);
      expect(find.byKey(const Key('openAddPhoto')), findsOneWidget);
      expect(f.dao.byId(1).analysis['total_calories'], 965,
          reason: 'the undo the user asked for still lands');
    });

    // h4-flows2: that Back completes the push at once, so openAddFlow's
    // onChanged reloaded Today then, before the undo landed, and nothing
    // reloaded it after: Today kept the cut total until its next reload.
    // The undo that lands after the flow was left now calls onChanged once
    // more; still nothing is shown over the screen the user went back to.
    testWidgets('Back while the undo is written: Today reloads once it lands',
        (tester) async {
      final f = setUpFlow();
      final reloads = <Object?>[];
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('openAdd'),
                onPressed: () => openAddFlow(context, f.services,
                    onChanged: () async => reloads
                        .add(f.dao.byId(1).analysis['total_calories'])),
                child: const Text('home'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.byKey(const Key('openAdd')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addFromPhotos')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();
      expect(find.text('Leftovers deducted'), findsOneWidget);

      final gate = Completer<void>();
      f.dao.beforeCompareAndSet = (_) => gate.future;
      await tester.tap(find.byKey(const Key('undoLeftoverButton')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // dialog gone
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(reloads, [665],
          reason: 'premise: Today reloaded at Back, before the undo landed');

      gate.complete();
      await tester.pumpAndSettle();
      expect(f.dao.byId(1).analysis['total_calories'], 965);
      expect(reloads, [665, 965],
          reason: 'Today reloads once the undo has landed');
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'nothing is said over the screen the user went back to');
      expect(find.byKey(const Key('openAdd')), findsOneWidget);
    });

    testWidgets('no undo offer on an ordinary save', (tester) async {
      final services = makeServices(
          picker: FakePicker()..photos = [_photo('a0')],
          processPhoto: (photo) async =>
              const PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: ok'));
      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: services)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();
      expect(find.text('Meal logged'), findsOneWidget);
      expect(find.byKey(const Key('undoLeftoverButton')), findsNothing);
    });
  });

  // The log can count a file as the meal of another one (a copy of it that
  // was shared, the photo before an edit in Photos). The dialog had only OK,
  // so a second serving that was taken for the first could not be logged.
  group('"Already logged"', () {
    /// Taps the photo. The pipeline's answers, one a time: "already logged"
    /// for [reason], then a saved meal.
    Future<List<IntakePhoto>> tapPhoto(WidgetTester tester, String? reason,
        {FakeSettings? settings}) async {
      final processed = <IntakePhoto>[];
      await tester.pumpWidget(MaterialApp(
          home: AddPhotoScreen(
              services: makeServices(
                  picker: FakePicker()..photos = [_photo('a0')],
                  settings: settings,
                  processPhoto: (photo) async {
                    processed.add(photo);
                    return processed.length == 1
                        ? PhotoOutcome(PhotoOutcomeKind.alreadyTracked,
                            'This photo was already logged.',
                            reason: reason)
                        : const PhotoOutcome(
                            PhotoOutcomeKind.saved, 'Meal logged: ok');
                  }))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();
      expect(find.text('Already logged'), findsOneWidget);
      return processed;
    }

    testWidgets('by the meal of another file: the photo can be logged as a '
        'meal of its own', (tester) async {
      final processed = await tapPhoto(tester, otherFileReason);
      expect(processed.single.separateMeal, isFalse);
      await tester.tap(find.text('Log as a separate meal'));
      await tester.pumpAndSettle();
      expect(processed, hasLength(2));
      expect(processed.last.assetId, 'a0');
      expect((processed.last.separateMeal, processed.last.deliberate),
          (true, true));
      expect(find.text('Meal logged'), findsOneWidget);
    });

    testWidgets('and is not sent before the user agreed to the AI service',
        (tester) async {
      final settings = FakeSettings()..apiKey = 'test-key';
      final processed =
          await tapPhoto(tester, otherFileReason, settings: settings);
      settings.aiConsent = {};
      await tester.tap(find.byKey(const Key('logSeparatelyButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('aiConsentDialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('aiConsentNotNow')));
      await tester.pumpAndSettle();
      expect(processed, hasLength(1));
    });

    testWidgets('by its own meal: only OK', (tester) async {
      await tapPhoto(tester, null);
      expect(find.byKey(const Key('logSeparatelyButton')), findsNothing);
      expect(find.byType(TextButton), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
    });
  });

  group('a limited ("selected photos") grant (2026-10-09)', () {
    // The grid showed only the photos picked in that one system dialog,
    // with nothing saying others exist — a meal shot later never appeared
    // and the screen offered no way to grant the rest.
    testWidgets('says so above the grid, with a way to system settings',
        (tester) async {
      var opened = 0;
      final services = makeServices(
          picker: FakePicker()..photos = [_photo('a0')],
          photoLibrary: _AccessLibrary(full: false),
          openSystemSettings: () async => opened++);
      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: services)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('addPhotosLimited')), findsOneWidget);
      expect(find.textContaining('Only the photos you allowed'),
          findsOneWidget);
      expect(find.byKey(const Key('recentPhoto0')), findsOneWidget,
          reason: 'the allowed photos stay pickable');
      await tester.tap(find.byKey(const Key('addPhotosLimitedSettings')));
      await tester.pumpAndSettle();
      expect(opened, 1);
    });

    testWidgets('nothing selected is not "no recent photos"', (tester) async {
      final services = makeServices(
          picker: FakePicker()..photos = const [],
          photoLibrary: _AccessLibrary(full: false),
          openSystemSettings: () async {});
      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: services)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('addPhotosLimited')), findsOneWidget);
      expect(find.text('No recent photos found.'), findsNothing);
    });

    testWidgets('full access shows no note', (tester) async {
      final services = makeServices(
          picker: FakePicker()..photos = [_photo('a0')],
          photoLibrary: _AccessLibrary(full: true),
          openSystemSettings: () async {});
      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: services)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('addPhotosLimited')), findsNothing);
      expect(find.byKey(const Key('scaleReferenceTip')), findsOneWidget);
    });

    testWidgets('no settings opener: the note still shows, without a dead '
        'button', (tester) async {
      final services = makeServices(
          picker: FakePicker()..photos = [_photo('a0')],
          photoLibrary: _AccessLibrary(full: false));
      await tester.pumpWidget(
          MaterialApp(home: AddPhotoScreen(services: services)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('addPhotosLimited')), findsOneWidget);
      expect(find.byKey(const Key('addPhotosLimitedSettings')), findsNothing);
    });
  });

  // VoiceOver/TalkBack read the grid as thirty identical unlabeled
  // 'image's, so a blind user could not find the photo of a given meal,
  // and the wait for a picked photo was silent (a11y find 2026-10-08).
  group('screen reader', () {
    Future<FakePicker> pumpGrid(WidgetTester tester,
        {Locale? locale, Future<PhotoOutcome> Function(IntakePhoto)? process}) async {
      final picker = FakePicker()
        ..photos = [
          for (var i = 0; i < 3; i++)
            IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a$i',
                'a$i.jpg',
                capturedAt: DateTime(2026, 7, 30, 12 + i, 5)),
        ];
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates:
              locale == null ? null : AppLocalizations.localizationsDelegates,
          supportedLocales: locale == null
              ? const [Locale('en', 'US')]
              : AppLocalizations.supportedLocales,
          home: AddPhotoScreen(
              clock: () => DateTime(2026, 8, 1, 9),
              services: makeServices(
                  picker: picker,
                  processPhoto: process ??
                      (_) async =>
                          const PhotoOutcome(PhotoOutcomeKind.saved, 'ok')))));
      await tester.pumpAndSettle();
      return picker;
    }

    testWidgets('zh: each cell names its position and shot time, and that '
        'labeled node is the one a double-tap picks', (tester) async {
      final handle = tester.ensureSemantics();
      final picker = await pumpGrid(tester, locale: const Locale('zh'));

      final second = find.semantics.byLabel('第 2/3 张照片，7月30日周四 13:05');
      expect(second, findsOne);
      expect(second.evaluate().single,
          isSemantics(isImage: true, hasTapAction: true));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      tester.semantics.tap(second);
      await tester.pumpAndSettle();
      expect(picker.loadedOriginals, ['a1'],
          reason: 'the label sits on the tappable node, not beside it');
      handle.dispose();
    });

    testWidgets('en: the same label in English', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpGrid(tester);
      expect(find.semantics.byLabel('Photo 1 of 3, Thursday, Jul 30 12:05 PM'),
          findsOne);
      expect(find.semantics.byLabel('Photo 3 of 3, Thursday, Jul 30 2:05 PM'),
          findsOne);
      handle.dispose();
    });

    testWidgets('the wait for a photo is a live region', (tester) async {
      final handle = tester.ensureSemantics();
      final gate = Completer<PhotoOutcome>();
      await pumpGrid(tester, process: (_) => gate.future);
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pump();

      expect(
          tester.getSemantics(find.byKey(const Key('photoAnalyzingText'))),
          isSemantics(
              label: 'Analyzing the photo you picked\n'
                  'Tap more photos if you like, or go back. The result is '
                  'shown when it is ready.',
              isLiveRegion: true));
      gate.complete(const PhotoOutcome(PhotoOutcomeKind.saved, 'ok'));
      await tester.pumpAndSettle();
      handle.dispose();
    });
  });
}

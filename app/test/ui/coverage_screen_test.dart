// Coverage screen flow: run check → summary; "Log all" pushes each missing
// photo through the injected pipeline callback and re-audits.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Tristate;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/core/server_transport.dart'
    show serverCertificateMessage, serverNotHttpsMessage;
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/analyzer/api_key_chars.dart';
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/coverage_screen.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsAction, SemanticsNode;
import 'package:flutter_test/flutter_test.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary, bytesOf;
import 'fakes.dart';

/// The row of the photo with library id [id].
Finder _photo(String id) => find.byKey(ValueKey('coveragePhoto_$id'));

Future<String> testHash(List<int> bytes) async => 'h${bytes.first}';

/// The AI consent is test/ui/ai_consent_test.dart's subject; here every
/// bulk action is allowed.
Future<bool> _allowed(BuildContext _) async => true;

/// Photo 1 is a plate; photo 2 is what was left of it, which only a request
/// that shows the plate's meal can say.
class _PlateAndRemains extends FakeAnalyzer {
  /// How many meals of the day each request showed.
  final shownMeals = <int>[];

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    final shown = recentMeals?.length ?? 0;
    shownMeals.add(shown);
    final Map<String, dynamic> analysis;
    if (originalBytes.first == 1) {
      analysis = {
        'is_food': true,
        'meal_description': 'Fried rice and wings',
        'total_calories': 1000,
        'food_items': [
          {'name': 'Fried rice', 'estimated_calories': 600},
          {'name': 'Chicken wings', 'estimated_calories': 400},
        ],
      };
    } else if (shown > 0) {
      analysis = {
        'is_food': true,
        'leftover_of': 0,
        'confidence': 0.9,
        'items': [
          {'name': 'Fried rice', 'left_fraction': 0.5},
          {'name': 'Chicken wings', 'left_fraction': 0.0},
        ],
      };
    } else {
      analysis = {
        'is_food': true,
        'meal_description': 'Fried rice',
        'total_calories': 300,
        'food_items': [
          {'name': 'Fried rice', 'estimated_calories': 300},
        ],
      };
    }
    return AnalysisOutcome(
        analysis: analysis, isFood: true, wall: Duration.zero);
  }
}

void main() {
  late FakePhotoLibrary library;
  late FakeDao dao;
  late CoverageAuditor auditor;
  final processed = <IntakePhoto>[];

  setUp(() {
    library = FakePhotoLibrary();
    dao = FakeDao();
    processed.clear();
    auditor = CoverageAuditor(
        library: library,
        dao: dao,
        hasher: testHash,
        clock: () => DateTime(2026, 7, 26, 12, 0));
  });

  Widget host({int days = 2, Future<void>? processing, Locale? locale}) =>
      MaterialApp(
        locale: locale,
        localizationsDelegates:
            locale == null ? null : AppLocalizations.localizationsDelegates,
        supportedLocales: locale == null
            ? const [Locale('en', 'US')]
            : AppLocalizations.supportedLocales,
        home: CoverageScreen(
          auditor: auditor,
          processPhoto: (photo) async {
            processed.add(photo);
            // A test that looks at the screen mid-run holds it here.
            await processing;
            // Simulate the pipeline logging it: ledger gains the hash.
            dao.ledger[await testHash(photo.bytes)] = IngestionStatus.saved;
            return const PhotoOutcome(PhotoOutcomeKind.saved, 'ok');
          },
          requestPhotoPermission: () async => true,
          initialLookbackDays: days,
          ensureConsent: _allowed,
          library: library,
        ),
      );

  testWidgets('run check → summary; log all → processed and re-audited',
      (tester) async {
    library.assets = [
      FakeAsset('a1', 'IMG_1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
      FakeAsset('a2', 'IMG_2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
    ];
    dao.ledger['h1'] = IngestionStatus.saved;

    await tester.pumpWidget(host());
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('coverageSummary')), findsOneWidget);
    expect(find.textContaining('1 never scanned'), findsOneWidget);
    expect(_photo('a2'), findsOneWidget);

    await tester.tap(find.byKey(const Key('logAllMissing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();

    expect(processed, hasLength(1));
    expect(processed.single.assetId, 'a2');
    expect(processed.single.deliberate, isTrue);
    // Re-audit after acting: now fully covered.
    expect(find.textContaining('accounted for'), findsOneWidget);
    expect(find.byKey(const Key('logAllMissing')), findsNothing);
  });

  // The library lists its photos newest first. A photo of leftovers can
  // only be matched to a meal that is already logged, so each bulk button
  // works through its photos in the order they were taken, as the scans
  // do; the list on screen stays as the library gave it.
  for (final (button, before) in const [
    ('logAllMissing', null),
    ('retryAllFailed', IngestionStatus.failed),
    ('reanalyzeAllSkipped', IngestionStatus.skipped),
  ]) {
    testWidgets('$button works oldest first, the list newest first',
        (tester) async {
      library.assets = [
        FakeAsset('a3', 'IMG_3.jpg', DateTime(2026, 7, 26, 9), bytesOf(3)),
        FakeAsset('a2', 'IMG_2.jpg', DateTime(2026, 7, 26, 8, 40), bytesOf(2)),
        FakeAsset('a1', 'IMG_1.jpg', DateTime(2026, 7, 25, 19), bytesOf(1)),
      ];
      if (before != null) {
        for (final h in ['h1', 'h2', 'h3']) {
          dao.ledger[h] = before;
        }
      }
      await tester.pumpWidget(host());
      await tester.tap(find.byKey(const Key('runCoverageCheck')));
      await tester.pumpAndSettle();
      final rows = [
        for (final id in ['a3', 'a2', 'a1'])
          tester.getTopLeft(_photo(id)).dy,
      ];
      expect(rows, orderedEquals([...rows]..sort()));

      await tester.ensureVisible(find.byKey(Key(button)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(button)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmBulkAction')));
      await tester.pumpAndSettle();
      expect([for (final p in processed) p.assetId], ['a1', 'a2', 'a3']);
    });
  }

  // The same on the real pipeline: Log all over a plate and what was left
  // of it. Checked newest first, the remains came before their meal and
  // were logged as a meal of their own.
  testWidgets('Log all takes leftovers off their meal', (tester) async {
    library.assets = [
      FakeAsset('left', 'IMG_2.jpg', DateTime(2026, 7, 26, 9, 40), bytesOf(2)),
      FakeAsset('plate', 'IMG_1.jpg', DateTime(2026, 7, 26, 9), bytesOf(1)),
    ];
    final model = _PlateAndRemains();
    final pipeline = PhotoPipeline(
        dao: dao,
        analyzer: model,
        hasher: testHash,
        thumbnailer: (_) async => null);
    await tester.pumpWidget(MaterialApp(
        home: CoverageScreen(
      auditor: auditor,
      processPhoto: pipeline.process,
      requestPhotoPermission: () async => true,
      initialLookbackDays: 2,
      ensureConsent: _allowed,
      library: library,
    )));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('logAllMissing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();
    expect(model.shownMeals, [0, 1],
        reason: 'the plate first, then the remains with the plate\'s meal');
    expect(dao.meals, hasLength(1));
    expect(dao.meals.single.analysis['total_calories'], 700);
    expect(find.textContaining('accounted for'), findsOneWidget);
  });

  // When a photo was taken was '2026-07-26 08:05', built by hand: raw
  // ISO, and 24-hour on a 12-hour English phone. It is the app's short
  // date and its clock now (AppFormats): 'Jul 26 8:05 AM', '7月26日 08:05'
  // (the year only when it is not this year). And it is the row's name:
  // 'IMG_4812.HEIC' told nobody which photo it was.
  for (final (lang, taken) in [
    ('en', RegExp(r'^Jul 26(, 2026)? 8:05 AM$')),
    ('zh', RegExp(r'^(2026年)?7月26日 08:05$')),
  ]) {
    testWidgets('$lang, 12-hour phone: a photo row says when it was taken '
        "in the app's date and clock", (tester) async {
      addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
      library.assets = [
        FakeAsset('a2', 'IMG_2.jpg', DateTime(2026, 7, 26, 8, 5), bytesOf(2)),
      ];
      await tester.pumpWidget(host(locale: Locale(lang)));
      await tester.tap(find.byKey(const Key('runCoverageCheck')));
      await tester.pumpAndSettle();
      final tile = tester.widget<ListTile>(find.descendant(
          of: _photo('a2'), matching: find.byType(ListTile)));
      final title = tile.title! as Text;
      // As it is read: Chinese draws it with its date held together.
      expect(title.data ?? title.textSpan!.toPlainText(), matches(taken));
      expect(find.textContaining('IMG_2'), findsNothing);
    });
  }

  // Run 7 (L6): '1 photos checked', 'All 1 photos' and 'last 2 day(s)'.
  testWidgets('the English counts are singular for one photo and one day',
      (tester) async {
    library.assets = [
      FakeAsset('a2', 'IMG_2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
    ];
    await tester.pumpWidget(host());
    expect(find.textContaining('of the last 2 days against your log'),
        findsOneWidget);
    expect(find.textContaining('day(s)'), findsNothing);
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    expect(find.text('1 photo checked — 1 never scanned.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('logAllMissing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();
    expect(find.text('The 1 photo is accounted for.'), findsOneWidget);

    final l = lookupAppLocalizations(const Locale('en'));
    expect(l.covIntro(1), startsWith('Checks every photo of the last day '));
    expect(l.covAllAccounted(0), 'No photos to check in this window.');
    expect(l.covAllAccounted(3), 'All 3 photos are accounted for.');
    expect(l.covSummary(4, 2), '4 photos checked — 2 never scanned.');
    final zh = lookupAppLocalizations(const Locale('zh'));
    expect(zh.covSummary(1, 1), '已检查 1 张 —— 1 张从未扫描。');
    // Checked, not logged: a photo of something else is accounted for too.
    expect(zh.covAllAccounted(0), '这段时间内没有需要检查的照片。');
    expect(zh.covAllAccounted(1), '这张照片检查过了，没有遗漏。');
    expect(zh.covAllAccounted(3), '全部 3 张照片都检查过了，没有遗漏。');
  });

  testWidgets('a quota-paused bulk action is REFUSED, tombstones survive',
      (tester) async {
    // Without the gate this ran to "completion" in seconds with zero model
    // calls and DELETED every 'skipped' row (reserve reclaims → release
    // deletes), turning 21 known-not-food photos into "never scanned".
    library.assets = [
      FakeAsset('a9', 'Screenshot.jpg', DateTime(2026, 7, 26, 8), bytesOf(9)),
    ];
    dao.ledger['h9'] = IngestionStatus.skipped;
    await tester.pumpWidget(MaterialApp(
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          processed.add(photo);
          return const PhotoOutcome(PhotoOutcomeKind.saved, 'ok');
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
        canAnalyze: () => false, // quota latch armed / no key
        library: library,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reanalyzeAllSkipped')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('confirmBulkAction')), findsNothing);
    expect(find.textContaining("The AI can't be used right now"),
        findsOneWidget);
    expect(processed, isEmpty);
    expect(dao.ledger['h9'], IngestionStatus.skipped,
        reason: 'the tombstone must survive a refused run');
  });

  testWidgets('quota latch arming MID-RUN stops the batch; later tombstones '
      'survive', (tester) async {
    // The 9dfd509 gate checked canAnalyze ONCE, before the loop — a bool
    // captured when the screen was pushed. But the latch arms mid-batch:
    // photo 1's daily-quota 429 sets the pause, and every photo pushed
    // after that is reserved (reclaiming its 'skipped' tombstone), makes
    // zero model calls, and is released — which DELETES the just-reclaimed
    // row. A probe run erased 4 of 5 tombstones that way. The fix is a live
    // re-check each iteration plus breaking on a retryable outcome.
    library.assets = [
      FakeAsset('b1', 'S1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
      FakeAsset('b2', 'S2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
      FakeAsset('b3', 'S3.jpg', DateTime(2026, 7, 26, 10), bytesOf(3)),
    ];
    dao.ledger['h1'] = IngestionStatus.skipped;
    dao.ledger['h2'] = IngestionStatus.skipped;
    dao.ledger['h3'] = IngestionStatus.skipped;
    var paused = false;
    await tester.pumpWidget(MaterialApp(
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          processed.add(photo);
          // Photo 1 exhausts the daily quota: the analyzer arms the latch
          // and the pipeline releases the reservation — deleting the row
          // reserve had just flipped to 'processing'.
          paused = true;
          dao.ledger.remove(await testHash(photo.bytes));
          return const PhotoOutcome(
              PhotoOutcomeKind.failed, 'quota', retryable: true);
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
        canAnalyze: () => !paused, // LIVE read, true at confirm time
        library: library,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reanalyzeAllSkipped')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();

    expect(processed, hasLength(1),
        reason: 'photos 2 and 3 must never be reserved-and-released');
    expect(dao.ledger['h2'], IngestionStatus.skipped,
        reason: 'tombstone 2 survives the aborted run');
    expect(dao.ledger['h3'], IngestionStatus.skipped,
        reason: 'tombstone 3 survives the aborted run');
    expect(find.textContaining('stopped after 1 of 3'), findsOneWidget);
    expect(find.textContaining('not touched'), findsOneWidget);
  });

  // A retryable failure that is NOT a quota/key problem — on the Claude Plan
  // usually an unreachable or busy server — used to end in covStopped,
  // which blamed "quota pause or missing key" and sent the owner to check a
  // key that was fine. The stop now names the failure that caused it.
  testWidgets('a rejected key stops the bulk run after ONE photo too',
      (tester) async {
    // Permanent for a deliberate photo, so the retryable stop missed it:
    // a Retry-all uploaded every photo for the same 服务拒绝了 API Key.
    library.assets = [
      FakeAsset('r1', 'R1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
      FakeAsset('r2', 'R2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
    ];
    dao.ledger['h1'] = IngestionStatus.skipped;
    dao.ledger['h2'] = IngestionStatus.skipped;
    await tester.pumpWidget(MaterialApp(
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          processed.add(photo);
          return const PhotoOutcome(PhotoOutcomeKind.failed,
              'The provider rejected the API key. Check Settings.',
              errorKind: AnalysisErrorKind.rejectedKey);
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
        library: library,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reanalyzeAllSkipped')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();
    expect(processed, hasLength(1));
    expect(find.textContaining('stopped after 1 of 2'), findsOneWidget);
  });

  testWidgets('a model the provider does not have stops it after ONE photo',
      (tester) async {
    library.assets = [
      FakeAsset('m1', 'M1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
      FakeAsset('m2', 'M2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
    ];
    dao.ledger['h1'] = IngestionStatus.skipped;
    dao.ledger['h2'] = IngestionStatus.skipped;
    await tester.pumpWidget(MaterialApp(
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          processed.add(photo);
          return const PhotoOutcome(PhotoOutcomeKind.failed,
              'Qwen model not found — check the model name in Settings.',
              errorKind: AnalysisErrorKind.badModel);
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
        library: library,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reanalyzeAllSkipped')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();
    expect(processed, hasLength(1));
    expect(find.textContaining('stopped after 1 of 2'), findsOneWidget);
  });

  // Google refuses every photo of a project alike, and the pause that stops
  // the automatic scan lets photos the user asks for through.
  testWidgets('a project that may not use the API stops Retry all after ONE '
      'photo, and says what to do', (tester) async {
    const refused = 'Gemini does not let this project use the API: verify it '
        'or turn on billing in Google AI Studio.';
    library.assets = [
      FakeAsset('g1', 'G1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
      FakeAsset('g2', 'G2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
      FakeAsset('g3', 'G3.jpg', DateTime(2026, 7, 26, 10), bytesOf(3)),
    ];
    dao.ledger['h1'] = IngestionStatus.failed;
    dao.ledger['h2'] = IngestionStatus.failed;
    dao.ledger['h3'] = IngestionStatus.failed;
    await tester.pumpWidget(MaterialApp(
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          processed.add(photo);
          return const PhotoOutcome(PhotoOutcomeKind.failed, refused,
              errorKind: AnalysisErrorKind.accountBlocked, detail: refused);
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
        library: library,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('retryAllFailed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();
    expect(processed, hasLength(1));
    expect(find.textContaining('stopped after 1 of 3'), findsOneWidget);
    final en = lookupAppLocalizations(const Locale('en'));
    expect(find.textContaining(en.errProjectBlocked), findsOneWidget);
  });

  // A key with a character no request can carry is refused on the phone
  // for every photo alike, and for good for a deliberate one, as a key the
  // provider rejects is.
  testWidgets('a key that cannot be sent stops Retry all after ONE photo, '
      'and says what is wrong with it', (tester) async {
    final line =
        apiKeyUnsendableMessage('OpenAI', 'platform.openai.com/api-keys');
    library.assets = [
      FakeAsset('u1', 'U1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
      FakeAsset('u2', 'U2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
    ];
    dao.ledger['h1'] = IngestionStatus.failed;
    dao.ledger['h2'] = IngestionStatus.failed;
    await tester.pumpWidget(MaterialApp(
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          processed.add(photo);
          return PhotoOutcome(PhotoOutcomeKind.failed, line,
              errorKind: classifyAnalysisError(line), detail: line);
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
        library: library,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('retryAllFailed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();
    expect(processed, hasLength(1));
    expect(find.textContaining('stopped after 1 of 2'), findsOneWidget);
    final en = lookupAppLocalizations(const Locale('en'));
    expect(find.textContaining(en.errKeyUnsendable), findsOneWidget);
    expect(find.textContaining('rejected'), findsNothing);
  });

  // r171 C22: a dietary profile too long for the own server is refused
  // for every photo (413 profile_too_large) until it is shortened, and is
  // permanent for a deliberate photo, as a rejected key is: Retry all
  // uploaded every photo for the same refusal.
  testWidgets('a profile too long for the own server stops Retry all after '
      'ONE photo, and says to shorten it', (tester) async {
    const tooLong = 'Your dietary profile is too long for your server: '
        'shorten it in Settings › Dietary Profile, then retry the photo.';
    library.assets = [
      FakeAsset('p1', 'P1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
      FakeAsset('p2', 'P2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
      FakeAsset('p3', 'P3.jpg', DateTime(2026, 7, 26, 10), bytesOf(3)),
    ];
    dao.ledger['h1'] = IngestionStatus.failed;
    dao.ledger['h2'] = IngestionStatus.failed;
    dao.ledger['h3'] = IngestionStatus.failed;
    await tester.pumpWidget(MaterialApp(
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          processed.add(photo);
          return const PhotoOutcome(PhotoOutcomeKind.failed, tooLong,
              errorKind: AnalysisErrorKind.profileTooLong, detail: tooLong);
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
        library: library,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('retryAllFailed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();
    expect(processed, hasLength(1), reason: 'was 3: one upload per photo');
    expect(find.textContaining('stopped after 1 of 3'), findsOneWidget);
    final en = lookupAppLocalizations(const Locale('en'));
    expect(find.textContaining(en.errProfileTooLong), findsOneWidget);
  });

  /// The line on the page that says why the last run stopped.
  Finder stopNote() => find.byKey(const Key('coverageStopped'));
  String stopNoteText(WidgetTester tester) {
    final note = tester.widget<Text>(
        find.descendant(of: stopNote(), matching: find.byType(Text)));
    // In Chinese a span that keeps '3 张' on one line (unit_text.dart).
    return note.data ?? note.textSpan!.toPlainText();
  }

  Future<void> stopOnNetworkFailure(WidgetTester tester, Locale locale) async {
    library.assets = [
      FakeAsset('n1', 'N1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
      FakeAsset('n2', 'N2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
    ];
    dao.ledger['h1'] = IngestionStatus.skipped;
    dao.ledger['h2'] = IngestionStatus.skipped;
    await tester.pumpWidget(MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          processed.add(photo);
          return const PhotoOutcome(PhotoOutcomeKind.failed, 'offline',
              retryable: true, errorKind: AnalysisErrorKind.network);
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
        library: library,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reanalyzeAllSkipped')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();
  }

  testWidgets('a network stop names the network, not a missing key',
      (tester) async {
    await stopOnNetworkFailure(tester, const Locale('en'));
    final en = lookupAppLocalizations(const Locale('en'));
    expect(processed, hasLength(1), reason: 'still stops after one photo');
    expect(find.textContaining('stopped after 1 of 2'), findsOneWidget);
    expect(find.textContaining(en.errNetwork), findsOneWidget);
    expect(find.textContaining('not touched'), findsOneWidget);
    expect(find.textContaining('missing key'), findsNothing);
  });

  // It was a snackbar: up to 52 words, gone after four seconds, over a page
  // that shows only counts.
  testWidgets('why a run stopped stays on the page until the next Run check, '
      'and is read out as it appears', (tester) async {
    final handle = tester.ensureSemantics();
    await stopOnNetworkFailure(tester, const Locale('en'));
    expect(stopNoteText(tester), contains('stopped after 1 of 2'));
    expect(find.byType(SnackBar), findsNothing, reason: 'said once');
    expect(
        tester.getSemantics(stopNote()).flagsCollection.isLiveRegion, isTrue);
    await tester.pump(const Duration(minutes: 2));
    expect(stopNote(), findsOneWidget);
    // The counts of the check that followed the run are below it.
    expect(
        tester.getRect(find.byKey(const Key('coverageSummary'))).top,
        greaterThanOrEqualTo(tester.getRect(stopNote()).bottom));

    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    expect(stopNote(), findsNothing);
    handle.dispose();
  });

  testWidgets('why a run stopped goes when the next run starts, which may '
      'end well', (tester) async {
    library.assets = [
      FakeAsset('r1', 'R1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
      FakeAsset('r2', 'R2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
    ];
    final second = Completer<void>();
    var offline = true;
    await tester.pumpWidget(MaterialApp(
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          processed.add(photo);
          if (offline) {
            return const PhotoOutcome(PhotoOutcomeKind.failed, 'offline',
                retryable: true, errorKind: AnalysisErrorKind.network);
          }
          await second.future;
          dao.ledger[await testHash(photo.bytes)] = IngestionStatus.saved;
          return const PhotoOutcome(PhotoOutcomeKind.saved, 'ok');
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
        library: library,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    Future<void> logAll() async {
      await tester.tap(find.byKey(const Key('logAllMissing')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmBulkAction')));
      await tester.pumpAndSettle();
    }

    await logAll();
    expect(stopNoteText(tester), contains('stopped after 1 of 2'));

    offline = false;
    await logAll();
    expect(processed, hasLength(2), reason: 'the first photo is on its way');
    expect(stopNote(), findsNothing);
    second.complete();
    await tester.pumpAndSettle();
    expect(processed, hasLength(3));
    expect(stopNote(), findsNothing);
    expect(find.widgetWithText(SnackBar, 'Logging done (2 photos).'),
        findsOneWidget);
  });

  // "You can leave this screen; the work continues" is what the question
  // before a run says.
  group('the user left the page during a run', () {
    /// Log all on three photos from a page pushed over a home page, left
    /// with Back while the first one is analyzed; [outcomes] end them.
    Future<void> leaveDuringRun(
        WidgetTester tester, List<PhotoOutcome> outcomes,
        {Locale locale = const Locale('en')}) async {
      library.assets = [
        for (var i = 1; i <= outcomes.length; i++)
          FakeAsset('v$i', 'V$i.jpg', DateTime(2026, 7, 26, 7 + i), bytesOf(i)),
      ];
      final first = Completer<void>();
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('home'),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => CoverageScreen(
                  auditor: auditor,
                  processPhoto: (photo) async {
                    processed.add(photo);
                    await first.future;
                    return outcomes[processed.length - 1];
                  },
                  requestPhotoPermission: () async => true,
                  initialLookbackDays: 2,
                  watcherOn: () => false,
                  ensureConsent: _allowed,
                  library: library,
                ),
              )),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('home'));
      await tester.pumpAndSettle();
      for (final key in const ['runCoverageCheck', 'logAllMissing']) {
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }
      if (locale.languageCode == 'en') {
        expect(
            find.textContaining('You can leave this screen'), findsOneWidget);
      }
      await tester.tap(find.byKey(const Key('confirmBulkAction')));
      await tester.pumpAndSettle();
      expect(processed, hasLength(1));
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(CoverageScreen), findsNothing);
      first.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    const saved = PhotoOutcome(PhotoOutcomeKind.saved, 'ok');
    const offline = PhotoOutcome(PhotoOutcomeKind.failed, 'offline',
        retryable: true, errorKind: AnalysisErrorKind.network);
    const unreadable = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
        errorKind: AnalysisErrorKind.badPhoto);

    testWidgets('and it stopped: said over the page behind, for as long as '
        'it takes to read', (tester) async {
      await leaveDuringRun(tester, const [offline, saved, saved]);
      // The page's name first: "this" is that page.
      const line = 'Photo Coverage: Logging stopped after 1 of 3 (network or '
          'service issue). Watch Camera Roll is off, so nothing is retried '
          'automatically — run this again later.';
      expect(find.widgetWithText(SnackBar, line), findsOneWidget);
      expect(processed, hasLength(1));
      // Its time starts when it is in place, in the first of these frames.
      Future<void> seconds(int n) async {
        for (var i = 0; i < n; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }

      await seconds(6);
      expect(find.text(line), findsOneWidget, reason: '26 words, 6.5 s');
      await seconds(4);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('and a photo failed: how many is said', (tester) async {
      await leaveDuringRun(tester, const [unreadable, saved, saved]);
      expect(processed, hasLength(3));
      expect(
          find.widgetWithText(
              SnackBar,
              'Photo Coverage: Logging done — 1 of 3 could not be processed '
              '(kept in the Failed earlier list for retry).'),
          findsOneWidget);
    });

    testWidgets('in Chinese the page is named too', (tester) async {
      await leaveDuringRun(tester, const [offline, saved],
          locale: const Locale('zh'));
      final l = lookupAppLocalizations(const Locale('zh'));
      final line =
          l.covStoppedNoRetry(l.covProgLogging, 1, 2, l.reasonNetwork);
      expect(find.widgetWithText(SnackBar, '照片覆盖检查：$line'),
          findsOneWidget);
    });

    testWidgets('and it finished: nothing more is said', (tester) async {
      await leaveDuringRun(tester, const [saved, saved, saved]);
      expect(processed, hasLength(3));
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  testWidgets('the Chinese network stop names the network, not 额度/Key',
      (tester) async {
    await stopOnNetworkFailure(tester, const Locale('zh'));
    final zh = lookupAppLocalizations(const Locale('zh'));
    expect(find.textContaining(zh.errNetwork), findsOneWidget);
    expect(find.textContaining('到第 1 张时停止了（共 2 张）'), findsOneWidget);
    expect(find.textContaining('缺少 Key'), findsNothing);
  });

  // "The photo is kept and retried later" is Watch Camera Roll's doing: its
  // scans offer a released photo again. With it off nothing does, not the
  // photo that stopped the run nor the ones after it.
  group('a stop with Watch Camera Roll off', () {
    /// Photo Coverage opened from Settings, as the user opens it: Log all
    /// on [photos] photos, the first ending as [outcome]. What it says.
    Future<String> stopFromSettings(WidgetTester tester,
        {required bool watching,
        PhotoOutcome outcome = const PhotoOutcome(
            PhotoOutcomeKind.failed, 'offline',
            retryable: true, errorKind: AnalysisErrorKind.network),
        int photos = 3,
        String lang = 'en'}) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      library.assets = [
        for (var i = 1; i <= photos; i++)
          FakeAsset('w$i', 'W$i.jpg', DateTime(2026, 7, 26, 7 + i), bytesOf(i)),
      ];
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        locale: Locale(lang),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SettingsScreen(
            settings: FakeSettings(
                apiKey: 'k',
                watcherEnabled: watching,
                watcherDisclosureSeen: true),
            analyzer: FakeAnalyzer(),
            dao: dao,
            photoIntake: FakeIntake(),
            requestPhotoPermission: () async => true,
            coverage: auditor,
            photoLibrary: library,
            processPhoto: (photo) async {
              processed.add(photo);
              return outcome;
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();
      for (final key in const [
        Key('coverageCheckTile'),
        Key('runCoverageCheck'),
        Key('logAllMissing'),
        Key('confirmBulkAction'),
      ]) {
        await tester.tap(find.byKey(key));
        await tester.pumpAndSettle();
      }
      return stopNoteText(tester);
    }

    testWidgets('promises no retry and says to run it again', (tester) async {
      expect(
          await stopFromSettings(tester, watching: false),
          'Logging stopped after 1 of 3 (network or service issue). Watch '
          'Camera Roll is off, so nothing is retried automatically — run '
          'this again later.');
      expect(processed, hasLength(1));
      // Its last photo too: it was let go, and is never scanned again.
      expect(
          await stopFromSettings(tester, watching: false, photos: 1),
          'Logging stopped after 1 of 1 (network or service issue). Watch '
          'Camera Roll is off, so nothing is retried automatically — run '
          'this again later.');
    });

    testWidgets('says the same in Chinese', (tester) async {
      expect(
          await stopFromSettings(tester, watching: false, lang: 'zh'),
          '记录到第 1 张时停止了（共 3 张）：网络或服务问题。监控相册已关闭，'
          '不会自动重试，请稍后再试一次。');
    });

    // The own server's failed https handshake fails the same way on every
    // run until its cause is fixed. So the line keeps the likely causes it
    // has with the switch on, and never says to run this again "later".
    for (final (what, message, wordedOn, en, zh) in [
      (
        'a certificate that cannot be verified',
        serverCertificateMessage('chopstats.example'),
        (AppLocalizations l) => l.errServerCertificate,
        "the server's https certificate could not be verified (it may have "
            'expired or not be from an authority the phone trusts, or the '
            "phone's date may be wrong)",
        '服务器的 https 证书无法验证（可能已过期，或不是手机信任的机构签发的，'
            '也可能是手机的日期不对）',
      ),
      (
        'an answer that is not https',
        serverNotHttpsMessage('chopstats.example'),
        (AppLocalizations l) => l.errServerNotHttps,
        'no https answer came from the server (the address may lead to its '
            'http port, or a Wi-Fi sign-in page may be answering)',
        '服务器没有用 https 回应（地址可能指向了它的 http 端口，'
            '也可能是 Wi-Fi 登录页面在回应）',
      ),
    ]) {
      testWidgets('$what: the likely causes stay, and it says to run this '
          'again once that is fixed', (tester) async {
        Future<String> stop(
                {bool watching = false, int photos = 3, String lang = 'en'}) =>
            stopFromSettings(tester,
                watching: watching,
                photos: photos,
                lang: lang,
                outcome: PhotoOutcome(PhotoOutcomeKind.failed, message,
                    retryable: true,
                    errorKind: classifyAnalysisError(message),
                    detail: message));
        for (final photos in [3, 1]) {
          expect(
              await stop(photos: photos),
              'Logging stopped after 1 of $photos: $en. Watch Camera Roll is '
              'off, so nothing is retried automatically — run this again '
              'once that is fixed.');
          expect(await stop(photos: photos, lang: 'zh'),
              '记录到第 1 张时停止了（共 $photos 张）：$zh。监控相册已关闭，'
              '不会自动重试，请解决后再试一次。');
        }
        final l = lookupAppLocalizations(const Locale('en'));
        expect(await stop(watching: true),
            l.covStoppedBecause(l.covProgLogging, 1, 3, wordedOn(l), 2));
      });
    }

    testWidgets('while it is on, the promise stands', (tester) async {
      final en = lookupAppLocalizations(const Locale('en'));
      expect(await stopFromSettings(tester, watching: true),
          en.covStoppedBecause(en.covProgLogging, 1, 3, en.errNetwork, 2));
      expect(en.errNetwork, contains('kept and retried later'));
    });

    testWidgets('a reason that promises nothing keeps its own words: they '
        'name the fix', (tester) async {
      final en = lookupAppLocalizations(const Locale('en'));
      expect(
          await stopFromSettings(tester,
              watching: false,
              outcome: const PhotoOutcome(PhotoOutcomeKind.failed, 'no server',
                  retryable: true, errorKind: AnalysisErrorKind.noServerKey)),
          en.covStoppedBecause(en.covProgLogging, 1, 3, en.errNoServerKey, 2));
    });
  });

  testWidgets('cancelling the bulk confirmation spends nothing', (tester) async {
    library.assets = [
      FakeAsset('a2', 'IMG_2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
    ];
    await tester.pumpWidget(host());
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('logAllMissing')));
    await tester.pumpAndSettle();
    // 20 photos ≈ 8 minutes of AI requests: the user must be able to escape.
    expect(find.textContaining('1 AI request.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(processed, isEmpty);
  });

  testWidgets('denied permission shows the error and never scans',
      (tester) async {
    library.assets = [
      FakeAsset('a1', 'IMG_1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
    ];
    await tester.pumpWidget(MaterialApp(
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (p) async =>
            const PhotoOutcome(PhotoOutcomeKind.saved, 'ok'),
        requestPhotoPermission: () async => false,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('coverageError')), findsOneWidget);
    expect(find.byKey(const Key('coverageSummary')), findsNothing);
  });

  // L4, as Day detail (ui-5): a check that threw printed
  // covCheckFailed('$e'), sqflite's English text with the statement and
  // the photo's md5, in the Chinese UI too. One translated sentence now;
  // the raw error is for the debug log only, and Run check runs it again.
  for (final (lang, sentence) in const [
    ('en', "Couldn't check your photos. Try again."),
    ('zh', '没能检查照片，请再试一次。'),
  ]) {
    testWidgets('$lang: a check that fails says one translated sentence',
        (tester) async {
      final locked = _LockedDao();
      auditor = CoverageAuditor(
          library: library,
          dao: locked,
          hasher: testHash,
          clock: () => DateTime(2026, 7, 26, 12, 0));
      library.assets = [
        FakeAsset('a2', 'IMG_2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
      ];
      await tester.pumpWidget(host(locale: Locale(lang)));
      final logged = <String>[];
      final debugPrintBefore = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logged.add(message);
      };
      try {
        await tester.tap(find.byKey(const Key('runCoverageCheck')));
        await tester.pumpAndSettle();
      } finally {
        debugPrint = debugPrintBefore;
      }
      expect(tester.widget<Text>(find.byKey(const Key('coverageError'))).data,
          sentence);
      expect(find.textContaining('database is locked'), findsNothing,
          reason: 'the raw exception is for the debug log only');
      expect(find.textContaining('SELECT'), findsNothing);
      expect(logged.join('\n'), contains('database is locked'));

      locked.fail = false;
      await tester.tap(find.byKey(const Key('runCoverageCheck')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('coverageError')), findsNothing);
      expect(find.byKey(const Key('coverageSummary')), findsOneWidget);
    });
  }

  testWidgets('fully covered day shows the green summary with no actions',
      (tester) async {
    library.assets = [
      FakeAsset('a1', 'IMG_1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
    ];
    dao.ledger['h1'] = IngestionStatus.skipped;
    await tester.pumpWidget(host());
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    expect(find.textContaining('accounted for'), findsOneWidget);
    expect(find.byKey(const Key('logAllMissing')), findsNothing);
    expect(find.byKey(const Key('retryAllFailed')), findsNothing);
  });

  testWidgets('skipped photos can be RE-ANALYZED (improved rules revisit them)',
      (tester) async {
    // A 'skipped' tombstone is permanent for the automated path, so after the
    // prompt learned to accept takeout order screenshots (2026-07-27) the
    // only way to revisit them is a deliberate re-add.
    library.assets = [
      FakeAsset('a9', 'Screenshot_order.jpg', DateTime(2026, 7, 26, 8),
          bytesOf(9)),
    ];
    dao.ledger['h9'] = IngestionStatus.skipped;
    await tester.pumpWidget(host());
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reanalyzeAllSkipped')), findsOneWidget);

    await tester.tap(find.byKey(const Key('reanalyzeAllSkipped')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();
    expect(processed.single.assetId, 'a9');
    expect(processed.single.deliberate, isTrue,
        reason: 'only a deliberate re-add reclaims a skipped ledger row');
  });

  testWidgets('a leftover photo is a read-only summary line, never "not food"',
      (tester) async {
    // Re-analyzing a leftover tombstone logged the remains as a second meal
    // on top of the already-reduced original.
    library.assets = [
      FakeAsset('a8', 'IMG_8.jpg', DateTime(2026, 7, 26, 13), bytesOf(8)),
    ];
    dao.ledger['h8'] = IngestionStatus.skipped;
    dao.seed(const Meal(
      id: 5,
      date: '2026-07-26',
      time: '12:00 PM',
      timestamp: 'x',
      source: 'app_watch',
      analysis: {
        'is_food': true,
        'leftover': {'leftover_photo_md5': 'h8'},
      },
    ));
    await tester.pumpWidget(host());
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 leftover photo (deducted from its meal)'),
        findsOneWidget);
    expect(find.textContaining('0 not food'), findsOneWidget);
    expect(find.byKey(const Key('reanalyzeAllSkipped')), findsNothing);
    expect(_photo('a8'), findsNothing);
  });

  // The deleted / in-flight / unreadable / too-large fragments were English
  // literals glued onto an otherwise localized line, so the Chinese UI read
  // "已记录 0 餐 · 0 张非食物 · 1 deleted by you · 1 in progress".
  Future<void> auditDeletedInFlightUnreadable(
      WidgetTester tester, Locale locale) async {
    library.assets = [
      FakeAsset('d1', 'IMG_D.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
      FakeAsset('p2', 'IMG_P.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
      FakeAsset('u3', 'IMG_U.jpg', DateTime(2026, 7, 26, 10), null),
    ];
    dao.ledger['h1'] = IngestionStatus.deleted;
    dao.ledger['h2'] = IngestionStatus.processing;
    await tester.pumpWidget(MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (p) async =>
            const PhotoOutcome(PhotoOutcomeKind.saved, 'ok'),
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
        library: library,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
  }

  testWidgets('the Chinese summary counts are Chinese, not English fragments',
      (tester) async {
    await auditDeletedInFlightUnreadable(tester, const Locale('zh'));
    expect(
        find.text('已记录 0 餐 · 0 张非食物 · 1 张已被你删除 · 1 张分析中 · '
            '1 张无法读取'),
        findsOneWidget);
    expect(find.textContaining('deleted by you'), findsNothing);
    expect(find.textContaining('in progress'), findsNothing);
    expect(find.textContaining('unreadable'), findsNothing);
  });

  testWidgets('the English summary counts read exactly as before',
      (tester) async {
    await auditDeletedInFlightUnreadable(tester, const Locale('en'));
    expect(
        find.textContaining(
            '1 deleted by you · 1 in progress · 1 unreadable'),
        findsOneWidget);
  });

  test('every summary count has a Chinese string', () {
    final zh = lookupAppLocalizations(const Locale('zh'));
    expect(zh.covDeletedCount(2), '2 张已被你删除');
    expect(zh.covInFlightCount(2), '2 张分析中');
    expect(zh.covUnreadableCount(2), '2 张无法读取');
    expect(zh.covTooLargeCount(2), '2 张过大无法分析');
    final en = lookupAppLocalizations(const Locale('en'));
    expect(en.covTooLargeCount(2), '2 too large to analyze');
    expect(zh.covMoreNotFood(3), '…还有 3 张。');
    expect(en.covMoreNotFood(3), '…and 3 more.');
  });

  testWidgets('failed photos get a Retry all that goes through the pipeline',
      (tester) async {
    library.assets = [
      FakeAsset('a3', 'IMG_3.jpg', DateTime(2026, 7, 26, 8), bytesOf(3)),
    ];
    dao.ledger['h3'] = IngestionStatus.failed;
    await tester.pumpWidget(host());
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('retryAllFailed')), findsOneWidget);

    await tester.tap(find.byKey(const Key('retryAllFailed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle();
    expect(processed.single.assetId, 'a3');
    expect(find.textContaining('accounted for'), findsOneWidget);
  });

  testWidgets('a failed photo can be LOGGED MANUALLY, not only retried',
      (tester) async {
    // Failed tiles had no onTap: a permanent failure (decode error, coded
    // 400, "no usable result") left Retry all as the only action, which
    // repeats the verdict at another model call each time. The add flow
    // already offers manual logging for failed as well as skipped.
    library.assets = [
      FakeAsset('a3', 'IMG_3.jpg', DateTime(2026, 7, 26, 8), bytesOf(3)),
    ];
    dao.ledger['h3'] = IngestionStatus.failed;
    final manual = <IntakePhoto>[];
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          processed.add(photo);
          return const PhotoOutcome(PhotoOutcomeKind.saved, 'ok');
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: _allowed,
        library: library,
        logManually: (photo) async {
          manual.add(photo);
          // What the meal editor's save does to the ledger.
          dao.ledger[await testHash(photo.bytes)] = IngestionStatus.saved;
          return true;
        },
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('retryAllFailed')), findsOneWidget);
    expect(find.textContaining('点铅笔手动记录'), findsOneWidget);
    final pencil = find.descendant(
        of: _photo('a3'), matching: find.byIcon(Icons.edit_outlined));
    expect(pencil, findsOneWidget);
    expect(find.byTooltip('手动记录'), findsOneWidget);

    await tester.tap(pencil);
    await tester.pumpAndSettle();
    expect(manual.single.assetId, 'a3');
    expect(processed, isEmpty,
        reason: 'manual entry must not spend another model call');
    // Re-audited after the save: the photo is accounted for.
    expect(find.byKey(const Key('retryAllFailed')), findsNothing);
  });

  testWidgets('without a manual editor, failed tiles have no pencil',
      (tester) async {
    library.assets = [
      FakeAsset('a3', 'IMG_3.jpg', DateTime(2026, 7, 26, 8), bytesOf(3)),
    ];
    dao.ledger['h3'] = IngestionStatus.failed;
    await tester.pumpWidget(host());
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(
        find.textContaining('"Retry all" asks the AI again'), findsOneWidget);
  });

  // Review 1.7.1: on its own the window slider read '21%' with no name on
  // an iPhone (the Cupertino slider has no semantic formatter) and its
  // value label '7 d' as its name on Android, for a window the intro calls
  // 'the last 7 days'. It reads as the window and its days, as the
  // lookback sheet's slider does (settings_refresh_test).
  group('the window slider, to a screen reader', () {
    /// The one slider a screen reader finds on the screen.
    SemanticsNode slider() => find.semantics
        .byPredicate((n) => n.flagsCollection.isSlider)
        .evaluate()
        .single;

    testWidgets('reads as its name and its days, and moves a day a swipe',
        (tester) async {
      final handle = tester.ensureSemantics();
      final l = lookupAppLocalizations(const Locale('en'));
      library.assets = [
        FakeAsset('a2', 'IMG_2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
      ];
      final processing = Completer<void>();
      await tester.pumpWidget(host(days: 7, processing: processing.future));
      final node = slider();
      expect(node.label, l.covWindowLabel);
      expect(node.value, l.lookbackDays(7));
      expect(node.increasedValue, l.lookbackDays(8));
      expect(node.decreasedValue, l.lookbackDays(6));
      expect(node.flagsCollection.isEnabled, Tristate.isTrue);

      // A screen reader's swipe up / down moves it a day at a time, and
      // the screen follows.
      Future<void> act(SemanticsAction action) async {
        final n = slider();
        expect(n.getSemanticsData().hasAction(action), isTrue,
            reason: '$action');
        n.owner!.performAction(n.id, action);
        await tester.pumpAndSettle();
      }

      await act(SemanticsAction.increase);
      expect(slider().value, l.lookbackDays(8));
      expect(find.text(l.covDaysShort(8)), findsOneWidget);
      expect(find.text(l.covIntro(8)), findsOneWidget);
      await act(SemanticsAction.decrease);
      await act(SemanticsAction.decrease);
      expect(slider().value, l.lookbackDays(6));
      expect(find.text(l.covIntro(6)), findsOneWidget);

      // While Log all runs, it is dimmed and takes no swipe, as the slider
      // itself takes no drag.
      await tester.tap(find.byKey(const Key('runCoverageCheck')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('logAllMissing')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmBulkAction')));
      await tester.pumpAndSettle(); // the dialog gone, the photo held
      expect(processed, hasLength(1), reason: 'the run is going');
      final busy = slider();
      expect(busy.flagsCollection.isEnabled, Tristate.isFalse);
      expect(busy.value, l.lookbackDays(6));
      expect(busy.getSemanticsData().hasAction(SemanticsAction.increase),
          isFalse);
      expect(busy.getSemanticsData().hasAction(SemanticsAction.decrease),
          isFalse);
      processing.complete();
      await tester.pumpAndSettle();
      expect(slider().flagsCollection.isEnabled, Tristate.isTrue);
      expect(
          slider().getSemanticsData().hasAction(SemanticsAction.increase),
          isTrue);
      handle.dispose();
    }, variant: TargetPlatformVariant(const {
      TargetPlatform.iOS,
      TargetPlatform.android,
    }));

    testWidgets('stops at 1 and 30 days', (tester) async {
      final handle = tester.ensureSemantics();
      final l = lookupAppLocalizations(const Locale('en'));
      await tester.pumpWidget(host(days: 30));
      var data = slider().getSemanticsData();
      expect(data.value, l.lookbackDays(30));
      expect(data.hasAction(SemanticsAction.increase), isFalse);
      expect(data.increasedValue, isEmpty);
      expect(data.decreasedValue, l.lookbackDays(29));

      await tester.pumpWidget(const SizedBox()); // a fresh screen
      await tester.pumpWidget(host(days: 1));
      data = slider().getSemanticsData();
      expect(data.value, l.lookbackDays(1));
      expect(data.hasAction(SemanticsAction.decrease), isFalse);
      expect(data.decreasedValue, isEmpty);
      expect(data.increasedValue, l.lookbackDays(2));
      handle.dispose();
    });

    testWidgets('zh: its name and days are Chinese', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(days: 7, locale: const Locale('zh')));
      await tester.pumpAndSettle();
      final node = slider();
      expect(node.label, '检查天数');
      expect(node.value, '7 天');
      expect(node.increasedValue, '8 天');
      handle.dispose();
    });
  });

  // Review of #72: a glasses photo the 'Meta glasses photos' switch keeps
  // out of automatic intake (Android's default, owner decision 8) is
  // counted as such: no tile, no Log all, and the window still reads as
  // accounted for. Log all would have sent it to the AI unchecked.
  for (final locale in const [Locale('en'), Locale('zh')]) {
    testWidgets('a glasses photo switched off: a count, no Log all '
        '(${locale.languageCode})', (tester) async {
      auditor = CoverageAuditor(
          library: library,
          dao: dao,
          hasher: testHash,
          clock: () => DateTime(2026, 7, 26, 12, 0),
          includeGlasses: () => false);
      library.assets = [
        FakeAsset('g1', 'photo-1_singular_display_fullPicture.HEIC',
            DateTime(2026, 7, 26, 8), bytesOf(1)),
        FakeAsset('a2', 'IMG_2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
      ];
      dao.ledger['h2'] = IngestionStatus.saved;

      await tester.pumpWidget(host(locale: locale));
      await tester.tap(find.byKey(const Key('runCoverageCheck')));
      await tester.pumpAndSettle();

      final l = lookupAppLocalizations(locale);
      expect(find.text(l.covAllAccounted(2)), findsOneWidget);
      expect(find.textContaining(l.covGlassesOffCount(1)), findsOneWidget);
      expect(find.byKey(const Key('logAllMissing')), findsNothing);
      expect(find.text('photo-1_singular_display_fullPicture.HEIC'),
          findsNothing);
      expect(processed, isEmpty);
    });
  }

  test('the glasses count names the switch\'s place, in English and 中文', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));
    expect(en.covGlassesOffCount(1),
        '1 Meta glasses photo (switched off in Settings › Photos)');
    expect(en.covGlassesOffCount(3),
        '3 Meta glasses photos (switched off in Settings › Photos)');
    // The switch's own label, without its capitals.
    expect(en.covGlassesOffCount(3).toLowerCase(),
        contains(en.settingsRowWatchGlasses.toLowerCase()));
    expect(zh.covGlassesOffCount(2), '2 张 Meta 眼镜照片（已在 设置 › 照片 里关闭）');
    expect(zh.covGlassesOffCount(2), contains(zh.settingsSectionPhotos));
  });
}

/// sqflite's text for a locked database: the statement and its arguments,
/// a photo's md5 among them.
class _Locked implements Exception {
  const _Locked();

  @override
  String toString() => "DatabaseException(database is locked (code 5)) "
      "sql 'SELECT status, meal_id FROM photo_ingestions WHERE chat_id = ? "
      "AND image_hash = ?' args [0, 0cc175b9c0f1b6a831c399e269772661]";
}

/// A ledger that cannot be read while [fail] holds.
class _LockedDao extends FakeDao {
  bool fail = true;

  @override
  Future<({IngestionStatus status, int? mealId})?> photoStatus(
      String imageHash) async {
    if (fail) throw const _Locked();
    return super.photoStatus(imageHash);
  }
}

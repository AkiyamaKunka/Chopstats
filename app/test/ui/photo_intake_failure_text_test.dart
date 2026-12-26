// A photo whose meal could not be written (round 3, r3l10n-1).
//
// PhotoPipeline's outer catch used to return the exception's own text as
// the outcome ('Photo intake failed: $e', AnalysisErrorKind.unknown), and
// outcome_text.dart prints an unknown failure's raw message. sqflite's
// DatabaseException carries the statement and the row's values, so the
// Chinese add-flow dialog read 'Photo intake failed: DatabaseException(…)
// sql 'INSERT INTO meals …' args [… {"meal_description":"牛肉面"}]' under
// 分析失败, and the share / backed-out pick snackbars and Photo Coverage's
// stop line quoted it too. They now say a fixed sentence in the app
// language (intakeFailedReason): errPhotoNotSaved, and reasonPhotoNotSaved
// inside the lines that ask for the photo again.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';

import '../support/app_theme_harness.dart';
import '../support/full_phone.dart';
import 'fakes.dart';

/// What sqflite throws when a write fails, as a stand-in: sqflite_common's
/// SqfliteDatabaseException.toString() appends the statement and its
/// arguments, and MealsDaoImpl inserts the whole analysis JSON. (A phone
/// whose storage is full has its own lines, below.)
class _WriteFailed implements Exception {
  @override
  String toString() =>
      "DatabaseException(disk I/O error (code 778 SQLITE_IOERR_WRITE)) "
      "sql 'INSERT INTO meals (chat_id, date, time, analysis) VALUES "
      "(?, ?, ?, ?)' args [0, 2026-12-13, 12:30 PM, "
      "{\"meal_description\":\"牛肉面\"}]";
}

/// The meal's write fails AFTER the analysis, under the reservation.
class _SaveFailsDao extends FakeDao {
  _SaveFailsDao([this.error]);
  final Object? error;

  @override
  Future<int> saveMeal(Meal meal,
          {IngestionStatus? markStatus, String? ownerStamp}) =>
      Future.error(error ?? _WriteFailed());
}

/// The reservation itself fails: nothing is held, so the photo is released
/// (retryable) and asked for again.
class _ReserveFailsDao extends FakeDao {
  _ReserveFailsDao([this.error]);
  final Object? error;

  @override
  Future<PhotoReservationResult> reservePhotoHash(String imageHash,
          {required String source,
          bool reclaimDeliberate = false,
          bool separateMeal = false,
          String assetId = '',
          DateTime? capturedAt}) =>
      Future.error(error ?? _WriteFailed());
}

/// Another run takes the row and burns it to 'failed' each time this run
/// settles under its reservation (a mark, or a meal's save), so a
/// deliberate photo loses it twice ([lost] counts the losses).
class _BurnedElsewhereDao extends FakeDao {
  int lost = 0;

  void _burn(String imageHash, String? ownerStamp) {
    if (ownerStamp == null) return;
    ledger[imageHash] = IngestionStatus.failed;
    stamps.remove(imageHash);
    lost++;
  }

  @override
  Future<void> markPhotoHash(String imageHash, IngestionStatus status,
      {int? mealId, String? ownerStamp}) {
    _burn(imageHash, ownerStamp);
    return super.markPhotoHash(imageHash, status,
        mealId: mealId, ownerStamp: ownerStamp);
  }

  @override
  Future<MealSaveResult> saveMealWithOutcome(Meal meal,
      {IngestionStatus? markStatus, String? ownerStamp}) {
    _burn(meal.imageHash, ownerStamp);
    return super.saveMealWithOutcome(meal,
        markStatus: markStatus, ownerStamp: ownerStamp);
  }
}

/// The deliberate path's duplicate check fails, before any reservation.
class _DuplicateCheckFailsDao extends FakeDao {
  @override
  Future<bool> isDuplicatePhoto(String imageHash) => Future.error(_WriteFailed());
}

FakeAnalyzer _ramen() => FakeAnalyzer()
  ..nextPhotoOutcome = const AnalysisOutcome(analysis: {
    'is_food': true,
    'meal_description': '牛肉面',
    'total_calories': 600,
    'food_items': [
      {'name': '牛肉面', 'estimated_calories': 600}
    ],
  }, isFood: true, wall: Duration.zero);

IntakePhoto _photo() => IntakePhoto(
    Uint8List.fromList([1, 2, 3]), 'asset1', 'IMG_20260716_193042.jpg',
    deliberate: true);

/// None of the exception, its statement or the meal's values.
void _expectNoRaw(String line) {
  for (final raw in [
    'Photo intake failed',
    'INSERT',
    'Exception',
    'SQLITE',
    '牛肉面',
  ]) {
    expect(line, isNot(contains(raw)), reason: line);
  }
}

void main() {
  final en = AppLocalizationsEn();
  final zh = AppLocalizationsZh();

  test('the two new lines, as pinned', () {
    expect(en.errPhotoNotSaved,
        "Chopstats couldn't save this photo's meal on this phone.");
    expect(zh.errPhotoNotSaved, '动筷日记没能把这张照片的记录保存到手机上。');
    expect(en.reasonPhotoNotSaved, "it couldn't be saved on this phone");
    expect(zh.reasonPhotoNotSaved, '无法保存到手机上');
  });

  group('the meal could not be written (under the reservation)', () {
    late PhotoOutcome out;
    setUp(() async {
      out = await PhotoPipeline(dao: _SaveFailsDao(), analyzer: _ramen())
          .process(_photo());
    });

    test('a permanent failure with its own reason', () {
      expect(out.kind, PhotoOutcomeKind.failed);
      expect(out.retryable, isFalse);
      expect(out.reason, intakeFailedReason);
    });

    for (final (lang, l) in [('en', en as AppLocalizations), ('zh', zh)]) {
      test('[$lang] the dialog, the coverage line and the snackbar say the '
          'fixed sentence', () {
        expect(outcomeBody(l, out, deliberate: true), l.errPhotoNotSaved);
        expect(outcomeBody(l, out), l.errPhotoNotSaved);
        final snack = outcomeSnackbar(l, out);
        expect(snack, contains(l.errPhotoNotSaved));
        _expectNoRaw(snack);
      });
    }

    test('exact lines', () {
      expect(outcomeBody(en, out, deliberate: true),
          "Chopstats couldn't save this photo's meal on this phone.");
      expect(outcomeBody(zh, out, deliberate: true),
          '动筷日记没能把这张照片的记录保存到手机上。');
    });
  });

  // h4-flows2: the outer catch never announced, and unannouncedOutcome
  // leaves a permanent failure to process() (it says the others itself:
  // _settleFailedAnalysis, the leftover it cannot use), so a meal the
  // automatic scan could not write was never said: the photo was burned
  // to failed in silence. It is now said once, by process(), on the same
  // snackbar channel and in the same fixed sentence.
  group('a meal that cannot be written is said once, by process()', () {
    IntakePhoto automatic() => IntakePhoto(
        Uint8List.fromList([1, 2, 3]), 'asset1', 'IMG_20260716_193042.jpg');

    test('the automatic scan: one snackbar, the fixed sentence', () async {
      final notes = <PhotoOutcome>[];
      final dao = _SaveFailsDao();
      final out =
          await PhotoPipeline(dao: dao, analyzer: _ramen(), notify: notes.add)
              .process(automatic());
      expect(out.retryable, isFalse);
      expect(out.reason, intakeFailedReason);
      expect(dao.ledger.values, [IngestionStatus.failed]);
      expect(notes, hasLength(1), reason: 'said once, by process()');
      final said = notes.single;
      expect(said.kind, PhotoOutcomeKind.failed);
      expect(said.retryable, isFalse);
      expect(said.reason, intakeFailedReason);
      for (final l in [en as AppLocalizations, zh]) {
        final snack = outcomeSnackbar(l, said);
        expect(snack, contains(l.errPhotoNotSaved));
        _expectNoRaw(snack);
      }
      // Nobody says it a second time (the share sheet, a pick backed out
      // of): the filter leaves permanent failures to process().
      expect(unannouncedOutcome(out, shared: true), isNull);
      expect(unannouncedOutcome(out, picked: true), isNull);
    });

    test('as the permanent analysis failure is said: the same channel',
        () async {
      final notes = <PhotoOutcome>[];
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            error: 'The model returned no JSON.', wall: Duration.zero);
      final out = await PhotoPipeline(
              dao: FakeDao(), analyzer: analyzer, notify: notes.add)
          .process(automatic());
      expect(out.retryable, isFalse);
      expect(notes, hasLength(1));
    });

    test('a share whose meal cannot be written: one snackbar', () async {
      final notes = <PhotoOutcome>[];
      final dao = _SaveFailsDao();
      final pipeline =
          PhotoPipeline(dao: dao, analyzer: _ramen(), notify: notes.add);
      final stream = StreamController<IntakePhoto>();
      pipeline.bindStream(stream.stream);
      stream.add(_photo());
      await stream.close();
      for (var i = 0; i < 200 && dao.ledger.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await pipeline.dispose();
      expect(dao.ledger.values, [IngestionStatus.failed]);
      expect(notes, hasLength(1));
      expect(outcomeSnackbar(en, notes.single), contains(en.errPhotoNotSaved));
    });

    test('a failure before the reservation is still not said by process()',
        () async {
      final notes = <PhotoOutcome>[];
      final out = await PhotoPipeline(
              dao: _ReserveFailsDao(), analyzer: _ramen(), notify: notes.add)
          .process(automatic());
      expect(out.retryable, isTrue,
          reason: 'released: a later scan offers it again');
      expect(notes, isEmpty);
    });
  });

  // h5-photo: a deliberate photo whose reservation is lost twice, its row
  // burned to 'failed' by another run, came back from _afterLost a
  // permanent failure that nobody said: process() did not, and the filter
  // leaves permanent failures to process(), so a share, or a pick whose
  // add flow was closed meanwhile, was never told. It is now said once,
  // by process(), as the permanent analysis failure is.
  group('a deliberate photo lost twice to a failed row is said once', () {
    FakeAnalyzer noJson({void Function()? onAnalyze}) => FakeAnalyzer()
      ..nextPhotoOutcome = const AnalysisOutcome(
          error: 'The model returned no JSON.', wall: Duration.zero)
      ..onAnalyze = () async => onAnalyze?.call();

    test('process(): one snackbar, worded as the permanent failure is, and '
        'nobody says it again', () async {
      final reference = <PhotoOutcome>[];
      await PhotoPipeline(
              dao: FakeDao(), analyzer: noJson(), notify: reference.add)
          .process(_photo());
      expect(reference, hasLength(1));

      final notes = <PhotoOutcome>[];
      var sent = 0;
      final dao = _BurnedElsewhereDao();
      final out = await PhotoPipeline(
              dao: dao,
              analyzer: noJson(onAnalyze: () => sent++),
              notify: notes.add)
          .process(_photo());
      expect(dao.lost, 2, reason: 'lost twice');
      expect(sent, 1, reason: 'no second upload');
      expect(out.kind, PhotoOutcomeKind.failed);
      expect(out.retryable, isFalse);
      expect(dao.ledger.values, [IngestionStatus.failed]);
      expect(notes, hasLength(1), reason: 'said once, by process()');
      final said = notes.single;
      expect(said.kind, PhotoOutcomeKind.failed);
      expect(said.retryable, isFalse);
      for (final l in [en as AppLocalizations, zh]) {
        expect(outcomeSnackbar(l, said), outcomeSnackbar(l, reference.single));
        expect(outcomeBody(l, out, deliberate: true),
            outcomeBody(l, reference.single, deliberate: true));
      }
      // The share sheet and a pick backed out of say nothing more.
      expect(unannouncedOutcome(out, shared: true), isNull);
      expect(unannouncedOutcome(out, picked: true), isNull);
    });

    // h5-photo review: a verdict that carried an analysis did not fail
    // here, another run burned the row. Its outcome has no error, so the
    // line fell back to the bare English 'Analysis failed.' in both
    // languages ('照片分析失败，已保留以便重试。Analysis failed.'). It says
    // the fixed sentence of a photo this phone could not save instead.
    for (final (what, verdict) in [
      ("a food verdict lost at its meal's save", _ramen),
      (
        'a not-food verdict lost at its mark',
        () => FakeAnalyzer()
          ..nextPhotoOutcome = const AnalysisOutcome(
              analysis: {'is_food': false}, isFood: false, wall: Duration.zero)
      ),
    ]) {
      test('$what: said once, in the app language', () async {
        final notes = <PhotoOutcome>[];
        final dao = _BurnedElsewhereDao();
        final out = await PhotoPipeline(
                dao: dao, analyzer: verdict(), notify: notes.add)
            .process(_photo());
        expect(dao.lost, 2, reason: 'lost twice');
        expect(dao.meals, isEmpty);
        expect(dao.ledger.values, [IngestionStatus.failed]);
        expect(out.kind, PhotoOutcomeKind.failed);
        expect(out.retryable, isFalse);
        expect(notes, hasLength(1), reason: 'said once, by process()');
        for (final l in [en as AppLocalizations, zh]) {
          for (final line in [
            outcomeSnackbar(l, notes.single),
            outcomeBody(l, out, deliberate: true),
          ]) {
            expect(line, isNot(contains('Analysis failed')), reason: line);
            expect(line, contains(l.errPhotoNotSaved), reason: line);
          }
        }
        expect(unannouncedOutcome(out, shared: true), isNull);
        expect(unannouncedOutcome(out, picked: true), isNull);
      });
    }

    test('a share: one snackbar', () async {
      final notes = <PhotoOutcome>[];
      final dao = _BurnedElsewhereDao();
      final pipeline =
          PhotoPipeline(dao: dao, analyzer: noJson(), notify: notes.add);
      final stream = StreamController<IntakePhoto>();
      pipeline.bindStream(stream.stream);
      stream.add(_photo());
      await stream.close();
      for (var i = 0; i < 200 && dao.lost < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await pipeline.dispose();
      expect(dao.lost, 2);
      expect(notes, hasLength(1));
      expect(notes.single.retryable, isFalse);
    });

    test('the automatic scan is unchanged: quiet and retryable', () async {
      final notes = <PhotoOutcome>[];
      final dao = _BurnedElsewhereDao();
      final out = await PhotoPipeline(
              dao: dao, analyzer: noJson(), notify: notes.add)
          .process(IntakePhoto(Uint8List.fromList([1, 2, 3]), 'asset1',
              'IMG_20260716_193042.jpg'));
      expect(out.kind, PhotoOutcomeKind.inFlight);
      expect(out.retryable, isTrue);
      expect(notes, isEmpty);
    });

    for (final (lang, l) in [('en', en as AppLocalizations), ('zh', zh)]) {
      testWidgets('[$lang] the add flow still open: the dialog says it, and '
          'no snackbar repeats it', (tester) async {
        final notes = <PhotoOutcome>[];
        final dao = _BurnedElsewhereDao();
        final pipeline = PhotoPipeline(
            dao: dao,
            analyzer: noJson(),
            notify: notes.add,
            hasher: (b) async => originalBytesMd5(b));
        final picker = FakePicker()
          ..photos = [
            IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a0',
                'a0.jpg',
                capturedAt: DateTime(2026, 7, 30, 12))
          ];
        final services = makeServices(
            dao: dao,
            picker: picker,
            processPhoto: pipeline.process,
            announceOutcome: notes.add);
        await pumpApp(tester, AddPhotoScreen(services: services),
            locale: Locale(lang));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('recentPhoto0')));
        await tester.pumpAndSettle();

        expect(dao.lost, 2);
        expect(find.text(l.outcomeFailed), findsOneWidget);
        expect(notes, isEmpty, reason: 'said once, by the dialog');
      });
    }
  });

  group('a failure before the reservation (released, asked for again)', () {
    for (final (what, dao) in [
      ('the reservation', _ReserveFailsDao() as FakeDao),
      ('the duplicate check', _DuplicateCheckFailsDao()),
    ]) {
      test('$what: retryable, with its own reason, and every line says it',
          () async {
        final out =
            await PhotoPipeline(dao: dao, analyzer: _ramen()).process(_photo());
        expect(out.kind, PhotoOutcomeKind.failed);
        expect(out.retryable, isTrue);
        expect(out.reason, intakeFailedReason);
        // Nothing reserved, so nothing burned.
        expect(dao.ledger, isEmpty);

        final shared = unannouncedOutcome(out, shared: true)!;
        final picked = unannouncedOutcome(out, picked: true)!;

        // English.
        expect(outcomeBody(en, out, deliberate: true),
            "This photo was not analyzed this time (it couldn't be saved on "
            'this phone) — tap Retry, or pick it again later.');
        expect(outcomeSnackbar(en, shared),
            'The shared photo was not analyzed this time (it couldn\'t be '
            'saved on this phone) — share it again later.');
        expect(outcomeSnackbar(en, picked),
            "This photo was not analyzed (it couldn't be saved on this "
            'phone) — pick it again later.');
        // Photo Coverage's stop line (covStoppedBecause / covStoppedLast).
        expect(outcomeBody(en, out),
            "Chopstats couldn't save this photo's meal on this phone.");

        // Chinese.
        expect(outcomeBody(zh, out, deliberate: true),
            '这次没有分析成功（无法保存到手机上）—— 可以点「重试」，或稍后再选这张照片。');
        expect(outcomeSnackbar(zh, shared),
            '分享的照片这次没能分析（无法保存到手机上）—— 请稍后重新分享。');
        expect(outcomeSnackbar(zh, picked),
            '这张照片没能分析（无法保存到手机上）—— 请稍后重新选择它。');
        expect(outcomeBody(zh, out), '动筷日记没能把这张照片的记录保存到手机上。');

        for (final l in [en as AppLocalizations, zh]) {
          for (final line in [
            outcomeBody(l, out, deliberate: true),
            outcomeBody(l, out),
            outcomeSnackbar(l, shared),
            outcomeSnackbar(l, picked),
          ]) {
            _expectNoRaw(line);
          }
        }
      });
    }
  });

  // SQLite's own error for a full disk: the lines say that, and what to do.
  group("the phone's storage is full", () {
    late Object full;
    setUpAll(() async => full = await storageFullError());

    test('the meal could not be written', () async {
      final out = await PhotoPipeline(
              dao: _SaveFailsDao(full), analyzer: _ramen())
          .process(_photo());
      expect(out.retryable, isFalse);
      for (final (l, sentence) in [
        (
          en as AppLocalizations,
          "Your phone's storage is full. Free some space, then try again.",
        ),
        (zh, '手机存储空间已满。请清理一些空间，然后再试一次。'),
      ]) {
        expect(outcomeBody(l, out, deliberate: true), sentence);
        expect(outcomeBody(l, out), sentence);
        expect(outcomeSnackbar(l, out), l.outcomeFailedFinalMsg(sentence));
      }
    });

    test('nothing was reserved: asked for again, with why', () async {
      final out = await PhotoPipeline(
              dao: _ReserveFailsDao(full), analyzer: _ramen())
          .process(_photo());
      expect(out.retryable, isTrue);
      expect(outcomeBody(en, out, deliberate: true),
          "This photo was not analyzed this time (your phone's storage is "
          'full) — tap Retry, or pick it again later.');
      expect(outcomeBody(zh, out, deliberate: true),
          '这次没有分析成功（手机存储空间已满）—— 可以点「重试」，或稍后再选这张照片。');
      expect(outcomeSnackbar(en, unannouncedOutcome(out, shared: true)!),
          "The shared photo was not analyzed this time (your phone's storage "
          'is full) — share it again later.');
    });
  });

  // The real path: Log › From recent photos, tap a photo, the analysis
  // succeeds, the meal's write throws.
  for (final (lang, l) in [('en', en as AppLocalizations), ('zh', zh)]) {
    testWidgets('[$lang] add flow: a meal that cannot be written',
        (tester) async {
      final dao = _SaveFailsDao();
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: _ramen(),
          hasher: (b) async => originalBytesMd5(b));
      final picker = FakePicker()
        ..photos = [
          IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a0', 'a0.jpg',
              capturedAt: DateTime(2026, 7, 30, 12))
        ];
      final services = makeServices(
          dao: dao, picker: picker, processPhoto: pipeline.process);
      await pumpApp(tester, AddPhotoScreen(services: services),
          locale: Locale(lang));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();

      expect(find.text(l.outcomeFailed), findsOneWidget);
      expect(
          find.text(
              '${l.errPhotoNotSaved}\n\n${l.outcomeLogManuallyFailedHint}'),
          findsOneWidget);
      final texts = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '');
      for (final s in texts) {
        _expectNoRaw(s);
      }
      // A permanent failure: no Retry, Log manually stays.
      expect(find.byKey(const Key('retryAnalysisButton')), findsNothing);
      expect(find.byKey(const Key('logManuallyButton')), findsOneWidget);
    });
  }
}

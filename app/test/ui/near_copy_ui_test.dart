// What the near-copy rule shows (core/near_copy.dart): Edit meal's
// "+1 similar photo, not counted" with Log as a separate meal
// (ui/similar_photos.dart), and Settings › Photos › Skip near-copy photos,
// in English and Chinese.
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/similar_photos.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

class _Library implements PhotoLibrary {
  _Library({this.readable = true, this.gone});
  final bool readable;

  /// The photos deleted from the library; null: the library cannot say
  /// (imagesByIds is not answered at all).
  final Set<String>? gone;
  final List<String> reads = [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  Future<Uint8List?> originBytesByAssetId(String assetId) async {
    reads.add(assetId);
    return readable ? Uint8List.fromList([1, 2, 3, assetId.length]) : null;
  }

  @override
  Future<Map<String, LibraryAsset?>> imagesByIds(List<String> ids) async {
    final gone = this.gone;
    if (gone == null) throw StateError('cannot say');
    // Only the gone ones are answered: the others' lookups "failed".
    return {for (final id in ids) if (gone.contains(id)) id: null};
  }
}

const _meal = Meal(
    id: 1,
    date: '2026-11-30',
    time: '12:00 PM',
    timestamp: '2026-11-30T12:00:30.000',
    source: 'app_watch',
    imageHash: 'h-orig',
    fileId: 'orig',
    analysis: {
      'is_food': true,
      'meal_description': 'Beef noodle soup',
      'total_calories': 650,
    });

void main() {
  final taken = DateTime(2026, 11, 30, 12, 0, 20);

  /// [dao] with [count] near-copies of [_meal], 20 s apart from [taken].
  void seedCopies(FakeDao dao, int count) {
    dao.seed(_meal);
    dao.ledger['h-orig'] = IngestionStatus.saved;
    for (var i = 0; i < count; i++) {
      final hash = 'h-copy$i';
      dao.nearRows[hash] = (
        assetId: 'copy$i',
        takenAt: taken.add(Duration(seconds: 20 * i)),
        claimedAt: taken,
        copyOf: 'h-orig',
      );
      dao.ledger[hash] = IngestionStatus.skipped;
    }
  }

  Widget host(Widget child, {Locale locale = const Locale('en')}) =>
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      );

  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(1000, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  ({SimilarPhotos similar, List<IntakePhoto> sent, List<PhotoOutcome> said})
      similarFor(FakeDao dao,
          {bool analyze = true,
          bool consent = true,
          _Library? library,
          PhotoOutcome Function(IntakePhoto p)? answer}) {
    final sent = <IntakePhoto>[];
    final said = <PhotoOutcome>[];
    return (
      similar: SimilarPhotos(
          store: dao,
          library: library ?? _Library(),
          process: (photo) async {
            sent.add(photo);
            final out = answer?.call(photo) ??
                const PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged');
            if (out.kind == PhotoOutcomeKind.saved) {
              // The pipeline's deliberate add reclaims the skipped row and
              // saves it: no longer a near-copy.
              final hash = dao.nearRows.entries
                  .firstWhere((e) => e.value.assetId == photo.assetId)
                  .key;
              dao.ledger[hash] = IngestionStatus.saved;
            }
            return out;
          },
          canAnalyze: () => analyze,
          ensureConsent: (_) async => consent,
          announce: said.add,
          clock: () => DateTime(2026, 11, 30, 13)),
      sent: sent,
      said: said,
    );
  }

  group('Edit meal', () {
    testWidgets('one near-copy: "+1 similar photo, not counted" with Log as '
        'a separate meal', (tester) async {
      tall(tester);
      final dao = FakeDao();
      seedCopies(dao, 1);
      final s = similarFor(dao);
      await tester.pumpWidget(host(MealEditorScreen(
          dao: dao, meal: _meal, similarPhotos: s.similar)));
      await tester.pumpAndSettle();
      expect(find.text('+1 similar photo, not counted'), findsOneWidget);
      expect(find.text('Log as a separate meal'), findsOneWidget);
    });

    testWidgets('two: the plural, in English and in Chinese', (tester) async {
      tall(tester);
      final dao = FakeDao();
      seedCopies(dao, 2);
      final s = similarFor(dao);
      await tester.pumpWidget(host(MealEditorScreen(
          dao: dao, meal: _meal, similarPhotos: s.similar)));
      await tester.pumpAndSettle();
      expect(find.text('+2 similar photos, not counted'), findsOneWidget);
      await tester.pumpWidget(host(
          MealEditorScreen(
              key: const Key('zh'),
              dao: dao,
              meal: _meal,
              similarPhotos: s.similar),
          locale: const Locale('zh')));
      await tester.pumpAndSettle();
      expect(find.text('另有 2 张相似照片，未计入'), findsOneWidget);
      expect(find.text('单独记为一餐'), findsOneWidget);
    });

    testWidgets('none recorded, no similar photos wired, or a new meal: no '
        'row', (tester) async {
      tall(tester);
      final dao = FakeDao();
      seedCopies(dao, 0);
      await tester.pumpWidget(host(MealEditorScreen(
          dao: dao, meal: _meal, similarPhotos: similarFor(dao).similar)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editorSimilarPhotos')), findsNothing);
      final withCopies = FakeDao();
      seedCopies(withCopies, 1);
      await tester.pumpWidget(
          host(MealEditorScreen(key: const Key('b'), dao: withCopies, meal: _meal)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editorSimilarPhotos')), findsNothing);
      await tester.pumpWidget(host(MealEditorScreen(
          key: const Key('c'),
          dao: withCopies,
          similarPhotos: similarFor(withCopies).similar)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editorSimilarPhotos')), findsNothing);
    });

    testWidgets('a near-copy deleted from the library since is not listed: '
        'there is nothing to log', (tester) async {
      // Review, 2026-11-30: it stayed for its 45 days, and Log as a
      // separate meal could only say the photo cannot be read.
      tall(tester);
      final dao = FakeDao();
      seedCopies(dao, 2);
      final s = similarFor(dao, library: _Library(gone: {'copy0'}));
      await tester.pumpWidget(host(MealEditorScreen(
          dao: dao, meal: _meal, similarPhotos: s.similar)));
      await tester.pumpAndSettle();
      expect(find.text('+1 similar photo, not counted'), findsOneWidget);
      await tester.tap(find.byKey(const Key('editorLogSimilar')));
      await tester.pumpAndSettle();
      expect([for (final p in s.sent) p.assetId], ['copy1']);
      // All of them gone: no row.
      final gone = similarFor(dao, library: _Library(gone: {'copy0', 'copy1'}));
      expect(await gone.similar.of(1), isEmpty);
    });

    testWidgets('Log as a separate meal sends the oldest one as a photo the '
        'user picked, dated when it was taken; the row then goes',
        (tester) async {
      tall(tester);
      final dao = FakeDao();
      seedCopies(dao, 2);
      final library = _Library();
      final s = similarFor(dao, library: library);
      await tester.pumpWidget(host(MealEditorScreen(
          dao: dao, meal: _meal, similarPhotos: s.similar)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editorLogSimilar')));
      await tester.pumpAndSettle();
      expect(s.sent, hasLength(1));
      final photo = s.sent.single;
      expect(photo.assetId, 'copy0');
      expect(photo.deliberate, isTrue);
      expect(photo.capturedAt, taken);
      expect(library.reads, ['copy0']);
      // A save is announced by the pipeline itself, not here.
      expect(s.said, isEmpty);
      expect(find.text('+1 similar photo, not counted'), findsOneWidget);
      await tester.tap(find.byKey(const Key('editorLogSimilar')));
      await tester.pumpAndSettle();
      expect([for (final p in s.sent) p.assetId], ['copy0', 'copy1']);
      expect(find.byKey(const Key('editorSimilarPhotos')), findsNothing);
    });

    testWidgets('a verdict the pipeline leaves to its caller is said, as for '
        'a picked photo', (tester) async {
      tall(tester);
      final dao = FakeDao();
      seedCopies(dao, 1);
      final s = similarFor(dao,
          answer: (_) => const PhotoOutcome(
              PhotoOutcomeKind.skipped, 'No food detected in this photo.'));
      await tester.pumpWidget(host(MealEditorScreen(
          dao: dao, meal: _meal, similarPhotos: s.similar)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editorLogSimilar')));
      await tester.pumpAndSettle();
      expect([for (final o in s.said) o.kind], [PhotoOutcomeKind.skipped]);
    });

    testWidgets('nothing is sent while no analysis can succeed, or without '
        'the AI consent', (tester) async {
      tall(tester);
      final dao = FakeDao();
      seedCopies(dao, 1);
      final noKey = similarFor(dao, analyze: false);
      await tester.pumpWidget(host(Scaffold(
          body: MealEditorScreen(
              dao: dao, meal: _meal, similarPhotos: noKey.similar))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editorLogSimilar')));
      await tester.pumpAndSettle();
      expect(noKey.sent, isEmpty);
      expect(find.textContaining("The AI can't be used right now"),
          findsOneWidget);

      final declined = similarFor(dao, consent: false);
      await tester.pumpWidget(host(MealEditorScreen(
          key: const Key('declined'),
          dao: dao,
          meal: _meal,
          similarPhotos: declined.similar)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editorLogSimilar')));
      await tester.pumpAndSettle();
      expect(declined.sent, isEmpty);
      expect(find.text('+1 similar photo, not counted'), findsOneWidget);
    });

    testWidgets('a photo that is gone from the library is said so, and '
        'nothing is sent', (tester) async {
      tall(tester);
      final dao = FakeDao();
      seedCopies(dao, 1);
      final s = similarFor(dao, library: _Library(readable: false));
      await tester.pumpWidget(host(MealEditorScreen(
          dao: dao, meal: _meal, similarPhotos: s.similar)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editorLogSimilar')));
      await tester.pumpAndSettle();
      expect(s.sent, isEmpty);
      expect(find.text('That photo is no longer readable.'), findsOneWidget);
    });
  });

  group('Settings › Photos › Skip near-copy photos', () {
    for (final (locale, title) in [
      (const Locale('en'), 'Skip near-copy photos'),
      (const Locale('zh'), '跳过几乎相同的照片'),
    ]) {
      testWidgets('${locale.languageCode}: with Watch Camera Roll, on by '
          'default, and it switches the setting off and on', (tester) async {
        tester.view.physicalSize = const Size(800, 3000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final settings = FakeSettings(apiKey: 'k', watcherEnabled: true);
        expect(settings.skipNearCopies, isTrue);
        await tester.pumpWidget(host(
            Scaffold(
                body: SettingsScreen(
                    settings: settings,
                    analyzer: FakeAnalyzer(),
                    dao: FakeDao(),
                    requestPhotoPermission: () async => true)),
            locale: locale));
        await tester.pumpAndSettle();
        final row = find.byKey(const Key('skipNearCopiesRow'));
        expect(find.descendant(of: row, matching: find.text(title)),
            findsOneWidget);
        final toggle = find.byKey(const Key('skipNearCopiesToggle'));
        expect(tester.widget<Switch>(toggle).value, isTrue);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(settings.skipNearCopies, isFalse);
        expect(tester.widget<Switch>(toggle).value, isFalse);
        // The footer says what the switch does while it does it.
        final said = find.textContaining(
            lookupAppLocalizations(locale).settingsNearCopiesFooter);
        expect(said, findsNothing);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(settings.skipNearCopies, isTrue);
        expect(said, findsOneWidget);
      });
    }
  });
}

// Photo Coverage: the user picks which photos go to the AI (it was all of a
// list or none), sees which meal each logged photo became, and never reads a
// result over days it was not made for.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/coverage_screen.dart';
import 'package:calorie_tracker/ui/widgets/small_spinner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary, bytesOf;
import '../support/app_theme_harness.dart';
import 'fakes.dart';

Finder _photo(String id) => find.byKey(ValueKey('coveragePhoto_$id'));

const _logAll = Key('logAllMissing');
const _logPicked = Key('logPicked');
const _confirm = Key('confirmBulkAction');

/// A photo whose original comes once [gate] is complete.
class _SlowOriginal extends FakeAsset {
  _SlowOriginal(String id, DateTime at, int n)
      : super(id, 'IMG_$id.jpg', at, bytesOf(n));

  Future<void>? gate;
  int reads = 0;

  @override
  Future<Uint8List?> originBytes() async {
    reads++;
    await gate;
    return super.originBytes();
  }
}

void main() {
  setUpAll(loadIphoneFonts);

  late FakePhotoLibrary library;
  late FakeDao dao;
  late CoverageAuditor auditor;
  late List<String> sent;
  late bool canAnalyze;
  late int checks;
  late Set<String> noFood;
  late Map<String, PhotoOutcome> stopAt;
  late Future<bool> Function() consent;

  /// Until when the AI takes for a photo.
  late Future<void> Function(String id)? answer;

  setUp(() {
    library = FakePhotoLibrary();
    dao = FakeDao();
    sent = [];
    canAnalyze = true;
    checks = 0;
    noFood = {};
    stopAt = {};
    consent = () async => true;
    answer = null;
    auditor = CoverageAuditor(
        library: library,
        dao: dao,
        hasher: (bytes) async => 'h${bytes.first}',
        clock: () => DateTime(2026, 7, 26, 12));
  });

  FakeAsset photo(int n, int hour) =>
      FakeAsset('p$n', 'IMG_$n.jpg', DateTime(2026, 7, 26, hour), bytesOf(n));

  Widget screen(
          {Future<bool> Function(IntakePhoto photo)? logManually,
          Future<void> Function(BuildContext context, Meal meal)? openMeal,
          bool checkNow = false}) =>
      CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          sent.add(photo.assetId);
          await answer?.call(photo.assetId);
          final stop = stopAt[photo.assetId];
          if (stop != null) return stop;
          final food = !noFood.contains(photo.assetId);
          dao.ledger['h${photo.bytes.first}'] =
              food ? IngestionStatus.saved : IngestionStatus.skipped;
          return food
              ? const PhotoOutcome(PhotoOutcomeKind.saved, 'ok')
              : const PhotoOutcome(PhotoOutcomeKind.skipped, 'no food');
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        canAnalyze: () => canAnalyze,
        ensureConsent: (_) => consent(),
        library: library,
        logManually: logManually,
        mealOf: (id) async => (await dao.mealSnapshot(id))?.meal,
        openMeal: openMeal,
        checkNow: checkNow,
        onChecked: () => checks++,
      );

  Future<void> check(WidgetTester tester, Widget screen,
      {String lang = 'en'}) async {
    await pumpApp(tester, screen,
        size: const Size(390, 1600), locale: Locale(lang));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
  }

  String buttonText(WidgetTester tester, Key key) => tester
      .widget<Text>(
          find.descendant(of: find.byKey(key), matching: find.byType(Text)))
      .data!;

  // Beside the picture, the pencil and the ring it was one word a line.
  for (final lang in const ['en', 'zh']) {
    testWidgets('$lang: at the largest text a photo\'s day and time have the '
        'width of the row', (tester) async {
      library.assets = [photo(1, 8)];
      dao.ledger['h1'] = IngestionStatus.skipped;
      await pumpApp(tester, screen(logManually: (_) async => false),
          size: const Size(390, 4800), scale: 53 / 17, locale: Locale(lang));
      await tester.tap(find.byKey(const Key('runCoverageCheck')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final l = lookupAppLocalizations(Locale(lang));
      Finder inRow(Finder f) =>
          find.descendant(of: _photo('p1'), matching: f);
      final row = tester.getRect(_photo('p1'));
      final date = tester.getRect(inRow(find.byType(Text)));
      final pencil = inRow(find.byTooltip(l.covEnterYourself));
      expect(date.left - row.left, lessThan(32));
      expect(date.top, greaterThanOrEqualTo(tester.getRect(pencil).bottom));
      // The pencil and the row still do what they did.
      await tester.tap(_photo('p1'));
      await tester.pumpAndSettle();
      expect(inRow(find.byIcon(Icons.check_circle_rounded)), findsOneWidget);
      expect(pencil.hitTestable(), findsOneWidget);
    });
  }

  for (final (lang, all, one, two) in const [
    ('en', 'Log all', 'Log 1', 'Log 2'),
    ('zh', '全部记录', '记录 1 张', '记录 2 张'),
  ]) {
    testWidgets('$lang: only the picked photos are logged, one of them '
        'without another question', (tester) async {
      library.assets = [photo(4, 11), photo(3, 10), photo(2, 9), photo(1, 8)];
      await check(tester, screen(), lang: lang);
      expect(buttonText(tester, _logAll), all);

      await tester.tap(_photo('p2'));
      await tester.pumpAndSettle();
      expect(sent, isEmpty, reason: 'a pick sends nothing');
      expect(buttonText(tester, _logPicked), one);
      expect(buttonText(tester, _logAll), all);
      await tester.tap(find.byKey(_logPicked));
      await tester.pumpAndSettle();
      expect(find.byKey(_confirm), findsNothing);
      expect(sent, ['p2']);
      expect(_photo('p2'), findsNothing);
      expect(find.byKey(_logPicked), findsNothing,
          reason: 'nothing is picked any more');

      sent.clear();
      await tester.tap(_photo('p4'));
      await tester.tap(_photo('p1'));
      await tester.tap(_photo('p3'));
      await tester.tap(_photo('p3')); // and out again
      await tester.pumpAndSettle();
      expect(buttonText(tester, _logPicked), two);
      await tester.tap(find.byKey(_logPicked));
      await tester.pumpAndSettle();
      expect(
          find.text(lookupAppLocalizations(Locale(lang)).covBulkTitle(
              lookupAppLocalizations(Locale(lang)).covVerbLog, 2)),
          findsOneWidget);
      await tester.tap(find.byKey(_confirm));
      await tester.pumpAndSettle();
      expect(sent, ['p1', 'p4'], reason: 'oldest first, as ever');
    });
  }

  testWidgets('a photo picked among those judged not food goes alone; a pick '
      'in one list leaves the other lists\' buttons', (tester) async {
    library.assets = [photo(3, 10), photo(2, 9), photo(1, 8)];
    dao.ledger['h1'] = IngestionStatus.skipped;
    dao.ledger['h2'] = IngestionStatus.skipped;
    await check(tester, screen());
    await tester.tap(_photo('p1'));
    await tester.pumpAndSettle();
    expect(find.byKey(_logPicked), findsNothing);
    const again = Key('reanalyzePicked');
    expect(buttonText(tester, again), 'Analyze 1 again');
    await tester.tap(find.byKey(again));
    await tester.pumpAndSettle();
    expect(sent, ['p1']);
  });

  testWidgets('far down a long list the button for a pick is on the screen',
      (tester) async {
    library.assets = [
      for (var i = 1; i <= 30; i++)
        FakeAsset('p$i', 'IMG_$i.jpg',
            DateTime(2026, 7, 26, 11).subtract(Duration(minutes: i)), bytesOf(i)),
    ];
    await pumpApp(tester, screen(checkNow: true), size: const Size(390, 844));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(_photo('p28'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(_photo('p28'));
    await tester.pumpAndSettle();
    expect(find.byKey(_logPicked).hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(_logPicked));
    await tester.pumpAndSettle();
    expect(sent, ['p28']);
  });

  testWidgets('a run leaves what was picked in another list picked, until '
      'Run check', (tester) async {
    library.assets = [photo(2, 9), photo(1, 8)];
    dao.ledger['h2'] = IngestionStatus.failed;
    await check(tester, screen());
    await tester.tap(_photo('p1'));
    await tester.tap(_photo('p2'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_logPicked));
    await tester.pumpAndSettle();
    expect(sent, ['p1']);
    expect(find.byKey(_logPicked), findsNothing);
    expect(buttonText(tester, const Key('retryPicked')), 'Retry 1');
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('retryPicked')), findsNothing);
  });

  testWidgets('a run that stopped keeps the rest of its photos picked, to be '
      'run again', (tester) async {
    library.assets = [photo(4, 11), photo(3, 10), photo(2, 9), photo(1, 8)];
    stopAt['p2'] = const PhotoOutcome(PhotoOutcomeKind.failed, 'busy',
        retryable: true, errorKind: AnalysisErrorKind.rateLimited);
    await check(tester, screen());
    for (final id in ['p1', 'p2', 'p3']) {
      await tester.tap(_photo(id));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_logPicked));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_confirm));
    await tester.pumpAndSettle();
    expect(sent, ['p1', 'p2']);
    expect(buttonText(tester, _logPicked), 'Log 2');
  });

  for (final (lang, none, some) in const [
    (
      'en',
      'The AI saw no food in that photo, so nothing was logged.',
      'Logging done (2 photos). 1 photo showed no food.'
    ),
    ('zh', 'AI 没有在这张照片里看到食物，没有记录。', '记录完成（2 张照片）。其中 1 张没有食物。'),
  ]) {
    testWidgets('$lang: photos without food are not said to be logged',
        (tester) async {
      library.assets = [photo(3, 10), photo(2, 9), photo(1, 8)];
      noFood = {'p1', 'p2'};
      await check(tester, screen(), lang: lang);
      await tester.tap(_photo('p1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_logPicked));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text(none), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(CoverageScreen)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_logAll));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_confirm));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text(some), findsOneWidget);
      await tester.pumpAndSettle();
    });
  }

  testWidgets('a logged photo\'s meal deleted from its row: the photo is no '
      'longer a logged one', (tester) async {
    final id = await dao.saveMeal(
        Meal(
            id: 0,
            date: '2026-07-26',
            time: '08:00 AM',
            timestamp: 'x',
            source: MealSource.appWatch,
            imageHash: 'h1',
            analysis: const {
              'is_food': true,
              'meal_description': 'Beef noodles',
              'total_calories': 650,
            }),
        markStatus: IngestionStatus.saved);
    library.assets = [photo(1, 8)];
    await check(tester,
        screen(openMeal: (_, m) async {
      await dao.deleteMeal(m.id);
      dao.ledger['h1'] = IngestionStatus.deleted; // as the real one
    }));
    await tester.tap(find.byKey(const Key('coverageShowLogged')));
    await tester.pumpAndSettle();
    expect(find.text('Beef noodles'), findsOneWidget, reason: 'meal $id');
    await tester.tap(_photo('p1'));
    await tester.pumpAndSettle();
    expect(_photo('p1'), findsNothing);
    expect(find.textContaining('1 deleted by you'), findsOneWidget);
  });

  testWidgets('a picked photo is not sent while no analysis can succeed',
      (tester) async {
    library.assets = [photo(1, 8)];
    canAnalyze = false;
    await check(tester, screen());
    await tester.tap(_photo('p1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_logPicked));
    await tester.pump();
    expect(sent, isEmpty);
    expect(find.textContaining("The AI can't be used right now"),
        findsOneWidget);
  });

  testWidgets('entering a meal by hand while its original is on its way: a '
      'spinner, one read and one form, whatever is tapped meanwhile',
      (tester) async {
    final slow = _SlowOriginal('s1', DateTime(2026, 7, 26, 8), 1);
    library.assets = [photo(2, 9), slow];
    dao.ledger['h1'] = IngestionStatus.skipped;
    dao.ledger['h2'] = IngestionStatus.skipped;
    var forms = 0;
    await check(
        tester,
        screen(logManually: (_) async {
          forms++;
          return false;
        }));
    final gate = Completer<void>();
    slow
      ..gate = gate.future
      ..reads = 0;
    final pencil = find.descendant(
        of: _photo('s1'), matching: find.byIcon(Icons.edit_outlined));
    final at = tester.getCenter(pencil);
    await tester.tapAt(at);
    await tester.pump();
    expect(
        find.descendant(of: _photo('s1'), matching: find.byType(SmallSpinner)),
        findsOneWidget);
    await tester.tapAt(at);
    await tester.tap(_photo('p2'), warnIfMissed: false);
    await tester.pump();
    expect(find.byKey(const Key('coveragePickedBar')), findsNothing,
        reason: 'no pick meanwhile');
    gate.complete();
    await tester.pumpAndSettle();
    expect((slow.reads, forms), (1, 1));
    expect(pencil, findsOneWidget, reason: 'closed: it can be opened again');
  });

  testWidgets('the result goes while the slider names other days, and is '
      'back with its own', (tester) async {
    library.assets = [photo(1, 8)];
    dao.ledger['h1'] = IngestionStatus.saved;
    await check(tester, screen());
    const summary = Key('coverageSummary');
    expect(find.byKey(summary), findsOneWidget);
    void slide(double days) => tester
        .widget<Slider>(find.byKey(const Key('coverageWindowSlider')))
        .onChanged!(days);
    slide(29);
    await tester.pumpAndSettle();
    expect(find.byKey(summary), findsNothing);
    slide(2);
    await tester.pumpAndSettle();
    expect(find.byKey(summary), findsOneWidget);
  });

  testWidgets('a check ends when the page is left: no other original is read',
      (tester) async {
    final photos = [
      for (var i = 1; i <= 9; i++)
        _SlowOriginal('s$i', DateTime(2026, 7, 26, i), i),
    ];
    final gate = Completer<void>();
    photos[2].gate = gate.future;
    library.assets = photos;
    await pumpApp(tester, screen(checkNow: true),
        size: const Size(390, 1600), settle: false);
    await tester.pump();
    await tester.pump();
    expect(photos[2].reads, 1);
    await tester.pumpWidget(const SizedBox());
    gate.complete();
    await tester.pump(const Duration(seconds: 1));
    expect([for (final p in photos) p.reads], [1, 1, 1, 0, 0, 0, 0, 0, 0]);
    expect(checks, 0);
  });

  testWidgets('opened for photos Today counts, the check runs by itself',
      (tester) async {
    library.assets = [photo(1, 8)];
    await pumpApp(tester, screen(checkNow: true), size: const Size(390, 1600));
    await tester.pumpAndSettle();
    expect(_photo('p1'), findsOneWidget);
    expect(checks, 1);
    expect(sent, isEmpty);
  });

  testWidgets('the logged photos: closed at first, then each with its meal, '
      'which a tap opens', (tester) async {
    Meal meal(String name, num kcal) => Meal(
          id: 7,
          date: '2026-07-26',
          time: '08:00 AM',
          timestamp: 'x',
          source: 'app_watch',
          imageHash: 'h1',
          analysis: {
            'is_food': true,
            'meal_description': name,
            'total_calories': kcal,
          },
        );
    library.assets = [photo(2, 9), photo(1, 8)];
    dao.ledger['h1'] = IngestionStatus.saved;
    dao.ledger['h2'] = IngestionStatus.saved; // its meal is gone
    dao.seed(meal('Beef noodles', 650));
    final opened = <int>[];
    await check(tester, screen(openMeal: (_, m) async {
      opened.add(m.id);
      dao.meals.clear();
      dao.seed(meal('Beef noodles, no egg', 580));
    }));
    expect(find.text('Logged (2)'), findsOneWidget);
    expect(find.text('Beef noodles'), findsNothing);
    await tester.tap(find.byKey(const Key('coverageShowLogged')));
    await tester.pumpAndSettle();
    expect(find.text('Beef noodles'), findsOneWidget);
    expect(find.textContaining('~650 kcal · Jul 26'), findsOneWidget);
    expect(tester.widget<ListTile>(find.descendant(
        of: _photo('p2'), matching: find.byType(ListTile))).onTap, isNull);

    await tester.tap(_photo('p1'));
    await tester.pumpAndSettle();
    expect(opened, [7]);
    expect(find.text('Beef noodles, no egg'), findsOneWidget);
    expect(find.textContaining('~580 kcal'), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('a second tap while the consent is looked up sends nothing twice',
      (tester) async {
    library.assets = [photo(1, 8), photo(2, 9)];
    dao.ledger['h1'] = dao.ledger['h2'] = IngestionStatus.skipped;
    noFood = {'p1', 'p2'};
    consent = () => Future.delayed(const Duration(milliseconds: 50), () => true);
    await check(tester, screen());
    await tester.tap(_photo('p1'));
    await tester.pump();
    const one = Key('reanalyzePicked');
    await tester.tap(find.byKey(one));
    await tester.pump(const Duration(milliseconds: 10));
    await tester.tap(find.byKey(one));
    await tester.pumpAndSettle();
    expect(sent, ['p1']);

    const all = Key('reanalyzeAllSkipped');
    await tester.tap(find.byKey(all));
    await tester.pump(const Duration(milliseconds: 10));
    await tester.tap(find.byKey(all));
    await tester.pumpAndSettle();
    expect(find.byKey(_confirm), findsOneWidget);
    await tester.tap(find.byKey(_confirm));
    await tester.pumpAndSettle();
    expect(sent, ['p1', 'p1', 'p2']);
  });

  testWidgets('a run whose page was left: the page opened again shows it, '
      'starts no second one, and checks once it has ended', (tester) async {
    library.assets = [photo(1, 8), photo(2, 9), photo(3, 10)];
    noFood = {'p1', 'p2', 'p3'};
    final gates = {for (final p in library.assets) p.id: Completer<void>()};
    answer = (id) => gates[id]!.future;
    await pumpApp(
        tester,
        Builder(
            builder: (context) => Scaffold(
                    body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => screen())),
                  child: const Text('open'),
                ))),
        size: const Size(390, 1600));
    Future<void> open() async {
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await open();
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_logAll));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_confirm));
    await tester.pump(const Duration(seconds: 1));
    gates['p1']!.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1 / 3'), findsOneWidget);
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await open();
    expect(find.text('1 / 3'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('runCoverageCheck')))
            .onPressed,
        isNull);
    gates['p2']!.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2 / 3'), findsOneWidget);
    gates['p3']!.complete();
    await tester.pumpAndSettle();
    expect(sent, ['p1', 'p2', 'p3']);
    expect(find.byKey(const Key('coverageProgress')), findsNothing);
    expect(find.byKey(const Key('reanalyzeAllSkipped')), findsOneWidget);
  });

  testWidgets('a photo far down a long list can be shown and picked',
      (tester) async {
    library.assets = [
      for (var i = 0; i < 130; i++)
        FakeAsset('p$i', 'IMG_$i.jpg',
            DateTime(2026, 7, 26, 11).subtract(Duration(minutes: i)),
            bytesOf(i)),
    ];
    await check(tester, screen());
    Finder more() => find.byKey(const Key('coverageMore_missing'));
    expect(_photo('p60'), findsNothing);
    expect(find.descendant(of: more(), matching: find.text('Show 60 more')),
        findsOneWidget);
    await tester.ensureVisible(more());
    await tester.pumpAndSettle();
    await tester.tap(more());
    await tester.pumpAndSettle();
    expect(_photo('p119'), findsOneWidget);
    expect(_photo('p120'), findsNothing);
    expect(find.descendant(of: more(), matching: find.text('Show 10 more')),
        findsOneWidget);
    await tester.ensureVisible(more());
    await tester.pumpAndSettle();
    await tester.tap(more());
    await tester.pumpAndSettle();
    expect(more(), findsNothing);
    await tester.ensureVisible(_photo('p125'));
    await tester.pumpAndSettle();
    await tester.tap(_photo('p125'));
    await tester.pump();
    await tester.tap(find.byKey(_logPicked));
    await tester.pumpAndSettle();
    expect(sent, ['p125']);
  });
}

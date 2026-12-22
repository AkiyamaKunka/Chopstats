// Backing out of 记录 mid-analysis (2026-10-12). The AppBar back button
// stays live under the analyzing overlay; once the screen is gone the
// dialog that words the verdict is gone too, and not food, duplicate,
// already logged, still analyzing and a transient failure used to vanish
// without a word.
//
// A photo picked here is the add flow's to answer
// (IntakePhoto.callerAnnounces): on the screen while the user is there,
// and on the app's root snackbar, once, when they have left
// (pickedOutcomeToSay). process() says nothing about it on either path; it
// used to announce saves, leftover deductions and permanent failures
// itself, so a user who stayed read those twice.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

const _food = AnalysisOutcome(
    analysis: {
      'is_food': true,
      'meal_description': 'Noodles',
      'total_calories': 500
    },
    isFood: true,
    wall: Duration.zero);

/// describeMeal held open until [gate] completes: the request on its way.
class _HeldDescribe extends FakeExecutor {
  final gate = Completer<void>();

  @override
  Future<DescribeOutcome> describeMeal(String text) async {
    describedTexts.add(text);
    await gate.future;
    return nextDescribe;
  }
}

class _Case {
  const _Case(this.name, this.kind,
      {this.analysis = _food, this.duplicate = false, this.ledger});
  final String name;
  final PhotoOutcomeKind kind;
  final AnalysisOutcome analysis;
  final bool duplicate;
  final IngestionStatus? ledger;
}

/// The app shell in miniature: a root ScaffoldMessenger, the pipeline's
/// notify and the services' announceOutcome both wording the outcome in
/// zh, as di.dart's do. [byPipeline] is what process() said itself.
class _Harness {
  _Harness(_Case c) {
    analyzer.nextPhotoOutcome = c.analysis;
    dao.duplicatePhoto = c.duplicate;
    if (c.ledger != null) dao.ledger['h1'] = c.ledger!;
    final pipeline = PhotoPipeline(
        dao: dao,
        analyzer: analyzer,
        notify: (o) {
          byPipeline.add(o);
          sink(o);
        },
        hasher: (_) async => 'h1');
    picker.photos = [
      IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a0', 'a0.jpg',
          capturedAt: DateTime(2026, 10, 12, 12))
    ];
    services = makeServices(
        dao: dao,
        analyzer: analyzer,
        picker: picker,
        // The gate holds every kind — duplicate and the ledger refusals
        // return before the analyzer — until the user has backed out.
        processPhoto: (p) => run = () async {
          await gate.future;
          return pipeline.enqueue(p);
        }(),
        announceOutcome: sink);
  }

  final gate = Completer<void>();
  Future<PhotoOutcome>? run;
  final analyzer = FakeAnalyzer();
  final dao = FakeDao();
  final picker = FakePicker();
  final messenger = GlobalKey<ScaffoldMessengerState>();
  final navigator = GlobalKey<NavigatorState>();
  final AppLocalizations zh = AppLocalizationsZh();
  final said = <String>[];
  final byPipeline = <PhotoOutcome>[];
  late final UiServices services;

  void sink(PhotoOutcome o) {
    final text = outcomeSnackbar(zh, o);
    said.add(text);
    messenger.currentState!.showSnackBar(SnackBar(content: Text(text)));
  }

  /// Let the analysis finish. Real async: a save makes its thumbnail on
  /// a compute() isolate, which fake time never runs.
  Future<void> finish(WidgetTester tester) async {
    PhotoOutcome? done;
    run!.then((o) => done = o);
    gate.complete();
    for (var i = 0; i < 200 && done == null; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
    expect(done, isNotNull, reason: 'the analysis never finished');
    outcome = done;
    await tester.pumpAndSettle();
  }

  PhotoOutcome? outcome;

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        scaffoldMessengerKey: messenger,
        navigatorKey: navigator,
        home: const Scaffold(body: Text('home'))));
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => AddPhotoScreen(services: services)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recentPhoto0')));
    await tester.pump();
    expect(find.byKey(const Key('photoAnalyzing')), findsOneWidget);
  }
}

void main() {
  const transient = AnalysisOutcome(
      error: 'Provider rate/spend limit hit — will retry later.',
      retryable: true,
      wall: Duration.zero);
  const rejected = AnalysisOutcome(
      error: 'Gemini rejected the image.', wall: Duration.zero);
  final zh = AppLocalizationsZh();

  for (final (c, expected) in [
    (
      const _Case('not food', PhotoOutcomeKind.skipped,
          analysis: AnalysisOutcome(
              analysis: {'is_food': false}, isFood: false, wall: Duration.zero)),
      zh.outcomeNotFoodMsg
    ),
    (
      const _Case('duplicate', PhotoOutcomeKind.duplicate, duplicate: true),
      zh.outcomeDuplicateMsg
    ),
    (
      const _Case('already logged', PhotoOutcomeKind.alreadyTracked,
          ledger: IngestionStatus.saved),
      zh.outcomeAlreadyTrackedMsg
    ),
    (
      const _Case('still analyzing', PhotoOutcomeKind.inFlight,
          ledger: IngestionStatus.processing),
      zh.outcomeInFlightMsg
    ),
    (
      const _Case('transient failure', PhotoOutcomeKind.failed,
          analysis: transient),
      '这张照片没能分析（AI 服务暂时限制了请求次数）—— 请稍后重新选择它。'
    ),
  ]) {
    testWidgets('backing out mid-analysis still says it: ${c.name}',
        (tester) async {
      final h = _Harness(c);
      await h.open(tester);
      // The AppBar back button is reachable under the overlay — and must
      // stay so: no PopScope traps the user on a 60 s spinner.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);

      await h.finish(tester);

      expect(h.said, [expected],
          reason: 'exactly one root snackbar, in the app language');
      expect(find.text(expected), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(h.byPipeline, isEmpty);
      expect(h.outcome!.kind, c.kind);
    });
  }

  // The kinds process() announces for every other photo: for a picked one
  // they are the add flow's too, so they are neither lost nor doubled.
  for (final c in [
    const _Case('saved', PhotoOutcomeKind.saved),
    const _Case('permanent failure', PhotoOutcomeKind.failed,
        analysis: rejected),
  ]) {
    testWidgets('backing out mid-analysis says it once, by the add flow: '
        '${c.name}', (tester) async {
      final h = _Harness(c);
      await h.open(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await h.finish(tester);

      expect(h.outcome!.kind, c.kind);
      expect(h.said, [outcomeSnackbar(zh, pickedOutcomeToSay(h.outcome!))]);
      if (c.kind == PhotoOutcomeKind.failed) {
        // Not Photo Coverage: it may not go back to the day of the photo.
        expect(h.said.single,
            zh.outcomeFailedKeptMsgPlay('Gemini rejected the image。'));
      }
      expect(h.byPipeline, isEmpty,
          reason: 'the add flow said it; process() must not repeat it');
      expect(find.byType(SnackBar), findsOneWidget);
    });
  }

  // The verdict lands while the screen is still mounted for its exit
  // transition (300–500 ms after Back: 450 with Android's predictive back,
  // 500 with Cupertino). The screen is popped, so it is left: its dialog
  // came up over Today with buttons that did nothing once it was disposed,
  // and the root snackbar was never said (h1212 race-2).
  for (final (c, expected) in [
    (
      const _Case('not food', PhotoOutcomeKind.skipped,
          analysis: AnalysisOutcome(
              analysis: {'is_food': false}, isFood: false, wall: Duration.zero)),
      zh.outcomeNotFoodMsg
    ),
    (
      const _Case('transient failure', PhotoOutcomeKind.failed,
          analysis: transient),
      '这张照片没能分析（AI 服务暂时限制了请求次数）—— 请稍后重新选择它。'
    ),
  ]) {
    testWidgets('a verdict landing during the exit transition is said on '
        'the root snackbar, with no dialog over Today: ${c.name}',
        (tester) async {
      final h = _Harness(c);
      await h.open(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pump(); // the exit transition starts
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(AddPhotoScreen), findsOneWidget,
          reason: 'premise: still mounted for the transition');

      await h.finish(tester);

      expect(find.text('home'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(h.said, [expected],
          reason: 'exactly one root snackbar, in the app language');
      expect(h.outcome!.kind, c.kind);
    });
  }

  testWidgets('a save landing during the exit transition is said once, on '
      'the root snackbar, with nothing over Today', (tester) async {
    final h = _Harness(const _Case('saved', PhotoOutcomeKind.saved));
    await h.open(tester);
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await h.finish(tester);

    expect(h.outcome!.kind, PhotoOutcomeKind.saved);
    expect(find.byType(AlertDialog), findsNothing);
    expect(h.said, hasLength(1));
    expect(h.byPipeline, isEmpty);
  });

  // A permanent failure stood in the dialog and on the snackbar behind it.
  for (final (name, analysis) in [
    ('a transient failure', transient),
    ('a permanent failure', rejected),
  ]) {
    testWidgets('staying on the screen: the dialog says $name, no snackbar',
        (tester) async {
      final h =
          _Harness(_Case(name, PhotoOutcomeKind.failed, analysis: analysis));
      await h.open(tester);
      await h.finish(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('分析失败'), findsOneWidget);
      expect(h.said, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });
  }

  // As once the screen is closed: Photo Coverage may not go back to the day
  // of a photo picked here.
  for (final (error, line) in [
    (
      'The server cannot analyze right now: the CLI exited 1.',
      zh.errServerFailedFinalPlay('the CLI exited 1')
    ),
    (
      'The server rejected this request (bad_model).',
      zh.errServerRejectedPlay('bad_model')
    ),
  ]) {
    testWidgets('staying on the screen: the dialog does not send the photo to '
        'Photo Coverage: $error', (tester) async {
      final h = _Harness(_Case('server', PhotoOutcomeKind.failed,
          analysis: AnalysisOutcome(error: error, wall: Duration.zero)));
      await h.open(tester);
      await h.finish(tester);

      expect(h.outcome!.retryable, isFalse, reason: 'premise: for good');
      expect(
          find.descendant(
              of: find.byType(AlertDialog), matching: find.textContaining(line)),
          findsOneWidget);
      expect(find.textContaining(zh.settingsRowCoverage), findsNothing);
    });
  }

  testWidgets('staying on the screen: a save says nothing on the snackbar',
      (tester) async {
    final h = _Harness(const _Case('saved', PhotoOutcomeKind.saved));
    await h.open(tester);
    await h.finish(tester);

    expect(h.outcome!.kind, PhotoOutcomeKind.saved);
    expect(find.text(zh.outcomeSaved), findsOneWidget,
        reason: 'the screen says it');
    expect(h.said, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  // Describe, the same exit (h1213 r3life-2): Back while the description
  // is on its way (leaving is free then), and a reply landing during the
  // exit transition pushed Edit meal over Today with its warning; a meal
  // saved there reloaded nothing. The popped screen drops the reply, as a
  // disposed one does.
  testWidgets('Describe: a reply landing during the exit transition opens '
      'no editor over Today', (tester) async {
    final executor = _HeldDescribe()
      ..nextDescribe = const DescribeOutcome(analysis: {
        'is_food': true,
        'meal_description': 'Noodles',
        'total_calories': 500,
      }, warning: 'Only the first meal is shown.');
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => AddTextScreen(
                          executor: executor,
                          dao: FakeDao(),
                          settings: FakeSettings()))),
              child: const Text('home'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('home'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('addTextField')), 'noodles');
    await tester.tap(find.byKey(const Key('addTextSend')));
    await tester.pump();
    expect(executor.describedTexts, ['noodles']);

    await tester.tap(find.byType(BackButton));
    await tester.pump(); // the exit transition starts
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(AddTextScreen), findsOneWidget,
        reason: 'premise: still mounted for the transition');

    executor.gate.complete();
    await tester.pumpAndSettle();

    expect(find.byType(AddTextScreen), findsNothing);
    expect(find.byType(MealEditorScreen), findsNothing,
        reason: 'no editor over the screen the user went back to');
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });
}

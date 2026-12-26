/// Several photos picked on Recent photos: a tap puts a photo in the line,
/// the grid stays free meanwhile, and the bar under it says how far they are.
/// A photo picked on its own is answered as it always was: its meal, or its
/// dialog, opens by itself. The line itself, with no screen, is in
/// picked_photo_queue_test.dart; the marks are in add_flow_marks_test.dart.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/core/photo_marks.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/photo/glasses.dart'
    show captureMetaFor;
import 'package:calorie_tracker/services/photo/system_photo_picker.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/lighter_model.dart';
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/picked_photo_queue.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:calorie_tracker/ui/widgets/photo_mark.dart';
import 'package:calorie_tracker/ui/widgets/picked_photos_bar.dart';
import 'package:calorie_tracker/ui/widgets/states.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

final _en = AppLocalizationsEn();
final _zh = AppLocalizationsZh();

String get _today => isoDate(DateTime.now());

PhotoOutcome _saved(int meal, String name, String kcal) =>
    PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: $name — ~$kcal kcal',
        mealName: name, kcal: kcal, mealId: meal, mealDate: _today);
final _ramen = _saved(11, 'Ramen', '600');
final _toast = _saved(12, 'Toast', '250');
PhotoOutcome _loggedOn(String day, int meal,
        {PhotoOutcomeKind kind = PhotoOutcomeKind.saved}) =>
    PhotoOutcome(kind, 'logged', mealId: meal, mealDate: day);
const _notFood = PhotoOutcome(PhotoOutcomeKind.skipped, 'not food');
const _offline = PhotoOutcome(PhotoOutcomeKind.failed, 'network or service',
    retryable: true, errorKind: AnalysisErrorKind.network);
const _badPhoto = PhotoOutcome(PhotoOutcomeKind.failed, 'bad photo',
    errorKind: AnalysisErrorKind.badPhoto);
const _otherFiles = PhotoOutcome(
    PhotoOutcomeKind.alreadyTracked, 'already logged',
    reason: otherFileReason);

/// A log that also knows what became of the library's photos.
class _Log extends FakeDao implements PhotoMarkStore {
  Map<String, PhotoMark> marks = {};

  @override
  Future<Map<String, PhotoMark>> photoMarks(
          Map<String, DateTime> takenAtById) async =>
      {...marks};
}

/// The library, with the read of an original in the test's hands.
class _Roll extends FakePicker {
  Completer<void>? hold;

  @override
  Future<IntakePhoto?> loadOriginal(RecentAsset asset) async {
    await hold?.future;
    return super.loadOriginal(asset);
  }
}

/// Android's system picker on a phone that shows the app all photos: the grid
/// is there too. It gives one photo, with no id in the library.
class _SystemPicker implements SystemPhotoPicker {
  @override
  Future<bool> hasBroadAccess() async => true;

  @override
  Future<SystemPick> pick({int max = 1, bool forLog = false}) async =>
      SystemPick(SystemPickStatus.ok, photos: [
        IntakePhoto(Uint8List.fromList(List.filled(8, 9)), '', 'picked.jpg',
            deliberate: true),
      ]);
}

/// The photo screen, whose photos wait for the answers the test gives.
class _World {
  _World({int photos = 5, FakeSettings? settings, FakeDao? store})
      : settings = settings ?? FakeSettings(),
        dao = store ?? FakeDao() {
    picker.photos = [
      for (var i = 0; i < photos; i++)
        IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a$i', '',
            capturedAt: DateTime(2026, 7, 30, 12, 5)),
    ];
    dao
      ..seed(foodMeal(id: 11, date: _today, items: [foodItem('Ramen', 600)]))
      ..seed(foodMeal(id: 12, date: _today, items: [foodItem('Toast', 250)]));
    services = makeServices(
      dao: dao,
      settings: this.settings,
      picker: picker,
      processPhoto: _process,
      announceOutcome: said.add,
      mealReveals: reveals,
      // One line for the app, as di.dart makes it.
      pickedPhotos: PickedPhotoQueue(
        loadOriginal: picker.loadOriginal,
        process: _process,
        settings: this.settings,
        announce: said.add,
      ),
    );
  }

  final FakeSettings settings;
  final FakeDao dao;
  final picker = _Roll();
  final reveals = MealReveals();
  final sent = <IntakePhoto>[];
  final said = <PhotoOutcome>[];
  final _turns = <String, Completer<PhotoOutcome>>{};
  late final UiServices services;

  Future<PhotoOutcome> _process(IntakePhoto photo) {
    sent.add(photo);
    return (_turns[photo.assetId] = Completer()).future;
  }

  List<String> get sentIds => [for (final p in sent) p.assetId];

  Future<void> answer(
          WidgetTester tester, int photo, PhotoOutcome outcome) =>
      answerTo(tester, 'a$photo', outcome);

  /// The answer is there; the test draws what follows, frame by frame.
  void answerNow(int photo, PhotoOutcome outcome) =>
      _turns.remove('a$photo')!.complete(outcome);

  /// The system picker's photo has the id ''.
  Future<void> answerTo(
      WidgetTester tester, String id, PhotoOutcome outcome) async {
    _turns.remove(id)!.complete(outcome);
    await _frames(tester);
  }
}

Finder _tile(int i) => find.byKey(Key('recentPhoto$i'));
final _bar = find.byType(PickedPhotosBar);
final _spinner = find.byKey(const Key('photoAnalyzing'));
final _retry = find.byKey(const Key('pickedPhotosRetry'));
final _view = find.byKey(const Key('pickedPhotosView'));
final _dialog = find.byType(AlertDialog);
final _dialogRetry = find.byKey(const Key('retryAnalysisButton'));
final _again = find.byKey(const Key('analyzeAgainButton'));
final _manual = find.byKey(const Key('logManuallyButton'));
final _sheet = find.byKey(const Key('mealResultSheet'));
final _done = find.byKey(const Key('mealResultDone'));
final _consent = find.byKey(const Key('aiConsentDialog'));

/// Frames for what slides in or out: a spinner never settles.
Future<void> _frames(WidgetTester tester) async {
  for (var t = 0; t < 600; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await _frames(tester);
}

/// The photo screen over a screen that says 'home'.
Future<void> _open(WidgetTester tester, _World w,
    {Size size = const Size(390, 844),
    Locale locale = const Locale('en'),
    double scale = 1,
    Brightness brightness = Brightness.light,
    EdgeInsets padding = EdgeInsets.zero,
    SystemPhotoPicker? system,
    String? day,
    ValueChanged<int>? onLogged}) async {
  await pumpApp(tester, const Scaffold(body: Center(child: Text('home'))),
      size: size,
      locale: locale,
      scale: scale,
      brightness: brightness,
      padding: padding);
  await _push(tester, w, system: system, day: day, onLogged: onLogged);
}

Future<void> _push(WidgetTester tester, _World w,
    {SystemPhotoPicker? system,
    String? day,
    ValueChanged<int>? onLogged}) async {
  unawaited(tester.state<NavigatorState>(find.byType(Navigator).first).push(
      MaterialPageRoute<void>(
          builder: (_) => AddPhotoScreen(
              services: w.services,
              systemPicker: system,
              day: day,
              onLogged: onLogged,
              clock: () => DateTime(2026, 8, 1, 9)))));
  await _frames(tester);
}

/// What the bar says: its first line, then the last answer.
List<String> _barSays(WidgetTester tester) => [
      for (final t in tester.widgetList<Text>(find.descendant(
          of: find.byKey(const Key('pickedPhotosLine')),
          matching: find.byType(Text))))
        t.data!,
    ];

/// What lies on photo [i]: 'checking', its number in the line, the icon of
/// its mark, or nothing.
Object? _on(WidgetTester tester, int i) {
  Iterable<T> lying<T extends Widget>() => tester.widgetList<T>(
      find.descendant(of: _tile(i), matching: find.byType(T)));
  if (lying<PhotoCheckingVeil>().isNotEmpty) return 'checking';
  if (lying<PhotoPlaceBadge>().isNotEmpty) {
    return lying<PhotoPlaceBadge>().single.place;
  }
  return lying<Icon>().firstOrNull?.icon;
}

void main() {
  setUpAll(loadIphoneFonts);

  group('several photos', () {
    testWidgets('three taps: one after another, with the grid free all the '
        'while; View goes to the last meal', (tester) async {
      final w = _World();
      await _open(tester, w);
      expect(_bar, findsNothing);
      await _tap(tester, _tile(0));
      expect(_on(tester, 0), 'checking');
      expect(find.byType(AnalyzingOverlay), findsNothing);
      expect(_barSays(tester),
          [_en.todayPickedChecking(1, 1), _en.pickedPhotosMoreNote]);
      await _tap(tester, _tile(1));
      await _tap(tester, _tile(2));
      expect([for (var i = 0; i < 4; i++) _on(tester, i)],
          ['checking', 2, 3, null]);
      expect(_barSays(tester).first, 'Analyzing your photos: 1 of 3');
      expect(w.sentIds, ['a0']);
      expect(w.picker.loadedOriginals, ['a0']);

      await w.answer(tester, 0, _ramen);
      expect(w.sentIds, ['a0', 'a1']);
      expect([for (var i = 0; i < 4; i++) _on(tester, i)],
          [Icons.check_rounded, 'checking', 3, null]);
      expect(_barSays(tester),
          [_en.todayPickedChecking(2, 3), 'Meal logged: Ramen — ~600 kcal']);
      await w.answer(tester, 1, _notFood);
      expect(_barSays(tester),
          ['Analyzing your photos: 3 of 3', _en.outcomeNotFoodMsg]);
      await w.answer(tester, 2, _toast);
      expect([for (var i = 0; i < 4; i++) _on(tester, i)],
          [Icons.check_rounded, Icons.no_meals_rounded, Icons.check_rounded, null]);
      expect(_barSays(tester),
          ['3 photos checked.', '2 meals logged · 1 without food']);
      expect(_spinner, findsNothing);
      expect(_sheet, findsNothing);
      expect(_dialog, findsNothing);
      expect(w.said, isEmpty);
      expect(w.sent.every((p) => p.deliberate && p.callerAnnounces), isTrue);

      await _tap(tester, _view);
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
      expect(w.reveals.waiting, const MealReveal(12));
    });

    for (final (l, says) in [
      (
        _en,
        '1 meal logged · 1 with leftovers · 1 already logged · '
            '1 without food · 1 not analyzed'
      ),
      (_zh, '已记录 1 餐 · 1 张是剩菜 · 1 张之前已记录 · 1 张没有食物 · 1 张没能分析'),
    ]) {
      testWidgets('all of them checked: what they came to, not only the last '
          'one (${l.localeName})', (tester) async {
        final w = _World();
        await _open(tester, w, locale: Locale(l.localeName));
        for (var i = 0; i < 5; i++) {
          await _tap(tester, _tile(i));
        }
        await w.answer(tester, 0, _ramen);
        await w.answer(tester, 1, _loggedOn(_today, 12,
            kind: PhotoOutcomeKind.leftoverApplied));
        await w.answer(tester, 2, _otherFiles);
        await w.answer(tester, 3, _badPhoto);
        await w.answer(tester, 4, _notFood);
        expect(_barSays(tester), [l.todayScanDone(5), says]);
        // The next line counts from the start.
        await _tap(tester, _tile(4));
        await _tap(tester, find.byKey(const Key('analyzeAgainButton')));
        await w.answer(tester, 4, _notFood);
        expect(_bar, findsNothing);
      });
    }

    testWidgets('a photo of another day: the bar names it', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(
          tester,
          0,
          const PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: Ramen',
              mealName: 'Ramen',
              kcal: '600',
              mealId: 11,
              mealDate: '2026-07-30'));
      expect(_barSays(tester).last, startsWith('Meal logged for Thursday'));
      await w.answer(tester, 1, _notFood);
    });

    testWidgets('a second tap takes a waiting photo out of the line, and the '
        'one being checked stays', (tester) async {
      final w = _World();
      await _open(tester, w);
      for (final i in [0, 1, 2]) {
        await _tap(tester, _tile(i));
      }
      await _tap(tester, _tile(1));
      expect([for (var i = 0; i < 3; i++) _on(tester, i)],
          ['checking', null, 2]);
      expect(_barSays(tester).first, 'Analyzing your photos: 1 of 2');
      await tester.tap(_tile(0), warnIfMissed: false);
      await _frames(tester);
      expect(_on(tester, 0), 'checking');
      // Picked again, it is the last.
      await _tap(tester, _tile(1));
      expect(_on(tester, 1), 3);
      await _tap(tester, _tile(1));
      await w.answer(tester, 0, _notFood);
      await w.answer(tester, 2, _notFood);
      expect(w.sentIds, ['a0', 'a2']);
      expect(w.picker.loadedOriginals, ['a0', 'a2']);
      expect(_barSays(tester).first, '2 photos checked.');
      expect(_view, findsNothing, reason: 'no meal was logged');
    });

    testWidgets('one that cannot be read is said, and the others go on',
        (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await _tap(tester, _tile(2));
      w.picker.photos = [
        for (final p in w.picker.photos)
          if (p.assetId != 'a1') p,
      ];
      await w.answer(tester, 0, _notFood);
      expect(find.text(_en.addPhotoUnreadable), findsOneWidget);
      expect(w.sentIds, ['a0', 'a2']);
      expect(_barSays(tester).first, 'Analyzing your photos: 2 of 2');
      await w.answer(tester, 2, _notFood);
      expect(_barSays(tester).first, '2 photos checked.');
    });
  });

  // It is still in iCloud, and the download has stalled.
  group('an original that does not arrive', () {
    Future<_World> stall(WidgetTester tester) async {
      final w = _World()..picker.hold = Completer<void>();
      await _open(tester, w);
      // The second tap of a double tap takes nothing out.
      await tester.tap(_tile(0));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tap(_tile(0), warnIfMissed: false);
      await _frames(tester);
      expect(_on(tester, 0), 'checking');
      expect(_barSays(tester).first, 'Analyzing the photo you picked');
      return w;
    }

    testWidgets('after a moment its tile has its number, and a tap takes it '
        'out: the next one is read and sent', (tester) async {
      final handle = tester.ensureSemantics();
      final w = await stall(tester);
      await _tap(tester, _tile(1));
      await tester.pump(PickedPhotoQueue.slowRead);
      final place =
          find.descendant(of: _tile(0), matching: find.byType(PhotoPlaceBadge));
      expect(tester.widget<PhotoPlaceBadge>(place).place, 1);
      expect(find.descendant(
              of: _tile(0), matching: find.byType(PhotoCheckingVeil)),
          findsOneWidget);
      expect(
          tester
              .getSemantics(find
                  .descendant(of: _tile(0), matching: find.byType(Semantics))
                  .first)
              .label,
          'Photo 1 of 5, Thursday, Jul 30 12:05 PM, Waiting');

      final stalled = w.picker.hold!;
      w.picker.hold = null;
      await _tap(tester, _tile(0));
      expect([for (var i = 0; i < 2; i++) _on(tester, i)], [null, 'checking']);
      expect(_barSays(tester).first, 'Analyzing the photo you picked');
      expect(w.sentIds, ['a1']);
      // It arrives after all: it is not wanted any more.
      stalled.complete();
      await _frames(tester);
      await w.answer(tester, 1, _notFood);
      expect(w.sentIds, ['a1']);
      expect(find.byType(SnackBar), findsNothing);
      handle.dispose();
    });

    testWidgets('it was the only one: the bar goes, also on a screen opened '
        'again', (tester) async {
      final w = await stall(tester);
      await _tap(tester, find.byType(BackButton));
      await _push(tester, w);
      await tester.pump(PickedPhotoQueue.slowRead);
      await _tap(tester, _tile(0));
      expect(_bar, findsNothing);
      expect(_on(tester, 0), isNull);
      w.picker.hold = null;
      await _tap(tester, _tile(0));
      expect(w.sentIds, ['a0'], reason: 'picked again');
      await w.answer(tester, 0, _notFood);
    });

    testWidgets('nobody takes it out: in the end the line goes on without it, '
        'and says so', (tester) async {
      final w = await stall(tester);
      await _tap(tester, _tile(1));
      w.picker.hold = null;
      await tester.pump(PickedPhotoQueue.longestRead);
      await _frames(tester);
      expect(find.text(_en.addPhotoUnreadable), findsOneWidget);
      expect(w.sentIds, ['a1']);
      await w.answer(tester, 1, _notFood);
      expect(_barSays(tester).first, '1 photo checked.');
    });
  });

  group('one photo', () {
    testWidgets('and nothing else: its meal opens by itself, and Done goes to '
        'its card', (tester) async {
      final w = _World();
      await _open(tester, w);
      // Another tap on the very photo is not something else, neither at once
      // nor later.
      await tester.tap(_tile(1));
      await tester.tap(_tile(1));
      await _frames(tester);
      await tester.tap(_tile(1), warnIfMissed: false);
      await _frames(tester);
      expect(w.sentIds, ['a1']);
      await w.answer(tester, 1, _ramen);
      expect(_sheet, findsOneWidget);
      expect(find.text(_en.outcomeSaved), findsOneWidget);
      expect(_bar, findsNothing);
      await _tap(tester, _done);
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(w.reveals.waiting, const MealReveal(11));
    });

    testWidgets('no food on it: the dialog opens by itself, and OK stays '
        'among the photos', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(1));
      await w.answer(tester, 1, _notFood);
      expect(_dialog, findsOneWidget);
      expect(_manual, findsOneWidget);
      expect(_again, findsNothing);
      await _tap(tester, find.text(_en.okButton));
      expect(find.byType(AddPhotoScreen), findsOneWidget);
      expect(_bar, findsNothing);
      expect(_on(tester, 1), Icons.no_meals_rounded);
    });

    testWidgets('logged by hand under a question that came up meanwhile: this '
        'screen closes, and the question waits for its answer', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(1));
      unawaited(showDialog<void>(
          context: tester.element(find.byType(AddPhotoScreen)),
          builder: (_) => const AlertDialog(title: Text('Use this server?'))));
      await _frames(tester);
      await w.answer(tester, 1, _notFood);
      await _tap(tester, _manual);
      // As its Save does.
      tester.state<NavigatorState>(find.byType(Navigator).first).pop(true);
      await _frames(tester);
      expect(find.byType(AddPhotoScreen, skipOffstage: false), findsNothing);
      expect(find.text('Use this server?').hitTestable(), findsOneWidget);
    });

    testWidgets('the user looks for the next one meanwhile: nothing opens '
        'over the grid, and its tile has the answer', (tester) async {
      final w = _World(photos: 30);
      await _open(tester, w);
      await _tap(tester, _tile(1));
      await tester.drag(find.byKey(const Key('addPhotoScroll')),
          const Offset(0, -60));
      await _frames(tester);
      await w.answer(tester, 1, _ramen);
      expect(_sheet, findsNothing);
      expect(_barSays(tester),
          ['1 photo checked.', 'Meal logged: Ramen — ~600 kcal']);
      expect(_view, findsOneWidget);

      await _tap(tester, _tile(1));
      expect(_sheet, findsOneWidget);
      expect(find.text(_en.outcomeSaved), findsOneWidget);
      await _tap(tester, _done);
      expect(find.byType(AddPhotoScreen), findsOneWidget);
      expect(w.sentIds, ['a1']);
    });

    testWidgets('another photo was opened meanwhile: nothing opens over it, '
        'nor after it', (tester) async {
      final w = _World(
          store: _Log()
            ..marks = {
              'a0': const PhotoMark(PhotoMarkKind.logged, mealId: 12),
            });
      await _open(tester, w);
      await _tap(tester, _tile(1));
      await _tap(tester, _tile(0));
      expect(_sheet, findsOneWidget);
      await w.answer(tester, 1, _ramen);
      expect(_sheet, findsOneWidget);
      expect(find.text('Toast'), findsWidgets);
      await _tap(tester, _done);
      expect(_sheet, findsNothing);
      expect(_barSays(tester).first, '1 photo checked.');
    });
  });

  group('the answer on a tile', () {
    testWidgets('no food: Analyze again sends it once more, on its own',
        (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(tester, 0, _notFood);
      await w.answer(tester, 1, _notFood);
      await _tap(tester, _tile(0));
      expect(_dialog, findsOneWidget);
      expect(find.textContaining(_en.outcomeNotFoodMsg), findsOneWidget,
          reason: 'the bar under it counts the two');
      await _tap(tester, _again);
      expect(w.sentIds, ['a0', 'a1', 'a0']);
      expect(_on(tester, 0), 'checking');
      expect(_barSays(tester).first, 'Analyzing the photo you picked');
      await w.answer(tester, 0, _ramen);
      expect(_sheet, findsOneWidget);
    });

    testWidgets('it stays while the photo waits to be asked about again: '
        'taken out of the line, it has its mark', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(tester, 0, _notFood);
      await _tap(tester, _tile(0));
      await _tap(tester, _again);
      expect(_on(tester, 0), 3);
      await _tap(tester, _tile(0));
      expect(_on(tester, 0), Icons.no_meals_rounded);
      expect(w.sentIds, ['a0', 'a1']);
      await w.answer(tester, 1, _notFood);
    });

    testWidgets('a photo that failed for good says why; the others were '
        'checked all the same', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(tester, 0, _badPhoto);
      expect(_dialog, findsNothing);
      expect(_on(tester, 0), Icons.error_outline_rounded);
      expect(w.sentIds, ['a0', 'a1']);
      await w.answer(tester, 1, _ramen);

      await _tap(tester, _tile(0));
      expect(find.descendant(
              of: _dialog, matching: find.textContaining(_en.errBadPhoto)),
          findsOneWidget);
      expect(_dialogRetry, findsNothing);
      expect(_again, findsOneWidget);
      await _tap(tester, _manual);
      expect(w.picker.loadedOriginals, ['a0', 'a1', 'a0'],
          reason: 'read again: no original is kept');
      expect(
          tester
              .widget<MealEditorScreen>(find.byType(MealEditorScreen))
              .fromPhoto
              ?.assetId,
          'a0');
    });

    testWidgets('a photo too old for its own day: the sheet on its tile says '
        'when it was taken', (tester) async {
      final w = _World();
      final bytes = Uint8List.fromList(List.filled(16, 3));
      final taken = DateTime.now().subtract(const Duration(days: 60));
      w.picker.photos = [
        IntakePhoto(bytes, 'a0', '',
            capturedAt: taken,
            capture: captureMetaFor(bytes, '', createDate: taken)),
        w.picker.photos[1],
      ];
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(tester, 0, _ramen);
      await w.answer(tester, 1, _notFood);
      await _tap(tester, _tile(0));
      expect(
          find.descendant(
              of: _sheet,
              matching: find.textContaining('more than 45 days ago, so its '
                  'meal was logged for today')),
          findsOneWidget);
    });

    testWidgets('leftovers: OK stays among the photos', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(
          tester,
          0,
          PhotoOutcome(PhotoOutcomeKind.leftoverApplied, 'cut',
              analysis: const {'total_calories': 400},
              previousAnalysis: const {'total_calories': 600},
              mealName: 'Ramen',
              kcal: '400',
              deductedKcal: 200,
              mealId: 11,
              mealDate: _today));
      expect(_on(tester, 0), Icons.restaurant_outlined);
      await w.answer(tester, 1, _notFood);
      await _tap(tester, _tile(0));
      expect(find.text(_en.outcomeLeftoverApplied), findsOneWidget);
      expect(find.byKey(const Key('undoLeftoverButton')), findsOneWidget);
      await _tap(tester, find.text(_en.okButton));
      expect(find.byType(AddPhotoScreen), findsOneWidget);
      expect(w.reveals.waiting, isNull);
      // The bar's View goes to the meal that was cut.
      await _tap(tester, _view);
      expect(w.reveals.waiting, const MealReveal(11));
    });

    /// Two photos, the first taken for leftovers of the ramen; its tile's
    /// dialog is open.
    Future<_World> leftoversOnTile(WidgetTester tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(
          tester,
          0,
          PhotoOutcome(PhotoOutcomeKind.leftoverApplied, 'cut',
              analysis: const {'total_calories': 400},
              previousAnalysis: const {'total_calories': 600},
              mealId: 11,
              mealDate: _today));
      await w.answer(tester, 1, _notFood);
      await _tap(tester, _tile(0));
      return w;
    }

    testWidgets('"Not leftovers" from a tile: the photo is sent once more, as '
        'a meal of its own', (tester) async {
      final w = await leftoversOnTile(tester);
      await _tap(tester, find.byKey(const Key('undoLeftoverButton')));
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(w.sentIds, ['a0', 'a1', 'a0']);
      expect([for (final p in w.sent) p.separateMeal], [false, false, true]);
      expect(_on(tester, 0), 'checking');
      await w.answer(tester, 0, _toast);
      expect(_sheet, findsOneWidget, reason: 'it was the only one in line');
      expect(_on(tester, 0), Icons.check_rounded);
    });

    testWidgets('"Not leftovers" from a tile, with the consent withdrawn: '
        'asked first; Not now opens the form with the photo, and the answer '
        'that was taken back is not shown again', (tester) async {
      final w = await leftoversOnTile(tester);
      w.settings.aiConsent = {};
      await _tap(tester, find.byKey(const Key('undoLeftoverButton')));
      expect(_consent, findsOneWidget);
      await _tap(tester, find.byKey(const Key('aiConsentNotNow')));
      expect(w.sentIds, ['a0', 'a1']);
      expect(
          tester
              .widget<MealEditorScreen>(find.byType(MealEditorScreen))
              .fromPhoto
              ?.assetId,
          'a0');
      await tester.pageBack();
      await _frames(tester);
      expect(find.byType(AddPhotoScreen), findsOneWidget);
      expect(_on(tester, 0), isNull);
      await _tap(tester, _tile(0));
      expect(_consent, findsOneWidget, reason: 'picked, so asked again');
    });

    testWidgets('already logged as the meal of another file: it can be sent '
        'once more, as a meal of its own', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(tester, 0, _otherFiles);
      await w.answer(tester, 1, _notFood);
      await _tap(tester, _tile(0));
      await _tap(tester, find.byKey(const Key('logSeparatelyButton')));
      expect([for (final p in w.sent) (p.assetId, p.separateMeal)],
          [('a0', false), ('a1', false), ('a0', true)]);
      await w.answer(tester, 0, _toast);
      expect(_sheet, findsOneWidget);
    });

    testWidgets('no food, on the page of a past day: a photo without a date '
        'is logged by hand on that day', (tester) async {
      final w = _World(
          store: _Log()
            ..marks = {'a0': const PhotoMark(PhotoMarkKind.noFood)});
      w.picker.photos = [
        IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a0', ''),
      ];
      await _open(tester, w, day: '2026-07-20');
      await _tap(tester, _tile(0));
      await _tap(tester, _manual);
      final form =
          tester.widget<MealEditorScreen>(find.byType(MealEditorScreen));
      expect(isoDate(form.fromPhoto!.capturedAt!), '2026-07-20');
      expect(form.initialDate, '2026-07-20');
      expect(w.sent, isEmpty);
    });

    testWidgets('its meal was deleted: the photo is picked again, and has no '
        'mark if that is refused', (tester) async {
      final w = _World(store: _Log());
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(tester, 0, _ramen);
      await w.answer(tester, 1, _notFood);
      w.dao.meals.clear();
      w.settings.aiConsent = {};
      await _tap(tester, _tile(0));
      expect(_sheet, findsNothing);
      await _tap(tester, find.byKey(const Key('aiConsentNotNow')));
      expect(_on(tester, 0), isNull);
      await _tap(tester, _tile(0));
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect(w.sentIds, ['a0', 'a1', 'a0']);
      await w.answer(tester, 0, _notFood);
    });

    testWidgets('its meal is deleted from its sheet: the mark goes with it',
        (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(tester, 0, _ramen);
      await w.answer(tester, 1, _notFood);
      await _tap(tester, _tile(0));
      expect(_sheet, findsOneWidget);
      w.dao.meals.clear();
      signalMealsChanged();
      await _frames(tester);
      expect(_sheet, findsNothing);
      expect(_on(tester, 0), isNull);
      expect(_on(tester, 1), Icons.no_meals_rounded);
    });

    testWidgets('asked for as a meal of its own, and no food on it: Analyze '
        'again asks for the same', (tester) async {
      final log = _Log()
        ..marks = {
          'a0': const PhotoMark(PhotoMarkKind.nearCopy, mealId: 11),
        };
      final w = _World(store: log);
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, find.byKey(const Key('mealResultLogSeparately')));
      expect(w.sent.single.separateMeal, isTrue);
      log.marks = {'a0': const PhotoMark(PhotoMarkKind.noFood)};
      await w.answer(tester, 0, _notFood);
      await _tap(tester, find.text(_en.okButton));
      await _tap(tester, _tile(0));
      await _tap(tester, _again);
      expect(w.sentIds, ['a0', 'a0']);
      expect(w.sent.last.separateMeal, isTrue);
      await w.answer(tester, 0, _notFood);
    });

    testWidgets('logged once more by another run since: the log is right, and '
        'the photo is not "just logged"', (tester) async {
      final log = _Log();
      final w = _World(store: log);
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(tester, 0, _ramen);
      await w.answer(tester, 1, _notFood);
      log.marks = {'a0': const PhotoMark(PhotoMarkKind.logged, mealId: 12)};
      signalMealsChanged();
      await _frames(tester);
      await _tap(tester, _tile(0));
      expect(find.descendant(of: _sheet, matching: find.text('Toast')),
          findsWidgets);
      expect(find.text(_en.outcomeAlreadyTracked), findsOneWidget);
      expect(find.text(_en.outcomeSaved), findsNothing);
    });

    testWidgets('a photo another run has is picked again', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(
          tester,
          0,
          const PhotoOutcome(PhotoOutcomeKind.inFlight, 'busy',
              retryable: true));
      expect(w.sentIds, ['a0', 'a1'], reason: 'it does not end the line');
      expect(_on(tester, 0), isNull);
      await w.answer(tester, 1, _badPhoto);
      await _tap(tester, _tile(0));
      expect(w.sentIds, ['a0', 'a1', 'a0']);
      await w.answer(tester, 0, _notFood);
      await _tap(tester, find.text(_en.okButton));
      // Its earlier answer does not outlive that either.
      await _tap(tester, _tile(1));
      await _tap(tester, _again);
      await w.answer(
          tester,
          1,
          const PhotoOutcome(PhotoOutcomeKind.inFlight, 'busy',
              retryable: true));
      await _tap(tester, find.text(_en.okButton));
      expect(_on(tester, 1), isNull);
    });
  });

  group('the line ends early', () {
    /// Three photos, the second without a connection.
    Future<_World> endAtSecond(WidgetTester tester, {_World? world}) async {
      final w = world ?? _World();
      await _open(tester, w);
      for (final i in [0, 1, 2]) {
        await _tap(tester, _tile(i));
      }
      await w.answer(tester, 0, _ramen);
      await w.answer(tester, 1, _offline);
      expect(w.sentIds, ['a0', 'a1']);
      expect(w.picker.loadedOriginals, ['a0', 'a1']);
      return w;
    }

    testWidgets('the dialog says why, once; after OK the bar keeps the '
        'reason, and its Retry goes on with the same photo', (tester) async {
      final w = await endAtSecond(tester);
      expect(_dialog, findsOneWidget);
      expect(find.text(_en.outcomeFailed), findsOneWidget);
      expect(_dialogRetry, findsOneWidget);
      // Trying again can work, so it is the main button.
      expect(tester.widget(_dialogRetry), isA<FilledButton>());
      expect(tester.widget(_manual), isA<TextButton>());
      expect(_manual, findsOneWidget);
      expect(_again, findsNothing);
      await _tap(tester, find.text(_en.okButton));
      expect(_dialog, findsNothing);
      expect(_barSays(tester),
          [_en.outcomeRetryLaterMsg(_en.reasonNetwork)]);
      expect(_spinner, findsNothing);
      expect([for (var i = 0; i < 4; i++) _on(tester, i)],
          [Icons.check_rounded, Icons.error_outline_rounded, 3, null]);

      // The dialog again, from the photo's tile.
      await _tap(tester, _tile(1));
      expect(_dialogRetry, findsOneWidget);
      await _tap(tester, find.text(_en.okButton));

      await _tap(tester, _retry);
      expect(w.sentIds, ['a0', 'a1', 'a1']);
      expect(identical(w.sent[1], w.sent[2]), isTrue);
      expect(w.picker.loadedOriginals, ['a0', 'a1']);
      expect(_barSays(tester),
          [_en.todayPickedChecking(2, 3), 'Meal logged: Ramen — ~600 kcal']);
      await w.answer(tester, 1, _toast);
      await w.answer(tester, 2, _notFood);
      expect(_barSays(tester).first, '3 photos checked.');
      expect(_dialog, findsNothing);
      expect(_sheet, findsNothing);
      expect(w.said, isEmpty);
    });

    testWidgets("the dialog's Retry does the same", (tester) async {
      final w = await endAtSecond(tester);
      await _tap(tester, _dialogRetry);
      expect(w.sentIds, ['a0', 'a1', 'a1']);
      // The same again: said again.
      await w.answer(tester, 1, _offline);
      expect(_dialog, findsOneWidget);
      await _tap(tester, _dialogRetry);
      await w.answer(tester, 1, _notFood);
      await w.answer(tester, 2, _notFood);
      expect(_barSays(tester).first, '3 photos checked.');
    });

    testWidgets('Retry shows that it tries, also when that is over at once',
        (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await w.answer(tester, 0, _offline);
      await tester.tap(_dialogRetry);
      await tester.pump();
      expect(w.sentIds, ['a0', 'a0']);
      w.answerNow(0, _offline);
      await tester.pump(const Duration(milliseconds: 400));
      expect(_dialog, findsNothing);
      expect(_barSays(tester).first, 'Analyzing the photo you picked');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(_dialog, findsOneWidget);
      expect(_retry, findsOneWidget);
      // A meal is not kept waiting.
      await tester.tap(_dialogRetry);
      await tester.pump();
      w.answerNow(0, _ramen);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_sheet, findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('logged by hand: the photos behind it still wait, so this '
        'screen stays', (tester) async {
      final w = await endAtSecond(tester);
      await _tap(tester, _manual);
      expect(w.picker.loadedOriginals, ['a0', 'a1'],
          reason: 'it is in memory');
      expect(
          identical(
              tester
                  .widget<MealEditorScreen>(find.byType(MealEditorScreen))
                  .fromPhoto,
              w.sent.last),
          isTrue);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop(true);
      await _frames(tester);
      expect(find.byType(AddPhotoScreen), findsOneWidget);
      expect(_on(tester, 2), 2);
      await _tap(tester, _retry);
      expect(w.sentIds, ['a0', 'a1', 'a2']);
      await w.answer(tester, 2, _notFood);
      expect(_barSays(tester).first, '2 photos checked.');
    });

    // Android with access to all photos: the grid, and the system picker
    // over it. A photo from there closes this screen once it is done with.
    for (final (what, outcome, close) in [
      ('its meal', _toast, _done),
      (
        'its dialog, when the meal cannot be read back',
        _saved(99, 'Toast', '250'),
        find.text(_en.okButton)
      ),
      (
        'leftovers',
        const PhotoOutcome(
            PhotoOutcomeKind.leftoverApplied, 'Leftovers deducted: Ramen',
            mealId: 11, mealDate: '2026-07-31'),
        find.text(_en.okButton)
      ),
    ]) {
      testWidgets('a photo from the system picker is answered meanwhile '
          '($what): the ones in line still wait, so this screen stays',
          (tester) async {
        final w = _World();
        await _open(tester, w, system: _SystemPicker());
        for (final i in [0, 1, 2]) {
          await _tap(tester, _tile(i));
        }
        await w.answer(tester, 0, _offline);
        await _tap(tester, find.text(_en.okButton));
        await _tap(tester, find.byKey(const Key('addChooseAllPhotos')));
        expect(w.sentIds, ['a0', '']);
        await w.answerTo(tester, '', outcome);
        await _tap(tester, close);
        expect(find.byType(AddPhotoScreen), findsOneWidget);
        expect(w.reveals.waiting, isNull);
        expect([for (var i = 0; i < 3; i++) _on(tester, i)],
            [Icons.error_outline_rounded, 2, 3]);
        await _tap(tester, _retry);
        await w.answer(tester, 0, _notFood);
        await w.answer(tester, 1, _notFood);
        await w.answer(tester, 2, _notFood);
        expect(w.sentIds, ['a0', '', 'a0', 'a1', 'a2']);
      });
    }

    testWidgets('a photo from the system picker is already logged as the meal '
        'of another file: it is sent once more, as a meal of its own',
        (tester) async {
      final w = _World();
      await _open(tester, w, system: _SystemPicker());
      await _tap(tester, find.byKey(const Key('addChooseAllPhotos')));
      await w.answerTo(tester, '', _otherFiles);
      await _tap(tester, find.byKey(const Key('logSeparatelyButton')));
      expect([for (final p in w.sent) p.separateMeal], [false, true]);
      // The same try, not the one before.
      await w.answerTo(tester, '', _offline);
      await _tap(tester, _dialogRetry);
      expect(w.sent.last.separateMeal, isTrue);
    });

    testWidgets('it was the last one: logged by hand, this screen closes',
        (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await w.answer(tester, 0, _offline);
      await _tap(tester, _manual);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop(true);
      await _frames(tester);
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('while the user looks at a meal: no dialog over it, and the '
        'bar says it', (tester) async {
      final w = _World();
      await _open(tester, w);
      for (final i in [0, 1, 2]) {
        await _tap(tester, _tile(i));
      }
      await w.answer(tester, 0, _ramen);
      await _tap(tester, _tile(0));
      expect(_sheet, findsOneWidget);
      await w.answer(tester, 1, _offline);
      expect(_dialog, findsNothing);
      await _tap(tester, _done);
      expect(_dialog, findsNothing);
      expect(_barSays(tester),
          [_en.outcomeRetryLaterMsg(_en.reasonNetwork)]);
      expect(_retry, findsOneWidget);
    });

    testWidgets('while another photo is read for the form: no dialog comes '
        'over it either', (tester) async {
      final w = _World();
      await _open(tester, w);
      for (final i in [0, 1, 2]) {
        await _tap(tester, _tile(i));
      }
      await w.answer(tester, 0, _notFood);
      await _tap(tester, _tile(0));
      w.picker.hold = Completer();
      await _tap(tester, _manual);
      expect(find.byType(LoadingState), findsOneWidget);
      await w.answer(tester, 1, _offline);
      expect(_dialog, findsNothing);
      w.picker.hold!.complete();
      await _frames(tester);
      expect(find.byType(MealEditorScreen), findsOneWidget);
      await tester.pageBack();
      await _frames(tester);
      expect(_dialog, findsNothing);
      expect(_retry, findsOneWidget);
    });

    testWidgets('while the user types a meal: nor over the form',
        (tester) async {
      final w = _World();
      await _open(tester, w);
      for (final i in [0, 1, 2]) {
        await _tap(tester, _tile(i));
      }
      await w.answer(tester, 0, _notFood);
      await _tap(tester, _tile(0));
      await _tap(tester, _manual);
      expect(find.byType(MealEditorScreen), findsOneWidget);
      await w.answer(tester, 1, _offline);
      expect(_dialog, findsNothing);
      expect(find.byType(MealEditorScreen), findsOneWidget);
      await tester.pageBack();
      await _frames(tester);
      expect(_dialog, findsNothing);
      expect(_retry, findsOneWidget);
    });

    testWidgets('another photo is picked: it goes on without the one that '
        'failed, whose tile keeps the answer', (tester) async {
      final w = await endAtSecond(tester);
      await _tap(tester, find.text(_en.okButton));
      await _tap(tester, _tile(3));
      expect(w.sentIds, ['a0', 'a1', 'a2']);
      expect([for (var i = 0; i < 4; i++) _on(tester, i)],
          [Icons.check_rounded, Icons.error_outline_rounded, 'checking', 3]);
      await w.answer(tester, 2, _notFood);
      await w.answer(tester, 3, _notFood);
      expect(_barSays(tester).first, '3 photos checked.');
      await _tap(tester, _tile(1));
      expect(find.descendant(
              of: _dialog,
              matching: find.textContaining(_en.reasonNetwork)),
          findsOneWidget);
      expect(_again, findsNothing, reason: 'Retry says it already');
      await _tap(tester, _dialogRetry);
      expect(w.sentIds, ['a0', 'a1', 'a2', 'a3', 'a1']);
      await w.answer(tester, 1, _ramen);
      expect(_sheet, findsOneWidget, reason: 'it was picked on its own');
    });

    testWidgets('it was the last of several: the next pick still belongs to '
        'them, and its answer is on the bar', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(tester, 0, _notFood);
      await w.answer(tester, 1, _offline);
      await _tap(tester, find.text(_en.okButton));
      await _tap(tester, _tile(2));
      expect(_barSays(tester).first, 'Analyzing your photos: 2 of 2');
      await w.answer(tester, 2, _ramen);
      expect(_sheet, findsNothing);
      expect(_barSays(tester).first, '2 photos checked.');
    });

    testWidgets('a single photo: after OK the bar keeps its Retry, and the '
        'answer opens by itself again', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await w.answer(tester, 0, _offline);
      expect(_dialog, findsOneWidget);
      await _tap(tester, find.text(_en.okButton));
      await _tap(tester, _retry);
      expect(w.sentIds, ['a0', 'a0']);
      await w.answer(tester, 0, _ramen);
      expect(_sheet, findsOneWidget);
    });

    for (final (locale, l) in <(Locale, AppLocalizations)>[
      (const Locale('en'), _en),
      (const Locale('zh'), _zh),
    ]) {
      testWidgets("the day's quota is used up: the bar says until when, as "
          'the dialog does (${locale.languageCode})', (tester) async {
        final w = _World();
        await _open(tester, w, locale: locale);
        await _tap(tester, _tile(0));
        await _tap(tester, _tile(1));
        final until = DateTime.now().add(const Duration(hours: 3));
        w.settings
          ..model = lighterGeminiModel // so there is none to offer
          ..isQuotaPaused = true
          ..quotaPauseUntil = until;
        await w.answer(tester, 0, _notFood);
        final said = l.outcomeQuotaPausedPickMsg(dayTimeLabel(l, until));
        expect(find.descendant(of: _dialog, matching: find.text(said)),
            findsOneWidget);
        expect(_dialogRetry, findsNothing);
        expect(w.sentIds, ['a0'], reason: 'the second is not even read');
        expect(w.picker.loadedOriginals, ['a0']);
        await _tap(tester, find.text(l.okButton));
        expect(_barSays(tester), [said]);
        expect(_on(tester, 1), Icons.error_outline_rounded);
        // It was never read: Log manually reads it now.
        await _tap(tester, _tile(1));
        await _tap(tester, _manual);
        expect(w.picker.loadedOriginals, ['a0', 'a1']);
        expect(find.byType(MealEditorScreen), findsOneWidget);
        await _tap(tester, find.byType(BackButton));
        // The pause is over: the bar is the way on.
        w.settings.isQuotaPaused = false;
        await _tap(tester, _retry);
        expect(w.sentIds, ['a0', 'a1']);
        await w.answer(tester, 1, _notFood);
        expect(_barSays(tester).first, l.todayScanDone(2));
      });

      testWidgets('or the bar offers the lighter model, and the tap goes on '
          'with it (${locale.languageCode})', (tester) async {
        final w = _World();
        await _open(tester, w, locale: locale);
        for (var i = 0; i < 3; i++) {
          await _tap(tester, _tile(i));
        }
        final until = DateTime.now().add(const Duration(hours: 3));
        final before = w.settings.model;
        w.settings
          ..isQuotaPaused = true
          ..quotaPauseUntil = until;
        await w.answer(tester, 0, _notFood);
        final said = l.outcomeQuotaPausedLighterMsg(
            before, dayTimeLabel(l, until), lighterGeminiModel);
        if (_dialog.evaluate().isNotEmpty) {
          await _tap(tester, find.text(l.okButton));
        }
        expect(w.settings.model, before, reason: 'only a tap changes it');
        expect(_barSays(tester), [said]);
        expect(_retry, findsNothing, reason: 'it could send nothing');

        // The fake does not end the pause with the model, as AppSettings does.
        final use = find.byKey(const Key('pickedPhotosUseLighter'));
        w.settings.addListener(() => w.settings.isQuotaPaused = false);
        // The words over it fill the bar in the test font.
        await tester.ensureVisible(use);
        await _frames(tester);
        await _tap(tester, use);
        expect(w.settings.model, lighterGeminiModel);
        expect(w.sentIds, ['a0', 'a1']);
        await w.answer(tester, 1, _notFood);
        await w.answer(tester, 2, _notFood);
        expect(w.sentIds, ['a0', 'a1', 'a2']);
        expect(_barSays(tester).first, l.todayScanDone(3));
      });
    }
  });

  group('the consent question', () {
    testWidgets('is asked again for the next photo once the recipient is not '
        'allowed; Not now leaves the line as it is', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      w.settings.aiConsent = {};
      await _tap(tester, _tile(1));
      expect(_consent, findsOneWidget);
      await _tap(tester, find.byKey(const Key('aiConsentNotNow')));
      expect(_on(tester, 1), isNull);
      expect(_barSays(tester).first, 'Analyzing the photo you picked');
      await _tap(tester, _tile(1));
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect(_on(tester, 1), 2);
      await w.answer(tester, 0, _notFood);
      await w.answer(tester, 1, _notFood);
    });

    testWidgets("comes before the bar's Retry", (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await w.answer(
          tester,
          0,
          const PhotoOutcome(PhotoOutcomeKind.failed, 'not allowed',
              retryable: true, reason: notAllowedReason));
      await _tap(tester, find.text(_en.okButton));
      w.settings.aiConsent = {};
      await _tap(tester, _retry);
      expect(_consent, findsOneWidget);
      await _tap(tester, find.byKey(const Key('aiConsentNotNow')));
      expect(w.sentIds, ['a0']);
      await _tap(tester, _retry);
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect(w.sentIds, ['a0', 'a0']);
      await w.answer(tester, 0, _notFood);
    });
  });

  group('the user leaves', () {
    testWidgets('the line goes on, each answer is said once, and the screen '
        'opened again shows it as it stands', (tester) async {
      final w = _World();
      await _open(tester, w);
      for (final i in [0, 1, 2]) {
        await _tap(tester, _tile(i));
      }
      await _tap(tester, find.byType(BackButton));
      expect(find.byType(AddPhotoScreen), findsNothing);
      await w.answer(tester, 0, _ramen);
      expect(w.said, [_ramen]);
      expect(w.sentIds, ['a0', 'a1']);
      expect(tester.takeException(), isNull);

      await _push(tester, w);
      expect(_barSays(tester),
          [_en.todayPickedChecking(2, 3), 'Meal logged: Ramen — ~600 kcal']);
      expect([for (var i = 0; i < 3; i++) _on(tester, i)],
          [null, 'checking', 3],
          reason: 'this log does not say what became of a photo');
      await w.answer(tester, 1, _toast);
      expect(_sheet, findsNothing, reason: 'it was not picked just now');
      await _tap(tester, find.byType(BackButton));
      await w.answer(tester, 2, _notFood);
      expect(w.said, [_ramen, _notFood]);

      await _push(tester, w);
      expect(_bar, findsNothing, reason: 'all of it was said');
    });

    testWidgets('and the line ends early: said once, with the photos that '
        'wait', (tester) async {
      final w = _World();
      await _open(tester, w);
      for (final i in [0, 1, 2]) {
        await _tap(tester, _tile(i));
      }
      await _tap(tester, find.byType(BackButton));
      await w.answer(tester, 0, _offline);
      expect(_dialog, findsNothing);
      expect(
          outcomeSnackbar(_en, w.said.single),
          'Not analyzed yet (network or service issue). The 3 photos wait on '
          'Today.');
      expect(outcomeSnackbar(_zh, w.said.single),
          '还没有分析（网络或服务问题）。3 张照片在「今天」等待重试。');
      expect(w.sentIds, ['a0']);
      await _push(tester, w);
      expect(_bar, findsOneWidget);
      expect(_on(tester, 1), 2);
    });

    testWidgets('while the line stands still: nothing more is said, and the '
        'screen opened again has it, with Retry', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _tile(1));
      await w.answer(tester, 0, _offline);
      await _tap(tester, find.text(_en.okButton));
      await _tap(tester, find.byType(BackButton));
      expect(w.said, isEmpty);
      await _push(tester, w);
      expect(w.sentIds, ['a0']);
      await _tap(tester, find.byKey(const Key('pickedPhotosRetry')));
      expect(w.sentIds, ['a0', 'a0']);
      await w.answer(tester, 0, _notFood);
      expect(w.sentIds, ['a0', 'a0', 'a1']);
      await w.answer(tester, 1, _notFood);
    });
  });

  // The page of a day, opened from History, is under this screen and shows
  // its own meals.
  group("View on the bar, opened from a day's page", () {
    for (final (what, date, goesTo) in [
      ('the meal is on that day: only this screen closes', '2026-07-20', null),
      ('on another day: the app goes there', '2026-07-19', const MealReveal(12)),
      ('it was deleted since: only this screen closes', null, null),
    ]) {
      testWidgets(what, (tester) async {
        final w = _World();
        await _open(tester, w, day: '2026-07-20');
        await _tap(tester, _tile(0));
        await _tap(tester, _tile(1));
        await w.answer(tester, 0, _notFood);
        await w.answer(tester, 1, _toast);
        await w.dao.deleteMeal(12);
        if (date != null) {
          w.dao.seed(
              foodMeal(id: 12, date: date, items: [foodItem('Toast', 250)]));
        }
        await _tap(tester, _view);
        expect(find.byType(AddPhotoScreen), findsNothing);
        expect(find.text('home'), findsOneWidget);
        expect(w.reveals.waiting, goesTo);
      });
    }

    testWidgets('as the answers come, the page hears of the meals of its day, '
        'to ring the last one, and of no other', (tester) async {
      final heard = <int>[];
      final w = _World();
      await _open(tester, w, day: '2026-07-20', onLogged: heard.add);
      for (final i in [0, 1, 2, 3]) {
        await _tap(tester, _tile(i));
      }
      await w.answer(tester, 0, _loggedOn('2026-07-20', 11));
      expect(heard, [11]);
      await w.answer(tester, 1, _loggedOn('2026-07-19', 12));
      await w.answer(tester, 2, _notFood);
      expect(heard, [11]);
      await w.answer(
          tester,
          3,
          _loggedOn('2026-07-20', 12, kind: PhotoOutcomeKind.leftoverApplied));
      expect(heard, [11, 12]);
      // Going back tells it nothing twice.
      await _tap(tester, find.byType(BackButton));
      expect(heard, [11, 12]);
    });
  });

  group('the bar', () {
    testWidgets('a screen reader hears each answer, and where a photo is',
        (tester) async {
      final handle = tester.ensureSemantics();
      final w = _World();
      await _open(tester, w);
      for (final i in [0, 1, 2]) {
        await _tap(tester, _tile(i));
      }
      String label(int i) => tester
          .getSemantics(find
              .descendant(of: _tile(i), matching: find.byType(Semantics))
              .first)
          .label;
      expect(label(0),
          'Photo 1 of 5, Thursday, Jul 30 12:05 PM, ${_en.analyzing}');
      expect(label(1), 'Photo 2 of 5, Thursday, Jul 30 12:05 PM, Waiting');
      expect(label(3), 'Photo 4 of 5, Thursday, Jul 30 12:05 PM');
      await w.answer(tester, 0, _ramen);
      final line = tester.getSemantics(find.byKey(const Key('pickedPhotosLine')));
      expect(line,
          isSemantics(isLiveRegion: true, 
              label: 'Analyzing your photos: 2 of 3\n'
              'Meal logged: Ramen — ~600 kcal'));
      await w.answer(tester, 1, _notFood);
      await w.answer(tester, 2, _notFood);
      handle.dispose();
    });

    testWidgets('a snackbar is shown above it', (tester) async {
      final w = _World();
      await _open(tester, w, padding: const EdgeInsets.only(bottom: 34));
      await _tap(tester, _tile(0));
      ScaffoldMessenger.of(tester.element(find.byType(AddPhotoScreen)))
          .showSnackBar(const SnackBar(content: Text('news')));
      await _frames(tester);
      final bar = tester.getRect(_bar);
      expect(bar.bottom, 844);
      expect(tester.getRect(find.byType(SnackBar)).bottom,
          lessThanOrEqualTo(bar.top));
      expect(tester.getRect(find.byKey(const Key('pickedPhotosLine'))).bottom,
          lessThanOrEqualTo(844 - 34));
      await w.answer(tester, 0, _notFood);
      await tester.pump(const Duration(seconds: 5));
      await _frames(tester);
    });

    for (final (locale, l) in <(Locale, AppLocalizations)>[
      (const Locale('en'), _en),
      (const Locale('zh'), _zh),
    ]) {
      testWidgets('the largest text on a small phone: a row of photos stays in '
          'view, and Retry is in reach (${locale.languageCode})',
          (tester) async {
        final w = _World(photos: 30);
        await _open(tester, w,
            locale: locale, size: const Size(320, 568), scale: 3.12);
        final grid = find.byKey(const Key('addPhotoScroll'));
        await tester.scrollUntilVisible(_tile(1), 100,
            scrollable: find.descendant(
                of: grid, matching: find.byType(Scrollable)));
        await _frames(tester);
        await _tap(tester, _tile(0));
        await _tap(tester, _tile(1));
        expect(tester.takeException(), isNull);
        void expectRoom() {
          final bar = tester.getRect(_bar);
          expect(bar.height, lessThanOrEqualTo(568 * 0.4 + 0.01));
          expect(bar.bottom, 568);
          final free = tester.getRect(grid);
          expect(free.bottom, bar.top);
          expect(free.height, greaterThan(tester.getSize(_tile(1)).height));
        }

        expectRoom();
        await w.answer(tester, 0, _offline);
        // The dialog is not what is measured here, and its three buttons
        // are too tall for this screen in the test font, which is wider.
        if (!haveIphoneFonts) tester.takeException();
        await _tap(tester, find.text(l.okButton));
        expect(tester.takeException(), isNull);
        expectRoom();
        final text = find.byKey(const Key('pickedPhotosText'));
        expect(tester.getRect(_retry).top,
            greaterThanOrEqualTo(tester.getRect(text).bottom));
        await tester.scrollUntilVisible(_retry, 60,
            scrollable:
                find.descendant(of: _bar, matching: find.byType(Scrollable)));
        await _frames(tester);
        await _tap(tester, _retry);
        expect(w.sentIds, ['a0', 'a0']);
        await w.answer(tester, 0, _notFood);
        await w.answer(tester, 1, _notFood);
      });
    }

    for (final locale in const [Locale('en'), Locale('zh')]) {
      testWidgets('the largest text: the photos stay in reach while one is '
          'checked, and the tip stands under them (${locale.languageCode})',
          (tester) async {
        final w = _World(photos: 4);
        await _open(tester, w,
            locale: locale, size: const Size(375, 667), scale: 53 / 17);
        final hint = find.byKey(const Key('addPhotosHint'));
        final tip = find.byKey(const Key('scaleReferenceTip'));
        expect(tester.getRect(hint).bottom,
            lessThanOrEqualTo(tester.getRect(_tile(0)).top));
        await _tap(tester, _tile(0));
        expect(find.byKey(const Key('pickedPhotosLast')), findsNothing);
        expect(_tile(0).hitTestable(), findsOneWidget);
        await _tap(tester, _tile(1));
        expect(_on(tester, 1), 2, reason: 'more can be tapped');
        await tester.scrollUntilVisible(tip, 100,
            scrollable: find.descendant(
                of: find.byKey(const Key('addPhotoScroll')),
                matching: find.byType(Scrollable)));
        expect(tester.takeException(), isNull);
        await w.answer(tester, 0, _notFood);
        // An answer is said at this size too.
        expect(find.byKey(const Key('pickedPhotosLast')), findsOneWidget);
        await w.answer(tester, 1, _notFood);
      }, skip: !haveIphoneFonts); // whether the photos have room is measured
    }

    for (final brightness in Brightness.values) {
      testWidgets('readable in ${brightness.name} mode', (tester) async {
        final w = _World();
        await _open(tester, w, brightness: brightness);
        await _tap(tester, _tile(0));
        await _tap(tester, _tile(1));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await w.answer(tester, 0, _offline);
        await _tap(tester, find.text(_en.okButton));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await _tap(tester, _retry);
        await w.answer(tester, 0, _ramen);
        await w.answer(tester, 1, _notFood);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      });
    }

    testWidgets('the number of a waiting photo grows with the text, by half '
        'at most, and holds two figures', (tester) async {
      Future<Size> at(double scale, int place) async {
        await pumpApp(
            tester, Center(child: PhotoPlaceBadge(place)),
            scale: scale);
        expect(tester.takeException(), isNull);
        return tester.getSize(find.byType(PhotoPlaceBadge));
      }

      expect(await at(1, 2), const Size(24, 24));
      expect(await at(3.12, 2), const Size(36, 36));
      expect(await at(1, 24), const Size(24, 24));
    });
  });
}

// Today's row for the photos picked in Recent photos: a spinner and how far
// they are while they are analyzed, after that screen was left.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/services/photo/system_photo_picker.dart';
import 'package:calorie_tracker/ui/app.dart' show HomeShell;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/picked_photo_queue.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart' show AddPhotoScreen;
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/services.dart' show RecentAsset;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

const _row = Key('pickedPhotosRow');

/// The phone's own picker, for an app that may not see all photos.
class _PhonePicker implements SystemPhotoPicker {
  @override
  Future<bool> hasBroadAccess() async => false;

  @override
  Future<SystemPick> pick({int max = 1, bool forLog = false}) async =>
      SystemPick(SystemPickStatus.ok, photos: [
        IntakePhoto(Uint8List(0), '', 'p.jpg', deliberate: true),
      ]);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

void main() {
  late List<Completer<PhotoOutcome>> turns;
  late PickedPhotoQueue line;
  late FakeSettings settings;

  setUp(() {
    turns = [];
    settings = FakeSettings();
    line = PickedPhotoQueue(
        loadOriginal: (a) async => IntakePhoto(
            Uint8List(0), a.id, a.fileName,
            capturedAt: DateTime.now(), deliberate: true),
        process: (_) {
          final turn = Completer<PhotoOutcome>();
          turns.add(turn);
          return turn.future;
        },
        settings: settings);
  });

  void pick(int n) {
    for (var i = 0; i < n; i++) {
      line.add(RecentAsset('a$i', 'IMG_$i.HEIC', DateTime.now()),
          onUnreadable: () {});
    }
  }

  Future<void> some(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpShell(WidgetTester tester, {String lang = 'en'}) =>
      pumpApp(
          tester,
          HomeShell(
              services: makeServices(settings: settings, pickedPhotos: line)),
          locale: Locale(lang));

  for (final (lang, one, second) in const [
    (
      'en',
      'Analyzing the photo you picked',
      'Analyzing your photos: 2 of 3'
    ),
    ('zh', '正在分析你选的照片', '正在分析照片：第 2 张，共 3 张'),
  ]) {
    testWidgets('$lang: it comes with the photos, counts them and goes with '
        'the last', (tester) async {
      await pumpShell(tester, lang: lang);
      expect(find.byKey(_row), findsNothing);
      expect(find.byKey(const Key('todayEmpty')), findsOneWidget);

      pick(1);
      await some(tester);
      expect(find.text(one), findsOneWidget);
      expect(find.byKey(const Key('todayEmpty')), findsNothing,
          reason: 'not "No meals logged yet" while one is on its way');
      turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
      await some(tester);
      expect(find.byKey(_row), findsNothing);
      expect(find.byKey(const Key('todayEmpty')), findsOneWidget);

      pick(3);
      await some(tester);
      turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
      await some(tester);
      expect(find.text(second), findsOneWidget);
      for (var left = 2; left > 0; left--) {
        turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
        await some(tester);
      }
      expect(find.byKey(_row), findsNothing);
    });
  }

  testWidgets('a tap opens Recent photos', (tester) async {
    await pumpShell(tester);
    pick(1);
    await some(tester);
    await tester.tap(find.byKey(_row));
    await some(tester);
    expect(find.byType(AddPhotoScreen), findsOneWidget);
    turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
    await some(tester);
  });

  testWidgets('a photo of the phone\'s own picker has a row too, which is no '
      'button', (tester) async {
    final verdict = Completer<PhotoOutcome>();
    final services = makeServices(
        settings: settings,
        pickedPhotos: line,
        processPhoto: (_) => verdict.future);
    await pumpApp(tester, HomeShell(services: services));
    final nav = Navigator.of(tester.element(find.byType(HomeShell)));
    unawaited(nav.push(MaterialPageRoute<void>(
        builder: (_) =>
            AddPhotoScreen(services: services, systemPicker: _PhonePicker()))));
    await some(tester);
    nav.pop();
    await some(tester);
    expect(find.text('Analyzing the photo you picked'), findsOneWidget);
    expect(find.byKey(const Key('todayEmpty')), findsNothing);
    // Its page would open the picker a second time.
    await tester.tap(find.byKey(_row));
    await some(tester);
    expect(find.byType(AddPhotoScreen), findsNothing);

    verdict.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
    await some(tester);
    expect(find.byKey(_row), findsNothing);
    expect(find.byKey(const Key('todayEmpty')), findsOneWidget);
  });

  const offline = PhotoOutcome(PhotoOutcomeKind.failed, 'offline',
      retryable: true, errorKind: AnalysisErrorKind.network);
  const waiting = Key('pickedWaitingRow');
  const retry = Key('pickedWaitingRetry');

  /// [n] photos that could not be sent, their screen left.
  Future<void> leftWaiting(WidgetTester tester, int n,
      {PhotoOutcome outcome = offline}) async {
    pick(n);
    await some(tester);
    turns.last.complete(outcome);
    await some(tester);
  }

  for (final (lang, one, several) in const [
    (
      'en',
      '1 picked photo not analyzed yet',
      '3 picked photos not analyzed yet'
    ),
    ('zh', '你选的 1 张照片还没有分析', '你选的 3 张照片还没有分析'),
  ]) {
    testWidgets('$lang: no connection: the photos wait here, and Retry sends '
        'them', (tester) async {
      await pumpShell(tester, lang: lang);
      await leftWaiting(tester, 3);
      expect(find.byKey(waiting), findsOneWidget);
      expect(find.text(several), findsOneWidget);
      expect(
          find.text(
              lang == 'en' ? 'Network or service issue.' : '网络或服务问题。'),
          findsOneWidget);
      expect(find.byKey(_row), findsNothing);
      await tester.tap(find.byKey(retry));
      await some(tester);
      expect(find.byKey(waiting), findsNothing);
      expect(find.byKey(_row), findsOneWidget);
      for (var left = 3; left > 0; left--) {
        turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
        await some(tester);
      }
      expect(turns, hasLength(4));
      expect(find.byKey(_row), findsNothing);

      await leftWaiting(tester, 1);
      expect(find.text(one), findsOneWidget);
    });
  }

  testWidgets('the daily limit: the way to the photos, where the lighter model '
      'is', (tester) async {
    await pumpShell(tester);
    settings.isQuotaPaused = true;
    await leftWaiting(tester, 1,
        outcome: const PhotoOutcome(PhotoOutcomeKind.failed, 'limit',
            retryable: true, errorKind: AnalysisErrorKind.quotaPaused));
    expect(find.byKey(retry), findsNothing);
    await tester.tap(find.byKey(const Key('pickedWaitingShow')));
    await some(tester);
    expect(find.byType(AddPhotoScreen), findsOneWidget);
  });

  testWidgets('the key was removed while they wait: the row says so, with the '
      'one button that sets up the AI', (tester) async {
    await pumpShell(tester);
    await leftWaiting(tester, 2);
    expect(find.byKey(const Key('todayEmpty')), findsNothing,
        reason: 'not "No meals logged yet" over photos that wait');
    settings
      ..apiKey = ''
      ..notifyListeners();
    await some(tester);
    expect(find.text('Network or service issue.'), findsNothing);
    expect(find.byKey(retry), findsNothing);
    expect(find.text('Set up AI'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pickedWaitingFix')));
    await some(tester);
    expect(find.byType(ApiKeyProviderPage), findsOneWidget);
    settings.apiKey = 'a-key';
    Navigator.of(tester.element(find.byType(ApiKeyProviderPage))).pop();
    await some(tester);
    expect(turns, hasLength(2));
    turns.last.complete(offline);
    await some(tester);
  });

  testWidgets('the daily limit is reached while they wait, then over: the row '
      'and the bar of Recent photos say what holds now', (tester) async {
    await pumpShell(tester);
    await leftWaiting(tester, 1);
    settings
      ..quotaPauseUntil = DateTime.now().add(const Duration(hours: 3))
      ..isQuotaPaused = true
      ..notifyListeners();
    await some(tester);
    expect(find.text('Network or service issue.'), findsNothing);
    await tester.tap(find.byKey(const Key('pickedWaitingShow')));
    await some(tester);
    expect(find.byKey(const Key('pickedPhotosUseLighter')), findsOneWidget);
    Navigator.of(tester.element(find.byType(AddPhotoScreen))).pop();
    await some(tester);

    line.clear();
    await leftWaiting(tester, 1,
        outcome: const PhotoOutcome(PhotoOutcomeKind.failed, 'limit',
            retryable: true, errorKind: AnalysisErrorKind.quotaPaused));
    settings
      ..isQuotaPaused = false
      ..quotaPauseUntil = null
      ..notifyListeners();
    await some(tester);
    expect(find.byKey(retry), findsOneWidget);
    expect(find.text('This photo has not been sent yet.'), findsOneWidget);
  });

  testWidgets('a double tap on Retry does not open the page of the photos',
      (tester) async {
    await pumpShell(tester);
    await leftWaiting(tester, 1);
    final at = tester.getCenter(find.byKey(retry));
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(at);
    await some(tester);
    expect(find.byType(AddPhotoScreen), findsNothing);
    expect(turns, hasLength(2));
    turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
    await some(tester);
  });

  testWidgets('Retry asks for the consent first; Not now sends nothing, and '
      'they still wait', (tester) async {
    await pumpShell(tester);
    await leftWaiting(tester, 1);
    settings.aiConsent = {};
    await tester.tap(find.byKey(retry));
    await some(tester);
    await tester.tap(find.byKey(const Key('aiConsentNotNow')));
    await some(tester);
    expect(turns, hasLength(1));
    expect(find.byKey(waiting), findsOneWidget);
  });

  testWidgets('the x takes them away, and Undo puts them back',
      (tester) async {
    await pumpShell(tester);
    await leftWaiting(tester, 2);
    await tester.tap(find.byKey(const Key('pickedWaitingRemove')));
    await some(tester);
    expect(find.byKey(waiting), findsNothing);
    expect(find.text('These photos will not be logged.'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await some(tester);
    expect(find.byKey(waiting), findsOneWidget);
    expect(line.unanswered, 2);
    expect(turns, hasLength(1));
  });

  testWidgets('a refused key: Fix opens its page; back with another key the '
      'photo goes on, without one it still waits', (tester) async {
    await pumpShell(tester);
    await leftWaiting(tester, 1,
        outcome: const PhotoOutcome(PhotoOutcomeKind.failed, 'refused',
            errorKind: AnalysisErrorKind.rejectedKey));
    expect(find.byKey(retry), findsOneWidget,
        reason: 'it can have been put right in Settings');
    for (final key in [settings.apiKey, 'another-key']) {
      expect(turns, hasLength(1));
      await tester.tap(find.byKey(const Key('pickedWaitingFix')));
      await some(tester);
      expect(find.byType(ApiKeyProviderPage), findsOneWidget);
      settings.apiKey = key;
      Navigator.of(tester.element(find.byType(ApiKeyProviderPage))).pop();
      await some(tester);
    }
    expect(find.byKey(waiting), findsNothing);
    expect(turns, hasLength(2));
    turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
    await some(tester);
  });

  for (final left in [true, false]) {
    testWidgets('a photo of the phone\'s own picker that could not be sent '
        'waits too, ${left ? 'after' : 'seen before'} Back', (tester) async {
      final said = <PhotoOutcome>[];
      final verdicts = <Completer<PhotoOutcome>>[];
      final services = makeServices(
          settings: settings,
          pickedPhotos: line,
          announceOutcome: said.add,
          processPhoto: (_) {
            verdicts.add(Completer<PhotoOutcome>());
            return verdicts.last.future;
          });
      await pumpApp(tester, HomeShell(services: services));
      final nav = Navigator.of(tester.element(find.byType(HomeShell)));
      unawaited(nav.push(MaterialPageRoute<void>(
          builder: (_) => AddPhotoScreen(
              services: services, systemPicker: _PhonePicker()))));
      await some(tester);
      if (left) nav.pop();
      verdicts.last.complete(offline);
      await some(tester);
      if (!left) {
        await tester.tap(find.text('OK'));
        await some(tester);
        nav.pop();
        await some(tester);
      }
      expect(find.byKey(waiting), findsOneWidget);
      expect([for (final o in said) o.waits], left ? [true] : isEmpty);
      await tester.tap(find.byKey(retry));
      await some(tester);
      expect(turns, hasLength(1));
      turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
      await some(tester);
      expect(find.byKey(waiting), findsNothing);
    });
  }

  testWidgets('the count is not broken over two lines', (tester) async {
    await pumpShell(tester);
    pick(3);
    await some(tester);
    final drawn = tester
        .widget<Text>(find.byKey(const Key('pickedPhotosRowText')))
        .textSpan!
        .toPlainText(includeSemanticsLabels: false);
    expect(drawn, 'Analyzing your photos: 1\u00A0of\u00A03');
    while (line.checking) {
      turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
      await some(tester);
    }
  });

  testWidgets('a screen reader hears one name, and the count as its value',
      (tester) async {
    final handle = tester.ensureSemantics();
    await pumpShell(tester);
    pick(3);
    await some(tester);
    final l = AppLocalizationsEn();
    final node = tester.getSemantics(find.byKey(const Key('pickedPhotosRowText')));
    expect(node.label, l.todayPickedChecking(1, 1));
    expect(node.value, l.todayScanCheckingValue(1, 3));
    expect(node.flagsCollection.isButton, isTrue);
    while (line.checking) {
      turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
      await some(tester);
    }
    handle.dispose();
  });

  testWidgets('zh: one photo taken away is not "these photos"',
      (tester) async {
    await pumpShell(tester, lang: 'zh');
    await leftWaiting(tester, 1);
    expect(find.byTooltip('不再记录这张照片'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pickedWaitingRemove')));
    await some(tester);
    expect(find.text('不会再记录这张照片。'), findsOneWidget);
  });

  // Beside the sign and the x a line was narrower than "analyzed": it broke
  // off as "not anal / yzed yet" on a small phone.
  for (final waits in [true, false]) {
    testWidgets(
        'at the largest text the words of the '
        '${waits ? 'waiting' : 'running'} row have the width of the card',
        (tester) async {
      await pumpApp(
          tester,
          HomeShell(
              services: makeServices(settings: settings, pickedPhotos: line)),
          size: const Size(320, 1700),
          scale: 53 / 17);
      if (waits) {
        await leftWaiting(tester, 2);
      } else {
        pick(2);
        await some(tester);
      }
      final card = tester.getRect(find.byKey(waits ? waiting : _row));
      final words = tester.getRect(find
          .ancestor(
              of: find.byKey(Key(waits ? 'pickedWaitingText' : 'pickedPhotosRowText')),
              matching: find.byType(Column))
          .first);
      expect(words.left - card.left, lessThanOrEqualTo(33));
      expect(card.right - words.right, lessThanOrEqualTo(33));
      if (!waits) {
        for (var left = 2; left > 0; left--) {
          turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
          await some(tester);
        }
        return;
      }
      // The x is over the words, not among them.
      final x = find.byKey(const Key('pickedWaitingRemove'));
      expect(tester.getRect(x).bottom, lessThanOrEqualTo(words.top + 1));
      await tester.ensureVisible(x);
      await some(tester);
      await tester.tap(x);
      await some(tester);
      // Undo is under the message, not beside it.
      final snack = find.byKey(const Key('pickedRemovedSnack'));
      final undo = find.descendant(
          of: snack, matching: find.byType(SnackBarAction));
      final message = find.descendant(
          of: snack, matching: find.text('These photos will not be logged.'));
      expect(tester.getRect(undo).top,
          greaterThanOrEqualTo(tester.getRect(message).bottom));
    });
  }
}

/// The line of photos picked on Recent photos (picked_photo_queue.dart), with
/// no screen drawn: one photo after another, what ends the line and how it
/// goes on, and what is said when nobody is there to see an answer. The grid
/// and the bar over it are in add_flow_line_test.dart.
library;

import 'dart:async';

import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/core/photo_marks.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analysis_keep_alive.dart';
import 'package:calorie_tracker/ui/ai_consent.dart';
import 'package:calorie_tracker/ui/di.dart' show pickedLineAnnouncer;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/picked_photo_queue.dart';
import 'package:calorie_tracker/ui/picked_tally.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

RecentAsset _asset(String id) => RecentAsset(id, '', DateTime(2026, 7, 30, 12));

PhotoOutcome _saved(int meal) =>
    PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged', mealId: meal);
const _notFood = PhotoOutcome(PhotoOutcomeKind.skipped, 'not food');
const _offline = PhotoOutcome(PhotoOutcomeKind.failed, 'network or service',
    retryable: true, errorKind: AnalysisErrorKind.network);

PhotoOutcome _failed(AnalysisErrorKind kind) =>
    PhotoOutcome(PhotoOutcomeKind.failed, 'failed', errorKind: kind);

/// A library, a pipeline whose answers the test gives, and a screen that
/// takes the answers while [there].
class _World {
  _World(
      {FakeSettings? settings,
      AnalysisKeepAlive? keepAlive,
      bool together = false})
      : settings = settings ?? FakeSettings() {
    queue = PickedPhotoQueue(
      loadOriginal: (asset) async {
        loaded.add(asset.id);
        await holdLoad?.future;
        if (unreadable.contains(asset.id)) throw StateError('iCloud');
        if (gone.contains(asset.id)) return null;
        inMemory++;
        if (inMemory > mostInMemory) mostInMemory = inMemory;
        return IntakePhoto(Uint8List(8), asset.id, '',
            capturedAt: dates[asset.id], deliberate: true);
      },
      process: (photo) async {
        sent.add(photo);
        final answer = answers[photo.assetId];
        final outcome = answer == null
            ? await (turns[photo.assetId] = Completer<PhotoOutcome>()).future
            : answer.removeAt(0);
        inMemory--;
        return outcome;
      },
      settings: this.settings,
      announce: said.add,
      announceLine: together
          ? (line) => said.add(PhotoOutcome(PhotoOutcomeKind.saved,
              pickedLineSaid(AppLocalizationsEn(), line),
              mealId: line.lastMeal?.mealId))
          : null,
      keepAlive: keepAlive,
    )..enter(_take);
  }

  final FakeSettings settings;
  late final PickedPhotoQueue queue;

  final loaded = <String>[];
  final unreadable = <String>{};
  final gone = <String>{};

  /// When a photo was taken, where its original says so.
  final dates = <String, DateTime>{};
  Completer<void>? holdLoad;
  int inMemory = 0;
  int mostInMemory = 0;

  final sent = <IntakePhoto>[];

  /// Answers given at once, in order, by photo. A photo without any waits
  /// for [answer].
  final answers = <String, List<PhotoOutcome>>{};
  final turns = <String, Completer<PhotoOutcome>>{};

  bool there = true;
  final taken = <PickedPhotoAnswer>[];
  void Function(PickedPhotoAnswer answer)? onTaken;
  final said = <PhotoOutcome>[];
  final notRead = <String>[];

  bool _take(PickedPhotoAnswer answer) {
    if (!there) return false;
    taken.add(answer);
    onTaken?.call(answer);
    return true;
  }

  void pick(String id, {bool apart = false, String? day}) =>
      queue.add(_asset(id),
          apart: apart, day: day, onUnreadable: () => notRead.add(id));

  Future<void> answer(String id, PhotoOutcome outcome) async {
    turns.remove(id)!.complete(outcome);
    await settle();
  }

  void leave() {
    there = false;
    queue.leave(_take);
  }

  List<String> get sentIds => [for (final p in sent) p.assetId];

  /// '1 of 3' as the bar counts.
  String get count => '${queue.current} of ${queue.total}';
}

Future<void> settle() => pumpEventQueue();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('one photo after another', () {
    test('in the order they were picked, one original in memory at a time',
        () async {
      final w = _World();
      w
        ..pick('a')
        ..pick('b')
        ..pick('c');
      await settle();
      expect(w.sentIds, ['a']);
      expect(w.loaded, ['a'], reason: 'b is read when it has its turn');
      expect(w.queue.checking, isTrue);
      expect(w.count, '1 of 3');
      expect(w.queue.stateOf('a'), PickedPhotoState.checking);
      expect(w.queue.stateOf('b'), PickedPhotoState.waiting);
      expect(w.queue.placeOf('b'), 2);
      expect(w.queue.placeOf('c'), 3);
      expect(w.queue.stateOf('d'), isNull);

      await w.answer('a', _saved(11));
      expect(w.sentIds, ['a', 'b']);
      expect(w.count, '2 of 3');
      expect(w.queue.stateOf('a'), isNull);
      expect(w.queue.stateOf('b'), PickedPhotoState.checking);
      expect(w.queue.placeOf('c'), 3, reason: 'a number does not move');
      expect(w.queue.last?.mealId, 11);

      await w.answer('b', _notFood);
      await w.answer('c', _saved(12));
      expect(w.sentIds, ['a', 'b', 'c']);
      expect(w.queue.checking, isFalse);
      expect(w.queue.checked, 3);
      expect(w.queue.last?.mealId, 12);
      expect(w.queue.lastMeal, const MealReveal(12));
      expect(w.mostInMemory, 1);
      expect([for (final a in w.taken) a.asset.id], ['a', 'b', 'c']);
      expect(w.said, isEmpty, reason: 'the screen took each answer');
    });

    test('a photo joins while the others are checked, and in the very moment '
        'the last one gets its answer', () async {
      final w = _World();
      w.pick('a');
      await settle();
      w.pick('b');
      expect(w.count, '1 of 2');
      await w.answer('a', _notFood);
      w.onTaken = (answer) {
        if (answer.asset.id == 'b') w.pick('c');
      };
      await w.answer('b', _notFood);
      expect(w.sentIds, ['a', 'b', 'c']);
      expect(w.count, '1 of 1',
          reason: 'b was the last of its line: c begins a new count');
      w.onTaken = null;
      await w.answer('c', _notFood);
      expect(w.queue.checked, 1);
    });

    test('the photos picked after a line is over are counted anew', () async {
      final w = _World();
      w.answers.addAll({
        'a': [_saved(11)],
        'b': [_notFood],
      });
      w
        ..pick('a')
        ..pick('b');
      await settle();
      expect(w.queue.checked, 2);
      expect(w.queue.lastMeal, const MealReveal(11),
          reason: 'the last one logged');
      w.pick('c');
      await settle();
      expect(w.count, '1 of 1');
      expect(w.queue.last, isNull);
      expect(w.queue.lastMeal, isNull);
      await w.answer('c', _notFood);
    });

    test('a photo that is in the line is not put there twice', () async {
      final w = _World();
      w
        ..pick('a')
        ..pick('b')
        ..pick('a')
        ..pick('b');
      await settle();
      expect(w.count, '1 of 2');
      await w.answer('a', _notFood);
      await w.answer('b', _notFood);
      expect(w.sentIds, ['a', 'b']);
    });

    test('a photo picked as a meal of its own is sent as one', () async {
      final w = _World();
      w
        ..pick('a', apart: true)
        ..pick('b');
      await settle();
      await w.answer('a', _notFood);
      await w.answer('b', _notFood);
      expect(w.sent.first.separateMeal, isTrue);
      expect(w.sent.last.separateMeal, isFalse);
      expect(w.sent.every((p) => p.callerAnnounces && p.deliberate), isTrue);
    });
  });

  group('taken out of the line', () {
    test('a waiting photo is neither read nor sent; the one being checked '
        'stays', () async {
      final w = _World();
      w
        ..pick('a')
        ..pick('b')
        ..pick('c');
      await settle();
      w.queue.remove('b');
      expect(w.count, '1 of 2');
      expect(w.queue.stateOf('b'), isNull);
      expect(w.queue.placeOf('c'), 2);
      w.queue.remove('a');
      expect(w.queue.stateOf('a'), PickedPhotoState.checking);
      await w.answer('a', _notFood);
      await w.answer('c', _notFood);
      expect(w.sentIds, ['a', 'c']);
      expect(w.loaded, ['a', 'c']);
      expect(w.queue.checked, 2);
    });

    test('as soon as its original is read, the first photo has its turn',
        () async {
      final w = _World()..holdLoad = Completer<void>();
      w.pick('a');
      await settle();
      w.queue.remove('a');
      expect(w.queue.stateOf('a'), PickedPhotoState.checking);
      w.holdLoad!.complete();
      await settle();
      await w.answer('a', _notFood);
      expect(w.queue.checked, 1);
    });
  });

  group('an original that cannot be read', () {
    for (final (how, spoil) in [
      ('throws', (_World w) => w.unreadable.add('b')),
      ('is gone', (_World w) => w.gone.add('b')),
    ]) {
      test('$how: said, not counted, and the line goes on', () async {
        final w = _World();
        spoil(w);
        w.answers.addAll({
          'a': [_notFood],
          'c': [_notFood],
        });
        w
          ..pick('a')
          ..pick('b')
          ..pick('c');
        await settle();
        expect(w.notRead, ['b']);
        expect(w.sentIds, ['a', 'c']);
        expect(w.queue.checked, 2);
        expect(w.queue.checking, isFalse);
        expect(w.said, isEmpty);
      });
    }

    test('it was the only one: nothing is left of the line', () async {
      final w = _World();
      w.unreadable.add('a');
      w.pick('a');
      await settle();
      expect(w.notRead, ['a']);
      expect(w.queue.checked, 0);
      expect(w.queue.checking, isFalse);
      expect(w.taken, isEmpty);
    });
  });

  group('an original that is long in coming', () {
    testWidgets('its photo can be taken out after a moment: the line goes on, '
        'and what arrives later is not sent', (tester) async {
      final w = _World();
      final stalled = w.holdLoad = Completer<void>();
      w.answers['b'] = [_notFood];
      w
        ..pick('a')
        ..pick('b');
      await tester.pump(PickedPhotoQueue.slowRead ~/ 2);
      w.queue.remove('a');
      expect(w.queue.stateOf('a'), PickedPhotoState.checking,
          reason: 'too soon: the second tap of a double tap');
      await tester.pump(PickedPhotoQueue.slowRead ~/ 2);
      expect(w.queue.stateOf('a'), PickedPhotoState.arriving);
      expect(w.queue.stateOf('b'), PickedPhotoState.waiting);
      expect(w.queue.checking, isTrue);
      expect(w.count, '1 of 2');

      w.holdLoad = null;
      w.queue.remove('a');
      expect(w.queue.stateOf('a'), isNull);
      expect(w.queue.stateOf('b'), PickedPhotoState.checking);
      expect(w.count, '1 of 1');
      await tester.pump();
      expect(w.sentIds, ['b']);
      expect(w.queue.checked, 1);
      stalled.complete();
      await tester.pump();
      expect(w.sentIds, ['b']);
      expect(w.queue.checking, isFalse);
      expect(w.notRead, isEmpty, reason: 'the user took it out');
    });

    testWidgets('one that fails after it was taken out harms nothing, and a '
        'photo picked in that moment is sent', (tester) async {
      // No key: the first photo that is sent names what is missing.
      final w = _World(settings: FakeSettings(apiKey: ''));
      final stalled = w.holdLoad = Completer<void>();
      w.unreadable.add('a');
      w.pick('a');
      await tester.pump(PickedPhotoQueue.slowRead);
      w.holdLoad = null;
      w.queue.remove('a');
      expect(w.queue.checking, isFalse);
      w.answers['b'] = [_notFood];
      w.pick('b');
      await tester.pump();
      expect(w.sentIds, ['b']);
      stalled.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(w.notRead, isEmpty);
    });

    testWidgets('it is not waited for without end, also when nobody is there',
        (tester) async {
      final w = _World();
      w.holdLoad = Completer<void>();
      w.answers['b'] = [_saved(12)];
      w
        ..pick('a')
        ..pick('b')
        ..leave();
      await tester.pump(PickedPhotoQueue.longestRead -
          const Duration(seconds: 1));
      expect(w.notRead, isEmpty);
      w.holdLoad = null;
      await tester.pump(const Duration(seconds: 1));
      expect(w.notRead, ['a']);
      await tester.pump();
      expect(w.sentIds, ['b']);
      expect([for (final o in w.said) o.mealId], [12]);
      expect(w.queue.checking, isFalse);
    });

    testWidgets('a photo that arrives in time is sent, and has its turn to '
        'the end', (tester) async {
      final w = _World();
      final late = w.holdLoad = Completer<void>();
      w.pick('a');
      await tester.pump(PickedPhotoQueue.slowRead);
      expect(w.queue.stateOf('a'), PickedPhotoState.arriving);
      late.complete();
      await tester.pump();
      expect(w.sentIds, ['a']);
      expect(w.queue.stateOf('a'), PickedPhotoState.checking);
      w.queue.remove('a');
      expect(w.queue.stateOf('a'), PickedPhotoState.checking,
          reason: 'it has been sent');
      w.turns.remove('a')!.complete(_notFood);
      await tester.pump();
      expect(w.queue.checked, 1);
    });
  });

  group('what ends the line', () {
    final ends = {
      'a failure that may pass': _offline,
      'a rejected key': _failed(AnalysisErrorKind.rejectedKey),
      'a key nothing can be sent with':
          _failed(AnalysisErrorKind.unsendableKey),
      'a dietary profile that is too long':
          _failed(AnalysisErrorKind.profileTooLong),
      'a model the plan refuses': _failed(AnalysisErrorKind.modelRefused),
      'a model the provider does not have': const PhotoOutcome(
          PhotoOutcomeKind.failed,
          'OpenAI model "gpt-4o-mini" not found (unknown or retired) — check '
          'the model name in Settings.',
          errorKind: AnalysisErrorKind.badModel),
      'a phone whose storage is full': const PhotoOutcome(
          PhotoOutcomeKind.failed, 'Photo intake failed: disk is full',
          errorKind: AnalysisErrorKind.unknown,
          reason: intakeStorageFullReason),
    };
    for (final MapEntry(key: what, value: outcome) in ends.entries) {
      test('$what: the photos behind it are not sent; Retry goes on with the '
          'very same photo, then the rest', () async {
        final w = _World();
        w.answers.addAll({
          'a': [_notFood],
          'b': [outcome, _saved(12)],
          'c': [_notFood],
        });
        w
          ..pick('a')
          ..pick('b')
          ..pick('c');
        await settle();
        expect(w.sentIds, ['a', 'b']);
        expect(w.loaded, ['a', 'b']);
        expect(w.queue.checking, isFalse);
        expect(w.queue.stopped?.outcome, same(outcome));
        expect(w.queue.stopped?.asset.id, 'b');
        expect(w.queue.stopped?.photo, same(w.sent.last));
        expect(w.queue.stateOf('b'), PickedPhotoState.stopped);
        expect(w.queue.stateOf('c'), PickedPhotoState.waiting);
        expect(w.count, '2 of 3');
        expect(w.taken.last.outcome, same(outcome));
        expect(w.said, isEmpty);

        w.queue.retry();
        await settle();
        expect(w.sentIds, ['a', 'b', 'b', 'c']);
        expect(w.sent[2], same(w.sent[1]));
        expect(w.loaded, ['a', 'b', 'c'], reason: 'b is not read again');
        expect(w.queue.stopped, isNull);
        expect(w.queue.checked, 3);
        expect(w.queue.lastMeal, const MealReveal(12));
      });
    }

    for (final (what, outcome) in [
      ('a photo the AI cannot use', _failed(AnalysisErrorKind.badPhoto)),
      ('an answer for good', _failed(AnalysisErrorKind.serverRejected)),
      (
        'a photo another run has',
        const PhotoOutcome(PhotoOutcomeKind.inFlight, 'busy', retryable: true)
      ),
      (
        'a photo logged before',
        const PhotoOutcome(PhotoOutcomeKind.alreadyTracked, 'logged')
      ),
    ]) {
      test('$what does not: the next one can still be a meal', () async {
        final w = _World();
        w.answers.addAll({
          'a': [outcome],
          'b': [_saved(12)],
        });
        w
          ..pick('a')
          ..pick('b');
        await settle();
        expect(w.sentIds, ['a', 'b']);
        expect(w.queue.checked, 2);
        expect(w.queue.stopped, isNull);
      });
    }

    test('a photo picked while the line stands still sets it going again, '
        'without the one it ended at: nobody asked for that one twice',
        () async {
      final w = _World();
      w.answers.addAll({
        'a': [_saved(11)],
        'b': [_offline],
        'c': [_notFood],
        'd': [_notFood],
      });
      w
        ..pick('a')
        ..pick('b')
        ..pick('c');
      await settle();
      expect(w.queue.stopped?.asset.id, 'b');
      w.pick('d');
      expect(w.queue.stateOf('b'), isNull);
      expect(w.count, '2 of 3');
      await settle();
      expect(w.sentIds, ['a', 'b', 'c', 'd']);
      expect(w.queue.checked, 3);
      expect(w.queue.lastMeal, const MealReveal(11));
    });

    test('the one picked after a failure is alone in the line', () async {
      final w = _World();
      w.answers['a'] = [_offline];
      w.pick('a');
      await settle();
      w.pick('b');
      await settle();
      expect(w.sentIds, ['a', 'b']);
      expect(w.count, '1 of 1');
      await w.answer('b', _notFood);
      expect(w.queue.checked, 1);
    });

    test('the photo it ended at was logged by hand: the others wait for '
        'Retry', () async {
      final w = _World();
      w.answers.addAll({
        'a': [_offline],
        'b': [_notFood],
      });
      w
        ..pick('a')
        ..pick('b');
      await settle();
      w.queue.remove('a');
      await settle();
      expect(w.sentIds, ['a']);
      expect(w.queue.stopped, isNotNull);
      expect(w.queue.stateOf('a'), isNull);
      expect(w.queue.stateOf('b'), PickedPhotoState.waiting);
      expect(w.queue.placeOf('b'), 1);
      expect(w.count, '1 of 1');
      w.queue.retry();
      await settle();
      expect(w.sentIds, ['a', 'b']);
      expect(w.queue.checked, 1);
    });

    test('with nothing left behind it the line is over', () async {
      final w = _World();
      w.answers['a'] = [_offline];
      w
        ..pick('a')
        ..pick('b');
      await settle();
      w.queue
        ..remove('b')
        ..remove('a');
      expect(w.queue.stopped, isNull);
      expect(w.queue.checking, isFalse);
      expect(w.queue.checked, 0);
      w.queue.retry();
      await settle();
      expect(w.sentIds, ['a']);
    });
  });

  group('nothing can be sent any more', () {
    test('a photo behind another is not even read: its row in the ledger '
        'would be lost for nothing', () async {
      final w = _World();
      w
        ..pick('a')
        ..pick('b')
        ..pick('c');
      await settle();
      // Another photo's 429 paused the analysis for the day meanwhile.
      w.settings.isQuotaPaused = true;
      expect(w.settings.canAnalyze, isFalse);
      await w.answer('a', _notFood);
      expect(w.sentIds, ['a']);
      expect(w.loaded, ['a']);
      final stop = w.queue.stopped!;
      expect(stop.asset.id, 'b');
      expect(stop.photo, isNull);
      expect(stop.outcome.kind, PhotoOutcomeKind.failed);
      expect(stop.outcome.errorKind, AnalysisErrorKind.quotaPaused);
      expect(stop.outcome.retryable, isTrue);

      // Retry asks the pipeline, whose answer names what is missing. So does
      // the next pick, and b, which was not read yet, is still before it.
      w.answers['b'] = [_offline, _notFood];
      w.pick('d');
      await settle();
      expect(w.sentIds, ['a', 'b']);
      expect(w.queue.stopped?.outcome, same(_offline));
      expect(w.queue.placeOf('d'), 4);
      w.queue.retry();
      await settle();
      expect(w.sentIds, ['a', 'b', 'b']);
      expect(w.queue.stopped?.asset.id, 'c');
    });

    for (final (provider, kind) in [
      ('gemini', AnalysisErrorKind.noApiKey),
      ('server', AnalysisErrorKind.noServerKey),
    ]) {
      test('the key was removed ($provider): that is what is said', () async {
        final w = _World(
            settings: FakeSettings()
              ..provider = provider
              ..apiKey = 'k');
        w
          ..pick('a')
          ..pick('b');
        await settle();
        w.settings.apiKey = '';
        await w.answer('a', _notFood);
        expect(w.queue.stopped?.outcome.errorKind, kind);
      });
    }

    test('the first photo goes to the pipeline all the same', () async {
      final w = _World(settings: FakeSettings(apiKey: ''));
      expect(w.settings.canAnalyze, isFalse);
      w.answers['a'] = [
        const PhotoOutcome(PhotoOutcomeKind.failed, 'No Gemini API key',
            retryable: true, errorKind: AnalysisErrorKind.noApiKey),
      ];
      w.pick('a');
      await settle();
      expect(w.sentIds, ['a']);
      expect(w.queue.stopped?.photo, isNotNull);
    });
  });

  test('a consent withdrawn between two photos: the second is not sent, and '
      'the line ends', () async {
    final settings = FakeSettings();
    var uploads = 0;
    final first = Completer<void>();
    final analyzer = FakeAnalyzer()
      ..nextPhotoOutcome = const AnalysisOutcome(
          analysis: {'is_food': false}, isFood: false, wall: Duration.zero)
      ..onAnalyze = () async {
        uploads++;
        await first.future;
      };
    final pipeline = PhotoPipeline(
      dao: FakeDao(),
      analyzer: analyzer,
      sendGate: AiSendGate(allowed: () => !aiConsentNeeded(settings)),
      hasher: (bytes) async => 'h${bytes.first}',
      thumbnailer: (_) async => null,
    );
    final queue = PickedPhotoQueue(
      loadOriginal: (asset) async => IntakePhoto(
          Uint8List.fromList([asset.id.codeUnitAt(0)]), asset.id, '',
          deliberate: true),
      process: pipeline.enqueue,
      settings: settings,
    )..enter((_) => true);
    for (final id in ['a', 'b', 'c']) {
      queue.add(_asset(id), onUnreadable: () => fail('readable'));
    }
    await settle();
    expect(uploads, 1);
    settings.aiConsent = {}; // Stop Sharing
    first.complete();
    await settle();
    expect(uploads, 1);
    expect(queue.checked, 1);
    expect(queue.stopped?.asset.id, 'b');
    expect(queue.stopped?.outcome.reason, notAllowedReason);
    expect(queue.stateOf('c'), PickedPhotoState.waiting);
  });

  group('nobody is there', () {
    test('the line goes on, each answer is said once, and nothing is left '
        'of it at its end', () async {
      final w = _World();
      w
        ..pick('a')
        ..pick('b')
        ..pick('c');
      await settle();
      w.leave();
      expect(w.queue.checking, isTrue);
      await w.answer('a', _saved(11));
      await w.answer('b', _notFood);
      expect(w.sentIds, ['a', 'b', 'c']);
      await w.answer('c', _failed(AnalysisErrorKind.badPhoto));
      expect([for (final o in w.said) o.kind], [
        PhotoOutcomeKind.saved,
        PhotoOutcomeKind.skipped,
        PhotoOutcomeKind.failed,
      ]);
      expect(w.said.map((o) => o.unsent), everyElement(0));
      expect(w.taken, isEmpty);
      expect(w.queue.checked, 0);
      expect(w.queue.last, isNull);
    });

    PhotoOutcome on(String date, int meal) =>
        PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged',
            mealId: meal, mealDate: date);

    test('in the app several photos are said together, once the line is over',
        () async {
      final w = _World(together: true);
      for (final id in ['a', 'b', 'c', 'd']) {
        w.pick(id);
      }
      await settle();
      w.leave();
      await w.answer('a', on(isoDate(DateTime.now()), 11));
      await w.answer('b', on('2026-07-30', 12));
      await w.answer('c', _notFood);
      expect(w.said, isEmpty);
      await w.answer('d', _failed(AnalysisErrorKind.badPhoto));
      expect(w.said.single.message,
          '4 photos checked. 2 meals logged, 1 of them on an earlier day · '
          '1 without food · 1 not analyzed');
      expect(w.said.single.mealId, 12);
      expect(w.queue.checked, 0);
    });

    test('the message has a View to the last meal, and none without a meal',
        () async {
      final reveals = MealReveals();
      final plain = <String>[], withView = <String>[];
      VoidCallback? view;
      final say = pickedLineAnnouncer(
          l10n: AppLocalizationsEn.new,
          notify: plain.add,
          reveals: reveals,
          notifyView: (message, action, onAction, available, changes) {
            withView.add('$message [$action]');
            view = onAction;
          });
      final w = _World()
        ..pick('a')
        ..pick('b');
      await settle();
      await w.answer('a', _saved(11));
      await w.answer('b', _notFood);
      say(w.queue);
      expect(withView,
          ['2 photos checked. 1 meal logged · 1 without food [View]']);
      view!();
      expect(reveals.waiting, const MealReveal(11));

      final none = _World()
        ..pick('a')
        ..pick('b');
      await settle();
      await none.answer('a', _notFood);
      await none.answer('b', _notFood);
      say(none.queue);
      expect(plain, ['2 photos checked. 2 without food']);
    });

    test('a single one is said in its own words', () async {
      final w = _World(together: true)..pick('a');
      await settle();
      w.leave();
      await w.answer('a', _saved(11));
      expect(w.said.single.message, 'Meal logged');
      expect(w.said.single.mealId, 11);
    });

    test('the line ends early: what came before it, then why', () async {
      final w = _World(together: true);
      for (final id in ['a', 'b', 'c', 'd']) {
        w.pick(id);
      }
      await settle();
      w.leave();
      await w.answer('a', _saved(11));
      await w.answer('b', _saved(12));
      await w.answer('c', _offline);
      expect(w.said, hasLength(2));
      expect(w.said.first.message, '2 photos checked. 2 meals logged');
      expect(w.said.last.errorKind, AnalysisErrorKind.network);
      expect(w.said.last.unsent, 1);
    });

    test('a screen that is there at the end shows it, and nothing is said',
        () async {
      final w = _World(together: true);
      for (final id in ['a', 'b', 'c']) {
        w.pick(id);
      }
      await settle();
      w.leave();
      await w.answer('a', _saved(11));
      await w.answer('b', _saved(12));
      w.there = true;
      w.queue.enter(w._take);
      await w.answer('c', _saved(13));
      expect(w.said, isEmpty);
      expect(w.queue.checked, 3);
      w.leave();
      expect(w.said, isEmpty);
    });

    test('left again after a look: the message is about the whole line',
        () async {
      final w = _World(together: true);
      for (final id in ['a', 'b', 'c']) {
        w.pick(id);
      }
      await settle();
      w.leave();
      await w.answer('a', _saved(11));
      w.there = true;
      w.queue.enter(w._take);
      await w.answer('b', _saved(12));
      w.leave();
      await w.answer('c', _saved(13));
      expect(w.said.single.message, '3 photos checked. 3 meals logged');
    });

    test('meals that are all of another day, in both languages', () async {
      final w = _World()
        ..pick('a')
        ..pick('b');
      await settle();
      await w.answer('a', on('2026-07-30', 11));
      await w.answer('b', on('2026-07-30', 12));
      expect(pickedTally(AppLocalizationsEn(), w.queue),
          '2 meals logged on earlier days');
      expect(pickedLineSaid(AppLocalizationsZh(), w.queue),
          '已检查 2 张照片。已记录 2 餐，都是今天之前的');
    });

    test('it ends early: said once, with the number of photos that were not '
        'sent, and they wait on Today', () async {
      final w = _World();
      w
        ..pick('a')
        ..pick('b')
        ..pick('c');
      await settle();
      w.leave();
      await w.answer('a', _offline);
      expect(w.sentIds, ['a']);
      final said = w.said.single;
      expect(said.kind, PhotoOutcomeKind.failed);
      expect(said.errorKind, AnalysisErrorKind.network);
      expect(said.retryable, isTrue);
      expect(said.picked, isTrue);
      expect(said.unsent, 2);
      expect(said.waits, isTrue);
      expect(w.queue.waitsOnToday, isTrue);
      expect(w.queue.unanswered, 3);
      w.queue.retry();
      await settle();
      expect(w.queue.waitsOnToday, isFalse);
      expect(w.sentIds, ['a', 'a']);
    });

    test('it ends early while the screen closes: said, and it waits on Today',
        () async {
      final w = _World();
      w
        ..pick('a')
        ..pick('b');
      await settle();
      w.there = false; // gone back, and still drawn for a moment
      await w.answer('a', _offline);
      expect(w.said.single.unsent, 1);
      w.queue.leave(w._take);
      expect(w.queue.waitsOnToday, isTrue);
      expect(w.queue.stateOf('b'), PickedPhotoState.waiting);
    });

    test('a failure for good that ends it says so too', () async {
      final w = _World();
      w
        ..pick('a')
        ..pick('b');
      await settle();
      w.leave();
      await w.answer('a', _failed(AnalysisErrorKind.rejectedKey));
      expect(w.said.single.errorKind, AnalysisErrorKind.rejectedKey);
      expect(w.said.single.retryable, isFalse);
      expect(w.said.single.unsent, 1);
    });

    test('a photo that cannot be read is still said', () async {
      final w = _World()..holdLoad = Completer<void>();
      w.unreadable.add('a');
      w.pick('a');
      await settle();
      w.leave();
      w.holdLoad!.complete();
      await settle();
      expect(w.notRead, ['a']);
      expect(w.said, isEmpty);
    });

    test('a screen opened again finds the line as it stands, and takes the '
        'answers', () async {
      final w = _World();
      w
        ..pick('a')
        ..pick('b')
        ..pick('c');
      await settle();
      w.leave();
      await w.answer('a', _saved(11));
      final again = <PickedPhotoAnswer>[];
      bool take(PickedPhotoAnswer answer) {
        again.add(answer);
        return true;
      }

      w.queue.enter(take);
      expect(w.count, '2 of 3');
      expect(w.queue.last?.mealId, 11);
      expect(w.queue.stateOf('b'), PickedPhotoState.checking);
      await w.answer('b', _notFood);
      expect(again.single.asset.id, 'b');
      expect(w.said, hasLength(1));
      // The first screen is gone for good only now.
      w.queue.leave(w._take);
      await w.answer('c', _notFood);
      expect(again, hasLength(2));
      expect(w.queue.checked, 3);
    });

    test('a line that stands still waits on Today as the screen closes; one '
        'that is over is dropped', () async {
      final w = _World();
      w.answers['a'] = [_offline];
      w
        ..pick('a')
        ..pick('b');
      await settle();
      expect(w.queue.stopped, isNotNull);
      expect(w.queue.waitsOnToday, isFalse, reason: 'its bar shows it');
      w.leave();
      expect(w.queue.waitsOnToday, isTrue);
      expect(w.queue.unanswered, 2);
      expect(w.said, isEmpty, reason: 'the screen has shown it');

      final done = _World();
      done.answers['a'] = [_saved(11)];
      done.pick('a');
      await settle();
      expect(done.queue.checked, 1);
      done.leave();
      expect(done.queue.checked, 0);
      expect(done.queue.lastMeal, isNull);
    });
  });

  group('photos that wait on Today', () {
    /// a and b, of which a could not be sent, and the screen left.
    Future<_World> waiting() async {
      final w = _World();
      w.answers['a'] = [_offline];
      w
        ..pick('a')
        ..pick('b');
      await settle();
      w.answers.clear();
      w.leave();
      return w;
    }

    test('another photo is picked: they go along, the first one first',
        () async {
      final w = await waiting();
      w.there = true;
      w.queue.enter(w._take);
      w.pick('c');
      await settle();
      expect(w.sentIds, ['a', 'a']);
      await w.answer('a', _saved(1));
      await w.answer('b', _saved(2));
      await w.answer('c', _saved(3));
      expect(w.queue.cameTo(PhotoOutcomeKind.saved), 3);
    });

    test('taken away, nothing is sent; Undo puts them back as they were',
        () async {
      final w = await waiting();
      final undo = w.queue.takeAway()!;
      expect(w.queue.waitsOnToday, isFalse);
      expect(w.queue.unanswered, 0);
      undo();
      expect(w.queue.waitsOnToday, isTrue);
      expect(w.queue.unanswered, 2);
      expect(w.queue.stateOf('a'), PickedPhotoState.stopped);
      await settle();
      expect(w.sentIds, ['a']);
    });

    test('Undo while another photo is checked: they come after it', () async {
      final w = await waiting();
      final undo = w.queue.takeAway()!;
      w.pick('c');
      await settle();
      undo();
      expect(w.queue.unanswered, 3);
      await w.answer('c', _saved(3));
      expect(w.sentIds, ['a', 'c', 'a']);
      await w.answer('a', _saved(1));
      await w.answer('b', _saved(2));
      expect(w.queue.waitsOnToday, isFalse);
    });

    test('the scan has logged one meanwhile: it leaves, the others wait',
        () async {
      final w = await waiting();
      Future<Map<String, PhotoMark>> marks(Map<String, DateTime> at) async => {
            'a': const PhotoMark(PhotoMarkKind.logged, mealId: 4),
            'b': const PhotoMark(PhotoMarkKind.nearCopy, mealId: 4),
          };
      await w.queue.dropLogged(marks);
      expect(w.queue.unanswered, 1);
      expect(w.queue.waitsOnToday, isTrue);
      w.queue.retry();
      await settle();
      expect(w.sentIds, ['a', 'b']);
    });
  });

  test('a photo picked on a History page goes on that day when it has no '
      'date of its own, also after Retry', () async {
    final w = _World();
    final own = DateTime(2026, 7, 28, 19, 30);
    w.dates['b'] = own;
    w.answers['a'] = [_offline, _notFood];
    w
      ..pick('a', day: '2026-07-20')
      ..pick('b', day: '2026-07-20')
      ..pick('c');
    await settle();
    w.queue.retry();
    await settle();
    await w.answer('b', _notFood);
    expect(w.sentIds, ['a', 'a', 'b', 'c']);
    final [first, again, dated, today] = w.sent;
    expect(isoDate(first.capturedAt!), '2026-07-20');
    expect(again, same(first));
    expect(dated.capturedAt, own);
    expect(today.capturedAt, isNull, reason: "picked on Today's button");
  });

  test('Android: the whole line is one request kept alive, between two photos '
      'too, and one more for a Retry', () async {
    const channel = MethodChannel('keepalive.test');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final keepAlive = AnalysisKeepAlive(channel);
    final w = _World(keepAlive: keepAlive);
    w
      ..pick('a')
      ..pick('b');
    await settle();
    expect(calls, ['reset', 'begin']);
    w.holdLoad = Completer<void>();
    await w.answer('a', _notFood);
    expect(keepAlive.openCount, 1, reason: 'while the next one is read');
    w.holdLoad!.complete();
    await settle();
    await w.answer('b', _offline);
    expect(keepAlive.openCount, 0, reason: 'nothing runs until Retry');
    expect(calls, ['reset', 'begin', 'end']);
    w.queue.retry();
    await settle();
    await w.answer('b', _notFood);
    expect(calls, ['reset', 'begin', 'end', 'begin', 'end']);
  });

  group('a try that failed', () {
    // The scan of the library takes what the ledger has no row for: with the
    // day's meals, so the same wrong leftover verdict, and nobody there to
    // undo it.
    test('a photo sent as a meal of its own is settled for the scan again, '
        'and any other is let go', () async {
      final own = IntakePhoto(Uint8List.fromList([1]), 'a', '')
          .asSeparateMeal();
      final other = IntakePhoto(Uint8List.fromList([2]), 'b', '');
      for (final (photo, outcome, status) in [
        (own, _offline, IngestionStatus.failed),
        (other, _offline, null),
        // The pipeline's own word stands.
        (own, _failed(AnalysisErrorKind.badPhoto), null),
        (own, _saved(11), null),
      ]) {
        final dao = FakeDao();
        final answer = await processPicked(photo,
            process: (sent) async {
              expect(sent, same(photo));
              return outcome;
            },
            dao: dao,
            hashPhoto: (bytes) async => 'hash ${bytes.single}');
        expect(answer, same(outcome));
        expect(dao.ledger, status == null ? isEmpty : {'hash 1': status});
      }
    });

    test('a row that is there by now is left alone, and a hash that cannot '
        'be computed costs nothing', () async {
      final own = IntakePhoto(Uint8List.fromList([1]), 'a', '')
          .asSeparateMeal();
      final dao = FakeDao()..ledger['hash'] = IngestionStatus.processing;
      Future<PhotoOutcome> answer(Future<String> Function(Uint8List) hash) =>
          processPicked(own,
              process: (_) async => _offline, dao: dao, hashPhoto: hash);
      expect(await answer((_) async => 'hash'), same(_offline));
      expect(dao.ledger, {'hash': IngestionStatus.processing});
      expect(await answer((_) async => throw StateError('no memory')),
          same(_offline));
    });
  });

  test('whoever draws the line is told of each change', () async {
    final w = _World();
    var told = 0;
    w.queue.addListener(() => told++);
    void expectTold() {
      expect(told, greaterThan(0));
      told = 0;
    }

    w.pick('a');
    expectTold();
    w.pick('b');
    expectTold();
    w.pick('c');
    expectTold();
    w.queue.remove('c');
    expectTold();
    await settle();
    told = 0;
    await w.answer('a', _notFood);
    expectTold();
    await w.answer('b', _offline);
    expectTold();
    w.queue.retry();
    expectTold();
  });
}

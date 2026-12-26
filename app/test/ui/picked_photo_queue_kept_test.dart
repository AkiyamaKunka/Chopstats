/// The phone closes the app while photos picked on Recent photos wait for
/// their turn: the line goes on at the next start (picked_photo_queue.dart).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/services/local_store.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/picked_photo_queue.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../photo/exif_dating_test.dart' show jpegWithExif;
import 'fakes.dart';

const _saved = PhotoOutcome(PhotoOutcomeKind.saved, 'ok');

/// One run of the app over [root], the phone's folder.
class _Run {
  _Run(Directory root, {DateTime Function()? clock, bool screen = true}) {
    line = PickedPhotoQueue(
        loadOriginal: (asset) async {
          if (gone.contains(asset.id)) return null;
          loaded.add(asset);
          return IntakePhoto(bytes, asset.id, '', deliberate: true);
        },
        process: (photo) {
          sent.add(photo);
          return (turns[photo.assetId] = Completer<PhotoOutcome>()).future;
        },
        settings: FakeSettings(),
        announce: said.add,
        sayUnreadable: () => unreadable++,
        store: LocalNoBackupStore(
            root: () async => root, createMissingDirectory: true),
        clock: clock ?? DateTime.now);
    if (screen) line.enter(_take);
  }

  late final PickedPhotoQueue line;
  final gone = <String>{};
  Uint8List bytes = Uint8List(8);
  final loaded = <RecentAsset>[];
  final sent = <IntakePhoto>[];
  final turns = <String, Completer<PhotoOutcome>>{};
  final said = <PhotoOutcome>[];
  int unreadable = 0;

  bool _take(PickedPhotoAnswer _) => true;
  void leave() => line.leave(_take);

  void pick(String id, {bool apart = false, String? day}) =>
      line.add(RecentAsset(id, '', DateTime(2026, 7, 30, 12)),
          apart: apart, day: day, onUnreadable: () {});

  List<String> get sentIds => [for (final p in sent) p.assetId];
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('picked_kept_'));
  tearDown(() => root.deleteSync(recursive: true));

  /// The ids that are kept, null when nothing is.
  List<Object?>? kept() {
    for (final f in root.listSync(recursive: true)) {
      if (f.path.endsWith('${PickedPhotoQueue.document}.json')) {
        final photos = (jsonDecode((f as File).readAsStringSync())
            as Map)['photos'] as List;
        return [for (final p in photos) (p as Map)['id']];
      }
    }
    return null;
  }

  Future<void> until(bool Function() done, String what) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) fail('timed out waiting: $what');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> aMoment() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  /// A run that is closed with [ids] in line, the first at the service.
  Future<void> closedOver(List<String> ids, {DateTime Function()? clock}) async {
    final run = _Run(root, clock: clock);
    for (final id in ids) {
      run.pick(id, day: '2026-07-30', apart: id == 'b');
    }
    run.leave();
    await until(() => run.sent.isNotEmpty, 'the first photo');
    await until(() => kept()?.length == ids.length, 'the line on disk');
  }

  test('the line goes on at the next start, as it was picked, and nothing is '
      'left of it at the end', () async {
    await closedOver(['a', 'b', 'c']);
    final next = _Run(root, screen: false);
    await next.line.resume();
    for (final id in ['a', 'b', 'c']) {
      await until(() => next.turns.containsKey(id), id);
      next.turns[id]!.complete(_saved);
    }
    await until(() => next.said.length == 3, 'the answers');
    expect(next.sentIds, ['a', 'b', 'c']);
    expect(next.sent[1].separateMeal, isTrue);
    expect(next.sent[0].separateMeal, isFalse);
    expect(next.loaded.first.createdAt, DateTime(2026, 7, 30, 12));
    await until(() => kept() == null, 'the line to go');

    final third = _Run(root, screen: false);
    await third.line.resume();
    await aMoment();
    expect(third.sent, isEmpty);
  });

  test('a photo leaves what is kept with its answer, and one taken out at '
      'once', () async {
    final run = _Run(root);
    run
      ..pick('a')
      ..pick('b')
      ..pick('c');
    await until(() => run.turns.containsKey('a'), 'a');
    run.line.remove('b');
    run.turns['a']!.complete(_saved);
    await until(() => run.turns.containsKey('c'), 'c');
    await until(() => kept()?.join() == 'c', 'c alone');
  });

  test('photos picked before the kept line was read come first; the same '
      'photo is not there twice', () async {
    await closedOver(['a', 'b']);
    final next = _Run(root);
    next
      ..pick('new')
      ..pick('b');
    await next.line.resume();
    expect(next.line.placeOf('new'), 1);
    expect(next.line.placeOf('b'), 2);
    expect(next.line.placeOf('a'), 3);
    expect(next.line.total, 3);
    await until(() => next.turns.containsKey('new'), 'its turn');
    await until(() => kept()?.length == 3, 'all three kept');
  });

  test('after a day they are not checked any more', () async {
    final then = DateTime.now().subtract(const Duration(hours: 25));
    await closedOver(['a', 'b'], clock: () => then);
    final next = _Run(root, screen: false);
    await next.line.resume();
    await aMoment();
    expect(next.sent, isEmpty);
    await until(() => kept() == null, 'nothing kept');
  });

  test('a photo the app is closed over each time is given up, the others are '
      'not', () async {
    await closedOver(['a', 'b']);
    for (var start = 2; start <= PickedPhotoQueue.maxSends; start++) {
      final run = _Run(root, screen: false);
      await run.line.resume();
      await until(() => run.turns.containsKey('a'), 'start $start');
      await aMoment();
    }
    final last = _Run(root, screen: false);
    await last.line.resume();
    await until(() => last.turns.containsKey('b'), 'b');
    expect(last.sentIds, ['b']);
  });

  const offline = PhotoOutcome(PhotoOutcomeKind.failed, 'offline',
      retryable: true, errorKind: AnalysisErrorKind.network);

  /// A start that finds no connection: the first photo is asked about, and
  /// the line stands still.
  Future<_Run> offlineStart() async {
    final run = _Run(root, screen: false);
    await run.line.resume();
    await until(() => run.sent.isNotEmpty, 'the first photo');
    run.turns.values.single.complete(offline);
    await until(() => run.line.stopped != null, 'the end');
    await aMoment();
    return run;
  }

  test('no connection at the next starts: the line is kept, however many '
      'they are, and goes on once there is one', () async {
    await closedOver(['a', 'b', 'c']);
    for (var start = 0; start <= PickedPhotoQueue.maxSends; start++) {
      final run = await offlineStart();
      expect(run.sentIds, ['a']);
      expect(run.said.single.unsent, 2);
      expect(kept(), ['a', 'b', 'c']);
    }
    final next = _Run(root, screen: false);
    await next.line.resume();
    for (final id in ['a', 'b', 'c']) {
      await until(() => next.turns.containsKey(id), id);
      next.turns[id]!.complete(_saved);
    }
    await until(() => next.said.length == 3, 'the answers');
    await until(() => kept() == null, 'the line to go');
  });

  test('a line that stood still at the start waits for Retry on the screen, '
      'and after it', () async {
    await closedOver(['a', 'b']);
    final run = await offlineStart();
    run.line.enter(run._take);
    expect(run.line.stateOf('a'), PickedPhotoState.stopped);
    expect(run.line.stateOf('b'), PickedPhotoState.waiting);
    run.line.retry();
    await until(() => run.sent.length == 2, 'a again');
    run.turns['a']!.complete(offline);
    await until(() => run.line.stopped != null, 'the end');
    run.leave();
    await aMoment();
    expect(run.line.waitsOnToday, isTrue);
    expect(kept(), ['a', 'b']);
  });

  test("the service's own error at each start: the photo is given up, the "
      'others are not', () async {
    await closedOver(['a', 'b']);
    for (var start = 2; start <= PickedPhotoQueue.maxSends; start++) {
      final run = _Run(root, screen: false);
      await run.line.resume();
      await until(() => run.turns.containsKey('a'), 'start $start');
      run.turns['a']!.complete(const PhotoOutcome(
          PhotoOutcomeKind.failed, 'error',
          retryable: true, errorKind: AnalysisErrorKind.serverError));
      await until(() => run.line.stopped != null, 'the end');
      await aMoment();
    }
    final last = _Run(root, screen: false);
    await last.line.resume();
    await until(() => last.sent.isNotEmpty, 'b');
    expect(last.sentIds, ['b']);
  });

  test('a photo with no usable date is dated when it was picked; its own '
      'date comes first', () async {
    final then = DateTime.now().subtract(const Duration(hours: 20));
    final first = _Run(root, clock: () => then)
      ..pick('a')
      ..pick('b');
    await until(() => first.sent.isNotEmpty, 'the first photo');
    expect(first.sent.single.capturedAt, isNull);
    await until(() => kept()?.length == 2, 'the line on disk');

    final next = _Run(root, screen: false);
    await next.line.resume();
    await until(() => next.turns.containsKey('a'), 'a');
    expect(next.sent[0].capturedAt, then);
    final shot = DateTime.now().subtract(const Duration(days: 2));
    next.bytes = jpegWithExif(
        dateTimeOriginal: DateFormat('yyyy:MM:dd HH:mm:ss').format(shot));
    next.turns['a']!.complete(_saved);
    await until(() => next.turns.containsKey('b'), 'b');
    expect(next.sent[1].capturedAt, isNull,
        reason: 'the pipeline reads the date of the camera');
  });

  test('one that waited for its Retry is dated when it was picked too, not '
      'when Retry was tapped', () async {
    final then = DateTime.now().subtract(const Duration(hours: 20));
    var now = then;
    final run = _Run(root, clock: () => now)..pick('a');
    await until(() => run.sent.isNotEmpty, 'a');
    now = DateTime.now();
    run.turns['a']!.complete(offline);
    await until(() => run.line.stopped != null, 'the end');
    run.leave();
    run.line.retry();
    await until(() => run.sent.length == 2, 'a again');
    expect(run.sent[1].capturedAt, then);
  });

  test('those behind it, not read before the line ended, are dated when they '
      'were picked as well', () async {
    final then = DateTime.now().subtract(const Duration(hours: 20));
    var now = then;
    final run = _Run(root, clock: () => now)
      ..pick('a')
      ..pick('b');
    await until(() => run.sent.isNotEmpty, 'a');
    run.turns['a']!.complete(offline);
    await until(() => run.line.stopped != null, 'the end');
    run.leave();
    now = DateTime.now();
    run.line.retry();
    await until(() => run.sent.length == 2, 'a again');
    run.turns['a']!.complete(_saved);
    await until(() => run.sent.length == 3, 'b');
    expect(run.sent[2].assetId, 'b');
    expect(run.sent[2].capturedAt, then);
  });

  test('a kept line with a damaged entry: the others go on, and so does a '
      'photo picked now', () async {
    await closedOver(['a', 'b', 'c']);
    final file = root.listSync(recursive: true).whereType<File>().single;
    final kept = jsonDecode(file.readAsStringSync()) as Map;
    (kept['photos'] as List)
      ..[0]['day'] = 'x'
      ..[1]['taken'] = 3
      ..insert(0, null);
    file.writeAsStringSync(jsonEncode(kept));
    final next = _Run(root, screen: false);
    await next.line.resume();
    next.pick('d');
    for (final id in ['a', 'c', 'd']) {
      await until(() => next.turns.containsKey(id), id);
      next.turns[id]!.complete(_saved);
    }
    expect(next.sentIds, ['a', 'c', 'd']);
  });

  test('a photo that waits and cannot be read any more: said after the tap on '
      'Retry', () async {
    final run = _Run(root)..pick('a');
    await until(() => run.sent.isNotEmpty, 'a');
    run.turns['a']!.complete(offline);
    await until(() => run.line.stopped != null, 'the end');
    run.leave();
    await aMoment();
    final next = _Run(root, screen: false)..gone.add('a');
    await next.line.resume();
    expect(next.line.waitsOnToday, isTrue);
    next.line.retry();
    await until(() => next.unreadable > 0, 'the message');
    expect(next.line.unanswered, 0);
  });

  test('a key that is refused each time the user tries does not give the '
      'photo up', () async {
    final run = _Run(root)..pick('a');
    for (var i = 1; i <= PickedPhotoQueue.maxSends; i++) {
      await until(() => run.sent.length == i, 'turn $i');
      run.turns['a']!.complete(const PhotoOutcome(
          PhotoOutcomeKind.failed, 'refused',
          errorKind: AnalysisErrorKind.rejectedKey));
      await until(() => run.line.stopped != null, 'the end');
      if (i < PickedPhotoQueue.maxSends) run.line.retry();
    }
    run.leave();
    await aMoment();
    final next = _Run(root, screen: false);
    await next.line.resume();
    expect(next.line.unanswered, 1);
  });

  test('one that is a meal by now, or gone from the library, is not worth a '
      'word', () async {
    await closedOver(['a', 'b', 'just now', 'c']);
    final next = _Run(root, screen: false)..gone.add('b');
    await next.line.resume();
    await until(() => next.turns.containsKey('a'), 'a');
    next.turns['a']!
        .complete(const PhotoOutcome(PhotoOutcomeKind.alreadyTracked, ''));
    await until(() => next.turns.containsKey('just now'), 'the third');
    next.turns['just now']!
        .complete(const PhotoOutcome(PhotoOutcomeKind.duplicate, ''));
    await until(() => next.turns.containsKey('c'), 'c');
    next.turns['c']!.complete(_saved);
    await until(() => next.said.isNotEmpty, 'the answer');
    expect(next.said.single.kind, PhotoOutcomeKind.saved);
  });

  test('a line that ended on the screen waits at the next start: nothing is '
      'sent before Retry', () async {
    final run = _Run(root);
    run
      ..pick('a')
      ..pick('b');
    await until(() => run.turns.containsKey('a'), 'a');
    run.turns['a']!.complete(const PhotoOutcome(
        PhotoOutcomeKind.failed, 'offline',
        retryable: true, errorKind: AnalysisErrorKind.network));
    await until(() => run.line.stopped != null, 'the end');
    run.leave();
    await aMoment();

    final next = _Run(root, screen: false);
    await next.line.resume();
    await aMoment();
    expect(next.sent, isEmpty);
    expect(next.said, isEmpty);
    expect(next.line.waitsOnToday, isTrue);
    expect(next.line.unanswered, 2);
    next.line.retry();
    for (final id in ['a', 'b']) {
      await until(() => next.turns.containsKey(id), id);
      next.turns[id]!.complete(_saved);
    }
    await until(() => kept() == null, 'the line to go');

    // Taken away on Today: not there at the start after.
    final third = _Run(root);
    third.pick('c');
    await until(() => third.turns.containsKey('c'), 'c');
    third.turns['c']!.complete(offline);
    await until(() => third.line.stopped != null, 'the end');
    third.leave();
    third.line.takeAway();
    await until(() => kept() == null, 'nothing kept');
  });

  test("a photo of Android's system picker is not kept: its copy goes with "
      'the app', () async {
    final run = _Run(root);
    run.line.add(
        ChosenPhoto('chosen:0', 'x.jpg', DateTime.now(),
            read: () async => IntakePhoto(Uint8List(8), '', 'x.jpg'),
            delete: () async {}),
        onUnreadable: () {});
    await until(() => run.sent.isNotEmpty, 'its turn');
    await aMoment();
    expect(kept(), isNull);
  });
}

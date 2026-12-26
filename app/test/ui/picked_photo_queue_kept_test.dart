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

import 'fakes.dart';

const _saved = PhotoOutcome(PhotoOutcomeKind.saved, 'ok');

/// One run of the app over [root], the phone's folder.
class _Run {
  _Run(Directory root, {DateTime Function()? clock, bool screen = true}) {
    line = PickedPhotoQueue(
        loadOriginal: (asset) async {
          if (gone.contains(asset.id)) return null;
          loaded.add(asset);
          return IntakePhoto(Uint8List(8), asset.id, '', deliberate: true);
        },
        process: (photo) {
          sent.add(photo);
          return (turns[photo.assetId] = Completer<PhotoOutcome>()).future;
        },
        settings: FakeSettings(),
        announce: said.add,
        store: LocalNoBackupStore(
            root: () async => root, createMissingDirectory: true),
        clock: clock ?? DateTime.now);
    if (screen) line.enter(_take);
  }

  late final PickedPhotoQueue line;
  final gone = <String>{};
  final loaded = <RecentAsset>[];
  final sent = <IntakePhoto>[];
  final turns = <String, Completer<PhotoOutcome>>{};
  final said = <PhotoOutcome>[];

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

  test('one that is a meal by now, or gone from the library, is not worth a '
      'word', () async {
    await closedOver(['a', 'b', 'c']);
    final next = _Run(root, screen: false)..gone.add('b');
    await next.line.resume();
    await until(() => next.turns.containsKey('a'), 'a');
    next.turns['a']!
        .complete(const PhotoOutcome(PhotoOutcomeKind.alreadyTracked, ''));
    await until(() => next.turns.containsKey('c'), 'c');
    next.turns['c']!.complete(_saved);
    await until(() => next.said.isNotEmpty, 'the answer');
    expect(next.said.single.kind, PhotoOutcomeKind.saved);
  });

  test('a line that ended on the screen is not brought back once that is '
      'closed', () async {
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

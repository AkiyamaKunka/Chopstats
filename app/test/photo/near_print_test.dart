// The near-copy comparison (services/photo/near_print.dart) and the
// evidence for its threshold, on the generated corpus
// (test/support/near_copy_corpus.dart): 8 scenes, each photo made into the
// library's thumbnail both ways a phone makes it (iOS: 160 px on the long
// side; Android: on the short side).
//
// Measured on 2026-11-30, the worst score per kind over the 8 scenes and
// both thumbnail styles (the worst block's mean colour difference, 0–255):
//
//   second shots (must be near-copies)          worst
//   re-encoded at JPEG quality 55                 1.0
//   resized to 60% / to 40% and re-encoded        4.8 / 3.6
//   cropped 3% on every side / 5% on one side     4.8 / 4.9
//   8% brighter / 8% darker                       6.3 / 0.9
//   shifted 0.75% / 2% of the frame               6.3 / 5.1
//   turned 1 degree                               4.6
//   other sensor noise / warmer / softer focus    0.6 / 2.5 / 1.2
//   shifted, brighter, noisier, re-encoded        6.8
//   cropped, darker, turned and resized           5.4
//
//   other photos (must not be)                  closest
//   the same meal from a step to the side        19.1
//   a hand reaching in                           25.6
//   a hand with chopsticks over the plate        47.8
//   the same meal, zoomed in a third             60.2
//   the leftovers, mostly eaten                  60.8
//   the same plate with another dish             67.1
//   the empty plate                              82.7
//   another meal on another table               105.0
//
// The threshold, 12, sits between the worst second shot (6.8) and the
// closest other photo (19.1) with a factor of about 1.6 on either side;
// the tests below hold both sides to a factor of 1.5. On the side of
// caution: a photo wrongly called a near-copy is a meal not logged (Edit
// meal's Log as a separate meal brings it back), while a near-copy missed
// is a meal logged twice, as before the rule. Generated pictures are
// smoother than photos: the margins are the corpus's, not a promise about
// every real pair (docs/ARCHITECTURE.md says so).
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/services/photo/near_print.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../support/near_copy_corpus.dart';

void main() {
  // Every comparison, once: kind -> scores over the scenes and styles.
  final dup = <String, List<double>>{};
  final other = <String, List<double>>{};
  // (first, second) both ways round, for the symmetry test.
  final pairs = <(NearLook, NearLook, bool)>[];

  setUpAll(() {
    for (final seed in corpusSeeds) {
      final scene = CorpusScene(seed);
      final first = cameraJpeg(scene, firstShot);
      final seconds = {
        for (final shot in duplicateShots)
          shot.name: (cameraJpeg(scene, shot), true),
        for (final nd in notDuplicates) nd.name: (nd.make(seed), false),
      };
      for (final style in ThumbStyle.values) {
        final a = nearLookOf(libraryThumb(first, style: style))!;
        seconds.forEach((name, value) {
          final (jpeg, near) = value;
          final b = nearLookOf(libraryThumb(jpeg, style: style))!;
          final score = nearCopyScore(a, b) ?? double.infinity;
          (near ? dup : other).putIfAbsent(name, () => []).add(score);
          // Both ways round for half the scenes: enough to show it.
          if (style == ThumbStyle.fitLong && seed <= 4) pairs.add((a, b, near));
        });
      }
    }
  });

  test('the corpus has every kind the threshold was chosen against', () {
    expect(dup.keys, hasLength(duplicateShots.length));
    expect(other.keys, hasLength(notDuplicates.length));
    for (final scores in [...dup.values, ...other.values]) {
      expect(scores, hasLength(corpusSeeds.length * ThumbStyle.values.length));
    }
  });

  test('every second shot is a near-copy, with margin: at most 2/3 of the '
      'threshold', () {
    dup.forEach((name, scores) {
      final worst = scores.reduce((a, b) => a > b ? a : b);
      expect(worst, lessThanOrEqualTo(nearCopyMaxScore * 2 / 3),
          reason: name);
    });
  });

  test('no other photo is a near-copy, with margin: at least 3/2 of the '
      'threshold', () {
    other.forEach((name, scores) {
      final closest = scores.reduce((a, b) => a < b ? a : b);
      expect(closest, greaterThanOrEqualTo(nearCopyMaxScore * 3 / 2),
          reason: name);
    });
  });

  test('the verdict is the same whichever photo is checked first', () {
    // Each engine compares the photo it holds with the one already known:
    // two near-copies must find each other from either side.
    for (final (a, b, near) in pairs) {
      expect(looksLikeNearCopy(a, b), near);
      expect(looksLikeNearCopy(b, a), near);
    }
  });

  test('a portrait and a landscape photo cannot be laid over each other',
      () {
    final scene = CorpusScene(1);
    final wide = img.decodeJpg(cameraJpeg(scene, firstShot))!;
    final tall = img.copyRotate(wide, angle: 90);
    final a = nearLookOf(img.encodeJpg(img.copyResize(wide, width: 160)))!;
    final b = nearLookOf(img.encodeJpg(img.copyResize(tall, height: 160)))!;
    expect(nearCopyScore(a, b), isNull);
    expect(looksLikeNearCopy(a, b), isFalse);
  });

  test('bytes that are no image, or a picture too small, have no look', () {
    expect(nearLookOf(Uint8List.fromList([1, 2, 3, 4])), isNull);
    expect(nearLookOf(Uint8List(0)), isNull);
    final tiny = img.Image(width: 16, height: 12);
    expect(nearLookOf(img.encodePng(tiny)), isNull);
  });

  test('a flat picture has nothing to lay over: no score, not a near-copy',
      () {
    final flat = img.Image(width: 160, height: 120);
    img.fill(flat, color: img.ColorRgb8(128, 128, 128));
    final a = nearLookOf(img.encodeJpg(flat))!;
    expect(nearCopyScore(a, a), isNull);
  });

  group('LibraryNearLooks', () {
    Uint8List thumbOf(int seed) =>
        libraryThumb(cameraJpeg(CorpusScene(seed), firstShot));
    final again = libraryThumb(
        cameraJpeg(CorpusScene(1), duplicateShots.first));

    test('reads each thumbnail once and tells near, not near and unknown',
        () async {
      final reads = <String>[];
      final thumbs = {'a': thumbOf(1), 'b': again, 'c': thumbOf(2)};
      final looks = LibraryNearLooks((id) async {
        reads.add(id);
        return thumbs[id];
      }, scorer: (job) async => nearCopyScores(job));
      expect(await looks.compare('a', ['b', 'c', 'gone']),
          [true, false, null]);
      expect(reads, ['a', 'b', 'c', 'gone']);
    });

    test('no thumbnail of its own: nothing can be told', () async {
      final looks = LibraryNearLooks((id) async => id == 'a' ? null : again,
          scorer: (job) async => nearCopyScores(job));
      expect(await looks.compare('a', ['b', 'c']), [null, null]);
    });

    test('a read that hangs or throws, or a scorer that fails, tells '
        'nothing and never throws', () async {
      final hanging = LibraryNearLooks(
          (id) => id == 'a' ? Future.value(again) : Completer<Uint8List?>().future,
          readLimit: const Duration(milliseconds: 20),
          scorer: (job) async => nearCopyScores(job));
      expect(await hanging.compare('a', ['b']), [null]);
      final throwing = LibraryNearLooks((id) async => throw StateError('x'),
          scorer: (job) async => nearCopyScores(job));
      expect(await throwing.compare('a', ['b']), [null]);
      final badScorer = LibraryNearLooks((id) async => again,
          scorer: (job) async => throw StateError('isolate'));
      expect(await badScorer.compare('a', ['b']), [null]);
    });

    test('the default scorer runs on a worker isolate', () async {
      final looks = LibraryNearLooks((id) async => id == 'a' ? thumbOf(1) : again);
      expect(await looks.compare('a', ['b']), [true]);
    });
  });
}

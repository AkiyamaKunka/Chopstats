// The near-copy comparison (services/photo/near_print.dart) and the
// evidence for its threshold, on the generated corpus
// (test/support/near_copy_corpus.dart): 8 scenes, each photo made into the
// library's thumbnail both ways a phone makes it (iOS: 160 px on the long
// side; Android: on the short side).
//
// Measured on 2026-11-30, the worst score per kind over the 8 scenes and
// both thumbnail styles (the worst block's mean colour difference, 0–255,
// scaled up for a first photo of little contrast: nearCopyContrastFloor):
//
//   second shots (must be near-copies)          worst
//   re-encoded at JPEG quality 55                 1.2
//   resized to 60% / to 40% and re-encoded        4.8 / 3.7
//   cropped 3% on every side / 5% on one side     5.3 / 4.9
//   8% brighter / 8% darker                       7.0 / 1.0
//   shifted 0.75% / 2% of the frame               6.3 / 5.1
//   turned 1 degree                               5.1
//   other sensor noise / warmer / softer focus    0.6 / 2.7 / 1.3
//   shifted, brighter, noisier, re-encoded        7.2
//   cropped, darker, turned and resized           6.1
//
//   other photos (must not be)                  closest
//   the same meal from a step to the side        19.1
//   a hand reaching in                           28.8
//   a hand with chopsticks over the plate        47.8
//   the same meal, zoomed in a third             60.2
//   the leftovers, mostly eaten                  60.8
//   the same plate with another dish             67.1
//   the empty plate                              82.7
//   another meal on another table               105.9
//
// The threshold, 12, sits between the worst second shot (7.2) and the
// closest other photo (19.1) with a factor of about 1.6 on either side;
// the tests below hold both sides to a factor of 1.5. On the side of
// caution: a photo wrongly called a near-copy is a meal not logged (Edit
// meal's Log as a separate meal brings it back), while a near-copy missed
// is a meal logged twice, as before the rule. Generated pictures are
// smoother than photos: the margins are the corpus's, not a promise about
// every real pair (docs/ARCHITECTURE.md says so).
//
// In dim light (both photos at 0.55, 0.4 and 0.25 of the light; the first
// photo's contrast falls from about 54 to 29, 21 and 14), the worst
// second shot scores 6.2, 6.5 and 6.3, and the closest other photo, the
// step to the side, 13.1, 13.2 and 12.5 (a hand reaching in 29.0, 28.3 and
// 29.7; every other kind 41 or more). On the plain colour difference,
// before the scaling (review, 2026-11-30), a hand reaching in was a
// "near-copy" in 2 of 16 pairs at 0.4 and 3 of 16 at 0.25, a hand with
// chopsticks in 2 of 16 at 0.25, and the step to the side in 2 of 16 at
// 0.55 and 0.4 and 12 of 16 at 0.25. The tests take the corpus at 0.4 and
// 0.25 of the light (dimLights), where it failed.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/services/analyzer/normalize.dart'
    show makeMealThumb;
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

  group('in dim light: the first photo and the other both taken at a '
      'fraction of the light', () {
    // Kind -> scores, over the dim lights, the scenes and both styles.
    final dimDup = <String, List<double>>{};
    final dimOther = <String, List<double>>{};

    setUpAll(() {
      for (final light in dimLights) {
        for (final seed in corpusSeeds) {
          final scene = CorpusScene(seed);
          final first = cameraJpeg(scene, firstShot.inLight(light));
          final seconds = {
            for (final shot in duplicateShots)
              shot.name: (cameraJpeg(scene, shot.inLight(light)), true),
            for (final nd in notDuplicates)
              nd.name: (nd.make(seed, light: light), false),
          };
          for (final style in ThumbStyle.values) {
            final a = nearLookOf(libraryThumb(first, style: style))!;
            seconds.forEach((name, value) {
              final (jpeg, near) = value;
              final b = nearLookOf(libraryThumb(jpeg, style: style))!;
              (near ? dimDup : dimOther)
                  .putIfAbsent(name, () => [])
                  .add(nearCopyScore(a, b) ?? double.infinity);
            });
          }
        }
      }
    });

    test('every second shot is a near-copy, with the same margin: at most '
        '2/3 of the threshold', () {
      expect(dimDup.keys, hasLength(duplicateShots.length));
      dimDup.forEach((name, scores) {
        final worst = scores.reduce((a, b) => a > b ? a : b);
        expect(worst, lessThanOrEqualTo(nearCopyMaxScore * 2 / 3),
            reason: name);
      });
    });

    test('no other photo is a near-copy (the margins are thinner: the step '
        'to the side comes to 12.5 at a quarter of the light)', () {
      expect(dimOther.keys, hasLength(notDuplicates.length));
      dimOther.forEach((name, scores) {
        final closest = scores.reduce((a, b) => a < b ? a : b);
        expect(closest, greaterThan(nearCopyMaxScore), reason: name);
      });
    });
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
      expect(
          await looks.compare('a', [
            const NearOther('b'),
            const NearOther('c'),
            const NearOther('gone'),
          ]),
          [true, false, null]);
      expect(reads, ['a', 'b', 'c', 'gone']);
    });

    test('no thumbnail of its own: nothing can be told', () async {
      final looks = LibraryNearLooks((id) async => id == 'a' ? null : again,
          scorer: (job) async => nearCopyScores(job));
      expect(
          await looks
              .compare('a', [const NearOther('b'), const NearOther('c')]),
          [null, null]);
    });

    test('a read that hangs or throws, or a scorer that fails, tells '
        'nothing and never throws', () async {
      final hanging = LibraryNearLooks(
          (id) => id == 'a' ? Future.value(again) : Completer<Uint8List?>().future,
          readLimit: const Duration(milliseconds: 20),
          scorer: (job) async => nearCopyScores(job));
      expect(await hanging.compare('a', [const NearOther('b')]), [null]);
      final throwing = LibraryNearLooks((id) async => throw StateError('x'),
          scorer: (job) async => nearCopyScores(job));
      expect(await throwing.compare('a', [const NearOther('b')]), [null]);
      final badScorer = LibraryNearLooks((id) async => again,
          scorer: (job) async => throw StateError('isolate'));
      expect(await badScorer.compare('a', [const NearOther('b')]), [null]);
    });

    test('a photo that became a meal is held against its meal\'s thumbnail '
        'too: either picture that looks like it counts, and the stored one '
        'answers when the library\'s is gone or changed', () async {
      // Review, 2026-11-30: the first of two shots deleted or cropped in
      // Photos before the second was decided let the second be logged as
      // a second meal.
      final first = cameraJpeg(CorpusScene(1), firstShot);
      final meal = makeMealThumb(first)!;
      final thumbs = <String, Uint8List>{'second': again};
      final looks = LibraryNearLooks((id) async => thumbs[id],
          scorer: (job) async => nearCopyScores(job));
      Future<bool?> one(NearOther other) async =>
          (await looks.compare('second', [other])).single;
      // Deleted from the library: its meal's thumbnail answers.
      expect(await one(NearOther('first', stored: () async => meal)), isTrue);
      expect(await one(const NearOther('first')), isNull);
      // Cropped in Photos: the library shows another picture now.
      thumbs['first'] = libraryThumb(cameraJpeg(
          CorpusScene(1), const CorpusShot('cropped', crop: 0.15)));
      expect(await one(const NearOther('first')), isFalse);
      expect(await one(NearOther('first', stored: () async => meal)), isTrue);
      // Another meal's photo looks like neither.
      thumbs['other'] = thumbOf(2);
      expect(
          await one(NearOther('other',
              stored: () async =>
                  makeMealThumb(cameraJpeg(CorpusScene(2), firstShot)))),
          isFalse);
      // A stored read that fails tells nothing, and spoils nothing else.
      expect(
          await looks.compare('second', [
            NearOther('first', stored: () async => throw StateError('db')),
            NearOther('gone', stored: () async => meal),
          ]),
          [false, true]);
    });

    test('all the reads together get at most totalLimit: past it nothing more '
        'is read, and what was compared still counts', () async {
      // Review, 2026-11-30: eight neighbours whose reads each stalled for
      // their 3 s took longer than an iPhone background run lasts (~22 s).
      final reads = <String>[];
      final looks = LibraryNearLooks((id) async {
        reads.add(id);
        if (id.startsWith('slow')) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        return id == 'a' ? thumbOf(1) : again;
      },
          readLimit: const Duration(milliseconds: 200),
          totalLimit: const Duration(milliseconds: 300),
          scorer: (job) async => nearCopyScores(job));
      final out = await looks.compare('a', [
        const NearOther('near'),
        const NearOther('slow1'),
        const NearOther('slow2'),
        const NearOther('slow3'),
        const NearOther('slow4'),
        const NearOther('late'),
      ]);
      expect(out.first, isTrue);
      expect(out.last, isNull);
      expect(reads, isNot(contains('late')));
      expect(reads, isNot(contains('slow4')));
    });

    test('a meal\'s stored thumbnail is read before the other library '
        'thumbnails: library reads that stall cannot use up its time',
        () async {
      // Review, 2026-11-30: read last, it shared totalLimit with library
      // reads that had stalled (a thumbnail iOS fetches from iCloud), so
      // the first of two shots deleted from Photos could no longer answer.
      final meal = makeMealThumb(cameraJpeg(CorpusScene(1), firstShot))!;
      final reads = <String>[];
      final looks = LibraryNearLooks((id) {
        reads.add('library $id');
        // The photo's own thumbnail is at hand; every other one stalls.
        return id == 'second'
            ? Future.value(again)
            : Completer<Uint8List?>().future;
      },
          readLimit: const Duration(milliseconds: 100),
          totalLimit: const Duration(milliseconds: 150),
          scorer: (job) async => nearCopyScores(job));
      final out = await looks.compare('second', [
        const NearOther('stalled1'),
        const NearOther('stalled2'),
        NearOther('first', stored: () async {
          reads.add('stored first');
          return meal;
        }),
      ]);
      expect(out, [null, null, true]);
      expect(reads.take(3),
          ['library second', 'stored first', 'library stalled1']);
    });

    test('the default scorer runs on a worker isolate', () async {
      final looks = LibraryNearLooks((id) async => id == 'a' ? thumbOf(1) : again);
      expect(await looks.compare('a', [const NearOther('b')]), [true]);
    });
  });
}

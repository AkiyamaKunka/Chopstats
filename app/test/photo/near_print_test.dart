// The near-copy comparison (services/photo/near_print.dart) and the
// evidence for its threshold, on the generated corpus
// (test/support/near_copy_corpus.dart): 8 scenes, each photo made into the
// library's thumbnail both ways a phone makes it (iOS: 160 px on the long
// side; Android: on the short side).
//
// Every pair is scored both ways round, as the score is not symmetric: the
// other photo is laid over the one being checked, and the contrast scaling
// is the checked one's. An engine checks the photo it holds against the
// photos the rule already knows. As the scans meet two shots (oldest
// first), that is the second one against the first: the right-hand column
// below, "other checked". The second can be the one known first (a first
// shot that reached the library late, say): the left-hand column, "first
// checked".
//
// Measured on 2026-11-30, the worst score per kind over the 8 scenes and
// both thumbnail styles (the worst block's mean colour difference, 0–255,
// scaled up for a checked photo of little contrast: nearCopyContrastFloor):
//
//   second shots (must be near-copies)      first checked    other checked
//   re-encoded at JPEG quality 55                1.2              1.2
//   resized to 60% / to 40%, re-encoded       4.8 / 3.7        4.6 / 4.0
//   cropped 3% on every side / 5% on one      5.3 / 4.9        8.1 / 8.0
//   8% brighter / 8% darker                   7.0 / 1.0        6.8 / 1.0
//   shifted 0.75% / 2% of the frame           6.3 / 5.1        7.3 / 6.7
//   turned 1 degree                              5.1              4.2
//   sensor noise / warmer / softer focus   0.6 / 2.7 / 1.3  0.6 / 2.7 / 1.4
//   shifted, brighter, noisier, re-encoded       7.2              7.6
//   cropped, darker, turned and resized          6.1              7.0
//
//   other photos (must not be)                        closest
//   the same meal from a step to the side       19.1             17.5
//   a hand reaching in                          28.8             28.7
//   a hand with chopsticks over the plate       47.8             44.5
//   the same meal, zoomed in a third            60.2             62.8
//   the leftovers, mostly eaten                 60.8             69.4
//   the same plate with another dish            67.1             57.7
//   the empty plate                             82.7             93.3
//   another meal on another table              105.9             77.7
//
// The threshold, 12, sits between the worst second shot (8.1) and the
// closest other photo (17.5) with a factor of about 1.5 on either side,
// whichever photo is checked (with the first one checked, 7.2 and 19.1);
// the tests below hold both sides to a factor of 1.4 ([_margin]). On the
// side of caution: a photo wrongly called a near-copy is a meal not logged
// (Edit meal's Log as a separate meal brings it back), while a near-copy
// missed is a meal logged twice, as before the rule. Generated pictures
// are smoother than photos: the margins are the corpus's, not a promise
// about every real pair (docs/ARCHITECTURE.md says so).
//
// In dim light (both photos at 0.55, 0.4 and 0.25 of the light: dimLights;
// the first photo's contrast falls from about 54 to 29, 21 and 14), the
// worst second shot scores 6.2, 6.5 and 6.3 with the first checked, and
// 8.0, 7.9 and 7.7 with the other checked. The closest other photo, the
// step to the side, scores 13.1, 13.2 and 12.5 with the first checked, and
// 11.8, 12.1 and 11.9 with the step photo checked: under the threshold in
// 1 pair of 16 at 0.55 and 1 at 0.25, which are called near-copies
// (docs/ARCHITECTURE.md lists this among the rule's limits). A hand
// reaching in scores 28 or more either way, every other kind 40 or more.
// On the plain colour difference, before the scaling, the review
// (2026-11-30) found a hand reaching in a "near-copy" in 2 of 16 pairs at
// 0.4 and 3 of 16 at 0.25, a hand with chopsticks in 2 of 16 at 0.25, and
// the step to the side in 2 of 16 at 0.55 and 0.4 and 12 of 16 at 0.25.
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:calorie_tracker/services/analyzer/normalize.dart'
    show makeMealThumb;
import 'package:calorie_tracker/services/photo/near_print.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../support/near_copy_corpus.dart';

/// The factor every second shot and every other photo keeps from the
/// threshold, whichever photo is checked: a second shot scores at most
/// nearCopyMaxScore / [_margin], another photo at least
/// nearCopyMaxScore * [_margin] (in dim light, all but [_step]).
const double _margin = 1.4;

/// The other photo that comes closest, and in dim light under the
/// threshold in a pair of 16 with it checked (the header says where).
const String _step = 'the same meal from a step to the side';

/// One kind's scores over the scenes and both thumbnail styles, both ways
/// round: [firstChecked] with the scene's first shot checked against the
/// other photo (nearCopyScore(first, other)), [otherChecked] with the other
/// photo checked against the first shot, as the scans meet two shots.
class _Scores {
  _Scores(this.near);

  /// A second shot: it must be a near-copy.
  final bool near;
  final List<double> firstChecked = [];
  final List<double> otherChecked = [];

  List<double> get both => [...firstChecked, ...otherChecked];
  double get worst => both.reduce((a, b) => a > b ? a : b);
  double get closest => both.reduce((a, b) => a < b ? a : b);
}

/// A stopwatch the test moves by hand ([move]): LibraryNearLooks measures
/// its totalLimit on it. Like a new Stopwatch, it is stopped until start(),
/// and time that passes while it is stopped is not counted, so a budget
/// whose clock was never started never runs out here either (review,
/// 2026-12-12).
class _HandStopwatch implements Stopwatch {
  Duration _elapsed = Duration.zero;
  bool _running = false;

  /// [by] passes: counted if the stopwatch is running.
  void move(Duration by) {
    if (_running) _elapsed += by;
  }

  @override
  Duration get elapsed => _elapsed;
  @override
  int get elapsedMicroseconds => _elapsed.inMicroseconds;
  @override
  int get elapsedMilliseconds => _elapsed.inMilliseconds;
  @override
  int get elapsedTicks => _elapsed.inMicroseconds;
  @override
  int get frequency => Duration.microsecondsPerSecond;
  @override
  bool get isRunning => _running;
  @override
  void reset() => _elapsed = Duration.zero;
  @override
  void start() => _running = true;
  @override
  void stop() => _running = false;
}

/// Light -> kind -> scores, and the looks of some pairs.
typedef _Measured = (
  Map<double, Map<String, _Scores>>,
  List<(NearLook, NearLook, bool)>,
);

/// The scenes of [seeds] at their own light and at each of [dimLights]: each
/// scene's second shots and other photos against its first shot, all at that
/// light, both ways round, kind by kind; and the looks of half the pairs in
/// the corpus's own light.
_Measured _measure(List<int> seeds) {
  final out = <double, Map<String, _Scores>>{};
  final pairs = <(NearLook, NearLook, bool)>[];
  for (final seed in seeds) {
    final scene = CorpusScene(seed);
    for (final light in const [1.0, ...dimLights]) {
      final kinds = out[light] ??= {};
      final first = img.decodeJpg(cameraJpeg(scene, firstShot.inLight(light)))!;
      final others = {
        for (final shot in duplicateShots)
          shot.name: (cameraJpeg(scene, shot.inLight(light)), true),
        for (final nd in notDuplicates)
          nd.name: (nd.make(seed, light: light), false),
      }.map((name, value) =>
          MapEntry(name, (img.decodeJpg(value.$1)!, value.$2)));
      for (final style in ThumbStyle.values) {
        final a = nearLookOf(thumbOfPhoto(first, style: style))!;
        others.forEach((name, value) {
          final (photo, near) = value;
          final b = nearLookOf(thumbOfPhoto(photo, style: style))!;
          kinds.putIfAbsent(name, () => _Scores(near))
            ..firstChecked.add(nearCopyScore(a, b) ?? double.infinity)
            ..otherChecked.add(nearCopyScore(b, a) ?? double.infinity);
          if (light == 1 && style == ThumbStyle.fitLong && seed <= 4) {
            pairs.add((a, b, near));
          }
        });
      }
    }
  }
  return (out, pairs);
}

/// [_measure] of every scene, a quarter of them in each of four isolates: a
/// minute's work one after the other, in a file others wait for.
Future<_Measured> _measureAll() async {
  final parts = await Future.wait([
    for (var part = 0; part < 4; part++)
      Isolate.run(() => _measure([
            for (final (i, seed) in corpusSeeds.indexed)
              if (i % 4 == part) seed,
          ])),
  ]);
  final (scores, pairs) = parts.first;
  for (final (more, morePairs) in parts.skip(1)) {
    more.forEach((light, kinds) => kinds.forEach((name, s) {
          scores[light]![name]!
            ..firstChecked.addAll(s.firstChecked)
            ..otherChecked.addAll(s.otherChecked);
        }));
    pairs.addAll(morePairs);
  }
  return (scores, pairs);
}

void main() {
  // Every comparison in the corpus's own light, once: kind -> scores.
  var scores = <String, _Scores>{};
  // Light -> kind -> scores, over the scenes and both styles.
  var dim = <double, Map<String, _Scores>>{};
  // (first, other) looks of half the scenes, for the symmetry test.
  var pairs = <(NearLook, NearLook, bool)>[];

  setUpAll(() async {
    final (measured, looks) = await _measureAll();
    scores = measured[1.0]!;
    dim = {for (final light in dimLights) light: measured[light]!};
    pairs = looks;
  });

  test('the corpus has every kind the threshold was chosen against', () {
    expect(scores.values.where((s) => s.near), hasLength(duplicateShots.length));
    expect(
        scores.values.where((s) => !s.near), hasLength(notDuplicates.length));
    for (final s in scores.values) {
      expect(s.firstChecked,
          hasLength(corpusSeeds.length * ThumbStyle.values.length));
      expect(s.otherChecked, hasLength(s.firstChecked.length));
    }
  });

  test('every second shot is a near-copy whichever photo is checked, with '
      'margin: at most the threshold over 1.4', () {
    scores.forEach((name, s) {
      if (!s.near) return;
      expect(s.worst, lessThanOrEqualTo(nearCopyMaxScore / _margin),
          reason: name);
    });
  });

  test('no other photo is a near-copy whichever photo is checked, with '
      'margin: at least 1.4 times the threshold', () {
    scores.forEach((name, s) {
      if (s.near) return;
      expect(s.closest, greaterThanOrEqualTo(nearCopyMaxScore * _margin),
          reason: name);
    });
  });

  test('the verdict is the same whichever photo is checked first', () {
    // Each engine compares the photo it holds with the one already known:
    // two near-copies must find each other from either side.
    expect(pairs,
        hasLength(4 * (duplicateShots.length + notDuplicates.length)));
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
      'fraction of the light, each checked against the other', () {
    test('every second shot is a near-copy whichever photo is checked, with '
        'the same margin', () {
      expect(dim.keys, dimLights);
      dim.forEach((light, kinds) {
        expect(kinds.values.where((s) => s.near),
            hasLength(duplicateShots.length));
        kinds.forEach((name, s) {
          if (!s.near) return;
          expect(s.worst, lessThanOrEqualTo(nearCopyMaxScore / _margin),
              reason: '$name, at $light of the light');
        });
      });
    });

    test('no other photo but the step to the side is a near-copy whichever '
        'photo is checked, with the same margin', () {
      dim.forEach((light, kinds) {
        expect(kinds.values.where((s) => !s.near),
            hasLength(notDuplicates.length));
        kinds.forEach((name, s) {
          if (s.near || name == _step) return;
          expect(s.closest, greaterThanOrEqualTo(nearCopyMaxScore * _margin),
              reason: '$name, at $light of the light');
        });
      });
    });

    test('the step to the side: never a near-copy with the first photo '
        'checked; with the step photo checked, in at most 1 pair of 16 at a '
        'light, just under the threshold (11.8 at 0.55 and 11.9 at a '
        'quarter of the light)', () {
      dim.forEach((light, kinds) {
        final step = kinds[_step]!;
        final at = 'at $light of the light';
        expect(step.firstChecked.where((v) => v <= nearCopyMaxScore), isEmpty,
            reason: at);
        expect(step.otherChecked.where((v) => v <= nearCopyMaxScore).length,
            lessThanOrEqualTo(1),
            reason: at);
        expect(step.closest, greaterThan(nearCopyMaxScore - 1), reason: at);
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

    test('a picture shaped or framed too differently to be laid over the '
        'photo\'s tells nothing, as one that is gone: the pipeline makes the '
        'photo wait for such a neighbour still waiting for its answer',
        () async {
      final wide = img.decodeJpg(cameraJpeg(CorpusScene(1), firstShot))!;
      final flat = img.Image(width: 160, height: 120);
      img.fill(flat, color: img.ColorRgb8(128, 128, 128));
      final thumbs = {
        'a': thumbOf(1),
        'tall': img.encodeJpg(
            img.copyResize(img.copyRotate(wide, angle: 90), height: 160)),
        'flat': img.encodeJpg(flat),
        'b': again,
      };
      final looks = LibraryNearLooks((id) async => thumbs[id],
          scorer: (job) async => nearCopyScores(job));
      expect(
          await looks.compare('a', [
            const NearOther('tall'),
            const NearOther('flat'),
            const NearOther('gone'),
            const NearOther('b'),
          ]),
          [null, null, null, true]);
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

    test('either picture that looks like the photo makes it a near-copy, '
        'whichever of the two is read last', () async {
      // Bug hunt, 2026-12-12 (mut-3): only "the library picture far, the
      // stored one near" was pinned, so letting the last picture decide
      // survived. A burst of shots: the plate (a meal), its near-copy
      // (whose stored picture is the plate's meal thumbnail), then a shot
      // that drifted, near the near-copy's library picture and far from the
      // meal's: with the last picture deciding, it was logged as a second
      // meal.
      const near = nearCopyMaxScore - 4, far = nearCopyMaxScore + 20;
      final pic = Uint8List.fromList([1, 2, 3]);
      // The scores of the neighbour's library picture and its stored one,
      // in the order they are read.
      Future<bool?> one(double? library, double? stored) async {
        final looks = LibraryNearLooks((id) async => pic,
            scorer: (job) async => [library, stored]);
        return (await looks
                .compare('photo', [NearOther('meal', stored: () async => pic)]))
            .single;
      }
      expect(await one(near, far), isTrue);
      expect(await one(far, near), isTrue);
      expect(await one(near, near), isTrue);
      expect(await one(far, far), isFalse);
      // A picture that cannot be compared tells nothing either way.
      expect(await one(near, null), isTrue);
      expect(await one(null, near), isTrue);
      expect(await one(far, null), isFalse);
      expect(await one(null, far), isFalse);
      expect(await one(null, null), isNull);
      // The threshold itself is near, in either place.
      expect(await one(nearCopyMaxScore, far), isTrue);
      expect(await one(far, nearCopyMaxScore), isTrue);
    });

    test('all the reads together get at most totalLimit: past it nothing more '
        'is read, and what was compared still counts', () async {
      // Review, 2026-11-30: eight neighbours whose reads each stalled for
      // their 3 s took longer than an iPhone background run lasts (~22 s).
      // The budget runs on a stopwatch the test moves, so a busy machine
      // cannot change what is read (CI, 2026-12-12: with real delays, slow4
      // was read). A VM timer counts whole milliseconds, so the timeout of
      // a stalled read can fire up to one before the budget's end: slow3's
      // fires 0.4 ms short of it, and what is left must start no read.
      final clock = _HandStopwatch();
      final own = thumbOf(1);
      final reads = <String>[];
      final looks = LibraryNearLooks((id) {
        reads.add(id);
        switch (id) {
          case 'slow1' || 'slow2':
            clock.move(const Duration(milliseconds: 120));
          case 'slow3':
            // From 240 ms to 0.4 ms short of the budget's end.
            clock.move(const Duration(milliseconds: 60) -
                const Duration(microseconds: 400));
            return Completer<Uint8List?>().future;
        }
        return Future.value(id == 'a' ? own : again);
      },
          readLimit: const Duration(milliseconds: 200),
          totalLimit: const Duration(milliseconds: 300),
          stopwatch: () => clock,
          scorer: (job) async => nearCopyScores(job));
      final out = await looks.compare('a', [
        const NearOther('near'),
        const NearOther('slow1'),
        const NearOther('slow2'),
        const NearOther('slow3'),
        const NearOther('slow4'),
        const NearOther('late'),
      ]);
      expect(out, [true, true, true, null, null, null]);
      expect(reads, ['a', 'near', 'slow1', 'slow2', 'slow3']);
    });

    test('the budget runs on a real clock started with each comparison: '
        'reads that never answer stop at totalLimit', () async {
      // Review, 2026-12-12: the test above moves its own clock, so a
      // comparison whose stopwatch was never started (a new one counts
      // nothing until then, and the budget never ran out) passed it. Eight
      // stalled iCloud reads would then take 8 × readLimit, longer than an
      // iPhone background run lasts. Only what load cannot change is
      // checked: a busy machine fires the timeouts late, which reads less,
      // never more.
      final pic = Uint8List.fromList([1, 2, 3]);
      final reads = <String>[];
      final looks = LibraryNearLooks((id) {
        reads.add(id);
        return id == 'a' ? Future.value(pic) : Completer<Uint8List?>().future;
      },
          readLimit: const Duration(milliseconds: 200),
          totalLimit: const Duration(milliseconds: 300),
          scorer: (job) async => List<double?>.filled(job.$2.length, null));
      final out = await looks
          .compare('a', [for (var i = 1; i <= 5; i++) NearOther('stall$i')]);
      expect(out, List<bool?>.filled(5, null));
      expect(reads, contains('stall1'));
      expect(reads, isNot(contains('stall4')));
      expect(reads, isNot(contains('stall5')));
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

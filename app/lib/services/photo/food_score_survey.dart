/// SPIKE BUILD ONLY (2026-11-29; an internal TestFlight build, never merged,
/// never submitted): how well the on-phone food check would order a
/// background run's photos (the options report's "likely food first"), on
/// the owner's own photos.
///
/// In the open app only (the diagnostics page), on the owner's tap: every
/// photo of the last 7 days but screenshots and Meta glasses photos (which
/// have their own check) is shown to the food check the glasses check uses
/// (food_prefilter.dart foodScoreViaImageIO, Apple's on-device classifier
/// through ios/Runner/ImageIOPlugin.swift), timed, and compared with what
/// the app made of it: a meal (or leftovers of one), not food, or not
/// known (never checked, failed, a meal since deleted). Saved, downloaded
/// and AirDropped images are among them: the library does not say which
/// photo a camera took (data review, 2026-11-29), so the page says
/// "photos". The summary says how a threshold would have done
/// ([summarizeSurvey]), and the scores can be shared as a CSV file
/// ([surveyCsv]).
///
/// Nothing is sent anywhere. The survey keeps only each photo's date,
/// score, time, label and a short hash of its library id ([SurveyPhoto]).
/// Reading an original makes photo_manager write a full-size copy of it,
/// EXIF and all, into the app's temporary folder (origin_cache.dart), so
/// the survey deletes the copies its own reads made of photos taken before
/// the automatic window starts, which no scan reads: the launch prune
/// would keep those for days (data review, 2026-11-29). A copy that was
/// there before the read is left, and so is every copy of a photo in the
/// window: the scans read those anyway, maybe at this moment, and the
/// launch prune removes them once they are past it.
library;

import 'dart:convert';
import 'dart:io' show Directory, File;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show md5;
import 'package:flutter/foundation.dart' show compute;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/contracts.dart';
import 'food_prefilter.dart';
import 'glasses.dart' show MetaGlassesStrings;
import 'origin_cache.dart' show kOriginCacheDirName;
import 'photo_hash.dart' show originalBytesMd5;
import 'photo_library.dart';
import 'watcher.dart' show lookbackCutoff;

/// How many days back the survey looks.
const int surveyDays = 7;

/// The last survey's photos, kept so the page shows them again.
const String surveyPrefsKey = 'spike.food_survey_v1';

/// What the app made of a photo.
enum SurveyLabel {
  /// A meal names it, or its ledger row is a meal or leftovers of one.
  meal,

  /// Its ledger row is a skip that became no meal: the AI (or the glasses
  /// check) said it is not food.
  notFood,

  /// Never checked, failed, or its meal was deleted.
  unknown,
}

/// One photo's result. [score] null: it could not be scored.
class SurveyPhoto {
  const SurveyPhoto(
      {required this.taken,
      required this.score,
      required this.ms,
      required this.label,
      required this.hash});
  final DateTime taken;
  final double? score;
  final int ms;
  final SurveyLabel label;

  /// The first 10 hex characters of md5(library id): no id, no content.
  final String hash;

  Map<String, Object?> toJson() => {
        't': taken.toUtc().toIso8601String(),
        's': score,
        'ms': ms,
        'l': label.name,
        'h': hash,
      };

  static SurveyPhoto? fromJson(Object? j) {
    if (j is! Map) return null;
    final t = DateTime.tryParse('${j['t']}');
    final label =
        SurveyLabel.values.where((v) => v.name == j['l']).firstOrNull;
    if (t == null || label == null) return null;
    final s = j['s'];
    final ms = j['ms'];
    return SurveyPhoto(
        taken: t,
        score: s is num ? s.toDouble() : null,
        ms: ms is num ? ms.round() : 0,
        label: label,
        hash: '${j['h'] ?? ''}');
  }
}

/// A survey: its photos and what it left out.
class SurveyResult {
  const SurveyResult(
      {required this.at,
      required this.photos,
      this.screenshots = 0,
      this.glasses = 0,
      this.noAccess = false});
  final DateTime at;
  final List<SurveyPhoto> photos;
  final int screenshots, glasses;
  final bool noAccess;

  String encode() => jsonEncode({
        'at': at.toUtc().toIso8601String(),
        'screenshots': screenshots,
        'glasses': glasses,
        'no_access': noAccess,
        'photos': [for (final p in photos) p.toJson()],
      });

  static SurveyResult? decode(String? stored) {
    if (stored == null || stored.isEmpty) return null;
    try {
      final j = jsonDecode(stored);
      if (j is! Map) return null;
      final at = DateTime.tryParse('${j['at']}');
      if (at == null) return null;
      int n(Object? v) => v is num ? v.round() : 0;
      return SurveyResult(
          at: at,
          screenshots: n(j['screenshots']),
          glasses: n(j['glasses']),
          noAccess: j['no_access'] == true,
          photos: [
            if (j['photos'] case final List list)
              for (final p in list) ?SurveyPhoto.fromJson(p),
          ]);
    } catch (_) {
      return null;
    }
  }
}

/// The score ranges the summary counts in.
const List<double> surveyBucketEdges = [0, 0.02, 0.05, 0.10, 0.20, 0.40, 0.70, 1.0];

/// What the summary says.
class SurveySummary {
  const SurveySummary({
    required this.total,
    required this.meals,
    required this.notFood,
    required this.unknown,
    required this.failed,
    required this.lowestMealScore,
    required this.skippedNotFood,
    required this.meanMs,
    required this.maxMs,
    required this.buckets,
  });

  /// Photos scored, and of them meals, not food, not known.
  final int total, meals, notFood, unknown;

  /// Photos that could not be scored.
  final int failed;

  /// The lowest score of a meal photo: below it nothing would skip a meal.
  /// Null: no meal was scored.
  final double? lowestMealScore;

  /// Not-food photos scored below [lowestMealScore].
  final int skippedNotFood;

  /// The food check's time per photo, over every photo it ran on.
  final int meanMs, maxMs;

  /// One row per range of [surveyBucketEdges].
  final List<({String range, int meals, int notFood, int unknown})> buckets;
}

String _edge(double v) => v.toStringAsFixed(2);

/// [photos] summed up. Pure.
SurveySummary summarizeSurvey(List<SurveyPhoto> photos) {
  final scored = [for (final p in photos) if (p.score != null) p];
  int count(SurveyLabel l) => scored.where((p) => p.label == l).length;
  final mealScores = [
    for (final p in scored)
      if (p.label == SurveyLabel.meal) p.score!
  ];
  final lowest = mealScores.isEmpty
      ? null
      : mealScores.reduce((a, b) => a < b ? a : b);
  final skipped = lowest == null
      ? 0
      : scored
          .where((p) => p.label == SurveyLabel.notFood && p.score! < lowest)
          .length;
  final timed = [for (final p in photos) if (p.score != null) p.ms];
  final buckets = <({String range, int meals, int notFood, int unknown})>[];
  for (var i = 0; i + 1 < surveyBucketEdges.length; i++) {
    final lo = surveyBucketEdges[i], hi = surveyBucketEdges[i + 1];
    final last = i + 2 == surveyBucketEdges.length;
    bool inside(double s) => s >= lo && (last ? s <= hi : s < hi);
    int n(SurveyLabel l) =>
        scored.where((p) => p.label == l && inside(p.score!)).length;
    buckets.add((
      range: '${_edge(lo)}–${_edge(hi)}',
      meals: n(SurveyLabel.meal),
      notFood: n(SurveyLabel.notFood),
      unknown: n(SurveyLabel.unknown),
    ));
  }
  return SurveySummary(
    total: scored.length,
    meals: count(SurveyLabel.meal),
    notFood: count(SurveyLabel.notFood),
    unknown: count(SurveyLabel.unknown),
    failed: photos.length - scored.length,
    lowestMealScore: lowest,
    skippedNotFood: skipped,
    meanMs: timed.isEmpty
        ? 0
        : (timed.reduce((a, b) => a + b) / timed.length).round(),
    maxMs: timed.isEmpty ? 0 : timed.reduce((a, b) => a > b ? a : b),
    buckets: buckets,
  );
}

/// The scores as CSV, oldest first: the photo's local date and time, its
/// hash, its score (empty: not scored), the check's milliseconds and the
/// label. No id, name, place or image.
String surveyCsv(List<SurveyPhoto> photos) {
  String two(int n) => n.toString().padLeft(2, '0');
  final rows = [...photos]..sort((a, b) => a.taken.compareTo(b.taken));
  return [
    'taken_local,photo_hash,score,check_ms,label',
    for (final p in rows)
      () {
        final t = p.taken.toLocal();
        return '${t.year}-${two(t.month)}-${two(t.day)} '
            '${two(t.hour)}:${two(t.minute)},'
            '${p.hash},${p.score?.toStringAsFixed(4) ?? ''},${p.ms},'
            '${p.label.name}';
      }(),
  ].join('\n');
}

/// A short, one-way name for a library id.
String surveyHash(String assetId) =>
    md5.convert(utf8.encode(assetId)).toString().substring(0, 10);

/// Whether [fileName] is a Meta glasses import's (glasses.dart's marker).
bool _glassesName(String fileName) {
  final squashed = fileName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  return MetaGlassesStrings.filenameMarkers.any((m) =>
      squashed.contains(m.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')));
}

/// [dao]'s answer for one photo.
Future<SurveyLabel> surveyLabelFor(MealsDao dao,
    {required String assetId, required String imageHash}) async {
  try {
    if ((await dao.loggedAssetIds([assetId])).contains(assetId)) {
      return SurveyLabel.meal;
    }
    final row = await dao.photoStatus(imageHash);
    if (row == null) return SurveyLabel.unknown;
    return switch (row.status) {
      IngestionStatus.saved => SurveyLabel.meal,
      // Leftovers deducted from a meal keep that meal's id.
      IngestionStatus.skipped =>
        row.mealId != null ? SurveyLabel.meal : SurveyLabel.notFood,
      _ => SurveyLabel.unknown,
    };
  } catch (_) {
    return SurveyLabel.unknown;
  }
}

/// photo_manager's name stem for its copies of [assetId]'s files
/// (PMManager.m makeAssetOutputPath 3.10.0: the localIdentifier with '/'
/// as '_', then '_', the modification date, '_o_' and the file name).
String originCachePrefix(String assetId) => '${assetId.replaceAll('/', '_')}_';

/// The files directly in [dir] whose names start with [prefix]; none when
/// [dir] is missing or cannot be listed. Never throws.
Future<Set<String>> _filesStartingWith(Directory dir, String prefix) async {
  final names = <String>{};
  try {
    if (!await dir.exists()) return names;
    await for (final e in dir.list(followLinks: false)) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      if (name.startsWith(prefix)) names.add(name);
    }
  } catch (_) {}
  return names;
}

/// Runs the survey. [keepGoing] is asked before each photo (the page stops
/// it once the app leaves the screen). [lookbackDays]: the automatic
/// window's length (the setting), [tempDir]: where photo_manager keeps its
/// copies ([Directory.systemTemp] on iOS: origin_cache.dart). Never throws.
class FoodScoreSurvey {
  FoodScoreSurvey({
    required this.dao,
    required int Function() lookbackDays,
    PhotoLibrary? library,
    Future<FoodCheck> Function(Uint8List bytes)? check,
    Future<String> Function(Uint8List bytes)? hasher,
    Future<bool?> Function()? access,
    DateTime Function()? clock,
    Future<SharedPreferences> Function()? prefs,
    Directory Function()? tempDir,
  })  : _library = library ?? PhotoManagerLibrary(),
        // ignore: prefer_initializing_formals
        _lookbackDays = lookbackDays,
        _check = check ?? ((b) => foodScoreViaImageIO(b, background: false)),
        // Off the UI isolate: a week of originals, a few MB each.
        _hasher = hasher ?? ((b) => compute(originalBytesMd5, b)),
        _access = access ?? photoLibraryAccess,
        _clock = clock ?? DateTime.now,
        _prefs = prefs ?? SharedPreferences.getInstance,
        _tempDir = tempDir ?? (() => Directory.systemTemp);

  final MealsDao dao;
  final int Function() _lookbackDays;
  final PhotoLibrary _library;
  final Future<FoodCheck> Function(Uint8List bytes) _check;
  final Future<String> Function(Uint8List bytes) _hasher;
  final Future<bool?> Function() _access;
  final DateTime Function() _clock;
  final Future<SharedPreferences> Function() _prefs;
  final Directory Function() _tempDir;

  /// The last survey kept, if any.
  Future<SurveyResult?> last() async {
    try {
      final p = await _prefs();
      return SurveyResult.decode(p.getString(surveyPrefsKey));
    } catch (_) {
      return null;
    }
  }

  Future<SurveyResult> run(
      {void Function(int done, int total)? progress,
      bool Function()? keepGoing}) async {
    final now = _clock();
    if (await _access() == false) {
      return SurveyResult(at: now, photos: const [], noAccess: true);
    }
    List<LibraryAsset> assets;
    try {
      assets = await _library.imagesCreatedAfter(
          now.subtract(const Duration(days: surveyDays)),
          limit: 3000);
    } catch (_) {
      assets = const [];
    }
    var screenshots = 0, glasses = 0;
    final candidates = <LibraryAsset>[];
    for (final a in assets) {
      if (isScreenshotAsset(a)) {
        screenshots++;
        continue;
      }
      String name;
      try {
        name = await a.fileName();
      } catch (_) {
        name = '';
      }
      if (_glassesName(name)) {
        glasses++;
        continue;
      }
      candidates.add(a);
    }
    candidates.sort((a, b) => a.createDateTime.compareTo(b.createDateTime));
    // Taken before this, a photo is one no scan reads (see the library).
    final windowStart = lookbackCutoff(now, _lookbackDays());
    final cache = Directory('${_tempDir().path}/$kOriginCacheDirName');
    final photos = <SurveyPhoto>[];
    for (final (i, a) in candidates.indexed) {
      if (!(keepGoing?.call() ?? true)) break;
      progress?.call(i, candidates.length);
      double? score;
      var ms = 0;
      var label = SurveyLabel.unknown;
      try {
        final ownCopy = a.createDateTime.isBefore(windowStart);
        final prefix = originCachePrefix(a.id);
        final before = ownCopy
            ? await _filesStartingWith(cache, prefix)
            : const <String>{};
        Uint8List? bytes;
        try {
          bytes = await a.originBytes();
        } finally {
          // The copy this read made, at once, whether or not it gave bytes.
          if (ownCopy) {
            for (final name in await _filesStartingWith(cache, prefix)) {
              if (before.contains(name)) continue;
              try {
                await File('${cache.path}/$name').delete();
              } catch (_) {}
            }
          }
        }
        if (bytes != null && bytes.isNotEmpty) {
          final watch = Stopwatch()..start();
          final c = await _check(bytes);
          ms = watch.elapsedMilliseconds;
          if (c.status == FoodCheckStatus.ok) score = c.score;
          label = await surveyLabelFor(dao,
              assetId: a.id, imageHash: await _hasher(bytes));
        }
      } catch (_) {
        // Not scored: counted as such.
      }
      photos.add(SurveyPhoto(
          taken: a.createDateTime,
          score: score,
          ms: ms,
          label: label,
          hash: surveyHash(a.id)));
    }
    progress?.call(photos.length, candidates.length);
    final result = SurveyResult(
        at: now, photos: photos, screenshots: screenshots, glasses: glasses);
    try {
      await (await _prefs()).setString(surveyPrefsKey, result.encode());
    } catch (_) {}
    return result;
  }
}

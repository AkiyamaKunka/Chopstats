// photo_manager's iOS original-file cache (tmp/.image) is pruned at launch
// to what the automatic scans can still read (run 7, P3).
import 'dart:io';

import 'package:calorie_tracker/services/photo/origin_cache.dart';
import 'package:calorie_tracker/services/photo/watcher.dart'
    show lookbackCutoff;
import 'package:flutter_test/flutter_test.dart';

import '../support/source_code.dart';

void main() {
  late Directory tmp;
  late Directory cache;
  final now = DateTime(2026, 10, 31, 9, 41);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ct_origin_cache');
    cache = await Directory('${tmp.path}/.image').create();
  });
  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  Future<File> fileAt(String path, DateTime modified) async {
    final f = await File(path).create(recursive: true);
    await f.writeAsBytes(List.filled(16, 7));
    await f.setLastModified(modified);
    return f;
  }

  group('pruneOriginCache', () {
    test('deletes only the regular files in .image older than the cutoff',
        () async {
      final fresh = await fileAt('${cache.path}/A_1_o_IMG_1.HEIC',
          now.subtract(const Duration(days: 1)));
      final old = await fileAt('${cache.path}/B_2_o_IMG_2.HEIC',
          now.subtract(const Duration(days: 4)));
      // Outside .image: never touched, however old.
      final outside = await fileAt(
          '${tmp.path}/other.jpg', now.subtract(const Duration(days: 40)));
      // A nested folder is never descended into.
      final nested = await fileAt('${cache.path}/sub/C_3_o_IMG_3.JPG',
          now.subtract(const Duration(days: 40)));

      final deleted = await pruneOriginCache(tmp,
          olderThan: now.subtract(const Duration(days: 3)));

      expect(deleted, 1);
      expect(await old.exists(), isFalse);
      expect(await fresh.exists(), isTrue);
      expect(await outside.exists(), isTrue);
      expect(await nested.exists(), isTrue);
      expect(await Directory('${cache.path}/sub').exists(), isTrue);
    });

    test('a link is never followed or deleted', () async {
      final target = await fileAt(
          '${tmp.path}/real_photo.jpg', now.subtract(const Duration(days: 40)));
      final link = Link('${cache.path}/D_4_o_IMG_4.JPG');
      await link.create(target.path);

      final deleted = await pruneOriginCache(tmp,
          olderThan: now.subtract(const Duration(days: 3)));

      expect(deleted, 0);
      expect(await link.exists(), isTrue);
      expect(await target.exists(), isTrue);
    });

    test('no .image folder: 0, no throw', () async {
      await cache.delete(recursive: true);
      expect(await pruneOriginCache(tmp, olderThan: now), 0);
      final missing = Directory('${tmp.path}/does_not_exist');
      expect(await pruneOriginCache(missing, olderThan: now), 0);
    });
  });

  group('originCachePruneCutoff', () {
    test('lies before the start of every automatic scan window', () {
      for (var days = 1; days <= 30; days++) {
        final cutoff = originCachePruneCutoff(now, days);
        // The scan window opens at local midnight days-1 days ago; a cache
        // file is written when its photo is first read, after it was taken.
        // Even with an hour of capture-clock skew, a file older than the
        // cutoff belongs to a photo before the window.
        expect(
            cutoff.add(const Duration(hours: 1))
                .isBefore(lookbackCutoff(now, days)),
            isTrue,
            reason: 'lookback $days');
      }
    });

    test('clamps the lookback like the scans do', () {
      expect(originCachePruneCutoff(now, 0),
          now.subtract(const Duration(days: 2)));
      expect(originCachePruneCutoff(now, 99),
          now.subtract(const Duration(days: 31)));
    });
  });

  test('the launch call prunes the given temp folder by the lookback',
      () async {
    final inWindow = await fileAt('${cache.path}/E_5_o_IMG_5.HEIC',
        now.subtract(const Duration(days: 2, hours: 23)));
    final pastWindow = await fileAt('${cache.path}/F_6_o_IMG_6.HEIC',
        now.subtract(const Duration(days: 3, hours: 1)));
    final deleted =
        await pruneOriginCacheAtLaunch(2, tmp: tmp, clock: () => now);
    expect(deleted, 1);
    expect(await inWindow.exists(), isTrue);
    expect(await pastWindow.exists(), isFalse);
  });

  // Android 10: photo_manager reads a photo by writing it whole into the
  // app's cache folder first (ScopedCache.kt), and nothing took the copies
  // out: every photo the scan checked stayed there, also once it was
  // deleted from the gallery.
  group('Android 10: the copies in the cache folder', () {
    test('old ones go; nothing else in the folder does', () async {
      final longAgo = now.subtract(const Duration(days: 4));
      final old = await fileAt('${tmp.path}/pm_1042_IMG_1.jpg', longAgo);
      final oldOriginal =
          await fileAt('${tmp.path}/pm_1043_o_IMG_2.jpg', longAgo);
      final fresh = await fileAt('${tmp.path}/pm_1044_IMG_3.jpg',
          now.subtract(const Duration(days: 1)));
      // The app's own files, other plugins' files, a folder and a link.
      final export = await fileAt('${tmp.path}/chopstats.json', longAgo);
      final other = await fileAt('${tmp.path}/my_pm_1.jpg', longAgo);
      final shared =
          await fileAt('${tmp.path}/shared_photos/u1/pm_1.jpg', longAgo);
      final folder = await fileAt('${tmp.path}/pm_folder/a.jpg', longAgo);
      final target = await fileAt('${cache.path}/real.jpg', longAgo);
      final link = Link('${tmp.path}/pm_1045_IMG_4.jpg');
      await link.create(target.path);

      final deleted = await pruneAndroidOriginCache(tmp,
          olderThan: now.subtract(const Duration(days: 3)));

      expect(deleted, 2);
      expect(await old.exists(), isFalse);
      expect(await oldOriginal.exists(), isFalse);
      for (final kept in [fresh, export, other, shared, folder, target]) {
        expect(await kept.exists(), isTrue, reason: kept.path);
      }
      expect(await link.exists(), isTrue);
    });

    test('the launch call goes by the lookback, and a missing folder is no '
        'error', () async {
      final inWindow = await fileAt('${tmp.path}/pm_1_a.jpg',
          now.subtract(const Duration(days: 2, hours: 23)));
      final pastWindow = await fileAt('${tmp.path}/pm_2_b.jpg',
          now.subtract(const Duration(days: 3, hours: 1)));
      expect(
          await pruneAndroidOriginCacheAtLaunch(2,
              cacheFolder: () async => tmp, clock: () => now),
          1);
      expect(await inWindow.exists(), isTrue);
      expect(await pastWindow.exists(), isFalse);

      final missing = Directory('${tmp.path}/none');
      expect(
          await pruneAndroidOriginCacheAtLaunch(2,
              cacheFolder: () async => missing, clock: () => now),
          0);
      expect(
          await pruneAndroidOriginCacheAtLaunch(2,
              cacheFolder: () async => throw StateError('no folder'),
              clock: () => now),
          0);
    });

    test('the start of the app runs it on Android', () {
      final init = codeOf(appSource('lib/ui/di.dart'))
          .replaceAll(RegExp(r'\s+'), ' ');
      expect(
          init,
          contains('if (Platform.isAndroid) { unawaited('
              'pruneAndroidOriginCacheAtLaunch(settings.lookbackDays)); }'));
    });
  });

  // Review 171, C3: photo_manager names each cached original after its
  // photo, and the date in that name is when the photo last changed in the
  // library (PMManager.m makeAssetOutputPath:
  // `<localIdentifier, '/' as '_'>_<modificationDate, %f>[_o]_<name>`).
  group('originCacheAssetModified', () {
    test('reads the date photo_manager names a cached file after', () {
      final at = DateTime.fromMicrosecondsSinceEpoch(1730371260123456,
          isUtc: true); // 2024-10-31 10:41:00.123456 UTC
      expect(
          originCacheAssetModified('ED7AC36B-A150-4C38-BB8C-B6D696F4F2ED_L0_001'
              '_1730371260.123456_o_IMG_0001.HEIC'),
          at);
      // A copy that is not the original (no '_o'), and a name with
      // underscores and dots of its own.
      expect(
          originCacheAssetModified('ED7AC36B-A150-4C38-BB8C-B6D696F4F2ED_L0_001'
              '_1730371260.123456_IMG_0001.HEIC'),
          at);
      expect(
          originCacheAssetModified('ED7AC36B-A150-4C38-BB8C-B6D696F4F2ED_L0_001'
              '_1730371260.123456_o_Lunch_2.5_v1.JPG'),
          at);
      expect(originCacheAssetModified(cacheName(now)), now.toUtc());
    });

    test('null for any other name, and for an asset with no date', () {
      for (final name in [
        '',
        'IMG_0001.HEIC',
        'A_1_o_IMG_1.HEIC', // no fraction: not a %f date
        '_1730371260.123456_o_IMG_0001.HEIC', // no identifier
        'ED7AC36B_L0_001_0.000000_o_IMG_0001.HEIC', // modificationDate nil
        'ED7AC36B_L0_001_1730371260.123456', // nothing after the date
        'ED7AC36B_L0_001_9999999999999.000000_o_IMG_0001.HEIC', // out of range
      ]) {
        expect(originCacheAssetModified(name), isNull, reason: name);
      }
    });
  });

  group('copies named for a photo dated before the window (C3)', () {
    /// photo_manager's copy of the photo [id] last changed in the library
    /// at [changed], written at [written].
    Future<File> copyOf(DateTime changed,
            {required DateTime written,
            String id = 'ED7AC36B-A150-4C38-BB8C-B6D696F4F2ED/L0/001',
            String file = 'IMG_0001.HEIC'}) =>
        fileAt('${cache.path}/${cacheName(changed, id: id, file: file)}',
            written);

    test('go however fresh the copy; the rest keep the written-time rule',
        () async {
      final cutoff = now.subtract(const Duration(days: 3));
      final fresh = now.subtract(const Duration(minutes: 5));
      // Read just now by an audit over a longer window: its photo was last
      // changed 25 days ago, out of every automatic scan's reach.
      final oldPhoto =
          await copyOf(now.subtract(const Duration(days: 25)), written: fresh);
      // A photo of yesterday: still in the window, kept.
      final recentPhoto = await copyOf(now.subtract(const Duration(days: 1)),
          written: fresh, file: 'IMG_0002.HEIC');
      // An old photo edited an hour ago: its name is dated then, so its
      // copy waits for the written-time rule, as before.
      final editedToday = await copyOf(
          now.subtract(const Duration(hours: 1)),
          written: fresh,
          file: 'IMG_0003.HEIC');
      // No date in the name (the asset had none): the written-time rule.
      final undated = await fileAt(
          '${cache.path}/ED7AC36B_L0_001_0.000000_o_IMG_0004.HEIC', fresh);
      // Named for a recent photo but written before the cutoff: goes, as
      // before.
      final writtenLongAgo = await copyOf(
          now.subtract(const Duration(days: 1)),
          written: now.subtract(const Duration(days: 4)),
          file: 'IMG_0005.HEIC');

      final deleted = await pruneOriginCache(tmp, olderThan: cutoff);

      expect(deleted, 2);
      expect(await oldPhoto.exists(), isFalse);
      expect(await writtenLongAgo.exists(), isFalse);
      expect(await recentPhoto.exists(), isTrue);
      expect(await editedToday.exists(), isTrue);
      expect(await undated.exists(), isTrue);
    });

    test('a 30-day coverage audit\'s copies of photos before the automatic '
        'window go at the next launch, not lookback + 1 days later',
        () async {
      // The audit reads the original of every photo in its window, today:
      // one photo a day for 30 days, each copy written a minute ago.
      final copies = <int, File>{};
      for (var day = 0; day < 30; day++) {
        copies[day] = await copyOf(
            now.subtract(Duration(days: day, hours: 1)),
            written: now.subtract(const Duration(minutes: 1)),
            id: 'P$day/L0/001',
            file: 'IMG_$day.HEIC');
      }

      final deleted =
          await pruneOriginCacheAtLaunch(2, tmp: tmp, clock: () => now);

      // Lookback 2: the cutoff is 3 days back. Days 3 to 29 go.
      expect(deleted, 27);
      for (final MapEntry(key: day, value: copy) in copies.entries) {
        expect(await copy.exists(), day < 3, reason: 'day $day');
      }
    });

    test('a copy of a photo in any automatic window is never deleted by its '
        'name', () async {
      for (var days = 1; days <= 30; days++) {
        final copy = await copyOf(lookbackCutoff(now, days),
            written: now, id: 'W$days/L0/001');
        final deleted =
            await pruneOriginCacheAtLaunch(days, tmp: tmp, clock: () => now);
        expect(deleted, 0, reason: 'lookback $days');
        expect(await copy.exists(), isTrue, reason: 'lookback $days');
      }
    });
  });
}

/// photo_manager's name for the cached original of the photo [id] last
/// changed in the library at [modified] (PMManager.m makeAssetOutputPath).
String cacheName(DateTime modified,
    {String id = 'ED7AC36B-A150-4C38-BB8C-B6D696F4F2ED/L0/001',
    String file = 'IMG_0001.HEIC'}) {
  final us = modified.microsecondsSinceEpoch;
  final seconds = us ~/ 1000000;
  final fraction = (us % 1000000).toString().padLeft(6, '0');
  return '${id.replaceAll('/', '_')}_$seconds.${fraction}_o_$file';
}

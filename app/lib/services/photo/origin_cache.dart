/// photo_manager's iOS cache of full-size originals, kept bounded.
///
/// WHY (run 7, P3): on iOS, photo_manager 3.x's `originBytes` is
/// `originFile` + `readAsBytes`, and `originFile` first writes the whole
/// original to `NSTemporaryDirectory()/.image/<id>_<modDate>_o_<name>`
/// (PMManager.m, PM_IMAGE_CACHE_PATH). Nothing but `clearFileCache` ever
/// removes those files, and the app never called it — so every photo the
/// watcher, a catch-up, the coverage audit or the picker read (food or
/// not, private ones included, GPS EXIF and all) stayed on disk as a
/// full-size copy, growing "Documents & Data" until iOS purged tmp.
///
/// NOT a full wipe: the cache is what makes it cheap to read a photo of the
/// window again (one with no verdict yet, or whose md5 is not remembered,
/// photo_hash_memory.dart), and a wipe racing an in-flight read would drop
/// a photo from that scan. Instead, once per app launch, only
/// the files of photos the automatic window cannot reach are deleted
/// ([originCachePruneCutoff]): no automatic scan can ask for those photos
/// again, so nothing it reads is ever pulled from under it. That is a file
/// first written before the cutoff, and one whose name says its photo was
/// last changed in the library before it ([originCacheAssetModified]): a
/// photo is taken before it is changed, so it lies before the window too.
/// The second rule is for a coverage audit (review 171, C3): over a window
/// of up to 30 days it reads up to 2000 originals in one run, and their
/// copies, written that day, used to stay lookback + 1 days. A user-run
/// coverage audit over a longer window, or the picker, simply fetches an
/// older original again. One started while the prune runs can find the
/// file it was just handed gone; every reader then takes that photo as
/// unreadable rather than failing (coverage.dart's audit,
/// originBytesByAssetId), and the next read fetches it again. The launch
/// prune is one pass over the folder, normally over before the user can
/// get to such a read; a prune run at any other time must wait until none
/// is running. A photo dated after its last change (a camera clock ahead,
/// a date set by hand) is merely read again by the scan that wants it; a
/// read that finds no bytes is retried (watcher.dart).
///
/// iOS only. Android never gets here: on API 29 and below `originFile` can
/// be the user's REAL photo, and on API 30+ no copy is made.
library;

import 'dart:io';

import 'watcher.dart' show clampLookbackDays;

/// photo_manager's image cache folder inside the temporary directory.
const String kOriginCacheDirName = '.image';

/// Files written before this, and those of photos last changed in the
/// library before it, are past every automatic scan's reach. The scan
/// window starts at local midnight `lookbackDays − 1` days before today
/// (lookbackCutoff), and a cache file is written when its photo is first
/// read, which is after the photo was taken, as any change to it is. One
/// extra day covers the window's midnight rounding and an hour of
/// capture-clock skew.
DateTime originCachePruneCutoff(DateTime now, int lookbackDays) =>
    now.subtract(Duration(days: clampLookbackDays(lookbackDays) + 1));

/// photo_manager's name for a cached file (PMManager.m
/// makeAssetOutputPath): `<id>_<modified>[_o]_<file name>`, where `<id>` is
/// the asset's localIdentifier with each '/' as '_' and `<modified>` its
/// modificationDate in seconds, as %f prints them; e.g.
/// `ED7A…F2ED_L0_001_1730371260.123456_o_IMG_0001.HEIC`. An identifier has
/// no dot, so the first `_<digits>.<digits>_` is the date.
final RegExp _cacheFileName = RegExp(r'^[^./]+?_(\d{1,12})\.(\d+)_.');

/// When the photo a cached file at [fileName] holds was last changed in
/// the library, as photo_manager's name for it says; null for a name of
/// any other shape, or one with no date (0: the asset had none).
DateTime? originCacheAssetModified(String fileName) {
  final match = _cacheFileName.firstMatch(fileName);
  if (match == null) return null;
  final seconds = int.parse(match[1]!);
  final micros = int.parse('${match[2]!}000000'.substring(0, 6));
  if (seconds == 0 && micros == 0) return null;
  return DateTime.fromMicrosecondsSinceEpoch(seconds * 1000000 + micros,
      isUtc: true);
}

/// Deletes the regular files directly inside `<tmp>/.image` last modified
/// before [olderThan], and those whose name says their photo was last
/// changed in the library before it ([originCacheAssetModified]); returns
/// how many went. Never recurses, never follows or deletes a link, ignores
/// a missing folder, skips a file it cannot stat or delete, and never
/// throws.
Future<int> pruneOriginCache(Directory tmp,
    {required DateTime olderThan}) async {
  var deleted = 0;
  try {
    final dir = Directory('${tmp.path}/$kOriginCacheDirName');
    if (!await dir.exists()) return 0;
    await for (final entity
        in dir.list(recursive: false, followLinks: false)) {
      if (entity is! File) continue; // folders and links are left alone
      try {
        final stat = await entity.stat();
        if (stat.type != FileSystemEntityType.file) continue;
        final photo = originCacheAssetModified(
            entity.path.substring(entity.path.lastIndexOf('/') + 1));
        if (!stat.modified.isBefore(olderThan) &&
            !(photo?.isBefore(olderThan) ?? false)) {
          continue;
        }
        await entity.delete();
        deleted++;
      } catch (_) {
        // One file that cannot be read or removed never stops the rest.
      }
    }
  } catch (_) {
    // Housekeeping must never surface an error.
  }
  return deleted;
}

/// The launch call (di.dart, iOS only, fire-and-forget). [tmp] defaults to
/// [Directory.systemTemp]: on iOS that is the app's `TMPDIR`, the same
/// `<container>/tmp` NSTemporaryDirectory() returns. NOT path_provider's
/// getTemporaryDirectory, which on iOS is Library/Caches.
Future<int> pruneOriginCacheAtLaunch(int lookbackDays,
        {Directory? tmp, DateTime Function() clock = DateTime.now}) =>
    pruneOriginCache(tmp ?? Directory.systemTemp,
        olderThan: originCachePruneCutoff(clock(), lookbackDays));

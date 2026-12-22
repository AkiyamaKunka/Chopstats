/// Meal-thumbnail resolution for the list UIs (spec §9 app-only), and the
/// photo itself to look at full size ([MealThumbResolver.viewFor]).
///
/// Resolution order of a thumbnail:
///   1. the stored meal_thumbs JPEG (written by the pipeline at save time);
///   2. for meals logged BEFORE thumbs existed: the photo library by the
///      meal's fileId (asset id) — for an Android id only once the md5 of
///      that asset's original bytes proves it is the meal's own photo — and
///      on success the result is written back to meal_thumbs, so the
///      backfill happens lazily exactly once per meal;
///   3. null → the caller renders a placeholder (text/manual meals, or the
///      gallery original is gone or no longer the meal's photo).
///
/// A small in-memory cache keeps scrolling smooth; negative results are
/// cached for the session too (a missing thumb would otherwise re-query the
/// library on every list rebuild).
library;

// ignore_for_file: prefer_initializing_formals

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import '../core/coerce.dart' show normalizeImageHash;
import '../core/contracts.dart';
import '../services/photo/photo_hash.dart' show originalBytesMd5;
import '../services/photo/photo_library.dart';

class MealThumbResolver {
  MealThumbResolver(
      {required MealsDao dao,
      PhotoLibrary? library,
      Future<String> Function(Uint8List original)? hasher,
      Future<bool?> Function() access = photoLibraryAccess})
      : _dao = dao,
        _library = library,
        _access = access,
        _hash = hasher ?? _md5OffTheUiIsolate;

  final MealsDao _dao;
  final PhotoLibrary? _library;

  /// Whether the photo library may be read, asked without a prompt.
  final Future<bool?> Function() _access;

  /// md5 of a photo's ORIGINAL bytes (spec §6.2), the meal's image_hash.
  final Future<String> Function(Uint8List original) _hash;

  /// An original is up to 25 MB: hashed on a worker isolate, as intake does.
  static Future<String> _md5OffTheUiIsolate(Uint8List original) =>
      compute(originalBytesMd5, original);

  static const int _cacheCap = 200; // ~200 × ~10 KB ≈ 2 MB ceiling
  final Map<int, Uint8List?> _cache = {};
  // In-flight dedup: a list build calls thumbFor for every visible row at
  // once; without this, each rebuild before resolve re-hits the DB/library.
  final Map<int, Future<Uint8List?>> _inFlight = {};

  /// The last of the photo checks, which run one at a time: each holds an
  /// original, and a list build asks for every visible meal at once.
  Future<void> _checks = Future.value();

  Future<Uint8List?> thumbFor(Meal meal) {
    if (_cache.containsKey(meal.id)) {
      return Future.value(_cache[meal.id]);
    }
    return _inFlight.putIfAbsent(
        meal.id,
        // Braces matter: Map.remove RETURNS the removed value — the future
        // itself — and whenComplete awaits a returned future, so the arrow
        // form makes the future await itself (verified deadlock).
        () => _resolve(meal).whenComplete(() {
              _inFlight.remove(meal.id);
            }));
  }

  Future<Uint8List?> _resolve(Meal meal) async {
    var bytes = await _dao.mealThumb(meal.id);
    if (bytes == null &&
        meal.fileId.isNotEmpty &&
        meal.imageHash.isNotEmpty &&
        _library != null) {
      // Lazy backfill for pre-thumb meals; persists so it happens once.
      bytes = await _library.thumbnailByAssetId(meal.fileId);
      if (bytes != null && bytes.isNotEmpty) {
        if (!_canNameAnotherPhoto(meal.fileId) || await _isMealPhoto(meal)) {
          try {
            await _dao.saveMealThumb(meal.id, bytes);
          } catch (_) {
            // Cache-only is fine; the next launch retries the persist.
          }
        } else {
          // An asset id alone does not make the photo the meal's. Android's
          // are small integers that repeat on another phone, so after an
          // import or a restored backup an old meal's id can name an
          // unrelated, maybe private, photo here: it was shown as the
          // meal's picture and saved for good (review 171, C39).
          bytes = null;
        }
      }
    }
    if (_cache.length >= _cacheCap) {
      _cache.remove(_cache.keys.first); // drop oldest inserted
    }
    return _cache[meal.id] = bytes;
  }

  /// Whether [assetId] can name a photo other than the meal's: Android's
  /// MediaStore ids are all digits and repeat on another phone. An iOS
  /// localIdentifier (`<UUID>/L0/001`) names one photo on one device, the
  /// meal's own or none, so there the check could only cost: photo_manager
  /// copies each original into tmp (origin_cache.dart) and fetches an
  /// offloaded one from iCloud, and a photo edited in Photos since it was
  /// logged no longer hashes to the meal's image_hash.
  static bool _canNameAnotherPhoto(String assetId) =>
      _mediaStoreId.hasMatch(assetId);
  static final RegExp _mediaStoreId = RegExp(r'^\d+$');

  /// The library id [meal]'s photo can be read by with no check of what it
  /// finds: one that names that photo or nothing. '' for an Android id
  /// ([_canNameAnotherPhoto]); there only [thumbFor]'s checked copy is
  /// known to be the meal's.
  static String ownLibraryId(Meal meal) =>
      _canNameAnotherPhoto(meal.fileId) ? '' : meal.fileId;

  /// Whether [meal]'s library asset is the photo it was logged from
  /// ([_ownOriginal]).
  Future<bool> _isMealPhoto(Meal meal) {
    final check =
        _checks.then((_) async => await _ownOriginal(meal) != null);
    _checks = check;
    return check;
  }

  /// The original bytes of [meal]'s library asset when it is the photo the
  /// meal was logged from: an image (another phone's id can name a video)
  /// whose original bytes hash to the meal's image_hash; intake never logs
  /// one over the §8 cap. Null when it is another photo, or cannot be read
  /// — no picture rather than a wrong one.
  Future<Uint8List?> _ownOriginal(Meal meal) async {
    try {
      final found = await _library?.imagesByIds([meal.fileId]);
      final original = await found?[meal.fileId]?.originBytes();
      final own = original != null &&
          original.isNotEmpty &&
          original.length <= maxPhotoBytes &&
          await _hash(original) == normalizeImageHash(meal.imageHash);
      return own ? original : null;
    } catch (_) {
      return null;
    }
  }

  /// The long side a photo is looked at in, in pixels: about 12 MB once
  /// decoded, where a 48 MP original would take 190.
  static const int viewPixels = 2048;

  /// [meal]'s photo from the library, to look at full size; null when only
  /// the small copy kept with the meal is there: the photo is gone, or not
  /// in the part of the library the user shares; it never had an id in the
  /// library (shared to the app, or picked in Android's own picker); the
  /// app has no access to photos, or no photo library at all (the Google
  /// Play build). Never throws, never asks for access, and keeps nothing.
  ///
  /// An iOS id is asked for a picture [viewPixels] wide, which iOS may
  /// first fetch from iCloud. It is never read as an original here: for
  /// that, photo_manager copies the whole file into tmp. An Android id must
  /// first prove to be the meal's own photo, and then the very bytes that
  /// did are the picture: asking for a large thumbnail would read the photo
  /// again, and Android's image loader keeps what it makes in the app's
  /// cache. They are decoded at [viewPixels] like any other
  /// (meal_photo_screen.dart).
  Future<Uint8List?> viewFor(Meal meal) async {
    final library = _library;
    if (library == null || meal.fileId.isEmpty || meal.imageHash.isEmpty) {
      return null;
    }
    try {
      if (await _access() != true) return null;
      return _canNameAnotherPhoto(meal.fileId)
          ? await _ownOriginal(meal)
          : await library.thumbnailByAssetId(meal.fileId, size: viewPixels);
    } catch (_) {
      return null;
    }
  }

  /// Called by the Today/day screens when returning from the editor: the
  /// meal may have been deleted (SQLite can reuse the rowid later) or its
  /// photo association changed, and a session-cached negative result would
  /// otherwise stick until restart.
  void evict(int mealId) {
    _cache.remove(mealId);
    _inFlight.remove(mealId);
  }

  /// Drops every cached result (1.7.0): an import or an iCloud restore
  /// may have brought pictures for meals cached as having none.
  void clear() {
    _cache.clear();
    _inFlight.clear();
  }
}

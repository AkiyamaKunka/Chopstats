/// One photo in two files.
///
/// An iPhone keeps a photo as a HEIC. When the photo is shared, the app can
/// be handed a JPEG copy instead, which has bytes, so an md5, of its own
/// and comes with no library id. By all the ledger knows a photo by, that
/// is another photo than the one the scan of the library finds, and one
/// lunch was logged twice. What the two files share is the shutter press
/// their EXIF names (glasses.dart [shutterKey]), which every meal logged
/// from a photo with EXIF keeps.
///
/// The press alone does not say that two files show one meal. A crop of
/// the other plate, a collage and a camera whose clock stands still all
/// carry the tags of another meal's photo, and a photo wrongly taken for
/// one already logged is a meal the user loses. A file is a logged meal's
/// photo only when
///
///  * its EXIF names the press to a fraction of a second: without one, two
///    shots of the same second look like one press;
///  * the meal is dated within [sameShotWindowDays] of it;
///  * one of the two came with no library id. Two photos of the library
///    are two photos (a duplicate, an edit saved as a new photo); the
///    near-copy rule compares those (core/near_copy.dart);
///  * the pictures look the same: this file's thumbnail and the one kept
///    with the meal, compared as the near-copy rule compares two shots
///    (near_print.dart).
///
/// Whatever cannot be told (no thumbnail, a picture that cannot be read or
/// laid over the other, a store that fails) is no match, and the photo is
/// logged.
library;

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import '../../core/coerce.dart' show isoDate;
import '../../core/contracts.dart';
import 'glasses.dart' show shutterKey;
import 'near_print.dart' show nearCopyMaxScore, nearCopyScores;

/// How many days either side of a photo's own day a meal of the same
/// shutter press is looked for: the two files may have been dated
/// differently (one by its import time).
const int sameShotWindowDays = 2;

/// The first and the last day a meal of a photo taken at [clock] is looked
/// for ([sameShotWindowDays]).
(String, String) _daysAround(DateTime clock) {
  String day(int offset) =>
      isoDate(DateTime(clock.year, clock.month, clock.day + offset));
  return (day(-sameShotWindowDays), day(sameShotWindowDays));
}

/// The ids of the meals that hold the shutter press [key] and are dated
/// within [sameShotWindowDays] of [clock]'s day, the first logged first.
Future<List<int>> mealsOfShot(MealsDao dao, String key, DateTime clock) {
  final (from, to) = _daysAround(clock);
  return dao.mealIdsWithShutterKey(key, from, to);
}

/// Whether any meal around [clock] could be that of a library photo taken
/// then ([SamePhotoMeals.mealOf]): one logged from a photo that came with
/// no library id and whose shutter press is kept. Told from the meals
/// alone, so a photo need not be read to be compared with none.
Future<bool> anyMealOfASharedPhoto(MealsDao dao, DateTime clock) async {
  final (from, to) = _daysAround(clock);
  final meals = await dao.mealsBetween(from, to);
  return meals.any((m) =>
      m.fileId.isEmpty &&
      switch (m.analysis['capture']) {
        final Map<dynamic, dynamic> capture => capture['shutter_key'] is String,
        _ => false,
      });
}

/// Finds the meal a photo already is, logged from another file of it.
class SamePhotoMeals {
  const SamePhotoMeals(this._dao, this._thumbnail);

  final MealsDao _dao;

  /// Makes a meal's thumbnail from a photo's original bytes, as the one
  /// kept with a meal was made; null when it cannot.
  final Future<Uint8List?> Function(Uint8List original) _thumbnail;

  static final RegExp _aboveZero = RegExp('[1-9]');

  /// The meal [photo], taken at [when], already is in another file; null
  /// when there is none or it cannot be told. Never throws.
  ///
  /// Always null for a photo the user asked to log as a meal of its own
  /// ([IntakePhoto.separateMeal]), and for one sent from Photo Coverage,
  /// which has compared it already (coverage.dart) and shows no way on from
  /// "already logged". Recent photos does ([IntakePhoto.callerAnnounces]:
  /// Log as a separate meal), and has nothing on the photo that says its
  /// shared copy is in the log.
  Future<int?> mealOf(IntakePhoto photo, DateTime when) async {
    final inLibrary = photo.assetId.isNotEmpty;
    if (photo.separateMeal ||
        (photo.deliberate && inLibrary && !photo.callerAnnounces)) {
      return null;
    }
    // A camera that keeps no fraction of a second writes none, or zeros.
    final exif = photo.capture?.exif;
    if (!_aboveZero.hasMatch(exif?.subSec ?? '')) return null;
    final key = shutterKey(exif);
    if (key == null) return null;
    try {
      Uint8List? own;
      for (final id in await mealsOfShot(_dao, key, when)) {
        final meal = (await _dao.mealSnapshot(id))?.meal;
        if (meal == null || (inLibrary && meal.fileId.isNotEmpty)) continue;
        final kept = await _dao.mealThumb(id);
        if (kept == null) continue;
        own ??= await _thumbnail(photo.bytes);
        if (own == null) return null;
        final score = (await compute(nearCopyScores, (own, [kept]))).single;
        if (score != null && score <= nearCopyMaxScore) return id;
      }
    } catch (_) {}
    return null;
  }
}

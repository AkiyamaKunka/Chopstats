/// What became of each photo of the "Recent photos" grid
/// (ui/screens/add_flow.dart), as far as the phone has written it down.
library;

enum PhotoMarkKind {
  /// The photo is a meal in the log.
  logged,

  /// Not logged itself: it looks the same as a photo that is a meal in the
  /// log (core/near_copy.dart), or the log counts it as the meal of another
  /// file, a shared copy of it or the photo as it was before an edit. It can
  /// be logged as a meal of its own.
  nearCopy,

  /// Leftovers, taken off the meal they were left from.
  leftovers,

  /// Analyzed, and no food was found.
  noFood,

  /// Its analysis failed, and nothing tries it again by itself.
  failed,

  /// A run holds it now.
  analyzing,
}

/// What the app knows about one photo. A photo it knows nothing about has no
/// mark at all: that is not the same as "not logged" (see
/// [PhotoMarkStore.photoMarks]), and nothing may say so.
class PhotoMark {
  const PhotoMark(this.kind, {this.mealId});

  final PhotoMarkKind kind;

  /// The meal behind [PhotoMarkKind.logged] and [PhotoMarkKind.nearCopy];
  /// null for the others.
  final int? mealId;

  @override
  bool operator ==(Object other) =>
      other is PhotoMark && other.kind == kind && other.mealId == mealId;

  @override
  int get hashCode => Object.hash(kind, mealId);

  @override
  String toString() =>
      'PhotoMark(${kind.name}${mealId == null ? '' : ', meal $mealId'})';
}

/// Where the marks are read (data/meals_dao_impl.dart). Its own interface
/// beside MealsDao, as NearCopyStore is: a store without it shows the grid
/// with no marks.
abstract interface class PhotoMarkStore {
  /// The marks of the library photos [takenAtById] (library id to when the
  /// library says it was taken). Read-only, and no photo is opened.
  ///
  /// A photo is known by its library id alone, so by two things only: a meal
  /// that names it, and its row in near_copy_photos. That table holds photos
  /// taken in the last 45 days that were sent, or skipped as a near-copy,
  /// while "Skip near-copy photos" was on. It has nothing for a screenshot
  /// the scan found, for a glasses photo the check on the phone turned down,
  /// or for a photo of the Leftovers screen: such a photo can only be known
  /// by its meal, and has no mark otherwise.
  Future<Map<String, PhotoMark>> photoMarks(Map<String, DateTime> takenAtById);
}

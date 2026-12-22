/// A library image whose library says when it was created and last changed,
/// as both phones' do: the remembered hashes go by those two dates
/// (services/photo/photo_hash_memory.dart).
library;

import 'package:calorie_tracker/services/photo/photo_library.dart';

import '../photo/watcher_test.dart' show FakeAsset;

class DatedAsset extends FakeAsset implements LibraryDated {
  /// [changed]: when the library last saw the photo change (null: when it
  /// was taken).
  DatedAsset(super.id, super.name, super.createDateTime, super.bytes,
      {DateTime? changed, super.onRead, super.throwOnRead})
      : changed = changed ?? createDateTime;

  final DateTime changed;

  @override
  LibraryDates get libraryDates => (
        created: createDateTime.millisecondsSinceEpoch ~/ 1000,
        changed: changed.millisecondsSinceEpoch ~/ 1000,
      );
}

// The remembered md5 of the library's photos (photo_hash_memory.dart): what
// lets a scan know a photo's ledger row without reading the photo.
//
// A wrong answer here loses a meal without a word: the scan would take a
// photo nobody checked for one that has its verdict. So most of these tests
// are about when the memory must say "I don't know", which only costs a
// read.
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/services/local_store.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/services/photo/photo_hash_memory.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';

import '../support/dated_asset.dart';
import 'watcher_test.dart' show FakeAsset, bytesOf;

String _md5(int n) => originalBytesMd5([n]);

class _ThrowingDates extends FakeAsset implements LibraryDated {
  _ThrowingDates() : super('a', 'a.jpg', DateTime(2026, 12, 20), bytesOf(1));

  @override
  LibraryDates get libraryDates => throw StateError('no such asset');
}

void main() {
  late Directory root;
  late File file;

  /// How often the document was written, by any store of a test.
  late int writes;

  /// What the phone's clock says.
  late DateTime now;

  setUp(() {
    root = Directory.systemTemp.createTempSync('photo_hash_memory_test');
    file = File('${root.path}/$localStoreDirName/$photoHashesDocument.json');
    writes = 0;
    now = DateTime(2026, 12, 21, 9);
  });
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  LocalNoBackupStore store({bool createDirectory = true}) =>
      LocalNoBackupStore(
          root: () async => root,
          createMissingDirectory: createDirectory,
          beforeRename: (_) async => writes++);

  /// A start of the app, or of the background run: nothing in memory yet.
  PhotoHashMemory memory({LocalNoBackupStore? over}) =>
      PhotoHashMemory(store: over ?? store(), clock: () => now);

  /// Yesterday noon, long before the reads of these tests.
  final taken = DateTime(2026, 12, 20, 12);

  DatedAsset photo(String id, int n, {DateTime? at, DateTime? changed}) =>
      DatedAsset(id, 'IMG_$n.HEIC', at ?? taken, bytesOf(n),
          changed: changed ?? at ?? taken);

  /// Hands [m] the hash of each of [photos], as a scan that reads them now
  /// does, and ends that scan.
  Future<void> scanned(PhotoHashMemory m, Map<DatedAsset, String> photos) async {
    photos.forEach((asset, hash) => m.remember(asset, hash, readFrom: now));
    await m.save();
  }

  Map<String, Object?> stored() =>
      (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object?>();

  group('a photo read before', () {
    test('is known at the next start, by its id and both dates', () async {
      await scanned(memory(), {photo('a', 1): _md5(1), photo('b', 2): _md5(2)});
      final next = memory();
      expect(await next.hashOf(photo('a', 1)), _md5(1));
      expect(await next.hashOf(photo('b', 2)), _md5(2));
      expect(await next.hashOf(photo('c', 3)), isNull, reason: 'never read');
    });

    test('is known to the same start at once, before anything is written',
        () async {
      final m = memory();
      expect(await m.hashOf(photo('a', 1)), isNull);
      m.remember(photo('a', 1), _md5(1), readFrom: now);
      expect(await m.hashOf(photo('a', 1)), _md5(1));
      expect(writes, 0);
    });
  });

  group('any doubt is "not known"', () {
    test('a photo edited since: the library gives another change date',
        () async {
      await scanned(memory(), {photo('a', 1): _md5(1)});
      final edited =
          photo('a', 9, changed: taken.add(const Duration(seconds: 1)));
      expect(await memory().hashOf(edited), isNull);
    });

    test('the id names another photo now (ids can repeat on Android): the '
        'library gives another creation date', () async {
      await scanned(memory(), {photo('1042', 1): _md5(1)});
      expect(
          await memory().hashOf(photo('1042', 2,
              at: taken.add(const Duration(seconds: 1)), changed: taken)),
          isNull);
      expect(
          await memory()
              .hashOf(photo('1042', 2, at: taken.add(const Duration(days: 1)))),
          isNull);
    });

    test('the edited photo, read again, is known by its new dates and no '
        'longer by the old ones', () async {
      await scanned(memory(), {photo('a', 1): _md5(1)});
      final edited =
          photo('a', 9, changed: taken.add(const Duration(minutes: 1)));
      await scanned(memory(), {edited: _md5(9)});
      expect(await memory().hashOf(edited), _md5(9));
      expect(await memory().hashOf(photo('a', 1)), isNull);
    });

    test('changed as it was read, or a moment before: a second change within '
        'the same second would leave both dates as they are', () async {
      for (final late in [0, 1, 2]) {
        now = taken.add(Duration(seconds: late));
        final m = memory();
        m.remember(photo('a', 1), _md5(1), readFrom: now);
        expect(await m.hashOf(photo('a', 1)), isNull, reason: '$late s');
      }
      now = taken.add(const Duration(seconds: 3));
      final m = memory();
      m.remember(photo('a', 1), _md5(1), readFrom: now);
      expect(await m.hashOf(photo('a', 1)), _md5(1));
    });

    test('changed in the future (the clock was ahead then, or is behind now)',
        () async {
      final m = memory();
      final ahead = photo('a', 1, changed: now.add(const Duration(hours: 1)));
      m.remember(ahead, _md5(1), readFrom: now);
      expect(await m.hashOf(ahead), isNull);
    });

    test('the library does not give both dates', () async {
      final m = memory();
      for (final asset in <LibraryAsset>[
        FakeAsset('a', 'a.jpg', taken, bytesOf(1)), // no dates at all
        _ThrowingDates(),
        photo('a', 1, changed: DateTime.fromMillisecondsSinceEpoch(0)),
        libraryAssetOf(_entity(created: 1766232000)),
        libraryAssetOf(_entity(changed: 1766232000)),
        libraryAssetOf(_entity(created: 1766232000, changed: 0)),
        libraryAssetOf(_entity(created: 0, changed: 1766232000)),
        libraryAssetOf(_entity(created: -5, changed: 1766232000)),
      ]) {
        m.remember(asset, _md5(1), readFrom: now);
        expect(await m.hashOf(asset), isNull);
      }
      await m.save();
      expect(writes, 0);
    });

    test('no id, or a hash that is no md5', () async {
      final m = memory();
      m.remember(photo('', 1), _md5(1), readFrom: now);
      expect(await m.hashOf(photo('', 1)), isNull);
      for (final hash in ['', 'hash-1', _md5(1).toUpperCase(), '${_md5(1)} ']) {
        m.remember(photo('a', 1), hash, readFrom: now);
        expect(await m.hashOf(photo('a', 1)), isNull, reason: '"$hash"');
      }
      await m.save();
      expect(writes, 0);
    });
  });

  test("photo_manager's own two dates are the ones compared", () {
    final asset =
        libraryAssetOf(_entity(created: 1766232000, changed: 1766235600));
    expect(libraryDatesOf(asset), (created: 1766232000, changed: 1766235600));
    // A date no DateTime holds (Android hands on a DATE_TAKEN written in
    // nanoseconds): compared as the number it is, never converted.
    expect(
        libraryDatesOf(libraryAssetOf(
            _entity(created: 1766232000000000000, changed: 1766235600))),
        (created: 1766232000000000000, changed: 1766235600));
  });

  group('the clock', () {
    test('set back or ahead between two starts, or another time zone: the '
        'dates are compared with each other, never with the clock', () async {
      await scanned(memory(), {photo('a', 1): _md5(1)});
      for (final shift in const [
        Duration(days: -400),
        Duration(hours: -13),
        Duration(hours: 13),
        Duration(days: 400),
      ]) {
        now = DateTime(2026, 12, 21, 9).add(shift);
        expect(await memory().hashOf(photo('a', 1)), _md5(1),
            reason: '$shift');
        expect(
            await memory().hashOf(photo('a', 9,
                changed: taken.add(const Duration(seconds: 1)))),
            isNull,
            reason: '$shift, edited');
      }
    });

    test('set back by a year: photos of the real present look like the '
        'future, and are only read again', () async {
      now = DateTime(2025, 12, 21, 9);
      await scanned(memory(), {photo('a', 1): _md5(1)});
      expect(await memory().hashOf(photo('a', 1)), isNull);
      now = DateTime(2026, 12, 21, 9);
      await scanned(memory(), {photo('a', 1): _md5(1)});
      expect(await memory().hashOf(photo('a', 1)), _md5(1));
    });
  });

  group('a broken document', () {
    void write(String raw) {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(raw);
    }

    test('knows nothing, and the next scan replaces it', () async {
      for (final raw in [
        '',
        'not json',
        '{"v":1,"photos":{"a":[1766232000,17662', // cut off
        '[]',
        '{"v":1}',
        '{"v":1,"photos":[]}',
        '{"v":1,"photos":"a"}',
        '{"v":2,"photos":{"a":[1,1,"${_md5(1)}"]}}', // a later version's
      ]) {
        write(raw);
        expect(await memory().hashOf(photo('a', 1)), isNull, reason: raw);
        await scanned(memory(), {photo('a', 1): _md5(1)});
        expect(await memory().hashOf(photo('a', 1)), _md5(1), reason: raw);
      }
    });

    test('loses only the entries that are broken', () async {
      final second = taken.millisecondsSinceEpoch ~/ 1000;
      write(jsonEncode({
        'v': 1,
        'photos': {
          'good': [second, second, _md5(1)],
          'text': [second, '$second', _md5(1)],
          'fraction': [second, second + 0.5, _md5(1)],
          'short': [second, _md5(1)],
          'long': [second, second, _md5(1), 0],
          'no md5': [second, second, 'x'],
          'null': null,
          'zero': [0, 0, _md5(1)],
        },
      }));
      final m = memory();
      expect(await m.hashOf(photo('good', 1)), _md5(1));
      for (final id in [
        'text', 'fraction', 'short', 'long', 'no md5', 'null', 'zero', //
      ]) {
        expect(await m.hashOf(photo(id, 1)), isNull, reason: id);
      }
      await scanned(m, {photo('b', 2): _md5(2)});
      expect((stored()['photos'] as Map).keys, unorderedEquals(['good', 'b']));
    });
  });

  group('two engines, the app and the background run', () {
    test('each keeps what the other wrote since it began', () async {
      final app = memory(), run = memory();
      expect(await app.hashOf(photo('a', 1)), isNull); // both have looked
      expect(await run.hashOf(photo('a', 1)), isNull);
      await scanned(app, {photo('a', 1): _md5(1)});
      await scanned(run, {photo('b', 2): _md5(2)});
      final next = memory();
      expect(await next.hashOf(photo('a', 1)), _md5(1));
      expect(await next.hashOf(photo('b', 2)), _md5(2));
    });

    test('a scan that begins reads what the other engine wrote', () async {
      final app = memory();
      expect(await app.hashOf(photo('b', 2)), isNull);
      await scanned(memory(), {photo('b', 2): _md5(2)}); // the run's
      expect(await app.hashOf(photo('b', 2)), isNull);
      app.reload();
      expect(await app.hashOf(photo('b', 2)), _md5(2));
    });

    test('both writing at the same moment lose at most entries, never mix '
        'two photos up', () async {
      final app = memory(), run = memory();
      for (var n = 0; n < 40; n++) {
        (n.isEven ? app : run).remember(photo('p$n', n), _md5(n),
            readFrom: now);
      }
      await Future.wait([app.save(), run.save()]);
      final next = memory();
      var known = 0;
      for (var n = 0; n < 40; n++) {
        final hash = await next.hashOf(photo('p$n', n));
        if (hash == null) continue;
        known++;
        expect(hash, _md5(n));
      }
      expect(known, greaterThanOrEqualTo(20), reason: 'the last one whole');
    });

    test('an older reading of a photo written over a newer one is an answer '
        'to neither', () async {
      final edited =
          photo('a', 9, changed: taken.add(const Duration(minutes: 1)));
      final app = memory(), run = memory();
      app.remember(photo('a', 1), _md5(1), readFrom: now);
      await scanned(run, {edited: _md5(9)});
      await app.save();
      expect(await memory().hashOf(edited), isNull, reason: 'read again');
    });
  });

  group('the document', () {
    test('holds the id, the two dates and the md5, and nothing else',
        () async {
      await scanned(memory(), {photo('a', 1): _md5(1)});
      final second = taken.millisecondsSinceEpoch ~/ 1000;
      expect(stored(), {
        'v': 1,
        'photos': {
          'a': [second, second, _md5(1)],
        },
      });
    });

    test('is written once per scan, and not at all when nothing is new',
        () async {
      await scanned(memory(), {
        for (var n = 0; n < 30; n++) photo('p$n', n): _md5(n),
      });
      expect(writes, 1);
      // The next start: nothing read.
      final next = memory()..reload();
      expect(await next.hashOf(photo('p3', 3)), _md5(3));
      await next.save();
      // One that read a photo again and got the same hash.
      await scanned(memory(), {photo('p3', 3): _md5(3)});
      expect(writes, 1);
      await scanned(memory(), {photo('q', 40): _md5(40)});
      expect(writes, 2);
    });

    test('forgets the photos past any look-back window, and ones dated days '
        'ahead', () async {
      final old = photo('old', 1, at: now.subtract(const Duration(days: 32)));
      final edge = photo('edge', 2, at: now.subtract(const Duration(days: 30)));
      final ahead = photo('ahead', 3,
          at: now.add(const Duration(days: 2)), changed: taken);
      final hour = photo('hour', 4,
          at: now.add(const Duration(hours: 1)), changed: taken);
      await scanned(memory(),
          {old: _md5(1), edge: _md5(2), ahead: _md5(3), hour: _md5(4)});
      expect((stored()['photos'] as Map).keys,
          unorderedEquals(['edge', 'hour']));
      // And later, as time goes by, once there is something to write.
      now = now.add(const Duration(days: 3));
      await scanned(memory(), {photo('new', 5): _md5(5)});
      expect((stored()['photos'] as Map).keys, unorderedEquals(['hour', 'new']));
    });

    test('keeps the newest $photoHashesKept photos, well inside the limit of '
        'a local document', () async {
      // An iPhone's ids are the longest: a UUID and a suffix.
      String id(int n) =>
          '${n.toRadixString(16).padLeft(8, '0').toUpperCase()}'
          '-9F2C-4A7D-8E51-3B6D0C4E1F72/L0/001';
      final m = memory();
      const extra = 25;
      for (var n = 0; n < photoHashesKept + extra; n++) {
        m.remember(
            photo(id(n), n % 250,
                at: taken.subtract(Duration(minutes: n))), // n: older and older
            _md5(n),
            readFrom: now);
      }
      await m.save();
      expect(stored()['photos'] as Map, hasLength(photoHashesKept));
      expect(file.lengthSync(), lessThan(localDocumentMaxBytes ~/ 4));
      final next = memory();
      Future<String?> of(int n) => next.hashOf(photo(id(n), n % 250,
          at: taken.subtract(Duration(minutes: n))));
      expect(await of(0), _md5(0));
      expect(await of(photoHashesKept - 1), _md5(photoHashesKept - 1));
      expect(await of(photoHashesKept), isNull, reason: 'the oldest go');
      expect(await of(photoHashesKept + extra - 1), isNull);
    });
  });

  // docs/PRIVACY.md: up to 31 days. A scan that reads no photo writes
  // nothing, and none may ever run again: Watch Camera Roll switched off, or
  // Photo Coverage opened once.
  group('prune', () {
    final old = photo('old', 1, at: taken.subtract(const Duration(days: 29)));

    test('takes a photo out after its 31 days, with nothing new to write',
        () async {
      await scanned(memory(), {old: _md5(1), photo('a', 2): _md5(2)});
      final first = stored()['photos'] as Map;
      now = now.add(const Duration(days: 1));
      await memory().prune();
      expect(stored()['photos'], first, reason: 'the 31st day');
      now = now.add(const Duration(days: 1));
      // What the app did all along: a start, and a scan that reads nothing.
      final next = memory()..reload();
      expect(await next.hashOf(photo('a', 2)), _md5(2));
      await next.save();
      expect(stored()['photos'], first);
      await next.prune();
      expect(stored()['photos'], {'a': first['a']});
      expect(await next.hashOf(photo('a', 2)), _md5(2));
      now = now.add(const Duration(days: 31));
      await next.prune();
      expect(stored()['photos'], isEmpty);
    });

    test('writes nothing when nothing leaves, and makes no document',
        () async {
      await memory().prune();
      expect(file.existsSync(), isFalse);
      await scanned(memory(), {photo('a', 1): _md5(1)});
      expect(writes, 1);
      await memory().prune();
      expect(writes, 1);
    });

    test('in the middle of a scan loses nothing the scan read', () async {
      await scanned(memory(), {old: _md5(1)});
      now = now.add(const Duration(days: 3));
      final m = memory();
      m.remember(photo('a', 2), _md5(2), readFrom: now);
      final pruned = m.prune();
      m.remember(photo('b', 3), _md5(3), readFrom: now);
      await Future.wait([pruned, m.save()]);
      expect((stored()['photos'] as Map).keys, unorderedEquals(['a', 'b']));
    });
  });

  group('a write that does not land', () {
    test('costs reads only: this start still knows the photo, and the next '
        'scan tries again', () async {
      // iOS: the directory is the app delegate's to make, never the store's.
      final m = memory(over: store(createDirectory: false));
      await scanned(m, {photo('a', 1): _md5(1)});
      expect(file.existsSync(), isFalse);
      expect(await m.hashOf(photo('a', 1)), _md5(1));
      m.reload();
      expect(await m.hashOf(photo('a', 1)), _md5(1));
      file.parent.createSync(recursive: true);
      await m.save();
      expect(await memory().hashOf(photo('a', 1)), _md5(1));
    });

    test('a store that throws is "not known", and never the scan\'s trouble',
        () async {
      final m = PhotoHashMemory(
          store: LocalNoBackupStore(
              root: () async => throw const FileSystemException('no disk'),
              createMissingDirectory: true),
          clock: () => now);
      expect(await m.hashOf(photo('a', 1)), isNull);
      await m.prune();
      await scanned(m, {photo('a', 1): _md5(1)});
      expect(await m.hashOf(photo('a', 1)), _md5(1));
    });
  });
}

AssetEntity _entity({int? created, int? changed}) => AssetEntity(
    id: 'asset',
    typeInt: AssetType.image.index,
    width: 4032,
    height: 3024,
    createDateSecond: created,
    modifiedDateSecond: changed);

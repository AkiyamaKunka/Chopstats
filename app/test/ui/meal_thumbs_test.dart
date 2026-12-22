// Thumb resolution (spec §9): stored thumb wins, library backfill persists
// exactly once (for an Android id only from the meal's own photo), text
// meals resolve null, negative results are cached. And the photo itself,
// to look at full size (viewFor): only the meal's own, never a prompt,
// nothing kept.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart'
    show LibraryAsset, maxPhotoBytes;
import 'package:calorie_tracker/ui/meal_thumbs.dart';
import 'package:flutter_test/flutter_test.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary, bytesOf;
import 'fakes.dart';

/// An Android MediaStore id: a small integer, which repeats on another
/// phone.
const androidId = '1001';

/// An iOS localIdentifier: it names one photo on one device.
const iosId = 'ED7AC36B-A150-4C38-BB8C-B6D696F4F2ED/L0/001';

Meal photoMeal(int id, {String fileId = androidId, String hash = 'h1'}) =>
    Meal(
      id: id,
      date: '2026-07-26',
      time: '12:00 PM',
      timestamp: 'x',
      source: 'app_watch',
      imageHash: hash,
      fileId: fileId,
      analysis: const {'is_food': true},
    );

Meal textMeal(int id) => Meal(
      id: id,
      date: '2026-07-26',
      time: '12:00 PM',
      timestamp: 'x',
      source: 'manual_text',
      analysis: const {'is_food': true},
    );

/// Test hasher: `h<firstByte>`, so bytesOf(1) is photoMeal's own 'h1'.
Future<String> testHash(Uint8List bytes) async => 'h${bytes.first}';

/// The library photo [photoMeal] was logged from.
FakeAsset ownPhoto({String id = androidId, int n = 1}) =>
    FakeAsset(id, 'IMG_$n.jpg', DateTime(2026, 7, 26), bytesOf(n));

/// A library that also holds non-images, as Android's fromId finds any
/// media by id: thumbnailByAssetId and originBytesByAssetId answer for
/// them, and only imagesByIds says they are not images.
class _LibraryWithVideos extends FakePhotoLibrary {
  final Map<String, FakeAsset> videos = {};

  @override
  Future<Uint8List?> originBytesByAssetId(String assetId) async =>
      videos.containsKey(assetId)
          ? videos[assetId]!.originBytes()
          : super.originBytesByAssetId(assetId);

  @override
  Future<Map<String, LibraryAsset?>> imagesByIds(List<String> ids) async => {
        ...await super.imagesByIds(ids),
        for (final id in ids)
          if (videos.containsKey(id)) id: null,
      };
}

/// A library that notes every question it is asked.
class _WatchedLibrary extends FakePhotoLibrary {
  final List<String> asked = [];

  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId, {int size = 160}) {
    asked.add('thumbnail $assetId $size');
    return super.thumbnailByAssetId(assetId, size: size);
  }

  @override
  Future<Uint8List?> originBytesByAssetId(String assetId) {
    asked.add('original $assetId');
    return super.originBytesByAssetId(assetId);
  }

  @override
  Future<Map<String, LibraryAsset?>> imagesByIds(List<String> ids) {
    asked.add('images ${ids.join(' ')}');
    return super.imagesByIds(ids);
  }

  @override
  Future<bool> requestPermission() {
    asked.add('permission');
    return super.requestPermission();
  }
}

void main() {
  late FakeDao dao;
  late FakePhotoLibrary library;
  late MealThumbResolver resolver;

  setUp(() {
    dao = FakeDao();
    library = FakePhotoLibrary();
    resolver = MealThumbResolver(dao: dao, library: library, hasher: testHash);
  });

  test('stored thumb wins without touching the library', () async {
    dao.thumbs[7] = Uint8List.fromList([9, 9]);
    library.thumbnails[androidId] = Uint8List.fromList([1]);
    expect(await resolver.thumbFor(photoMeal(7)), [9, 9]);
  });

  test('library backfill persists the thumb so it happens once', () async {
    library.thumbnails[androidId] = Uint8List.fromList([5, 5, 5]);
    library.assets = [ownPhoto()];
    final first = await resolver.thumbFor(photoMeal(3));
    expect(first, [5, 5, 5]);
    expect(dao.thumbs[3], [5, 5, 5], reason: 'backfill must persist');

    // Second resolve: cache. Library gone → still served.
    library.thumbnails.clear();
    expect(await resolver.thumbFor(photoMeal(3)), [5, 5, 5]);
  });

  test("another photo with the meal's asset id is neither shown nor saved",
      () async {
    // Android asset ids are small integers that repeat on another phone.
    // After an import or a restored backup, an old meal's id can name an
    // unrelated, maybe private, photo on this one, and it was shown as the
    // meal's picture and saved for good (review 171, C39).
    library.thumbnails[androidId] = Uint8List.fromList([7, 7, 7]);
    library.assets = [ownPhoto(n: 9)]; // the same id, another photo
    expect(await resolver.thumbFor(photoMeal(3)), isNull);
    expect(dao.thumbs, isEmpty);
  });

  test('an iOS id is filled in from the library without reading its '
      'original', () async {
    // An iOS localIdentifier names one photo on one device: the meal's own
    // or none. There the check could only cost: photo_manager copies the
    // original into tmp (and fetches it from iCloud when offloaded), and a
    // photo edited in Photos since it was logged hashes differently, so it
    // lost its picture for good.
    final reads = <String>[];
    library.thumbnails[iosId] = Uint8List.fromList([6, 6]);
    library.assets = [
      // Edited in Photos: its original no longer hashes to the meal's h1.
      FakeAsset(iosId, 'IMG_0042.HEIC', DateTime(2026, 7, 26), bytesOf(9),
          onRead: () => reads.add(iosId)),
    ];
    expect(await resolver.thumbFor(photoMeal(3, fileId: iosId)), [6, 6]);
    expect(dao.thumbs[3], [6, 6], reason: 'saved, so it happens once');
    expect(reads, isEmpty);
    expect(library.lookedUp, isEmpty);
  });

  test('the check is the md5 of the original against the stored hash',
      () async {
    // The production hasher (on a worker isolate), and a stored hash in
    // another case still matches (image hashes are normalized).
    final original = bytesOf(4, 64);
    library.thumbnails[androidId] = Uint8List.fromList([5]);
    library.assets = [
      FakeAsset(androidId, 'IMG_4.jpg', DateTime(2026, 7, 26), original),
    ];
    final real = MealThumbResolver(dao: dao, library: library);
    expect(
        await real.thumbFor(
            photoMeal(3, hash: originalBytesMd5(original).toUpperCase())),
        [5]);
    expect(await real.thumbFor(photoMeal(4, hash: 'f' * 32)), isNull);
    expect(dao.thumbs.keys, [3]);
  });

  test('a thumbnail of what the library does not call an image is not '
      'taken, and its original is never read', () async {
    // On Android another phone's id can name a video, which can be far
    // over the cap: it would be read whole before the size test.
    final reads = <String>[];
    final withVideo = _LibraryWithVideos()
      ..thumbnails[androidId] = Uint8List.fromList([7])
      ..videos[androidId] = FakeAsset(
          androidId, 'VID_1.mp4', DateTime(2026, 7, 26), bytesOf(1),
          onRead: () => reads.add(androidId)); // hashes to the meal's h1
    final r =
        MealThumbResolver(dao: dao, library: withVideo, hasher: testHash);
    expect(await r.thumbFor(photoMeal(3)), isNull);
    expect(reads, isEmpty);
    expect(dao.thumbs, isEmpty);
  });

  test('an original over the intake cap is never the meal photo', () async {
    // Intake refuses those (§8), so no meal was logged from one.
    library.thumbnails[androidId] = Uint8List.fromList([7]);
    library.assets = [
      FakeAsset(androidId, 'IMG_0.jpg', DateTime(2026, 7, 26),
          Uint8List(maxPhotoBytes + 1)),
    ];
    expect(await resolver.thumbFor(photoMeal(3, hash: 'h0')), isNull);
    expect(dao.thumbs, isEmpty);
  });

  test('an original that cannot be read gives no picture rather than a '
      'guess', () async {
    library.thumbnails[androidId] = Uint8List.fromList([7]);
    library.assets = [
      FakeAsset(androidId, 'IMG_1.jpg', DateTime(2026, 7, 26), bytesOf(1),
          throwOnRead: true),
    ];
    expect(await resolver.thumbFor(photoMeal(3)), isNull);
    expect(dao.thumbs, isEmpty);
  });

  test('checks one original at a time', () async {
    // Each check holds a photo's original (up to 25 MB), and a list build
    // asks for every visible meal at once.
    final reads = <String>[];
    final hashing = <Completer<String>>[];
    for (final n in [1, 2]) {
      library.thumbnails['10$n'] = Uint8List.fromList([n]);
      library.assets.add(FakeAsset(
          '10$n', 'IMG_$n.jpg', DateTime(2026, 7, 26), bytesOf(n),
          onRead: () => reads.add('10$n')));
    }
    final slow = MealThumbResolver(
        dao: dao,
        library: library,
        hasher: (_) => (hashing..add(Completer<String>())).last.future);

    final first = slow.thumbFor(photoMeal(1, fileId: '101', hash: 'h1'));
    final second = slow.thumbFor(photoMeal(2, fileId: '102', hash: 'h2'));
    await pumpEventQueue();
    expect(reads, ['101'], reason: 'the second original waits its turn');
    hashing.single.complete('h1');
    await pumpEventQueue();
    expect(reads, ['101', '102']);
    hashing.last.complete('h2');
    expect(await first, [1]);
    expect(await second, [2]);
  });

  test('text meals resolve null and never query the library', () async {
    library.thumbnails[androidId] = Uint8List.fromList([1]);
    expect(await resolver.thumbFor(textMeal(4)), isNull);
  });

  test('photo meal whose asset vanished resolves null (placeholder)',
      () async {
    expect(await resolver.thumbFor(photoMeal(5)), isNull);
  });

  test('evict clears one meal id', () async {
    dao.thumbs[8] = Uint8List.fromList([2]);
    await resolver.thumbFor(photoMeal(8));
    dao.thumbs[8] = Uint8List.fromList([3]);
    // Cached value until evicted.
    expect(await resolver.thumbFor(photoMeal(8)), [2]);
    resolver.evict(8);
    expect(await resolver.thumbFor(photoMeal(8)), [3]);
  });

  // Edit meal shows the photo full size. The meal keeps a 160 px copy; the
  // photo itself is read from the library each time it is looked at.
  group('the photo itself (viewFor)', () {
    late _WatchedLibrary library;
    late bool? access;
    late int accessAsked;
    late MealThumbResolver resolver;

    setUp(() {
      library = _WatchedLibrary();
      access = true;
      accessAsked = 0;
      resolver = MealThumbResolver(
          dao: dao,
          library: library,
          hasher: testHash,
          access: () async {
            accessAsked++;
            return access;
          });
    });

    test('an iOS id: the library makes a 2048 px picture; no original is '
        'read', () async {
      // photo_manager copies an iPhone original into tmp for each read.
      final reads = <String>[];
      library.thumbnails[iosId] = bytesOf(6, 40);
      library.assets = [
        FakeAsset(iosId, 'IMG_0042.HEIC', DateTime(2026, 7, 26), bytesOf(1),
            onRead: () => reads.add(iosId)),
      ];
      expect(await resolver.viewFor(photoMeal(3, fileId: iosId)),
          bytesOf(6, 40));
      expect(library.asked, ['thumbnail $iosId 2048']);
      expect(reads, isEmpty);
    });

    test("an Android id: the meal's own original, checked, and nothing else "
        'is asked for', () async {
      // The very bytes that were checked are the ones shown. A 2048 px
      // thumbnail would be a second read, and Android's image loader keeps
      // a copy of each thumbnail it makes.
      library.thumbnails[androidId] = bytesOf(5);
      library.assets = [ownPhoto()];
      expect(await resolver.viewFor(photoMeal(3)), bytesOf(1));
      expect(library.asked, ['images $androidId']);
    });

    test('an Android id that names another photo here: no picture',
        () async {
      library.thumbnails[androidId] = bytesOf(7);
      library.assets = [ownPhoto(n: 9)]; // the same id, another photo
      expect(await resolver.viewFor(photoMeal(3)), isNull);
      expect(library.asked, ['images $androidId']);
    });

    test('an Android original over the intake cap is never the meal photo',
        () async {
      final big = Uint8List(maxPhotoBytes + 1)..[0] = 1;
      library.assets = [
        FakeAsset(androidId, 'IMG_1.jpg', DateTime(2026, 7, 26), big),
      ];
      expect(await resolver.viewFor(photoMeal(3)), isNull);
    });

    for (final (what, answer) in [('denied', false), ('unknown', null)]) {
      test('photo access $what: the library is not asked, nor for access',
          () async {
        access = answer;
        library.thumbnails[iosId] = bytesOf(6);
        library.assets = [ownPhoto()];
        expect(await resolver.viewFor(photoMeal(3, fileId: iosId)), isNull);
        expect(await resolver.viewFor(photoMeal(3)), isNull);
        expect(library.asked, isEmpty);
        expect(library.permissionRequests, 0);
      });
    }

    test('gone from the library, or not in the part the user shares: null',
        () async {
      expect(await resolver.viewFor(photoMeal(3, fileId: iosId)), isNull);
      expect(await resolver.viewFor(photoMeal(3)), isNull);
    });

    test('a photo without a library id, a typed meal, a build with no photo '
        'library: null, with nothing asked', () async {
      expect(await resolver.viewFor(photoMeal(3, fileId: '')), isNull);
      expect(await resolver.viewFor(textMeal(4)), isNull);
      expect(await resolver.viewFor(photoMeal(5, fileId: iosId, hash: '')),
          isNull);
      final none = MealThumbResolver(
          dao: dao,
          access: () async {
            accessAsked++;
            return true;
          });
      expect(await none.viewFor(photoMeal(3)), isNull);
      expect(library.asked, isEmpty);
      expect(accessAsked, 0);
    });

    test('a library that fails is a photo that is not there', () async {
      final failing = MealThumbResolver(
          dao: dao,
          library: _FailingLibrary(),
          hasher: testHash,
          access: () async => true);
      expect(await failing.viewFor(photoMeal(3)), isNull);
      expect(await failing.viewFor(photoMeal(3, fileId: iosId)), isNull);
      final unsaid = MealThumbResolver(
          dao: dao,
          library: library,
          access: () async => throw StateError('no answer'));
      expect(await unsaid.viewFor(photoMeal(3, fileId: iosId)), isNull);
    });

    test('nothing of it is kept: not in the database, not for the cards',
        () async {
      dao.thumbs[3] = bytesOf(2);
      library.thumbnails[iosId] = bytesOf(6, 40);
      final meal = photoMeal(3, fileId: iosId);
      await resolver.viewFor(meal);
      expect(dao.thumbs, {3: bytesOf(2)});
      expect(await resolver.thumbFor(meal), bytesOf(2));
      // Looked at again, it is read again.
      library.asked.clear();
      await resolver.viewFor(meal);
      expect(library.asked, ['thumbnail $iosId 2048']);
    });

    test('it does not wait for the cards\' photo checks', () async {
      // Those run one at a time, and a list can ask for many.
      final hashing = <Completer<String>>[];
      final slow = MealThumbResolver(
          dao: dao,
          library: library,
          access: () async => true,
          hasher: (bytes) {
            hashing.add(Completer<String>());
            return hashing.last.future;
          });
      library.thumbnails['101'] = bytesOf(1);
      library.assets = [ownPhoto(id: '101'), ownPhoto(id: '102', n: 2)];
      unawaited(slow.thumbFor(photoMeal(1, fileId: '101')));
      await pumpEventQueue();
      expect(hashing, hasLength(1));
      final view = slow.viewFor(photoMeal(2, fileId: '102', hash: 'h2'));
      await pumpEventQueue();
      expect(hashing, hasLength(2), reason: 'the photo is checked now');
      hashing.last.complete('h2');
      expect(await view, bytesOf(2));
      hashing.first.complete('h1');
    });
  });
}

/// A library whose every answer is an error.
class _FailingLibrary extends FakePhotoLibrary {
  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId, {int size = 160}) =>
      Future.error(StateError('gone'));

  @override
  Future<Map<String, LibraryAsset?>> imagesByIds(List<String> ids) =>
      Future.error(StateError('gone'));
}

// The production picker behind + Log › From photos and the leftover photo
// step (di.dart): the grid listing must not wait for 30 file-name look-ups
// that only the ONE picked photo needs (run 7, P6); no photo access, the
// limit and the 25 MB cap; what a picked photo carries.
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart' show CaptureDevice;
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/ui/di.dart' show recentPhotoPickerFor;
import 'package:calorie_tracker/ui/services.dart' show RecentAsset;
import 'package:flutter_test/flutter_test.dart';

class _Asset implements LibraryAsset {
  _Asset(this.id, this.createDateTime, this._name, {this.fails = false});

  /// Members this picker never calls (the interface keeps growing).
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  final String id;
  @override
  final DateTime createDateTime;
  final String _name;
  final bool fails;
  int nameCalls = 0;

  @override
  Future<String> fileName() async {
    nameCalls++;
    if (fails) throw StateError('PhotoKit');
    return _name;
  }

  @override
  Future<Uint8List?> originBytes() async => Uint8List.fromList([1, 2, 3]);
}

class _Library implements PhotoLibrary {
  _Library(this.assets, {this.allowed = true, Uint8List? original})
      : original = original ?? Uint8List.fromList(List.filled(32, 9));
  final List<_Asset> assets;
  final bool allowed;
  final Uint8List original;
  final originReads = <String>[];
  int listings = 0;

  /// Members this picker never calls (the interface keeps growing: PR #19
  /// adds imagesByIds).
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<bool> requestPermission() async => allowed;
  final limits = <int>[];
  @override
  Future<List<LibraryAsset>> recentImages(int limit) async {
    listings++;
    limits.add(limit);
    return assets;
  }

  @override
  Future<Uint8List?> originBytesByAssetId(String assetId) async {
    originReads.add(assetId);
    return original;
  }

  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId, {int size = 160}) =>
      throw UnimplementedError();
  @override
  Future<Map<String, LibraryAsset?>> imagesByIds(List<String> ids) async => {
        for (final a in assets)
          if (ids.contains(a.id)) a.id: a
      };
  @override
  Future<bool> hasFullAccess() async => true;
  @override
  Future<List<LibraryAsset>> imagesCreatedAfter(DateTime cutoff,
          {int limit = 500}) =>
      throw UnimplementedError();
  @override
  Future<void> startChangeNotify(void Function() onChange) =>
      throw UnimplementedError();
  @override
  Future<void> stopChangeNotify() => throw UnimplementedError();
}

String _two(int v) => v.toString().padLeft(2, '0');

/// IMG_YYYYMMDD_HHMMSS.jpg for [t] (the camera-name dating rule).
String _cameraName(DateTime t) => 'IMG_${t.year}${_two(t.month)}'
    '${_two(t.day)}_${_two(t.hour)}${_two(t.minute)}${_two(t.second)}.jpg';

void main() {
  // Relative to now: the dating rule rejects stale or future times.
  final now = DateTime.now();
  final shot = DateTime(now.year, now.month, now.day, now.hour, now.minute,
          now.second)
      .subtract(const Duration(hours: 1));
  final created = shot.subtract(const Duration(hours: 2));

  List<_Asset> thirty({bool fails = false}) => [
        for (var i = 0; i < 30; i++)
          _Asset('id$i', created, i == 7 ? _cameraName(shot) : 'IMG_$i.HEIC',
              fails: fails),
      ];

  test('the listing asks for no file names', () async {
    final assets = thirty();
    final picker = recentPhotoPickerFor(_Library(assets));
    final listed = await picker.recentAssets();
    expect(listed, hasLength(30));
    expect(listed.map((a) => a.id), [for (var i = 0; i < 30; i++) 'id$i']);
    expect(listed.every((a) => a.createdAt == created), isTrue);
    expect(assets.fold<int>(0, (n, a) => n + a.nameCalls), 0);
  });

  test('a longer listing (the grid, scrolled to its end) asks the library '
      'for as many, and for no file names either', () async {
    final assets = thirty();
    final library = _Library(assets);
    await recentPhotoPickerFor(library).recentAssets(limit: 90);
    expect(library.limits, [90]);
    expect(assets.fold<int>(0, (n, a) => n + a.nameCalls), 0);
  });

  test('the picked photo gets its name, once, and is dated by it',
      () async {
    final assets = thirty();
    final library = _Library(assets);
    final picker = recentPhotoPickerFor(library);
    final listed = await picker.recentAssets();

    final photo = await picker.loadOriginal(listed[7]);

    expect(photo, isNotNull);
    expect(photo!.fileName, _cameraName(shot));
    expect(photo.assetId, 'id7');
    expect(photo.capturedAt, shot,
        reason: 'the camera name, not the create date, dates the meal');
    expect(photo.deliberate, isTrue);
    expect(assets[7].nameCalls, 1);
    expect(assets.fold<int>(0, (n, a) => n + a.nameCalls), 1);
    expect(library.originReads, ['id7']);
  });

  test('a photo of a line the app was closed over is in no listing: the '
      'library is asked for its name', () async {
    final assets = thirty();
    final picker = recentPhotoPickerFor(_Library(assets));
    final photo =
        await picker.loadOriginal(RecentAsset('id7', '', created));
    expect(photo!.fileName, _cameraName(shot));
    expect(photo.capturedAt, shot);
    expect(assets.fold<int>(0, (n, a) => n + a.nameCalls), 1);
  });

  test('a failing name look-up still loads the photo, dated by its create '
      'date', () async {
    final assets = thirty(fails: true);
    final picker = recentPhotoPickerFor(_Library(assets));
    final listed = await picker.recentAssets();

    final photo = await picker.loadOriginal(listed[7]);

    expect(photo, isNotNull);
    expect(photo!.fileName, '');
    expect(photo.capturedAt, created);
  });

  test('no photo access: an empty grid, and the library is not listed',
      () async {
    final library = _Library(thirty(), allowed: false);
    expect(await recentPhotoPickerFor(library).recentAssets(), isEmpty);
    expect(library.listings, 0);
  });

  test('never more than the limit, even from a library that answers with '
      'more', () async {
    final listed =
        await recentPhotoPickerFor(_Library(thirty())).recentAssets(limit: 2);
    expect(listed.map((a) => a.id), ['id0', 'id1']);
  });

  test('a photo over 25 MB is not taken; one of exactly 25 MB is', () async {
    Future<bool> taken(int bytes) async {
      final picker = recentPhotoPickerFor(
          _Library(thirty(), original: Uint8List(bytes)));
      final listed = await picker.recentAssets();
      return await picker.loadOriginal(listed.first) != null;
    }

    expect(await taken(maxPhotoBytes + 1), isFalse);
    expect(await taken(maxPhotoBytes), isTrue);
  });

  test('a picked photo keeps its creation date (design G2a)', () async {
    final picker = recentPhotoPickerFor(_Library(thirty()));
    final listed = await picker.recentAssets();
    final photo = await picker.loadOriginal(listed.first);
    expect(photo!.capture!.createDate, created);
    expect(photo.capture!.device, CaptureDevice.unknown);
  });

  test('a caller that already has the name is not asked again', () async {
    final assets = thirty();
    final picker = recentPhotoPickerFor(_Library(assets));
    final listed = await picker.recentAssets();
    final named = await picker.loadOriginal(
        RecentAsset(listed[3].id, _cameraName(shot), listed[3].createdAt));
    expect(named!.fileName, _cameraName(shot));
    expect(assets[3].nameCalls, 0);
  });
}

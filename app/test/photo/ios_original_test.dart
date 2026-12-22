// An iPhone photo whose name cannot be a file name still gives its bytes.
//
// photo_manager writes an original to a file and names the file after the
// photo: 64 characters for its id and date, then the name it was saved
// under (PMManager.m, makeAssetOutputPath). The phone's file system takes
// 255 characters and no "/", so such a photo has no file, and the read
// fails. The app then asks PhotoKit itself (PhotoChangesPlugin.swift).
import 'package:calorie_tracker/services/photo/ios_original.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';

const _channel = MethodChannel('dev.calorietracker/photochanges');

/// A photo saved as [name]. [bytes] are what photo_manager gives of it; none
/// when it fails, with the error it fails with on an iPhone.
class _Photo extends AssetEntity {
  _Photo(this.name, {this.bytes})
      : super(
            id: 'A1/L0/001',
            typeInt: AssetType.image.index,
            width: 4032,
            height: 3024);

  final String name;
  final Uint8List? bytes;

  @override
  Future<Uint8List?> get originBytes async =>
      bytes ??
      (throw PlatformException(
          code: 'PHPhotosErrorDomain (-1)',
          message: 'Failed to export asset $id'));

  @override
  Future<String> get titleAsync async => name;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final asked = <MethodCall>[];
  Uint8List? library;

  setUp(() {
    asked.clear();
    library = Uint8List.fromList([1, 2, 3]);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      asked.add(call);
      return library;
    });
  });
  tearDown(() {
    debugAssetById = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  final noFileName = {
    'one character too long': '${'n' * 188}.png',
    'one too long in Chinese': '${'长' * 188}.png',
    'too long because an emoji counts twice': '${'🍜' * 94}.png',
    'with a slash': 'lunch 7/16.png',
  };
  for (final MapEntry(key: what, value: name) in noFileName.entries) {
    test('a photo with a name $what is read from PhotoKit', () async {
      expect(await iosOriginBytes(_Photo(name)), [1, 2, 3]);
      expect(asked.single.method, 'originalBytes');
      expect(asked.single.arguments, {'id': 'A1/L0/001'});
    });
  }

  test('no bytes from PhotoKit either: none, no error', () async {
    library = null;
    expect(await iosOriginBytes(_Photo('lunch 7/16.png')), isNull);
  });

  // An original still in iCloud with no network, a photo that is gone: a
  // second request would fail as the first did, and could wait as long.
  test('a photo that fails for another reason is not asked for twice',
      () async {
    for (final name in ['IMG_0001.HEIC', '${'长' * 187}.png', '']) {
      await expectLater(
          iosOriginBytes(_Photo(name)), throwsA(isA<PlatformException>()),
          reason: name);
    }
    expect(asked, isEmpty);
  });

  test('photo_manager\'s bytes are taken whatever the name is', () async {
    final bytes = Uint8List.fromList([9]);
    expect(await iosOriginBytes(_Photo('a/b.png', bytes: bytes)), [9]);
    expect(asked, isEmpty);
  });

  test('scans, Photo Coverage and the picker read an iPhone photo this way',
      () async {
    final photo = _Photo('lunch 7/16.png');
    expect(await libraryAssetOf(photo).originBytes(), [1, 2, 3]);
    debugAssetById = (id) async => photo;
    final photos = PhotoManagerLibrary(isAndroid: false);
    expect(await photos.originBytesByAssetId('A1/L0/001'), [1, 2, 3]);
    final found = await photos.imagesByIds(['A1/L0/001']);
    expect(await found['A1/L0/001']!.originBytes(), [1, 2, 3]);
    expect(asked, hasLength(3));
  });

  test('Android has no such channel, and asks for nothing', () async {
    debugAssetById = (id) async => _Photo('lunch 7/16.png');
    final photos = PhotoManagerLibrary(isAndroid: true);
    expect(await photos.originBytesByAssetId('7'), isNull);
    expect(asked, isEmpty);
  });
}

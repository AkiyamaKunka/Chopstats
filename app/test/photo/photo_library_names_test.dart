// The file name the app reads of a library photo dates the photo
// (filename_dates.dart) and tells one a Meta glasses app saved
// (glasses.dart). So it must be the name the photo was saved under, not the
// phone's own name for the file (IMG_0123.HEIC), nor that of an edited
// version (FullSizeRender.jpg) or of a Live Photo's video (IMG_0123.MOV).
//
// Android gives it with the listing. The iPhone is asked for it, one photo
// at a time, over photo_manager's channel. Where the plugin's native code
// takes the name from is pinned in manifest_gate_test.dart.
import 'dart:io' show Platform;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/photo/filename_dates.dart';
import 'package:calorie_tracker/services/photo/glasses.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart' show AssetEntity, AssetType;

const _channel = MethodChannel('com.fluttercandies/photo_manager');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// What the plugin was asked for a name.
  final asked = <Map<Object?, Object?>>[];

  /// A photo saved as [name], on both phones: the listing carries the name
  /// (Android), and the channel answers it (iPhone).
  LibraryAsset savedAs(String? name) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      if (call.method != 'getTitleAsync') {
        throw MissingPluginException(call.method);
      }
      asked.add(call.arguments as Map<Object?, Object?>);
      return name;
    });
    return libraryAssetOf(AssetEntity(
        id: 'ED7A/L0/001',
        typeInt: AssetType.image.index,
        width: 4032,
        height: 3024,
        title: name));
  }

  setUp(asked.clear);
  tearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, null));

  test('the name comes through whole; none is empty', () async {
    for (final name in [
      'IMG_20260716_120003.HEIC',
      'photo-42_singular_display_fullPicture.HEIC',
      '微信图片_20260716120003.jpg',
      'no extension',
    ]) {
      expect(await savedAs(name).fileName(), name);
    }
    expect(await savedAs(null).fileName(), '');
  });

  test('the iPhone is asked for the original\'s name, not an edited '
      'version\'s or a Live Photo\'s video\'s', () async {
    await savedAs('IMG_0042.HEIC').fileName();
    expect(asked.single, containsPair('id', 'ED7A/L0/001'));
    expect(asked.single, containsPair('isOrigin', true));
    expect(asked.single, containsPair('subtype', 0));
    expect(asked.single, containsPair('darwinFileType', 0),
        reason: 'another type would replace the extension');
    // photo_manager asks on a Mac as it does on an iPhone, and on no other
    // host.
  }, skip: Platform.isMacOS ? false : 'runs on a Mac');

  test('it dates the photo, and marks one from the glasses', () async {
    final camera = savedAs('IMG_20260716_120003.HEIC');
    expect(
        deriveCapturedAt(
            fileName: await camera.fileName(),
            assetCreateDate: DateTime(2026, 7, 17, 19), // when it was saved
            now: DateTime(2026, 7, 17, 20)),
        DateTime(2026, 7, 16, 12, 0, 3));
    final glasses = savedAs('photo-42_singular_display_fullPicture.HEIC');
    final capture = captureMetaFor(Uint8List(0), await glasses.fileName());
    expect(capture.device, CaptureDevice.metaGlasses);
    expect(capture.signal, CaptureSignal.filename);
  });
}

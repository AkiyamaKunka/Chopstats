// A photo moved to Android's trash (Google Photos and Files keep it there
// for 30 days) is gone to the app, as a photo deleted on the iPhone is: it
// is not sent to the AI and not shown.
//
// photo_manager's listings leave such a photo out. Its lookup by id finds
// it, marked AssetEntity.isTrashed (AndroidQDBUtils.getAssetEntity asks
// MediaStore for the trashed rows too), and every read by id starts from
// that lookup. The app holds ids for longer than the photos last: in a
// meal, in Photo Coverage's list, and in a scan, which lists its photos and
// then reads them one at a time, over minutes.
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';

const _channel = MethodChannel('com.fluttercandies/photo_manager');

/// A photo of the library, its bytes in memory. photo_manager does not ask
/// whether a photo it reads is in the trash, and neither does this one.
class _Photo extends AssetEntity {
  _Photo(String id, this.reads, {super.isTrashed})
      : super(
            id: id,
            typeInt: AssetType.image.index,
            width: 4032,
            height: 3024);

  /// The ids whose bytes were read, each time they were.
  final List<String> reads;

  Uint8List _read() {
    reads.add(id);
    return Uint8List.fromList(id.codeUnits);
  }

  @override
  Future<Uint8List?> get originBytes async => _read();

  @override
  Future<Uint8List?> thumbnailDataWithSize(ThumbnailSize size,
          {ThumbnailFormat format = ThumbnailFormat.jpeg,
          int quality = 100,
          PMProgressHandler? progressHandler,
          PMCancelToken? cancelToken,
          int frame = 0}) async =>
      _read();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final reads = <String>[];
  var library = <String, _Photo>{};

  setUp(() {
    reads.clear();
    library = {
      'kept': _Photo('kept', reads),
      'trashed': _Photo('trashed', reads, isTrashed: true),
    };
    debugAssetById = (id) async => library[id];
  });
  tearDown(() {
    debugAssetById = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test('looked up by its id, a photo in the trash is gone, unread', () async {
    final photos = PhotoManagerLibrary(isAndroid: true);
    expect(await photos.originBytesByAssetId('trashed'), isNull);
    expect(await photos.thumbnailByAssetId('trashed'), isNull);
    final found = await photos.imagesByIds(['trashed', 'kept', 'deleted']);
    // An entry with no photo says that it is gone; no entry would say that
    // the lookup failed.
    expect(found.keys, ['trashed', 'kept', 'deleted']);
    expect(found['trashed'], isNull);
    expect(found['deleted'], isNull);
    expect(found['kept']?.id, 'kept');
    expect(reads, isEmpty);
  });

  test('a photo that is not in the trash is read as ever', () async {
    final photos = PhotoManagerLibrary(isAndroid: true);
    expect(await photos.originBytesByAssetId('kept'), 'kept'.codeUnits);
    expect(await photos.thumbnailByAssetId('kept'), 'kept'.codeUnits);
    final found = await photos.imagesByIds(['kept']);
    expect(await found['kept']!.originBytes(), 'kept'.codeUnits);
  });

  // The list a scan reads is minutes old by its last photo.
  test('a photo moved to the trash after it was listed is not read',
      () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'getAssetPathList':
          return {
            'data': [
              {'id': 'isAll', 'name': 'Recent', 'assetCount': 2, 'isAll': true},
            ],
          };
        case 'getAssetCountFromPath':
          return 2;
        case 'getAssetListRange':
          return {
            'data': [
              for (final id in ['kept', 'trashed'])
                {'id': id, 'type': 1, 'width': 4032, 'height': 3024},
            ],
          };
      }
      throw MissingPluginException(call.method);
    });
    final listed = await PhotoManagerLibrary(isAndroid: true).recentImages(30);
    expect(listed.map((a) => a.id), ['kept', 'trashed']);
    expect(await listed.first.originBytes(), 'kept'.codeUnits);
    expect(await listed.last.originBytes(), isNull);
    expect(reads, ['kept']);
  });
}

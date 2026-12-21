// A photo whose EXIF directories point back at each other. Each directory
// names the next one, and nothing in the format stops the second from naming
// the first: a reader that follows them without remembering where it has
// been never ends, and takes memory all the while. The app reads that header
// for every photo it looks at, so one such file would stop every scan.
//
// The readers are not asynchronous, so each one runs in an isolate of its
// own that is killed when no answer comes: a reader that never ends fails
// one test here instead of stopping the whole run.
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/analyzer/normalize.dart';
import 'package:calorie_tracker/services/photo/filename_dates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// [read]'s answer, from an isolate of its own. The time limit starts when
/// that isolate runs, so a slow start on a busy machine does not count.
Future<Object?> answerInTime(Object? Function() read) async {
  final port = ReceivePort();
  final said = StreamIterator<Object?>(port);
  final isolate = await Isolate.spawn(_answer, (port.sendPort, read));
  try {
    await said.moveNext(); // it runs
    await said.moveNext().timeout(const Duration(seconds: 3),
        onTimeout: () => fail('no answer after 3 seconds'));
    return said.current;
  } finally {
    isolate.kill(priority: Isolate.immediate);
    port.close();
  }
}

void _answer((SendPort, Object? Function()) work) {
  final (port, read) = work;
  port.send(null);
  port.send(read());
}

final _wall = DateTime(2026, 10, 8, 12, 29, 58);

/// A photo's EXIF block of two directories: the photo's own and the one in
/// which a camera describes its small preview.
img.ExifData _exif() {
  final exif = img.ExifData();
  exif.imageIfd['Make'] = 'Camera';
  exif.exifIfd['DateTimeOriginal'] = '2026:10:08 12:29:58';
  exif.exifIfd['OffsetTimeOriginal'] = '-05:00';
  exif.directories['ifd1'] = img.IfdDirectory()
    ..[0x0103] = img.IfdValueShort(6); // Compression
  return exif;
}

/// [file] with the last directory of its TIFF block, which an EXIF block is
/// too, naming the first as the one that follows it.
Uint8List _looped(Uint8List file) {
  final out = Uint8List.fromList(file);
  final view = ByteData.sublistView(out);
  var block = 0; // where 'MM\0*' is: the offsets in the block count from it
  while (view.getUint32(block) != 0x4d4d002a) {
    block++;
  }
  final first = view.getUint32(block + 4);
  var next = block + 4;
  while (view.getUint32(next) != 0) {
    // A directory: how many entries, 12 bytes for each, where the next is.
    final directory = block + view.getUint32(next);
    next = directory + 2 + 12 * view.getUint16(directory);
  }
  view.setUint32(next, first);
  return out;
}

void main() {
  group('a JPEG with a looping EXIF block', () {
    late Uint8List photo;
    setUp(() {
      final image = img.Image(width: 64, height: 48)..exif = _exif();
      photo = _looped(img.encodeJpg(image));
    });

    test('still gives its capture facts', () async {
      final got = await answerInTime(() => exifCapture(photo)) as ExifCapture?;
      expect(got?.make, 'Camera');
      expect(got?.dateTimeOriginal, _wall);
      expect((got?.pixelW, got?.pixelH), (64, 48));
    });

    test('still gives its shutter time, alone and with the zone', () async {
      expect(await answerInTime(() => exifCapturedAt(photo)), _wall);
      expect(await answerInTime(() => exifWallAndOffset(photo)),
          (wall: _wall, offset: const Duration(hours: -5)));
    });

    test('is still decoded for the AI and for the small picture', () async {
      expect(await answerInTime(() => normalizeForAnalysis(photo)), isNotNull);
      expect(await answerInTime(() => makeMealThumb(photo)), isNotNull);
    });
  });

  test('a HEIC with a looping EXIF block still gives its facts and its '
      'shutter time', () async {
    final block = img.OutputBuffer(bigEndian: true);
    _exif().write(block);
    final photo = _looped(Uint8List.fromList([
      0, 0, 0, 0x18, ...'ftypheic'.codeUnits, //
      0, 0, 0, 0, ...'mif1heic'.codeUnits,
      ...'Exif'.codeUnits, 0, 0, ...block.getBytes(),
    ]));
    final got = await answerInTime(() => exifCapture(photo)) as ExifCapture?;
    expect(got?.make, 'Camera');
    expect(got?.dateTimeOriginal, _wall);
    expect(await answerInTime(() => exifWallAndOffset(photo)),
        (wall: _wall, offset: const Duration(hours: -5)));
  });

  test('a TIFF file whose page names itself as the next is still decoded',
      () async {
    final photo = _looped(img.encodeTiff(img.Image(width: 64, height: 48)));
    expect(await answerInTime(() => makeMealThumb(photo)), isNotNull);
  });
}

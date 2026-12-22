// Photos whose header sends its reader round and round. An EXIF block, and a
// TIFF file, is a set of directories that name each other by their place.
// Nothing in the format stops the second from naming the first, nor two from
// naming the same one: a reader that only follows the names never ends, or
// reads the same entries many millions of times, and takes memory all the
// while. The app reads that header for every photo it looks at, so one such
// file would stop every scan.
//
// The readers are not asynchronous, so each one runs in an isolate of its
// own that is killed when no answer comes: a reader that never ends fails
// one test here instead of stopping the whole run.
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/picture_header.dart';
import 'package:calorie_tracker/services/analyzer/normalize.dart';
import 'package:calorie_tracker/services/photo/filename_dates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../support/declared_pictures.dart';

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

/// A TIFF block, which is what EXIF is too, of 850 KB that lists 12.6
/// million entries: 64 small directories, and each of them names the same
/// large one three times, as its camera settings, its position and its
/// interoperability data. The small ones start with [front]; the large one
/// stands behind the first 64 KB, and its entries are empty or, with
/// [values], 5 bytes long.
Uint8List _crowded(List<(int tag, int type, int count, int value)> front,
    {bool values = false}) {
  const small = 64, large = 65535;
  final entries = [
    ...front,
    for (final part in const [0x8769, 0x8825, 0xa005]) (part, 4, 1, _largeAt),
  ];
  final out = img.OutputBuffer(bigEndian: true)
    ..writeUint32(0x4d4d002a)
    ..writeUint32(8);
  void write((int, int, int, int) entry) => out
    ..writeUint16(entry.$1)
    ..writeUint16(entry.$2)
    ..writeUint32(entry.$3)
    ..writeUint32(entry.$4);
  // A directory: how many entries, 12 bytes for each, where the next is.
  final size = 2 + 12 * entries.length + 4;
  for (var i = 1; i <= small; i++) {
    out.writeUint16(entries.length);
    entries.forEach(write);
    out.writeUint32(i < small ? 8 + i * size : 0);
  }
  out
    ..writeBytes(Uint8List(_largeAt - out.length))
    ..writeUint16(large);
  for (var tag = 0; tag < large; tag++) {
    write((tag, 1, values ? 5 : 0, 8));
  }
  return out.getBytes();
}

/// Where the large directory of [_crowded] starts.
const int _largeAt = 1 << 16;

/// The first entry of an EXIF block that names a camera of the make 'Cam'.
const (int, int, int, int) _make = (0x010f, 2, 4, 0x43616d00);

/// A part of a WebP file: its name, its length and its content.
List<int> _chunk(String name, List<int> content) => [
      ...name.codeUnits,
      ..._little(content.length, 4), ...content, //
      if (content.length.isOdd) 0,
    ];

List<int> _little(int value, int bytes) =>
    [for (var i = 0; i < bytes; i++) value >> 8 * i & 0xff];

/// A WebP file of [parts].
Uint8List _webp(List<int> parts) =>
    Uint8List.fromList(_chunk('RIFF', [...'WEBP'.codeUnits, ...parts]));

/// A WebP animation that shows [picture], a WebP file of one picture as wide
/// as it is high, [frames] times. Each frame also holds [beside].
Uint8List _animation(Uint8List picture, int side, int frames,
    {List<int> beside = const []}) {
  final size = [..._little(side - 1, 3), ..._little(side - 1, 3)];
  final frame = _chunk('ANMF', [
    ...List.filled(6, 0), ...size, ..._little(100, 3), 0, //
    ...picture.sublist(12), ...beside,
  ]);
  return _webp([
    ..._chunk('VP8X', [2, 0, 0, 0, ...size]),
    ..._chunk('ANIM', List.filled(6, 0)),
    for (var i = 0; i < frames; i++) ...frame,
  ]);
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

  test('a small file with many millions of EXIF entries still gives the facts '
      'at the front of its block', () async {
    final block = [...'Exif'.codeUnits, 0, 0, ..._crowded(const [_make])];
    final picture = img.encodePng(img.Image(width: 64, height: 48));
    // A PNG may hold blocks of any kind behind its first, which is 25 bytes
    // long and stands after the 8 bytes that name the format.
    final photo = Uint8List.fromList([
      ...picture.sublist(0, 33),
      ...(img.OutputBuffer(bigEndian: true)..writeUint32(block.length))
          .getBytes(),
      ...'prVt'.codeUnits, ...block, 0, 0, 0, 0, //
      ...picture.sublist(33),
    ]);
    final got = await answerInTime(() => exifCapture(photo)) as ExifCapture?;
    expect(got?.make, 'Cam');
    expect(await answerInTime(() => exifWallAndOffset(photo)), isNull);
    expect(await answerInTime(() => makeMealThumb(photo)), isNotNull,
        reason: 'it is a picture like any other');
  });

  // A JPEG's block is 64 KB at most, but what it names can stand anywhere
  // behind it in the file. The app reads the header three times for a photo.
  test('a JPEG whose block names entries outside of it still gives its facts',
      () async {
    final exif = _crowded(const [_make], values: true);
    final picture = img.encodeJpg(img.Image(width: 64, height: 48));
    final front = [
      ...picture.sublist(0, 2),
      ...jpegSegment(0xe1, [
        ...'Exif'.codeUnits, 0, 0, //
        ...exif.sublist(0, 4096), // the small directories, and room
      ]),
      ...picture.sublist(2),
    ];
    expect(front.length, lessThan(_largeAt));
    // The block's content starts at the file's 12th byte.
    final photo = Uint8List(12 + exif.length)
      ..setAll(12, exif)
      ..setAll(0, front);
    expect(
        await answerInTime(() => (
              exifCapture(photo)?.make,
              exifWallAndOffset(photo),
              exifCapturedAt(photo),
            )),
        ('Cam', null, null));
  });

  test('a TIFF file whose page names itself as the next is still decoded',
      () async {
    final photo = _looped(img.encodeTiff(img.Image(width: 64, height: 48)));
    expect(await answerInTime(() => makeMealThumb(photo)), isNotNull);
  });

  // Android's own decoder reads no TIFF, and leaves a WebP that breaks one of
  // the format's rules to pure Dart, which reads the picture and its EXIF.
  group('a small file with millions of entries, or with very many pictures, is '
      'read by pure Dart as fast as any other:', () {
    test('a TIFF file', () async {
      final photo = _crowded([
        (0x0100, 3, 1, 64 << 16), // width
        (0x0101, 3, 1, 48 << 16), // height
        (0x0102, 3, 1, 8 << 16), // bits a colour
        (0x0103, 3, 1, 1 << 16), // not compressed
        (0x0106, 3, 1, 1 << 16), // grey
        (0x0111, 4, 1, 1 << 16), // where the pixels are
        (0x0115, 3, 1, 1 << 16), // colours
        (0x0116, 3, 1, 48 << 16), // rows in a strip
        (0x0117, 4, 1, 64 * 48), // bytes in a strip
      ]);
      final got = await answerInTime(() => normalizeForAnalysis(photo));
      expect(jpegSize(got! as Uint8List), (64, 48));
    });

    test('a WebP file, which gives nothing', () async {
      final picture = img.encodeWebP(img.Image(width: 64, height: 64));
      final exif = _chunk('EXIF', _crowded(const [_make]));
      for (final photo in [
        _webp([...picture.sublist(12), ...exif]),
        _animation(picture, 64, 1, beside: exif),
      ]) {
        expect(await answerInTime(() => normalizeForAnalysis(photo)), isNull);
      }
    });

    test('an animation: its first picture is the one that is sent', () async {
      final picture = img.encodeWebP(img.Image(width: 1000, height: 1000));
      final photo = _animation(picture, 1000, 250);
      expect(photo.length, lessThan(100 * 1000));
      final got = await answerInTime(() => normalizeForAnalysis(photo));
      expect(jpegSize(got! as Uint8List), (1000, 1000));
    });
  });
}

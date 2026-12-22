import 'dart:io' show zlib;
import 'dart:typed_data';

import 'package:calorie_tracker/core/picture_header.dart';
import 'package:calorie_tracker/services/analyzer/normalize.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// A black TIFF file with a page of each of these sizes, stored in one piece
/// or in square tiles of [tile] pixels, and with [turn] for its orientation.
Uint8List _tiff(List<(int width, int height)> pages,
    {int? tile, int turn = 1}) {
  final data = img.OutputBuffer(bigEndian: true);
  int place() => 8 + data.length;
  final directories = <Map<int, (int count, int value)>>[];
  for (final (width, height) in pages) {
    // One bit a pixel, in whole bytes for a row. All tiles are the same.
    final packed =
        zlib.encode(Uint8List(((tile ?? width) + 7) ~/ 8 * (tile ?? height)));
    final at = place();
    data.writeBytes(packed);
    final tiles =
        tile == null ? 1 : (width / tile).ceil() * (height / tile).ceil();
    (int, int) forEachTile(int value) {
      if (tiles == 1) return (1, value);
      final list = place();
      for (var i = 0; i < tiles; i++) {
        data.writeUint32(value);
      }
      return (tiles, list);
    }

    directories.add({
      256: (1, width), 257: (1, height), 258: (1, 1), 259: (1, 8), //
      262: (1, 1), 274: (1, turn),
      if (tile == null) 278: (1, height),
      if (tile != null) ...{322: (1, tile), 323: (1, tile)},
      tile == null ? 273 : 324: forEachTile(at),
      tile == null ? 279 : 325: forEachTile(packed.length),
    });
  }
  final out = img.OutputBuffer(bigEndian: true)
    ..writeUint32(0x4d4d002a)
    ..writeUint32(place())
    ..writeBytes(data.getBytes());
  for (final directory in directories) {
    out.writeUint16(directory.length);
    directory.forEach((tag, entry) => out
      ..writeUint16(tag)
      ..writeUint16(4)
      ..writeUint32(entry.$1)
      ..writeUint32(entry.$2));
    out.writeUint32(directory == directories.last ? 0 : out.length + 4);
  }
  return out.getBytes();
}

(int, int)? _sizeOf(Uint8List? jpeg) => jpeg == null ? null : jpegSize(jpeg);

void main() {
  test('small image is re-encoded as JPEG without upscaling (spec §3.1)', () {
    final src = img.Image(width: 100, height: 50);
    final out = normalizeForAnalysis(
        Uint8List.fromList(img.encodePng(src)));
    expect(out, isNotNull);
    final decoded = img.decodeJpg(out!);
    expect(decoded, isNotNull);
    expect(decoded!.width, 100); // no upscale to 1568
    expect(decoded.height, 50);
  });

  test('large image is downscaled so the long side is 1568, aspect kept', () {
    final src = img.Image(width: 3000, height: 2000);
    final out = normalizeForAnalysis(
        Uint8List.fromList(img.encodeJpg(src, quality: 90)));
    expect(out, isNotNull);
    final decoded = img.decodeJpg(out!);
    expect(decoded!.width, 1568);
    // 2000 * 1568 / 3000 = 1045.33 → aspect-preserving resize
    expect(decoded.height, inInclusiveRange(1044, 1046));
  });

  test('portrait long side is the height', () {
    final src = img.Image(width: 1000, height: 4000);
    final out = normalizeForAnalysis(
        Uint8List.fromList(img.encodeJpg(src, quality: 90)));
    final decoded = img.decodeJpg(out!);
    expect(decoded!.height, 1568);
    expect(decoded.width, inInclusiveRange(391, 393));
  });

  test('EXIF orientation is baked in (spec §3.1 step 3)', () {
    final src = img.Image(width: 80, height: 40);
    // Orientation 6 = rotate 90° CW to display upright.
    src.exif.imageIfd['Orientation'] = 6;
    final out =
        normalizeForAnalysis(Uint8List.fromList(img.encodeJpg(src)));
    expect(out, isNotNull);
    final decoded = img.decodeJpg(out!);
    // Dimensions swap once the rotation is baked into the pixels.
    expect(decoded!.width, 40);
    expect(decoded.height, 80);
    // And the output carries no surviving rotation flag.
    expect(decoded.exif.imageIfd['Orientation']?.toInt() ?? 1, 1);
  });

  // On Android only pure Dart reads a TIFF, and a WebP with an odd header.
  test('a TIFF and a WebP are turned upright too', () {
    final src = img.Image(width: 80, height: 40);
    src.exif.imageIfd['Orientation'] = 6;
    expect(_sizeOf(normalizeForAnalysis(img.encodeTiff(src))), (40, 80));
    expect(_sizeOf(normalizeForAnalysis(img.encodeWebP(src))), (40, 80));
  });

  test('of a TIFF with several pages the first is sent', () {
    final photo = _tiff(const [(100, 50), (30, 60)], turn: 8);
    expect(_sizeOf(normalizeForAnalysis(photo)), (50, 100));
  });

  test('a TIFF over the size limit gives nothing, in one piece or in tiles, '
      'nor does a small one whose tile is over it', () {
    // Files of 1 to 20 KB.
    (int, int)? sent(int width, int height, {int? tile}) => _sizeOf(
        normalizeForAnalysis(_tiff([(width, height)], tile: tile)));
    expect(sent(3136, 500), (1568, 250));
    expect(sent(3136, 500, tile: 1000), (1568, 250));
    expect(sent(12000, 12000), isNull);
    expect(sent(12000, 12000, tile: 1000), isNull);
    expect(sent(64, 48, tile: 64), (64, 48));
    expect(sent(64, 48, tile: 12000), isNull);
  });

  test('undecodable bytes return null (spec §3.1 step 6)', () {
    expect(normalizeForAnalysis(Uint8List.fromList(List.filled(64, 7))),
        isNull);
    expect(normalizeForAnalysis(Uint8List(0)), isNull);
  });

  test('output is a JPEG', () {
    final src = img.Image(width: 10, height: 10);
    final out =
        normalizeForAnalysis(Uint8List.fromList(img.encodePng(src)))!;
    // JPEG SOI marker.
    expect(out[0], 0xFF);
    expect(out[1], 0xD8);
  });
}

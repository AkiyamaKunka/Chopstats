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
  final pixels = BytesBuilder();
  final directories = <Map<int, int>>[];
  for (final (width, height) in pages) {
    final at = 8 + pixels.length;
    // One bit a pixel, in whole bytes for a row.
    final packed =
        zlib.encode(Uint8List(((tile ?? width) + 7) ~/ 8 * (tile ?? height)));
    pixels.add(packed);
    directories.add({
      256: width, 257: height, 258: 1, 259: 8, 262: 1, 274: turn, //
      if (tile == null) ...{273: at, 278: height, 279: packed.length},
      if (tile != null) ...{322: tile, 323: tile, 324: at, 325: packed.length},
    });
  }
  final out = img.OutputBuffer(bigEndian: true)
    ..writeUint32(0x4d4d002a)
    ..writeUint32(8 + pixels.length)
    ..writeBytes(pixels.toBytes());
  for (final directory in directories) {
    out.writeUint16(directory.length);
    directory.forEach((tag, value) => out
      ..writeUint16(tag)
      ..writeUint16(4)
      ..writeUint32(1)
      ..writeUint32(value));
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

  test('a TIFF over the size limit gives nothing, nor does a small one that '
      'is stored in a tile over it', () {
    // Files of 1 to 20 KB.
    expect(_sizeOf(normalizeForAnalysis(_tiff(const [(3136, 1000)]))),
        (1568, 500));
    expect(normalizeForAnalysis(_tiff(const [(12000, 12000)])), isNull);
    expect(_sizeOf(normalizeForAnalysis(_tiff(const [(64, 48)], tile: 64))),
        (64, 48));
    expect(normalizeForAnalysis(_tiff(const [(64, 48)], tile: 12000)), isNull);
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

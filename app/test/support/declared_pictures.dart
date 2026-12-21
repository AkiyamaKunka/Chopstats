/// Files of a few KB that say they are large pictures, as a crafted one
/// does: a decoder that believes them takes hundreds of MB.
library;

import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// A real PNG of one colour, one bit a pixel.
Uint8List flatPng(int width, int height) => img.encodePng(
  img.Image(
    width: width,
    height: height,
    numChannels: 1,
    format: img.Format.uint1,
  ),
  filter: img.PngFilter.none,
);

/// The boxes in front of a HEIC's pixels, saying the picture is [width] x
/// [height] and is stored in 512-pixel tiles, with a preview; there are no
/// pixels. [extents] is how long each size says it is, [first] the kind of
/// the file's first box.
Uint8List declaredHeic(
  int width,
  int height, {
  int extents = 20,
  String first = 'ftyp',
}) {
  List<int> u32(int v) => [
    v >> 24 & 0xff, v >> 16 & 0xff, v >> 8 & 0xff, v & 0xff, //
  ];
  List<int> box(String type, List<int> content) => [
    ...u32(8 + content.length),
    ...type.codeUnits,
    ...content,
  ];
  List<int> size(int w, int h) => box('ispe', [
    0, 0, 0, 0, //
    ...u32(w), ...u32(h),
    ...List.filled(extents - 20, 0),
  ]);
  return Uint8List.fromList([
    ...box(first, [...'heic'.codeUnits, 0, 0, 0, 0, ...'mif1heic'.codeUnits]),
    ...box('meta', [
      0, 0, 0, 0, //
      ...box('iprp', [
        ...box('ipco', [
          ...size(512, 512),
          ...size(width, height),
          ...size(320, 240),
        ]),
      ]),
    ]),
    ...box('mdat', List.filled(64, 0)),
  ]);
}

/// How a JPEG stores its picture.
enum JpegScans {
  /// Row by row, every colour together: what a camera writes.
  one,

  /// Row by row, one colour after the other.
  onePerColour,

  /// Coarse first and finer with every scan.
  progressive,
}

/// A JPEG segment: its marker, its length and its content.
List<int> jpegSegment(int marker, List<int> content) {
  final length = content.length + 2;
  return [0xff, marker, length >> 8, length & 0xff, ...content];
}

/// The frame header of a colour JPEG of [width] x [height], its colours at
/// half the size (4:2:0) as cameras store them. Marker 0xc0 is a baseline
/// frame, 0xc2 a progressive one.
List<int> jpegFrame(int width, int height, {int marker = 0xc0}) =>
    jpegSegment(marker, [
      8, height >> 8, height & 0xff, width >> 8, width & 0xff, 3, //
      1, 0x22, 0, 2, 0x11, 0, 3, 0x11, 0,
    ]);

/// A JPEG that says it is [width] x [height] (at most 65,535 each) and holds
/// only its first rows. Decoders fill in the rest with grey.
Uint8List declaredJpeg(
  int width,
  int height, {
  JpegScans scans = JpegScans.one,
}) {
  final progressive = scans == JpegScans.progressive;
  final out = BytesBuilder()
    ..add(const [0xff, 0xd8])
    ..add(
      jpegSegment(0xe0, [...'JFIF'.codeUnits, 0, 1, 1, 0, 0, 1, 0, 1, 0, 0]),
    )
    ..add(jpegSegment(0xdb, [0, ...List.filled(64, 16)]))
    ..add(jpegFrame(width, height, marker: progressive ? 0xc2 : 0xc0))
    // One code in each Huffman table, one bit long: "no change" for the
    // block's average, "nothing more" for its detail.
    ..add(jpegSegment(0xc4, [0x00, 1, ...List.filled(15, 0), 0]))
    ..add(jpegSegment(0xc4, [0x10, 1, ...List.filled(15, 0), 0]));
  void scan(List<int> colours) => out
    ..add(
      jpegSegment(0xda, [
        colours.length,
        for (final c in colours) ...[c, 0],
        0, progressive ? 0 : 63, 0, //
      ]),
    )
    ..add(Uint8List(2048));
  if (scans == JpegScans.onePerColour) {
    for (final colour in const [1, 2, 3]) {
      scan([colour]);
    }
  } else {
    scan(const [1, 2, 3]);
  }
  out.add(const [0xff, 0xd9]);
  return out.toBytes();
}

/// A meal's picture as the app stores one: a JPEG whose header says it is
/// 160 x 120, [size] bytes long, with [tag] for its pixels, so that two can
/// be told apart.
Uint8List smallJpeg(int tag, {int size = 64}) {
  final header = [
    0xff, 0xd8, //
    ...jpegFrame(160, 120),
    ...jpegSegment(0xda, [3, 1, 0, 2, 0, 3, 0, 0, 63, 0]),
  ];
  return Uint8List.fromList([
    ...header,
    ...List.filled(size - header.length - 2, tag),
    0xff, 0xd9, //
  ]);
}

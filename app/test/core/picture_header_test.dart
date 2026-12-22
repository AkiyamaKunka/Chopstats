// The size a photo file declares, and whether a JPEG is stored in one scan,
// read from its header alone. A picture is refused or let through on what
// this says, so it must not say anything other than what the decoder will
// find: where a JPEG's header is broken it says nothing.
import 'dart:typed_data';

import 'package:calorie_tracker/core/picture_header.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../support/declared_pictures.dart';

/// [jpeg] with [bytes] put in right after its start.
Uint8List _after(Uint8List jpeg, List<int> bytes) =>
    Uint8List.fromList([...jpeg.sublist(0, 2), ...bytes, ...jpeg.sublist(2)]);

void main() {
  final photo = img.encodeJpg(img.Image(width: 64, height: 48));

  group('jpegSize', () {
    test('a real JPEG, and one that only says how large it is', () {
      expect(jpegSize(photo), (64, 48));
      expect(jpegSize(declaredJpeg(65535, 65535)), (65535, 65535));
      for (final scans in JpegScans.values) {
        expect(jpegSize(declaredJpeg(12000, 9000, scans: scans)), (
          12000,
          9000,
        ), reason: '$scans');
      }
    });

    test("the preview inside an EXIF block is not the picture's size", () {
      final preview = declaredJpeg(160, 120);
      expect(
        jpegSize(
          _after(
            photo,
            jpegSegment(0xe1, [...'Exif'.codeUnits, 0, 0, ...preview]),
          ),
        ),
        (64, 48),
      );
    });

    test('fill bytes and markers with no content are stepped over', () {
      expect(jpegSize(_after(photo, [0xff, 0xff, 0xff])), (64, 48));
      expect(jpegSize(_after(photo, [0xff, 0x01, 0xff, 0xd0])), (64, 48));
    });

    test('no size from what is not a JPEG, has no frame, or is broken', () {
      expect(jpegSize(Uint8List(0)), isNull);
      expect(jpegSize(Uint8List.fromList([0xff, 0xd8])), isNull);
      expect(jpegSize(Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9])), isNull);
      expect(jpegSize(img.encodePng(img.Image(width: 8, height: 8))), isNull);
      expect(jpegSize(declaredJpeg(0, 48)), isNull);
      expect(jpegSize(declaredJpeg(64, 0)), isNull);
      // Bytes that are not a segment, and a length shorter than itself.
      expect(jpegSize(_after(photo, [0x00, 0x00])), isNull);
      expect(jpegSize(_after(photo, [0xff, 0xe5, 0, 1])), isNull);
      for (var cut = 0; cut < photo.length; cut++) {
        final got = jpegSize(Uint8List.sublistView(photo, 0, cut));
        expect(got == null || got == (64, 48), isTrue, reason: 'cut at $cut');
      }
    });

    // The engine's JPEG codec stops at a marker it does not know, and steps
    // over a stuffed 0xff00 byte by byte, reading what is in it. The
    // system's codec, which on an iPhone gets what the other refuses, skips
    // both whole: the two can see different frames.
    test('a marker decoders do not agree on ends the reading', () {
      final file = declaredJpeg(160, 120);
      final large = jpegFrame(12000, 12000);
      for (final marker in [0x00, 0x02, 0xbf, 0xc8, 0xd8, 0xde, 0xf0, 0xfd]) {
        final odd = _after(file, jpegSegment(marker, large));
        expect(jpegSize(odd), isNull, reason: marker.toRadixString(16));
        expect(jpegIsOneScan(odd), isFalse, reason: marker.toRadixString(16));
      }
    });

    test('what a camera writes in front of its frame is stepped over', () {
      for (final marker in [0xdb, 0xdd, 0xe0, 0xe1, 0xef, 0xfe]) {
        final file = _after(photo, jpegSegment(marker, [1, 2, 3, 4]));
        expect(jpegSize(file), (64, 48), reason: marker.toRadixString(16));
        expect(jpegIsOneScan(file), isTrue, reason: marker.toRadixString(16));
      }
    });

    // The engine's JPEG codec refuses such a file, and on an iPhone the
    // system's then takes it, at the size of the last frame.
    test('two frames give no size, whichever is the larger', () {
      expect(
        jpegSize(_after(declaredJpeg(160, 120), jpegFrame(12000, 12000))),
        isNull,
      );
      expect(
        jpegSize(_after(declaredJpeg(12000, 12000), jpegFrame(160, 120))),
        isNull,
      );
    });

    test('nor does a header that breaks after the frame, or never gets to '
        'a scan: another frame can follow', () {
      final small = [0xff, 0xd8, ...jpegFrame(160, 120)];
      final rest = declaredJpeg(12000, 12000).sublist(2);
      for (final between in const [
        [0x00],
        [0xff, 0xd8],
        [0xff, 0xf0, 0, 2],
        [0xff, 0xe0, 0, 0],
      ]) {
        expect(
          jpegSize(Uint8List.fromList([...small, ...between, ...rest])),
          isNull,
          reason: '$between',
        );
      }
      expect(jpegSize(Uint8List.fromList(small)), isNull);
    });
  });

  group('jpegIsOneScan', () {
    test("a camera's JPEG is, grey or in colour", () {
      expect(jpegIsOneScan(photo), isTrue);
      expect(jpegIsOneScan(declaredJpeg(12000, 9000)), isTrue);
      final grey = Uint8List.fromList([
        0xff, 0xd8, //
        ...jpegSegment(0xc0, [8, 0, 48, 0, 64, 1, 1, 0x11, 0]),
        ...jpegSegment(0xda, [1, 1, 0, 0, 63, 0]),
      ]);
      expect(jpegSize(grey), (64, 48));
      expect(jpegIsOneScan(grey), isTrue);
    });

    test('a progressive one is not, nor one with a scan for each colour', () {
      expect(
        jpegIsOneScan(declaredJpeg(64, 48, scans: JpegScans.progressive)),
        isFalse,
      );
      expect(
        jpegIsOneScan(declaredJpeg(64, 48, scans: JpegScans.onePerColour)),
        isFalse,
      );
    });

    // The engine's JPEG codec refuses these two, and on an iPhone the
    // system's then holds them whole: 12 bits a colour, and more blocks in
    // one step of the scan than the format allows.
    test('nor one that the engine leaves to the system', () {
      bool oneScan(int bits, int sampling, {int marker = 0xc0}) =>
          jpegIsOneScan(
            Uint8List.fromList([
              0xff, 0xd8, //
              ...jpegSegment(marker, [
                bits, 0, 48, 0, 64, 3, //
                1, sampling, 0, 2, 0x11, 0, 3, 0x11, 0,
              ]),
              ...jpegSegment(0xda, [3, 1, 0, 2, 0, 3, 0, 0, 63, 0]),
            ]),
          );
      for (final marker in [0xc0, 0xc1]) {
        expect(oneScan(8, 0x22, marker: marker), isTrue);
        expect(oneScan(12, 0x22, marker: marker), isFalse);
        expect(oneScan(8, 0x42, marker: marker), isTrue);
        expect(oneScan(8, 0x44, marker: marker), isFalse);
      }
    });

    test('nor is anything without a whole header', () {
      expect(jpegIsOneScan(Uint8List(0)), isFalse);
      expect(
        jpegIsOneScan(img.encodePng(img.Image(width: 8, height: 8))),
        isFalse,
      );
      // It says it has three colours and describes one.
      expect(
        jpegIsOneScan(
          Uint8List.fromList([
            0xff, 0xd8, //
            ...jpegSegment(0xc0, [8, 0, 48, 0, 64, 3, 1, 0x22, 0]),
            ...jpegSegment(0xda, [3, 1, 0, 2, 0, 3, 0, 0, 63, 0]),
          ]),
        ),
        isFalse,
      );
      // Two frames: the first scan could belong to either.
      expect(
        jpegIsOneScan(_after(photo, jpegFrame(12000, 12000, marker: 0xc2))),
        isFalse,
      );
      expect(jpegIsOneScan(_after(photo, jpegFrame(64, 48))), isFalse);
      for (var cut = 0; cut < photo.length; cut++) {
        expect(
          () => jpegIsOneScan(Uint8List.sublistView(photo, 0, cut)),
          returnsNormally,
        );
      }
    });
  });

  group('heifSize', () {
    test('the full picture, not a tile and not the preview', () {
      expect(heifSize(declaredHeic(4032, 3024)), (4032, 3024));
      expect(heifSize(declaredHeic(16000, 16000)), (16000, 16000));
    });

    test('a size a decoder reads although it says it is longer', () {
      expect(heifSize(declaredHeic(16000, 16000, extents: 24)), (16000, 16000));
    });

    test('sides that overflow when multiplied are still the largest', () {
      expect(heifSize(declaredHeic(0xffffffff, 0xffffffff)), (
        0xffffffff,
        0xffffffff,
      ));
    });

    test('nothing from another file, or without a size', () {
      expect(heifSize(Uint8List(0)), isNull);
      expect(heifSize(photo), isNull);
      expect(heifSize(declaredHeic(4032, 3024, first: 'free')), isNull);
      // Other formats leave room for the letters after their own start.
      final bitmap = declaredHeic(4032, 3024);
      bitmap.setAll(0, 'BM'.codeUnits);
      expect(heifSize(bitmap), isNull);
      final icon = declaredHeic(4032, 3024);
      icon[2] = 1;
      expect(heifSize(icon), isNull);
      final whole = declaredHeic(4032, 3024);
      for (var cut = 0; cut < whole.length; cut++) {
        expect(
          () => heifSize(Uint8List.sublistView(whole, 0, cut)),
          returnsNormally,
        );
      }
    });
  });
}

/// What a photo file says about its picture before the pixels: how large
/// it is, and how a JPEG is stored. Nothing is decoded, so a 2 KB file that
/// says it is 65,000 pixels wide costs no more to read than any other.
/// Pure: no Flutter, no I/O.
library;

import 'dart:typed_data';

/// The width and height in [b]'s frame header: the picture as it is stored,
/// before an EXIF orientation turns it. A preview's own frame inside an EXIF
/// block is skipped with that block. Null when [b] is not a JPEG, or when
/// decoders may not agree on its size: its header is broken before the first
/// scan, or has two frames.
(int width, int height)? jpegSize(Uint8List b) {
  (int, int)? size;
  for (final (marker, at, end) in _segments(b)) {
    if (marker == _scan) return size;
    if (!_isFrame(marker)) continue;
    if (size != null || end - at < 6) return null;
    final h = (b[at + 1] << 8) | b[at + 2];
    final w = (b[at + 3] << 8) | b[at + 4];
    if (w < 1 || h < 1) return null;
    size = (w, h);
  }
  return null;
}

/// How far into an EXIF block is read, in bytes: as far as one in a JPEG can
/// reach. A block names lists of entries by their place, and nothing stops
/// it from naming the same list many times, or one behind its own end: a
/// file of 850 KB can list 12 million entries, and reading them all stops
/// the app for seconds and takes over 1 GB of memory.
const int kMaxExifBytes = 64 * 1024;

/// The longest side of a picture stored with a meal, in pixels. The app
/// makes its own 160 (normalize.dart kThumbLongSidePx); a file someone
/// imports can hold others.
const int kMaxThumbSidePx = 1024;

/// Whether [b] can be stored with a meal and drawn in a list: a JPEG of at
/// most [kMaxThumbSidePx] a side. A small file is not enough: one of 2 KB
/// can say it is 16,000 pixels wide and high, and drawing it takes 1 GB.
bool isThumbJpeg(Uint8List b) {
  final size = jpegSize(b);
  return size != null &&
      size.$1 <= kMaxThumbSidePx &&
      size.$2 <= kMaxThumbSidePx;
}

/// Whether [b] stores its picture as cameras do: a baseline JPEG, row by
/// row, with every colour in one scan. The engine's JPEG codec reads that a
/// few rows at a time and can make it smaller as it goes. A progressive
/// JPEG, or one with a scan for each colour, it holds whole until the last
/// scan, at 3 bytes a pixel or more; one with 12 bits a colour or a step
/// of the scan too large for it, it leaves to the system's codec, which
/// holds it whole as well.
bool jpegIsOneScan(Uint8List b) {
  int? colours;
  for (final (marker, at, end) in _segments(b)) {
    if (_isFrame(marker)) {
      // 0xc0 and 0xc1 are the row by row kinds. Two frames: see [jpegSize].
      if (marker > 0xc1 || colours != null) return false;
      if (end - at < 6 || b[at] != 8) return false;
      colours = b[at + 5];
      if (end - at < 6 + 3 * colours) return false;
      // How many blocks of each colour one step of the scan holds, across
      // and down: the format allows 10 in all.
      var blocks = 0;
      for (var i = at + 7; i < at + 6 + 3 * colours; i += 3) {
        blocks += (b[i] >> 4) * (b[i] & 0x0f);
      }
      if (blocks > 10) return false;
    } else if (marker == _scan) {
      return end > at && b[at] == colours;
    }
  }
  return false;
}

const int _scan = 0xda;

/// A frame header (SOFn): 0xc0 to 0xcf without the Huffman tables (0xc4),
/// the reserved 0xc8 and the arithmetic tables (0xcc).
bool _isFrame(int marker) =>
    marker >= 0xc0 &&
    marker <= 0xcf &&
    marker != 0xc4 &&
    marker != 0xc8 &&
    marker != 0xcc;

/// Whether every decoder knows a segment with [marker]: a frame or its
/// tables, the scan and the tables around it, an application's data (EXIF
/// among it) or a comment.
bool _isKnown(int marker) =>
    (marker >= 0xc0 && marker <= 0xcf && marker != 0xc8) ||
    (marker >= _scan && marker <= 0xdd) ||
    (marker >= 0xe0 && marker <= 0xef) ||
    marker == 0xfe;

/// The segments of [b] up to the header of its first scan: the marker, and
/// where the content starts and ends. Stops at anything that does not
/// belong there. Decoders step over that each in its own way, so a reader
/// that guessed could be led to another frame than the decoder's.
Iterable<(int marker, int start, int end)> _segments(Uint8List b) sync* {
  if (b.length < 4 || b[0] != 0xff || b[1] != 0xd8) return;
  var i = 2;
  while (i + 3 < b.length) {
    if (b[i] != 0xff) return;
    final marker = b[i + 1];
    if (marker == 0xff) {
      i++; // a fill byte
      continue;
    }
    if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd7)) {
      i += 2; // these two kinds have no content
      continue;
    }
    if (!_isKnown(marker)) return;
    final end = i + 2 + ((b[i + 2] << 8) | b[i + 3]);
    if (end < i + 4 || end > b.length) return;
    yield (marker, i + 4, end);
    if (marker == _scan) return;
    i = end;
  }
}

/// The full size of a HEIF picture (HEIC or AVIF): the largest 'ispe' (image
/// spatial extents) property in its top-level 'meta' box. Every image item
/// has one, the 512-pixel tiles the picture is stored in and its preview
/// too, and the full picture is the largest. Null when [b] is not a HEIF
/// file or has none.
(int width, int height)? heifSize(Uint8List b) {
  // The first box names the kind of file and is a few dozen bytes long. No
  // other picture starts with three zeros and then these letters.
  if (b.length < 8 || b[0] != 0 || b[1] != 0 || b[2] != 0) return null;
  if (!_fourCc(b, 4, 'ftyp')) return null;
  var i = 0;
  while (i + 8 <= b.length) {
    var size = _u32(b, i);
    var header = 8;
    if (size == 1) {
      if (i + 16 > b.length || _u32(b, i + 8) != 0) return null;
      size = _u32(b, i + 12);
      header = 16;
    } else if (size == 0) {
      size = b.length - i;
    }
    if (size < header) return null;
    if (_fourCc(b, i + 4, 'meta')) {
      final end = i + size < b.length ? i + size : b.length;
      (int, int)? best;
      var largest = 0.0; // a double: two 32-bit sides can overflow an int
      for (var j = i + header + 4; j + 16 <= end; j++) {
        // Length, 'ispe', version and flags, width, height: 20 bytes.
        if (!_fourCc(b, j, 'ispe') || _u32(b, j - 4) < 20) continue;
        final w = _u32(b, j + 8), h = _u32(b, j + 12);
        final pixels = w.toDouble() * h;
        if (pixels <= largest) continue;
        largest = pixels;
        best = (w, h);
      }
      return best;
    }
    i += size;
  }
  return null;
}

int _u32(Uint8List b, int i) =>
    (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];

bool _fourCc(Uint8List b, int i, String type) =>
    i + 4 <= b.length &&
    b[i] == type.codeUnitAt(0) &&
    b[i + 1] == type.codeUnitAt(1) &&
    b[i + 2] == type.codeUnitAt(2) &&
    b[i + 3] == type.codeUnitAt(3);

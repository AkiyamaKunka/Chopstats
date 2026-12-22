/// Photo normalization for analysis — port of `_normalize_photo_for_analysis`
/// (spec §3.1). Required outputs: EXIF-upright, long side ≤ 1568 px (never
/// upscaled), JPEG quality 85. The Python draft()-decode step is a JPEG
/// decoder optimization, not a correctness requirement (spec §3.1 rationale).
///
/// Top-level function so callers can run it in a compute() isolate — a 12 MP
/// decode must not jank the UI thread.
library;

import 'dart:math' show max;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../core/picture_header.dart' show kMaxExifBytes;
import '../../core/shared_generated.dart';

/// Spec §3.1/§8: long side 1568 px, matches the accuracy-neutral cap; not
/// user-editable. Value from shared/constants.json.
const int kAnalysisLongSidePx = SharedConstants.normalizeMaxDimensionPx;

/// Spec §3.1 step 5: JPEG quality 85 (shared/constants.json).
const int kAnalysisJpegQuality = SharedConstants.normalizeJpegQuality;

/// Decoded-pixel ceiling: the 25 MB BYTE cap does not bound pixels — a
/// 108 MP JPEG is ~15 MB on disk but ~432 MB as RGBA, an instant OOM in
/// the background isolate. 50 MP admits every mainstream camera's
/// full-resolution output, and it is not cheap: its RGBA alone is 200 MB,
/// and review 171 measured a 0.75-1.3 GB peak and 4.5-8 s of desktop CPU
/// for one 50 MP decode. So this decoder is never the first one on a
/// phone: it runs only for what ImageIO (iOS) or the engine codec
/// (Android) could not decode (platform_decode.dart), one photo at a time.
const int kMaxDecodePixels = 50 * 1000 * 1000;

/// Tiny history thumbnail (spec §9 app-only): long side [kThumbLongSidePx],
/// modest quality — target ~5-15 KB so a year of meals costs a few MB.
/// Null on any failure; a meal without a thumb is display-degraded, never
/// an error. Top-level so callers can run it in a compute() isolate.
const int kThumbLongSidePx = 160;
const int kThumbJpegQuality = 70;

Uint8List? makeMealThumb(Uint8List original) => _reencode(original,
    longSide: kThumbLongSidePx,
    quality: kThumbJpegQuality,
    interpolation: img.Interpolation.average);

/// Returns the normalized JPEG, or null on ANY failure — spec §3.1 step 6:
/// callers then send the original bytes if < 5 MB, else fail.
Uint8List? normalizeForAnalysis(Uint8List original) => _reencode(original,
    longSide: kAnalysisLongSidePx,
    quality: kAnalysisJpegQuality,
    interpolation: img.Interpolation.linear);

/// The one body behind the thumbnail and the analysis copy: decoded
/// ([_firstPicture]), EXIF-upright, shrunk (never enlarged) to a long side
/// of at most [longSide], and encoded as a JPEG at [quality] with no EXIF at
/// all. Null on ANY failure.
Uint8List? _reencode(Uint8List original,
    {required int longSide,
    required int quality,
    required img.Interpolation interpolation}) {
  try {
    var decoded = _firstPicture(original);
    if (decoded == null) return null;
    // Spec §3.1 step 3: bake the EXIF orientation transpose into the pixels.
    decoded = img.bakeOrientation(decoded);
    final longest =
        decoded.width > decoded.height ? decoded.width : decoded.height;
    if (longest > longSide) {
      // Spec §3.1 step 4: thumbnail semantics — aspect preserved, downscale
      // only (the `longest >` guard above is the no-upscale rule).
      decoded = decoded.width >= decoded.height
          ? img.copyResize(decoded,
              width: longSide, interpolation: interpolation)
          : img.copyResize(decoded,
              height: longSide, interpolation: interpolation);
    }
    // Privacy: neither the copy sent to the AI service nor the stored
    // thumbnail carries EXIF — no GPS location, camera or timestamps.
    // bakeOrientation/copyResize copy the original's ExifData and encodeJpg
    // writes it back, so it is cleared here, AFTER the bake (which reads
    // the Orientation tag).
    decoded.exif = img.ExifData();
    return Uint8List.fromList(img.encodeJpg(decoded, quality: quality));
  } catch (_) {
    return null; // spec §3.1 step 6: any failure → null, caller falls back
  }
}

/// The first picture in [file], the one that is sent: an animation has more,
/// and so does a TIFF with several pages. Null for one over
/// [kMaxDecodePixels], which its header says before any pixel is decoded,
/// and for a WebP with more EXIF than is read ([kMaxExifBytes]).
img.Image? _firstPicture(Uint8List file) {
  final decoder = img.findDecoderForData(file);
  if (decoder is img.TiffDecoder) return _firstTiffPage(file);
  if (decoder is img.WebPDecoder && _webpExifBytes(file) > kMaxExifBytes) {
    return null;
  }
  // Header-probe the dimensions BEFORE committing to a full pixel decode.
  final info = decoder?.startDecode(file);
  if (info != null && info.width * info.height > kMaxDecodePixels) return null;
  return img.decodeImage(file, frame: 0);
}

/// The first page of a TIFF file. The package's own decoder lists every page
/// first, and the EXIF entries of every page. Those lists may overlap in the
/// file: one of 800 KB can hold tens of millions of entries, and listing them
/// takes GBs of memory. One page has 65,535 at most.
img.Image? _firstTiffPage(Uint8List file) {
  final input = img.InputBuffer(file, bigEndian: file[0] == 0x4d)..offset = 4;
  input.offset = input.readUint32();
  final page = img.TiffImage(input);
  // The limit counts 4 bytes a pixel, and a page can have more (16 bits a
  // colour). The page is decoded a tile at a time, and a crafted tile can be
  // larger than it. In doubles: the numbers have up to 32 bits each.
  final pixelBytes =
      max(4.0, page.samplesPerPixel.toDouble() * page.bitsPerSample / 8);
  bool fits(int w, int h) =>
      w > 0 && h > 0 && pixelBytes * w * h <= 4 * kMaxDecodePixels;
  if (!fits(page.width, page.height)) return null;
  if (!fits(page.tileWidth, page.tileHeight)) return null;
  return page.decode(input)
    ..exif.imageIfd.orientation = page.tags[0x0112]?.read()?.toInt();
}

/// How long the EXIF blocks in a WebP file say they are, all together: a
/// frame of an animation can have its own. The package reads the whole of
/// each. The file is searched for their name, because the package steps from
/// part to part in a way of its own, and a wrong length can hide a block from
/// a reader that steps in another.
int _webpExifBytes(Uint8List file) {
  final data = ByteData.sublistView(file);
  var bytes = 0;
  for (var i = 12; i + 8 <= file.length; i++) {
    // 'EXIF', and behind it the length, both with the lowest byte first.
    if (file[i] == 0x45 && data.getUint32(i, Endian.little) == 0x46495845) {
      bytes += data.getUint32(i + 4, Endian.little);
    }
  }
  return bytes;
}

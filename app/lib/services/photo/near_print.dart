/// Whether two library photos look like near-copies (core/near_copy.dart,
/// 2026-11-30): two shots of one plate seconds apart, not two dishes on
/// one table, nor the plate before and after a hand reached in.
///
/// The comparison works on small thumbnails: the ones the photo library
/// keeps (PhotoLibrary.thumbnailByAssetId, 160 px), read when a photo is
/// checked, and for a photo that became a meal also the one the app keeps
/// with that meal (MealsDao.mealThumb, made from the original when it was
/// saved). They are dropped right after: the comparison itself stores and
/// sends no picture, and nothing made from one. (On Android the library's
/// loader, Glide, may keep the small pictures it decoded in the app's
/// cache folder, as it does for every thumbnail the app shows.)
///
/// How. Each thumbnail is averaged into a grid of 48 cells on its long
/// side (and 24 and 12, for a coarse first look), lightly smoothed. The
/// other photo's grid is then laid over the grid of the photo being
/// checked as well as a second shot from the same spot can differ: moved
/// by up to [nearCopyMaxShift] of the frame, zoomed by up to
/// [nearCopyMaxZoom], turned by up to [nearCopyMaxTurnDegrees] (a wide
/// coarse search, then one parameter at a time while the match improves).
/// Each colour channel of the other photo is matched to the checked one's
/// by a gain and an offset (exposure, white balance). What is left is cut
/// into blocks of 4 × 4 cells, and the pair's [nearCopyScore] is the mean
/// colour difference of its worst block, scaled up when the photo being
/// checked is dim or flat ([nearCopyContrastFloor]). A second shot leaves
/// only noise and the edges' rounding in every block; a hand, another dish
/// or the leftovers leave one block or more far apart.
///
/// The threshold, [nearCopyMaxScore], comes from a corpus of generated
/// meal photos (test/support/near_copy_corpus.dart; the evidence is in
/// test/photo/near_print_test.dart).
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

/// The library thumbnail the comparison reads (the size the app already
/// asks for elsewhere: Photo Coverage, the meal thumbnails).
const int nearCopyThumbSize = 160;

/// The highest [nearCopyScore] of two near-copies: the worst 4 × 4-cell
/// block's mean colour difference, on 0–255 (scaled up when the photo
/// being checked is dim). On the corpus, whichever of the two photos was
/// checked, a second shot scored at most 8.1 and the closest other photo
/// (the same meal from a step to the side) 17.5, a hand reaching in 28.7.
/// In dim light (0.55 to 0.25 of the light) a second shot scored at most
/// 8.0, and the step to the side, with the step photo checked against the
/// first, 11.8 at 0.55 and 11.9 at 0.25: a near-copy in 1 pair of 16 at
/// each. The tables are in test/photo/near_print_test.dart; the limits
/// (that one, and a second shot at another exposure) in
/// docs/ARCHITECTURE.md.
const double nearCopyMaxScore = 12;

/// How far apart two near-copies may be framed: moved by this share of the
/// frame along either side, zoomed by this share, turned by this many
/// degrees. A second shot from the same spot stays inside; a step to the
/// side or a zoom does not.
const double nearCopyMaxShift = 0.08;
const double nearCopyMaxZoom = 0.10;
const double nearCopyMaxTurnDegrees = 3;

/// How much the two thumbnails' shapes may differ (a crop of a few
/// percent): beyond it, the photos are framed differently.
const double nearCopyMaxAspectChange = 0.10;

/// The contrast (the standard deviation of the luma, 0–255, of the
/// thumbnail of the photo being checked: [nearCopyScore]'s first) below
/// which the score is scaled up, by this over the contrast. A colour
/// difference counts for more in a dim or flat photo: at a third of the
/// light a hand reaching in, another dish or a second cup differ by a
/// third as much, and on the plain difference they fell under the
/// threshold (review, 2026-11-30: a dim dish swapped for a similar one was
/// a "near-copy" in 16 pairs of 16). The corpus's photos in daylight are
/// mostly above it, so their scores barely move; a second shot in dim
/// light differs from the first by little more than noise either way.
const double nearCopyContrastFloor = 45;

/// Cells on the long side of the finest grid, and of the coarser ones.
const List<int> _gridLongSides = [48, 24, 12];

/// The block the score is taken over, in finest-grid cells.
const int _block = 4;

/// The cells left out along the finest grid's edges, where a moved frame
/// shows what the other one does not.
const int _margin = 2;

/// A small RGB picture as floats: [w] × [h] cells, three values (0–255)
/// per cell, row by row, and its luma.
class _Grid {
  _Grid(this.w, this.h, this.rgb) : luma = Float64List(w * h) {
    for (var i = 0; i < w * h; i++) {
      luma[i] =
          0.299 * rgb[i * 3] + 0.587 * rgb[i * 3 + 1] + 0.114 * rgb[i * 3 + 2];
    }
  }
  final int w, h;
  final Float64List rgb;
  final Float64List luma;

  late final List<Float64List> channels = [
    for (var c = 0; c < 3; c++)
      Float64List.fromList([for (var i = 0; i < w * h; i++) rgb[i * 3 + c]]),
  ];
}

/// One photo's look: its grids, finest (smoothed) first.
class NearLook {
  NearLook._(this._grids, this.aspect, this.contrast);
  final List<_Grid> _grids;

  /// Width over height of the thumbnail it was made from.
  final double aspect;

  /// The standard deviation of the thumbnail's luma, 0–255: how much light
  /// and dark it shows ([nearCopyContrastFloor]).
  final double contrast;
}

/// The standard deviation of the luma of [rgb] (3 bytes a pixel).
double _lumaDeviation(Uint8List rgb) {
  final n = rgb.length ~/ 3;
  if (n == 0) return 0;
  var sum = 0.0, squares = 0.0;
  for (var i = 0; i < n; i++) {
    final l = 0.299 * rgb[i * 3] +
        0.587 * rgb[i * 3 + 1] +
        0.114 * rgb[i * 3 + 2];
    sum += l;
    squares += l * l;
  }
  final mean = sum / n;
  return math.sqrt(math.max(0, squares / n - mean * mean));
}

/// The look of a thumbnail's encoded bytes (JPEG or PNG, as the library
/// gives it), or null when they cannot be decoded or show too few pixels
/// to compare. Upright: an orientation tag is applied first.
NearLook? nearLookOf(Uint8List thumbnail) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(thumbnail);
  } catch (_) {
    decoded = null;
  }
  if (decoded == null) return null;
  var im = decoded;
  if (im.exif.imageIfd.hasOrientation && im.exif.imageIfd.orientation != 1) {
    im = img.bakeOrientation(im);
  }
  if (im.width < 24 || im.height < 24) return null;
  final rgb = im
      .convert(format: img.Format.uint8, numChannels: 3)
      .getBytes(order: img.ChannelOrder.rgb);
  final grids = <_Grid>[];
  for (final long in _gridLongSides) {
    final (w, h) = _gridSize(im.width, im.height, long);
    final g = _gridOf(rgb, im.width, im.height, w, h);
    grids.add(long == _gridLongSides.first ? _smooth(g) : g);
  }
  return NearLook._(grids, im.width / im.height, _lumaDeviation(rgb));
}

/// How far [b] is from [a] once laid over it (see the library doc): the
/// worst block's mean colour difference, 0–255, times
/// [nearCopyContrastFloor] over [a]'s contrast when that is lower (the
/// difference is measured in [a]'s light: [b] is matched to it). Null when
/// the two cannot be laid over each other: shapes too different, or no
/// match inside the bounds.
double? nearCopyScore(NearLook a, NearLook b) {
  final worst = _plainScore(a, b);
  if (worst == null) return null;
  final contrast = a.contrast;
  return contrast >= nearCopyContrastFloor
      ? worst
      : contrast <= 0
          ? double.infinity
          : worst * nearCopyContrastFloor / contrast;
}

/// [nearCopyScore] before the contrast scaling.
double? _plainScore(NearLook a, NearLook b) {
  if ((a.aspect / b.aspect - 1).abs() > nearCopyMaxAspectChange) return null;
  final ga = a._grids, gb = b._grids;
  if (ga.length != gb.length) return null;
  // The coarsest level: a wide search.
  var al = _best(ga.last, gb.last, _identity,
      scales: [for (final v in _steps(0.08, 0.02)) 1 + v],
      shifts: _steps(1.0, 0.25),
      margin: 1);
  if (al == null) return null;
  for (var level = ga.length - 2; level >= 0; level--) {
    final k = gb[level].w / gb[level + 1].w;
    al = _best(ga[level], gb[level],
        (sx: al!.sx, sy: al.sy, rot: al.rot, dx: al.dx * k, dy: al.dy * k),
        scales: const [0.99, 1.0, 1.01],
        shifts: _steps(0.5, 0.25),
        margin: level == 0 ? _margin : 1);
    if (al == null) return null;
  }
  final fine = _climb(ga.first, gb.first, al!);
  return _worstBlock(ga.first, gb.first, fine);
}

/// Whether [a] and [b] are near-copies by [nearCopyScore].
bool looksLikeNearCopy(NearLook a, NearLook b) {
  final score = nearCopyScore(a, b);
  return score != null && score <= nearCopyMaxScore;
}

/// [nearCopyScore] of the thumbnail [job].$1 against each of [job].$2
/// (null for one that cannot be compared). A top-level function of plain
/// data, so it can run on a worker isolate ([LibraryNearLooks]).
List<double?> nearCopyScores((Uint8List, List<Uint8List?>) job) {
  final (own, others) = job;
  final a = nearLookOf(own);
  return [
    for (final other in others)
      () {
        if (a == null || other == null) return null;
        final b = nearLookOf(other);
        return b == null ? null : nearCopyScore(a, b);
      }(),
  ];
}

/// A photo [NearLooks.compare] holds another against: its library asset
/// and, for one that became a meal, the thumbnail the app keeps with that
/// meal ([stored], MealsDao.mealThumb: made from its original when the
/// meal was saved). Either picture that looks like the other photo makes
/// it a near-copy. The stored one still answers when the library's is
/// gone or changed: the user deleted the first of two shots in Photos to
/// keep the better one, or cropped it, before the second was decided
/// (review, 2026-11-30: that second shot was logged as a second meal).
class NearOther {
  const NearOther(this.assetId, {this.stored});
  final String assetId;
  final Future<Uint8List?> Function()? stored;
}

/// Tells whether library photos look like one another (the pipeline's
/// NearCopyGuard). Production: [LibraryNearLooks].
abstract interface class NearLooks {
  /// For each of [others], whether that photo looks like [assetId]'s:
  /// true when one of its pictures does, false when one could be compared
  /// and none does, null when none could be. A picture cannot be compared
  /// when it is gone, unreadable or out of time, and when it is shaped or
  /// framed too differently from [assetId]'s to be laid over it
  /// ([nearCopyScore] null: shapes more than [nearCopyMaxAspectChange]
  /// apart, such as a portrait and a landscape photo, or no match inside
  /// the framing bounds, as for a flat picture with nothing to line up).
  /// The pipeline reads null as unknown, not "different": against a
  /// neighbour still waiting for its answer the photo waits (a first shot
  /// still being analyzed may have been cropped to another shape since),
  /// which costs only a delay: it is released unsent and unmarked, and
  /// decided again once that neighbour has its answer. Never throws.
  Future<List<bool?>> compare(String assetId, List<NearOther> others);
}

/// [NearLooks] over the photo library's thumbnails and the meals' stored
/// ones: each read once per call, given at most [readLimit] and all of
/// them together at most [totalLimit] (eight neighbours whose reads each
/// stalled took longer than an iPhone background run lasts), and compared
/// on a worker isolate, so a photo with eight neighbours holds no frame of
/// the app's screen. The meals' stored thumbnails are read right after the
/// photo's own, before the other library thumbnails: they come from the
/// app's database, so library reads that stall (a thumbnail iOS fetches
/// from iCloud) cannot use up their time.
class LibraryNearLooks implements NearLooks {
  LibraryNearLooks(this._thumbnail,
      {this.readLimit = const Duration(seconds: 3),
      this.totalLimit = const Duration(seconds: 4),
      Future<List<double?>> Function((Uint8List, List<Uint8List?>) job)?
          scorer,
      Stopwatch Function()? stopwatch})
      : _scorer = scorer ?? ((job) => compute(nearCopyScores, job)),
        _stopwatch = stopwatch ?? Stopwatch.new;

  /// The library's thumbnail of an asset ([nearCopyThumbSize]); null when
  /// it is gone or cannot be read.
  final Future<Uint8List?> Function(String assetId) _thumbnail;
  final Future<List<double?>> Function((Uint8List, List<Uint8List?>) job)
      _scorer;
  final Duration readLimit;
  final Duration totalLimit;

  /// The clock [totalLimit] is measured on, a new one for each [compare]
  /// (a test hands in one it moves itself).
  final Stopwatch Function() _stopwatch;

  /// [read]'s picture, or null when it fails or takes longer than
  /// [readLimit] or what is left of [totalLimit] ([clock]). Less than a
  /// millisecond left is none, and [read] is not called: a VM timer counts
  /// whole milliseconds, so the timeout of the read before can fire up to
  /// one before [totalLimit] is used up, and what it leaves must start no
  /// other read (CI, 2026-12-12).
  Future<Uint8List?> _read(
      Future<Uint8List?> Function() read, Stopwatch clock) async {
    final left = totalLimit - clock.elapsed;
    if (left < const Duration(milliseconds: 1)) return null;
    try {
      return await read()
          .then<Uint8List?>((t) => t)
          .timeout(left < readLimit ? left : readLimit, onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<bool?>> compare(String assetId, List<NearOther> others) async {
    final none = List<bool?>.filled(others.length, null);
    if (others.isEmpty) return none;
    try {
      final clock = _stopwatch()..start();
      final own = await _read(() => _thumbnail(assetId), clock);
      if (own == null) return none;
      // The meals' stored thumbnails first: read last, after library reads
      // that had stalled, they could find the time used up (review,
      // 2026-11-30), and the first of two shots deleted from Photos no
      // longer answered.
      final stored = <Uint8List?>[];
      for (final other in others) {
        final read = other.stored;
        stored.add(read == null ? null : await _read(read, clock));
      }
      // Every picture of every other photo, in order, and whose it is.
      final pictures = <Uint8List?>[];
      final of = <int>[];
      for (var i = 0; i < others.length; i++) {
        pictures.add(await _read(() => _thumbnail(others[i].assetId), clock));
        of.add(i);
        if (others[i].stored != null) {
          pictures.add(stored[i]);
          of.add(i);
        }
      }
      final scores = await _scorer((own, pictures));
      if (scores.length != pictures.length) return none;
      final out = List<bool?>.filled(others.length, null);
      for (var k = 0; k < scores.length; k++) {
        final s = scores[k];
        if (s == null) continue;
        out[of[k]] = (out[of[k]] ?? false) || s <= nearCopyMaxScore;
      }
      return out;
    } catch (_) {
      return none;
    }
  }
}

// ------------------------------------------------------------- the grids

/// The grid of a picture [width] × [height] with [long] cells on its long
/// side.
(int, int) _gridSize(int width, int height, int long) => width >= height
    ? (long, math.max(1, (long * height / width).round()))
    : (math.max(1, (long * width / height).round()), long);

/// For each of [n] output cells over [size] input pixels: the input pixels
/// it covers and how much of each (an exact box filter).
List<List<(int, double)>> _boxWeights(int size, int n) {
  final out = <List<(int, double)>>[];
  final step = size / n;
  for (var i = 0; i < n; i++) {
    final a = i * step, b = (i + 1) * step;
    final cell = <(int, double)>[];
    for (var p = a.floor(); p < b.ceil() && p < size; p++) {
      final w = math.min(b, p + 1.0) - math.max(a, p.toDouble());
      if (w > 1e-9) cell.add((p, w / step));
    }
    out.add(cell);
  }
  return out;
}

/// [rgb] ([width] × [height], 3 bytes a pixel) box-filtered into [w] × [h].
_Grid _gridOf(Uint8List rgb, int width, int height, int w, int h) {
  final wx = _boxWeights(width, w), wy = _boxWeights(height, h);
  final rows = Float64List(height * w * 3);
  for (var y = 0; y < height; y++) {
    for (var cx = 0; cx < w; cx++) {
      var r = 0.0, g = 0.0, b = 0.0;
      for (final (x, k) in wx[cx]) {
        final i = (y * width + x) * 3;
        r += rgb[i] * k;
        g += rgb[i + 1] * k;
        b += rgb[i + 2] * k;
      }
      final o = (y * w + cx) * 3;
      rows[o] = r;
      rows[o + 1] = g;
      rows[o + 2] = b;
    }
  }
  final out = Float64List(w * h * 3);
  for (var cy = 0; cy < h; cy++) {
    for (var cx = 0; cx < w; cx++) {
      var r = 0.0, g = 0.0, b = 0.0;
      for (final (y, k) in wy[cy]) {
        final i = (y * w + cx) * 3;
        r += rows[i] * k;
        g += rows[i + 1] * k;
        b += rows[i + 2] * k;
      }
      final o = (cy * w + cx) * 3;
      out[o] = r;
      out[o + 1] = g;
      out[o + 2] = b;
    }
  }
  return _Grid(w, h, out);
}

/// [g] smoothed by a [1 2 1] / 4 filter along each axis (the border
/// repeated): what is left of a sharp edge after a fraction-of-a-cell move
/// no longer reads as a change.
_Grid _smooth(_Grid g) {
  final w = g.w, h = g.h;
  final tmp = Float64List(w * h * 3), out = Float64List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final l = x > 0 ? x - 1 : x, r = x < w - 1 ? x + 1 : x;
      for (var c = 0; c < 3; c++) {
        tmp[(y * w + x) * 3 + c] = (g.rgb[(y * w + l) * 3 + c] +
                2 * g.rgb[(y * w + x) * 3 + c] +
                g.rgb[(y * w + r) * 3 + c]) /
            4;
      }
    }
  }
  for (var y = 0; y < h; y++) {
    final u = y > 0 ? y - 1 : y, d = y < h - 1 ? y + 1 : y;
    for (var x = 0; x < w; x++) {
      for (var c = 0; c < 3; c++) {
        out[(y * w + x) * 3 + c] = (tmp[(u * w + x) * 3 + c] +
                2 * tmp[(y * w + x) * 3 + c] +
                tmp[(d * w + x) * 3 + c]) /
            4;
      }
    }
  }
  return _Grid(w, h, out);
}

// ------------------------------------------------------------- alignment

/// How [b] is laid over [a]: its scale along each axis (beyond the ratio
/// of the two grids), its turn in radians and its shift in [b]'s cells,
/// all about the centres.
typedef _Alignment = ({double sx, double sy, double rot, double dx, double dy});

const _Alignment _identity = (sx: 1, sy: 1, rot: 0, dx: 0, dy: 0);
const double _degree = math.pi / 180;

List<double> _steps(double half, double step) => [
      for (var v = -half; v <= half + 1e-9; v += step) v,
    ];

/// Whether [al] is a framing a second shot from the same spot can have
/// ([nearCopyMaxShift], [nearCopyMaxZoom], [nearCopyMaxTurnDegrees]).
bool _inBounds(_Alignment al, _Grid b) =>
    (al.sx - 1).abs() <= nearCopyMaxZoom &&
    (al.sy - 1).abs() <= nearCopyMaxZoom &&
    (al.sx / al.sy - 1).abs() <= nearCopyMaxAspectChange &&
    al.rot.abs() <= nearCopyMaxTurnDegrees * _degree &&
    al.dx.abs() <= nearCopyMaxShift * b.w &&
    al.dy.abs() <= nearCopyMaxShift * b.h;

double _sample(Float64List v, int w, int h, double x, double y) {
  final x0 = x.floor(), y0 = y.floor();
  final fx = x - x0, fy = y - y0;
  final x1 = x0 + 1 < w ? x0 + 1 : x0, y1 = y0 + 1 < h ? y0 + 1 : y0;
  final a = v[y0 * w + x0], b = v[y0 * w + x1];
  final c = v[y1 * w + x0], d = v[y1 * w + x1];
  return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy;
}

/// Calls [visit] with each of [a]'s cells at least [margin] from its edge
/// and where it falls in [b] under [al] (xb null: outside [b]).
void _overlay(_Grid a, _Grid b, _Alignment al, int margin,
    void Function(int cell, double? xb, double yb) visit) {
  final cxA = (a.w - 1) / 2, cyA = (a.h - 1) / 2;
  final cxB = (b.w - 1) / 2, cyB = (b.h - 1) / 2;
  final kx = b.w / a.w * al.sx, ky = b.h / a.h * al.sy;
  final c = math.cos(al.rot), s = math.sin(al.rot);
  for (var y = margin; y < a.h - margin; y++) {
    final ry = y - cyA;
    for (var x = margin; x < a.w - margin; x++) {
      final rx = x - cxA;
      final xb = cxB + (rx * c - ry * s) * kx + al.dx;
      final yb = cyB + (rx * s + ry * c) * ky + al.dy;
      if (xb < 0 || yb < 0 || xb > b.w - 1 || yb > b.h - 1) {
        visit(y * a.w + x, null, 0);
      } else {
        visit(y * a.w + x, xb, yb);
      }
    }
  }
}

/// Normalized cross-correlation of [a]'s luma with [b]'s under [al]; null
/// when under half of the compared cells fall inside [b]. The search's
/// inner loop: [_overlay] written out, with no call per cell.
double? _ncc(_Grid a, _Grid b, _Alignment al, int margin) {
  var n = 0, total = 0;
  var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0;
  final cxA = (a.w - 1) / 2, cyA = (a.h - 1) / 2;
  final cxB = (b.w - 1) / 2, cyB = (b.h - 1) / 2;
  final kx = b.w / a.w * al.sx, ky = b.h / a.h * al.sy;
  final c = math.cos(al.rot), s = math.sin(al.rot);
  final la = a.luma, lb = b.luma;
  final bw = b.w, bh = b.h, maxX = bw - 1.0, maxY = bh - 1.0;
  for (var y = margin; y < a.h - margin; y++) {
    final ry = y - cyA;
    for (var x = margin; x < a.w - margin; x++) {
      total++;
      final rx = x - cxA;
      final xb = cxB + (rx * c - ry * s) * kx + al.dx;
      final yb = cyB + (rx * s + ry * c) * ky + al.dy;
      if (xb < 0 || yb < 0 || xb > maxX || yb > maxY) continue;
      final x0 = xb.floor(), y0 = yb.floor();
      final fx = xb - x0, fy = yb - y0;
      final x1 = x0 + 1 < bw ? x0 + 1 : x0, y1 = y0 + 1 < bh ? y0 + 1 : y0;
      final vb = (lb[y0 * bw + x0] * (1 - fx) + lb[y0 * bw + x1] * fx) *
              (1 - fy) +
          (lb[y1 * bw + x0] * (1 - fx) + lb[y1 * bw + x1] * fx) * fy;
      final va = la[y * a.w + x];
      n++;
      sa += va;
      sb += vb;
      saa += va * va;
      sbb += vb * vb;
      sab += va * vb;
    }
  }
  if (n * 2 < total || n < 16) return null;
  final ma = sa / n, mb = sb / n;
  final va = saa / n - ma * ma, vb = sbb / n - mb * mb;
  if (va <= 1e-6 || vb <= 1e-6) return null;
  return (sab / n - ma * mb) / math.sqrt(va * vb);
}

/// The best in-bounds alignment around [around] varied by [scales] (each
/// axis), [turns] and [shifts] (each axis, in [b]'s cells), by [_ncc].
_Alignment? _best(_Grid a, _Grid b, _Alignment around,
    {List<double> scales = const [1],
    List<double> turns = const [0],
    required List<double> shifts,
    required int margin}) {
  _Alignment? best;
  var bestScore = -2.0;
  for (final sx in scales) {
    for (final sy in scales) {
      for (final t in turns) {
        for (final dx in shifts) {
          for (final dy in shifts) {
            final al = (
              sx: around.sx * sx,
              sy: around.sy * sy,
              rot: around.rot + t,
              dx: around.dx + dx,
              dy: around.dy + dy
            );
            if (!_inBounds(al, b)) continue;
            final s = _ncc(a, b, al, margin);
            if (s != null && s > bestScore) {
              bestScore = s;
              best = al;
            }
          }
        }
      }
    }
  }
  return best;
}

/// [al] improved one parameter at a time while [_ncc] rises and the
/// framing stays in bounds, the steps halved whenever none does.
_Alignment _climb(_Grid a, _Grid b, _Alignment al) {
  var best = al;
  var bestScore = _ncc(a, b, al, _margin) ?? -2.0;
  final steps = [0.01, 0.01, 0.5 * _degree, 0.25, 0.25];
  const floor = [0.001, 0.001, 0.05 * _degree, 0.02, 0.02];
  for (var round = 0; round < 80; round++) {
    var moved = false;
    for (var i = 0; i < 5; i++) {
      for (final sign in const [1.0, -1.0]) {
        final d = steps[i] * sign;
        final c = (
          sx: best.sx + (i == 0 ? d : 0),
          sy: best.sy + (i == 1 ? d : 0),
          rot: best.rot + (i == 2 ? d : 0),
          dx: best.dx + (i == 3 ? d : 0),
          dy: best.dy + (i == 4 ? d : 0)
        );
        if (!_inBounds(c, b)) continue;
        final s = _ncc(a, b, c, _margin);
        if (s != null && s > bestScore + 1e-9) {
          best = c;
          bestScore = s;
          moved = true;
        }
      }
    }
    if (!moved) {
      var done = true;
      for (var i = 0; i < 5; i++) {
        steps[i] /= 2;
        if (steps[i] >= floor[i]) done = false;
      }
      if (done) break;
    }
  }
  return best;
}

/// The mean colour difference of the worst [_block] × [_block] block of
/// [a]'s cells once [b] is laid over it by [al], each channel of [b]
/// matched to [a]'s by a gain (within 0.7–1.4) and an offset. Null when
/// no cell of [a] falls inside [b].
double? _worstBlock(_Grid a, _Grid b, _Alignment al) {
  final cells = <int>[];
  final bv = <List<double>>[[], [], []];
  _overlay(a, b, al, _margin, (cell, xb, yb) {
    if (xb == null) return;
    cells.add(cell);
    for (var c = 0; c < 3; c++) {
      bv[c].add(_sample(b.channels[c], b.w, b.h, xb, yb));
    }
  });
  final n = cells.length;
  if (n == 0) return null;
  final resid = List<double>.filled(n, 0);
  for (var c = 0; c < 3; c++) {
    var sa = 0.0, sb = 0.0, sab = 0.0, sbb = 0.0;
    for (var i = 0; i < n; i++) {
      final va = a.rgb[cells[i] * 3 + c], vb = bv[c][i];
      sa += va;
      sb += vb;
      sab += va * vb;
      sbb += vb * vb;
    }
    final varB = sbb / n - (sb / n) * (sb / n);
    final gain = varB <= 1e-6 ? 1.0 : (sab / n - (sa / n) * (sb / n)) / varB;
    final g = gain.clamp(0.7, 1.4);
    final off = sa / n - g * sb / n;
    for (var i = 0; i < n; i++) {
      final d = a.rgb[cells[i] * 3 + c] - (g * bv[c][i] + off);
      resid[i] += d * d;
    }
  }
  final blocks = <int, (double, int)>{};
  for (var i = 0; i < n; i++) {
    final x = cells[i] % a.w, y = cells[i] ~/ a.w;
    final key = (y - _margin) ~/ _block * 1000 + (x - _margin) ~/ _block;
    final (s, m) = blocks[key] ?? (0.0, 0);
    blocks[key] = (s + math.sqrt(resid[i] / 3), m + 1);
  }
  var worst = 0.0;
  for (final (s, m) in blocks.values) {
    // A block mostly outside the overlap says too little to count.
    if (m * 2 < _block * _block) continue;
    final mean = s / m;
    if (mean > worst) worst = mean;
  }
  return worst;
}

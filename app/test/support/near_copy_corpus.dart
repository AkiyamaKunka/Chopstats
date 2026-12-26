/// A small corpus of generated "meal photos" for the near-copy print
/// (services/photo/near_print.dart): one scene drawn from a seed, and the
/// ways a second photo of it can differ.
///
/// No real photo is in the repository (docs/PRIVACY.md: nothing of a
/// user's photo is ever kept or described), so the corpus draws its own:
/// a wooden table with its grain, a plate with a rim and a shadow, food on
/// it with a texture of its own, a cup, chopsticks, light falling off to
/// one corner and sensor noise. Each scene is drawn on a canvas larger than
/// the frame, so a "camera" moved a few pixels still sees real content at
/// its edges.
///
/// Duplicates (a second shot seconds later from the same spot, or the same
/// picture again): re-encoded at another JPEG quality, resized, cropped a
/// few percent, slightly brighter or darker, shifted a few pixels, turned
/// a degree, other sensor noise, a warmer white balance, a softer focus,
/// and all of that at once.
///
/// Not duplicates: another meal on another table, the same table and plate
/// with another dish, a hand reaching in, the leftovers of the same meal,
/// an empty plate, and the same meal from another angle.
///
/// Each of them also in dim light ([dimLights], [CorpusShot.inLight]): the
/// first photo and the other one both taken at a fraction of the light, as
/// in a dim room (review, 2026-11-30: on the plain colour difference a hand
/// reaching in fell under the threshold at a third of the light).
///
/// Each photo reaches the print the way the phone hands it over: the
/// camera's JPEG, made into the library's small thumbnail (an aspect fit
/// into 160 px, as iOS gives it, or 160 px on the short side, as Android's
/// loader does) and encoded as JPEG again.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The frame a "camera" takes of a scene, and the canvas it is cut from.
const int corpusFrameW = 400;
const int corpusFrameH = 300;
const int _canvasW = 440;
const int _canvasH = 330;
const int _frameX = 20;
const int _frameY = 15;

/// Pixel sizes below were set for an 800 × 600 frame; this scales them.
const double _px = corpusFrameW / 800;

/// One food on the plate: where (relative to the plate's centre, in plate
/// radii), how big, its colour and its texture's seed.
class _Food {
  _Food(this.dx, this.dy, this.rx, this.ry, this.color, this.seed);
  final double dx, dy, rx, ry;
  final (int, int, int) color;
  final int seed;

  _Food scaled(double s, {double towardsCentre = 0}) => _Food(
      dx * (1 - towardsCentre), dy * (1 - towardsCentre), rx * s, ry * s,
      color, seed);
}

const List<(int, int, int)> _foodColors = [
  (236, 232, 218), // rice
  (64, 138, 52), // greens
  (142, 72, 40), // braised meat
  (246, 206, 70), // egg
  (196, 46, 34), // tomato
  (218, 186, 118), // noodles
  (110, 60, 30), // sauce-dark
  (250, 160, 60), // carrot
  (90, 110, 40), // seaweed
];

const List<(int, int, int)> _woods = [
  (150, 104, 66),
  (122, 84, 52),
  (176, 132, 88),
  (96, 70, 48),
  (190, 170, 140), // light grey-beige table
];

/// A scene: everything that does not change between two shots of it.
class CorpusScene {
  /// [step]: the camera a step to the side, in canvas pixels. Things nearer
  /// the camera move further across the frame than the table under them
  /// (parallax): the plate by [step], the cup by 1.7 × [step].
  CorpusScene(int seed, {int? foodSeed, double step = 0})
      : this._(seed, foodSeed ?? seed, step);

  CorpusScene._(this.seed, this.foodSeed, this.step) {
    final r = math.Random(seed);
    wood = _woods[r.nextInt(_woods.length)];
    grainFreq = 0.02 + r.nextDouble() * 0.05;
    grainPhase = r.nextDouble() * math.pi * 2 + step * 0.002;
    plateX = _canvasW * (0.42 + r.nextDouble() * 0.16) + step;
    plateY = _canvasH * (0.44 + r.nextDouble() * 0.12) + step * 0.2;
    plateR = _canvasH * (0.27 + r.nextDouble() * 0.06);
    plateTint = 236 + r.nextInt(16);
    cupX = (r.nextBool() ? _canvasW * 0.16 : _canvasW * 0.84) + step * 1.7;
    cupY = _canvasH * (0.2 + r.nextDouble() * 0.15);
    cupR = _canvasH * (0.08 + r.nextDouble() * 0.03);
    cupColor = [(40, 60, 120), (200, 200, 205), (150, 40, 40), (30, 30, 30)]
        [r.nextInt(4)];
    stickAngle = -0.4 + r.nextDouble() * 0.8;
    lightX = r.nextDouble();
    lightY = r.nextDouble() * 0.5;
    _foods = _foodsFor(foodSeed);
  }

  final int seed;
  final int foodSeed;
  final double step;
  late final (int, int, int) wood;
  late final double grainFreq, grainPhase;
  late final double plateX, plateY, plateR;
  late final int plateTint;
  late final double cupX, cupY, cupR;
  late final (int, int, int) cupColor;
  late final double stickAngle;
  late final double lightX, lightY;
  late final List<_Food> _foods;

  static List<_Food> _foodsFor(int seed) {
    final r = math.Random(seed * 7919 + 13);
    final n = 3 + r.nextInt(3);
    final out = <_Food>[];
    for (var i = 0; i < n; i++) {
      final angle = (i / n) * math.pi * 2 + r.nextDouble() * 0.6;
      final dist = n == 1 ? 0.0 : 0.30 + r.nextDouble() * 0.18;
      out.add(_Food(
          math.cos(angle) * dist,
          math.sin(angle) * dist,
          0.22 + r.nextDouble() * 0.14,
          0.18 + r.nextDouble() * 0.14,
          _foodColors[r.nextInt(_foodColors.length)],
          r.nextInt(1 << 30)));
    }
    return out;
  }
}

/// What is drawn on top of a scene for one shot.
enum CorpusExtra { none, hand, chopsticksHand, leftovers, emptyPlate }

final Map<(int, int, double, CorpusExtra), img.Image> _canvases = {};

/// [scene] drawn on the full canvas, with [extra] (drawn once, then kept:
/// a copy is cut from it for each shot). No sensor noise: each shot adds
/// its own ([cameraJpeg]), as a sensor does.
img.Image renderCanvas(CorpusScene scene,
        {CorpusExtra extra = CorpusExtra.none}) =>
    _canvases.putIfAbsent((scene.seed, scene.foodSeed, scene.step, extra),
        () => _draw(scene, extra));

img.Image _draw(CorpusScene scene, CorpusExtra extra) {
  final im = img.Image(width: _canvasW, height: _canvasH);
  // The table and its grain, and the light falling off from one corner.
  final (wr, wg, wb) = scene.wood;
  final lx = scene.lightX * _canvasW, ly = scene.lightY * _canvasH;
  final diag = math.sqrt(_canvasW * _canvasW + _canvasH * _canvasH);
  for (var y = 0; y < _canvasH; y++) {
    // The grain and knots in 800 × 600 frame units, so they look the same
    // at any corpus size.
    final yy = y / _px;
    final grain = math.sin(yy * scene.grainFreq + scene.grainPhase) * 0.08 +
        math.sin(yy * scene.grainFreq * 3.7 + 1.3) * 0.04;
    for (var x = 0; x < _canvasW; x++) {
      final knot = math.sin((x / _px + yy * 0.3) * 0.011) * 0.03;
      final d = math.sqrt((x - lx) * (x - lx) + (y - ly) * (y - ly)) / diag;
      final light = 1.12 - d * 0.45;
      final f = (1 + grain + knot) * light;
      im.setPixelRgb(x, y, _c(wr * f), _c(wg * f), _c(wb * f));
    }
  }
  // The cup.
  final (cr, cg, cb) = scene.cupColor;
  img.fillCircle(im,
      x: scene.cupX.round() + (6 * _px).round(),
      y: scene.cupY.round() + (8 * _px).round(),
      radius: scene.cupR.round(),
      color: img.ColorRgb8(_c(wr * 0.6), _c(wg * 0.6), _c(wb * 0.6)));
  img.fillCircle(im,
      x: scene.cupX.round(),
      y: scene.cupY.round(),
      radius: scene.cupR.round(),
      color: img.ColorRgb8(cr, cg, cb));
  img.fillCircle(im,
      x: scene.cupX.round(),
      y: scene.cupY.round(),
      radius: (scene.cupR * 0.78).round(),
      color: img.ColorRgb8(70, 40, 20)); // tea
  // The plate: its shadow, rim and well.
  final px = scene.plateX.round(), py = scene.plateY.round();
  final pr = scene.plateR.round();
  img.fillCircle(im,
      x: px + (10 * _px).round(),
      y: py + (14 * _px).round(),
      radius: pr,
      color: img.ColorRgb8(_c(wr * 0.55), _c(wg * 0.55), _c(wb * 0.55)));
  final t = scene.plateTint;
  img.fillCircle(im, x: px, y: py, radius: pr, color: img.ColorRgb8(t, t, t - 6));
  img.fillCircle(im,
      x: px,
      y: py,
      radius: (pr * 0.8).round(),
      color: img.ColorRgb8(t - 14, t - 14, t - 20));
  // The food (or what is left of it).
  final foods = switch (extra) {
    CorpusExtra.emptyPlate => const <_Food>[],
    CorpusExtra.leftovers => [
        for (final f in scene._foods) f.scaled(0.38, towardsCentre: 0.2),
      ],
    _ => scene._foods,
  };
  for (final f in foods) {
    _drawFood(im, f, px, py, pr);
  }
  if (extra == CorpusExtra.leftovers) {
    // Sauce smears where the food was.
    final r = math.Random(scene.foodSeed + 99);
    for (var i = 0; i < 4; i++) {
      final a = r.nextDouble() * math.pi * 2;
      final d = r.nextDouble() * 0.55 * pr;
      _ellipse(im, px + math.cos(a) * d, py + math.sin(a) * d,
          pr * (0.12 + r.nextDouble() * 0.1), pr * 0.04, a,
          img.ColorRgb8(150, 100, 60));
    }
  }
  // The chopsticks, laid beside the plate.
  final sx = px + pr * 1.15, sy = py - pr * 0.5;
  for (final off in [0.0, 14.0 * _px]) {
    img.drawLine(im,
        x1: (sx + off).round(),
        y1: sy.round(),
        x2: (sx + off + math.sin(scene.stickAngle) * pr * 1.6).round(),
        y2: (sy + math.cos(scene.stickAngle) * pr * 1.6).round(),
        color: img.ColorRgb8(60, 34, 20),
        thickness: 7 * _px);
  }
  if (extra == CorpusExtra.hand) _drawHand(im, 0.80, 0.78, 1.0);
  if (extra == CorpusExtra.chopsticksHand) {
    _drawHand(im, 0.62, 0.30, 0.85);
    img.drawLine(im,
        x1: (_canvasW * 0.58).round(),
        y1: (_canvasH * 0.36).round(),
        x2: px,
        y2: py,
        color: img.ColorRgb8(60, 34, 20),
        thickness: 8 * _px);
  }
  return im;
}

int _c(num v) => v.round().clamp(0, 255);

void _drawFood(img.Image im, _Food f, int px, int py, int pr) {
  final cx = px + f.dx * pr, cy = py + f.dy * pr;
  final rx = f.rx * pr, ry = f.ry * pr;
  final (r, g, b) = f.color;
  _ellipse(im, cx, cy, rx, ry, 0, img.ColorRgb8(r, g, b));
  // Texture: grains, leaves, glaze.
  final rnd = math.Random(f.seed);
  final dots = (rx * ry / (30 * _px * _px)).round();
  for (var i = 0; i < dots; i++) {
    final a = rnd.nextDouble() * math.pi * 2;
    final d = math.sqrt(rnd.nextDouble());
    final x = cx + math.cos(a) * d * rx * 0.92;
    final y = cy + math.sin(a) * d * ry * 0.92;
    final s = 0.7 + rnd.nextDouble() * 0.55;
    img.fillCircle(im,
        x: x.round(),
        y: y.round(),
        radius: ((1 + rnd.nextInt(3)) * _px).ceil(),
        color: img.ColorRgb8(_c(r * s), _c(g * s), _c(b * s)));
  }
}

void _ellipse(img.Image im, double cx, double cy, double rx, double ry,
    double angle, img.Color color) {
  const n = 36;
  final ca = math.cos(angle), sa = math.sin(angle);
  img.fillPolygon(im, color: color, vertices: [
    for (var i = 0; i < n; i++)
      () {
        final t = i / n * math.pi * 2;
        final x = math.cos(t) * rx, y = math.sin(t) * ry;
        return img.Point(cx + x * ca - y * sa, cy + x * sa + y * ca);
      }(),
  ]);
}

/// A hand and forearm reaching in towards ([fx], [fy]) of the canvas.
void _drawHand(img.Image im, double fx, double fy, double scale) {
  final skin = img.ColorRgb8(222, 170, 138);
  final shade = img.ColorRgb8(196, 142, 112);
  final hx = _canvasW * fx, hy = _canvasH * fy;
  final s = _canvasH * scale;
  // The forearm, from the bottom right edge.
  img.fillPolygon(im, color: shade, vertices: [
    img.Point(hx + s * 0.05, hy + s * 0.02),
    img.Point(hx + s * 0.16, hy - s * 0.04),
    img.Point(_canvasW + 20 * _px, _canvasH + 20 * _px),
    img.Point(_canvasW - s * 0.05, _canvasH + 20 * _px),
  ]);
  _ellipse(im, hx, hy, s * 0.13, s * 0.095, -0.5, skin); // palm
  for (var i = 0; i < 4; i++) {
    final a = -2.3 + i * 0.32;
    _ellipse(im, hx + math.cos(a) * s * 0.17, hy + math.sin(a) * s * 0.14,
        s * 0.075, s * 0.024, a, skin); // fingers
  }
  _ellipse(im, hx - s * 0.03, hy + s * 0.1, s * 0.07, s * 0.025, 0.4, skin);
}

/// How a second photo of a scene differs from the first.
class CorpusShot {
  const CorpusShot(this.name,
      {this.dx = 0,
      this.dy = 0,
      this.crop = 0,
      this.cropLeft = 0,
      this.scale = 1,
      this.brightness = 1,
      this.warm = 0,
      this.rotate = 0,
      this.blur = 0,
      this.quality = 92,
      this.reencode,
      this.noiseSeed = 1,
      this.zoom = 1});
  final String name;

  /// Camera moved by this many frame pixels.
  final int dx, dy;

  /// Cropped by this share of the frame on every side, then resized back.
  final double crop;

  /// Cropped by this share on the left side only, then resized back.
  final double cropLeft;

  /// The camera's photo resized to this share of its size.
  final double scale;
  final double brightness;

  /// White balance: red up and blue down by this share.
  final double warm;

  /// Turned by this many degrees.
  final double rotate;

  /// Softer focus: a blur of this radius on the full frame.
  final int blur;

  /// The camera's JPEG quality, and a second encode at [reencode].
  final int quality;
  final int? reencode;
  final int noiseSeed;

  /// The camera closer by this factor (another framing of the scene).
  final double zoom;

  /// The same shot at [light] of the corpus's light: every value scaled
  /// before the sensor's noise is added, as a dim room gives it.
  CorpusShot inLight(double light) => light == 1
      ? this
      : CorpusShot('$name, at $light of the light',
          dx: dx,
          dy: dy,
          crop: crop,
          cropLeft: cropLeft,
          scale: scale,
          brightness: brightness * light,
          warm: warm,
          rotate: rotate,
          blur: blur,
          quality: quality,
          reencode: reencode,
          noiseSeed: noiseSeed,
          zoom: zoom);
}

/// The dim rooms the corpus is also taken in: 0.55, 0.4 and a quarter of
/// the light (the first photo's contrast falls from about 54 to 29, 21 and
/// 14). Where the plain colour difference failed (at 0.55 only for the
/// step to the side, in 2 pairs of 16), and where, with the step photo
/// checked against the first, the step to the side still scores under the
/// threshold in 1 pair of 16 at 0.55 and at a quarter of the light
/// (test/photo/near_print_test.dart).
const List<double> dimLights = [0.55, 0.4, 0.25];

final Map<(int, int, double, CorpusExtra, double), img.Image> _turnedCanvases =
    {};

/// [renderCanvas] turned by [degrees], made once and kept: a shot is taken at
/// each light.
img.Image _turned(CorpusScene scene, CorpusExtra extra, double degrees) {
  final canvas = renderCanvas(scene, extra: extra);
  if (degrees == 0) return canvas;
  return _turnedCanvases.putIfAbsent(
      (scene.seed, scene.foodSeed, scene.step, extra, degrees), () {
    final turned = img.copyRotate(canvas,
        angle: degrees, interpolation: img.Interpolation.linear);
    // copyRotate grows the canvas: cut the original size from its centre.
    return img.copyCrop(turned,
        x: (turned.width - _canvasW) ~/ 2,
        y: (turned.height - _canvasH) ~/ 2,
        width: _canvasW,
        height: _canvasH);
  });
}

/// The noise of a sensor by its seed, for each channel of each pixel of a
/// frame in turn: what img.noise (gaussian, sigma 3) draws from a Random of
/// that seed. Drawn once, as it took half of the time a photo takes, and few
/// seeds are used.
final Map<int, Float64List> _noises = {};

Float64List _noiseOf(int seed) => _noises.putIfAbsent(seed, () {
      final random = math.Random(seed);
      final noise = Float64List(corpusFrameW * corpusFrameH * 3);
      for (var i = 0; i < noise.length; i++) {
        double x, w;
        do {
          final y = 2.0 * random.nextDouble() - 1.0;
          x = 2.0 * random.nextDouble() - 1.0;
          w = x * x + y * y;
        } while (w <= 0.0 || w >= 1.0);
        noise[i] = 3 * (x * math.sqrt((-2.0 * math.log(w)) / w));
      }
      return noise;
    });

/// Adds [_noiseOf] [seed] to [frame], which is the caller's own.
void _addNoise(img.Image frame, int seed) {
  final noise = _noiseOf(seed);
  final bytes = frame.toUint8List();
  assert(bytes.length == frame.width * frame.height * 3);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = (bytes[i] + noise[i]).clamp(0, 255).toInt();
  }
}

/// The photo [shot] of [scene] (with [extra]) as the camera's JPEG bytes.
Uint8List cameraJpeg(CorpusScene scene, CorpusShot shot,
    {CorpusExtra extra = CorpusExtra.none}) {
  final canvas = _turned(scene, extra, shot.rotate);
  final zw = (corpusFrameW / shot.zoom).round();
  final zh = (corpusFrameH / shot.zoom).round();
  var frame = img.copyCrop(canvas,
      x: _frameX + shot.dx + (corpusFrameW - zw) ~/ 2,
      y: _frameY + shot.dy + (corpusFrameH - zh) ~/ 2,
      width: zw,
      height: zh);
  if (zw != corpusFrameW) {
    frame = img.copyResize(frame,
        width: corpusFrameW,
        height: corpusFrameH,
        interpolation: img.Interpolation.linear);
  }
  if (shot.crop > 0 || shot.cropLeft > 0) {
    // A crop keeps its own shape: the library fits its thumbnail.
    final cx = (corpusFrameW * (shot.crop + shot.cropLeft)).round();
    final cy = (corpusFrameH * shot.crop).round();
    final cw = corpusFrameW - cx - (corpusFrameW * shot.crop).round();
    frame = img.copyCrop(frame,
        x: cx, y: cy, width: cw, height: corpusFrameH - 2 * cy);
  }
  if (shot.blur > 0) frame = img.gaussianBlur(frame, radius: shot.blur);
  if (shot.brightness != 1 || shot.warm != 0) {
    final b = shot.brightness;
    for (final p in frame) {
      p
        ..r = _c(p.r * b * (1 + shot.warm))
        ..g = _c(p.g * b)
        ..b = _c(p.b * b * (1 - shot.warm));
    }
  }
  // The sensor's noise: its own for each shot that has its own seed.
  _addNoise(frame, shot.noiseSeed);
  if (shot.scale != 1) {
    frame = img.copyResize(frame,
        width: (frame.width * shot.scale).round(),
        height: (frame.height * shot.scale).round(),
        interpolation: img.Interpolation.average);
  }
  var bytes = img.encodeJpg(frame, quality: shot.quality);
  final again = shot.reencode;
  if (again != null) {
    bytes = img.encodeJpg(img.decodeJpg(bytes)!, quality: again);
  }
  return bytes;
}

/// How the library makes its thumbnail of a photo.
enum ThumbStyle {
  /// iOS (PHImageManager, aspect fit into 160 × 160): 160 on the long side.
  fitLong,

  /// Android (Glide, CENTER_OUTSIDE for 160 × 160): 160 on the short side.
  fitShort,
}

/// The library's small thumbnail of the camera's [jpeg], as JPEG bytes.
Uint8List libraryThumb(Uint8List jpeg,
        {ThumbStyle style = ThumbStyle.fitLong, int quality = 90}) =>
    thumbOfPhoto(img.decodeJpg(jpeg)!, style: style, quality: quality);

/// [libraryThumb] of a photo decoded already: its thumbnails of both styles
/// need it only once.
Uint8List thumbOfPhoto(img.Image photo,
    {ThumbStyle style = ThumbStyle.fitLong, int quality = 90}) {
  final long = photo.width >= photo.height;
  final double k = switch (style) {
    ThumbStyle.fitLong => 160 / (long ? photo.width : photo.height),
    ThumbStyle.fitShort => 160 / (long ? photo.height : photo.width),
  };
  final thumb = img.copyResize(photo,
      width: (photo.width * k).round(),
      height: (photo.height * k).round(),
      interpolation: img.Interpolation.average);
  return img.encodeJpg(thumb, quality: quality);
}

/// The second shots that are near-copies of the first.
const List<CorpusShot> duplicateShots = [
  CorpusShot('re-encoded at JPEG quality 55', reencode: 55),
  CorpusShot('resized to 60%', scale: 0.6),
  CorpusShot('resized to 40% and re-encoded', scale: 0.4, reencode: 70),
  CorpusShot('cropped 3% on every side', crop: 0.03),
  CorpusShot('cropped 5% on the left', cropLeft: 0.05),
  CorpusShot('8% brighter', brightness: 1.08),
  CorpusShot('8% darker', brightness: 0.92),
  CorpusShot('shifted 0.75% of the frame', dx: 3, dy: -2),
  CorpusShot('shifted 2% of the frame', dx: 8, dy: 6),
  CorpusShot('turned 1 degree', rotate: 1),
  CorpusShot('other sensor noise', noiseSeed: 7),
  CorpusShot('warmer white balance', warm: 0.05),
  CorpusShot('softer focus', blur: 2),
  CorpusShot('shifted, brighter, noisier and re-encoded',
      dx: -6, dy: 4, brightness: 1.05, noiseSeed: 11, reencode: 70),
  CorpusShot('cropped, darker, turned and resized',
      crop: 0.02, brightness: 0.95, rotate: -1, scale: 0.75),
];

/// The first shot: the camera's own photo of the scene.
const CorpusShot firstShot = CorpusShot('first');

/// One photo that must not count as a near-copy of [firstShot] of
/// [CorpusScene] seed: how to make it, at [light] of the corpus's light
/// (the first shot to compare it with is then `firstShot.inLight(light)`).
class NotDuplicate {
  const NotDuplicate(this.name, this.make);
  final String name;
  final Uint8List Function(int seed, {double light}) make;
}

final List<NotDuplicate> notDuplicates = [
  NotDuplicate('another meal on another table',
      (seed, {light = 1}) =>
          cameraJpeg(CorpusScene(seed + 1000), firstShot.inLight(light))),
  NotDuplicate('the same plate with another dish',
      (seed, {light = 1}) => cameraJpeg(
          CorpusScene(seed, foodSeed: seed + 500), firstShot.inLight(light))),
  NotDuplicate('a hand reaching in',
      (seed, {light = 1}) => cameraJpeg(
          CorpusScene(seed), firstShot.inLight(light),
          extra: CorpusExtra.hand)),
  NotDuplicate('a hand with chopsticks over the plate',
      (seed, {light = 1}) => cameraJpeg(
          CorpusScene(seed), firstShot.inLight(light),
          extra: CorpusExtra.chopsticksHand)),
  NotDuplicate('the leftovers, mostly eaten',
      (seed, {light = 1}) => cameraJpeg(
          CorpusScene(seed), firstShot.inLight(light),
          extra: CorpusExtra.leftovers)),
  NotDuplicate('the empty plate',
      (seed, {light = 1}) => cameraJpeg(
          CorpusScene(seed), firstShot.inLight(light),
          extra: CorpusExtra.emptyPlate)),
  NotDuplicate('the same meal, zoomed in a third',
      (seed, {light = 1}) => cameraJpeg(CorpusScene(seed),
          const CorpusShot('zoomed', dx: -20, dy: 15, zoom: 1.3)
              .inLight(light))),
  NotDuplicate('the same meal from a step to the side',
      (seed, {light = 1}) =>
          cameraJpeg(CorpusScene(seed, step: 35), firstShot.inLight(light))),
];

/// The scenes the corpus draws.
const List<int> corpusSeeds = [1, 2, 3, 4, 5, 6, 7, 8];

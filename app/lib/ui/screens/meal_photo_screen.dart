/// A meal's photo, full screen: Edit meal's small picture opens it.
///
/// The small copy the app keeps with the meal is there at once, and the
/// photo itself takes its place when the library has handed it over
/// (MealThumbResolver.viewFor); an iPhone may first have to download it
/// from iCloud. When it does not come, the small copy stays and one line
/// says that it is all there is. There is nothing to retry: opened again,
/// the screen asks for the photo again.
///
/// It only looks: nothing is asked of the user, and nothing is kept.
library;

import 'dart:async' show Timer, unawaited;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OrdinalSortKey;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../../services/analyzer/platform_decode.dart' show codecCanDraw;
import '../l10n.dart';
import '../meal_thumbs.dart' show MealThumbResolver;
import '../theme/app_theme.dart' show AppMotion, AppTheme;
import '../widgets/small_spinner.dart';

/// Whether the photo itself is on screen.
enum _Photo { coming, there, missing }

class MealPhotoScreen extends StatefulWidget {
  const MealPhotoScreen(
      {super.key,
      required this.small,
      required this.photo,
      this.patience = const Duration(seconds: 20)});

  /// The small copy kept with the meal, or made of a photo not saved yet.
  final Uint8List small;

  /// Reads the photo itself: once, when the screen opens. Null, or an
  /// error: it is not there.
  final Future<Uint8List?> Function() photo;

  /// How long the photo is waited for before the line says that only the
  /// small copy is there. One that comes later still shows.
  final Duration patience;

  /// Opens the screen over the one [context] is in. The keyboard goes
  /// first: it would cover the photo, and come back with the form.
  static Future<void> open(BuildContext context,
      {required Uint8List small,
      required Future<Uint8List?> Function() photo}) {
    FocusManager.instance.primaryFocus?.unfocus();
    return Navigator.of(context).push(MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => MealPhotoScreen(small: small, photo: photo)));
  }

  @override
  State<MealPhotoScreen> createState() => _MealPhotoScreenState();
}

class _MealPhotoScreenState extends State<MealPhotoScreen>
    with SingleTickerProviderStateMixin {
  var _photo = _Photo.coming;

  /// The photo, decoded and ready to draw.
  ImageProvider? _full;
  late final Timer _limit;

  /// What the photo is seen through: a pinch moves it, and so does a
  /// double-tap, over [_motion] ([_toggleZoom]).
  final TransformationController _view = TransformationController();
  late final AnimationController _motion;
  Matrix4Tween _zoom = Matrix4Tween();
  Offset _tappedAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(vsync: this)
      ..addListener(() => _view.value =
          _zoom.transform(AppMotion.curve.transform(_motion.value)));
    _limit = Timer(widget.patience, () {
      if (_photo == _Photo.coming) setState(() => _photo = _Photo.missing);
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _limit.cancel();
    _motion.dispose();
    _view.dispose();
    // The photo is large, and the image cache would hold on to it.
    unawaited(_full?.evict());
    super.dispose();
  }

  Future<void> _load() async {
    ImageProvider? full;
    try {
      final bytes = await widget.photo();
      if (bytes != null &&
          bytes.isNotEmpty &&
          await codecCanDraw(bytes) &&
          mounted) {
        // A camera's own size would take up to 190 MB.
        full = ResizeImage(MemoryImage(bytes),
            width: MealThumbResolver.viewPixels,
            height: MealThumbResolver.viewPixels,
            policy: ResizeImagePolicy.fit);
        // Decoded before it is shown: the small copy stays until then, and
        // for good when the phone cannot draw this one.
        await precacheImage(full, context, onError: (_, _) => full = null);
      }
    } catch (_) {
      full = null;
    }
    if (!mounted) {
      unawaited(full?.evict());
      return;
    }
    _limit.cancel();
    setState(() {
      _full = full;
      _photo = full == null ? _Photo.missing : _Photo.there;
    });
  }

  /// A double-tap goes [_closer] where it was tapped, or back to the whole
  /// photo from any zoom.
  static const double _closer = 2.5;

  void _toggleZoom() {
    final zoomed = _view.value.getMaxScaleOnAxis() > 1.01;
    // The point tapped stays under the finger.
    final to = zoomed
        ? Matrix4.identity()
        : (Matrix4.identity()
          ..translateByDouble(_tappedAt.dx * (1 - _closer),
              _tappedAt.dy * (1 - _closer), 0, 1)
          ..scaleByDouble(_closer, _closer, _closer, 1));
    _zoom = Matrix4Tween(begin: _view.value, end: to);
    _motion
      ..duration = AppMotion.of(context, AppMotion.standard)
      ..forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Light on black, in light mode too. The navigation bar's fields stay
      // out of it: Android draws that bar in the app's own colours
      // (app.dart).
      value: const SystemUiOverlayStyle(
        statusBarBrightness: Brightness.dark,
        statusBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              sortKey: const OrdinalSortKey(1),
              container: true,
              image: true,
              label: l.mealPhotoLabel,
              child: GestureDetector(
                onDoubleTapDown: (tap) => _tappedAt = tap.localPosition,
                onDoubleTap: _toggleZoom,
                child: InteractiveViewer(
                  transformationController: _view,
                  minScale: 1,
                  maxScale: 5,
                  onInteractionStart: (_) => _motion.stop(),
                  child: SizedBox.expand(
                    child: Image(
                      image: _full ?? MemoryImage(widget.small),
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: AlignmentDirectional.topStart,
                child: Semantics(
                  sortKey: const OrdinalSortKey(0),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: CloseButton(
                      key: const Key('mealPhotoClose'),
                      // Seen on any photo: a zoomed one runs under it.
                      style: IconButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: Colors.black54,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              minimum: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: switch (_photo) {
                  _Photo.coming => const _Spinner(),
                  _Photo.missing => _SmallOnly(l.mealPhotoSmallOnly),
                  _Photo.there => null,
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The photo is on its way.
class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
            color: Colors.black54, shape: BoxShape.circle),
        child: Padding(
          padding: const EdgeInsets.all(8),
          // The dark theme's: in light mode the ring is dark, on black.
          child: Theme(
              data: AppTheme.build(Brightness.dark),
              child: const SmallSpinner(size: 24)),
        ),
      );
}

/// The one line under a photo that is not there. It never catches a pinch.
class _SmallOnly extends StatelessWidget {
  const _SmallOnly(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Semantics(
          sortKey: const OrdinalSortKey(2),
          container: true,
          liveRegion: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(10)),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(text,
                  textAlign: TextAlign.center,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: Colors.white)),
            ),
          ),
        ),
      );
}

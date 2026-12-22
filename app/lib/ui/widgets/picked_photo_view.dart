/// The photo a meal was logged from, large enough to recognise the plate:
/// on the sheet that shows the result (meal_result_sheet.dart).
///
/// The photo itself is never decoded at full size here: a 48 MP iPhone
/// original is about 190 MB of pixels. What is drawn is, in order:
///   1. the small copy at hand (the photo grid's or the meal's stored
///      thumbnail), at once;
///   2. over it, a copy of at most [kPickedPhotoPx] a side: the photo
///      library's own, by the photo's id, or for a photo with no id (one
///      from Android's system picker) its bytes, when they are a JPEG;
///   3. with neither, a camera tile.
/// The box keeps its size meanwhile, so nothing under it moves.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../services/analyzer/platform_decode.dart' show looksLikeJpeg;
import '../../services/photo/photo_library.dart' show PhotoLibrary;
import '../theme/tokens.dart';

/// The longest side the larger copy is asked for and decoded at, in
/// pixels: a phone's full width at 3x.
const int kPickedPhotoPx = 1200;

class PickedPhotoView extends StatefulWidget {
  const PickedPhotoView({
    super.key,
    this.assetId = '',
    this.bytes,
    this.library,
    this.small,
    required this.height,
  });

  /// The photo's id in [library]; '' when it has none.
  final String assetId;

  /// The photo's own bytes, when they are in memory. Read only when the
  /// library gives no copy, and only as a JPEG: the engine shrinks a JPEG
  /// while it decodes it, and decodes any other format whole first.
  final Uint8List? bytes;

  final PhotoLibrary? library;

  /// The small copy at hand; null when there is none.
  final Future<Uint8List?>? small;

  final double height;

  @override
  State<PickedPhotoView> createState() => _PickedPhotoViewState();
}

class _PickedPhotoViewState extends State<PickedPhotoView> {
  late Future<Uint8List?> _large = _readLarge(widget);

  @override
  void didUpdateWidget(PickedPhotoView old) {
    super.didUpdateWidget(old);
    if (old.assetId != widget.assetId ||
        !identical(old.bytes, widget.bytes) ||
        !identical(old.library, widget.library)) {
      _large = _readLarge(widget);
    }
  }

  /// The larger copy, or null: the picture is decoration, so nothing that
  /// goes wrong with it is said.
  static Future<Uint8List?> _readLarge(PickedPhotoView view) async {
    if (view.assetId.isNotEmpty) {
      try {
        final copy = await view.library
            ?.thumbnailByAssetId(view.assetId, size: kPickedPhotoPx);
        if (copy != null && copy.isNotEmpty) return copy;
      } catch (_) {}
    }
    final own = view.bytes;
    return own != null && looksLikeJpeg(own) ? own : null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.cell),
        child: SizedBox(
          height: widget.height,
          child: ColoredBox(
            color: colors.fill,
            child: FutureBuilder<Uint8List?>(
              future: widget.small,
              builder: (context, small) => FutureBuilder<Uint8List?>(
                future: _large,
                builder: (context, large) => Stack(
                  fit: StackFit.expand,
                  children: [
                    // Under the pictures: seen only when neither is there
                    // or can be read.
                    if (_settled(small) && _settled(large))
                      Icon(Icons.photo_camera_outlined,
                          key: const Key('pickedPhotoTile'),
                          size: 40,
                          color: colors.secondaryLabel),
                    _picture(small.data, const Key('pickedPhotoSmall')),
                    _picture(large.data, const Key('pickedPhotoLarge')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static bool _settled(AsyncSnapshot<Uint8List?> copy) =>
      copy.connectionState != ConnectionState.waiting;

  /// [copy] over the whole box, decoded to at most [kPickedPhotoPx] a side;
  /// nothing when there is none or it cannot be read.
  static Widget _picture(Uint8List? copy, Key key) {
    if (copy == null || copy.isEmpty) return const SizedBox.shrink();
    return Image(
      key: key,
      image: ResizeImage(MemoryImage(copy),
          width: kPickedPhotoPx,
          height: kPickedPhotoPx,
          policy: ResizeImagePolicy.fit),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }
}

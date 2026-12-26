/// The photos just taken, on the Log sheet: up to four squares of the last
/// hours that have no meal yet. A tap logs one as a tap on the Recent photos
/// page does, without looking for it there first.
///
/// They are shown only while the app may see all photos, which is read and
/// never asked for here; with selected photos only, the newest one is as a
/// rule not among them. Nothing leaves the phone before a tap.
library;

import 'dart:math' show min;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/app_channel.dart' show photoLibraryInBuild;
import '../../core/photo_marks.dart';
import '../l10n.dart';
import '../services.dart';
import '../theme/tokens.dart';
import 'grouped.dart';
import 'photo_mark.dart' show photoTileLabel;

/// How long a photo counts as just taken.
const Duration kJustTaken = Duration(hours: 3);

/// The most of them the sheet shows: one row.
const int kJustTakenMost = 4;

/// The newest photos of the last [kJustTaken], newest first, without
/// screenshots, without those the app knows something about (logged already,
/// no food in it, being analyzed) and without those in the line of picked
/// photos. Empty when the library may not be read in full.
Future<List<RecentAsset>> justTakenPhotos(
  UiServices services,
  DateTime now,
) async {
  final access = services.fullPhotoAccess;
  // Listing the photos would ask for access (RecentPhotoPicker).
  if (!photoLibraryInBuild || access == null || await access() != true) {
    return const [];
  }
  // More than are shown: some are logged already, or screenshots.
  final newest = await services.picker.recentAssets(limit: 3 * kJustTakenMost);
  final from = now.subtract(kJustTaken);
  final line = services.pickedPhotos;
  final fresh = [
    for (final p in newest)
      if (!p.isScreenshot &&
          p.createdAt.isAfter(from) &&
          // A photo of tomorrow has a wrong date.
          !p.createdAt.isAfter(now.add(const Duration(minutes: 5))) &&
          line?.stateOf(p.id) == null)
        p,
  ];
  final store = services.dao;
  final marks = fresh.isEmpty || store is! PhotoMarkStore
      ? const <String, PhotoMark>{}
      : await (store as PhotoMarkStore).photoMarks({
          for (final p in fresh) p.id: p.createdAt,
        });
  return [
    for (final p in fresh)
      if (!marks.containsKey(p.id)) p,
  ].take(kJustTakenMost).toList();
}

/// [photos] in one row, under their own header.
class JustTakenPhotos extends StatelessWidget {
  const JustTakenPhotos({
    super.key,
    required this.photos,
    required this.thumbnail,
    required this.now,
    required this.onTap,
    this.small = false,
  });

  final List<RecentAsset> photos;

  /// A photo's picture: the same future each time it is asked for one.
  final Future<Uint8List?> Function(String assetId) thumbnail;
  final DateTime now;
  final ValueChanged<RecentAsset> onTap;

  /// For a small phone: the newest two, smaller, with the words beside them
  /// and not over them.
  final bool small;
  static const int _smallMost = 2;
  static const double _smallSide = 48;

  /// The side of a square, where four fit beside each other.
  static const double _side = 76;

  @override
  Widget build(BuildContext context) => small ? _small(context) : _row(context);

  Widget _small(BuildContext context) {
    final shown = photos.take(_smallMost).toList();
    return GroupedSection(
      children: [
        GroupedRow.custom(
          showChevron: false,
          child: Row(
            children: [
              for (final (i, photo) in shown.indexed) ...[
                SizedBox.square(
                  dimension: _smallSide,
                  child: _square(context, i, photo),
                ),
                const SizedBox(width: AppSpace.s8),
              ],
              const SizedBox(width: AppSpace.s4),
              Expanded(
                child: Text(
                  context.l10n.addJustTaken,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: context.colors.secondaryLabel),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context) => GroupedSection(
    header: context.l10n.addJustTaken,
    children: [
      GroupedRow.custom(
        showChevron: false,
        child: LayoutBuilder(
          builder: (context, box) {
            const gaps = AppSpace.s8 * (kJustTakenMost - 1);
            final side = min(_side, (box.maxWidth - gaps) / kJustTakenMost);
            return Row(
              children: [
                for (final (i, photo) in photos.indexed) ...[
                  if (i > 0) const SizedBox(width: AppSpace.s8),
                  SizedBox.square(
                    dimension: side,
                    child: _square(context, i, photo),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    ],
  );

  Widget _square(BuildContext context, int i, RecentAsset photo) {
    final placeholder = ColoredBox(color: context.colors.fill);
    return Semantics(
      container: true,
      button: true,
      image: true,
      label: photoTileLabel(
        context,
        index: i,
        total: small ? min(photos.length, _smallMost) : photos.length,
        takenAt: photo.createdAt,
        now: now,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.m),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeSemantics(
              child: FutureBuilder<Uint8List?>(
                future: thumbnail(photo.id),
                builder: (context, snap) {
                  final bytes = snap.data;
                  if (bytes == null || bytes.isEmpty) return placeholder;
                  return Image.memory(
                    bytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => placeholder,
                  );
                },
              ),
            ),
            // Over the picture, which would cover the mark of the press.
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: Key('justTaken$i'),
                onTap: () {
                  HapticFeedback.selectionClick();
                  onTap(photo);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

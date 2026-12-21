/// The picture of the photo a meal was logged from (picked_photo_view.dart):
/// the small copy at once, a larger one over it when there is one, a camera
/// tile without either. No picture is ever decoded at the photo's full size.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/ui/widgets/picked_photo_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';

/// A photo library that answers with [copy], and notes what it was asked.
class _Library implements PhotoLibrary {
  _Library(this.copy);
  final FutureOr<Uint8List?> Function() copy;
  final List<(String, int)> asked = [];

  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId, {int size = 160}) {
    asked.add((assetId, size));
    return Future.sync(copy);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A library whose method throws before it gives a future.
class _Broken extends _Library {
  _Broken() : super(() => null);
  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId, {int size = 160}) =>
      throw StateError('no permission');
}

Uint8List _jpeg(int width, int height) =>
    img.encodeJpg(img.Image(width: width, height: height));

Uint8List _png(int width, int height) =>
    img.encodePng(img.Image(width: width, height: height));

final _small = find.byKey(const Key('pickedPhotoSmall'));
final _large = find.byKey(const Key('pickedPhotoLarge'));
final _tile = find.byKey(const Key('pickedPhotoTile'));

Future<void> _show(WidgetTester tester, Widget view) => pumpApp(
    tester,
    Scaffold(
        body: Column(children: [view, const Text('under it')])));

/// Whether [picture] hides everything under it, the camera tile too.
bool _covers(WidgetTester tester, Finder picture) =>
    _decoded(tester, picture) != null &&
    tester.getRect(picture) == tester.getRect(find.byType(PickedPhotoView));

/// Lets the engine decode, then draws.
Future<void> _decode(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump();
  }
}

/// The pixels [picture] was decoded to; null when it drew nothing.
Size? _decoded(WidgetTester tester, Finder picture) {
  final raw = find.descendant(of: picture, matching: find.byType(RawImage));
  if (raw.evaluate().isEmpty) return null;
  final image = tester.widget<RawImage>(raw).image;
  return image == null
      ? null
      : Size(image.width.toDouble(), image.height.toDouble());
}

void main() {
  final small = _jpeg(160, 120);

  testWidgets('the small copy shows until the library gives a larger one, '
      'and nothing under the picture moves', (tester) async {
    final answer = Completer<Uint8List?>();
    final library = _Library(() => answer.future);
    await _show(
        tester,
        PickedPhotoView(
            assetId: 'a0',
            library: library,
            small: Future.value(small),
            height: 200));
    final under = tester.getTopLeft(find.text('under it'));
    await _decode(tester);
    expect(_decoded(tester, _small), const Size(160, 120));
    expect(_large, findsNothing);
    expect(library.asked, [('a0', kPickedPhotoPx)]);

    answer.complete(_jpeg(1200, 900));
    await _decode(tester);
    expect(_decoded(tester, _large), const Size(1200, 900));
    expect(_covers(tester, _large), isTrue);
    expect(tester.getTopLeft(find.text('under it')), under);
    expect(tester.getSize(find.byType(PickedPhotoView)).height, 200);
  });

  testWidgets('a photo with no library id: its own JPEG, decoded to '
      'at most $kPickedPhotoPx a side', (tester) async {
    for (final (width, height, expected) in [
      (2400, 1800, const Size(1200, 900)),
      (1800, 2400, const Size(900, 1200)),
      (640, 480, const Size(640, 480)), // never larger than it is
    ]) {
      await _show(
          tester,
          PickedPhotoView(
              key: UniqueKey(), bytes: _jpeg(width, height), height: 200));
      await _decode(tester);
      expect(_decoded(tester, _large), expected, reason: '$width x $height');
    }
  });

  testWidgets('a library copy larger than asked for is held to the same size',
      (tester) async {
    await _show(
        tester,
        PickedPhotoView(
            assetId: '42',
            library: _Library(() => _jpeg(2016, 1512)),
            height: 200));
    await _decode(tester);
    expect(_decoded(tester, _large), const Size(1200, 900));
  });

  testWidgets('no other format is decoded here (the engine would decode it '
      'whole first): the small copy stays', (tester) async {
    final heic = Uint8List.fromList(
        [0, 0, 0, 24, ...'ftypheic'.codeUnits, ...List.filled(64, 0)]);
    for (final original in [heic, _png(1600, 1200)]) {
      await _show(
          tester,
          PickedPhotoView(
              key: UniqueKey(),
              bytes: original,
              small: Future.value(small),
              height: 200));
      await _decode(tester);
      expect(_large, findsNothing);
      expect(_decoded(tester, _small), const Size(160, 120));
      expect(_covers(tester, _small), isTrue);
    }
  });

  testWidgets('the library has none (deleted, no permission, a failure): the '
      "photo's own JPEG, else the small copy", (tester) async {
    for (final library in [_Library(() => null), _Broken(), null]) {
      await _show(
          tester,
          PickedPhotoView(
              key: UniqueKey(),
              assetId: 'a0',
              bytes: _jpeg(1600, 1200),
              library: library,
              small: Future.value(small),
              height: 200));
      await _decode(tester);
      expect(_decoded(tester, _large), const Size(1200, 900));

      await _show(
          tester,
          PickedPhotoView(
              key: UniqueKey(),
              assetId: 'a0',
              library: library,
              small: Future.value(small),
              height: 200));
      await _decode(tester);
      expect(_large, findsNothing);
      expect(_decoded(tester, _small), const Size(160, 120));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('with neither, or copies that cannot be read: a camera tile, '
      'once both have answered', (tester) async {
    final late = Completer<Uint8List?>();
    await _show(tester, PickedPhotoView(small: late.future, height: 200));
    expect(_tile, findsNothing, reason: 'not while a copy may still come');
    late.complete(null);
    await tester.pump();
    await tester.pump();
    expect(_tile, findsOneWidget);

    final junk = Uint8List.fromList(List.filled(16, 3));
    await _show(
        tester,
        PickedPhotoView(
            key: UniqueKey(),
            assetId: 'a0',
            library: _Library(() => junk),
            small: Future.delayed(
                Duration.zero, () => throw StateError('gone')),
            height: 200));
    await _decode(tester);
    expect(_tile, findsOneWidget);
    expect(_small, findsNothing);
    expect(_decoded(tester, _large), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('another photo in the same place replaces the picture',
      (tester) async {
    final library = _Library(() => _jpeg(1200, 900));
    Widget view(String id) => PickedPhotoView(
        assetId: id, library: library, small: null, height: 200);
    await _show(tester, view('a0'));
    await _show(tester, view('a1'));
    await _show(tester, view('a1'));
    expect([for (final (id, _) in library.asked) id], ['a0', 'a1'],
        reason: 'read once per photo, not at every rebuild');
  });

  testWidgets('a screen reader passes over it', (tester) async {
    final handle = tester.ensureSemantics();
    await _show(tester,
        PickedPhotoView(bytes: _jpeg(800, 600), height: 200));
    await _decode(tester);
    expect(spokenLabels(tester), ['under it']);
    handle.dispose();
  });
}

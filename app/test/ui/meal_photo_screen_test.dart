// A meal's photo full screen, opened from Edit meal: the small copy kept
// with the meal at once, the photo itself in its place once the library has
// handed it over, and one line when it never does.
import 'dart:async';

import 'package:calorie_tracker/ui/screens/meal_photo_screen.dart';
import 'package:calorie_tracker/ui/widgets/small_spinner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../support/app_theme_harness.dart';
import '../support/declared_pictures.dart';

Finder _key(String k) => find.byKey(Key(k));

Uint8List _picture(int width, int height) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(200, 120, 60));
  return img.encodeJpg(image, quality: 60);
}

/// The size of the picture drawn now, in its own pixels.
Size? _drawn(WidgetTester tester) {
  final image = tester.widget<RawImage>(find.byType(RawImage)).image;
  return image == null
      ? null
      : Size(image.width.toDouble(), image.height.toDouble());
}

/// Lets the engine decode what is waiting for it: real time, then a frame.
Future<void> _decode(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
}

const _line = 'Only the small copy saved with this meal is available.';
const _zhLine = '无法显示原照片，只有随这一餐保存的小图。';

void main() {
  setUpAll(loadIphoneFonts);

  // As the app keeps it: 160 px on the long side. And a photo, larger than
  // what is decoded of it.
  final small = _picture(160, 120);
  final large = _picture(2560, 1920);

  Matrix4 zoom(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!
      .value;

  group('small first, then the photo', () {
    testWidgets('the photo takes the small copy\'s place, no more than 2048 '
        'px of it', (tester) async {
      final photo = Completer<Uint8List?>();
      await pumpApp(tester,
          MealPhotoScreen(small: small, photo: () => photo.future),
          settle: false);
      await _decode(tester);
      expect(_drawn(tester), const Size(160, 120));
      expect(find.byType(SmallSpinner), findsOneWidget);
      expect(find.text(_line), findsNothing);

      photo.complete(large);
      await _decode(tester);
      expect(_drawn(tester), const Size(2048, 1536));
      expect(find.byType(SmallSpinner), findsNothing);
      expect(find.text(_line), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('both are drawn whole, on black', (tester) async {
      await pumpApp(tester,
          MealPhotoScreen(small: small, photo: () async => large),
          settle: false);
      await _decode(tester);
      final raw = tester.widget<RawImage>(find.byType(RawImage));
      expect(raw.fit, BoxFit.contain);
      expect(tester.getSize(find.byType(RawImage)), const Size(390, 844));
      expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          Colors.black);
    });

    for (final (what, answer) in [
      ('is not there', () async => null),
      ('is empty', () async => Uint8List(0)),
      ('cannot be read', () async => throw StateError('no')),
      ('is no picture the phone can draw',
          () async => Uint8List.fromList(List.filled(400, 7))),
      ('says it is larger than a phone can hold',
          () async => flatPng(8000, 7000)),
    ]) {
      testWidgets('the photo $what: the small copy stays, and one line says '
          'so', (tester) async {
        await pumpApp(tester, MealPhotoScreen(small: small, photo: answer),
            settle: false);
        await _decode(tester);
        expect(_drawn(tester), const Size(160, 120));
        expect(find.text(_line), findsOneWidget);
        expect(find.byType(SmallSpinner), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a 108 MP camera photo shows: the codec makes it smaller '
        'while it reads it', (tester) async {
      await pumpApp(
          tester,
          MealPhotoScreen(
              small: small, photo: () async => declaredJpeg(12000, 9000)),
          settle: false);
      await _decode(tester);
      expect(_drawn(tester), const Size(2048, 1536));
      expect(find.text(_line), findsNothing);
    });

    testWidgets('no answer for 20 seconds (iCloud, a poor connection): the '
        'line; a photo that comes later still shows', (tester) async {
      final photo = Completer<Uint8List?>();
      await pumpApp(tester,
          MealPhotoScreen(small: small, photo: () => photo.future),
          settle: false);
      await _decode(tester);
      await tester.pump(const Duration(seconds: 19));
      expect(find.text(_line), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text(_line), findsOneWidget);
      expect(find.byType(SmallSpinner), findsNothing);

      photo.complete(large);
      await _decode(tester);
      expect(_drawn(tester), const Size(2048, 1536));
      expect(find.text(_line), findsNothing);
    });

    testWidgets('no frame is empty while the photo takes its place, also '
        'when the phone keeps no picture in memory', (tester) async {
      final cache = PaintingBinding.instance.imageCache;
      final most = cache.maximumSizeBytes;
      cache.maximumSizeBytes = 1;
      addTearDown(() => cache.maximumSizeBytes = most);
      final photo = Completer<Uint8List?>();
      await pumpApp(tester,
          MealPhotoScreen(small: small, photo: () => photo.future),
          settle: false);
      await _decode(tester);
      photo.complete(large);
      final drawn = <Size?>{};
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump();
        drawn.add(_drawn(tester));
      }
      expect(drawn, {const Size(160, 120), const Size(2048, 1536)});
    });

    // It takes 12 MB, which the image cache would hold on to.
    for (final (moment, there) in [
      ('with the photo there', true),
      ('while the photo is decoded', false),
    ]) {
      testWidgets('closed $moment: nothing of it stays in memory',
          (tester) async {
        final cache = PaintingBinding.instance.imageCache..clear();
        final photo = Completer<Uint8List?>();
        await pumpApp(tester,
            MealPhotoScreen(small: small, photo: () => photo.future),
            settle: false);
        await _decode(tester);
        photo.complete(large);
        await tester.pump();
        if (there) {
          await _decode(tester);
          expect(cache.currentSizeBytes, greaterThan(2048 * 1536 * 4));
        }
        await tester.pumpWidget(const SizedBox());
        await _decode(tester);
        expect(cache.currentSizeBytes, lessThan(2048 * 1536 * 4));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('closed before the photo is there: nothing happens',
        (tester) async {
      final photo = Completer<Uint8List?>();
      await pumpApp(tester,
          MealPhotoScreen(small: small, photo: () => photo.future),
          settle: false);
      await tester.pumpWidget(const SizedBox());
      photo.complete(large);
      await _decode(tester);
      await tester.pump(const Duration(seconds: 30));
      expect(tester.takeException(), isNull);
    });
  });

  group('a closer look', () {
    Future<void> open(WidgetTester tester, {bool still = false}) async {
      await pumpApp(
          tester,
          Builder(
              builder: (context) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: still),
                  child:
                      MealPhotoScreen(small: small, photo: () async => null))),
          settle: false);
      await _decode(tester);
    }

    Future<void> doubleTap(WidgetTester tester, Offset at) async {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(at);
      await tester.pump();
    }

    testWidgets('a pinch goes from 1x to 5x', (tester) async {
      await open(tester);
      final viewer =
          tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      expect(viewer.minScale, 1);
      expect(viewer.maxScale, 5);
      const middle = Offset(195, 422);
      final a = await tester.startGesture(middle - const Offset(10, 0));
      final b = await tester.startGesture(middle + const Offset(10, 0));
      await tester.pump();
      for (var i = 1; i <= 20; i++) {
        await a.moveBy(const Offset(-8, 0));
        await b.moveBy(const Offset(8, 0));
        await tester.pump();
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      expect(zoom(tester).getMaxScaleOnAxis(), closeTo(5, 0.01));
    });

    testWidgets('a double-tap goes to 2.5x where it was tapped, and another '
        'back', (tester) async {
      await open(tester);
      const at = Offset(100, 400);
      await doubleTap(tester, at);
      await tester.pump(const Duration(milliseconds: 60));
      final half = zoom(tester).getMaxScaleOnAxis();
      expect(half, inExclusiveRange(1, 2.5), reason: 'it moves there');
      await tester.pumpAndSettle();
      expect(zoom(tester).getMaxScaleOnAxis(), closeTo(2.5, 0.001));
      // The point tapped stays under the finger.
      final moved = MatrixUtils.transformPoint(zoom(tester), at);
      expect(moved.dx, closeTo(at.dx, 0.01));
      expect(moved.dy, closeTo(at.dy, 0.01));

      await tester.pump(const Duration(seconds: 1));
      await doubleTap(tester, const Offset(300, 200));
      await tester.pumpAndSettle();
      expect(zoom(tester), Matrix4.identity());
    });

    testWidgets('a finger that takes hold of the photo on the way there '
        'stops it', (tester) async {
      await open(tester);
      await doubleTap(tester, const Offset(100, 400));
      await tester.pump(const Duration(milliseconds: 40));
      final finger = await tester.startGesture(const Offset(200, 500));
      await finger.moveBy(const Offset(40, 0));
      await tester.pump();
      final held = zoom(tester).getMaxScaleOnAxis();
      expect(held, inExclusiveRange(1, 2.5));
      await tester.pump(const Duration(seconds: 1));
      expect(zoom(tester).getMaxScaleOnAxis(), held);
      await finger.up();
      await tester.pumpAndSettle();
    });

    testWidgets('with animations off it is there at once', (tester) async {
      await open(tester, still: true);
      await doubleTap(tester, const Offset(100, 400));
      expect(zoom(tester).getMaxScaleOnAxis(), closeTo(2.5, 0.001));
      await tester.pump(const Duration(seconds: 1));
      await doubleTap(tester, const Offset(100, 400));
      expect(zoom(tester), Matrix4.identity());
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('the way out', () {
    Future<void> push(WidgetTester tester) async {
      await pumpApp(
          tester,
          Builder(
              builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          fullscreenDialog: true,
                          builder: (_) => MealPhotoScreen(
                              small: small, photo: () async => null))),
                  child: const Text('open'))));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(MealPhotoScreen), findsOneWidget);
    }

    testWidgets('Close, at the top left', (tester) async {
      await push(tester);
      final close = tester.getRect(_key('mealPhotoClose'));
      expect(close.left, lessThan(24));
      expect(close.top, lessThan(24));
      expect(close.width, greaterThanOrEqualTo(48));
      expect(close.height, greaterThanOrEqualTo(48));
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(MealPhotoScreen), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('and the system\'s Back', (tester) async {
      await push(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MealPhotoScreen), findsNothing);
    });
  });

  group('what it says and how it looks', () {
    for (final (locale, close, photo, line) in [
      (const Locale('en'), 'Close', 'Photo of this meal', _line),
      (const Locale('zh'), '关闭', '这一餐的照片', _zhLine),
    ]) {
      testWidgets('${locale.languageCode}: a screen reader hears Close, the '
          'photo, and the line when it comes', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpApp(tester,
            MealPhotoScreen(small: small, photo: () async => null),
            locale: locale, settle: false);
        await _decode(tester);
        final said = <SemanticsNode>[];
        void walk(SemanticsNode node) {
          final data = node.getSemanticsData();
          if (data.label.isNotEmpty || data.tooltip.isNotEmpty) said.add(node);
          node
              .debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)
              .forEach(walk);
        }

        walk(tester.semantics.find(find.byType(MealPhotoScreen)));
        expect([
          for (final node in said)
            node.label.isEmpty ? node.tooltip : node.label
        ], [
          close,
          photo,
          line
        ]);
        expect(said[0],
            isSemantics(isButton: true, hasTapAction: true, tooltip: close));
        expect(said[1], isSemantics(isImage: true));
        expect(said[2], isSemantics(isLiveRegion: true));
        semantics.dispose();
      });
    }

    for (final brightness in Brightness.values) {
      testWidgets('${brightness.name} mode: black, with a light status bar; '
          'the bar at the bottom is left to the app', (tester) async {
        await pumpApp(tester,
            MealPhotoScreen(small: small, photo: () async => null),
            brightness: brightness, settle: false);
        await _decode(tester);
        final style = tester
            .widget<AnnotatedRegion<SystemUiOverlayStyle>>(find.descendant(
                of: find.byType(MealPhotoScreen),
                matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>)))
            .value;
        expect(style.statusBarIconBrightness, Brightness.light);
        expect(style.statusBarBrightness, Brightness.dark);
        expect(style.systemNavigationBarColor, isNull);
        expect(style.systemNavigationBarIconBrightness, isNull);
        expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
            Colors.black);
      });
    }

    for (final (locale, line) in [
      (const Locale('en'), _line),
      (const Locale('zh'), _zhLine),
    ]) {
      for (final scale in [1.0, 53 / 17]) {
        testWidgets(
            '${locale.languageCode} at ${scale.toStringAsFixed(2)}x on a '
            'small phone: the line is whole, inside the safe area and clear '
            'of Close', (tester) async {
          await pumpApp(tester,
              MealPhotoScreen(small: small, photo: () async => null),
              size: const Size(320, 568),
              locale: locale,
              scale: scale,
              padding: const EdgeInsets.only(top: 20, bottom: 34),
              settle: false);
          await _decode(tester);
          expect(tester.takeException(), isNull);
          final text = tester.getRect(find.text(line));
          expect(text.left, greaterThanOrEqualTo(16));
          expect(text.right, lessThanOrEqualTo(320 - 16));
          expect(text.bottom, lessThanOrEqualTo(568 - 34));
          final close = tester.getRect(_key('mealPhotoClose'));
          expect(close.top, greaterThanOrEqualTo(20));
          expect(text.top, greaterThan(close.bottom));
          // In the test font, whose letters are all as wide as they are
          // high, the English line takes twice as many lines at 3.12x.
        }, skip: scale > 1 && !haveIphoneFonts);
      }
    }
  });
}

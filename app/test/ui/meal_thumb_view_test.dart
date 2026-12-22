// The picture in front of a meal is decoded for the square it is drawn in,
// not at the size its file has: a file of a few KB can hold a picture that
// takes many MB of memory.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:calorie_tracker/ui/widgets/meal_thumb.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List _picture(int width, int height) =>
    img.encodeJpg(img.Image(width: width, height: height));

void main() {
  /// The size the picture has in memory once [MealThumbView] shows it.
  Future<(int, int)> decodedSize(WidgetTester tester, Uint8List jpeg) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: MealThumbView(thumb: Future.value(jpeg), isPhotoMeal: true),
        ),
      ),
    );
    await tester.pump();
    final shown = tester.widget<Image>(find.byKey(const Key('mealThumbImage')));
    final image = await tester.runAsync<ui.Image>(() {
      final done = Completer<ui.Image>();
      shown.image
          .resolve(ImageConfiguration.empty)
          .addListener(
            ImageStreamListener(
              (info, _) => done.complete(info.image),
              onError: done.completeError,
            ),
          );
      return done.future;
    });
    return (image!.width, image.height);
  }

  testWidgets('a large picture is made small while it is decoded', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // 52 points are 156 pixels here. The long side has room for twice that:
    // the square shows the middle of the picture.
    expect(await decodedSize(tester, _picture(1000, 1000)), (312, 312));
    expect(await decodedSize(tester, _picture(1000, 500)), (312, 156));
    expect(await decodedSize(tester, _picture(250, 1000)), (78, 312));
  });

  testWidgets("the app's own thumbnail is decoded as it is, on every screen", (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    for (final ratio in [2.0, 2.625, 3.0, 4.0]) {
      tester.view.devicePixelRatio = ratio;
      expect(await decodedSize(tester, _picture(160, 120)), (
        160,
        120,
      ), reason: '$ratio');
    }
  });
}

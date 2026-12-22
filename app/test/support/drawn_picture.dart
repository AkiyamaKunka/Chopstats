/// What an Image in a widget test was decoded to.
///
/// The engine decodes outside the test's fake clock, and each of its answers
/// reaches the widget at the next pump. How long that takes is the
/// machine's: wait for the picture, not for a time.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The pixels of the picture [image] draws now; null when it draws none.
Size? drawnPixels(WidgetTester tester, Finder image) {
  final raw = find.descendant(of: image, matching: find.byType(RawImage));
  if (raw.evaluate().isEmpty) return null;
  final picture = tester.widget<RawImage>(raw).image;
  return picture == null
      ? null
      : Size(picture.width.toDouble(), picture.height.toDouble());
}

/// [drawnPixels] once [image] draws a picture; null after ten seconds of
/// real time without one.
Future<Size?> waitForPicture(WidgetTester tester, Finder image) async {
  for (var turn = 0; turn < 500; turn++) {
    final drawn = drawnPixels(tester, image);
    if (drawn != null) return drawn;
    await letEngineWork(tester);
  }
  return null;
}

/// Lets the engine work for a moment, then draws what it has answered.
Future<void> letEngineWork(WidgetTester tester) async {
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pump();
}

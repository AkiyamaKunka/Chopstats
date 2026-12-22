// The startup error screen at the largest text sizes (C37). It was a bare
// Center(Column): at AX5 on a 320-pt SE the title and the keychain error
// overflowed the screen, the error was cut, and Retry was laid out below
// it, where no tap reached it. It scrolls now, clear of the status bar and
// the home indicator, and still sits centred when it fits.
import 'dart:io';

import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart' show haveIphoneFonts, sfFontPath;

/// What flutter_secure_storage_darwin reports for a keychain read before
/// first unlock: the launch that gets Retry.
const _keychainError = 'PlatformException(Unexpected security result code, '
    'Code: -25308, Message: User interaction is not allowed., -25308, null)';

/// Dynamic Type AX5, as iOS reports it (53 pt for 17).
const _ax5 = 53 / 17;

/// The iOS theme: SF's families, Apple's type scale.
final _iPhone = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  var sf = false;
  setUpAll(() async {
    // The iPhone draws this screen in SF: loaded under the families the
    // iOS theme names. Without it the test font, wider still, is used.
    if (!haveIphoneFonts) return;
    for (final family in ['CupertinoSystemText', 'CupertinoSystemDisplay']) {
      await (FontLoader(family)
            ..addFont(Future.value(
                ByteData.sublistView(File(sfFontPath).readAsBytesSync()))))
          .load();
    }
    sf = true;
  });

  Future<List<int>> pumpAt(WidgetTester tester,
      {required Size size,
      required double scale,
      required EdgeInsets insets,
      bool storageFull = false}) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    tester.view.padding = FakeViewPadding(
        top: insets.top * 3, bottom: insets.bottom * 3);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    final attempts = <int>[];
    await tester.pumpWidget(StartupErrorApp(
        error: _keychainError,
        storageFull: storageFull,
        onRetry: () async => attempts.add(1)));
    await tester.pumpAndSettle();
    return attempts;
  }

  for (final (phone, size, insets, storageFull) in const [
    ('an SE (1st gen)', Size(320, 568), EdgeInsets.only(top: 20), false),
    (
      'an iPhone 15',
      Size(393, 852),
      EdgeInsets.only(top: 59, bottom: 34),
      false
    ),
    // The food log's own text, when the phone's storage is full.
    (
      'an SE whose storage is full',
      Size(320, 568),
      EdgeInsets.only(top: 20),
      true
    ),
  ]) {
    testWidgets('AX5 on $phone: nothing overflows, the error reads whole and '
        'Retry scrolls into reach, clear of the system bars', (tester) async {
      final attempts = await pumpAt(tester,
          size: size, scale: _ax5, insets: insets, storageFull: storageFull);
      expect(tester.takeException(), isNull,
          reason: 'font: ${sf ? 'SF' : 'test'}');
      final error = tester.getRect(find.text(storageFull
          ? AppLocalizationsEn().startStorageFull
          : _keychainError));
      final title = tester.getRect(find.text('Chopstats could not start.'));
      expect(title.top, greaterThanOrEqualTo(insets.top),
          reason: 'the title starts below the status bar');
      expect(error.top, greaterThan(title.bottom));

      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final retry = tester.getRect(find.byKey(const Key('startupRetry')));
      expect(retry.bottom, lessThanOrEqualTo(size.height - insets.bottom),
          reason: 'clear of the home indicator');
      expect(retry.top, greaterThanOrEqualTo(0));
      await tester.tap(find.byKey(const Key('startupRetry')));
      await tester.pump();
      expect(attempts, [1], reason: 'Retry takes a tap');
    }, variant: _iPhone);
  }

  testWidgets('at the default text size it sits centred, as before, and '
      'does not scroll', (tester) async {
    await pumpAt(tester,
        size: const Size(393, 852),
        scale: 1,
        insets: const EdgeInsets.only(top: 59, bottom: 34));
    final title = tester.getRect(find.text('Chopstats could not start.'));
    final retry = tester.getRect(find.byKey(const Key('startupRetry')));
    final icon = tester.getRect(find.byIcon(Icons.error_outline_rounded));
    // The block from the icon to Retry, centred on the whole screen.
    expect((icon.top + retry.bottom) / 2, moreOrLessEquals(852 / 2));
    expect(title.center.dx, moreOrLessEquals(393 / 2));
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.maxScrollExtent, 0);
  }, variant: _iPhone);
}

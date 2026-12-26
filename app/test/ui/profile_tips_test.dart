// Dietary Profile: common habits under the box, each added with a tap.
import 'package:calorie_tracker/ui/screens/settings/profile_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

void main() {
  setUpAll(loadIphoneFonts);
  final field = find.byKey(const Key('dietaryProfileField'));
  Finder tip(String words) => find.byKey(Key('profileTip$words'));

  testWidgets('a tap adds the words as a line and saves them; what the box '
      'has is not offered', (tester) async {
    final settings = FakeSettings();
    await pumpApp(tester, ProfileSettingsPage(settings: settings));
    expect(settings.dietaryProfile, isEmpty, reason: 'nothing by itself');
    await tester.tap(tip('Vegetarian'));
    await tester.pumpAndSettle();
    expect(settings.dietaryProfile, 'Vegetarian');
    expect(tip('Vegetarian'), findsNothing);
    await tester.enterText(field, 'vegetarian, no onions\n');
    await tester.pumpAndSettle();
    expect(tip('Vegetarian'), findsNothing);
    await tester.tap(tip('Small portions'));
    await tester.pumpAndSettle();
    expect(settings.dietaryProfile, 'vegetarian, no onions\nSmall portions');
    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(settings.dietaryProfile, isEmpty);
    expect(tip('Small portions'), findsOneWidget, reason: 'offered again');
  });

  for (final (lang, small, large) in const [
    ('en', 'Small portions', 'Large portions'),
    ('zh', '饭量小', '饭量大'),
  ]) {
    testWidgets('$lang: with one portion size in the box the other is not '
        'offered', (tester) async {
      final settings = FakeSettings();
      await pumpApp(tester, ProfileSettingsPage(settings: settings),
          locale: Locale(lang));
      for (final (one, other) in [(small, large), (large, small)]) {
        await tester.enterText(field, '');
        await tester.pumpAndSettle();
        await tester.tap(tip(one));
        await tester.pumpAndSettle();
        expect(settings.dietaryProfile, one);
        expect(tip(one), findsNothing);
        expect(tip(other), findsNothing);
      }
    });
  }

  for (final lang in const ['en', 'zh']) {
    testWidgets('$lang: nothing is cut on a 320-pt phone or at the largest '
        'text size', (tester) async {
      for (final scale in const [1.0, 53 / 17]) {
        await pumpApp(tester, ProfileSettingsPage(settings: FakeSettings()),
            size: const Size(320, 2400), locale: Locale(lang), scale: scale);
        expect(tester.takeException(), isNull);
        final tips = find.byWidgetPredicate((w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('profileTip'));
        expect(tips, findsNWidgets(6));
        for (final e in tips.evaluate()) {
          final box = tester.getRect(find.byWidget(e.widget));
          expect(box.right, lessThanOrEqualTo(320 - 16));
          expect(box.height, greaterThanOrEqualTo(44));
        }
      }
    });
  }
}

// The hint Today shows while no meal is logged. It advises turning on Watch
// Camera Roll only while that is off, and follows the switch.
import 'package:calorie_tracker/core/app_channel.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  tearDown(() => debugAppChannelOverride = null);

  Widget today(FakeSettings settings, AppLocalizations l,
          {VoidCallback? onSetUpAi}) =>
      MaterialApp(
        locale: Locale(l.localeName),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
            body: TodayScreen(
                dao: FakeDao(), settings: settings, onSetUpAi: onSetUpAi)),
      );

  for (final AppLocalizations l in [
    AppLocalizationsEn(),
    AppLocalizationsZh(),
  ]) {
    testWidgets('${l.localeName}: the advice to turn on Watch Camera Roll goes '
        'once it is on', (tester) async {
      final settings = FakeSettings();
      await tester.pumpWidget(today(settings, l));
      await tester.pumpAndSettle();
      expect(find.text(l.todayEmptyHint), findsOneWidget);

      // Today stays built while the switch is turned on in Settings.
      await settings.update(watcherEnabled: true);
      await tester.pumpAndSettle();
      expect(find.text(l.todayEmptyHintWatching), findsOneWidget);
      expect(find.textContaining(l.settingsRowWatch), findsNothing);

      await settings.update(watcherEnabled: false);
      await tester.pumpAndSettle();
      expect(find.text(l.todayEmptyHint), findsOneWidget);
    });
  }

  testWidgets('it is right from the first frame with the switch already on',
      (tester) async {
    final l = AppLocalizationsEn();
    await tester.pumpWidget(today(FakeSettings(watcherEnabled: true), l));
    await tester.pumpAndSettle();
    expect(find.text(l.todayEmptyHintWatching), findsOneWidget);
  });

  // The switch logs nothing without an AI service.
  testWidgets('with no AI service set up that is said first, with the switch '
      'on too', (tester) async {
    final l = AppLocalizationsEn();
    final settings = FakeSettings(apiKey: '', watcherEnabled: true);
    await tester.pumpWidget(today(settings, l, onSetUpAi: () {}));
    await tester.pumpAndSettle();
    expect(find.text(l.todayEmptyHintNoAi), findsOneWidget);
    await settings.update(apiKey: 'k');
    await tester.pumpAndSettle();
    expect(find.text(l.todayEmptyHintWatching), findsOneWidget);
  });

  testWidgets('the Play build keeps its own hint, whatever the switch says',
      (tester) async {
    debugAppChannelOverride = AppChannel.play;
    final l = AppLocalizationsEn();
    await tester.pumpWidget(today(FakeSettings(watcherEnabled: true), l));
    await tester.pumpAndSettle();
    expect(find.text(l.todayEmptyHintPlay), findsOneWidget);
  });
}

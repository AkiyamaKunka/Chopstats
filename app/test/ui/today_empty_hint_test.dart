// The hint Today shows while no meal is logged. It advises turning on Watch
// Camera Roll only while that is off, and follows the switch.
import 'package:calorie_tracker/core/app_channel.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/ui/app.dart' show HomeShell;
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
      expect(find.text(l.todayEmptyHintWatchOn), findsOneWidget);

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
    expect(find.text(l.todayEmptyHintWatchOn), findsOneWidget);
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
    expect(find.text(l.todayEmptyHintWatchOn), findsOneWidget);
  });

  testWidgets('the Play build keeps its own hint, whatever the switch says',
      (tester) async {
    debugAppChannelOverride = AppChannel.play;
    final l = AppLocalizationsEn();
    await tester.pumpWidget(today(FakeSettings(watcherEnabled: true), l));
    await tester.pumpAndSettle();
    expect(find.text(l.todayEmptyHintPlay), findsOneWidget);
  });

  // With no meal in the last days either, the totals could only say zero.
  group('the first days', () {
    final now = DateTime(2026, 12, 25, 9);
    Future<void> pump(WidgetTester tester, FakeSettings settings,
        {FakeDao? dao, VoidCallback? onSetUpAi, VoidCallback? onWatch}) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
            body: TodayScreen(
                dao: dao ?? FakeDao(),
                now: () => now,
                settings: settings,
                onSetUpAi: onSetUpAi ?? () {},
                onTurnOnWatch: onWatch)),
      ));
      await tester.pumpAndSettle();
    }

    final l = AppLocalizationsEn();
    final totals = find.byKey(const Key('todayHero'));
    FakeDao yesterday() => FakeDao()
      ..seed(foodMeal(
          id: 1, date: '2026-12-24', items: [foodItem('Rice', 400)]));

    testWidgets('no AI service: how to start, with the solid button',
        (tester) async {
      var asked = 0;
      await pump(tester, FakeSettings(apiKey: ''), onSetUpAi: () => asked++);
      expect(totals, findsNothing);
      expect(find.text(l.settingsWelcomeTitle), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, l.setUpAi));
      expect(asked, 1);
    });

    testWidgets('Watch Camera Roll off: its button, which goes once it is on',
        (tester) async {
      var asked = 0;
      final settings = FakeSettings();
      await pump(tester, settings, onWatch: () => asked++);
      expect(totals, findsNothing);
      expect(find.text(l.todayEmptyTitle), findsOneWidget);
      await tester.tap(find.text(l.todayTurnOnWatch));
      expect(asked, 1);
      await settings.update(watcherEnabled: true);
      await tester.pumpAndSettle();
      expect(find.text(l.todayTurnOnWatch), findsNothing);
      expect(find.text(l.todayEmptyHintWatchOn), findsOneWidget);
    });

    testWidgets('a meal yesterday: the totals stay, and no advice each '
        'morning', (tester) async {
      await pump(tester, FakeSettings(), dao: yesterday(), onWatch: () {});
      expect(totals, findsOneWidget);
      expect(find.text(l.todayEmptyHintWatching), findsOneWidget);
      expect(find.text(l.todayTurnOnWatch), findsNothing);
    });

    testWidgets('a meal yesterday and no AI service now: the button stays',
        (tester) async {
      await pump(tester, FakeSettings(apiKey: ''), dao: yesterday());
      expect(totals, findsOneWidget);
      expect(find.text(l.todayEmptyTitle), findsOneWidget);
      expect(find.text(l.setUpAi), findsOneWidget);
    });

    testWidgets('the totals come with the first meal', (tester) async {
      final dao = FakeDao();
      await pump(tester, FakeSettings(), dao: dao);
      dao.seed(foodMeal(
          id: 2, date: '2026-12-25', items: [foodItem('Rice', 400)]));
      await tester.state<TodayScreenState>(find.byType(TodayScreen)).reload();
      await tester.pumpAndSettle();
      expect(totals, findsOneWidget);
      expect(find.byKey(const Key('todayEmpty')), findsNothing);
    });

    testWidgets('the Play build has no such button', (tester) async {
      debugAppChannelOverride = AppChannel.play;
      await pump(tester, FakeSettings(), onWatch: () {});
      expect(find.text(l.todayTurnOnWatch), findsNothing);
      expect(find.text(l.todayEmptyHintPlay), findsOneWidget);
    });
  });

  testWidgets("in the app the button turns Settings' switch on, which asks "
      'first', (tester) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: HomeShell(services: makeServices()),
    ));
    await tester.pumpAndSettle();
    final l = AppLocalizationsEn();
    await tester.tap(find.text(l.todayTurnOnWatch));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        3);
    expect(find.text(l.watcherDisclosureTitle), findsOneWidget);
    // Not now: the switch stays in sight.
    await tester.tap(find.text(l.cancel));
    await tester.pumpAndSettle();
    int tab() => tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .selectedIndex;
    expect(tab(), 3);
    await tester.tap(find.text(l.tabToday).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.todayTurnOnWatch));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.watcherDisclosureContinue));
    await tester.pumpAndSettle();
    expect(tab(), 0, reason: 'on: back where its button was');
    expect(find.text(l.todayEmptyHintWatchOn), findsOneWidget);
  });
}

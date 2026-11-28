// Settings › Photos on iPhone (2026-11-28): the Shortcuts automation row,
// which opens the Check new photos set-up page, shows only where the
// action exists (iOS 16 and later), only while Watch Camera Roll is on,
// and never on Android.
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/photo/shortcuts_runs.dart';
import 'package:calorie_tracker/ui/screens/settings/shortcuts_setup_page.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

Widget _settings({
  bool watcher = true,
  CheckPhotosAction? action =
      const CheckPhotosAction(available: true, iosMajor: 26),
  bool probe = true,
  Future<ShortcutsStatus> Function()? status,
  Locale? locale,
}) =>
    MaterialApp(
      locale: locale,
      localizationsDelegates:
          locale == null ? null : AppLocalizations.localizationsDelegates,
      supportedLocales: locale == null
          ? const [Locale('en', 'US')]
          : AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SettingsScreen(
          key: UniqueKey(),
          settings: FakeSettings(apiKey: 'k', watcherEnabled: watcher),
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          lastBackgroundScan: () async => DateTime(2026, 11, 28, 9),
          backgroundRefreshEnabled: () async => true,
          openSystemSettings: () async {},
          checkPhotosAction: probe ? () async => action : null,
          shortcutsStatus: status ?? () async => ShortcutsStatus.none,
        ),
      ),
    );

void _tallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

final _row = find.byKey(const Key('shortcutsRow'));

void main() {
  testWidgets('iPhone with the action: the row, and the set-up page behind '
      'it', (tester) async {
    _tallView(tester);
    var reads = 0;
    await tester.pumpWidget(_settings(status: () async {
      reads++;
      return ShortcutsStatus.none;
    }));
    await tester.pumpAndSettle();
    expect(_row, findsOneWidget);
    expect(find.descendant(of: _row, matching: find.text('Shortcuts automation')),
        findsOneWidget);
    // Never run: no value, just the way in (the page says it is optional).
    expect(find.descendant(of: _row, matching: find.text('Not run yet')),
        findsNothing);

    await tester.tap(_row);
    await tester.pumpAndSettle();
    expect(find.byType(ShortcutsSetupPage), findsOneWidget);
    expect(find.byKey(const Key('shortcutsStep7')), findsOneWidget);
    // Back: the runs are read again (one may have come meanwhile).
    final before = reads;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(reads, greaterThan(before));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('the row says when Shortcuts last ran it', (tester) async {
    _tallView(tester);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 12, 7);
    await tester.pumpWidget(_settings(
        status: () async =>
            ShortcutsStatus(note: ShortcutsRunNote(at: today.toUtc()))));
    await tester.pumpAndSettle();
    expect(find.descendant(of: _row, matching: find.text('Today 12:07 PM')),
        findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('iPhone without the action (iOS 15, a Mac), or that cannot '
      'say: no row', (tester) async {
    _tallView(tester);
    for (final screen in [
      _settings(action: const CheckPhotosAction(available: false, iosMajor: 15)),
      _settings(action: null),
      _settings(probe: false),
    ]) {
      await tester.pumpWidget(screen);
      await tester.pumpAndSettle();
      expect(_row, findsNothing);
      expect(find.textContaining('Shortcuts'), findsNothing);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Watch Camera Roll off: no row (the action would only say it '
      'is off)', (tester) async {
    _tallView(tester);
    await tester.pumpWidget(_settings(watcher: false));
    await tester.pumpAndSettle();
    expect(_row, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Android: never, whatever a probe says', (tester) async {
    _tallView(tester);
    await tester.pumpWidget(_settings());
    await tester.pumpAndSettle();
    expect(_row, findsNothing);
    expect(find.textContaining('Shortcuts'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('zh: the row in Chinese', (tester) async {
    _tallView(tester);
    await tester.pumpWidget(_settings(locale: const Locale('zh')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: _row, matching: find.text('「快捷指令」自动化')),
        findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}

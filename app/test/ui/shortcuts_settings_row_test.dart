// Settings › Photos on iPhone (2026-11-28): the Shortcuts automation row,
// which opens the Check new photos set-up page, shows only where the
// action exists (iOS 16 and later), only while Watch Camera Roll is on,
// and never on Android; and the footer's hint says when new photos are
// checked, naming the action only where the phone has it.
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/photo/shortcuts_runs.dart';
import 'package:calorie_tracker/ui/screens/settings/shortcuts_setup_page.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

const _hintWith =
    'iPhone does not let Chopstats start when you take a photo. New photos '
    'are checked when you open Chopstats, when iOS gives it a short '
    'background turn (iOS picks the time; it can be hours), or when '
    'Shortcuts runs Check new photos. A background turn lasts about 30 '
    'seconds: usually one photo on your own server. Swiping Chopstats away '
    'in the app switcher stops background turns until you open it again.';
const _hintWithout =
    'iPhone does not let Chopstats start when you take a photo. New photos '
    'are checked when you open Chopstats, or when iOS gives it a short '
    'background turn (iOS picks the time; it can be hours). A background '
    'turn lasts about 30 seconds: usually one photo on your own server. '
    'Swiping Chopstats away in the app switcher stops background turns '
    'until you open it again.';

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
  testWidgets('iPhone with the action: the row, the hint that names it, and '
      'the set-up page behind it', (tester) async {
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
    // Never run: nothing under the name, just the way in (the page says
    // it is optional).
    expect(find.byKey(const Key('shortcutsRowLastRun')), findsNothing);
    expect(find.descendant(of: _row, matching: find.text('Not run yet')),
        findsNothing);
    expect(find.textContaining(_hintWith), findsOneWidget);
    expect(find.textContaining(_hintWithout), findsNothing);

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
    // Under the name, not beside it: beside it the time cut the name to
    // "Shortcuts automat…" on a 390 pt iPhone (row_fit_layout_test).
    expect(
        find.descendant(
            of: _row, matching: find.text('Last run: Today 12:07 PM')),
        findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('iPhone without the action (iOS 15, a Mac), or that cannot '
      'say: no row, and the hint names no action', (tester) async {
    _tallView(tester);
    for (final screen in [
      _settings(action: const CheckPhotosAction(available: false, iosMajor: 15)),
      _settings(action: null),
      _settings(probe: false),
    ]) {
      await tester.pumpWidget(screen);
      await tester.pumpAndSettle();
      expect(_row, findsNothing);
      expect(find.textContaining(_hintWithout), findsOneWidget);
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

  testWidgets('zh: the row and both hints in Chinese', (tester) async {
    _tallView(tester);
    await tester.pumpWidget(_settings(locale: const Locale('zh')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: _row, matching: find.text('「快捷指令」自动化')),
        findsOneWidget);
    expect(
        find.textContaining(
            'iPhone 不允许筷拍在你拍照时启动。新照片会在这些时候检查：你打开筷拍时；iOS '
            '给筷拍一小段后台时间时（时间由 iOS 决定，可能相隔几个小时）；「快捷指令」运行'
            '「检查新照片」时。每段后台时间大约 30 秒，用你自己的服务器时通常只够检查一张'
            '照片。在多任务界面上滑关闭筷拍后，就不会再有后台时间，直到你再次打开筷拍。'),
        findsOneWidget);
    await tester.pumpWidget(_settings(
        locale: const Locale('zh'),
        action: const CheckPhotosAction(available: false, iosMajor: 15)));
    await tester.pumpAndSettle();
    expect(
        find.textContaining(
            'iPhone 不允许筷拍在你拍照时启动。新照片会在你打开筷拍时，或 iOS 给筷拍一小段后台'
            '时间时检查（时间由 iOS 决定，可能相隔几个小时）。每段后台时间大约 30 秒，用你自己'
            '的服务器时通常只够检查一张照片。在多任务界面上滑关闭筷拍后，就不会再有后台时间，直到'
            '你再次打开筷拍。'),
        findsOneWidget);
    expect(find.textContaining('快捷指令'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}

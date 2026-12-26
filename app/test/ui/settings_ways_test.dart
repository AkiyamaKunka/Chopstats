/// Settings, as an impatient user meets it: what it says of a time stays
/// true while the page is open, a red line's button leads to the page that
/// puts it right, the daily summary is on the first screen, a tap on Back Up
/// Now is answered, and no word is broken at the largest text size.
library;

import 'dart:io';

import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/ui/large_text.dart';
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart';
import 'package:calorie_tracker/ui/screens/settings/subscription_page.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_theme_harness.dart';
import '../support/fake_cloud_transport.dart';
import 'fakes.dart';

final _en = AppLocalizationsEn();

class _BrokenIntake extends FakeIntake {
  @override
  Future<void> stop() async => throw StateError('the phone did not answer');
}

/// A backup the user starts comes to [answer], which the status shows.
class _Answers extends BackupCoordinator {
  _Answers(this.answer, SharedPreferences prefs)
      : super(
            dao: FakeDao(),
            transport: FakeCloudTransport(),
            prefs: prefs,
            tempDir: () async => Directory.systemTemp);
  final BackupState answer;
  @override
  late final ValueListenable<BackupStatus> status =
      ValueNotifier(BackupStatus(answer));
  @override
  Future<BackupState> backUpNow() async => answer;
}

void main() {
  setUpAll(loadIphoneFonts);

  Future<void> open(WidgetTester tester, FakeSettings settings,
          {Size size = const Size(390, 2600),
          double scale = 1,
          Locale locale = const Locale('en'),
          FakeIntake? intake,
          BackupCoordinator? backup,
          Listenable? turnOnWatch,
          Future<DateTime?> Function()? nextSummaryAt}) =>
      pumpApp(
          tester,
          Scaffold(
              body: SettingsScreen(
            settings: settings,
            analyzer: FakeAnalyzer(),
            dao: FakeDao(),
            photoIntake: intake,
            requestPhotoPermission: () async => true,
            turnOnWatch: turnOnWatch,
            openSystemSettings: () async {},
            nextSummaryAt: nextSummaryAt,
            lastBackgroundScan: () async => null,
            cloudBackup: backup,
          )),
          size: size,
          scale: scale,
          locale: locale);

  Finder nextSummary(String text) => find.descendant(
      of: find.byKey(const Key('nextSummaryRow')),
      matching: find.textContaining(text));

  testWidgets('the summary comes while Settings is open: Next Summary goes '
      'on to the one after it', (tester) async {
    final now = DateTime.now();
    final tonight = now.add(const Duration(minutes: 5));
    final after = DateTime(now.year, now.month, now.day + 9, 9, 0);
    var held = [tonight, after];
    await open(tester, FakeSettings(apiKey: 'k'),
        nextSummaryAt: () async => held.first);
    expect(nextSummary(':'), findsOneWidget);
    expect(nextSummary('9:00 AM'), findsNothing);
    held = [after]; // delivered: the phone has let go of it
    await tester.pump(const Duration(minutes: 6));
    await tester.pumpAndSettle();
    expect(nextSummary('9:00 AM'), findsOneWidget);
  });

  testWidgets('a wait that is over goes from the page by itself',
      (tester) async {
    final until = DateTime.now().add(const Duration(minutes: 20));
    final s = FakeSettings(apiKey: 'k', watcherEnabled: true)
      ..isQuotaPaused = true
      ..quotaPauseUntil = until;
    await open(tester, s);
    expect(find.byKey(const Key('photosPausedNotice')), findsOneWidget);
    s
      ..isQuotaPaused = false // as the store answers from then on
      ..quotaPauseUntil = null;
    await tester.pump(const Duration(minutes: 21));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('photosPausedNotice')), findsNothing);
  });

  testWidgets('Watch Camera Roll goes off even when stopping it fails',
      (tester) async {
    final s = FakeSettings(apiKey: 'k', watcherEnabled: true);
    await open(tester, s, intake: _BrokenIntake());
    await tester.tap(find.byKey(const Key('watcherToggle')));
    await tester.pumpAndSettle();
    expect(s.watcherEnabled, isFalse);
    expect(
        tester
            .widget<Switch>(find.byKey(const Key('watcherToggle')))
            .value,
        isFalse);
  });

  group('the red line of a paused scan leads to', () {
    Future<void> fix(WidgetTester tester, FakeSettings s, String label) async {
      await open(tester, s);
      final button = find.byKey(const Key('photosPausedFix'));
      expect(find.descendant(of: button, matching: find.text(label)),
          findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    FakeSettings paused(String kind) =>
        FakeSettings(apiKey: 'k', watcherEnabled: true)
          ..autoScanBlockedKind = kind
          ..autoScanBlockedUntil = DateTime.now().add(const Duration(hours: 3));

    testWidgets('the key page for a refused key', (tester) async {
      await fix(tester, paused('rejectedKey'), _en.typeApiKey);
      expect(find.byType(ApiKeyProviderPage), findsOneWidget);
    });

    testWidgets('the key page for a key that can\'t be sent', (tester) async {
      await fix(tester, paused('unsendableKey'), _en.typeApiKey);
      expect(find.byType(ApiKeyProviderPage), findsOneWidget);
    });

    testWidgets('the own server\'s page for its address', (tester) async {
      final s = FakeSettings(apiKey: 'k', watcherEnabled: true)
        ..provider = 'server'
        ..serverBaseUrl = 'http://192.168.1.5';
      await fix(tester, s, _en.typeSubscription);
      expect(find.byType(SubscriptionProviderPage), findsOneWidget);
    });

    testWidgets('AI Provider for an account without credit', (tester) async {
      await fix(tester, paused('billing'), _en.settingsRowAiProvider);
      expect(find.byType(ProviderSettingsPage), findsOneWidget);
    });
  });

  testWidgets('the daily summary\'s switch is on the first screen of a small '
      'phone, and its time with it', (tester) async {
    await open(tester, FakeSettings(apiKey: 'k'), size: const Size(375, 667));
    for (final key in ['aiProviderRow', 'summaryToggle', 'reportTimeTile']) {
      expect(tester.getRect(find.byKey(Key(key))).bottom, lessThan(667 - 49),
          reason: '$key is above the tab bar');
    }
  }, skip: !haveIphoneFonts);

  for (final scale in [1.0, 53 / 17]) {
    testWidgets('Today\'s button for Watch Camera Roll leads to its switch, '
        'in view on a small phone at text size ${scale.toStringAsFixed(1)}',
        (tester) async {
      final asked = ValueNotifier(0);
      addTearDown(asked.dispose);
      await open(tester, FakeSettings(apiKey: 'k'),
          size: const Size(375, 667),
          scale: scale,
          turnOnWatch: asked);
      asked.value++;
      await tester.pumpAndSettle();
      final row = tester.getRect(find.byKey(const Key('watcherToggle')));
      expect(row.top, greaterThan(0));
      expect(row.bottom, lessThan(667 - 49));
    });
  }

  testWidgets('the order: the service, the daily summary, Photos, the data, '
      'then the language', (tester) async {
    await open(tester, FakeSettings(apiKey: 'k'), size: const Size(390, 4000));
    final tops = [
      for (final key in [
        'aiProviderRow',
        'summaryToggle',
        'watcherToggle',
        'exportButton',
        'languageRow',
      ])
        tester.getTopLeft(find.byKey(Key(key))).dy,
    ];
    expect(tops, [...tops]..sort());
  });

  for (final (state, line) in [
    (BackupState.noAccount, _en.backupStatusNoAccount),
    (BackupState.failed, _en.backupStatusFailed),
  ]) {
    testWidgets('Back Up Now with ${state.name} says why', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final b = _Answers(state, await SharedPreferences.getInstance());
      addTearDown(b.stop);
      await open(tester, FakeSettings(apiKey: 'k'), backup: b);
      expect(find.widgetWithText(SnackBar, line), findsNothing);
      await tester.tap(find.byKey(const Key('backupNowRow')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SnackBar, line), findsOneWidget);
    });
  }

  // English: Chinese breaks between any two characters.
  testWidgets('no word is broken at the largest text size on a 320 pt phone',
      (tester) async {
    await open(tester, FakeSettings(apiKey: 'k', watcherEnabled: true),
        size: const Size(320, 9000), scale: 53 / 17);
    expect(find.text(_en.settingsRowBackgroundScan), findsOneWidget);
    final broken = <String>[];
    for (final e in find
        .descendant(
            of: find.byType(SettingsScreen), matching: find.byType(RichText))
        .evaluate()) {
      final box = e.renderObject! as RenderParagraph;
      final text = box.text.toPlainText();
      for (final word in RegExp('[A-Za-z]{2,}').allMatches(text)) {
        final lines = {
          for (final b in box.getBoxesForSelection(TextSelection(
              baseOffset: word.start, extentOffset: word.end)))
            b.top.round(),
        };
        if (lines.length > 1) broken.add(word[0]!);
      }
    }
    expect(broken, isEmpty);
    expect(tester.takeException(), isNull);
  }, skip: !haveIphoneFonts);

  testWidgets('wholeWordStyle leaves text alone that fits, and at the '
      'ordinary sizes', (tester) async {
    late BuildContext context;
    Future<void> at(double scale) => pumpApp(
        tester,
        Builder(builder: (c) {
          context = c;
          return const SizedBox();
        }),
        scale: scale);
    const style = TextStyle(fontSize: 17);
    double size(String text, double width) =>
        wholeWordStyle(context, text, style, width: width)!.fontSize!;
    await at(3);
    final word = textWidth(context, 'Background', style);
    expect(size('Background', word + 2), 17);
    expect(size('Background', word * 0.9), closeTo(17 * 0.9, 0.2));
    expect(size('Back Back Back Back', word), 17, reason: 'it wraps');
    expect(size('后台扫描的时间由系统决定后台扫描的时间', word), 17);
    expect(size('at https://server.example.com', word), 17,
        reason: 'an address breaks where it must');
    await at(1);
    expect(size('Background', 10), 17);
  });
}

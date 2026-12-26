// Today's photo row while Watch Camera Roll cannot log anything: a pause
// that was already there when the app was opened (the daily limit, a refused
// key), or a phone that shows the app only some of the photos. No scan runs
// then, so nothing reached the row, and Today was an empty day without a
// word. The row's other states are in today_scan_row_test.dart.
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/scan_status.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/auto_scan_paused.dart';
import 'package:calorie_tracker/ui/background_glue.dart' show tellPhotoAccess;
import 'package:calorie_tracker/ui/screens/settings/profile_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo/watcher_test.dart' show FakePhotoLibrary;
import '../support/app_theme_harness.dart';
import 'fakes.dart';

const _row = Key('photoScanRow');
const _text = Key('photoScanText');
const _caption = Key('photoScanCaption');
const _provider = Key('photoScanOpenProvider');
const _profile = Key('photoScanOpenProfile');
const _access = Key('photoScanFixAccess');

Future<void> _pumpMotion(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(AppMotion.standard + const Duration(milliseconds: 50));
}

String _textOf(WidgetTester tester, Key key) =>
    tester.widget<Text>(find.byKey(key)).data!;

void main() {
  setUpAll(loadIphoneFonts);

  AnalysisErrorKind? held;
  late FakeSettings settings;
  late PhotoScanStatus status;
  setUp(() {
    held = null;
    settings = FakeSettings(apiKey: 'k', watcherEnabled: true);
    status = PhotoScanStatus(
        held: () => held, watching: () => settings.watcherEnabled);
  });

  void pause(AnalysisErrorKind kind) {
    final until = DateTime.now().add(const Duration(hours: 40));
    held = kind;
    if (kind == AnalysisErrorKind.quotaPaused) {
      settings
        ..isQuotaPaused = true
        ..quotaPauseUntil = until;
    } else {
      settings
        ..autoScanBlockedKind = kind.name
        ..autoScanBlockedUntil = until;
    }
    status.refresh();
  }

  Widget today(
          {VoidCallback? onProvider,
          VoidCallback? onProfile,
          Future<void> Function()? onAccess}) =>
      Scaffold(
          body: TodayScreen(
              dao: FakeDao(),
              scanStatus: status,
              onRetryScan: () async {},
              onOpenAiProvider: onProvider,
              onOpenDietaryProfile: onProfile,
              onFixPhotoAccess: onAccess,
              settings: settings));

  for (final (lang, title, why) in const [
    (
      'en',
      'Automatic logging is paused',
      "Today's limit of your AI service is used up. Your photos are kept. "
          'Next try: '
    ),
    ('zh', '自动记录已暂停', 'AI 服务今天的额度已用完。照片都会保留。下次自动再试：'),
  ]) {
    testWidgets('$lang: the daily limit was hit before the app was opened: '
        'Today says so, and it goes by itself', (tester) async {
      pause(AnalysisErrorKind.quotaPaused);
      await pumpApp(tester, today(onProvider: () {}), locale: Locale(lang));
      expect(_textOf(tester, _text), title);
      expect(_textOf(tester, _caption), startsWith(why));
      expect(find.byKey(_provider), findsNothing,
          reason: 'only time ends the daily limit');

      held = null;
      settings.isQuotaPaused = false;
      status.refresh();
      await _pumpMotion(tester);
      expect(find.byKey(_row), findsNothing);
    });
  }

  testWidgets('a refused key: the reason, and AI Provider one tap away',
      (tester) async {
    var opened = 0;
    await pumpApp(tester, today(onProvider: () => opened++));
    expect(find.byKey(_row), findsNothing);
    pause(AnalysisErrorKind.rejectedKey);
    await _pumpMotion(tester);
    expect(_textOf(tester, _caption),
        startsWith('The AI service rejected your API key.'));
    expect(
        find.descendant(
            of: find.byKey(_provider), matching: find.text('AI Provider')),
        findsOneWidget);
    await tester.tap(find.byKey(_provider));
    expect(opened, 1);
  });

  // The title has said it is paused, and the button leads to the fix.
  test('Today gives the reason in few words, whatever it is', () {
    for (final (lang, longest) in const [('en', 160), ('zh', 75)]) {
      final l = lookupAppLocalizations(Locale(lang));
      for (final kind in const [
        'rejectedKey', 'unsendableKey', 'regionBlocked', 'billing', //
        'accountBlocked', 'profileTooLong', 'badModel', 'modelRefused',
        'serverNotReady', 'quotaPaused',
      ]) {
        if (kind == 'quotaPaused') {
          settings
            ..isQuotaPaused = true
            ..quotaPauseUntil = DateTime.now().add(const Duration(hours: 40));
        } else {
          settings
            ..isQuotaPaused = false
            ..autoScanBlockedKind = kind
            ..autoScanBlockedUntil =
                DateTime.now().add(const Duration(hours: 40));
        }
        final short = autoScanPausedShort(l, settings)!;
        expect(short.length, lessThanOrEqualTo(longest), reason: short);
        expect(short, contains(lang == 'zh' ? '照片都会保留' : 'photos are kept'));
        expect(short, isNot(contains(l.settingsRowWatch)), reason: short);
        expect(autoScanPausedText(l, settings), contains(l.settingsRowWatch),
            reason: 'Settings keeps the full line');
      }
    }
  });

  testWidgets('photos known to wait for a refused key get the same button',
      (tester) async {
    await pumpApp(tester, today(onProvider: () {}));
    final scan = status.begin(expected: ['a', 'b']);
    status.finished('a', ScanVerdict.waiting,
        kind: AnalysisErrorKind.rejectedKey);
    scan.end();
    pause(AnalysisErrorKind.rejectedKey);
    await _pumpMotion(tester);
    expect(_textOf(tester, _text), '1 photo is not checked yet.');
    expect(find.byKey(_provider), findsOneWidget);
    expect(find.byKey(const Key('photoScanRetry')), findsNothing);
  });

  testWidgets('a dietary profile that is too long is fixed on its own page, '
      'not in AI Provider', (tester) async {
    var opened = 0;
    pause(AnalysisErrorKind.profileTooLong);
    await pumpApp(
        tester, today(onProvider: () {}, onProfile: () => opened++));
    expect(_textOf(tester, _caption), contains('Dietary Profile'));
    expect(find.byKey(_provider), findsNothing);
    expect(
        find.descendant(
            of: find.byKey(_profile), matching: find.text('Dietary Profile')),
        findsOneWidget);
    await tester.tap(find.byKey(_profile));
    expect(opened, 1);
  });

  testWidgets('an own server without https while the daily limit holds too: '
      'the reason is the address, and so is the button', (tester) async {
    settings
      ..provider = 'server'
      ..serverBaseUrl = 'http://192.0.2.7';
    pause(AnalysisErrorKind.quotaPaused);
    await pumpApp(tester, today(onProvider: () {}));
    expect(_textOf(tester, _caption), contains('https'));
    expect(find.byKey(_provider), findsOneWidget);
  });

  testWidgets('with Watch Camera Roll off, or no key at all, the row is not '
      'there', (tester) async {
    pause(AnalysisErrorKind.rejectedKey);
    await settings.update(watcherEnabled: false);
    await pumpApp(tester, today(onProvider: () {}));
    expect(find.byKey(_row), findsNothing);

    // Nothing is set up: Today and Settings ask for a key themselves.
    await settings.update(watcherEnabled: true);
    settings
      ..autoScanBlockedKind = null
      ..autoScanBlockedUntil = null;
    held = AnalysisErrorKind.none;
    status.refresh();
    await _pumpMotion(tester);
    expect(find.byKey(_row), findsNothing);
  });

  for (final (lang, line, inPlace, inSettings) in const [
    (
      'en',
      'Chopstats can\'t see all your photos, so new photos are not logged '
          'automatically.',
      'Allow access to all photos',
      'Open system settings'
    ),
    ('zh', null, '允许访问所有照片', '打开系统设置'),
  ]) {
    testWidgets('$lang: only some photos are shared with the app: Today says '
        'so, with the way to share them all', (tester) async {
      final semantics = tester.ensureSemantics();
      var fixes = 0;
      await pumpApp(tester, today(onAccess: () async => fixes++),
          locale: Locale(lang));
      status.blind = true;
      await _pumpMotion(tester);
      final iPhone = defaultTargetPlatform == TargetPlatform.iOS;
      if (line != null) {
        expect(
            _textOf(tester, _text),
            iPhone
                ? '$line Allow access to all photos in the Settings app.'
                : line);
      }
      final button = iPhone ? inSettings : inPlace;
      expect(
          tester
              .getSemantics(find.byKey(const Key('photoScanLine')))
              .flagsCollection
              .isLiveRegion,
          isTrue);
      expect(
          find.descendant(of: find.byKey(_access), matching: find.text(button)),
          findsOneWidget);
      await tester.tap(find.byKey(_access));
      expect(fixes, 1);

      status.blind = false;
      await _pumpMotion(tester);
      expect(find.byKey(_row), findsNothing);
      semantics.dispose();
    },
        variant: const TargetPlatformVariant(
            {TargetPlatform.iOS, TargetPlatform.android}));
  }

  test('the watcher tells what the phone says of its photo access, when it '
      'starts and when it is asked again; switched off, nothing', () async {
    SharedPreferences.setMockInitialValues({});
    bool? access = false;
    final intake = LibraryPhotoIntake(
        library: FakePhotoLibrary(),
        lookbackDays: () => 2,
        fullAccess: () async => access,
        scanStatus: status);
    await intake.start();
    expect(status.blind, isTrue);
    access = null; // the phone does not say
    await tellPhotoAccess(intake);
    expect(status.blind, isTrue);
    access = true;
    await tellPhotoAccess(intake);
    expect(status.blind, isFalse);
    access = false;
    await tellPhotoAccess(intake);
    expect(status.blind, isTrue);
    await intake.stop();
    expect(status.blind, isFalse);
  });

  group('in the app', () {
    Future<void> launch(WidgetTester tester,
        {Future<void> Function()? openSettings}) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(CalorieTrackerApp(
          services: UiServices(
        dao: FakeDao(),
        analyzer: FakeAnalyzer(),
        executor: FakeExecutor(),
        settings: settings,
        settingsChanges: settings,
        picker: FakePicker(),
        photoIntake: FakeIntake(),
        requestPhotoPermission: () async => true,
        photoScanStatus: status,
        openSystemSettings: openSettings,
        hashPhoto: hashPhotoHere,
      )));
      await tester.pumpAndSettle();
    }

    testWidgets('the button opens the page behind Settings\' AI Provider row',
        (tester) async {
      pause(AnalysisErrorKind.rejectedKey);
      await launch(tester);
      await tester.tap(find.byKey(_provider));
      await tester.pumpAndSettle();
      expect(find.byType(ProviderSettingsPage), findsOneWidget);
    });

    testWidgets('and the one behind its Dietary Profile row', (tester) async {
      pause(AnalysisErrorKind.profileTooLong);
      await launch(tester);
      await tester.tap(find.byKey(_profile));
      await tester.pumpAndSettle();
      expect(find.byType(ProfileSettingsPage), findsOneWidget);
    });

    testWidgets('full access: system settings on iPhone, Android\'s own '
        'dialog there', (tester) async {
      var opened = 0, asked = 0;
      debugReselectPhotoAccess = () async {
        asked++;
        return PhotoAccessFix.answered;
      };
      addTearDown(() => debugReselectPhotoAccess = null);
      status.blind = true;
      await launch(tester, openSettings: () async => opened++);
      await tester.tap(find.byKey(_access));
      await tester.pumpAndSettle();
      final iPhone = defaultTargetPlatform == TargetPlatform.iOS;
      expect((opened, asked), iPhone ? (1, 0) : (0, 1));
    },
        variant: const TargetPlatformVariant(
            {TargetPlatform.iOS, TargetPlatform.android}));
  });
}

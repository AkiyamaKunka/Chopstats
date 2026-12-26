// The app shell in the mainland edition (core/mainland_edition.dart): its one
// dialog of its own, before anything else the shell asks, and a setup link
// that sets nothing up.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart' show IntakePhoto;
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:calorie_tracker/services/backup/backup_prefs.dart';
import 'package:calorie_tracker/services/backup/cloud_backup_channel.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/ai_consent.dart' show SharedPhotoConsentGate;
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/background_glue.dart' show aiSendGateFor;
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/mainland_notice.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart'
    show privacyPolicyUri;
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;
import '../support/app_theme_harness.dart' show pumpApp;
import '../support/fake_cloud_transport.dart';
import '../support/mainland.dart';
import 'fakes.dart';

AppLocalizations _l(String lang) => lookupAppLocalizations(Locale(lang));

Future<void> _launch(WidgetTester tester, UiServices services,
    {String lang = 'en'}) async {
  await tester.pumpWidget(MaterialApp(
    locale: Locale(lang),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: HomeShell(services: services),
  ));
  await tester.pumpAndSettle();
}

/// Qwen in use, allowed under the consent text from before versions were
/// recorded: the shell asks the consent-update question at launch.
FakeSettings _olderGrant() => FakeSettings(keys: {'qwen': 'k'})
  ..provider = 'qwen'
  ..aiConsent = {'qwen'}
  ..aiConsentVersions = {};

const _key = 'k1234567890abcdef';
final _link = Uri.parse('bitewise://setup?server=https%3A%2F%2F10.0.0.7'
    '&key=$_key&backend=claude');

final _consentUpdate = find.byKey(const Key('aiConsentUpdateDialog'));
final _consentUpdateNotNow = find.byKey(const Key('aiConsentUpdateNotNow'));

void main() {
  tearDown(() => debugMainlandEditionOverride = null);

  group('the first dialog', () {
    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({BackupPrefs.kNoticeSeen: true});
      prefs = await SharedPreferences.getInstance();
    });

    final dialog = find.byKey(const Key('mainlandNotice'));
    final ok = find.byKey(const Key('mainlandNoticeOk'));

    UiServices services(FakeSettings settings,
            {Listenable? changes,
            BackupCoordinator? backup,
            SharedPhotoConsentGate? shares,
            bool setUpKept = false,
            Uri? link}) =>
        UiServices(
          dao: FakeDao(),
          analyzer: FakeAnalyzer(),
          executor: FakeExecutor(),
          settings: settings,
          picker: FakePicker(),
          requestPhotoPermission: () async => true,
          settingsChanges: changes,
          mainlandNotice: mainlandNotice(prefs, setUpKept: () => setUpKept),
          cloudBackup: backup,
          sharedPhotoConsent: shares,
          initialSetupLink: link == null ? null : () async => link,
        );

    FakeSettings qwen({String key = 'k'}) =>
        FakeSettings(keys: {'qwen': key})..provider = 'qwen';

    for (final lang in ['zh', 'en']) {
      final l = _l(lang);

      testWidgets('[$lang] comes once, at the first launch, and only its '
          'button closes it', (tester) async {
        debugMainlandEditionOverride = true;
        await _launch(tester, services(qwen(key: '')), lang: lang);
        expect(dialog, findsOneWidget);
        for (final text in [
          l.firstLaunchTitleMainland,
          l.firstLaunchBodyMainland,
          l.settingsRowPrivacy,
          l.firstLaunchButtonMainland,
        ]) {
          expect(find.descendant(of: dialog, matching: find.text(text)),
              findsOneWidget);
        }
        await tester.tapAt(const Offset(4, 4)); // beside it
        await tester.pumpAndSettle();
        expect(dialog, findsOneWidget);
        expect(prefs.containsKey(mainlandNoticeSeenPrefsKey), isFalse,
            reason: 'it was not closed yet');

        await tester.tap(ok);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(prefs.getBool(mainlandNoticeSeenPrefsKey), isTrue);

        // Never again: a return to the app, or a later launch.
        final shell =
            tester.state(find.byType(HomeShell)) as WidgetsBindingObserver;
        shell.didChangeAppLifecycleState(AppLifecycleState.paused);
        shell.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        await tester.pumpWidget(const SizedBox());
        await _launch(tester, services(qwen(key: '')), lang: lang);
        expect(dialog, findsNothing);
      });

      testWidgets('[$lang] says that the AI service set up before is kept, to '
          'a user who had one', (tester) async {
        debugMainlandEditionOverride = true;
        await _launch(tester, services(qwen(key: ''), setUpKept: true),
            lang: lang);
        expect(
            find.text('${l.firstLaunchBodyMainland}\n\n'
                '${l.firstLaunchKeptMainland}'),
            findsOneWidget);
      });
    }

    testWidgets('outside the edition there is none, and nothing about it is '
        'stored', (tester) async {
      debugMainlandEditionOverride = false;
      final before = prefs.getKeys();
      final changes = ValueNotifier(0);
      await _launch(tester, services(qwen(), changes: changes));
      changes.value++;
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(prefs.getKeys(), before);
    });

    testWidgets('one question at a time: then the consent update, then the '
        'backup offer and what a setup link gets', (tester) async {
      debugMainlandEditionOverride = true;
      final backup = BackupCoordinator(
          dao: FakeDao(),
          transport: FakeCloudTransport()..state = CloudState.unavailable,
          prefs: prefs,
          tempDir: () async => Directory.systemTemp);
      final offer = find.text(_l('en').backupRestoreTitle);
      final refused = find.text(_l('en').setupLinkMainland);
      await _launch(
          tester, services(_olderGrant(), backup: backup, link: _link));
      backup.prompt.value = RestoreOfferPrompt(
          BackupCandidate(
              kRecordsFileName,
              BackupHeader(
                  kind: BackupKind.records,
                  installId: 'fedcba9876543210fedcba9876543210',
                  seq: 3,
                  meals: 412,
                  exportedAt: '2026-11-01T08:00:00.000Z')),
          0);
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      for (final other in [_consentUpdate, offer, refused]) {
        expect(other, findsNothing, reason: 'the first dialog is open');
      }

      await tester.tap(ok);
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(_consentUpdate, findsOneWidget);
      for (final other in [offer, refused]) {
        expect(other, findsNothing, reason: 'the consent update is open');
      }

      await tester.tap(_consentUpdateNotNow);
      await tester.pumpAndSettle();
      expect(_consentUpdate, findsNothing);
      expect(offer, findsOneWidget);
      expect(refused, findsOneWidget);
      await tester.tap(find.byKey(const Key('backupNotNow')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await backup.stop();
    });

    testWidgets("a photo shared into the app is asked about after it",
        (tester) async {
      debugMainlandEditionOverride = true;
      final settings = qwen()..aiConsent = {};
      final shares = SharedPhotoConsentGate(settings);
      final input = StreamController<IntakePhoto>();
      final passed = <String>[];
      final sub =
          shares.gate(input.stream).listen((p) => passed.add(p.assetId));
      input.add(IntakePhoto(Uint8List.fromList([1]), 'shared', 'a.jpg'));
      await _launch(tester, services(settings, shares: shares));
      final question = find.byKey(const Key('aiConsentDialog'));
      expect(dialog, findsOneWidget);
      expect(question, findsNothing);
      await tester.tap(ok);
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(question, findsOneWidget);
      await tester.tap(find.byKey(const Key('aiConsentAllow')));
      await tester.pumpAndSettle();
      expect(passed, ['shared']);
      // Not awaited: that never ends in a widget test's own time.
      unawaited(sub.cancel());
    });

    testWidgets('the edition comes on while the app is open: at once over a '
        'tab, else when the screen on top is closed', (tester) async {
      for (final open in [false, true]) {
        debugMainlandEditionOverride = null;
        await prefs.remove(mainlandNoticeSeenPrefsKey);
        await tester.pumpWidget(const SizedBox());
        final changes = ValueNotifier(0);
        await _launch(tester, services(qwen(), changes: changes));
        expect(dialog, findsNothing);
        final navigator =
            Navigator.of(tester.element(find.byType(HomeShell)));
        if (open) {
          unawaited(navigator.push(MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('a screen')))));
          await tester.pumpAndSettle();
        }
        debugMainlandEditionOverride = true;
        changes.value++;
        await tester.pumpAndSettle();
        if (open) {
          expect(dialog, findsNothing, reason: 'not over another screen');
          navigator.pop();
          await tester.pumpAndSettle();
        }
        expect(dialog, findsOneWidget);
        await tester.tap(ok);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
      }
    });

    testWidgets('the privacy policy opens in the browser; if it does not, '
        'the dialog says where it is', (tester) async {
      final semantics = tester.ensureSemantics();
      for (final lang in ['zh', 'en']) {
        final l = _l(lang);
        for (final (opens, browser) in <(bool, Future<bool> Function())>[
          (true, () async => true),
          (false, () async => false),
          (false, () async => throw StateError('no browser')),
        ]) {
          final opened = <Uri>[];
          await tester.pumpWidget(MaterialApp(
            key: UniqueKey(),
            locale: Locale(lang),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(),
          ));
          unawaited(showMainlandNotice(tester.element(find.byType(Scaffold)),
              openUrl: (page) {
            opened.add(page);
            return browser();
          }));
          await tester.pumpAndSettle();
          final link = find.byKey(const Key('mainlandNoticePrivacy'));
          final said = tester.getSemantics(link).getSemanticsData();
          expect(said.label, l.settingsRowPrivacy);
          expect(said.flagsCollection.isLink, isTrue);
          expect(said.flagsCollection.isButton, isFalse);
          await tester.tap(link);
          await tester.pumpAndSettle();
          expect(opened, [privacyPolicyUri]);
          expect(
              find.textContaining(l.privacyOpenFailed('$privacyPolicyUri')),
              opens ? findsNothing : findsOneWidget);
          expect(dialog, findsOneWidget, reason: 'still to be closed');
        }
      }
      semantics.dispose();
    });

    test('its words name no other company', () {
      for (final lang in ['zh', 'en']) {
        final l = _l(lang);
        for (final text in [
          l.firstLaunchTitleMainland,
          l.firstLaunchBodyMainland,
          l.firstLaunchKeptMainland,
          l.firstLaunchButtonMainland,
        ]) {
          expect(foreignIn(text), isEmpty);
        }
      }
    });
  });

  // The real settings, as the edition changes which service is in use.
  group('Watch Camera Roll, turned on for Gemini', () {
    final l = _l('en');
    final question = find.byKey(const Key('aiConsentDialog'));
    late AppSettings app;
    late FakeIntake intake;
    late List<String> passed; // photos shared into the app, once let through

    Future<void> tap(WidgetTester tester, Finder what) async {
      await tester.tap(what);
      await tester.pumpAndSettle();
    }

    Future<void> tab(WidgetTester tester, String name) => tap(
        tester,
        find.descendant(
            of: find.byType(NavigationBar), matching: find.text(name)));

    /// The first start in the edition, its first dialog closed.
    Future<void> start(WidgetTester tester,
        {required bool qwenKey, bool sharedPhoto = false}) async {
      debugMainlandEditionOverride = true;
      SharedPreferences.setMockInitialValues({
        BackupPrefs.kNoticeSeen: true,
        'settings.provider': 'gemini',
        'settings.watcher_enabled': true,
        'settings.ai_consent_routes': <String>['gemini'],
        'settings.meal_logged': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final keys = MemoryKeyStore()
        ..data.addAll({
          'gemini_api_key': 'gemini-key',
          if (qwenKey) 'qwen_api_key': 'qwen-key',
        });
      app = (await tester.runAsync(
          () => AppSettings.load(prefs: prefs, keyStore: keys)))!;
      final store = createSettingsStore(app);
      final shares = SharedPhotoConsentGate(store);
      passed = [];
      shares
          .gate(Stream.fromIterable([
            if (sharedPhoto)
              IntakePhoto(Uint8List.fromList([1]), 'shared', 'a.jpg'),
          ]))
          .listen((photo) => passed.add(photo.assetId));
      intake = FakeIntake()..started = true;
      await pumpApp(
          tester,
          HomeShell(
              services: UiServices(
            dao: FakeDao(),
            analyzer: FakeAnalyzer(),
            executor: FakeExecutor(),
            settings: store,
            settingsChanges: app,
            picker: FakePicker(),
            photoIntake: intake,
            sharedPhotoConsent: shares,
            requestPhotoPermission: () async => true,
            mainlandNotice: mainlandNotice(prefs),
          )),
          size: const Size(390, 6000));
      expect(question, findsNothing, reason: 'the first dialog is open');
      await tap(tester, find.byKey(const Key('mainlandNoticeOk')));
    }

    /// The question is open and says that the camera roll goes; nothing has
    /// gone yet.
    void expectAsked() {
      expect(question, findsOneWidget);
      expect(
          find.textContaining(l.watcherDisclosureBodyMainland(
              'Qwen 通义千问', app.lookbackDays)),
          findsOneWidget);
      expect(aiSendGateFor(app).allowed(), isFalse);
      expect(intake.backfillScans, 0);
    }

    testWidgets("with a key of Qwen's: Qwen is asked about, and gets the "
        'photos that waited once it is allowed', (tester) async {
      await start(tester, qwenKey: true);
      expectAsked();
      await tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect((aiSendGateFor(app).allowed(), app.watcherEnabled), (true, true));
      expect(intake.backfillScans, 1);
      await tester.pump(const Duration(seconds: 15)); // Today reloads

      // Stop Sharing is an answer: it is not followed by the question.
      await tab(tester, l.tabSettings);
      await tap(tester, find.text(l.aiStopSharingRow('Qwen 通义千问')));
      await tap(tester, find.byKey(const Key('aiStopSharingConfirm')));
      expect((app.hasAiConsent('qwen'), app.watcherEnabled), (false, false));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('Not now switches it off, and Settings shows that',
        (tester) async {
      await start(tester, qwenKey: true);
      expectAsked();
      await tap(tester, find.byKey(const Key('aiConsentNotNow')));
      expect((aiSendGateFor(app).allowed(), app.watcherEnabled),
          (false, false));
      expect((intake.started, intake.backfillScans), (false, 0));
      expect(find.text(l.diagBgStopWatcherOff), findsOneWidget);
      await tab(tester, l.tabSettings);
      expect(
          tester.widget<Switch>(find.byKey(const Key('watcherToggle'))).value,
          isFalse);
    });

    testWidgets('a photo shared into the app waits for that answer, and '
        'after Allow it has no question of its own', (tester) async {
      await start(tester, qwenKey: true, sharedPhoto: true);
      expectAsked();
      expect(passed, isEmpty);
      await tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect(find.byType(AlertDialog), findsNothing);
      expect(passed, ['shared']);
      await tester.pump(const Duration(seconds: 15));
    });

    testWidgets('the App Store country goes back while the question is open: '
        'Not now to Qwen leaves it on for Gemini', (tester) async {
      await start(tester, qwenKey: true);
      debugMainlandEditionOverride = false;
      await tap(tester, find.byKey(const Key('aiConsentNotNow')));
      expect((app.provider.name, app.watcherEnabled, intake.started),
          ('gemini', true, true));
    });

    for (final from in ['Settings', 'Today']) {
      testWidgets('with a key typed only now, from $from: asked once the user '
          'is back', (tester) async {
        await start(tester, qwenKey: false);
        expect(question, findsNothing, reason: 'nothing could be sent');
        if (from == 'Settings') {
          await tab(tester, l.tabSettings);
          await tap(tester, find.byKey(const Key('aiProviderRow')));
          await tap(tester, find.byKey(const Key('apiKeyTypeRow')));
        } else {
          await tap(tester, find.text(l.setUpAi));
        }
        await tester.enterText(find.byKey(const Key('apiKeyField')), 'k');
        await tester.pumpAndSettle();
        while (find.byType(BackButton).evaluate().isNotEmpty) {
          expect(question, findsNothing, reason: 'still being set up');
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
        expectAsked();
      });
    }
  });

  group('a setup link', () {
    final question = find.byKey(const Key('setupLinkConfirm'));

    late StreamController<Uri> links;
    setUp(() => links = StreamController<Uri>.broadcast());
    tearDown(() => links.close());

    UiServices services(FakeSettings settings) => UiServices(
          dao: FakeDao(),
          analyzer: FakeAnalyzer(),
          executor: FakeExecutor(),
          settings: settings,
          picker: FakePicker(),
          requestPhotoPermission: () async => true,
          setupLinks: links.stream,
        );

    FakeSettings qwen() =>
        FakeSettings(keys: {'qwen': 'k'})..provider = 'qwen';

    void expectNothingSaved(FakeSettings settings) {
      expect(settings.provider, 'qwen');
      expect(settings.serverSetups, isEmpty);
      expect(settings.serverBaseUrl, '');
      expect(settings.aiConsentWrites, isEmpty);
      expect(settings.updateCalls, 0);
    }

    for (final lang in ['zh', 'en']) {
      testWidgets('[$lang] says once that there is no such service, and '
          'saves nothing', (tester) async {
        debugMainlandEditionOverride = true;
        final settings = qwen();
        await _launch(tester, services(settings), lang: lang);
        links
          ..add(_link)
          ..add(_link);
        await tester.pumpAndSettle();
        expect(question, findsNothing);
        final said = find.text(_l(lang).setupLinkMainland);
        expect(said, findsOneWidget);
        expectNothingSaved(settings);
        // Said once, and the tab is the one it was.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(said, findsNothing);
        expect(find.byKey(const Key('addMealFab')), findsOneWidget);
      });
    }

    testWidgets('one that would set nothing up anyway gets the same answer; '
        'one that is not ours stays ignored', (tester) async {
      debugMainlandEditionOverride = true;
      final settings = qwen();
      await _launch(tester, services(settings));
      links.add(Uri.parse('ShareMedia-app://dataUrl=x'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      links.add(Uri.parse('bitewise://setup?server=ftp%3A%2F%2Fx&key=$_key'));
      await tester.pumpAndSettle();
      expect(find.text(_l('en').setupLinkMainland), findsOneWidget);
      expect(find.text(_l('en').setupLinkInvalid), findsNothing);
      expectNothingSaved(settings);
    });

    testWidgets('while its question is open the edition comes on: the answer '
        'saves nothing', (tester) async {
      final settings = qwen();
      await _launch(tester, services(settings));
      links.add(_link);
      await tester.pumpAndSettle();
      expect(question, findsOneWidget);
      debugMainlandEditionOverride = true;
      await tester.tap(question);
      await tester.pumpAndSettle();
      expect(find.text(_l('en').setupLinkMainland), findsOneWidget);
      expect(find.text(_l('en').setupLinkDone), findsNothing);
      expectNothingSaved(settings);
    });

    testWidgets('while it waits for another question the edition comes on: '
        'it does not ask', (tester) async {
      final settings = _olderGrant();
      await _launch(tester, services(settings));
      expect(_consentUpdate, findsOneWidget);
      links.add(_link);
      await tester.pumpAndSettle();
      debugMainlandEditionOverride = true;
      expect(find.byType(SnackBar), findsNothing,
          reason: 'it waits for the open question');
      await tester.tap(_consentUpdateNotNow);
      await tester.pumpAndSettle();
      expect(question, findsNothing);
      expect(find.text(_l('en').setupLinkMainland), findsOneWidget);
      expectNothingSaved(settings);
    });
  });
}

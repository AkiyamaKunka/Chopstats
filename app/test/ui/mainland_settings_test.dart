// Settings in the mainland edition (core/mainland_edition.dart): one AI
// service, no server of the user's own, no restaurant lookups. Outside the
// edition every page is as it was; each test here shows both.
import 'package:calorie_tracker/core/ai_consent.dart';
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/ai_consent.dart'
    show askAiConsentUpdate, confirmAiRecipientChange;
import 'package:calorie_tracker/ui/ai_setup.dart' show openAiSetup;
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/restaurant_assist_controls.dart';
import 'package:calorie_tracker/ui/screens/diagnostics_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/about_section.dart';
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart';
import 'package:calorie_tracker/ui/screens/settings/background_scan_page.dart';
import 'package:calorie_tracker/ui/screens/settings/subscription_page.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/services.dart' show SettingsStore;
import 'package:calorie_tracker/ui/widgets/grouped.dart' show GroupedRow;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;
import '../support/app_theme_harness.dart' show pumpApp;
import '../support/mainland.dart';
import 'fakes.dart';

const _tall = Size(390, 4000);

const _apiKeyRow = Key('apiKeyTypeRow');
const _serverRow = Key('subscriptionTypeRow');

AppLocalizations _l(String lang) => lookupAppLocalizations(Locale(lang));

/// The restaurant assist wired up, for OpenRouter.
RestaurantAssistControls _controls() => RestaurantAssistControls(
    lookupSupport: () => const LookupSupport(
        supported: true,
        recipient: LookupRecipient.openrouter,
        locationAllowed: true),
    clearLearnedPlaces: () async => true,
    consentNeeded: ValueNotifier(null),
    lookupsDiagnostics: () async =>
        const RestaurantLookupsDiagnostics(today: 1, cap: 20));

FakeSettings _qwen({String key = 'k'}) => FakeSettings(keys: {'qwen': key})
  ..provider = 'qwen';

Future<void> _settings(WidgetTester tester, FakeSettings settings,
        {String lang = 'zh',
        RestaurantAssistControls? assist,
        Size size = _tall}) =>
    pumpApp(
        tester,
        Scaffold(
            body: SettingsScreen(
          key: UniqueKey(),
          settings: settings,
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          photoIntake: FakeIntake(),
          lastBackgroundScan: () async => null,
          restaurantAssist: assist,
        )),
        size: size,
        locale: Locale(lang));

/// What the page's rows say, titles only.
List<String> _rows(WidgetTester tester) => [
      for (final row in tester.widgetList<GroupedRow>(find.byType(GroupedRow)))
        row.title,
    ];

void main() {
  tearDown(() {
    debugMainlandEditionOverride = null;
    debugMainlandEditionReleasedOverride = null;
    mainlandStoreAnswer = null;
  });

  for (final lang in ['zh', 'en']) {
    final l = _l(lang);

    testWidgets('[$lang] the API key page lists the services of the edition '
        'only, without a note', (tester) async {
      for (final on in [false, true]) {
        debugMainlandEditionOverride = on;
        await pumpApp(tester,
            ApiKeyProviderPage(key: UniqueKey(), settings: _qwen()),
            size: _tall, locale: Locale(lang));
        expect(_rows(tester), [
          for (final (id, name, _) in kApiKeyChoices)
            if (!on || id == 'qwen') name,
        ]);
        expect(
            find.text(on ? l.apiProviderFooterMainland : l.apiProviderFooter),
            findsOneWidget);
        final qwen = tester
            .widget<GroupedRow>(find.byKey(const Key('providerChoice-qwen')));
        expect(qwen.selected, isTrue);
        expect(qwen.value, on ? isNull : noteLabel(l, 'direct'));
        expect(find.byKey(const Key('apiKeyField')), findsOneWidget);
        if (on) expectNothingForeign(tester, 'the API key page');
      }
    });

    testWidgets('[$lang] AI Provider: an API key, and no server of the '
        "user's own", (tester) async {
      for (final on in [false, true]) {
        debugMainlandEditionOverride = on;
        await pumpApp(
            tester,
            ProviderSettingsPage(
                key: UniqueKey(), settings: _qwen(), analyzer: FakeAnalyzer()),
            size: _tall,
            locale: Locale(lang));
        expect(find.byKey(_apiKeyRow), findsOneWidget);
        expect(find.byKey(_serverRow), on ? findsNothing : findsOneWidget);
        expect(
            find.text(
                on ? l.apiProviderFooterMainland : l.connectionTypeFooter),
            findsOneWidget);
        expect(find.byKey(const Key('testProviderButton')), findsOneWidget);
        if (on) expectNothingForeign(tester, 'AI Provider');
      }
    });

    testWidgets('[$lang] the first-run card names the one service there is, '
        'and nothing to choose', (tester) async {
      for (final on in [false, true]) {
        debugMainlandEditionOverride = on;
        await _settings(tester, _qwen(key: ''), lang: lang);
        expect(
            find.descendant(
                of: find.byKey(const Key('firstRunCard')),
                matching: find.text(on
                    ? l.settingsWelcomeBodyMainland
                    : l.settingsWelcomeBody)),
            findsOneWidget);
      }
      // It names the buttons it sends one to as they are named.
      expect(l.settingsWelcomeBodyMainland, contains(l.testProvider));
      expect(l.settingsWelcomeBodyMainland, contains(l.settingsRowWatch));
    });

    testWidgets('[$lang] the notice before Watch Camera Roll, each time it is '
        "shown, has nothing about another company's free tier",
        (tester) async {
      for (final on in [false, true]) {
        debugMainlandEditionOverride = on;
        const name = 'Qwen 通义千问';
        final notice = on
            ? l.watcherDisclosureBodyMainland(name, 2)
            : l.watcherDisclosureBody(name, 2);
        // Turning it on.
        final settings = _qwen()..aiConsent = {};
        await _settings(tester, settings, lang: lang);
        await tester.tap(find.byKey(const Key('watcherToggle')));
        await tester.pumpAndSettle();
        final dialog = find.byKey(const Key('watcherDisclosureDialog'));
        expect(find.descendant(of: dialog, matching: find.textContaining(notice)),
            findsOneWidget);
        if (on) expectNothingForeign(tester, 'the camera-roll notice');
        await tester.tap(find.text(l.cancel));
        await tester.pumpAndSettle();
        // A new recipient while it is on, and the question after an update.
        final watching = _qwen()
          ..watcherEnabled = true
          ..aiConsent = {}
          ..aiConsentVersions = {'qwen': 1};
        final page = tester.element(find.byType(SettingsScreen));
        for (final ask in [
          () => confirmAiRecipientChange(page, watching,
              provider: 'qwen', serverBackend: 'claude'),
          () => askAiConsentUpdate(page, watching),
        ]) {
          final asked = ask();
          await tester.pumpAndSettle();
          expect(find.textContaining(notice), findsOneWidget);
          if (on) expectNothingForeign(tester, 'the sharing question');
          await tester.tap(find.text(l.aiConsentNotNow));
          await tester.pumpAndSettle();
          expect(await asked, isFalse);
        }
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('[$lang] the Photos footer and the Background scan page speak of no '
        'server',
        (tester) async {
      for (final on in [false, true]) {
        debugMainlandEditionOverride = on;
        await _settings(tester, _qwen()..watcherEnabled = true, lang: lang);
        if (on) expectNothingForeign(tester, 'Settings');
        await pumpApp(tester, const BackgroundScanPage(),
            locale: Locale(lang), size: _tall);
        for (final (hint, shown) in [
          (l.backgroundScanIosHint, !on),
          (l.backgroundScanIosHintMainland, on),
        ]) {
          expect(find.textContaining(hint),
              shown ? findsOneWidget : findsNothing);
        }
        if (on) expectNothingForeign(tester, 'the Background scan page');
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }

  for (final lang in ['zh', 'en']) {
    final l = _l(lang);

    testWidgets('[$lang] the last group names the AI model', (tester) async {
      for (final on in [false, true]) {
        debugMainlandEditionOverride = on;
        await _settings(tester, _qwen(), lang: lang);
        final rows = tester
            .widgetList<GroupedRow>(find.descendant(
                of: find.byType(AboutSection),
                matching: find.byType(GroupedRow)))
            .toList();
        expect([for (final row in rows) row.key], [
          const Key('helpRow'),
          const Key('versionRow'),
          if (on) const Key('aiModelRow'),
          if (on && mainlandFilingNumber.isNotEmpty) const Key('filingRow'),
        ]);
        if (!on) continue;
        expect(rows[2].title, l.aiModelRowMainland);
        expect(rows[2].value, 'Qwen 通义千问');
        expect(rows[2].onTap, isNull);
      }
    });

    testWidgets('[$lang] the filing number, once there is one, leads to where '
        'it can be looked up', (tester) async {
      const number = '示例备00000000号-1A';
      final row = find.byKey(const Key('filingRow'));
      for (final (on, given) in [
        (true, number),
        (true, ''),
        (false, number),
      ]) {
        debugMainlandEditionOverride = on;
        final opened = <Uri>[];
        await pumpApp(
            tester,
            Scaffold(
                body: AboutSection(
                    key: UniqueKey(),
                    onOpenPage: opened.add,
                    filingNumber: given)),
            locale: Locale(lang));
        if (!on || given.isEmpty) {
          expect(row, findsNothing);
          continue;
        }
        expect(find.descendant(of: row, matching: find.text(number)),
            findsOneWidget);
        expect(
            find.descendant(of: row, matching: find.text(l.filingRowMainland)),
            findsOneWidget);
        await tester.tap(row);
        expect(opened, [Uri.parse('https://beian.miit.gov.cn/')]);
      }
    });
  }

  test("help and the privacy policy: the edition's own pages, once it has a "
      'site', () {
    const site = 'https://example.cn';
    for (final on in [false, true]) {
      for (final zh in [false, true]) {
        debugMainlandEditionOverride = null;
        final everywhere = helpPageUri(zh: zh);
        debugMainlandEditionOverride = on;
        expect(helpPageUri(zh: zh, site: ''), everywhere);
        expect(helpPageUri(zh: zh, site: site),
            on ? Uri.parse('$site/help.html') : everywhere);
      }
      debugMainlandEditionOverride = null;
      final everywhere = privacyPolicyUri;
      debugMainlandEditionOverride = on;
      expect(privacyPolicyPage(site: ''), everywhere);
      expect(privacyPolicyPage(site: site),
          on ? Uri.parse('$site/privacy.html') : everywhere);
      expect(privacyPolicyUri, privacyPolicyPage(site: mainlandSite));
    }
  });

  testWidgets('no Restaurant nutrition row, and the choice behind it is kept',
      (tester) async {
    for (final on in [false, true, false]) {
      debugMainlandEditionOverride = on;
      final settings = _qwen()..restaurantAssist = 'always';
      await _settings(tester, settings, assist: _controls());
      expect(find.byKey(const Key('restaurantRow')),
          on ? findsNothing : findsOneWidget);
      expect((settings.restaurantAssist, settings.restaurantAssistUpdates),
          ('always', 0));
    }
  });

  testWidgets('the row leaves an open Settings tab when the edition comes '
      'on, and is back when it goes off', (tester) async {
    final settings = _qwen();
    await pumpApp(
        tester,
        Scaffold(
            body: SettingsScreen(
                settings: settings,
                analyzer: FakeAnalyzer(),
                dao: FakeDao(),
                requestPhotoPermission: () async => true,
                changes: settings,
                restaurantAssist: _controls())),
        size: _tall);
    for (final on in [false, true, false]) {
      debugMainlandEditionOverride = on;
      settings.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('restaurantRow')),
          on ? findsNothing : findsOneWidget);
    }
  });

  testWidgets('Test This Provider has no part about the restaurant lookups',
      (tester) async {
    for (final on in [false, true]) {
      debugMainlandEditionOverride = on;
      final settings = _qwen();
      await pumpApp(
          tester,
          ProviderSettingsPage(
              key: UniqueKey(),
              settings: settings,
              analyzer: FakeAnalyzer(),
              dao: FakeDao(),
              restaurantAssist: _controls()),
          size: _tall);
      await tester.tap(find.byKey(const Key('testProviderButton')));
      await tester.pumpAndSettle();
      final page =
          tester.widget<DiagnosticsScreen>(find.byType(DiagnosticsScreen));
      expect(page.loadRestaurantLookups, on ? isNull : isNotNull);
      expect(page.loadConfidence, on ? isNull : isNotNull);
      final l = _l('en');
      for (final title in [l.diagRestaurantTitle, l.diagConfidenceTitle]) {
        expect(find.text(title), on ? findsNothing : findsOneWidget);
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('"your own server" chosen before: what opens the set-up of the '
      'AI opens the API key page', (tester) async {
    for (final on in [false, true]) {
      debugMainlandEditionOverride = on;
      final settings = FakeSettings(keys: {'server': ''})..provider = 'server';
      await pumpApp(tester, const Scaffold(), size: _tall);
      final done = openAiSetup(
          tester.element(find.byType(Scaffold)), makeServices(settings: settings));
      await tester.pumpAndSettle();
      expect(find.byType(SubscriptionProviderPage),
          on ? findsNothing : findsOneWidget);
      expect(find.byType(ApiKeyProviderPage),
          on ? findsOneWidget : findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await done;
    }
  });

  // The App Store's answer comes in while one of these pages is open: the
  // real settings, as the answer changes what is in use as well.
  group('a page open while the edition comes on', () {
    late AppSettings app;

    Future<SettingsStore> load(WidgetTester tester, String chosen) async {
      SharedPreferences.setMockInitialValues({
        'settings.provider': chosen,
        'settings.server_base_url': 'https://one.example',
        'settings.watcher_enabled': true,
        'settings.mainland_store': false,
      });
      final keys = MemoryKeyStore()..data['qwen_api_key'] = 'qwen-key';
      debugMainlandEditionReleasedOverride = true;
      app = (await tester.runAsync(() async => AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: keys)))!;
      return createSettingsStore(app);
    }

    Future<void> answer(WidgetTester tester, {required bool mainland}) async {
      await app.setMainlandStore(mainland);
      await tester.pumpAndSettle();
    }

    void onIphone(String name, Future<void> Function(WidgetTester) body) =>
        testWidgets(name, body,
            variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    onIphone('the API key page lists other services, also while Qwen was in '
        'use all along', (tester) async {
      for (final chosen in ['qwen', 'gemini']) {
        final settings = await load(tester, chosen);
        await pumpApp(tester,
            ApiKeyProviderPage(key: UniqueKey(), settings: settings),
            size: _tall);
        expect(_rows(tester), hasLength(kApiKeyChoices.length));
        await answer(tester, mainland: true);
        expect(_rows(tester), ['Qwen 通义千问'], reason: chosen);
        expectNothingForeign(tester, 'the API key page');
        await answer(tester, mainland: false);
        expect(_rows(tester), hasLength(kApiKeyChoices.length));
      }
    });

    onIphone('AI Provider loses the server row, and has it again after',
        (tester) async {
      for (final chosen in ['qwen', 'server']) {
        final settings = await load(tester, chosen);
        await pumpApp(
            tester,
            ProviderSettingsPage(
                key: UniqueKey(), settings: settings, analyzer: FakeAnalyzer()),
            size: _tall);
        expect(find.byKey(_serverRow), findsOneWidget);
        await answer(tester, mainland: true);
        expect(find.byKey(_serverRow), findsNothing, reason: chosen);
        expect(find.text('Qwen 通义千问'), findsOneWidget);
        expectNothingForeign(tester, 'AI Provider');
        await answer(tester, mainland: false);
        expect(find.byKey(_serverRow), findsOneWidget);
      }
    });

    onIphone('"Your own server" closes, with a dialog open on it, and the '
        'server stays saved', (tester) async {
      final settings = await load(tester, 'server');
      await pumpApp(
          tester,
          ProviderSettingsPage(settings: settings, analyzer: FakeAnalyzer()),
          size: _tall);
      await tester.tap(find.byKey(_serverRow));
      await tester.pumpAndSettle();
      // Another plan while Watch Camera Roll is on asks first.
      await tester.tap(find.byKey(const Key('planChoice-doubao')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      await answer(tester, mainland: true);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SubscriptionProviderPage), findsNothing);
      expect(find.byType(ProviderSettingsPage), findsOneWidget);
      expectNothingForeign(tester, 'AI Provider');
      await answer(tester, mainland: false);
      expect((app.provider, app.serverBackend, app.serverBaseUrl),
          (AiProvider.server, 'claude', 'https://one.example'));
      expect(app.hasAiConsent(aiConsentRoute('server', 'doubao')), isFalse);
      expect(tester.takeException(), isNull);
    });

    onIphone('"Your own server" closes without saving an address that is '
        'still being typed', (tester) async {
      final settings = await load(tester, 'server');
      await pumpApp(
          tester,
          ProviderSettingsPage(settings: settings, analyzer: FakeAnalyzer()),
          size: _tall);
      await tester.tap(find.byKey(_serverRow));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('serverUrlField')), 'https://two');
      await answer(tester, mainland: true);
      expect(find.byType(SubscriptionProviderPage), findsNothing);
      await answer(tester, mainland: false);
      expect(app.serverBaseUrl, 'https://one.example');
    });
  });
}

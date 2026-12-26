// With the mainland edition on (core/mainland_edition.dart) no screen names
// an AI service it does not offer, a VPN or a server of the user's own. The
// tour goes from the first launch through the app as a user would, a new one
// and one who had chosen another service and has a key for each, and reads
// whatever the screens say, hints and screen-reader labels included. The
// same tour outside the edition finds those names, so it would find one
// here.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/backup/backup_prefs.dart';
import 'package:calorie_tracker/services/photo/glasses.dart'
    show metaGlassesDevice;
import 'package:calorie_tracker/services/photo/glasses_check.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/diagnostics.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/mainland_notice.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/diagnostics_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/about_section.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;
import '../support/app_theme_harness.dart' show pumpApp;
import '../support/assist_fixtures.dart' show FakeAssist, appliedBigMac;
import '../support/mainland.dart';
import 'fakes.dart';

/// Tall enough that a page builds all it has.
const _tall = Size(390, 6000);

/// The edition is an iPhone's.
final _iPhone = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The settings of someone who used [chosen] and set up every service, or
/// of a new user (no [keys]).
Future<AppSettings> _settings(WidgetTester tester,
        {AiProvider chosen = AiProvider.gemini, bool keys = true}) async =>
    (await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({BackupPrefs.kNoticeSeen: true});
      final settings = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: MemoryKeyStore());
      if (!keys) return settings;
      final store = createSettingsStore(settings);
      await settings.setServerBaseUrl('https://server.test');
      for (final p in AiProvider.values) {
        await store.update(provider: p.name, apiKey: '${p.name}-key');
        await settings.setAiConsent(settings.activeAiConsentRoute,
            granted: true);
      }
      await settings.setProvider(chosen);
      return settings;
    }))!;

/// Goes through the app, calling [read] with the name of each screen it is
/// on.
Future<void> _tour(WidgetTester tester, String lang,
    void Function(String screen) read,
    {bool keys = true}) async {
  final l = lookupAppLocalizations(Locale(lang));
  final settings = await _settings(tester, keys: keys);
  final prefs = await SharedPreferences.getInstance();
  final dao = FakeDao();

  Future<void> tap(Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(String key) => tap(find.byKey(Key(key)));
  Future<void> tab(String name) => tap(find.descendant(
      of: find.byType(NavigationBar), matching: find.text(name)));
  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  await pumpApp(
      tester,
      HomeShell(
          services: UiServices(
        dao: dao,
        analyzer: FakeAnalyzer(),
        executor: FakeExecutor(),
        settings: createSettingsStore(settings),
        settingsChanges: settings,
        picker: FakePicker(),
        photoIntake: FakeIntake(),
        requestPhotoPermission: () async => true,
        lastBackgroundScan: () async => null,
        restaurantAssist: FakeAssist(dao).controls(),
        mainlandNotice: mainlandNotice(prefs),
      )),
      size: _tall,
      locale: Locale(lang));

  if (find.byKey(const Key('mainlandNotice')).evaluate().isNotEmpty) {
    read('the first dialog');
    await tapKey('mainlandNoticeOk');
  }
  await tab(l.tabToday); // a new user's first tab is Settings
  read('Today, empty');

  await tapKey('addMealFab');
  read('the Log sheet');
  await tapKey('addFromText');
  read('Describe a meal');
  await back();

  // Numbers a lookup of another service found are older than the edition.
  final today = isoDate(DateTime.now());
  dao
    ..seed(foodMeal(
        id: 1,
        date: today,
        description: 'Noodles',
        items: [foodItem('Noodles', 500)]))
    ..seed(Meal(
        id: 2,
        date: today,
        time: '12:30 PM',
        timestamp: '${today}T12:30:00.000',
        source: MealSource.appPhoto,
        imageHash: 'h2',
        analysis: {
          ...appliedBigMac(),
          'meal_description': 'Burger',
          'capture': {'device': metaGlassesDevice},
        }));
  signalMealsChanged();
  await tester.pumpAndSettle();
  read('Today, with meals');

  await tap(find.text('Burger'));
  expect(find.byKey(const Key('assistSourceCard')), findsOneWidget);
  read('the meal editor');
  await back();

  await tab(l.tabHistory);
  read('History');
  await tab(l.tabBody);
  read('Body');

  await tab(l.tabSettings);
  expect(find.byKey(const Key('firstRunCard')),
      keys ? findsNothing : findsOneWidget);
  expect(find.byType(AboutSection), findsOneWidget);
  read('Settings, with About');
  await tapKey('aiProviderRow');
  read('AI Provider');
  await tapKey('apiKeyTypeRow');
  read('the API key page');
  await back();
  await tapKey('testProviderButton');
  read('Test This Provider, before the test');
}

const _screens = [
  'the first dialog',
  'Today, empty',
  'the Log sheet',
  'Describe a meal',
  'Today, with meals',
  'the meal editor',
  'History',
  'Body',
  'Settings, with About',
  'AI Provider',
  'the API key page',
  'Test This Provider, before the test',
];

/// The answers of a service that lets no test pass.
final Map<String, Future<http.Response> Function(http.Request)> _refusals = {
  'no network': (_) async =>
      throw http.ClientException('Failed host lookup: dashscope'),
  'a wrong key': (_) async =>
      http.Response('{"error": {"message": "Invalid API-key"}}', 401),
  'a refusal': (_) async =>
      http.Response('{"error": {"message": "Forbidden"}}', 403),
  'no quota': (_) async =>
      http.Response('{"error": {"message": "Quota exceeded"}}', 429),
  'the region': (_) async => http.Response(
      '{"error": {"code": "unsupported_country_region_territory"}}', 403),
};

/// Runs the test of the service in use for each of [_refusals], calling
/// [read] on each result.
Future<void> _testRuns(WidgetTester tester, String lang,
    void Function(String screen) read,
    {AiProvider chosen = AiProvider.gemini}) async {
  final settings = await _settings(tester, chosen: chosen);
  for (final MapEntry(key: name, value: answer) in _refusals.entries) {
    await tester.pumpWidget(const SizedBox()); // no page left open under it
    await pumpApp(
        tester,
        DiagnosticsScreen(
            diagnostics: ProviderDiagnostics(
                settings: createSettingsStore(settings),
                analyzer: MultiProviderAnalyzer(settings,
                    client: MockClient(answer)),
                l10n: lookupAppLocalizations(Locale(lang)),
                client: MockClient(answer)),
            loadBackgroundRuns: () async => const [],
            loadGlassesChecks: () async => [
                  // The section with nothing to list has a text of its own.
                  if (name != 'no network')
                    GlassesCheckEntry(
                        assetId: 'g1',
                        at: DateTime.now(),
                        outcome: GlassesCheckOutcome.logged),
                ]),
        size: _tall,
        locale: Locale(lang));
    await tester.tap(find.byKey(const Key('runDiagnostics')));
    final verdict = find.byKey(const Key('diagVerdict'));
    for (var i = 0; i < 200 && verdict.evaluate().isEmpty; i++) {
      // The test photo is made smaller off the test's own clock.
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(verdict, findsOneWidget, reason: name);
    read('Test This Provider, $name');
  }
}

void main() {
  tearDown(() => debugMainlandEditionOverride = null);

  for (final lang in ['zh', 'en']) {
    for (final (who, keys) in [('a new user', false), ('a former one', true)]) {
      testWidgets('[$lang] no screen names what the edition does not offer '
          'to $who', (tester) async {
        debugMainlandEditionOverride = true;
        final seen = <String>[];
        await _tour(tester, lang, keys: keys, (screen) {
          expectNothingForeign(tester, screen);
          seen.add(screen);
        });
        expect(seen, _screens);
      }, variant: _iPhone);
    }

    testWidgets('[$lang] nor does a test of the service that fails',
        (tester) async {
      debugMainlandEditionOverride = true;
      var runs = 0;
      await _testRuns(tester, lang, (screen) {
        expectNothingForeign(tester, screen);
        runs++;
      });
      expect(runs, _refusals.length);
    }, variant: _iPhone);

    testWidgets('[$lang] outside the edition the same tour finds them',
        (tester) async {
      final named = <String, Set<String>>{};
      void read(String screen) => named[screen] = {
            for (final text in shownTexts(tester)) ...foreignIn(text),
          };
      await _tour(tester, lang, read);
      expect(named.keys, _screens.skip(1), reason: 'no dialog of the edition');
      final glasses = lang == 'zh' ? 'Meta 眼镜' : 'Meta glasses';
      expect(named['Settings, with About'], containsAll(['Gemini', glasses]));
      expect(named['Today, with meals'], contains(glasses));
      expect(
          named['the API key page'],
          containsAll([
            'Gemini', 'Google', 'OpenAI', 'Claude', 'Anthropic', 'Grok', //
            'xAI', 'OpenRouter', 'DeepSeek', 'GLM',
          ]));
      expect(named['the meal editor'], containsAll(['Claude', glasses]));
      await _testRuns(tester, lang, read, chosen: AiProvider.openai);
      expect(named['Test This Provider, no network'], contains(glasses));
      expect(named['Test This Provider, the region'],
          containsAll(['OpenAI', 'VPN', glasses]));
    }, variant: _iPhone);
  }
}

// The mainland edition's own texts (core/mainland_edition.dart): none names
// an AI service it does not offer, a VPN or a server of the user's own, and
// each stands where its everyday twin stands outside the edition.
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/core/cjk_spacing.dart';
import 'package:calorie_tracker/core/contracts.dart' show DescribeOutcome;
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/nl/executor.dart';
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/described_meals.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/diagnostics.dart';
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/coverage_screen.dart';
import 'package:calorie_tracker/ui/screens/diagnostics_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;
import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary, bytesOf;
import '../support/app_theme_harness.dart' show pumpApp;
import '../support/mainland.dart';
import 'fakes.dart';

AppLocalizations _l(String lang) => lookupAppLocalizations(Locale(lang));

/// The texts of `app_<lang>.arb`, by key.
Map<String, String> _arb(String lang) => {
      for (final MapEntry(:key, :value)
          in (jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync())
                  as Map<String, dynamic>)
              .entries)
        if (!key.startsWith('@')) key: '$value',
    };

const _suffix = 'Mainland';

/// The names between braces, a plural's own among them.
Set<String> _placeholders(String text) =>
    {for (final m in RegExp(r'\{(\w+)').allMatches(text)) m[1]!};

const _region = '{"error": {"code": "unsupported_country_region_territory"}}';

/// [line] and, after it, where the iPhone lets the app use the network.
String _withSwitch(AppLocalizations l, String line) =>
    '$line${l.localeName == 'zh' ? '' : ' '}${l.wirelessDataOffMainland}';

/// Qwen with a key and the user's consent.
Future<AppSettings> _qwen() async {
  SharedPreferences.setMockInitialValues({'settings.provider': 'qwen'});
  final settings = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: MemoryKeyStore()..data['qwen_api_key'] = 'qwen-key');
  await settings.setAiConsent('qwen', granted: true);
  return settings;
}

void main() {
  tearDown(() => debugMainlandEditionOverride = null);

  test('no text of the edition names what the edition does not offer', () {
    for (final lang in ['zh', 'en']) {
      final own = {
        for (final e in _arb(lang).entries)
          if (e.key.endsWith(_suffix)) e.key: e.value,
      };
      expect(own, isNotEmpty);
      for (final MapEntry(:key, :value) in own.entries) {
        expect(foreignIn(value), isEmpty, reason: '$lang $key');
      }
    }
  });

  test('both languages have each text of the edition, and it fills in nothing '
      'its everyday twin does not', () {
    final zh = _arb('zh'), en = _arb('en');
    final own = zh.keys.where((k) => k.endsWith(_suffix)).toSet();
    expect(own, en.keys.where((k) => k.endsWith(_suffix)).toSet());
    for (final key in own) {
      expect(_placeholders(zh[key]!).difference(_placeholders(en[key]!)),
          isEmpty,
          reason: key);
      final twin = en[key.substring(0, key.length - _suffix.length)];
      if (twin == null) continue;
      expect(_placeholders(en[key]!).difference(_placeholders(twin)), isEmpty,
          reason: key);
    }
  });

  for (final lang in ['zh', 'en']) {
    final l = _l(lang);

    test('[$lang] a photo that could not be sent, and one refused for the '
        'network it came from', () {
      String body(String error, {bool deliberate = false}) => outcomeBody(
          l,
          PhotoOutcome(PhotoOutcomeKind.failed, error,
              retryable: true, errorKind: classifyAnalysisError(error)),
          deliberate: deliberate);
      const network =
          'Error contacting the provider (network or service issue).';
      const region =
          'Qwen is not available from your current network region.';
      expect(classifyAnalysisError(network), AnalysisErrorKind.network);
      expect(classifyAnalysisError(region), AnalysisErrorKind.regionBlocked);
      final picked = l.outcomeRetryLaterMsg(l.reasonNetwork);
      expect(body(network), l.errNetwork);
      expect(body(network, deliberate: true), picked);
      expect(body(region), l.errRegionBlocked('Qwen'));
      debugMainlandEditionOverride = true;
      expect(body(network), l.errNetworkMainland);
      // Nothing sends a picked photo again by itself.
      expect(body(network, deliberate: true), _withSwitch(l, picked));
      expect(body(region), l.errRegionBlockedMainland('Qwen'));
      // The reason in a card or a list row stays the short one.
      expect(
          retryReason(
              l,
              const PhotoOutcome(PhotoOutcomeKind.failed, network,
                  retryable: true, errorKind: AnalysisErrorKind.network)),
          l.reasonNetwork);
    });

    test('[$lang] Watch Camera Roll paused for the network', () {
      final now = DateTime(2026, 10, 24, 12), until = DateTime(2026, 10, 24, 20);
      String? line() => autoScanPausedLine(l,
          kind: 'regionBlocked',
          until: until,
          provider: 'qwen',
          serverBackend: 'claude',
          now: now);
      final time = dayTimeLabel(l, until, now: now);
      expect(line(),
          joinCjkSpaces(l.autoScanPausedRegion('Qwen 通义千问', time)));
      debugMainlandEditionOverride = true;
      expect(line(),
          joinCjkSpaces(l.autoScanPausedRegionMainland('Qwen 通义千问', time)));
      // It sends one to the buttons by their names.
      expect(line(), contains(l.testProvider));
      expect(line(), contains('${l.fabLog} › ${l.addFromPhotos}'));
    });

    test('[$lang] a described meal, asked for with no way to the AI', () async {
      final settings = await _qwen();
      Future<String?> said({required bool offline}) async {
        final analyzer = MultiProviderAnalyzer(settings,
            client: MockClient((_) async => offline
                ? throw http.ClientException('Connection failed')
                : http.Response(_region, 403)));
        final outcome =
            await DefaultNlExecutor(FakeDao(), analyzer, settings, l10n: l)
                .describeMeal('x');
        return outcome.error;
      }

      expect(await said(offline: false), '❌ ${l.errRegionBlocked('Qwen')}');
      expect(await said(offline: true), l.describedUnreachable);
      debugMainlandEditionOverride = true;
      expect(await said(offline: false),
          '❌ ${l.errRegionBlockedMainland('Qwen')}');
      expect(await said(offline: true),
          _withSwitch(l, l.describedUnreachable));
    });

    testWidgets('[$lang] a description that failed before the edition does '
        'not say why in it, also after a restart', (tester) async {
      final executor = FakeExecutor();
      final kept = FakeLocalStore();
      DescribedMeals open() {
        final line = DescribedMeals(
            executor: executor,
            dao: FakeDao(),
            settings: FakeSettings()..appLanguage = lang,
            store: kept);
        addTearDown(line.dispose);
        return line;
      }

      /// What the row says, now and when the app has started again.
      Future<List<String?>> said(DescribedMeals line) async {
        final again = open();
        await again.resume();
        await tester.pump();
        return [
          for (final one in [line, again])
            one.reasonOf(one.entries.single, l),
        ];
      }

      final before = '❌ ${l.errRegionBlocked('Gemini')}';
      executor.nextDescribe = DescribeOutcome(error: before);
      final line = open();
      final entry = line.add('x');
      await tester.pumpAndSettle();
      expect(entry.state, DescribedState.failed);
      expect(await said(line), [before, before]);
      expect('${kept.documents}', isNot(contains('mainland')));

      debugMainlandEditionOverride = true;
      expect(await said(line), [null, null]);
      final now = '❌ ${l.errRegionBlockedMainland('Qwen')}';
      executor.nextDescribe = DescribeOutcome(error: now);
      line.retry(entry);
      await tester.pumpAndSettle();
      expect(await said(line), [now, now]);

      // The edition comes on while the other service is asked.
      debugMainlandEditionOverride = false;
      executor
        ..nextDescribe = DescribeOutcome(error: before)
        ..onDescribe = () async => debugMainlandEditionOverride = true;
      line.retry(entry);
      await tester.pumpAndSettle();
      expect(await said(line), [null, null]);
    });

    test('[$lang] Test This Provider: each refusal, and what to do about it',
        () async {
      final settings = await _qwen();
      Future<List<DiagResult>> run(
              Future<http.Response> Function(http.Request) answer) =>
          ProviderDiagnostics(
            settings: createSettingsStore(settings),
            analyzer: MultiProviderAnalyzer(settings,
                client: MockClient(answer)),
            l10n: l,
            client: MockClient(answer),
          ).run().toList();
      Future<http.Response> offline(http.Request _) async =>
          throw http.ClientException('Connection failed');
      Future<http.Response> region(http.Request _) async =>
          http.Response(_region, 403);
      Future<http.Response> noCredit(http.Request _) async => http.Response(
          '{"error": {"code": "Arrearage", "message": "Access denied, please '
          'make sure your account is in good standing."}}',
          400);
      DiagResult failed(List<DiagResult> results) =>
          results.firstWhere((r) => r.status != DiagStatus.pass);

      for (final on in [false, true]) {
        debugMainlandEditionOverride = on;
        expect(failed(await run(offline)).fix,
            on ? l.diagFixNetworkMainland : l.diagFixNetwork);
        final blocked = failed(await run(region));
        expect(
            blocked.summary,
            joinCjkSpaces(on
                ? l.errRegionBlockedMainland('Qwen 通义千问')
                : l.errRegionBlocked('Qwen 通义千问')));
        expect(
            blocked.fix,
            joinCjkSpaces(on
                ? l.diagFixVpnRegionMainland
                : l.diagFixVpnRegion('Qwen 通义千问')));
        expect(
            blocked.detail,
            'Qwen is not available from your current network region'
            '${on ? '' : ' (check the VPN)'}.');
        final credit = failed(await run(noCredit));
        expect(credit.summary, l.diagOutOfCredit);
        expect(credit.fix, l.diagFixTopUpMainland, reason: 'Qwen in both');
      }
    });

    testWidgets('[$lang] the test page says which version of the app this is',
        (tester) async {
      for (final on in [false, true]) {
        debugMainlandEditionOverride = on;
        await pumpApp(
            tester,
            DiagnosticsScreen(
                key: UniqueKey(),
                diagnostics: ProviderDiagnostics(
                    settings: FakeSettings(),
                    analyzer: FakeAnalyzer(),
                    l10n: l)),
            locale: Locale(lang));
        expect(find.text(on ? l.diagIntroMainland : l.diagIntro),
            findsOneWidget);
        expect(find.byKey(const Key('diagEdition')),
            on ? findsOneWidget : findsNothing);
        expect(find.text(l.diagEditionMainland),
            on ? findsOneWidget : findsNothing);
      }
    });

    testWidgets('[$lang] Photo Coverage counts the glasses photos it leaves '
        'out', (tester) async {
      final library = FakePhotoLibrary()
        ..assets = [
          FakeAsset('g1', 'photo-1_singular_display_fullPicture.HEIC',
              DateTime(2026, 7, 26, 8), bytesOf(1)),
        ];
      for (final on in [false, true]) {
        debugMainlandEditionOverride = on;
        await pumpApp(
            tester,
            CoverageScreen(
                key: UniqueKey(),
                auditor: CoverageAuditor(
                    library: library,
                    dao: FakeDao(),
                    hasher: (bytes) async => 'h${bytes.first}',
                    clock: () => DateTime(2026, 7, 26, 12),
                    includeGlasses: () => false),
                processPhoto: (_) => throw StateError('none is sent'),
                requestPhotoPermission: () async => true,
                initialLookbackDays: 2,
                ensureConsent: (_) async => true),
            locale: Locale(lang));
        await tester.tap(find.byKey(const Key('runCoverageCheck')));
        await tester.pumpAndSettle();
        expect(
            find.textContaining(on
                ? l.covGlassesOffCountMainland(1)
                : l.covGlassesOffCount(1)),
            findsOneWidget);
      }
    });
  }

  test('where to allow the app the network: the same place in each text', () {
    for (final (lang, place, name) in [
      ('zh', 'iPhone「设置 › App › 动筷日记」', '「无线数据」'),
      ('en', 'iPhone Settings › Apps › Chopstats', 'Wireless Data'),
    ]) {
      final l = _l(lang);
      for (final text in [
        l.errNetworkMainland,
        l.wirelessDataOffMainland,
        l.diagFixNetworkMainland,
      ]) {
        expect(text, allOf(contains(place), contains(name)));
      }
    }
  });
}

// The service in use while the mainland edition is on
// (core/mainland_edition.dart, AppSettings.provider): one the edition
// offers, whatever the user chose before. The choice is only put aside.
// Its key, model, consent and pauses are never touched, and it is in use
// again when the App Store's country is another one.
import 'dart:io';

import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/source_code.dart';
import 'app_settings_test.dart' show MemoryKeyStore, freshSettings;

/// Each service's key under its secure name.
const _keyNames = {
  'gemini': 'gemini_api_key',
  'openai': 'openai_api_key',
  'anthropic': 'anthropic_api_key',
  'qwen': 'qwen_api_key',
  'doubao': 'doubao_api_key',
  'glm': 'glm_api_key',
  'deepseek': 'deepseek_api_key',
  'xai': 'xai_api_key',
  'openrouter': 'openrouter_api_key',
};

/// Everything stored, preferences and keys.
Future<Map<String, Object?>> _stored(MemoryKeyStore keys) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return {
    for (final key in prefs.getKeys()) key: prefs.get(key),
    for (final MapEntry(:key, :value) in keys.data.entries) 'key:$key': value,
  };
}

/// An engine started now (or at [now]), over what is stored.
Future<AppSettings> _load(MemoryKeyStore keys, {DateTime? now}) async =>
    AppSettings.load(
        prefs: await SharedPreferences.getInstance(), keyStore: keys, now: now);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // An iPhone, once the edition is released, that knows no answer yet.
    debugMainlandEditionReleasedOverride = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });

  tearDown(() {
    debugMainlandEditionReleasedOverride = null;
    debugDefaultTargetPlatformOverride = null;
    debugMainlandEditionOverride = null;
    mainlandStoreAnswer = null;
  });

  group('the service in use', () {
    for (final chosen in AiProvider.values) {
      test('${chosen.name} chosen: Qwen in the edition, and the choice again '
          'after it', () async {
        final (s, prefs, _) = await freshSettings(
            initial: {'settings.provider': chosen.name});
        expect(s.provider, chosen);
        await s.setMainlandStore(true);
        expect(s.provider, AiProvider.qwen);
        expect(prefs.getString('settings.provider'), chosen.name,
            reason: 'the choice is only put aside');
        await s.setMainlandStore(false);
        expect(s.provider, chosen);
      });
    }

    test('all that goes by it goes by it: the key, the model, the name, the '
        'consent and what holds the automatic scan', () async {
      final (s, _, _) = await freshSettings();
      await s.setQwenApiKey('qwen-key');
      await s.setQwenModel('qwen-of-mine');
      // The own server, at an address the app sends nothing to and with a
      // key saved for another one.
      await s.setServerBaseUrl('https://one.example');
      await s.setServerApiKey('upload-key');
      await s.setServerBaseUrl('http://two.example');
      await s.setProvider(AiProvider.server);
      expect(s.activeApiKey, 'upload-key');
      expect(s.activeAiConsentRoute, 'server:claude');
      expect(s.serverKeyForOtherAddress, isTrue);
      expect(s.autoAnalysisNeedsHttps, isTrue);
      expect(s.canAutoAnalyze, isFalse);

      await s.setMainlandStore(true);
      expect(s.activeApiKey, 'qwen-key');
      expect(s.activeModel, 'qwen-of-mine');
      expect(s.providerDisplayName, 'Qwen');
      expect(s.activeAiConsentRoute, 'qwen');
      expect(s.serverKeyForOtherAddress, isFalse);
      expect(s.autoAnalysisNeedsHttps, isFalse);
      expect(s.canAutoAnalyze, isTrue);
      await s.setMainlandStore(false);
      await s.setServerBaseUrl('https://two.example?x=1');
      expect(s.autoAnalysisBadAddress, isTrue);
      await s.setMainlandStore(true);
      expect(s.autoAnalysisBadAddress, isFalse);
    });

    test('whether the choice put aside is set up', () async {
      final (s, _, _) = await freshSettings();
      Future<bool> inTheEdition() async {
        await s.setMainlandStore(true);
        final setUp = s.putAsideIsSetUp;
        await s.setMainlandStore(false);
        return setUp;
      }

      expect(await inTheEdition(), isFalse, reason: 'Gemini has no key');
      await s.setGeminiApiKey('gemini-key');
      expect(s.putAsideIsSetUp, isFalse, reason: 'it is in use');
      expect(await inTheEdition(), isTrue);
      await s.setQwenApiKey('qwen-key');
      await s.setProvider(AiProvider.qwen);
      expect(await inTheEdition(), isFalse, reason: 'Qwen is the choice');
    });

    test('a load goes by the stored answer, and one in the same engine never '
        'goes back to it', () async {
      final (_, prefs, keys) = await freshSettings(
          initial: {'settings.provider': 'gemini', 'settings.mainland_store': true});
      expect(mainlandEdition, isTrue);
      expect((await _load(keys)).provider, AiProvider.qwen);
      // This engine's own answer is newer than the one the other engine left.
      mainlandStoreAnswer = false;
      expect(prefs.getBool('settings.mainland_store'), isTrue);
      expect((await _load(keys)).provider, AiProvider.gemini);
    });

    test('an answer is told once, when it changes something, and is stored',
        () async {
      final (s, prefs, _) = await freshSettings();
      var told = 0;
      s.addListener(() => told++);
      await s.setMainlandStore(false);
      expect((told, prefs.getBool('settings.mainland_store')), (0, false));
      await s.setMainlandStore(true);
      expect((told, prefs.getBool('settings.mainland_store')), (1, true));
      await s.setMainlandStore(true);
      expect(told, 1);
      await s.setMainlandStore(false);
      expect((told, prefs.getBool('settings.mainland_store')), (2, false));
    });

    test('a load itself writes no answer: a start that has to load again is '
        'still an install\'s first', () async {
      final (_, prefs, keys) = await freshSettings();
      expect(prefs.getKeys(), isNot(contains('settings.mainland_store')));
      expect(mainlandStoreAnswer, isNull);
      await prefs.clear(); // what an install starts with
      final s = await _load(keys);
      await s.startUnits('US', const Duration(hours: -5));
      expect(s.units, 'imperial');
    });

    test('not released: nothing about it is read', () async {
      debugMainlandEditionReleasedOverride = false;
      final (s, _, _) =
          await freshSettings(initial: {'settings.mainland_store': true});
      expect(mainlandStoreAnswer, isNull);
      expect(s.provider, AiProvider.gemini);
    });
  });

  test('a Gemini user comes back to everything as it was, whatever was done '
      'with Qwen meanwhile', () async {
    final (s, _, keys) = await freshSettings();
    await s.setGeminiApiKey('gemini-key');
    await s.setModel('gemini-of-mine');
    await s.setAiConsent('gemini', granted: true);
    await s.setRestaurantAssist(
        mode: 'always',
        location: true,
        consentAt: DateTime(2026, 10, 24, 12),
        consentRecipient: 'openrouter');
    final quota = DateTime.now().add(const Duration(hours: 5));
    await s.setQuotaPauseUntil(quota, forProvider: AiProvider.gemini);
    await s.blockAutomaticAnalysis('regionBlocked');
    final blocked = s.analysisBlockedUntil;
    await _load(keys); // a start keeps notes of its own: not a change below
    final before = await _stored(keys);

    await s.setMainlandStore(true);
    expect(s.provider, AiProvider.qwen);
    expect(s.activeApiKey, isNull);
    expect(s.hasAiConsent(s.activeAiConsentRoute), isFalse,
        reason: 'Qwen was never asked about');
    expect((s.isQuotaPaused, s.isAnalysisBlocked), (false, false),
        reason: "Gemini's pauses are not Qwen's");
    expect(s.restaurantAssist, 'off');

    // Qwen set up and used; each of these lifts a pause of its own service.
    await s.setAiConsent('qwen', granted: true);
    await s.setQwenApiKey('qwen-key');
    expect(s.canAutoAnalyze, isTrue);
    await s.setQwenModel('qwen-of-mine');
    await s.clearAnalysisBlock();
    await s.credentialsProven(reachedGeneration: true);
    final edition = await _load(keys);
    expect(edition.provider, AiProvider.qwen);
    expect(edition.activeApiKey, 'qwen-key');

    await s.setMainlandStore(false);
    for (final back in [s, await _load(keys)]) {
      expect(back.provider, AiProvider.gemini);
      expect(back.activeApiKey, 'gemini-key');
      expect(back.activeModel, 'gemini-of-mine');
      expect(back.hasAiConsent('gemini'), isTrue);
      expect(back.isQuotaPaused, isTrue);
      expect(back.quotaPauseUntil, quota);
      expect(back.analysisBlockedKind, 'regionBlocked');
      expect(back.analysisBlockedUntil, blocked);
      expect(back.restaurantAssist, 'always');
      expect(back.restaurantAssistLocation, isTrue);
      expect(back.restaurantAssistConsentRecipient, 'openrouter');
    }
    final after = await _stored(keys);
    // What Qwen's own set-up wrote; the rest is as it was.
    for (final own in const [
      'key:qwen_api_key',
      'settings.qwen_model',
      'settings.mainland_store',
      'settings.credential_revision',
      'settings.ai_consent_routes',
      'settings.ai_consent_versions',
    ]) {
      expect(after.remove(own), isNotNull, reason: own);
      before.remove(own);
    }
    expect(after, before);
  });

  group("a pause of Qwen's own in the edition", () {
    Future<(AppSettings, MemoryKeyStore)> serverPutAside() async {
      final (s, _, keys) = await freshSettings();
      await s.setServerBaseUrl('https://one.example');
      await s.setServerApiKey('upload-key');
      await s.setProvider(AiProvider.server);
      await s.setMainlandStore(true);
      return (s, keys);
    }

    test('holds Qwen, and never the choice put aside', () async {
      final (s, _) = await serverPutAside();
      await s.setQwenApiKey('密钥');
      await s.blockAutomaticAnalysis('unsendableKey');
      await s.setQuotaPauseUntil(DateTime.now().add(const Duration(hours: 5)));
      expect((s.analysisBlockedKind, s.isQuotaPaused), ('unsendableKey', true));
      await s.setMainlandStore(false);
      expect((s.analysisBlockedKind, s.isQuotaPaused), (null, false));
      expect(s.canAutoAnalyze, isTrue);
      await s.setMainlandStore(true);
      expect((s.analysisBlockedKind, s.isQuotaPaused), ('unsendableKey', true));
      await s.setQwenApiKey('qwen-key');
      expect(s.isAnalysisBlocked, isFalse);
    });

    test('ends with the model it was about, once its maker has switched that '
        'off', () async {
      final (s, keys) = await serverPutAside();
      await s.setQwenApiKey('qwen-key');
      await s.setQwenModel('qwen3-vl-flash');
      await s.blockAutomaticAnalysis('badModel');
      expect(s.isAnalysisBlocked, isTrue);
      final next = await _load(keys, now: DateTime(2026, 12, 21));
      expect(next.activeModel, AppSettings.defaultQwenModel);
      expect(next.isAnalysisBlocked, isFalse);
    });
  });

  // What Settings, the AI Provider page and the text screens say of it names
  // Gemini and Google AI Studio (settingsAiFooterPaused, providerQuotaPaused,
  // errQuotaPausedText, nlQuotaPaused), and has no words of the edition's own.
  group("the daily limit's pause, which is Gemini's", () {
    test('never holds Qwen, whatever is stored of it', () async {
      final until = DateTime.now().add(const Duration(hours: 5));
      for (final owner in [
        // One written halfway, or by a version from before the owner was kept.
        null,
        for (final p in AiProvider.values)
          if (p != AiProvider.qwen) p.name,
      ]) {
        final (s, _, _) = await freshSettings(initial: {
          'settings.quota_pause_until': until.toUtc().toIso8601String(),
          'settings.quota_pause_provider': ?owner,
        });
        await s.setQwenApiKey('qwen-key');
        await s.setMainlandStore(true);
        expect(s.provider, AiProvider.qwen);
        expect(s.isQuotaPaused, isFalse, reason: '$owner');
        expect((s.canAnalyze, s.canAutoAnalyze), (true, true),
            reason: '$owner');
        await s.setMainlandStore(false);
        expect(s.isQuotaPaused, owner == null || owner == 'gemini',
            reason: '$owner: outside the edition as before');
        mainlandStoreAnswer = null;
      }
    });

    test('is armed by nothing but its analyzer, in its own name', () {
      final arms = <String>[];
      for (final file in Directory('${appRoot().path}/lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        final code = squeezed(codeOf(file.readAsStringSync()));
        for (final call
            in RegExp(r'\.setQuotaPauseUntil\((.*?)\);').allMatches(code)) {
          if (call[1] == 'null') continue;
          expect(call[1], contains('forProvider: AiProvider.gemini'));
          arms.add(file.path.substring(appRoot().path.length + 1));
        }
      }
      expect(arms.toSet(), {'lib/services/analyzer/gemini_analyzer.dart'});
    });
  });

  group('a key saved for Qwen in the edition', () {
    Future<(AppSettings, MemoryKeyStore)> chosen(String provider,
        {String? key}) async {
      SharedPreferences.setMockInitialValues({'settings.provider': provider});
      final keys = MemoryKeyStore();
      if (key != null) keys.data[_keyNames[provider]!] = key;
      final s = await _load(keys);
      await s.setMainlandStore(true);
      return (s, keys);
    }

    test('is the choice from then on where the choice before has none',
        () async {
      for (final provider in AiProvider.values
          .map((p) => p.name)
          .where((p) => p != 'qwen')) {
        mainlandStoreAnswer = null;
        final (s, keys) = await chosen(provider);
        await s.setQwenApiKey('qwen-key');
        // No answer the next time, or another one: Qwen, with its key.
        await s.setMainlandStore(false);
        expect(s.provider, AiProvider.qwen, reason: provider);
        final next = await _load(keys);
        expect((next.provider, next.activeApiKey),
            (AiProvider.qwen, 'qwen-key'),
            reason: provider);
      }
    });

    test('changes nothing where the choice before has a key', () async {
      for (final provider in _keyNames.keys.where((p) => p != 'qwen')) {
        mainlandStoreAnswer = null;
        final (s, keys) = await chosen(provider, key: 'its-key');
        await s.setQwenApiKey('qwen-key');
        expect(s.provider, AiProvider.qwen);
        await s.setMainlandStore(false);
        expect(s.provider.name, provider);
        expect(s.activeApiKey, 'its-key');
        expect((await _load(keys)).provider.name, provider);
      }
    });

    test('ends the quota pause of the choice it takes the place of, as a '
        'choice in Settings does', () async {
      final (s, _) = await chosen('gemini');
      await s.setQuotaPauseUntil(DateTime.now().add(const Duration(hours: 5)),
          forProvider: AiProvider.gemini);
      await s.setQwenApiKey('qwen-key');
      await s.setMainlandStore(false);
      expect(s.hasStoredQuotaPause, isFalse);
    });

    test('and an empty one is no choice', () async {
      final (s, _) = await chosen('gemini');
      await s.setQwenApiKey('');
      await s.setQwenApiKey('  ');
      await s.setMainlandStore(false);
      expect(s.provider, AiProvider.gemini);
    });

    test('outside the edition a key never makes the choice', () async {
      final (s, _, _) = await freshSettings();
      await s.setMainlandStore(false);
      await s.setQwenApiKey('qwen-key');
      expect(s.provider, AiProvider.gemini);
    });
  });

  group('a refusal that comes in after the change', () {
    test("a rejected Gemini key does not stop Qwen's automatic photos",
        () async {
      final (s, _, _) = await freshSettings();
      await s.setGeminiApiKey('gemini-key');
      await s.setQwenApiKey('qwen-key');
      final revision = s.credentialRevision; // read as the photo goes out
      await s.setMainlandStore(true);
      await s.blockAutomaticAnalysis('rejectedKey', revision: revision);
      await s.setQuotaPauseUntil(DateTime.now().add(const Duration(hours: 5)),
          forProvider: AiProvider.gemini, revision: revision);
      expect((s.isAnalysisBlocked, s.isQuotaPaused), (false, false));
      expect(s.canAutoAnalyze, isTrue);
    });

    test('an answer that changes no service drops none', () async {
      final (s, _, _) =
          await freshSettings(initial: {'settings.provider': 'qwen'});
      final revision = s.credentialRevision;
      await s.setMainlandStore(true);
      await s.setMainlandStore(false);
      expect(s.credentialRevision, revision);
      await s.blockAutomaticAnalysis('rejectedKey', revision: revision);
      expect(s.isAnalysisBlocked, isTrue);
    });
  });

  test("the one-time consent seed is the choice's, never Qwen's", () async {
    final (s, prefs, _) = await freshSettings(initial: {
      'settings.provider': 'gemini',
      'settings.watcher_enabled': true,
      'settings.mainland_store': true,
    });
    expect(s.provider, AiProvider.qwen);
    expect(prefs.getStringList('settings.ai_consent_routes'), ['gemini']);
    expect(s.hasAiConsent('qwen'), isFalse);
  });

  group("the settings screens' store", () {
    test('a key and a model go to the service named, or to the one in use',
        () async {
      final (s, _, _) = await freshSettings();
      final store = createSettingsStore(s);
      await s.setMainlandStore(true);
      await store.update(provider: 'gemini', apiKey: 'g-key', model: 'g-model');
      expect((s.geminiApiKey, s.model), ('g-key', 'g-model'));
      expect(s.qwenApiKey, isNull);
      expect(s.qwenModel, AppSettings.defaultQwenModel);
      await store.update(apiKey: 'q-key', model: 'q-model');
      expect((s.qwenApiKey, s.qwenModel), ('q-key', 'q-model'));
      expect((s.geminiApiKey, s.model), ('g-key', 'g-model'));
    });

    test('and never to another one that comes into use while it writes',
        () async {
      final (s, _, _) = await freshSettings();
      await s.setGeminiApiKey('g-key');
      await s.setQwenApiKey('q-key');
      final store = createSettingsStore(s);
      // An empty key text deletes the key it is for.
      final saving = store.update(units: 'imperial', apiKey: '', model: 'mine');
      await s.setMainlandStore(true);
      await saving;
      expect((s.geminiApiKey, s.model), (null, 'mine'));
      expect((s.qwenApiKey, s.qwenModel),
          ('q-key', AppSettings.defaultQwenModel));
    });
  });
}

// Updating from 1.6.x keeps every setting (review N2, 2026-12-12).
//
// FROZEN AT v1.6.0 (6edfc8b). Every name below is the literal string
// 1.6.0 stored a setting under, written out on purpose: no AppSettings or
// migrations.dart constant is used. Every 1.6.x phone updates with exactly
// these on disk. Tests that read and write through the constants kept
// passing when one was renamed, while every updated phone would quietly
// lose that setting: an empty server address fails every photo, a reset
// goal changes every calorie ring, a renamed repair flag sends every
// not-food photo in the lookback window to the AI again.
//
// Renaming a key needs a migration from the old name. Never edit this
// fixture to follow a rename.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/migrations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/fakes.dart';
import 'app_settings_test.dart' show MemoryKeyStore;

/// The 36 shared_preferences keys app_settings.dart wrote at v1.6.0, each
/// with a value 1.6.0 accepted that is not the default, and no two alike.
/// The 3 keys 1.7.0 added are not here. Times are relative to [now] (a
/// pause and a latch are only read while they last), and are stored as
/// 1.6.0 wrote them: UTC ISO-8601.
Map<String, Object> _settings160(DateTime now,
        {String quotaPauseProvider = 'server'}) =>
    {
      'settings.model': 'frozen-gemini-model',
      'settings.lookback_days': 7,
      'settings.report_time': '07:45',
      'settings.app_language': 'zh',
      'settings.units': 'imperial',
      'settings.server_model': 'haiku',
      'settings.server_effort': 'high',
      'settings.calorie_goal': 1850,
      'settings.summary_posted_date': '2026-11-09',
      'settings.watcher_enabled': true,
      'settings.watcher_disclosure_seen': true,
      'settings.watch_glasses': false,
      'settings.restaurant_assist': 'auto',
      'settings.restaurant_assist_location': true,
      'settings.restaurant_assist_consent_at': '2026-11-01T15:30:00.000Z',
      'settings.restaurant_assist_consent_recipient': 'server:5e1f2a3b',
      'settings.summary_enabled': false,
      'settings.dietary_profile': 'vegetarian, no peanuts',
      'settings.quota_pause_until':
          now.add(const Duration(hours: 3)).toUtc().toIso8601String(),
      'settings.provider': 'server',
      'settings.quota_pause_provider': quotaPauseProvider,
      'settings.analysis_blocked_until':
          now.add(const Duration(hours: 1)).toUtc().toIso8601String(),
      'settings.analysis_blocked_kind': 'regionBlocked',
      'settings.analysis_blocked_provider': 'server',
      'settings.credential_revision': 7,
      // A route the one-time grant for an earlier install could never
      // create ({the active route}): only a read of this list gives it.
      'settings.ai_consent_routes': <String>['openai', 'server:glm'],
      'settings.openai_model': 'frozen-openai-model',
      'settings.anthropic_model': 'frozen-anthropic-model',
      'settings.server_base_url': 'https://calories.example.org',
      'settings.server_backend': 'glm',
      'settings.qwen_model': 'frozen-qwen-model',
      'settings.doubao_model': 'frozen-doubao-model',
      'settings.glm_model': 'frozen-glm-model',
      'settings.deepseek_model': 'frozen-deepseek-model',
      'settings.xai_model': 'frozen-xai-model',
      'settings.openrouter_model': 'frozen-openrouter-model',
    };

/// The one-time repairs' flags (app/lib/ui/migrations.dart at v1.6.0),
/// both already run on a 1.6.0 phone.
const Map<String, Object> _repairs160 = {
  'migrations.ios_heic_reoffer_v1': true,
  'migrations.ios_heic_reoffer_v2': true,
};

/// The 10 keychain items of v1.6.0; the upload key for the own server
/// was a plain key under 'server_api_key'.
const Map<String, String> _keychain160 = {
  'gemini_api_key': 'frozen-gemini-key',
  'openai_api_key': 'frozen-openai-key',
  'anthropic_api_key': 'frozen-anthropic-key',
  'server_api_key': 'frozen-server-key',
  'qwen_api_key': 'frozen-qwen-key',
  'doubao_api_key': 'frozen-doubao-key',
  'glm_api_key': 'frozen-glm-key',
  'deepseek_api_key': 'frozen-deepseek-key',
  'xai_api_key': 'frozen-xai-key',
  'openrouter_api_key': 'frozen-openrouter-key',
};

/// The app engine's load on the first launch after the update, on an
/// iPhone (the only platform 'Use photo location' is read on).
Future<AppSettings> _updatedPhone(Map<String, Object> settings) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  SharedPreferences.setMockInitialValues({...settings, ..._repairs160});
  final keys = MemoryKeyStore()..data.addAll(_keychain160);
  return AppSettings.load(
      prefs: await SharedPreferences.getInstance(), keyStore: keys);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the fixture is the whole 1.6.0 set', () {
    expect(_settings160(DateTime.now()), hasLength(36));
    expect(_keychain160, hasLength(10));
  });

  test('every 1.6.0 setting reads back after the update', () async {
    final now = DateTime.now();
    final s = await _updatedPhone(_settings160(now));

    // The own server (the owner's Claude Plan path).
    expect(s.provider, AiProvider.server);
    expect(s.serverBaseUrl, 'https://calories.example.org');
    expect(s.serverBackend, 'glm');
    expect(s.serverModel, 'haiku');
    expect(s.serverEffort, 'high');
    expect(s.serverApiKey, 'frozen-server-key');
    expect(s.activeApiKey, 'frozen-server-key');
    expect(s.serverKeyHost, 'calories.example.org',
        reason: 'the key stays bound to the address it was used with');
    expect(s.serverKeyForOtherAddress, isFalse);

    // Every provider's key and model, none read from another's name.
    expect(s.geminiApiKey, 'frozen-gemini-key');
    expect(s.openaiApiKey, 'frozen-openai-key');
    expect(s.anthropicApiKey, 'frozen-anthropic-key');
    expect(s.qwenApiKey, 'frozen-qwen-key');
    expect(s.doubaoApiKey, 'frozen-doubao-key');
    expect(s.glmApiKey, 'frozen-glm-key');
    expect(s.deepseekApiKey, 'frozen-deepseek-key');
    expect(s.xaiApiKey, 'frozen-xai-key');
    expect(s.openrouterApiKey, 'frozen-openrouter-key');
    expect(s.model, 'frozen-gemini-model');
    expect(s.openaiModel, 'frozen-openai-model');
    expect(s.anthropicModel, 'frozen-anthropic-model');
    expect(s.qwenModel, 'frozen-qwen-model');
    expect(s.doubaoModel, 'frozen-doubao-model');
    expect(s.glmModel, 'frozen-glm-model');
    expect(s.deepseekModel, 'frozen-deepseek-model');
    expect(s.xaiModel, 'frozen-xai-model');
    expect(s.openrouterModel, 'frozen-openrouter-model');

    // Photos and the daily summary.
    expect(s.lookbackDays, 7);
    expect(s.watcherEnabled, isTrue);
    expect(s.watcherDisclosureSeen, isTrue);
    expect(s.watchGlasses, isFalse);
    expect(s.reportTime, '07:45');
    expect(s.summaryEnabled, isFalse);
    expect(await s.freshSummaryPostedDate(), '2026-11-09');

    // What the user sees and is coached towards.
    expect(s.appLanguage, 'zh');
    expect(s.units, 'imperial');
    expect(s.calorieGoal, 1850);
    expect(s.dietaryProfile, 'vegetarian, no peanuts');

    // The restaurant assist and its consent.
    expect(s.restaurantAssist, 'auto');
    expect(s.restaurantAssistLocation, isTrue);
    expect(
        s.restaurantAssistConsentAt!
            .isAtSameMomentAs(DateTime.utc(2026, 11, 1, 15, 30)),
        isTrue,
        reason: '${s.restaurantAssistConsentAt}');
    expect(s.restaurantAssistConsentRecipient, 'server:5e1f2a3b');

    // The pauses still in force, owned by the provider in use.
    expect(s.isQuotaPaused, isTrue);
    expect(
        s.quotaPauseUntil!
            .isAtSameMomentAs(now.add(const Duration(hours: 3))),
        isTrue,
        reason: '${s.quotaPauseUntil}');
    expect(s.isAnalysisBlocked, isTrue);
    expect(s.analysisBlockedKind, 'regionBlocked');
    expect(
        s.analysisBlockedUntil!
            .isAtSameMomentAs(now.add(const Duration(hours: 1))),
        isTrue,
        reason: '${s.analysisBlockedUntil}');
    expect(s.credentialRevision, 7);

    // The AI consent as granted, under the first text: an upgraded grant
    // never extends to the previous day's meals.
    expect(s.activeAiConsentRoute, 'server:glm');
    expect(s.hasAiConsent('openai'), isTrue);
    expect(s.hasAiConsent('server:glm'), isTrue);
    expect(s.hasAiConsent('server:claude'), isFalse);
    expect(s.aiConsentVersion('openai'), 1);
    expect(s.aiConsentVersion('server:glm'), 1);
    expect(s.previousDayLeftoverContext, isFalse);
  });

  test('a live quota pause another provider armed does not pause this one',
      () async {
    final now = DateTime.now();
    final s = await _updatedPhone(
        _settings160(now, quotaPauseProvider: 'openai'));
    expect(
        s.quotaPauseUntil!
            .isAtSameMomentAs(now.add(const Duration(hours: 3))),
        isTrue);
    expect(s.isQuotaPaused, isFalse);
  });

  test('the photo repairs 1.6.0 already ran do not run again', () async {
    await _updatedPhone(_settings160(DateTime.now()));
    final ledger = {
      'app_watch:not-food-after-the-fix': IngestionStatus.skipped,
      'app_photo:not-food-after-the-fix': IngestionStatus.skipped,
    };
    final dao = FakeDao()..ledger.addAll(ledger);
    expect(
        await reofferUnreadPhotosOnce(
            dao, await SharedPreferences.getInstance()),
        0);
    expect(dao.ledger, ledger);
  });
}

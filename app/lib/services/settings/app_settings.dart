/// User-editable settings + persistence (spec §8 knobs).
///
/// Non-secret values live in shared_preferences; EVERY provider credential
/// (Gemini, OpenAI, Anthropic, the own-server upload key, and the
/// Qwen/Doubao/GLM keys) lives in flutter_secure_storage (spec §8:
/// "user-supplied, stored in secure storage").
/// The analyzer's daily-quota pause latch (spec §3.3) is persisted here too so
/// it survives restarts. A simple [ChangeNotifier] so UI can listen.
library;

import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:math' show max;

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/ai_consent.dart';
import '../../core/app_locales.dart' show systemAppLanguage;
import '../../core/mainland_edition.dart'
    show
        asksAppStoreCountry,
        mainlandEdition,
        mainlandProviders,
        mainlandStoreAnswer;
import '../../core/meal_country.dart' show utcOffsetInUs;
import '../../core/outcome_kind.dart' show AnalysisErrorKind;
import '../../core/server_transport.dart'
    show
        serverAddressRefused,
        serverAddressUnusable,
        serverKeyForOtherHost,
        serverKeyHostOf,
        serverKeyShownAt;
import '../../core/shared_generated.dart';
import '../analyzer/api_key_chars.dart' show apiKeySendable;
import '../photo/scan_wait.dart' show ScanWait;
import 'retired_models.dart';

/// Narrow seam over the secure-storage plugin so tests can substitute an
/// in-memory store (the platform channel is unavailable in unit tests).
abstract class SecureKeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Production [SecureKeyStore] backed by flutter_secure_storage.
class FlutterSecureKeyStore implements SecureKeyStore {
  const FlutterSecureKeyStore([this._storage = const FlutterSecureStorage()]);
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Android's [SecureKeyStore]: the plain store, except that a key it
/// cannot read is no key.
///
/// flutter_secure_storage keeps each key in a shared_prefs file, encrypted
/// with a key that lives in this phone's Android Keystore. A copy of that
/// file whose Keystore key is gone (restored or transferred onto another
/// phone, or kept through an uninstall that keeps the app's data without
/// it) can never be read again, and the plugin's resetOnError covers only
/// its key-mismatch exceptions. Any other failure stopped
/// [AppSettings.load], and the startup error's Retry could never succeed;
/// now the app starts without that key and asks for it.
///
/// - Only the plugin's [PlatformException] is forgiven, after one retry.
///   Anything else (a missing plugin, a bug) still fails the load.
/// - The diagnostics line names the key and the error's type, never the
///   value or the plugin's message.
/// - What reaches here may also be a passing Keystore error with the
///   stored key still good. So for the rest of this run a delete of a key
///   whose read failed is skipped: the key field shows empty, and tapping
///   out of it saves '' (a delete), which must never erase that key. A
///   write still overwrites it, and a later good read ends the hold.
/// - A failed write, or the delete of any other key, still throws.
///
/// Never on iOS, where a locked phone's failed read must propagate
/// ([MigratingKeyStore]).
class AndroidSecureKeyStore extends FlutterSecureKeyStore {
  const AndroidSecureKeyStore();

  /// The keys whose read failed in this engine's run, so a delete keeps
  /// them. Per isolate: the background engine keeps its own (it never
  /// deletes keys).
  static final Set<String> _unreadable = {};

  @visibleForTesting
  static void debugForgetUnreadable() => _unreadable.clear();

  @override
  Future<String?> read(String key) async {
    for (var attempt = 1;; attempt++) {
      try {
        final value = await super.read(key);
        _unreadable.remove(key);
        return value;
      } on PlatformException catch (e) {
        if (attempt < 2) continue;
        _unreadable.add(key);
        debugPrint('Settings: the stored $key could not be read '
            '(${e.runtimeType}); treated as no key');
        return null;
      }
    }
  }

  @override
  Future<void> write(String key, String value) async {
    await super.write(key, value);
    _unreadable.remove(key);
  }

  @override
  Future<void> delete(String key) async {
    if (_unreadable.contains(key)) {
      debugPrint('Settings: kept the stored $key, which could not be read '
          'this run');
      return;
    }
    await super.delete(key);
  }
}

/// iOS keychain class for every credential: readable from the first unlock
/// after a reboot onward, locked screen included. The BGAppRefresh photo
/// scan usually runs in a pocket with the screen locked, and under the
/// plugin default (`unlocked`, kSecAttrAccessibleWhenUnlocked) its very
/// first key read failed, so the whole run died before scanning anything
/// (2026-10-09). Deliberately NOT `first_unlock_this_device`: a
/// this-device item never leaves the phone, so a backup restored onto a
/// new iPhone would come back without its keys; plain first_unlock
/// restores exactly like `unlocked` always did. iOS-only — the plugin
/// reads iOptions on iOS alone, so Android is untouched.
const IOSOptions keychainIOSOptions =
    IOSOptions(accessibility: KeychainAccessibility.first_unlock);

/// The store [AppSettings.load] uses when none is injected. On iOS it is
/// [MigratingKeyStore] over the first_unlock keychain class, carrying the
/// keys earlier builds saved under the plugin default. Android gets the
/// plain store whose reads forgive a broken store
/// ([AndroidSecureKeyStore]); every other platform the plain store.
///
/// [migrate] false is the BACKGROUND engine's store: it only reads (it
/// never writes keys), so the one-time move has a single, sequential
/// mover — the UI engine — and two engines can never race on it.
SecureKeyStore platformKeyStore({bool migrate = true}) =>
    defaultTargetPlatform == TargetPlatform.iOS
        ? MigratingKeyStore(
            primary: const FlutterSecureKeyStore(
                FlutterSecureStorage(iOptions: keychainIOSOptions)),
            legacy: const FlutterSecureKeyStore(),
            migrate: migrate,
          )
        : defaultTargetPlatform == TargetPlatform.android
            ? const AndroidSecureKeyStore()
            : const FlutterSecureKeyStore();

/// Moves each key saved under the old keychain class ([legacy]) into the
/// new one ([primary]) the first time it is read, without ever losing it.
///
/// Why not simply switch the options: the plugin puts kSecAttrAccessible
/// into EVERY query, reads included, so a first_unlock read never sees an
/// item stored as `unlocked` — every upgraded phone's keys would read as
/// missing. And accessibility is NOT part of a keychain item's identity,
/// so adding a first_unlock item while the `unlocked` one exists fails as
/// a duplicate. The plugin's delete, though, matches every accessibility,
/// so either seam's delete clears both copies. Hence the order in [read]:
/// read the old copy, delete it, write the new one, and if that write
/// fails put the old copy back.
///
/// Pure over two seams so the order is unit-testable with in-memory fakes;
/// it does not assume the seams share storage (it deletes through both).
class MigratingKeyStore implements SecureKeyStore {
  const MigratingKeyStore(
      {required this.primary, required this.legacy, this.migrate = true});
  final SecureKeyStore primary;
  final SecureKeyStore legacy;

  /// False: read-only (the background engine). Finds a key in either class
  /// or in a stage, never moves anything — and, because it never writes,
  /// may treat an unreadable old copy as absent for this run.
  final bool migrate;

  /// Where a key sits (in the new class) while it is being moved, so an
  /// app kill between deleting the old copy and writing the new one cannot
  /// lose it. A different account name: never collides with the item.
  static String stagingKey(String key) => '$key.migrating';

  @override
  Future<String?> read(String key) async {
    final current = await primary.read(key);
    if (current != null) return current;
    if (!migrate) {
      String? old;
      try {
        old = await legacy.read(key);
      } catch (_) {
        // Locked phone, old class: absent FOR THIS RUN. Safe only because
        // this store never writes; the UI engine migrates it when unlocked.
      }
      if (old != null) return old;
      final staged = await primary.read(stagingKey(key));
      return await primary.read(key) ?? staged;
    }
    // A locked phone cannot read an `unlocked` item. That failure MUST
    // propagate. Reporting the key as missing made a locked first launch
    // look like "no key": the UI then showed an empty key field whose next
    // save deleted the still-stored item (review 2026-10-09). The
    // background run already survives a failed load (background_glue).
    final old = await legacy.read(key);
    if (old == null) {
      // The move runs: stage written → old deleted → new written → stage
      // dropped. A null old copy means we are past "old deleted", so read
      // the STAGE FIRST and the item second: either the stage is still
      // there, or it was dropped after the new item was written and the
      // item read below sees it. (Item first, stage second let a move
      // finishing in between read as "missing" — review 2026-10-09.)
      final staged = await primary.read(stagingKey(key));
      final again = await primary.read(key);
      if (again != null) return again;
      if (staged == null) return null;
      await primary.write(key, staged);
      await _dropStage(key);
      return staged;
    }
    try {
      await primary.write(stagingKey(key), old);
    } catch (_) {
      return old; // nothing moved; the old copy is intact for later
    }
    try {
      // Delete before the real write: a first_unlock add next to the
      // `unlocked` item would be rejected as a duplicate.
      await legacy.delete(key);
    } catch (_) {
      await _dropStage(key);
      return old; // the old copy is intact; migrate on a later read
    }
    try {
      await primary.write(key, old);
    } catch (_) {
      try {
        // Never lose a key: put it back exactly as it was stored.
        await legacy.write(key, old);
      } catch (_) {
        return old; // the staged copy stays; the next read finishes the move
      }
    }
    await _dropStage(key);
    return old;
  }

  /// Try the plugin's in-place update first: once migrated it is atomic,
  /// so a key is never absent between keystrokes. Only an old-class copy
  /// makes the add fail (duplicate) — then clear every copy and add.
  @override
  Future<void> write(String key, String value) async {
    try {
      await primary.write(key, value);
    } on PlatformException catch (e) {
      // ONLY a duplicate (an old-class copy) justifies clearing every copy;
      // any other failure must leave the stored key alone. The plugin puts
      // the OSStatus in `details`.
      if ('${e.details}' != '$errSecDuplicateItem') rethrow;
      await _deleteBoth(key);
      await primary.write(key, value);
    }
  }

  /// OSStatus errSecDuplicateItem.
  static const int errSecDuplicateItem = -25299;

  @override
  Future<void> delete(String key) async {
    await _deleteBoth(key);
    await _dropStage(key); // a stale stage must not resurrect the key
  }

  Future<void> _deleteBoth(String key) async {
    await legacy.delete(key);
    await primary.delete(key);
  }

  Future<void> _dropStage(String key) async {
    try {
      await primary.delete(stagingKey(key));
    } catch (_) {
      // Harmless: a stage is only consulted when both classes are empty.
    }
  }
}

/// AI providers the analyzer can call. Gemini is the original and default;
/// OpenAI/Anthropic are BYO-key alternatives (also the escape hatch from
/// Gemini's free-tier daily cap).
/// `server` routes analysis through the user's OWN CalorieTracker server,
/// which runs the Claude Code CLI under their Claude subscription — the
/// analysis costs no API money. No credential for Anthropic ever reaches
/// the phone: the device holds only this server's own upload key.
/// `qwen`/`doubao`/`glm` are the mainland-China providers (Alibaba,
/// ByteDance, Zhipu) — BYO key like OpenAI, all OpenAI-compatible APIs.
/// They exist because the other four are unreachable from mainland China
/// without a VPN; for those users a domestic provider is the only way the
/// app works at all.
/// New values are APPENDED: the stored value is the name, but tests and
/// the provider picker iterate in declaration order.
enum AiProvider {
  gemini,
  openai,
  anthropic,
  server,
  qwen,
  doubao,
  glm,
  deepseek,
  xai,
  openrouter,
}

/// The Claude-plan model/effort choices (2026-08-05), mirroring the
/// server's closed whitelists (claude_analyzer.CLAUDE_PLAN_MODELS /
/// _EFFORTS) — the server 400s anything else, so these lists ARE the UI.
const List<String> kServerPlanModels = ['opus', 'sonnet', 'haiku', 'fable'];
const List<String> kServerPlanEfforts = ['low', 'medium', 'high'];

/// `settings.restaurant_assist` values (design R7a): Off, 'When unsure',
/// Always. MealAssist's AssistMode reads the same wire values.
const List<String> restaurantAssistModes = ['off', 'auto', 'always'];

/// A consent recipient as stored: a provider id, plus `:` and 8 lowercase
/// hex characters for Claude Plan (LookupSupport.recipientStamp).
final RegExp _consentRecipientRe = RegExp(r'^[a-z_]{1,20}(?::[0-9a-f]{8})?$');

/// Sanity ceiling for the daily goal — a typo of 20000 must not become
/// a permanent 'you are 18,000 under' message.
const int maxDailyGoalKcal = 20000;

class AppSettings extends ChangeNotifier {
  AppSettings._(this._prefs, this._keys);

  final SharedPreferences _prefs;
  final SecureKeyStore _keys;

  // Secure-storage keys (never written to shared_preferences).
  static const String _kApiKey = 'gemini_api_key';
  static const String _kOpenaiKey = 'openai_api_key';
  static const String _kAnthropicKey = 'anthropic_api_key';
  // The own server's upload key and the host it is bound to, as one value
  // ([_serverKeyItem]).
  static const String _kServerKeyItem = 'server_api_key_item';
  // Where 1.7.0 and earlier (iPhone 1.6.0 too) kept the upload key, as
  // plain text, and the only name they read. Read to move the key into
  // [_kServerKeyItem], then left blank ([_retireLegacyServerKey]): an older
  // version installed over this one finds no key there and asks for one,
  // instead of sending the item's text as the key.
  static const String _kLegacyServerKey = 'server_api_key';
  static const String _kQwenKey = 'qwen_api_key';
  static const String _kDoubaoKey = 'doubao_api_key';
  static const String _kGlmKey = 'glm_api_key';
  static const String _kDeepseekKey = 'deepseek_api_key';
  static const String _kXaiKey = 'xai_api_key';
  static const String _kOpenrouterKey = 'openrouter_api_key';

  // shared_preferences keys.
  static const String _kModel = 'settings.model';
  static const String _kLookbackDays = 'settings.lookback_days';
  static const String _kReportTime = 'settings.report_time';
  static const String _kAppLanguage = 'settings.app_language';
  static const String _kUnits = 'settings.units';
  static const String _kServerModel = 'settings.server_model';
  static const String _kServerEffort = 'settings.server_effort';
  static const String _kCalorieGoal = 'settings.calorie_goal';
  static const String _kSummaryPostedDate = 'settings.summary_posted_date';
  static const String _kWatcherEnabled = 'settings.watcher_enabled';
  static const String _kWatcherDisclosureSeen =
      'settings.watcher_disclosure_seen';
  static const String _kWatchGlasses = 'settings.watch_glasses';
  static const String _kSkipNearCopies = 'settings.skip_near_copies';
  static const String _kLogCheckHidden = 'settings.log_check_hidden';
  static const String _kMealCards = 'settings.meal_cards';
  // The restaurant assist (design R7a; data_contracts §9a).
  static const String _kRestaurantAssist = 'settings.restaurant_assist';
  static const String _kRestaurantAssistLocation =
      'settings.restaurant_assist_location';
  static const String _kRestaurantAssistConsentAt =
      'settings.restaurant_assist_consent_at';
  static const String _kRestaurantAssistConsentRecipient =
      'settings.restaurant_assist_consent_recipient';
  static const String _kSummaryEnabled = 'settings.summary_enabled';
  static const String _kDietaryProfile = 'settings.dietary_profile';
  static const String _kQuotaPauseUntil = 'settings.quota_pause_until';
  static const String _kProvider = 'settings.provider';
  static const String _kQuotaPauseProvider = 'settings.quota_pause_provider';
  static const String _kAnalysisBlockedUntil =
      'settings.analysis_blocked_until';
  static const String _kAnalysisBlockedKind = 'settings.analysis_blocked_kind';
  static const String _kAnalysisBlockedCard = 'settings.analysis_blocked_card';
  static const String _kAnalysisBlockedProvider =
      'settings.analysis_blocked_provider';
  static const String _kAnalysisBlockedSaid = 'settings.analysis_blocked_said';
  static const String _kRefusedKeys = 'settings.refused_keys';
  static const String _kScanWait = 'settings.scan_wait';
  static const String _kCredentialRevision = 'settings.credential_revision';
  static const String _kAiConsentRoutes = 'settings.ai_consent_routes';
  // `route=version` entries: the consent text each grant was given under,
  // and the wording update the user answered Not now to.
  static const String _kAiConsentVersions = 'settings.ai_consent_versions';
  static const String _kAiConsentUpdateDeclined =
      'settings.ai_consent_update_declined';
  static const String _kOpenaiModel = 'settings.openai_model';
  static const String _kAnthropicModel = 'settings.anthropic_model';
  static const String _kServerBaseUrl = 'settings.server_base_url';
  // Only while a key an earlier version stored under [_kLegacyServerKey]
  // is being moved into the item ([_loadServerKey]): the host it is bound
  // to, or that its host is not known. Written before the item, so a move
  // whose item write fails keeps the binding it found; gone once the old
  // name is retired. Builds before this one wrote them too.
  static const String _kServerKeyHost = 'settings.server_key_host';
  static const String _kServerKeyHostLost = 'settings.server_key_host_lost';
  // The host the saved address named ('' for none) at the app engine's
  // first load that found no upload key, the old name reading as nothing
  // ([_noteServerKeyUnread]). On Android that is also a read that failed,
  // a key 1.7.0 stored perhaps still there for a later read: this is the
  // host it was in use with. Gone once the old name is retired by a write
  // ([_removeServerKeyRecords]), or read blank.
  static const String _kServerKeyHostUnread =
      'settings.server_key_host_unread';
  static const String _kServerBackend = 'settings.server_backend';
  static const String _kQwenModel = 'settings.qwen_model';
  static const String _kDoubaoModel = 'settings.doubao_model';
  static const String _kGlmModel = 'settings.glm_model';
  static const String _kDeepseekModel = 'settings.deepseek_model';
  static const String _kXaiModel = 'settings.xai_model';
  static const String _kOpenrouterModel = 'settings.openrouter_model';
  // The retired models this phone was moved off ([load]): each is moved
  // once, so one typed again afterwards stays.
  static const String _kRetiredModelsLeft = 'settings.retired_models_left';
  static const String _kMealLogged = 'settings.meal_logged';
  // Whether the App Store's country was mainland China when it last said
  // ([setMainlandStore]): that yes or no, never the country.
  static const String _kMainlandStore = 'settings.mainland_store';

  /// Spec §8: Gemini model default (config.py:26), from shared/.
  static const String defaultModel = SharedConstants.geminiModelDefault;

  /// Spec §8: SYNC_LOOKBACK_DAYS default 2, clamp 1–30 (upload_photo.py:68),
  /// default/max from shared/.
  static const int defaultLookbackDays = SharedConstants.syncLookbackDaysDefault;
  static const int minLookbackDays = 1;
  static const int maxLookbackDays = SharedConstants.syncLookbackDaysMax;

  static const String defaultReportTime = '21:30';
  static final RegExp _reportTimeRe = RegExp(r'^([01]?\d|2[0-3]):[0-5]\d$');

  /// Vision-capable, cost-sane defaults; user-editable like the Gemini one.
  /// Refreshed 2026-09-30 against the vendors' model pages: gpt-6-luna is
  /// OpenAI's current small model (gpt-4o-mini is two generations back),
  /// claude-sonnet-5-5 the current Sonnet.
  static const String defaultOpenaiModel = 'gpt-6-luna';
  static const String defaultAnthropicModel = 'claude-sonnet-5-5';

  /// Added 2026-09-30 (docs verified the same day).
  /// deepseek-flash: DeepSeek's V4.1 Flash, the only DeepSeek model that
  /// accepts images (deepseek-v4-pro is text-only) — and the most-used
  /// model family on the market by tokens.
  /// grok-4.7: xAI's current model on the chat-completions endpoint.
  /// OpenRouter: a `~…-latest` alias, so the default follows the vendor's
  /// newest Flash instead of going stale like the IDs above eventually do.
  static const String defaultDeepseekModel = 'deepseek-flash';
  static const String defaultXaiModel = 'grok-4.7';
  static const String defaultOpenrouterModel = '~google/gemini-flash-latest';
  /// China-provider defaults, verified against provider docs 2026-07-29.
  /// qwen3.8-flash: the low-cost one of the Qwen models Alibaba recommends
  /// for photos, ¥0.8/M input and ¥2.7/M output. It thinks unless told
  /// not to (createQwenAnalyzer).
  /// Doubao REQUIRES the exact versioned ID (undated names 404); the
  /// seed-1.6/1.8 family is flagged retiring, so pin the 2.0 generation.
  /// glm-4.6v-flash is Zhipu's PERMANENTLY FREE vision tier — the right
  /// default for a personal tracker's few photos a day (stricter
  /// concurrency caps than paid glm-4.6v, which the user can type in).
  static const String defaultQwenModel = 'qwen3.8-flash';
  static const String defaultDoubaoModel = 'doubao-seed-2-0-mini-260428';
  static const String defaultGlmModel = 'glm-4.6v-flash';

  String? _geminiApiKey;
  String? _openaiApiKey;
  String? _anthropicApiKey;
  String? _serverApiKey;
  String? _qwenApiKey;
  String? _doubaoApiKey;
  String? _glmApiKey;
  String? _deepseekApiKey;
  String? _xaiApiKey;
  String? _openrouterApiKey;
  String _serverBaseUrl = '';
  String? _serverKeyHost;
  // An upload key kept whose server is not known ([_loadServerKey]): never
  // shown, sent or bound to an address until the user uses it for one
  // ([bindServerKeyToAddress]), enters another key or removes it
  // ([removeServerKeyOfUnknownHost]). [_serverApiKey] is null while it is
  // kept, so no request can carry it.
  String? _serverKeyOfUnknownHost;
  // What [_kLegacyServerKey] holds as this engine last read or wrote it,
  // trimmed: null when the read found nothing (or failed: Android forgives
  // a broken read as no key), '' once retired, else a key an earlier
  // version stored.
  String? _legacyServerKeyText;
  String _serverBackend = 'claude';
  AiProvider _provider = AiProvider.gemini;
  String _openaiModel = defaultOpenaiModel;
  String _anthropicModel = defaultAnthropicModel;
  String _qwenModel = defaultQwenModel;
  String _doubaoModel = defaultDoubaoModel;
  String _glmModel = defaultGlmModel;
  String _deepseekModel = defaultDeepseekModel;
  String _xaiModel = defaultXaiModel;
  String _openrouterModel = defaultOpenrouterModel;
  String _model = defaultModel;
  int _lookbackDays = defaultLookbackDays;
  String _reportTime = defaultReportTime;
  String _appLanguage = 'system'; // 'system' | 'en' | 'zh'
  String _units = 'metric'; // 'metric' | 'imperial'
  bool _firstLaunch = false; // [load] found no preferences at all
  String _serverModel = ''; // '' = server default | opus/sonnet/haiku
  String _serverEffort = ''; // '' = server default | low/medium/high
  int _calorieGoal = 0; // 0 = unset -> the daily summary uses the median
  bool _watcherEnabled = false;
  bool _watcherDisclosureSeen = false;
  bool _watchGlasses = defaultWatchGlasses;
  bool _skipNearCopies = true;
  bool _logCheckHidden = false;
  bool _mealCards = true;
  String _restaurantAssist = 'off';
  bool _restaurantAssistLocation = false;
  DateTime? _restaurantAssistConsentAt;
  String? _restaurantAssistConsentRecipient;
  bool _summaryEnabled = true;
  String? _dietaryProfile;
  DateTime? _quotaPauseUntil;
  bool _quotaPauseLifted = false;
  DateTime? _analysisBlockedUntil;
  String? _analysisBlockedKind;
  ScanWait _scanWait = ScanWait.none;
  bool _mealLogged = false;
  int _credentialRevision = 0;

  /// [readOnlyKeys]: this engine only reads the key store (the background
  /// engine), so the app engine is the one engine that moves an upload key
  /// an earlier version stored ([_loadServerKey]), and the two can never
  /// race on that move.
  ///
  /// A stored model its maker has switched off (retired_models.dart) gives
  /// way to the provider's default. Both engines use the default from
  /// their next load on; only the app engine changes what is stored
  /// ([_leaveRetiredModels]), as the background engine's preferences can
  /// be older than the model just picked in the app. [now] is a test seam.
  static Future<AppSettings> load(
      {SharedPreferences? prefs,
      SecureKeyStore? keyStore,
      bool readOnlyKeys = false,
      DateTime? now}) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    final k = keyStore ?? platformKeyStore();
    final s = AppSettings._(p, k);
    // The revision of the credentials read below ([credentialRevision]),
    // read before them: an edit bumps it after it writes its key, so this
    // engine's revision is never newer than its credentials (a refusal is
    // then dropped, never one of a replaced key kept).
    s._credentialRevision = p.getInt(_kCredentialRevision) ?? 0;
    // No preferences at all, before this load writes any: an install's
    // first launch. AppSettings.load is the app engine's first step; the
    // background engine records its run before it loads, and runs only
    // once the app has scheduled it. An iPhone reinstall lands here with
    // its keychain items kept ([_loadServerKey]).
    final firstLaunch = s._firstLaunch = p.getKeys().isEmpty;
    final storedKey = (await k.read(_kApiKey))?.trim();
    s._geminiApiKey = (storedKey == null || storedKey.isEmpty) ? null : storedKey;
    final oaKey = (await k.read(_kOpenaiKey))?.trim();
    s._openaiApiKey = (oaKey == null || oaKey.isEmpty) ? null : oaKey;
    final anKey = (await k.read(_kAnthropicKey))?.trim();
    s._anthropicApiKey = (anKey == null || anKey.isEmpty) ? null : anKey;
    // The old name before the item: the app engine writes the item before
    // it retires the old name, so a reader never misses both.
    final svLegacy = (await k.read(_kLegacyServerKey))?.trim();
    final svItem = (await k.read(_kServerKeyItem))?.trim();
    final qwKey = (await k.read(_kQwenKey))?.trim();
    s._qwenApiKey = (qwKey == null || qwKey.isEmpty) ? null : qwKey;
    final dbKey = (await k.read(_kDoubaoKey))?.trim();
    s._doubaoApiKey = (dbKey == null || dbKey.isEmpty) ? null : dbKey;
    final glKey = (await k.read(_kGlmKey))?.trim();
    s._glmApiKey = (glKey == null || glKey.isEmpty) ? null : glKey;
    final dsKey = (await k.read(_kDeepseekKey))?.trim();
    s._deepseekApiKey = (dsKey == null || dsKey.isEmpty) ? null : dsKey;
    final xaKey = (await k.read(_kXaiKey))?.trim();
    s._xaiApiKey = (xaKey == null || xaKey.isEmpty) ? null : xaKey;
    final orKey = (await k.read(_kOpenrouterKey))?.trim();
    s._openrouterApiKey = (orKey == null || orKey.isEmpty) ? null : orKey;
    s._serverBaseUrl = (p.getString(_kServerBaseUrl) ?? '').trim();
    await s._loadServerKey(
        legacy: svLegacy,
        item: svItem,
        firstLaunch: firstLaunch,
        readOnly: readOnlyKeys);
    final backend = (p.getString(_kServerBackend) ?? '').trim();
    s._serverBackend =
        serverBackends.contains(backend) ? backend : 'claude';
    // Before anything below reads [provider]. An answer this engine was
    // given itself is newer than the stored one.
    if (asksAppStoreCountry) mainlandStoreAnswer ??= p.getBool(_kMainlandStore);
    s._provider = AiProvider.values.firstWhere(
        (v) => v.name == (p.getString(_kProvider) ?? ''),
        orElse: () => AiProvider.gemini);
    s._model = _modelOr(p.getString(_kModel), defaultModel);
    final retired = <AiProvider, (String prefsKey, String model)>{};
    final leftBefore =
        p.getStringList(_kRetiredModelsLeft) ?? const <String>[];
    String served(AiProvider owner, String prefsKey, String fallback) {
      final model = _modelOr(p.getString(prefsKey), fallback);
      if (leftBefore.contains(model) ||
          !isRetiredModel(model, now ?? DateTime.now())) {
        return model;
      }
      retired[owner] = (prefsKey, model);
      return fallback;
    }

    s._openaiModel =
        served(AiProvider.openai, _kOpenaiModel, defaultOpenaiModel);
    s._anthropicModel = served(
        AiProvider.anthropic, _kAnthropicModel, defaultAnthropicModel);
    s._qwenModel = served(AiProvider.qwen, _kQwenModel, defaultQwenModel);
    s._doubaoModel = _modelOr(p.getString(_kDoubaoModel), defaultDoubaoModel);
    s._glmModel = _modelOr(p.getString(_kGlmModel), defaultGlmModel);
    s._deepseekModel =
        _modelOr(p.getString(_kDeepseekModel), defaultDeepseekModel);
    s._xaiModel = _modelOr(p.getString(_kXaiModel), defaultXaiModel);
    s._openrouterModel =
        _modelOr(p.getString(_kOpenrouterModel), defaultOpenrouterModel);
    s._lookbackDays = (p.getInt(_kLookbackDays) ?? defaultLookbackDays)
        .clamp(minLookbackDays, maxLookbackDays);
    final rt = p.getString(_kReportTime) ?? defaultReportTime;
    s._reportTime = _reportTimeRe.hasMatch(rt) ? rt : defaultReportTime;
    final lang = p.getString(_kAppLanguage) ?? 'system';
    s._appLanguage = const {'system', 'en', 'zh'}.contains(lang)
        ? lang
        : 'system';
    final units = p.getString(_kUnits) ?? 'metric';
    s._units =
        const {'metric', 'imperial'}.contains(units) ? units : 'metric';
    final sm = p.getString(_kServerModel) ?? '';
    s._serverModel = kServerPlanModels.contains(sm) ? sm : '';
    final se = p.getString(_kServerEffort) ?? '';
    s._serverEffort = kServerPlanEfforts.contains(se) ? se : '';
    final goal = p.getInt(_kCalorieGoal) ?? 0;
    s._calorieGoal = (goal > 0 && goal <= maxDailyGoalKcal) ? goal : 0;
    s._watcherEnabled = p.getBool(_kWatcherEnabled) ?? false;
    s._watcherDisclosureSeen = p.getBool(_kWatcherDisclosureSeen) ?? false;
    s._watchGlasses = p.getBool(_kWatchGlasses) ?? defaultWatchGlasses;
    s._skipNearCopies = p.getBool(_kSkipNearCopies) ?? true;
    s._logCheckHidden = p.getBool(_kLogCheckHidden) ?? false;
    s._mealCards = p.getBool(_kMealCards) ?? true;
    final assist = p.getString(_kRestaurantAssist) ?? 'off';
    s._restaurantAssist =
        restaurantAssistModes.contains(assist) ? assist : 'off';
    s._restaurantAssistLocation =
        p.getBool(_kRestaurantAssistLocation) ?? false;
    // Written as UTC, read back local (as the quota pause is).
    s._restaurantAssistConsentAt = DateTime.tryParse(
            p.getString(_kRestaurantAssistConsentAt) ?? '')
        ?.toLocal();
    final recipient =
        (p.getString(_kRestaurantAssistConsentRecipient) ?? '').trim();
    s._restaurantAssistConsentRecipient =
        _consentRecipientRe.hasMatch(recipient) ? recipient : null;
    s._summaryEnabled = p.getBool(_kSummaryEnabled) ?? true;
    final profile = (p.getString(_kDietaryProfile) ?? '').trim();
    s._dietaryProfile = profile.isEmpty ? null : profile;
    s._mealLogged = p.getBool(_kMealLogged) ?? false;
    // Written as UTC, read back local: a zone-less string would re-parse
    // in the zone the phone is in NOW, so a pause armed in Shanghai lasted
    // 13 hours longer after landing in Chicago. A pre-fix zone-less value
    // still parses as local, exactly as before.
    s._quotaPauseUntil =
        DateTime.tryParse(p.getString(_kQuotaPauseUntil) ?? '')?.toLocal();
    s._readAnalysisBlock();
    // Nothing is stored for a phone that never chose a Qwen model, but it
    // asked for the first default all the same, and Alibaba's refusal of
    // that model reads as a rejected key: the pause it left ends as well.
    if (s._provider == AiProvider.qwen &&
        s._analysisBlockedKind == 'rejectedKey' &&
        (p.getString(_kQwenModel) ?? '').trim().isEmpty &&
        !leftBefore.any((model) => model.startsWith('qwen'))) {
      retired[AiProvider.qwen] = (_kQwenModel, firstQwenDefault);
    }
    if (!readOnlyKeys && retired.isNotEmpty) {
      await s._leaveRetiredModels(retired, leftBefore);
    }
    s._readScanWait();
    await s._loadAiConsent();
    return s;
  }

  /// Makes [load]'s move off the [retired] models last. The stored names
  /// go, so that a later version's default reaches this phone as it does
  /// one that never chose a model. They are noted as left ([before] and
  /// these) only after that: a launch cut short in between moves them
  /// again. The automatic scan's pause belongs to the model it was refused
  /// with, so the active provider's ends here, as at any model edit.
  Future<void> _leaveRetiredModels(
      Map<AiProvider, (String prefsKey, String model)> retired,
      List<String> before) async {
    for (final (prefsKey, _) in retired.values) {
      await _prefs.remove(prefsKey);
    }
    await _prefs.setStringList(_kRetiredModelsLeft, [
      ...before,
      for (final (_, model) in retired.values) model,
    ]);
    if (retired.containsKey(provider)) await _credentialsEdited();
  }

  /// User's Gemini API key; null until the user supplies one.
  String? get geminiApiKey => _geminiApiKey;

  /// Persists to secure storage only. Null/blank clears the key.
  Future<void> setGeminiApiKey(String? value) async {
    final v = (value ?? '').trim();
    final changed = v != (_geminiApiKey ?? '');
    if (v.isEmpty) {
      _geminiApiKey = null;
      await _keys.delete(_kApiKey);
    } else {
      _geminiApiKey = v;
      await _keys.write(_kApiKey, v);
    }
    if (changed) await _setKeyRefused(AiProvider.gemini, false);
    if (changed && _quotaPauseUntil != null) {
      // The pause latch belongs to the PREVIOUS key's quota. A different
      // key (fresh project, fresh quota) must not inherit up to 12 h of
      // dead air — without this, "Key OK" on a new key while the stale
      // latch silently skips every analysis.
      await _liftQuotaPause();
    }
    await _credentialsEdited();
    notifyListeners();
  }

  String get model => _model;

  /// Blank resets to [defaultModel] (spec §8: user-editable model string).
  /// Another model ends the daily-quota pause: Google counts each model's
  /// requests on its own (aistudio.google.com/docs/rate-limits), so the new
  /// one may have some left.
  Future<void> setModel(String value) async {
    if (_modelOr(value, defaultModel) != _model && _quotaPauseUntil != null) {
      await _liftQuotaPause();
    }
    await _setProviderModel(
        value, _kModel, defaultModel, (v) => _model = v);
  }

  /// The provider all analyses route through (delegated per call — no
  /// restart needed). Switching clears the quota-pause latch: it belongs
  /// to the OLD provider's quota.
  ///
  /// It is the user's choice, unless the mainland edition does not offer
  /// that one (core/mainland_edition.dart): then the first of its services
  /// that has a key, or the first of them. The choice is only put aside. It
  /// stays stored with its key, model, consent and pauses, and is in use
  /// again when the edition is off. Only one pause after a refusal is kept,
  /// though: a refusal by the service in use replaces that of the choice.
  AiProvider get provider {
    if (!mainlandEdition || mainlandProviders.contains(_provider.name)) {
      return _provider;
    }
    final offered = mainlandProviders.map(AiProvider.values.byName);
    return offered.firstWhere((p) => _apiKeyOf(p) != null,
        orElse: () => offered.first);
  }

  /// Whether the choice put aside for that one is set up: it has its key.
  bool get putAsideIsSetUp =>
      provider != _provider && _apiKeyOf(_provider) != null;

  /// The App Store said whether its country is mainland China. The answer
  /// counts at once, is stored for the next start, and is told to everyone
  /// when it turns the mainland edition on or off.
  ///
  /// It can put another service in use. A refusal of a request still out to
  /// the one before is not about that one, so it is dropped
  /// ([credentialRevision]). No pause is lifted here: it belongs to its own
  /// service, and holds when that is back.
  Future<void> setMainlandStore(bool yes) async {
    final edition = mainlandEdition, service = provider;
    mainlandStoreAnswer = yes;
    final edited =
        provider == service ? null : _credentialsEdited(liftPauses: false);
    if (mainlandEdition != edition) notifyListeners();
    await edited;
    if (_prefs.getBool(_kMainlandStore) != yes) {
      await _prefs.setBool(_kMainlandStore, yes);
    }
  }

  /// The answer for this run only, never written and told to no one: the
  /// background run's own (background_glue.dart), and what the app starts
  /// with when the App Store has never answered (settleMainlandStore).
  void takeMainlandStoreForRun(bool yes) => mainlandStoreAnswer = yes;

  Future<void> setProvider(AiProvider value) async {
    final changed = value != _provider;
    _provider = value;
    await _prefs.setString(_kProvider, value.name);
    if (changed && _quotaPauseUntil != null) {
      await _liftQuotaPause();
    }
    await _credentialsEdited();
    notifyListeners();
  }

  String? get openaiApiKey => _openaiApiKey;
  String? get anthropicApiKey => _anthropicApiKey;
  String? get qwenApiKey => _qwenApiKey;
  String? get doubaoApiKey => _doubaoApiKey;
  String? get glmApiKey => _glmApiKey;
  String? get deepseekApiKey => _deepseekApiKey;
  String? get xaiApiKey => _xaiApiKey;
  String? get openrouterApiKey => _openrouterApiKey;
  String get openaiModel => _openaiModel;
  String get anthropicModel => _anthropicModel;
  String get qwenModel => _qwenModel;
  String get doubaoModel => _doubaoModel;
  String get glmModel => _glmModel;
  String get deepseekModel => _deepseekModel;
  String get xaiModel => _xaiModel;
  String get openrouterModel => _openrouterModel;

  /// The ACTIVE provider's key (what every "can analysis succeed" guard
  /// must check — a Gemini key does nothing when OpenAI is selected).
  String? get activeApiKey => _apiKeyOf(provider);

  String? _apiKeyOf(AiProvider provider) => switch (provider) {
        AiProvider.gemini => _geminiApiKey,
        AiProvider.openai => _openaiApiKey,
        AiProvider.anthropic => _anthropicApiKey,
        AiProvider.qwen => _qwenApiKey,
        AiProvider.doubao => _doubaoApiKey,
        AiProvider.glm => _glmApiKey,
        AiProvider.deepseek => _deepseekApiKey,
        AiProvider.xai => _xaiApiKey,
        AiProvider.openrouter => _openrouterApiKey,
        // The server path needs BOTH a URL and a key to be usable; the
        // guards treat a missing URL as "no key configured".
        AiProvider.server =>
          _serverBaseUrl.isEmpty ? null : _serverApiKey,
      };

  /// Whether the service in use refused the key saved for it, the last time
  /// it was asked: for a photo, words or a check, by hand or not. The key
  /// page says so when it is opened. Only the services' names are stored,
  /// never anything of a key.
  bool get activeKeyRefused =>
      analysisBlockedKind == 'rejectedKey' ||
      (_prefs.getStringList(_kRefusedKeys) ?? const [])
          .contains(provider.name);

  /// The service [asked] judged [key], which a request carried. Nothing is
  /// noted once another key is saved, in this engine or in the other one:
  /// a background run goes on with the key it loaded. A key that works also
  /// ends the scan's pause for a refused one.
  Future<void> noteKeyJudged(AiProvider asked, String key,
      {required bool refused}) async {
    if (asked == AiProvider.server ||
        key.trim() != (_apiKeyOf(asked) ?? '').trim()) {
      return;
    }
    if (refused) {
      await _prefs.reload();
      if (credentialsChangedSince(_credentialRevision)) return;
    }
    await _setKeyRefused(asked, refused);
    if (!refused &&
        asked == provider &&
        analysisBlockedKind == 'rejectedKey') {
      await credentialsProven(reachedGeneration: false);
    }
  }

  Future<void> _setKeyRefused(AiProvider owner, bool refused) async {
    final names = _prefs.getStringList(_kRefusedKeys) ?? const [];
    if (names.contains(owner.name) == refused) return;
    await _prefs.setStringList(_kRefusedKeys, [
      for (final name in names)
        if (name != owner.name) name,
      if (refused) owner.name,
    ]);
  }

  /// Human-readable name of the active provider — for user-facing
  /// messages ("No Qwen key yet…"), NOT for wire values.
  String get providerDisplayName => switch (provider) {
        AiProvider.gemini => 'Gemini',
        AiProvider.openai => 'OpenAI',
        AiProvider.anthropic => 'Anthropic',
        AiProvider.server => 'your server',
        AiProvider.qwen => 'Qwen',
        AiProvider.doubao => 'Doubao',
        AiProvider.glm => 'GLM',
        AiProvider.deepseek => 'DeepSeek',
        AiProvider.xai => 'xAI',
        AiProvider.openrouter => 'OpenRouter',
      };

  /// The ACTIVE provider's model string.
  String get activeModel => switch (provider) {
        AiProvider.gemini => _model,
        AiProvider.openai => _openaiModel,
        AiProvider.anthropic => _anthropicModel,
        AiProvider.qwen => _qwenModel,
        AiProvider.doubao => _doubaoModel,
        AiProvider.glm => _glmModel,
        AiProvider.deepseek => _deepseekModel,
        AiProvider.xai => _xaiModel,
        AiProvider.openrouter => _openrouterModel,
        // The server picks the model (CLAUDE_ANALYZER_MODEL on the VM);
        // the phone deliberately has no say, so nothing is user-editable.
        AiProvider.server => 'server (Claude subscription)',
      };

  Future<void> setOpenaiApiKey(String? value) =>
      _setProviderKey(value, _kOpenaiKey, (v) => _openaiApiKey = v,
          () => _openaiApiKey, AiProvider.openai);

  Future<void> setAnthropicApiKey(String? value) =>
      _setProviderKey(value, _kAnthropicKey, (v) => _anthropicApiKey = v,
          () => _anthropicApiKey, AiProvider.anthropic);

  Future<void> setQwenApiKey(String? value) =>
      _setProviderKey(value, _kQwenKey, (v) => _qwenApiKey = v,
          () => _qwenApiKey, AiProvider.qwen);

  Future<void> setDoubaoApiKey(String? value) =>
      _setProviderKey(value, _kDoubaoKey, (v) => _doubaoApiKey = v,
          () => _doubaoApiKey, AiProvider.doubao);

  Future<void> setGlmApiKey(String? value) =>
      _setProviderKey(value, _kGlmKey, (v) => _glmApiKey = v,
          () => _glmApiKey, AiProvider.glm);

  Future<void> setDeepseekApiKey(String? value) =>
      _setProviderKey(value, _kDeepseekKey, (v) => _deepseekApiKey = v,
          () => _deepseekApiKey, AiProvider.deepseek);

  Future<void> setXaiApiKey(String? value) =>
      _setProviderKey(value, _kXaiKey, (v) => _xaiApiKey = v,
          () => _xaiApiKey, AiProvider.xai);

  Future<void> setOpenrouterApiKey(String? value) =>
      _setProviderKey(value, _kOpenrouterKey, (v) => _openrouterApiKey = v,
          () => _openrouterApiKey, AiProvider.openrouter);

  /// The upload key for the user's own server (same X-API-Key the phone
  /// watcher uses). Secure storage — never shared_preferences — in one
  /// item with the host it is bound to ([_storeServerKey]). Null while the
  /// only key kept is one whose server is not known
  /// ([serverKeyHostUnknown]): no request is ever built with that one.
  String? get serverApiKey => _serverApiKey;

  /// The host the upload key was saved for (lowercased), or null: no key;
  /// a key saved before any address, or at one naming no host (it binds to
  /// the next address saved); or only a key whose server is not known
  /// ([serverKeyHostUnknown]). Every request to the server goes through
  /// HttpsOnlyServerClient, which sends the key to this host only, so a
  /// key saved for one server never goes to an address typed for another.
  String? get serverKeyHost => _serverApiKey == null ? null : _serverKeyHost;

  /// Whether an upload key is kept whose server is not known
  /// ([_loadServerKey]): one an earlier version stored as plain text, found
  /// by an update with no server address saved and no record of its server
  /// (the address was cleared, or the key typed before any), or read only
  /// after the address moved from the one recorded when it could not be
  /// read, or one an iPhone reinstall kept without the preferences that
  /// said which server it was for. It is not the upload key ([serverApiKey]
  /// is null): never in the key field, never sent, never bound to an
  /// address saved, until the user uses it for the address
  /// ([bindServerKeyToAddress], Settings › Your own server › "Use this key
  /// for …"), enters another key, or removes it
  /// ([removeServerKeyOfUnknownHost], "Remove this key").
  bool get serverKeyHostUnknown => _serverKeyOfUnknownHost != null;

  /// Whether the own server is the provider and its upload key was saved
  /// for another host than its address: nothing is sent with it until the
  /// user pastes this server's key or binds the saved one to it
  /// ([bindServerKeyToAddress]).
  bool get serverKeyForOtherAddress =>
      provider == AiProvider.server &&
      _serverApiKey != null &&
      serverKeyForOtherHost(serverKeyHost, _serverBaseUrl);

  /// The text of the upload key that may go to [host]: the saved key while
  /// it is bound to that host, else null. HttpsOnlyServerClient sends an
  /// X-API-Key only when its text is this at the moment of the request, so
  /// the text of a key bound to one host goes to no other: not with a
  /// request built before the address and key changed (a leftover estimate
  /// still decoding as a setup link is confirmed), nor as a key edited out
  /// of another host's ([setServerKeyFromField]).
  String? serverKeyFor(String host) {
    final key = _serverApiKey;
    final bound = _serverKeyHost;
    return key != null && bound != null && bound == host.toLowerCase()
        ? key
        : null;
  }

  /// The upload key as the server page's key field shows it at the saved
  /// address: the saved key while it is bound to the address's host, or to
  /// none yet (serverKeyShownAt); null, an empty field, while it is bound
  /// to another host, or to one while the address names none ('' or
  /// 'https://'), and at every address for a key whose server is not known
  /// ([serverKeyHostUnknown]). The field shows this and nothing else, and
  /// what it holds is saved with [setServerKeyFromField]: the text of a key
  /// saved for one host is never in it to be edited into another's (review
  /// of PR 74).
  String? get serverKeyForAddress => _serverApiKey != null &&
          serverKeyShownAt(_serverKeyHost, _serverBaseUrl)
      ? _serverApiKey
      : null;

  /// The server page's key field, edited: [value] is what the field holds,
  /// [filledAt] the saved address the field was filled at
  /// ([serverKeyForAddress]).
  ///
  /// False, and nothing written, when the saved address has moved to
  /// another host since (a setup link confirmed with the page open, before
  /// the page heard of it): the field may still hold the key saved for the
  /// host it was filled at, and nothing edited out of it is this address's
  /// key. The page fills the field again.
  ///
  /// Otherwise what the field holds is the key for the address it was
  /// entered at, bound to that address's host in the same synchronous step;
  /// while the address names none, to none yet, and then to the first
  /// address saved (as a key typed before any address is). Since the field
  /// showed only this address's key, or nothing, that text carries no part
  /// of another host's key unless the user typed or pasted it there:
  /// - a key is saved and bound here, even the saved key itself (pasted at
  ///   the same server's new address, as Use this key makes it, or over a
  ///   key whose server is not known, which it replaces);
  /// - empty deletes the key when the field showed it; when the field
  ///   showed nothing (the key is another host's, or its server is not
  ///   known), nothing changes.
  Future<bool> setServerKeyFromField(String value,
      {required String filledAt}) async {
    final host = serverKeyHostOf(_serverBaseUrl);
    if (serverKeyHostOf(filledAt) != host) return false;
    final v = value.trim();
    if (v.isEmpty) {
      if (serverKeyForAddress != null) await _saveServerKey(null, null);
    } else if (v != _serverApiKey || host != _serverKeyHost) {
      await _saveServerKey(v, host);
    } else {
      // The same key saved again (Done after an edit back to it): a
      // re-save, which counts as any key's does ([_credentialsEdited]).
      await _credentialsEdited();
      notifyListeners();
    }
    return true;
  }

  /// A CHANGED key is bound to the address it is saved for, in the same
  /// synchronous step as the key itself: no request ever sees the new key
  /// with the old host. An unchanged one keeps its host: a save of the same
  /// text must not bind the old server's key to a new address. The server
  /// page saves its field with [setServerKeyFromField].
  Future<void> setServerApiKey(String? value) async {
    final v = (value ?? '').trim();
    if (v == (_serverApiKey ?? '')) {
      // The same text saved again: stored as it is, its host (or none)
      // kept; a re-save counts as any key's does ([_credentialsEdited]).
      await _credentialsEdited();
      notifyListeners();
      return;
    }
    await _saveServerKey(v.isEmpty ? null : v,
        v.isEmpty ? null : serverKeyHostOf(_serverBaseUrl));
  }

  /// Saves the upload key and the host it is bound to, both assigned
  /// before anything is awaited (no request sees the one without the
  /// other), and stored as one value ([_storeServerKey]). A key kept whose
  /// server is not known goes in the same step: [key] replaces it, or is
  /// it, used for an address ([bindServerKeyToAddress]).
  Future<void> _saveServerKey(String? key, String? host) async {
    final keyChanged = key != _serverApiKey;
    _serverApiKey = key;
    _serverKeyHost = key == null ? null : host;
    _serverKeyOfUnknownHost = null;
    await _storeServerKey(key, _serverKeyHost);
    // As _setProviderKey: a changed key on the ACTIVE provider does not
    // inherit the previous key's quota pause.
    if (keyChanged &&
        _provider == AiProvider.server &&
        _quotaPauseUntil != null) {
      await _liftQuotaPause();
    }
    await _credentialsEdited();
    notifyListeners();
  }

  /// Stores the upload key with the host it is bound to as ONE secure item
  /// ([_serverKeyItem]), in one write: a reader finds this item, the
  /// previous one or (a write cut short) none, never a key with another
  /// key's host, and the two have one lifetime. Kept apart (the host in
  /// the preferences), they came apart (recheck of PR 74):
  /// - an iPhone reinstall keeps keychain items and drops the preferences,
  ///   so the key came back bound to no host: in the key field at any
  ///   address, and bound to the first one saved;
  /// - the background engine reads its preferences as its run starts and
  ///   the key later, so a key stored in between (a setup link confirmed,
  ///   the first keystroke of a new server's key) was paired with the
  ///   previous host, and the previous server was sent it.
  ///
  /// A value an earlier version left under the old name goes too
  /// ([_retireLegacyServerKey]), before the item unless it is this key's
  /// own text (a move of it cut short): this version never leaves another
  /// key there next to its item, so the next load can take any other key
  /// it finds there for one an older version stored after this item. The
  /// records a move kept in the preferences ([_loadServerKey]) go last: cut
  /// short before, the item wins.
  Future<void> _storeServerKey(String? key, String? host) async {
    final legacy = _legacyServerKeyText;
    final ownText = key != null &&
        legacy != null &&
        legacy.isNotEmpty &&
        _legacyKeyText(legacy) == key;
    if (!ownText && legacy != '') await _retireLegacyServerKey();
    if (key == null) {
      await _keys.delete(_kServerKeyItem);
    } else {
      await _keys.write(_kServerKeyItem, _serverKeyItem(key, host));
    }
    if (ownText) await _retireLegacyServerKey();
    await _removeServerKeyRecords();
  }

  /// Leaves the old name blank: one space, which 1.7.0, iPhone 1.6.0 and
  /// every earlier version trim and read as no key (and this one too), and
  /// never an empty value, which not every keychain call is sure to store.
  /// A write, not a delete: a value whose read failed this run is
  /// overwritten too (AndroidSecureKeyStore skips the delete of one), where
  /// left in place it could be read at a later load as a key an older
  /// version stored after the item.
  Future<void> _retireLegacyServerKey() async {
    await _keys.write(_kLegacyServerKey, ' ');
    _legacyServerKeyText = '';
  }

  static const List<String> _serverKeyRecords = [
    _kServerKeyHost,
    _kServerKeyHostLost,
    _kServerKeyHostUnread,
  ];

  Future<void> _removeServerKeyRecords() async {
    for (final record in _serverKeyRecords) {
      if (_prefs.containsKey(record)) await _prefs.remove(record);
    }
  }

  /// The upload key's secure item: `{"key": …, "host": …}`, the host null
  /// while the key is bound to none yet, and `"hostUnknown": true` added
  /// for a key kept whose server is not known ([serverKeyHostUnknown]).
  static String _serverKeyItem(String key, String? host,
          {bool hostUnknown = false}) =>
      jsonEncode({
        'key': key,
        'host': host,
        if (hostUnknown) 'hostUnknown': true,
      });

  /// [stored] as [_serverKeyItem] writes it, or null for any other value.
  /// Under the old name, any other value is a key stored as plain text.
  static ({String key, String? host, bool hostUnknown})? _readServerKeyItem(
      String stored) {
    if (!stored.startsWith('{')) return null;
    final Object? item;
    try {
      item = jsonDecode(stored);
    } on FormatException {
      return null;
    }
    if (item is! Map ||
        item['key'] is! String ||
        !item.containsKey('host') ||
        (item['host'] != null && item['host'] is! String) ||
        (item['hostUnknown'] != null && item['hostUnknown'] is! bool)) {
      return null;
    }
    final host = ((item['host'] as String?) ?? '').trim().toLowerCase();
    return (
      key: (item['key'] as String).trim(),
      host: host.isEmpty ? null : host,
      hostUnknown: item['hostUnknown'] == true,
    );
  }

  /// The key a value under the old name holds: the plain text, or the key
  /// of the item builds before this one stored there.
  static String _legacyKeyText(String legacy) =>
      _readServerKeyItem(legacy)?.key ?? legacy;

  /// The upload key and its host as [load] finds them. The item holds both
  /// ([_storeServerKey]), so they are read as one value: the background
  /// engine's key and host belong together whenever its preferences were
  /// read, and the client sends that key to its own host alone, whatever
  /// address those preferences hold.
  ///
  /// [legacy] is what the old name holds: nothing, '' (retired), or a key
  /// an earlier version stored there, as plain text (1.7.0, iPhone 1.6.0)
  /// or, from builds before this one, as the item. Next to an item, its
  /// own text is a move cut short (or the same key pasted into an older
  /// version): the item counts. In the app engine, another key next to an
  /// item was stored by an older version installed over this one, after
  /// the item (this version never leaves another key there,
  /// [_storeServerKey], and blanks a value it could not read next to its
  /// item, below): it is the newer key, and any record (older still) does
  /// not count for it. The background engine ([readOnly]) takes the item
  /// whenever there is one: its two reads can straddle the app engine's
  /// save of a new key (the old name blanked, then the new item written),
  /// so another key it finds under the old name may be the one the new
  /// item replaced, and taken as newer it was bound to the address in the
  /// run's preferences (review of PR 78, SEC-2). The item's key goes to the
  /// item's host alone; the app engine's next load takes a key an older
  /// version stored.
  ///
  /// A key under the old name is bound to the first of:
  /// - the host stored with it (an item of a build before this one);
  /// - no known host, when a move recorded that ([_kServerKeyHostLost]);
  /// - the host a move recorded for it ([_kServerKeyHost]);
  /// - for a plain key the app engine could not read at its first load
  ///   with no key ([_kServerKeyHostUnread]): the host the address named
  ///   then, while the saved address still names it; no known host once
  ///   the address names another or none, since that key may be the one
  ///   1.7.0 used at the address recorded, or one an older version
  ///   installed over this one stored since at the address saved now
  ///   (review of PR 78, SEC-1);
  /// - the host of the address saved with it (an update in place: the
  ///   address it was in use with);
  /// - for a plain key, no known host: no record, and no saved address
  ///   naming a host (cleared, never entered, or dropped with the
  ///   preferences by an iPhone reinstall that kept the keychain), so
  ///   nothing says which server it was for. Read as bound to none yet, it
  ///   showed in the key field at any address and went to the first one
  ///   saved, so a different server got the old one's key (review of
  ///   2026-11-20: PN-1, UPG-1);
  /// - for an item bound to none yet (a key typed before any address): no
  ///   known host on an install's first launch ([firstLaunch]: a reinstall
  ///   kept it without its address), else none yet.
  /// An item bound to none yet that a first launch finds, or that a record
  /// says has no known host, has none either.
  ///
  /// A key with no known host is kept apart ([serverKeyHostUnknown]): not
  /// the upload key, so never in the key field, in a request or bound to an
  /// address saved, until the user uses it for one, enters another key or
  /// removes it ([removeServerKeyOfUnknownHost]).
  ///
  /// The app engine stores what it finds as the item at once, and retires
  /// the old name ([_moveServerKey]); the background engine only reads, so
  /// the move has a single mover, and a reader between its two writes
  /// finds the same key bound the same way (the item is written before the
  /// old name is retired, and [load] reads the old name first).
  Future<void> _loadServerKey(
      {required String? legacy,
      required String? item,
      required bool firstLaunch,
      required bool readOnly}) async {
    _legacyServerKeyText = legacy;
    var stored = item == null || item.isEmpty ? null : _readServerKeyItem(item);
    if (stored != null && stored.key.isEmpty) stored = null;
    final old = legacy == null || legacy.isEmpty ? null : legacy;
    final oldItem = old == null ? null : _readServerKeyItem(old);
    final oldKey = old == null ? '' : (oldItem?.key ?? old);
    final hostLostRecorded = _prefs.getBool(_kServerKeyHostLost) ?? false;

    if (oldKey.isEmpty ||
        (readOnly && stored != null) ||
        (stored != null && stored.key == oldKey)) {
      // The item counts; under the old name, nothing or its own text (in
      // the background engine, whatever it holds).
      if (stored == null) {
        if (!readOnly) {
          await _noteServerKeyUnread(legacy, firstLaunch: firstLaunch);
        }
        return;
      }
      final lost = stored.host == null &&
          !stored.hostUnknown &&
          (firstLaunch || hostLostRecorded);
      final found = lost
          ? (key: stored.key, host: null, hostUnknown: true)
          : stored;
      _bindLoadedServerKey(found);
      if (readOnly) return;
      if (lost) {
        await _moveServerKey(found, retire: legacy != '');
      } else if (legacy != '') {
        // A move cut short after the item was written: finish it. Or the
        // old name read as nothing, which on Android is also a read that
        // failed (AndroidSecureKeyStore): blanked too, so a value this load
        // could not read never comes back at a later one as a newer key,
        // bound to an address saved since. The item holds this key.
        try {
          await _retireLegacyServerKey();
          await _removeServerKeyRecords();
        } catch (e) {
          debugPrint('Settings: the old server upload key name was not '
              'cleared yet (${e.runtimeType})');
        }
      }
      return;
    }

    // A key under the old name, with no item holding it.
    final newer = stored != null;
    final String? host;
    if (oldItem?.host != null) {
      host = oldItem!.host;
    } else if (oldItem != null || (!newer && hostLostRecorded)) {
      host = null;
    } else if (newer) {
      host = serverKeyHostOf(_serverBaseUrl);
    } else {
      final recorded =
          (_prefs.getString(_kServerKeyHost) ?? '').trim().toLowerCase();
      host = recorded.isNotEmpty ? recorded : _plainServerKeyHost();
    }
    final found = (
      key: oldKey,
      host: host,
      hostUnknown: host == null &&
          (oldItem == null || firstLaunch || (!newer && hostLostRecorded)),
    );
    _bindLoadedServerKey(found);
    if (!readOnly) await _moveServerKey(found, retire: true);
  }

  /// The host of a plain key under the old name that no move recorded a
  /// host for: the saved address's, the address it was in use with. Unless
  /// the app engine could not read it at its first load with no key, and
  /// the address names another host now (or none): the key may then be
  /// the one 1.7.0 used at the address recorded, or one an older version
  /// installed over this one stored since at the address saved now, and
  /// nothing says which. No known host then ([_kServerKeyHostUnread]).
  String? _plainServerKeyHost() {
    final saved = serverKeyHostOf(_serverBaseUrl);
    final unread = _prefs.getString(_kServerKeyHostUnread);
    if (unread == null) return saved;
    return saved != null && saved == unread.trim().toLowerCase() ? saved : null;
  }

  /// The app engine's load found no upload key under either name.
  ///
  /// The old name read as nothing: on Android that is also a read that
  /// failed (AndroidSecureKeyStore forgives one as no key), with a key
  /// 1.7.0 stored perhaps still there, readable at a later load. The host
  /// it was in use with is the one the saved address names now: recorded
  /// at once ([_kServerKeyHostUnread]), once, so an address saved before
  /// that later read never binds it; a later load in either engine binds
  /// it to that host only while the address still names it
  /// ([_plainServerKeyHost]; review of PR 78, SEC-1). Not on an install's
  /// first launch: no address is saved yet, and [load] writes no
  /// preference then (settleNotificationAskAtLaunch takes any as an
  /// earlier install's).
  ///
  /// The old name blank: this version retired it, so no key a record could
  /// be about is there; any record left is removed.
  Future<void> _noteServerKeyUnread(String? legacy,
      {required bool firstLaunch}) async {
    try {
      if (legacy == '') {
        await _removeServerKeyRecords();
        return;
      }
      if (legacy != null || firstLaunch) return;
      if (_serverKeyRecords.any(_prefs.containsKey)) return;
      await _prefs.setString(
          _kServerKeyHostUnread, serverKeyHostOf(_serverBaseUrl) ?? '');
    } catch (e) {
      debugPrint('Settings: the server address for an upload key not read '
          'was not recorded (${e.runtimeType})');
    }
  }

  void _bindLoadedServerKey(
      ({String key, String? host, bool hostUnknown}) found) {
    if (found.hostUnknown) {
      _serverKeyOfUnknownHost = found.key;
    } else {
      _serverApiKey = found.key;
      _serverKeyHost = found.host;
    }
  }

  /// The app engine's move of what [_loadServerKey] found into the item,
  /// once: a record of its host (or that none is known) first, then the
  /// item, then the old name retired ([retire]), then the record removed,
  /// each of the last three only after the one before it succeeded. So a
  /// write that fails leaves the key where it was with the binding found
  /// recorded (the next load takes the record, never an address saved
  /// since), and the next load moves it again. The record backs the item
  /// up: a record that cannot be written stops nothing. The load goes on
  /// either way, the key bound in memory as found.
  Future<void> _moveServerKey(
      ({String key, String? host, bool hostUnknown}) found,
      {required bool retire}) async {
    try {
      if (found.hostUnknown) {
        await _prefs.setBool(_kServerKeyHostLost, true);
      } else if (found.host != null) {
        await _prefs.setString(_kServerKeyHost, found.host!);
      }
    } catch (e) {
      // The item below is the binding; the record only backs it up.
      debugPrint('Settings: the server upload key\'s host was not recorded '
          '(${e.runtimeType})');
    }
    try {
      await _keys.write(
          _kServerKeyItem,
          _serverKeyItem(found.key, found.host,
              hostUnknown: found.hostUnknown));
      if (retire) await _retireLegacyServerKey();
      await _removeServerKeyRecords();
    } catch (e) {
      debugPrint('Settings: the server upload key was not moved yet '
          '(${e.runtimeType}); it stays where it was');
    }
  }

  /// Settings › Your own server › "Use this key for …", only ever on the
  /// user's tap: the saved key is this address's too (the same server at a
  /// new IP, domain or port), or a key kept whose server is not known
  /// ([serverKeyHostUnknown]) is this address's, which only the user can
  /// say.
  Future<void> bindServerKeyToAddress() async {
    final host = serverKeyHostOf(_serverBaseUrl);
    if (host == null) return;
    final kept = _serverKeyOfUnknownHost;
    if (kept != null) {
      await _saveServerKey(kept, host);
      return;
    }
    if (_serverApiKey == null || host == _serverKeyHost) return;
    await _saveServerKey(_serverApiKey, host);
  }

  /// Settings › Your own server › "Remove this key", only ever on the
  /// user's tap: deletes a key kept whose server is not known
  /// ([serverKeyHostUnknown]) from the phone. Its field is empty, so
  /// clearing the field could not remove it, and the iPhone Keychain keeps
  /// it after the app is deleted (review of PR 78, SEC-3, UXC-1). As a
  /// cleared key goes ([_storeServerKey]): the item deleted, the old name
  /// left blank, the records removed. Nothing else changes: the upload key,
  /// when there is one instead, is never touched.
  Future<void> removeServerKeyOfUnknownHost() async {
    if (_serverKeyOfUnknownHost == null) return;
    await _saveServerKey(null, null);
  }

  /// A confirmed setup link: the own server on [backend] at [baseUrl]
  /// with [key], bound to that address. Everything is assigned before
  /// anything is awaited and notified once, so no listener (the Restaurant
  /// nutrition group's server check) and no request in flight ever sees the
  /// new address with the previous key. The key and its host are stored
  /// first, in one write ([_storeServerKey]), then the address.
  Future<void> applyServerSetup(
      {required String backend,
      required String baseUrl,
      required String key}) async {
    final url = _trimServerUrl(baseUrl);
    final k = key.trim();
    final b = serverBackends.contains(backend) ? backend : 'claude';
    final providerChanged = _provider != AiProvider.server;
    final keyChanged = k != (_serverApiKey ?? '');
    final host = k.isEmpty ? null : serverKeyHostOf(url);
    _provider = AiProvider.server;
    _serverBackend = b;
    _serverBaseUrl = url;
    _serverApiKey = k.isEmpty ? null : k;
    _serverKeyHost = host;
    _serverKeyOfUnknownHost = null; // replaced, in storage too
    await _storeServerKey(_serverApiKey, host);
    await _prefs.setString(_kServerBaseUrl, url);
    await _prefs.setString(_kServerBackend, b);
    await _prefs.setString(_kProvider, AiProvider.server.name);
    // As setProvider and the key setter: the pause belonged to the
    // previous provider's or key's quota.
    if ((providerChanged || keyChanged) && _quotaPauseUntil != null) {
      await _liftQuotaPause();
    }
    await _credentialsEdited();
    notifyListeners();
  }

  /// Base URL of the user's server, e.g. http://1.2.3.4 — trailing slashes
  /// trimmed so path joins never double up.
  String get serverBaseUrl => _serverBaseUrl;

  /// The upload key stays bound to the host it was saved for
  /// ([serverKeyHost]); only a key saved before any address binds to the
  /// first one saved, in the same step as the address. A key kept whose
  /// server is not known ([serverKeyHostUnknown]) binds to none: only the
  /// user's Use this key does that. The key is stored with its host before
  /// the address: cut short in between, the next load finds it bound to
  /// this host under the previous address (one naming no host), never an
  /// address with the key bound to none.
  Future<void> setServerBaseUrl(String value) async {
    final v = _trimServerUrl(value);
    _serverBaseUrl = v;
    final bind = _serverApiKey != null && _serverKeyHost == null
        ? serverKeyHostOf(v)
        : null;
    if (bind != null) {
      _serverKeyHost = bind;
      await _storeServerKey(_serverApiKey, bind);
    }
    await _prefs.setString(_kServerBaseUrl, v);
    await _credentialsEdited();
    notifyListeners();
  }

  /// Trimmed, trailing slashes dropped, so path joins never double up.
  static String _trimServerUrl(String value) {
    var v = value.trim();
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    return v;
  }

  /// Wire values of /api/analyze_photo's `backend` field — whose
  /// subscription pays on the SERVER: the Claude plan (default), Zhipu's
  /// GLM Coding Plan, or Volcengine's Doubao Agent Plan. The plan keys are
  /// server-side .env entries (GLM_PLAN_KEY / DOUBAO_PLAN_KEY); the phone
  /// stores only which one to ask for.
  static const List<String> serverBackends = ['claude', 'glm', 'doubao'];

  String get serverBackend => _serverBackend;

  Future<void> setServerBackend(String value) async {
    final v = serverBackends.contains(value) ? value : 'claude';
    _serverBackend = v;
    await _prefs.setString(_kServerBackend, v);
    await _credentialsEdited();
    notifyListeners();
  }

  /// The own server was signed in to Claude again (Connect Claude). Nothing
  /// saved here changes, but the account can be another one, with a plan of
  /// its own: an edit like the server's plan or model.
  Future<void> claudeSignedIn() async {
    await _credentialsEdited();
    notifyListeners();
  }

  Future<void> _setProviderKey(
      String? value,
      String storeKey,
      void Function(String?) assign,
      String? Function() current,
      AiProvider owner) async {
    final v = (value ?? '').trim();
    final changed = v != (current() ?? '');
    // The mainland edition has this service in use in place of a choice
    // without a key. With a key it is the choice: should the App Store's
    // answer be another one later, or missing, the user is not left with a
    // service that has none.
    final chosen = v.isNotEmpty &&
        provider == owner &&
        _provider != owner &&
        _apiKeyOf(_provider) == null;
    if (chosen) _provider = owner;
    if (v.isEmpty) {
      assign(null);
      await _keys.delete(storeKey);
    } else {
      assign(v);
      await _keys.write(storeKey, v);
    }
    if (chosen) await _prefs.setString(_kProvider, owner.name);
    if (changed) await _setKeyRefused(owner, false);
    // Same rule as the Gemini setter: a changed key on the ACTIVE provider
    // must not inherit the previous key's quota pause. (Of the user's
    // choice: the pause of one the mainland edition put aside stays.)
    if (changed && _provider == owner && _quotaPauseUntil != null) {
      await _liftQuotaPause();
    }
    await _credentialsEdited();
    notifyListeners();
  }

  /// Every provider's model string: trimmed, blank resets to [fallback]
  /// (what is then stored), and the edit lifts the automatic-analysis
  /// latch as a key edit does.
  Future<void> _setProviderModel(String value, String prefsKey,
      String fallback, void Function(String) assign) async {
    final v = _modelOr(value, fallback);
    assign(v);
    await _prefs.setString(prefsKey, v);
    await _credentialsEdited();
    notifyListeners();
  }

  /// [raw] trimmed, or [fallback] when that leaves nothing: a model string
  /// is never blank, typed or stored.
  static String _modelOr(String? raw, String fallback) {
    final v = (raw ?? '').trim();
    return v.isEmpty ? fallback : v;
  }

  Future<void> setOpenaiModel(String value) =>
      _setProviderModel(value, _kOpenaiModel, defaultOpenaiModel,
          (v) => _openaiModel = v);

  Future<void> setAnthropicModel(String value) =>
      _setProviderModel(value, _kAnthropicModel, defaultAnthropicModel,
          (v) => _anthropicModel = v);

  Future<void> setQwenModel(String value) =>
      _setProviderModel(value, _kQwenModel, defaultQwenModel,
          (v) => _qwenModel = v);

  Future<void> setDoubaoModel(String value) =>
      _setProviderModel(value, _kDoubaoModel, defaultDoubaoModel,
          (v) => _doubaoModel = v);

  Future<void> setDeepseekModel(String value) =>
      _setProviderModel(value, _kDeepseekModel, defaultDeepseekModel,
          (v) => _deepseekModel = v);

  Future<void> setXaiModel(String value) =>
      _setProviderModel(value, _kXaiModel, defaultXaiModel,
          (v) => _xaiModel = v);

  Future<void> setOpenrouterModel(String value) =>
      _setProviderModel(value, _kOpenrouterModel, defaultOpenrouterModel,
          (v) => _openrouterModel = v);

  Future<void> setGlmModel(String value) =>
      _setProviderModel(value, _kGlmModel, defaultGlmModel,
          (v) => _glmModel = v);

  /// Backfill-scan window, spec §6.4 / §8 (SYNC_LOOKBACK_DAYS, clamp 1–30).
  int get lookbackDays => _lookbackDays;

  Future<void> setLookbackDays(int value) async {
    _lookbackDays = value.clamp(minLookbackDays, maxLookbackDays);
    await _prefs.setInt(_kLookbackDays, _lookbackDays);
    notifyListeners();
  }

  /// UI language override: 'system' follows the OS; 'en'/'zh' force it.
  /// App-only (spec §9 localization row) — never a wire value.
  String get appLanguage => _appLanguage;

  /// Whether the EFFECTIVE UI language is Chinese: 'zh', or 'system' where
  /// the UI shows Chinese (resolved as localizationsFor does). The
  /// analyzers ask the model to name meals in it (the server path sends
  /// lang: zh).
  bool get repliesInChinese => switch (_appLanguage) {
        'zh' => true,
        'en' => false,
        _ => systemLanguageCode().toLowerCase() == 'zh',
      };

  /// The app's language on 'system': the one the UI shows, chosen over the
  /// phone's whole language list as MaterialApp chooses it
  /// (core/app_locales.dart systemAppLanguage; a phone set to [ja-JP,
  /// zh-Hans-CN] gets the Chinese app, hunt r2setup-1). A seam because
  /// PlatformDispatcher.instance ignores a widget test's locale.
  @visibleForTesting
  static String Function() systemLanguageCode = () => systemAppLanguage();

  Future<void> setAppLanguage(String value) async {
    final v = const {'system', 'en', 'zh'}.contains(value)
        ? value
        : 'system';
    _appLanguage = v;
    await _prefs.setString(_kAppLanguage, v);
    notifyListeners();
  }

  /// The background engine's language for its run, never written and
  /// told to no one: a language picked for the app in Android's settings
  /// since the app last ran (background_glue.dart takeAndroidLanguageForRun,
  /// app_language_sync.dart backgroundAppLanguage). The run's cards,
  /// notification channels and meal names ([repliesInChinese]) follow it;
  /// the app engine's sync writes it at the app's next launch. Anything
  /// else is ignored.
  void takeLanguageForRun(String value) {
    if (const {'system', 'en', 'zh'}.contains(value)) _appLanguage = value;
  }

  /// Body-data unit system for DISPLAY ('metric' | 'imperial'). Storage
  /// stays metric everywhere; the Chinese UI ignores this and renders
  /// metric regardless (user decision 2026-08-03). App-only (spec §9).
  /// Metric until set, but for a new install in the US ([startUnits]).
  String get units => _units;

  /// Daily calorie goal for the coach notification; 0 = unset, and the
  /// summary falls back to the typical-day median (owner decision
  /// 2026-08-06: "target if set, else typical").
  int get calorieGoal => _calorieGoal;

  Future<void> setCalorieGoal(int value) async {
    final v = (value > 0 && value <= maxDailyGoalKcal) ? value : 0;
    _calorieGoal = v;
    await _prefs.setInt(_kCalorieGoal, v);
    notifyListeners();
  }

  /// Whether a meal was ever saved in the app on this install. A key-less
  /// install that logs by hand then opens on Today instead of the Settings
  /// onboarding. A one-way preferences flag; nothing on screen listens, so
  /// it notifies no one.
  bool get mealLogged => _mealLogged;

  Future<void> markMealLogged() async {
    if (_mealLogged) return;
    _mealLogged = true;
    await _prefs.setBool(_kMealLogged, true);
  }

  /// Watermark: the last date whose summary was already posted, so the
  /// Timer path and the WorkManager catch-up do not double-notify.
  ///
  /// Read FRESH, and deliberately no synchronous getter: the WorkManager
  /// heartbeat posts from another isolate (same process, new engine), and
  /// this isolate's SharedPreferences cache never sees its write. On
  /// Android the freezer can hold the overdue Timer until the heartbeat
  /// thaws the process, so a cached read let the Timer post the summary
  /// the heartbeat had just posted — a second alert sound for the same
  /// card. Same rule as lastBackgroundRun() in background_glue.
  Future<String> freshSummaryPostedDate() async {
    await _prefs.reload();
    return _prefs.getString(_kSummaryPostedDate) ?? '';
  }

  Future<void> markSummaryPosted(String isoDate) =>
      _prefs.setString(_kSummaryPostedDate, isoDate);

  /// Claude-plan model/effort choice (2026-08-05): '' = server default.
  /// CLAUDE-ONLY — the vendor plans map model names server-side and the
  /// API 400s overrides for them, so the UI only offers these on the
  /// Claude plan. Values mirror the server's closed whitelists.
  String get serverModel => _serverModel;
  String get serverEffort => _serverEffort;

  Future<void> setServerModel(String value) async {
    final v = kServerPlanModels.contains(value) ? value : '';
    _serverModel = v;
    await _prefs.setString(_kServerModel, v);
    await _credentialsEdited();
    notifyListeners();
  }

  Future<void> setServerEffort(String value) async {
    final v = kServerPlanEfforts.contains(value) ? value : '';
    _serverEffort = v;
    await _prefs.setString(_kServerEffort, v);
    notifyListeners();
  }

  /// The units a new install starts in, at its first launch: pounds and
  /// inches on an American phone with the app in English, metric on every
  /// other. An American who types 165 at the first weigh-in means pounds,
  /// and nothing on the way there asks.
  ///
  /// American is the phone's [region] and its time zone ([utcOffset], the
  /// clock's offset from UTC). The region alone says too little: on Android
  /// it is that of the language picked, and English (United States) is
  /// picked in Shanghai and Berlin too, where a typed 75 is kilograms.
  /// Phones take their time zone from the network by default
  /// ([utcOffsetInUs]).
  ///
  /// It does nothing at any later launch, so an install updated to this
  /// version keeps what it shows. It is a step of its own because [load]
  /// writes no preference at a first launch
  /// (settleNotificationAskAtLaunch).
  Future<void> startUnits(String? region, Duration utcOffset) async {
    if (!_firstLaunch || repliesInChinese) return;
    if (region != 'US' || !utcOffsetInUs(utcOffset)) return;
    await setUnits('imperial');
  }

  Future<void> setUnits(String value) async {
    final v =
        const {'metric', 'imperial'}.contains(value) ? value : 'metric';
    _units = v;
    await _prefs.setString(_kUnits, v);
    notifyListeners();
  }

  /// Local time (24h "HH:mm") for the daily-report notification (spec §5.5).
  String get reportTime => _reportTime;

  Future<void> setReportTime(String value) async {
    final v = value.trim();
    if (!_reportTimeRe.hasMatch(v)) {
      throw ArgumentError.value(value, 'reportTime', 'expected HH:mm (24h)');
    }
    _reportTime = v;
    await _prefs.setString(_kReportTime, v);
    notifyListeners();
  }

  /// Whether the daily coach summary is delivered at all. Defaults TRUE —
  /// the summary predates this switch and every existing install expects
  /// it — but it is the only way to stop the nightly card short of muting
  /// the whole notification channel, which also silences meal cards
  /// (friend-cohort finding 2026-10-10). Every delivery path reads it:
  /// the launch Timer + catch-up (di.dart), the Android heartbeat
  /// (background_glue.dart) and the iOS OS card (os_summary.dart).
  bool get summaryEnabled => _summaryEnabled;

  Future<void> setSummaryEnabled(bool value) async {
    _summaryEnabled = value;
    await _prefs.setBool(_kSummaryEnabled, value);
    notifyListeners();
  }

  /// The AI recipients (aiConsentRoute: a provider id, or `server:<plan>`)
  /// the user allowed meal data to go to — App Store 5.1.2(i) asks for
  /// explicit permission per third party, before the first send. Not a
  /// secret; device-local, never exported. The UI asks: every automatic
  /// path of a photo already needs [watcherEnabled], and the switch, a
  /// provider/plan change while it is on, and a setup link all ask first.
  /// The photo pipeline reads it once more at each send (AiSendGate), so a
  /// photo already queued never goes to a recipient stopped or switched to
  /// meanwhile. So does the line of described meals
  /// (ui/described_meals.dart), which may send one again by itself. The
  /// photo pipeline also reads [previousDayLeftoverContext].
  Set<String> _aiConsentRoutes = const {};

  /// The route the current provider choice sends to.
  String get activeAiConsentRoute =>
      aiConsentRoute(provider.name, _serverBackend);

  bool hasAiConsent(String route) => _aiConsentRoutes.contains(route);

  /// The consent text ([aiConsentWordingVersion]) each grant was given
  /// under, and the wording update the user answered Not now to, by route.
  Map<String, int> _aiConsentVersions = const {};
  Map<String, int> _aiConsentUpdateDeclined = const {};

  /// The consent text [route] was allowed under: 0 = not allowed; 1 = a
  /// grant with no version recorded (every grant from before versions
  /// existed, the one-time seed included — they never saw a later text).
  int aiConsentVersion(String route) =>
      hasAiConsent(route) ? (_aiConsentVersions[route] ?? 1) : 0;

  /// Whether the user answered Not now when the app shell asked to allow
  /// [route] again (ui/ai_consent.dart askAiConsentUpdate): it is not
  /// asked again at launch, and the older grant stands as it was. A Not
  /// now given to any text from [aiConsentShellAskVersion] on counts —
  /// the shell asks about no newer one, so a Not now to the B14 question
  /// (stored as 2) still silences it. The decline is stored as the text
  /// shown then ([aiConsentWordingVersion]). The Edit meal note asks at
  /// its own send and remembers no Not now (ensureMealNoteConsent).
  bool aiConsentUpdateDeclined(String route) =>
      (_aiConsentUpdateDeclined[route] ?? 0) >= aiConsentShellAskVersion;

  Future<void> declineAiConsentUpdate(String route) async {
    _aiConsentUpdateDeclined = {
      ..._aiConsentUpdateDeclined,
      route: aiConsentWordingVersion,
    };
    await _prefs.setStringList(
        _kAiConsentUpdateDeclined, _versionEntries(_aiConsentUpdateDeclined));
    notifyListeners();
  }

  /// Whether a photo taken before 04:00 may also carry the previous day's
  /// meals (B14): only when the CURRENT recipient was allowed under the
  /// text that says so. An older grant keeps sending that day's meals
  /// only, as it agreed to. Read per photo by PhotoPipeline in both
  /// engines.
  bool get previousDayLeftoverContext =>
      aiConsentVersion(activeAiConsentRoute) >= aiConsentPreviousDayVersion;

  /// Allow ([granted]) or stop sending to [route]. Every grant is given
  /// under the text the dialogs show now, so it records
  /// [aiConsentWordingVersion]; withdrawing forgets the version and any
  /// answer to a wording update.
  Future<void> setAiConsent(String route, {required bool granted}) async {
    final next = {..._aiConsentRoutes};
    final versions = {..._aiConsentVersions};
    final declined = {..._aiConsentUpdateDeclined};
    if (granted) {
      next.add(route);
      versions[route] = aiConsentWordingVersion;
    } else {
      next.remove(route);
      versions.remove(route);
    }
    declined.remove(route);
    _aiConsentRoutes = next;
    _aiConsentVersions = versions;
    _aiConsentUpdateDeclined = declined;
    // The routes first: a grant interrupted before its version is written
    // reads as version 1 — the narrower of the two.
    await _prefs.setStringList(_kAiConsentRoutes, next.toList()..sort());
    await _prefs.setStringList(_kAiConsentVersions, _versionEntries(versions));
    await _prefs.setStringList(
        _kAiConsentUpdateDeclined, _versionEntries(declined));
    notifyListeners();
  }

  static List<String> _versionEntries(Map<String, int> m) =>
      [for (final e in m.entries) '${e.key}=${e.value}']..sort();

  /// `route=version` entries back into a map; a malformed one is dropped
  /// (a grant without its version reads as version 1).
  static Map<String, int> _readVersionEntries(List<String>? stored) {
    final out = <String, int>{};
    for (final entry in stored ?? const <String>[]) {
      final at = entry.lastIndexOf('=');
      if (at <= 0) continue;
      final v = int.tryParse(entry.substring(at + 1));
      if (v != null && v > 0) out[entry.substring(0, at)] = v;
    }
    return out;
  }

  /// Reads the routes, or — the first launch of a build that has them —
  /// seeds them ONCE: an install that accepted the camera-roll notice or
  /// runs the watcher already agreed to its current recipient, and keeps
  /// sending to it without a new prompt. Deliberately NOT gated on a
  /// configured key: a watcher that is on without a key would otherwise
  /// start sending, unasked, the moment a key is pasted. Every other
  /// install starts with none and is asked before its first send. A seed
  /// is written at once (by whichever engine loads first — both compute
  /// the same value), so a later provider change never re-derives it. An
  /// empty one needs no write: in this build the watcher switch and the
  /// notice flag only turn on together with a saved consent.
  Future<void> _loadAiConsent() async {
    // A seed below writes no version: it is a version-1 grant.
    _aiConsentVersions =
        _readVersionEntries(_prefs.getStringList(_kAiConsentVersions));
    _aiConsentUpdateDeclined =
        _readVersionEntries(_prefs.getStringList(_kAiConsentUpdateDeclined));
    final stored = _prefs.getStringList(_kAiConsentRoutes);
    if (stored != null) {
      _aiConsentRoutes = stored.toSet();
      return;
    }
    if (!_watcherEnabled && !_watcherDisclosureSeen) {
      _aiConsentRoutes = const {};
      return;
    }
    // The user's choice, never the service the mainland edition has in use
    // in its place: that one was not agreed to.
    _aiConsentRoutes = {aiConsentRoute(_provider.name, _serverBackend)};
    await _prefs.setStringList(
        _kAiConsentRoutes, _aiConsentRoutes.toList());
  }

  /// Re-reads the allowed recipients from disk. For the BACKGROUND run
  /// only — another isolate with its own preferences cache: the open app
  /// may have withdrawn a consent (Settings › Stop Sharing) since this
  /// engine loaded, and its photo pipeline asks again at each send
  /// (AiSendGate.refresh). The app's own engine never calls it: it is the
  /// one that writes the list, and a reload overlapping its own write
  /// could bring a consent just withdrawn back into memory. No stored
  /// list: the copy in memory stands. The text each grant was given under
  /// is re-read with it, so [previousDayLeftoverContext] follows an update
  /// question answered in the open app as well.
  Future<void> reloadAiConsent() async {
    await _prefs.reload();
    final stored = _prefs.getStringList(_kAiConsentRoutes);
    if (stored == null) return;
    _aiConsentRoutes = stored.toSet();
    _aiConsentVersions =
        _readVersionEntries(_prefs.getStringList(_kAiConsentVersions));
  }

  /// Spec §6 auto intake toggle — defaults false until permissions granted.
  bool get watcherEnabled => _watcherEnabled;

  Future<void> setWatcherEnabled(bool value) async {
    _watcherEnabled = value;
    await _prefs.setBool(_kWatcherEnabled, value);
    notifyListeners();
  }

  /// Whether the user has accepted the one-time "photos will be sent to
  /// your AI service" notice that turning on 监控相册 shows (App Store
  /// 5.1.2(i): explicit consent before personal data goes to a third-party
  /// AI). Device-local: never exported, never set by a setup link.
  bool get watcherDisclosureSeen => _watcherDisclosureSeen;

  Future<void> setWatcherDisclosureSeen(bool value) async {
    _watcherDisclosureSeen = value;
    await _prefs.setBool(_kWatcherDisclosureSeen, value);
    notifyListeners();
  }

  /// Whether the automatic intake logs photos it recognizes as taken with
  /// Meta glasses (design G3, the 'Meta glasses photos' switch; default
  /// [defaultWatchGlasses]). Off, they are not offered at all —
  /// PhotoPipeline.includeGlasses — and photos the user adds on purpose
  /// still go through. Read by both engines: the background run loads it
  /// with the rest at its start.
  bool get watchGlasses => _watchGlasses;

  /// The 'Meta glasses photos' switch for an install that never set it:
  /// on, except on Android (owner decision 8, 2026-11-20). An iPhone
  /// checks each glasses photo for food on the phone before anything is
  /// sent (di.dart's foodCheck, Apple's image classifier); Android has no
  /// such check, so there every one would go to the AI unchecked. Only
  /// the default: a value the user set, on or off, is stored and wins.
  static bool get defaultWatchGlasses =>
      defaultTargetPlatform != TargetPlatform.android;

  Future<void> setWatchGlasses(bool value) async {
    _watchGlasses = value;
    await _prefs.setBool(_kWatchGlasses, value);
    notifyListeners();
  }

  /// Settings › Photos › Skip near-copy photos (2026-11-30, the
  /// near-copy rule, core/near_copy.dart; default on). Off, the automatic
  /// intake sends every photo as it did before the rule: none is compared,
  /// held back or recorded. Read by both engines, for each photo; the
  /// background run loads it with the rest at its start.
  bool get skipNearCopies => _skipNearCopies;

  Future<void> setSkipNearCopies(bool value) async {
    _skipNearCopies = value;
    await _prefs.setBool(_kSkipNearCopies, value);
    notifyListeners();
  }

  /// Hide was tapped on Body's log check (core/log_check_logic.dart), and the
  /// card stays away for good: somebody who really eats this little would get
  /// the same wrong line again. There is no row in Settings to bring it back.
  bool get logCheckHidden => _logCheckHidden;

  Future<void> setLogCheckHidden(bool value) async {
    _logCheckHidden = value;
    await _prefs.setBool(_kLogCheckHidden, value);
    notifyListeners();
  }

  /// Settings › Photos › Notify When Logged: whether a background run posts
  /// a card for each meal it logs or changes (default on). An iPhone has
  /// one switch for all of an app's notifications: without this one, whoever
  /// wanted no card per meal lost the daily summary too. The notice that
  /// automatic logging is paused comes either way.
  bool get mealCards => _mealCards;

  Future<void> setMealCards(bool value) async {
    _mealCards = value;
    await _prefs.setBool(_kMealCards, value);
    notifyListeners();
  }

  /// The restaurant assist's mode (design R7a, `settings.restaurant_assist`):
  /// 'off' (the default) | 'auto' ('When unsure') | 'always'. Anything else
  /// stored reads as 'off', and so does every mode in the mainland edition,
  /// which has no lookups. Only the app engine reads it (MealAssist).
  String get restaurantAssist => mainlandEdition ? 'off' : _restaurantAssist;

  /// 'Use photo location' (`settings.restaurant_assist_location`): whether
  /// automatic lookups of restaurant meals may add the chains around where
  /// the photo was taken. iOS only — Android reads no photo location in v1,
  /// so it reads false there whatever is stored.
  bool get restaurantAssistLocation =>
      _restaurantAssistLocation &&
      defaultTargetPlatform == TargetPlatform.iOS;

  /// When the user agreed to the consent sheet, or null (no consent). Meals
  /// logged before it are never looked up automatically.
  DateTime? get restaurantAssistConsentAt => _restaurantAssistConsentAt;

  /// Whom that consent names: LookupSupport.recipientStamp — the provider id,
  /// plus for Claude Plan `:` and 8 hex characters of SHA-256 of the server
  /// host (never the host itself). Null without a consent.
  String? get restaurantAssistConsentRecipient =>
      _restaurantAssistConsentRecipient;

  /// Writes the restaurant assist's settings together, with ONE change
  /// notification, so MealAssist never sees a mode turned on without the
  /// consent stamped with it. Null leaves a value as it is; [clearConsent]
  /// forgets the consent. An unknown [mode] is stored as 'off'; a malformed
  /// [consentRecipient] is not stored (and the consent is cleared with it).
  Future<void> setRestaurantAssist({
    String? mode,
    bool? location,
    DateTime? consentAt,
    String? consentRecipient,
    bool clearConsent = false,
  }) async {
    if (mode != null) {
      _restaurantAssist = restaurantAssistModes.contains(mode) ? mode : 'off';
    }
    if (location != null) _restaurantAssistLocation = location;
    var forget = clearConsent;
    if (consentRecipient != null &&
        !_consentRecipientRe.hasMatch(consentRecipient)) {
      forget = true;
    }
    if (forget) {
      _restaurantAssistConsentAt = null;
      _restaurantAssistConsentRecipient = null;
    } else {
      if (consentAt != null) _restaurantAssistConsentAt = consentAt;
      if (consentRecipient != null) {
        _restaurantAssistConsentRecipient = consentRecipient;
      }
    }
    if (mode != null) {
      await _prefs.setString(_kRestaurantAssist, _restaurantAssist);
    }
    if (location != null) {
      await _prefs.setBool(_kRestaurantAssistLocation, location);
    }
    final at = _restaurantAssistConsentAt;
    final who = _restaurantAssistConsentRecipient;
    if (forget || at == null) {
      await _prefs.remove(_kRestaurantAssistConsentAt);
    } else {
      await _prefs.setString(
          _kRestaurantAssistConsentAt, at.toUtc().toIso8601String());
    }
    if (forget || who == null) {
      await _prefs.remove(_kRestaurantAssistConsentRecipient);
    } else {
      await _prefs.setString(_kRestaurantAssistConsentRecipient, who);
    }
    notifyListeners();
  }

  /// Spec §1.3 dietary-profile text; null when unset/blank.
  String? get dietaryProfile => _dietaryProfile;

  /// Saves the profile (the profile page calls it on every change of its
  /// field) and lifts a pause the own server's refusal of the profile
  /// armed ([_liftProfilePause]).
  Future<void> setDietaryProfile(String? value) async {
    final v = (value ?? '').trim();
    _dietaryProfile = v.isEmpty ? null : v;
    if (_dietaryProfile == null) {
      await _prefs.remove(_kDietaryProfile);
    } else {
      await _prefs.setString(_kDietaryProfile, _dietaryProfile!);
    }
    await _liftProfilePause();
    notifyListeners();
  }

  /// Daily-quota pause latch (spec §3.3): while now < this, photo analysis is
  /// skipped and NL requests are refused. Null = not paused. Also null for
  /// an end further out than any pause runs ([isQuotaPaused]), so no
  /// screen names that far date.
  DateTime? get quotaPauseUntil {
    final until = _quotaPauseUntil;
    if (until == null || _quotaPauseSkewed(until, DateTime.now())) return null;
    return until;
  }

  /// An edit of the AI settings ends the pause; [_credentialsEdited], which
  /// follows, plans the look for the photos it held back.
  Future<void> _liftQuotaPause() async {
    _quotaPauseUntil = null;
    _quotaPauseLifted = true;
    await _prefs.remove(_kQuotaPauseUntil);
  }

  /// Whether a pause end is stored at all, however far out: what a Gemini
  /// success clears ([quotaPauseUntil] hides a skewed one, which would
  /// otherwise come back as a pause in the last hours before its end).
  bool get hasStoredQuotaPause => _quotaPauseUntil != null;

  /// The longest a daily-quota pause runs: GeminiAnalyzer's
  /// dailyQuotaCooldown, the only arm (pinned equal in
  /// gemini_analyzer_test.dart; this library cannot import the analyzer).
  static const Duration quotaPauseMaxSpan = Duration(hours: 12);

  /// An end further out than [quotaPauseMaxSpan] was armed under a clock
  /// that has since been set back. Minutes of slack for NTP nudges, as for
  /// [isAnalysisBlocked].
  static bool _quotaPauseSkewed(DateTime until, DateTime now) =>
      until.isAfter(now.add(quotaPauseMaxSpan + const Duration(minutes: 5)));

  /// [forProvider] tags WHOSE quota this pause belongs to (defaults to the
  /// current provider). An analyzer must pass its own identity: a Gemini
  /// call still in flight after the user switched to OpenAI would
  /// otherwise arm a pause the clear-on-switch rule already ran for —
  /// dead-airing the NEW provider for up to 12 h.
  ///
  /// [revision]: the [credentialRevision] read before the refused request.
  /// An arm whose credentials an edit has replaced since (in either
  /// engine: [_newestCredentialRevision]) is dropped, before and after the
  /// write, as [blockAutomaticAnalysis] drops a refused key's pause: a key
  /// saved in the open app while a background run still sent the key it
  /// loaded, or while the app's own request was out, was paused for 12 h
  /// by the old key's daily 429 — the key-change clear had already run, or
  /// (the run's arm) never saw it (review of r4prefs-2, 2026-12-13).
  Future<void> setQuotaPauseUntil(DateTime? value,
      {AiProvider? forProvider, int? revision}) async {
    final checked = value != null && revision != null;
    if (checked) {
      await _prefs.reload();
      if (revision != _newestCredentialRevision) return;
    }
    _quotaPauseUntil = value;
    if (value == null) {
      await _prefs.remove(_kQuotaPauseUntil);
      await _prefs.remove(_kQuotaPauseProvider);
    } else {
      await _prefs.setString(
          _kQuotaPauseUntil, value.toUtc().toIso8601String());
      await _prefs.setString(
          _kQuotaPauseProvider, (forProvider ?? provider).name);
    }
    if (checked) {
      // An edit that landed between the check and the writes did not see
      // them on disk (its clear reads this engine's copy, or the other
      // engine's): caught here.
      await _prefs.reload();
      if (revision != _newestCredentialRevision) {
        _quotaPauseUntil = null;
        await _prefs.remove(_kQuotaPauseUntil);
        await _prefs.remove(_kQuotaPauseProvider);
      }
    }
    notifyListeners();
  }

  /// Paused only when the latch is live AND belongs to the CURRENT
  /// provider — another provider's quota never gates this one.
  /// "An analysis attempted right now could actually succeed": the ACTIVE
  /// provider has a key and the §3.3 quota latch is not armed. Every
  /// byte-reading trigger (launch/resume catch-up, watcher toggle, headless
  /// run) gates on this. Spelled out per call site it drifted once already —
  /// the check read the Gemini-only key, so server-provider users silently
  /// lost their catch-up scans.
  bool get canAnalyze =>
      (activeApiKey ?? '').trim().isNotEmpty && !isQuotaPaused;

  bool get isQuotaPaused {
    final until = _quotaPauseUntil;
    final now = DateTime.now();
    if (until == null || !now.isBefore(until)) return false;
    // No pause outlasts the cooldown it was armed for: one armed while the
    // clock read a month ahead refused every Gemini photo and chat request
    // for the month (h1213 r3time3-3). The latch below and iCloud Backup
    // (r2backup-1) have the same cap.
    if (_quotaPauseSkewed(until, now)) return false;
    final owner = _prefs.getString(_kQuotaPauseProvider);
    // Without its owner (a write cut off halfway) it holds the service in
    // use, whichever that is; but never the mainland edition's, as only
    // Gemini arms one.
    return owner == null ? !mainlandEdition : owner == provider.name;
  }

  /// [canAnalyze] for the AUTOMATIC scan (watcher, launch/resume catch-up,
  /// background run): also false while something holds it
  /// ([autoScanHeldKind]) and while it rests because the AI service cannot
  /// answer ([autoScanRests]). Deliberate adds (picker, share,
  /// 照片覆盖检查) keep using [canAnalyze] — a deliberate photo is how the
  /// user checks the fix, and it is told why.
  bool get canAutoAnalyze => autoScanHeldKind == null && !autoScanRests;

  /// Why no automatic photo is sent until something changes, so that a
  /// Retry could do nothing: the daily limit's pause, the
  /// automatic-analysis latch below, or a setting to correct
  /// ([AnalysisErrorKind.none], and Settings says which): no key,
  /// [autoAnalysisNeedsHttps], [autoAnalysisBadAddress], or an upload key
  /// that was saved for another address ([serverKeyForOtherAddress]: each
  /// photo would be read only to be refused, as for an http:// address).
  /// Null while nothing does; a rest is no hold ([endScanWait]).
  AnalysisErrorKind? get autoScanHeldKind {
    if (isQuotaPaused) return AnalysisErrorKind.quotaPaused;
    if (isAnalysisBlocked) {
      return AnalysisErrorKind.values.asNameMap()[analysisBlockedKind] ??
          AnalysisErrorKind.none;
    }
    return canAnalyze &&
            !autoAnalysisNeedsHttps &&
            !autoAnalysisBadAddress &&
            !serverKeyForOtherAddress
        ? null
        : AnalysisErrorKind.none;
  }

  /// The own server is the provider and its saved address is one the app
  /// sends nothing to (core/server_transport.dart: not https:// while the
  /// switch is on). Every automatic scan would read, hash and reserve the
  /// whole window only for each photo to be refused and released, every
  /// resume, library change and background run (review of the privacy
  /// lane, finding 1): the scan does not run, and Settings says why.
  bool get autoAnalysisNeedsHttps =>
      provider == AiProvider.server && serverAddressRefused(_serverBaseUrl);

  /// The own server is the provider and its saved address is one no request
  /// can be built on (core/server_transport.dart serverAddressUnusable: it
  /// does not parse — a letter O in the port — or carries a query or a
  /// fragment). The analyzer refuses each photo before the decode, so, as
  /// for [autoAnalysisNeedsHttps], every automatic scan read, hashed and
  /// reserved the window for nothing (settings-6): the scan does not run.
  /// The address field refuses such an address; this covers one saved
  /// before.
  bool get autoAnalysisBadAddress =>
      provider == AiProvider.server && serverAddressUnusable(_serverBaseUrl);

  /// How long a refusal parks the automatic scan. A rejected key stays
  /// rejected until the user edits it (which clears the latch at once);
  /// a region block lifts with the VPN node, and an empty balance with a
  /// top-up at the provider's console ('billing'), as an account or project
  /// it does not let use the service yet does there ('accountBlocked') —
  /// none edits anything here, so they are re-tried sooner (a passing Test
  /// This Provider or a deliberate add resumes them at once). Not shorter:
  /// each try uploads a photo, and most are refused as the one before.
  static const Duration rejectedKeyBlockTtl = Duration(hours: 24);
  static const Duration regionBlockTtl = Duration(hours: 2);
  static const Duration billingBlockTtl = Duration(hours: 2);

  /// A dietary profile too long for the own server (r171 C22) is refused
  /// until the user shortens it, and that edit lifts the pause at once
  /// ([setDietaryProfile]), as for a rejected key. A limit the server's
  /// owner raises edits nothing here: a deliberate add, or Test This
  /// Provider's photo round-trip, resumes the scan then.
  static const Duration profileTooLongBlockTtl = Duration(hours: 24);

  /// A model the own server's plan refuses for good (it needs usage
  /// credits the plan does not include, r4contract-1) is refused until
  /// another model, plan or provider is chosen, and that edit lifts the
  /// pause at once ([_credentialsEdited]). Credits bought for the plan
  /// edit nothing here: a deliberate add, or Test This Provider's photo
  /// round-trip, resumes the scan then.
  static const Duration modelRefusedBlockTtl = Duration(hours: 24);

  /// An own server that cannot run its AI (switched off, or a command or
  /// the plan's key missing on it) is fixed on the server, which edits
  /// nothing here: tried again as soon as a region block. Its free key
  /// check says whether it is fixed, so Test This Provider, like a
  /// deliberate add, resumes the scan at once ([credentialsProven]).
  static const Duration serverNotReadyBlockTtl = Duration(hours: 2);

  /// Automatic-analysis latch (2026-10-12): armed when an AUTOMATIC photo
  /// came back 'rejectedKey', 'regionBlocked', (run 7) 'billing',
  /// 'accountBlocked', (r171 C22) 'profileTooLong', the own server's refusal
  /// of the dietary profile, or 'unsendableKey', a key no request can carry.
  /// Without it,
  /// every scan — Android's 30-minute job, each launch/resume/library
  /// change, iOS's refresh — re-uploaded the whole lookback window against
  /// a key, region or profile that refuses each photo. Stores the KIND and
  /// the provider only, never anything derived from the key or the profile.
  /// Owned by the provider that set it, like the quota pause.
  bool get isAnalysisBlocked {
    final until = _analysisBlockedUntil;
    final now = DateTime.now();
    if (until == null || !now.isBefore(until)) return false;
    // No pause outlasts its kind's TTL: an end further out than that was
    // armed under a clock that has since been set back, and would park the
    // scan for as long as the skew. Minutes of slack for NTP nudges.
    final ttl = _analysisBlockTtl(_analysisBlockedKind);
    if (ttl == null ||
        until.isAfter(now.add(ttl + const Duration(minutes: 5)))) {
      return false;
    }
    // Unlike the quota pause, a pause WITHOUT its provider is not one: the
    // provider is written first, so a missing one is a torn arm (2026-10-12).
    final owner = _prefs.getString(_kAnalysisBlockedProvider);
    return owner != null && owner == provider.name;
  }

  /// Whether the pause stored is one of a service the mainland edition put
  /// aside ([provider]): an edit or a success of the one in use does not
  /// lift it.
  bool get _analysisBlockPutAside {
    final owner = _prefs.getString(_kAnalysisBlockedProvider);
    return mainlandEdition && owner != null && owner != provider.name;
  }

  /// 'badModel' (a model the provider does not have) |
  /// 'rejectedKey' | 'unsendableKey' | 'regionBlocked' | 'billing' |
  /// 'accountBlocked' | 'profileTooLong' | 'modelRefused' |
  /// 'serverNotReady' while
  /// [isAnalysisBlocked], else null.
  ///
  /// 'unsendableKey' is stored as 'rejectedKey', a word every version
  /// knows: an older one takes a stored kind it does not know for no pause
  /// and goes on scanning. The key itself tells the two apart here: with
  /// one no request can carry nothing is sent, so no provider can have
  /// rejected it, and since every key edit lifts the pause, a pause that
  /// holds is about the key saved now.
  String? get analysisBlockedKind {
    if (!isAnalysisBlocked) return null;
    return _analysisBlockedKind == 'rejectedKey' && _activeKeyUnsendable
        ? 'unsendableKey'
        : _analysisBlockedKind;
  }

  /// Whether the active provider's key has a character no request can
  /// carry (services/analyzer/api_key_chars.dart). Never the own server's
  /// upload key: its check and its line are its own
  /// (core/server_transport.dart serverKeySendable).
  bool get _activeKeyUnsendable =>
      provider != AiProvider.server &&
      !apiKeySendable((activeApiKey ?? '').trim());

  /// When the latch lifts by itself; null while it is not armed.
  DateTime? get analysisBlockedUntil =>
      isAnalysisBlocked ? _analysisBlockedUntil : null;

  /// The revision of the credentials this engine holds in memory: read at
  /// [load] with them, and moved by this engine's own edits. Every
  /// credential/provider/model/server edit bumps it and PERSISTS it, so
  /// the background engine (another isolate, its own preferences cache)
  /// sees the foreground's edits. Read BEFORE an analysis and handed to
  /// [blockAutomaticAnalysis], so a refusal of the key the user has just
  /// replaced does not park the new one. A plain counter — nothing derived
  /// from a key is ever stored.
  ///
  /// Not re-read from disk (hunt r4prefs-2, 2026-12-13): the background
  /// run keeps the key it loaded, and its refresh before each photo
  /// reloads the store; read from there, a key saved in the open app
  /// during the run gave the old key's refusal the new revision, and that
  /// refusal parked the new key for 24 h.
  int get credentialRevision => _credentialRevision;

  /// Whether credentials newer than [revision] were saved: by this engine,
  /// or on disk by the other one (as this engine's preferences cache last
  /// read it). The same test that drops a stale arm
  /// ([blockAutomaticAnalysis]). The background run keeps the setup it
  /// loaded, so after a key, model, plan or provider was saved in the open
  /// app during the run, its next upload would use the old one (review of
  /// r4contract-1).
  bool credentialsChangedSince(int revision) =>
      _newestCredentialRevision != revision;

  /// The newest revision this engine knows of: the one on disk (an edit in
  /// the other engine) or its own last edit, whichever is later. A reload
  /// whose reply was already on its way when an edit wrote puts the older
  /// value back over this engine's cache (the hazard UsualChoices and
  /// AssistDailyBudget document), and a revision counted from there was
  /// written twice, by two different edits (hunt r4prefs-2).
  int get _newestCredentialRevision =>
      max(_prefs.getInt(_kCredentialRevision) ?? 0, _credentialRevision);

  /// Arm the latch for [kind] ('rejectedKey' | 'unsendableKey' | 'badModel' |
  /// 'regionBlocked' | 'billing' | 'accountBlocked' | 'profileTooLong' |
  /// 'modelRefused' | 'serverNotReady'; anything else is ignored), for that
  /// kind's TTL. [revision] stale =
  /// dropped: compared against the revision ON DISK (or this engine's own
  /// later edit, [_newestCredentialRevision]), before and after the write,
  /// because the edit that made it stale may have happened in the other
  /// isolate. [now] is a test seam.
  Future<void> blockAutomaticAnalysis(String kind,
      {int? revision, DateTime? now}) async {
    // The word every version reads as a pause ([analysisBlockedKind]).
    final stored = kind == 'unsendableKey' ? 'rejectedKey' : kind;
    final ttl = _analysisBlockTtl(stored);
    if (ttl == null) return;
    if (revision != null) {
      await _prefs.reload();
      if (revision != _newestCredentialRevision) return;
    }
    final until = (now ?? DateTime.now()).add(ttl);
    _analysisBlockedUntil = until;
    _analysisBlockedKind = stored;
    // Provider FIRST: a pause without its owner reads as no pause, so an
    // arm cut short in between parks nothing.
    await _prefs.setString(_kAnalysisBlockedProvider, provider.name);
    await _prefs.setString(_kAnalysisBlockedKind, stored);
    await _prefs.setString(
        _kAnalysisBlockedUntil, until.toUtc().toIso8601String());
    if (revision != null) {
      // An edit that landed between the check above and these writes has
      // already removed the keys — or will find these and remove them; one
      // that removed them BEFORE the writes is caught here.
      await _prefs.reload();
      if (revision != _newestCredentialRevision) {
        await _removeAnalysisBlock();
        return;
      }
    }
    // Re-read what is now on disk: a reloadAnalysisBlock (a resume, the
    // pipeline's refresh) that ran between the writes above read them half
    // done and cleared the in-memory pause set at the top, and this notify
    // then showed the Settings footer "not paused" (2026-10-12).
    _readAnalysisBlock();
    notifyListeners();
  }

  static Duration? _analysisBlockTtl(String? kind) => switch (kind) {
        // A model the provider does not have ('badModel') is like a rejected
        // key: refused until the user chooses another, which lifts the pause.
        'rejectedKey' || 'badModel' => rejectedKeyBlockTtl,
        'regionBlocked' => regionBlockTtl,
        'billing' || 'accountBlocked' => billingBlockTtl,
        'profileTooLong' => profileTooLongBlockTtl,
        'modelRefused' => modelRefusedBlockTtl,
        'serverNotReady' => serverNotReadyBlockTtl,
        _ => null,
      };

  /// Lift the latch: an analysis succeeded, so the key and region work.
  /// Touches the stored keys only when a pause is actually set — in this
  /// isolate's copy, or on disk (the background engine may have armed it
  /// since this one loaded): every successful photo comes through here.
  /// The photos the pause held back are looked for at once.
  Future<void> clearAnalysisBlock() async {
    final wasSet = _analysisBlockedUntil != null;
    if (!wasSet && !_analysisBlockStored()) {
      await _prefs.reload();
      if (!_analysisBlockStored()) return;
    }
    if (_analysisBlockPutAside) return;
    await _removeAnalysisBlock();
    if (wasSet) await _lookForPhotosNow();
  }

  /// Something proved the ACTIVE provider's credentials work (测试 AI 服务's
  /// key probe answered OK): lift a 'rejectedKey', 'billing' or
  /// 'accountBlocked' pause it owns, and a 'regionBlocked' or
  /// 'profileTooLong' one only when [reachedGeneration] — the probe went
  /// through the provider's generation endpoint, which is where a region is
  /// refused (the server's probe is its auth check, which is not). For the own server only the
  /// photo round-trip passes it, and only a photo carries the dietary
  /// profile: its key check never sends it, so a pass there would lift a
  /// profile pause only for the next catch-up to upload a photo for the
  /// same refusal and post the notice again (r171 C22). Nor does it run
  /// the model, so a 'modelRefused' pause waits for the photo too.
  ///
  /// The photos that waited are looked for at once: those of the pause
  /// lifted here, and those of one that the edit just before it lifted.
  Future<void> credentialsProven({required bool reachedGeneration}) async {
    await reloadAnalysisBlock();
    // The service itself answered: it can be asked about photos again.
    if (reachedGeneration) {
      await noteScanAnswered();
      if (autoScanLookAt != null) await _lookForPhotosNow();
    }
    final kind = _prefs.getString(_kAnalysisBlockedKind);
    if (kind == null) return;
    final owner = _prefs.getString(_kAnalysisBlockedProvider);
    if (owner != null && owner != provider.name) return;
    if ((kind == 'regionBlocked' ||
            kind == 'profileTooLong' ||
            kind == 'modelRefused') &&
        !reachedGeneration) {
      return;
    }
    final wasSet = _analysisBlockedUntil != null;
    await _removeAnalysisBlock();
    if (wasSet) await _lookForPhotosNow();
  }

  /// The dietary profile was edited: lift a pause the own server's refusal
  /// of it armed ('profileTooLong'), as a key edit lifts a rejected key's —
  /// the next automatic photo is the test of the new text, in either
  /// engine (a background run re-reads the profile before each photo:
  /// [reloadAnalysisBlock]). A photo already at the server with the old
  /// text can still come back refused after the edit and arm the pause
  /// again for its 24 h: the edit bumps no revision, since a stale arm
  /// keeps that photo as failed instead of holding it. Only that kind:
  /// a profile says nothing about a key, a region or a balance. Read from
  /// disk: the background engine may have armed it since this isolate
  /// last looked. Only the own server refuses a profile, and a provider
  /// switch lifts every pause, so no other provider has one to lift.
  Future<void> _liftProfilePause() async {
    if (_provider != AiProvider.server) return;
    await reloadAnalysisBlock();
    if (_prefs.getString(_kAnalysisBlockedKind) != 'profileTooLong') return;
    await _removeAnalysisBlock();
    // As after any edit that lifts a pause: a minute later.
    await _moveScanWait((wait) => wait.edited(scanWaitClock(),
        revision: _newestCredentialRevision, liftedPause: true));
  }

  bool _analysisBlockStored() =>
      _prefs.getString(_kAnalysisBlockedUntil) != null ||
      _prefs.getString(_kAnalysisBlockedKind) != null ||
      _prefs.getString(_kAnalysisBlockedProvider) != null;

  Future<void> _removeAnalysisBlock() async {
    _analysisBlockedUntil = null;
    _analysisBlockedKind = null;
    await _prefs.remove(_kAnalysisBlockedUntil);
    await _prefs.remove(_kAnalysisBlockedKind);
    await _prefs.remove(_kAnalysisBlockedProvider);
    // Only when this copy has it: one left behind names the end of a pause
    // that is gone, which no later pause shares.
    if (_prefs.containsKey(_kAnalysisBlockedSaid)) {
      await _prefs.remove(_kAnalysisBlockedSaid);
    }
    // Always: the background run writes it, so this copy may not have it, and
    // one left behind would hold back the card of the next pause.
    await _prefs.remove(_kAnalysisBlockedCard);
  }

  /// The open app said the pause that holds now where the user could see
  /// it, in its snackbar with the app on screen (autoScanLatchFor's
  /// onScreen): the background run, which posts a card for a pause armed
  /// while it ran, leaves this one to that notice
  /// (ui/background_glue.dart headlessBackfillWith, h4 r4scan-3). Stored
  /// as that pause's end, which no later arm repeats, so a pause armed
  /// after it, in either engine, is not taken for it. Nothing while no
  /// pause holds.
  Future<void> markAnalysisBlockSaid() async {
    if (!isAnalysisBlocked) return;
    final until = _prefs.getString(_kAnalysisBlockedUntil);
    if (until == null) return;
    await _prefs.setString(_kAnalysisBlockedSaid, until);
  }

  /// Whether the pause that holds now was said on screen
  /// ([markAnalysisBlockSaid]). The other engine reads it after
  /// [reloadAnalysisBlock].
  bool get analysisBlockSaid {
    if (!isAnalysisBlocked) return false;
    final said = _prefs.getString(_kAnalysisBlockedSaid);
    return said != null && said == _prefs.getString(_kAnalysisBlockedUntil);
  }

  /// How often the background run posts a card for a pause of the same kind
  /// at the same provider. An empty balance is tried again every two hours
  /// ([billingBlockTtl]), and a card for each try sounded twelve times a day
  /// for one thing to fix. An hour less than a day: the pauses that last 24
  /// hours keep their card a day.
  static const Duration analysisBlockCardEvery = Duration(hours: 23);

  /// Whether the background run posts a card for the pause that holds now:
  /// none like it was posted within [analysisBlockCardEvery]. Lifting a pause
  /// forgets the last card ([_removeAnalysisBlock]), so one that comes back
  /// after a fix is said at once. A card from the future (the clock was set
  /// back) does not count.
  bool analysisBlockCardDue({DateTime? now}) {
    if (!isAnalysisBlocked) return false;
    final last = _prefs.getString(_kAnalysisBlockedCard);
    final owner = '${_analysisBlockOwner()} ';
    if (last == null || !last.startsWith(owner)) return true;
    final at = DateTime.tryParse(last.substring(owner.length));
    if (at == null) return true;
    final age = (now ?? DateTime.now()).difference(at);
    return age.isNegative || age >= analysisBlockCardEvery;
  }

  /// The background run posted a card for the pause that holds now.
  Future<void> markAnalysisBlockCard({DateTime? now}) async {
    if (!isAnalysisBlocked) return;
    final at = (now ?? DateTime.now()).toUtc().toIso8601String();
    await _prefs.setString(
        _kAnalysisBlockedCard, '${_analysisBlockOwner()} $at');
  }

  /// What the stored pause is about and at which provider.
  String _analysisBlockOwner() =>
      '${_prefs.getString(_kAnalysisBlockedKind)} '
      '${_prefs.getString(_kAnalysisBlockedProvider)}';

  /// Re-read the latch from disk: the background engine (another isolate,
  /// its own preferences cache) may have armed or cleared it since this
  /// one loaded. Called before the resume catch-up.
  ///
  /// [dietaryProfile]: re-read the profile too — the background run's
  /// latch, before each automatic photo (autoScanLatchFor). That run keeps
  /// the profile it loaded; once an edit in the open app lifted the
  /// 'profileTooLong' pause, its next photo carried the old text again
  /// and re-armed the pause against the shortened profile (review of r171
  /// C22). Never for the open app: its copy is the one its profile page
  /// writes, and a reload that overlaps a keystroke's write can read the
  /// older text back.
  ///
  /// The scan's rest ([autoScanRests]), which either engine notes, is read
  /// with it.
  Future<void> reloadAnalysisBlock({bool dietaryProfile = false}) async {
    Object state() =>
        (_analysisBlockedUntil, _analysisBlockedKind, _scanWait.encode());
    final before = state();
    await _prefs.reload();
    _readAnalysisBlock();
    _readScanWait();
    if (dietaryProfile) {
      final profile = (_prefs.getString(_kDietaryProfile) ?? '').trim();
      _dietaryProfile = profile.isEmpty ? null : profile;
    }
    if (state() != before) notifyListeners();
  }

  void _readAnalysisBlock() {
    final kind = _prefs.getString(_kAnalysisBlockedKind);
    final until = DateTime.tryParse(
            _prefs.getString(_kAnalysisBlockedUntil) ?? '')
        ?.toLocal();
    // Every kind _analysisBlockTtl knows: an arm of any other kind would
    // be erased by blockAutomaticAnalysis's own trailing re-read.
    final known = _analysisBlockTtl(kind) != null;
    _analysisBlockedUntil = known ? until : null;
    _analysisBlockedKind = known && until != null ? kind : null;
  }

  /// The clock the scan's rest is judged by; a test hands in its own.
  @visibleForTesting
  DateTime Function() scanWaitClock = DateTime.now;

  /// The automatic scan's rest while the AI service cannot answer
  /// (services/photo/scan_wait.dart). One noted under other AI settings
  /// says nothing about the ones in use.
  ScanWait get _wait => _scanWait.revision == _newestCredentialRevision
      ? _scanWait
      : ScanWait.none;

  void _readScanWait() =>
      _scanWait = ScanWait.decode(_prefs.getString(_kScanWait));

  /// Whether automatic photos are left unread for now; why, and until when.
  bool get autoScanRests => _wait.holds(scanWaitClock());
  AnalysisErrorKind? get autoScanRestKind => autoScanRests ? _wait.kind : null;
  DateTime? get autoScanRestUntil => autoScanRests ? _wait.nextAt : null;

  /// The photos it was refused for since the last answer.
  List<String> get autoScanRefused =>
      autoScanRests ? [..._wait.tries.keys] : const <String>[];

  /// When the open app looks for photos again by itself (LookAgainTimer).
  DateTime? get autoScanLookAt => _wait.nextAt;

  /// Whether the user asked for the look that is under way
  /// ([endScanWait]), and none of its photos was answered or refused yet.
  bool get autoScanAsked => _wait.asked;

  /// Why the photo [assetId] leaves its turn to one the AI service was
  /// asked about less often ([ScanWait.passesOver]); null: it takes its
  /// turn.
  AnalysisErrorKind? autoScanPassesOver(String assetId) =>
      _wait.passesOver(assetId, scanWaitClock()) ? _wait.kind : null;

  /// The AI service could not answer about the automatic photo [assetId],
  /// sent under the credentials [revision]; [named]: how long it asked to
  /// wait. Dropped when they were edited since.
  Future<void> noteScanRefused(String assetId, AnalysisErrorKind kind,
          {required int revision, Duration? named}) =>
      _moveScanWait((wait) => revision == _newestCredentialRevision
          ? wait.refused(assetId, kind, scanWaitClock(),
              revision: revision, named: named)
          : wait);

  /// It answered about a photo, whoever added it.
  Future<void> noteScanAnswered() async {
    if (_prefs.getString(_kScanWait) == null) return;
    await _moveScanWait((wait) => wait.answered(scanWaitClock()));
  }

  /// The user opened the app or came back to it, or a background run
  /// starts ([ScanWait.forVisit]).
  Future<void> startScanVisit() =>
      _moveScanWait((wait) => wait.forVisit(scanWaitClock()));

  /// The AI service works again: the open app looks for the photos that
  /// waited now, not only when it is opened the next time. Tells the
  /// listeners.
  Future<void> _lookForPhotosNow() => _moveScanWait((_) => ScanWait.lookAt(
      scanWaitClock(),
      revision: _newestCredentialRevision));

  /// The user asked for the photos to be looked at now.
  Future<void> endScanWait() => _moveScanWait(
      (_) => ScanWait.askedFor(revision: _newestCredentialRevision));

  /// [change] on top of what the other engine noted last. Never throws: a
  /// store that cannot be read or written costs an upload too many, never
  /// a scan.
  Future<void> _moveScanWait(ScanWait Function(ScanWait wait) change) async {
    try {
      await _prefs.reload();
      _readScanWait();
    } catch (_) {}
    final now = _wait, next = change(now);
    if (identical(next, now)) return;
    _scanWait = next;
    try {
      await _storeScanWait();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _storeScanWait() {
    final text = _scanWait.encode();
    return text == null
        ? _prefs.remove(_kScanWait)
        : _prefs.setString(_kScanWait, text);
  }

  /// Every edit that can change whether a photo is accepted — a key, the
  /// provider, a model, the server address, plan or model, the server's
  /// Claude sign-in — lifts the latch: the next automatic photo is the test
  /// of the new setup. Even a same-value re-save counts (the user may have
  /// fixed the account at the provider's console). The revision is bumped
  /// BEFORE the removal and the removal is unconditional: the background
  /// engine may have armed the pause on disk without this isolate's copy
  /// knowing.
  ///
  /// The same goes for a daily-quota pause: the key, provider and setup
  /// edits lift it when this engine's copy holds one, and the background
  /// run's arm since this engine loaded is in no copy here. Left on disk,
  /// it paused the key that replaced the refused one for 12 h from the next
  /// launch or run (review of r4prefs-2). Lifted at any edit: which
  /// credentials it was armed for is not known here, and if they are still
  /// the ones in use their next refusal arms it again.
  ///
  /// The scan's rest ends too: a look for photos that was planned comes a
  /// minute after the last edit ([ScanWait.edited]), and so does one for the
  /// photos a lifted pause held back.
  ///
  /// [liftPauses] false: another service is in use with nothing edited
  /// ([setMainlandStore]).
  Future<void> _credentialsEdited({bool liftPauses = true}) async {
    final next = _newestCredentialRevision + 1;
    final liftBlock = liftPauses && !_analysisBlockPutAside;
    final look = _wait.edited(scanWaitClock(),
        revision: next,
        liftedPause: _quotaPauseLifted ||
            (liftBlock && _analysisBlockedUntil != null));
    _quotaPauseLifted = false;
    _credentialRevision = next;
    _scanWait = look;
    await _prefs.setInt(_kCredentialRevision, next);
    if (liftBlock) await _removeAnalysisBlock();
    // Not over the look that a later edit planned meanwhile.
    if (_credentialRevision == next) {
      _scanWait = look;
      await _storeScanWait();
    }
    if (liftPauses && _quotaPauseUntil == null) {
      await _prefs.remove(_kQuotaPauseUntil);
    }
  }
}

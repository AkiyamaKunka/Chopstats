/// In-memory fakes of the core contracts + UI seams for widget tests.
/// No network, no platform channels.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show ChangeNotifier, Listenable, ValueNotifier;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:calorie_tracker/core/ai_consent.dart'
    show aiConsentWordingVersion, allAiConsentRoutes;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_correction.dart'
    show MealCorrectionInput, MealNoChange;
import 'package:calorie_tracker/core/outcome_kind.dart' show AnalysisErrorKind;
import 'package:calorie_tracker/core/server_transport.dart'
    show
        serverAddressRefused,
        serverAddressUnusable,
        serverKeyForOtherHost,
        serverKeyHostOf,
        serverKeyShownAt;
import 'package:calorie_tracker/services/analysis_keep_alive.dart'
    show AnalysisKeepAlive;
import 'package:calorie_tracker/services/backup/file_pick_channel.dart'
    show LatePick;
import 'package:calorie_tracker/services/backup/save_file_channel.dart'
    show SaveFileStatus;
import 'package:calorie_tracker/services/describe_draft.dart';
import 'package:calorie_tracker/services/local_store.dart'
    show LocalNoBackupStore;
import 'package:calorie_tracker/services/meal_checks_done.dart'
    show MealChecksDone;
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart'
    show originalBytesMd5;
import 'package:calorie_tracker/services/photo/scan_status.dart'
    show PhotoScanStatus;
import 'package:calorie_tracker/services/usual/usual_foods.dart'
    show UsualChoices, UsualFoods;
import 'package:calorie_tracker/ui/described_meals.dart' show DescribedMeals;
import 'package:calorie_tracker/ui/meal_in_use.dart';
import 'package:calorie_tracker/ui/meal_reveal.dart' show MealReveals;
import 'package:calorie_tracker/ui/meal_thumbs.dart' show MealThumbResolver;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/picked_photo_queue.dart'
    show PickedPhotoQueue;
import 'package:calorie_tracker/ui/restaurant_assist_controls.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart' show AddTextScreen;
import 'package:calorie_tracker/ui/services.dart';

import '../support/fake_meals_dao.dart';

export '../support/fake_meals_dao.dart' show BaseFakeDao, MealWrites;

/// The ui suite's DAO: everything from [BaseFakeDao] plus the cascade-style
/// `seed(Meal)` these tests use. (The base deliberately declares no seed —
/// the nl suite's differs in signature.)
class FakeDao extends BaseFakeDao {
  void seed(Meal meal) => put(meal);
}

class FakeAnalyzer implements AnalyzerService {
  AnalysisOutcome nextPhotoOutcome =
      const AnalysisOutcome(wall: Duration.zero);
  Map<String, dynamic>? nextTextIntent;

  /// Test hook: awaited inside analyzePhoto (concurrency probes).
  Future<void> Function()? onAnalyze;

  /// Test hook: controls validateKey resolution. Default resolves null (OK).
  Future<String?> Function(String apiKey)? onValidateKey;

  /// Records the compacts the pipeline sent for the auto-leftover check.
  List<Map<String, dynamic>>? lastRecentMeals;

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    lastRecentMeals = recentMeals;
    if (onAnalyze != null) await onAnalyze!();
    return nextPhotoOutcome;
  }

  @override
  Future<Map<String, dynamic>?> textIntent(String prompt) async =>
      nextTextIntent;

  /// Canned leftover reply for the deduction-flow tests; records the
  /// compact original the flow sent.
  Map<String, dynamic>? nextLeftover;
  String? lastLeftoverCompact;

  @override
  Future<Map<String, dynamic>?> leftoverIntent(
      Uint8List originalBytes, String originalCompact) async {
    lastLeftoverCompact = originalCompact;
    return nextLeftover;
  }

  @override
  Future<String?> validateKey(String apiKey) =>
      onValidateKey?.call(apiKey) ?? Future.value(null);

  /// Diagnostics-facing probe. Default derives from [onValidateKey] like
  /// the contract's own default; [onProbeKey] overrides it for the cases
  /// validateKey CANNOT express (out of credit vs rate-limited).
  Future<KeyProbe> Function(String apiKey)? onProbeKey;

  @override
  Future<KeyProbe> probeKey(String apiKey) async {
    if (onProbeKey != null) return onProbeKey!(apiKey);
    final error = await validateKey(apiKey);
    return error == null
        ? const KeyProbe(KeyProbeResult.ok)
        : KeyProbe(KeyProbeResult.rejected, message: error);
  }
}

class FakeExecutor implements NlExecutor, MealNoteCorrector {
  List<NlReply> nextReplies = const [NlReply('ok')];

  /// A note in Edit meal: what [noteRefusal] answers (null: a note can be
  /// sent), what [correctMeal] answers, every note sent with the meal it
  /// was about, and a hook awaited before answering (a request in flight).
  String? noteRefusalText;
  MealNoteOutcome nextNoteOutcome =
      const MealNoteOutcome(reply: MealNoChange(''));
  final List<(MealCorrectionInput, String)> correctedNotes = [];
  Future<void> Function()? onCorrect;

  @override
  String? noteRefusal() => noteRefusalText;

  @override
  Future<MealNoteOutcome> correctMeal(
      MealCorrectionInput meal, String note) async {
    correctedNotes.add((meal, note));
    if (onCorrect != null) await onCorrect!();
    return nextNoteOutcome;
  }
  final List<String> handledTexts = [];
  final List<List<int>> confirmedDeletes = [];
  String confirmResult = 'Deleted.';

  @override
  Future<List<NlReply>> handleText(String userText) async {
    handledTexts.add(userText);
    return nextReplies;
  }

  @override
  Future<String> confirmPendingDelete(List<int> mealIds) async {
    confirmedDeletes.add(mealIds);
    return confirmResult;
  }

  /// Scripted describe result; default is a simple food analysis.
  DescribeOutcome nextDescribe = const DescribeOutcome(analysis: {
    'is_food': true,
    'meal_description': 'Beef noodle soup',
    'total_calories': 650,
    'total_protein_g': 30,
    'total_carbs_g': 80,
    'total_fat_g': 18,
  });
  final List<String> describedTexts = [];

  /// Awaited before a describe answers: the request on its way.
  Future<void> Function()? onDescribe;

  @override
  Future<DescribeOutcome> describeMeal(String text,
      {bool Function()? stillWanted}) async {
    describedTexts.add(text);
    final outcome = nextDescribe;
    await onDescribe?.call();
    return outcome;
  }
}

/// The phone's store, in memory: it outlives what writes to it, as a file
/// outlives the app.
class FakeLocalStore implements LocalNoBackupStore {
  final Map<String, Map<String, Object?>> documents = {};

  /// Holds a read until it completes.
  Completer<void>? slowRead;

  /// Without room: nothing is written over a document that is there, as the
  /// new one is written beside it first.
  bool full = false;

  @override
  Future<Map<String, Object?>> read(String name, {int? version}) async {
    await slowRead?.future;
    final document = documents[name] ?? {};
    return version == null || document['v'] == version ? document : {};
  }

  /// As the phone's store: only a name and values that a file can have.
  @override
  Future<bool> write(String name, Map<String, Object?> document,
      {required int version}) async {
    if (full && documents.containsKey(name)) return false;
    if (!RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(name)) return false;
    try {
      documents[name] = jsonDecode(jsonEncode({...document, 'v': version}))
          as Map<String, Object?>;
    } catch (_) {
      return false;
    }
    return true;
  }

  @override
  Future<bool> delete(String name) async {
    documents.remove(name);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeSettings with ChangeNotifier implements SettingsStore {
  /// Provider-scoped keys, like the real store: [apiKey] reads/writes the
  /// CURRENT provider's slot so tests can catch cross-provider misrouting.
  final Map<String, String> keysByProvider;

  @override
  String get apiKey => keysByProvider[provider] ?? '';
  set apiKey(String v) => keysByProvider[provider] = v;
  @override
  String provider = 'gemini';
  @override
  bool isQuotaPaused = false;
  @override
  DateTime? quotaPauseUntil;
  @override
  bool get canAnalyze => apiKey.trim().isNotEmpty && !isQuotaPaused;
  @override
  bool get canAutoAnalyze =>
      canAnalyze &&
      autoScanBlockedKind == null &&
      autoScanRestUntil == null &&
      // As AppSettings.autoAnalysisNeedsHttps.
      !(provider == 'server' && serverAddressRefused(serverBaseUrl)) &&
      // As AppSettings.autoAnalysisBadAddress.
      !(provider == 'server' && serverAddressUnusable(serverBaseUrl)) &&
      // As AppSettings.serverKeyForOtherAddress.
      !(provider == 'server' &&
          serverKeyForOtherHost(serverKeyHost, serverBaseUrl));
  @override
  String? autoScanBlockedKind;
  @override
  DateTime? autoScanBlockedUntil;
  int reloadAutoScanBlockCalls = 0;
  @override
  Future<void> reloadAutoScanBlock() async => reloadAutoScanBlockCalls++;
  @override
  AnalysisErrorKind? autoScanRestKind;
  @override
  DateTime? autoScanRestUntil;
  @override
  Future<void> endAutoScanRest() async {
    autoScanRestKind = null;
    autoScanRestUntil = null;
    notifyListeners();
  }

  /// One entry per [credentialsProven] call: its reachedGeneration.
  final List<bool> credentialsProvenCalls = [];
  @override
  Future<void> credentialsProven({required bool reachedGeneration}) async =>
      credentialsProvenCalls.add(reachedGeneration);

  @override
  bool activeKeyRefused = false;

  /// AI consent routes (core/ai_consent.dart). Every recipient is allowed
  /// by default — an install that agreed before these questions existed —
  /// so suites about something else see no dialog; the consent suites
  /// start from an empty set.
  Set<String> aiConsent = {...allAiConsentRoutes};

  /// Every [setAiConsent] call, in order: (route, granted).
  final List<(String, bool)> aiConsentWrites = [];
  @override
  bool hasAiConsent(String route) => aiConsent.contains(route);
  @override
  Future<void> setAiConsent(String route, {required bool granted}) async {
    aiConsentWrites.add((route, granted));
    aiConsent = granted ? {...aiConsent, route} : ({...aiConsent}..remove(route));
    // As AppSettings: a grant is given under the current text.
    aiConsentVersions = granted
        ? {...aiConsentVersions, route: aiConsentWordingVersion}
        : ({...aiConsentVersions}..remove(route));
    aiConsentUpdateDeclines.remove(route);
    notifyListeners();
  }

  /// The consent text each grant was given under (aiConsentVersion). Every
  /// default grant is at the current one, so suites about something else
  /// see no wording-update question either; a missing entry is version 1.
  Map<String, int> aiConsentVersions = {
    for (final r in allAiConsentRoutes) r: aiConsentWordingVersion,
  };
  final Set<String> aiConsentUpdateDeclines = {};
  @override
  int aiConsentVersion(String route) =>
      hasAiConsent(route) ? (aiConsentVersions[route] ?? 1) : 0;
  @override
  bool aiConsentUpdateDeclined(String route) =>
      aiConsentUpdateDeclines.contains(route);
  @override
  Future<void> declineAiConsentUpdate(String route) async {
    aiConsentUpdateDeclines.add(route);
    notifyListeners();
  }

  @override
  bool mealLogged = false;
  int markMealLoggedCalls = 0;
  @override
  Future<void> markMealLogged() async {
    markMealLoggedCalls++;
    mealLogged = true;
  }
  /// Provider-scoped MODELS too — the real store keeps one per provider,
  /// and a shared field made provider-switch tests pass while production
  /// would have shown Gemini's model under Doubao (review 2026-07-31).
  final Map<String, String> modelsByProvider;

  @override
  String get model => modelsByProvider[provider] ?? '';
  set model(String v) => modelsByProvider[provider] = v;
  @override
  int lookbackDays;
  @override
  String reportTime;
  @override
  bool summaryEnabled;
  @override
  bool watcherEnabled;
  @override
  bool watcherDisclosureSeen;
  @override
  bool watchGlasses;
  @override
  bool skipNearCopies;
  @override
  bool logCheckHidden = false;
  @override
  bool mealCards = true;
  @override
  String dietaryProfile;
  @override
  String serverBaseUrl = '';
  @override
  String serverBackend = 'claude';
  int updateCalls = 0;

  /// The host the server upload key was saved for, when it is not the
  /// current address's (AppSettings.serverKeyHost). Null, the default: the
  /// key is the address's own, as one typed or set up for it is; a test of
  /// a key saved for another server sets it. A new key, a setup link and
  /// [bindServerKeyToAddress] clear it, as they bind the key here.
  String? keySavedFor;
  @override
  String? get serverKeyHost => (keysByProvider['server'] ?? '').trim().isEmpty
      ? null
      : keySavedFor ?? serverKeyHostOf(serverBaseUrl);

  /// A key kept whose server is not known (AppSettings
  /// .serverKeyHostUnknown). Not the upload key: leave the server's entry in
  /// [keysByProvider] empty with it. [bindServerKeyToAddress] at an address
  /// naming a host makes it the key; a key entered or a setup link replaces
  /// it; [removeServerKeyOfUnknownHost] removes it.
  String? keyOfUnknownHost;
  @override
  bool get serverKeyHostUnknown => keyOfUnknownHost != null;

  @override
  String get serverKeyForAddress {
    final key = (keysByProvider['server'] ?? '').trim();
    return key.isNotEmpty && serverKeyShownAt(serverKeyHost, serverBaseUrl)
        ? key
        : '';
  }

  @override
  String? serverKeyFor(String host) {
    final key = (keysByProvider['server'] ?? '').trim();
    final bound = serverKeyHost;
    return key.isNotEmpty && bound != null && bound == host.toLowerCase()
        ? key
        : null;
  }

  /// Every [setServerKeyFromField] call: (value, filledAt, accepted).
  final List<(String, String, bool)> keyFieldWrites = [];

  /// As AppSettings.setServerKeyFromField: refused once the address moved
  /// to another host than the one the field was filled at; else the field
  /// is the address's key (empty deletes it only when the field showed it).
  @override
  Future<bool> setServerKeyFromField(String value,
      {required String filledAt}) async {
    final accepted =
        serverKeyHostOf(filledAt) == serverKeyHostOf(serverBaseUrl);
    keyFieldWrites.add((value, filledAt, accepted));
    if (!accepted) return false;
    final v = value.trim();
    if (v.isNotEmpty || serverKeyForAddress.isNotEmpty) {
      keysByProvider['server'] = v;
      keySavedFor = null; // bound here, or to the first address saved
      keyOfUnknownHost = null; // replaced
      notifyListeners();
    }
    return true;
  }

  @override
  Listenable get changes => this;

  int bindServerKeyCalls = 0;
  @override
  Future<void> bindServerKeyToAddress() async {
    bindServerKeyCalls++;
    final kept = keyOfUnknownHost;
    if (kept != null && serverKeyHostOf(serverBaseUrl) != null) {
      keysByProvider['server'] = kept;
      keyOfUnknownHost = null;
    }
    keySavedFor = null;
    notifyListeners();
  }

  int removeKeptKeyCalls = 0;

  /// As AppSettings.removeServerKeyOfUnknownHost: the key kept whose
  /// server is not known goes; the upload key stays.
  @override
  Future<void> removeServerKeyOfUnknownHost() async {
    removeKeptKeyCalls++;
    if (keyOfUnknownHost == null) return;
    keyOfUnknownHost = null;
    notifyListeners();
  }

  /// Every [applyServerSetup] call: (backend, address, key).
  final List<(String, String, String)> serverSetups = [];
  @override
  Future<void> applyServerSetup({
    required String serverBackend,
    required String serverBaseUrl,
    required String apiKey,
  }) async {
    serverSetups.add((serverBackend, serverBaseUrl, apiKey));
    provider = 'server';
    this.serverBackend = serverBackend;
    this.serverBaseUrl = serverBaseUrl;
    keysByProvider['server'] = apiKey;
    keySavedFor = null;
    keyOfUnknownHost = null;
    notifyListeners(); // once, as AppSettings.applyServerSetup
  }

  FakeSettings({
    String apiKey = 'k',
    String model = 'gemini-3.8-flash',
    Map<String, String>? keys,
    Map<String, String>? models,
    this.lookbackDays = 2,
    this.reportTime = '21:00',
    this.summaryEnabled = true,
    this.watcherEnabled = false,
    this.watcherDisclosureSeen = false,
    this.watchGlasses = true,
    this.skipNearCopies = true,
    this.dietaryProfile = '',
  })  : keysByProvider = keys ?? {'gemini': apiKey},
        modelsByProvider = models ??
            {
              'gemini': model,
              'openai': 'gpt-6-luna',
              'anthropic': 'claude-sonnet-5-5',
              'qwen': 'qwen3.8-flash',
              'doubao': 'doubao-seed-2-0-mini-260428',
              'glm': 'glm-4.6v-flash',
              'server': 'server',
            };

  @override
  String appLanguage = 'system';

  @override
  String units = 'metric';

  @override
  String serverModel = '';

  @override
  String serverEffort = '';

  @override
  int calorieGoal = 0;

  @override
  String restaurantAssist = 'off';
  @override
  bool restaurantAssistLocation = false;
  @override
  DateTime? restaurantAssistConsentAt;
  @override
  String? restaurantAssistConsentRecipient;
  int restaurantAssistUpdates = 0;

  @override
  Future<void> updateRestaurantAssist({
    String? mode,
    bool? location,
    DateTime? consentAt,
    String? consentRecipient,
    bool clearConsent = false,
  }) async {
    restaurantAssistUpdates++;
    if (mode != null) restaurantAssist = mode;
    if (location != null) restaurantAssistLocation = location;
    if (clearConsent) {
      restaurantAssistConsentAt = null;
      restaurantAssistConsentRecipient = null;
    } else {
      if (consentAt != null) restaurantAssistConsentAt = consentAt;
      if (consentRecipient != null) {
        restaurantAssistConsentRecipient = consentRecipient;
      }
    }
    notifyListeners(); // one signal, as AppSettings.setRestaurantAssist
  }

  @override
  Future<void> update({
    String? apiKey,
    String? provider,
    String? model,
    int? lookbackDays,
    String? reportTime,
    bool? summaryEnabled,
    bool? watcherEnabled,
    bool? watcherDisclosureSeen,
    bool? watchGlasses,
    bool? skipNearCopies,
    bool? logCheckHidden,
    bool? mealCards,
    String? dietaryProfile,
    String? serverBaseUrl,
    String? serverBackend,
    String? appLanguage,
    String? units,
    String? serverModel,
    String? serverEffort,
    int? calorieGoal,
  }) async {
    updateCalls++;
    if (appLanguage != null) this.appLanguage = appLanguage;
    if (units != null) this.units = units;
    if (serverModel != null) this.serverModel = serverModel;
    if (serverEffort != null) this.serverEffort = serverEffort;
    if (calorieGoal != null) this.calorieGoal = calorieGoal;
    if (apiKey != null) {
      // As AppSettings: a changed server key is bound to the address it is
      // saved for; an unchanged one keeps its host.
      if (this.provider == 'server' && apiKey.trim() != this.apiKey.trim()) {
        keySavedFor = null;
        keyOfUnknownHost = null;
      }
      this.apiKey = apiKey;
    }
    if (provider != null) this.provider = provider;
    if (model != null) this.model = model;
    if (lookbackDays != null) this.lookbackDays = lookbackDays;
    if (reportTime != null) this.reportTime = reportTime;
    if (summaryEnabled != null) this.summaryEnabled = summaryEnabled;
    if (watcherEnabled != null) this.watcherEnabled = watcherEnabled;
    if (watcherDisclosureSeen != null) {
      this.watcherDisclosureSeen = watcherDisclosureSeen;
    }
    if (watchGlasses != null) this.watchGlasses = watchGlasses;
    if (skipNearCopies != null) this.skipNearCopies = skipNearCopies;
    if (logCheckHidden != null) this.logCheckHidden = logCheckHidden;
    if (mealCards != null) this.mealCards = mealCards;
    if (dietaryProfile != null) this.dietaryProfile = dietaryProfile;
    if (serverBaseUrl != null) this.serverBaseUrl = serverBaseUrl;
    if (serverBackend != null) this.serverBackend = serverBackend;
    // The real AppSettings notifies on every write; the app's live-locale
    // rebuild rides on it, so the fake must too.
    notifyListeners();
  }
}

class FakePicker implements RecentPhotoPicker {
  List<IntakePhoto> photos = const [];

  /// Assets derive from [photos] so suites keep seeding one list.
  /// [loadedOriginals] proves the grid reads ORIGINAL bytes for the tapped
  /// photo ONLY.
  final List<String> loadedOriginals = [];
  final List<String> thumbnailed = [];

  @override
  Future<List<RecentAsset>> recentAssets({int limit = 30}) async => [
        for (final p in photos.take(limit))
          RecentAsset(p.assetId, p.fileName,
              p.capturedAt ?? DateTime(2026, 7, 31)),
      ];

  @override
  Future<Uint8List?> thumbnail(String assetId) async {
    thumbnailed.add(assetId);
    final match = photos.where((p) => p.assetId == assetId);
    return match.isEmpty ? null : match.first.bytes;
  }

  @override
  Future<IntakePhoto?> loadOriginal(RecentAsset asset) async {
    loadedOriginals.add(asset.id);
    final match = photos.where((p) => p.assetId == asset.id);
    if (match.isEmpty) return null;
    final p = match.first;
    return IntakePhoto(p.bytes, p.assetId, p.fileName,
        capturedAt: p.capturedAt, deliberate: true, capture: p.capture);
  }
}

class FakeIntake implements PhotoIntake {
  final StreamController<IntakePhoto> controller =
      StreamController<IntakePhoto>.broadcast();
  bool started = false;
  Future<bool> Function(IntakePhoto, DateTime?)? sink;

  @override
  Stream<IntakePhoto> get photos => controller.stream;

  @override
  void attachSink(
          Future<bool> Function(IntakePhoto photo, DateTime? safeFrontier)?
              s) =>
      sink = s;

  int backfillScans = 0;

  /// Per scan: whether it asked for the newest day first, and whether it
  /// carried a coverage checkpoint — both set only by foregroundCatchUp.
  final List<bool> newestDayFirstArgs = [];
  final List<bool> checkpointed = [];

  /// What the last scan asks before each photo; null: nothing.
  bool Function()? scanShouldContinue;

  @override
  Future<DateTime?> backfillScan(
      {int lookbackDays = 2,
      DateTime? since,
      bool Function()? shouldContinue,
      Future<void> Function(DateTime safeFrontier)? onCovered,
      bool newestDayFirst = false,
      RecentFirst? recentFirst}) async {
    backfillScans++;
    newestDayFirstArgs.add(newestDayFirst);
    checkpointed.add(onCovered != null);
    scanShouldContinue = shouldContinue;
    return null;
  }

  /// Late-import passes asked for (design G1b).
  int lateImportScans = 0;

  @override
  Future<void> lateImportScan({bool Function()? shouldContinue}) async =>
      lateImportScans++;

  @override
  Future<void> start() async => started = true;

  @override
  Future<void> stop() async => started = false;
}

/// [UiServices.hashPhoto] for widget tests: here, not on a worker isolate.
Future<String> hashPhotoHere(Uint8List original) async =>
    originalBytesMd5(original);

UiServices makeServices({
  FakeDao? dao,
  FakeAnalyzer? analyzer,
  FakeExecutor? executor,
  FakeSettings? settings,
  FakePicker? picker,
  FakeIntake? intake,
  bool grantPhotoPermission = true,
  Future<bool?> Function()? fullPhotoAccess,
  Future<PhotoOutcome> Function(IntakePhoto photo)? processPhoto,
  void Function(PhotoOutcome outcome)? announceOutcome,
  Future<void> Function()? openSystemSettings,
  PhotoLibrary? photoLibrary,
  Future<String> Function(Uint8List original) hashPhoto = hashPhotoHere,
  MealInUseRegistry? mealInUse,
  RestaurantAssistControls? restaurantAssist,
  UsualFoods? usualFoods,
  MealChecksDone? mealChecksDone,
  AnalysisKeepAlive? analysisKeepAlive,
  Future<SaveFileStatus?> Function()? lateSaveResult,
  Future<LatePick?> Function()? latePick,
  DescribeDraft? describeDraft,
  PhotoScanStatus? photoScanStatus,
  Future<void> Function()? retryPhotoScan,
  MealReveals? mealReveals,
  MealThumbResolver? thumbs,
  Stream<Uri>? setupLinks,
  PickedPhotoQueue? pickedPhotos,
  DescribedMeals? describedMeals,
}) {
  final s = settings ?? FakeSettings();
  final d = dao ?? FakeDao();
  final e = executor ?? FakeExecutor();
  return UiServices(
    dao: d,
    analyzer: analyzer ?? FakeAnalyzer(),
    executor: e,
    settings: s,
    // Same wiring as production di.dart: the settings object IS the
    // change signal the app re-locales on.
    settingsChanges: s,
    picker: picker ?? FakePicker(),
    photoIntake: intake ?? FakeIntake(),
    requestPhotoPermission: () async => grantPhotoPermission,
    fullPhotoAccess: fullPhotoAccess,
    processPhoto: processPhoto,
    announceOutcome: announceOutcome,
    openSystemSettings: openSystemSettings,
    photoLibrary: photoLibrary,
    hashPhoto: hashPhoto,
    mealInUse: mealInUse,
    restaurantAssist: restaurantAssist,
    usualFoods: usualFoods,
    mealChecksDone: mealChecksDone,
    analysisKeepAlive: analysisKeepAlive,
    lateSaveResult: lateSaveResult,
    latePick: latePick,
    describeDraft: describeDraft,
    photoScanStatus: photoScanStatus,
    retryPhotoScan: retryPhotoScan,
    mealReveals: mealReveals,
    thumbs: thumbs,
    setupLinks: setupLinks,
    pickedPhotos: pickedPhotos,
    // As in the app, with nothing kept on the phone.
    describedMeals:
        describedMeals ?? DescribedMeals(executor: e, dao: d, settings: s),
  );
}

/// Describe a meal over fakes: what is sent goes to [executor], and the meal
/// it becomes to [dao].
AddTextScreen describePage({
  FakeExecutor? executor,
  FakeDao? dao,
  FakeSettings? settings,
  DescribeDraft? draft,
}) {
  final s = settings ?? FakeSettings();
  return AddTextScreen(
      line: DescribedMeals(
          executor: executor ?? FakeExecutor(),
          dao: dao ?? FakeDao(),
          settings: s),
      settings: s,
      draft: draft);
}

// ─── Usual foods (usual-foods spec §3-§4) ─────────────────────────────

/// The real usual-foods service over [dao] at [clock], with its choices on
/// fresh mocked preferences; the restaurant lookup takes no meal unless
/// [lookupTakesIt] says so. [signal] is the meals signal it bumps.
Future<UsualFoods> makeUsualFoods(
  BaseFakeDao dao, {
  required DateTime Function() clock,
  bool Function(Map<String, dynamic> analysis)? lookupTakesIt,
  ValueNotifier<int>? signal,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final changed = signal ?? ValueNotifier<int>(0);
  return UsualFoods(
    dao: dao,
    choices: UsualChoices(prefs, clock: clock),
    mealsChanged: changed,
    onMealsChanged: () => changed.value++,
    lookupTakesIt: lookupTakesIt ?? (_) => false,
    clock: clock,
  );
}

/// One food with its four numbers.
Map<String, dynamic> foodItem(String name, num kcal,
        {num p = 10, num c = 50, num f = 6}) =>
    {
      'name': name,
      'estimated_calories': kcal,
      'protein_g': p,
      'carbs_g': c,
      'fat_g': f,
    };

/// A food meal of [items], its totals their sums (an AI estimate of medium
/// confidence, eaten at home).
Meal foodMeal({
  required int id,
  required String date,
  required List<Map<String, dynamic>> items,
  String time = '07:40 AM',
  String source = MealSource.appPhoto,
  String? description,
  bool corrected = false,
}) {
  num sum(String key) =>
      items.fold<num>(0, (s, i) => s + (i[key] as num? ?? 0));
  return Meal(
    id: id,
    date: date,
    time: time,
    timestamp: '${date}T08:00:00.000',
    source: source,
    imageHash: source == MealSource.appPhoto ? 'h$id' : '',
    corrected: corrected,
    analysis: {
      'is_food': true,
      'meal_description':
          description ?? items.map((i) => i['name']).join(', '),
      'total_calories': sum('estimated_calories'),
      'total_protein_g': sum('protein_g'),
      'total_carbs_g': sum('carbs_g'),
      'total_fat_g': sum('fat_g'),
      'estimate_confidence': 'medium',
      'restaurant_context': 'home',
      'food_items': items,
    },
  );
}

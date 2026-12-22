// The automatic-scan pause (AppSettings.analysis_blocked_*) end to end,
// with the REAL settings, analyzers and pipeline: the pause must be armed
// by nothing but a genuine credential refusal, and anything that proves
// the credentials work must lift it (second adversarial review of the
// latch, 2026-10-12).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/coach_strings.dart' show localizationsFor;
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/diagnostics.dart';
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary;
import 'background_glue_test.dart' show EmittingIntake, photo, settingsWith;
import 'fakes.dart' show FakeAnalyzer, FakeDao;

class _MemKeys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

IntakePhoto _auto(int n) =>
    IntakePhoto(Uint8List.fromList([n, n, n]), 'a$n', 'IMG_$n.jpg');

/// The own server as telegram_bot.py answers the app: a dietary profile
/// over [maxProfile] characters (API_PROFILE_MAX_CHARS) is refused with
/// 413 profile_too_large before anything else; the key check, the text
/// call and the address itself never see the profile.
class _ProfileServer {
  _ProfileServer({required this.maxProfile});

  /// The server's limit: the owner may raise it.
  int maxProfile;

  /// The profile each photo upload carried, in order.
  final List<String> uploads = [];

  late final http.Client client = MockClient((req) async {
    if (req.method == 'GET') return http.Response('ok', 200);
    switch (req.url.path) {
      case '/api/auth_check':
        return http.Response('{}', 200);
      case '/api/text_intent':
        return http.Response(
            jsonEncode({
              'ok': true,
              'result': {'ok': true}
            }),
            200);
      case '/api/analyze_photo':
        final profile =
            '${(jsonDecode(req.body) as Map)['dietary_profile'] ?? ''}';
        uploads.add(profile);
        if (profile.length > maxProfile) {
          return http.Response(
              jsonEncode({'error': 'profile_too_large'}), 413);
        }
        return http.Response(
            jsonEncode({
              'ok': true,
              'analysis': {
                'is_food': true,
                'total_calories': 420,
                'meal_description': 'Fried rice',
              },
            }),
            200);
    }
    return http.Response('', 404);
  });

  ServerAnalyzer analyzer(AppSettings s) => ServerAnalyzer(s,
      normalizer: (b) async => b, sleep: (_) async {}, client: client);
}

/// The own server at an https:// address with its upload key, and a
/// dietary profile of [profile].
Future<AppSettings> _onServer(String profile, {_MemKeys? keys}) async {
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: keys ?? _MemKeys());
  await s.setProvider(AiProvider.server);
  await s.setServerBaseUrl('https://10.0.0.5');
  await s.setServerApiKey('k');
  await s.setDietaryProfile(profile);
  return s;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a web filter / captive portal answering 401/403', () {
    // The owner's Claude Plan server is plain HTTP; its own 401 is JSON
    // {"error":"Unauthorized"}. An HTML/text 401/403 is something on the
    // path answering instead, and read as "key rejected" it parked the
    // automatic scan for 24 h on a key that works (probes A1/A2).
    final pages = {
      'HTML 403': () => http.Response(
          '<html><body><h1>403 Forbidden</h1>Access denied by web filter'
          '</body></html>',
          403,
          headers: {'content-type': 'text/html'}),
      'text 401': () => http.Response('Login required', 401),
    };
    for (final entry in pages.entries) {
      test('${entry.key}: no pause, the photo is released for the next scan',
          () async {
        SharedPreferences.setMockInitialValues({});
        final s = await AppSettings.load(
            prefs: await SharedPreferences.getInstance(), keyStore: _MemKeys());
        await s.setProvider(AiProvider.server);
        await s.setServerBaseUrl('https://10.0.0.5');
        await s.setServerApiKey('k');
        final analyzer = ServerAnalyzer(s,
            normalizer: (b) async => b,
            sleep: (_) async {},
            client: MockClient((_) async => entry.value()));
        final dao = FakeDao();
        final out = await PhotoPipeline(
                dao: dao, analyzer: analyzer, latch: autoScanLatchFor(s))
            .process(_auto(1));
        expect(out.kind, PhotoOutcomeKind.failed);
        expect(out.retryable, isTrue, reason: '${out.detail}');
        expect(out.errorKind, AnalysisErrorKind.network,
            reason: '${out.detail}');
        expect(dao.ledger, isEmpty, reason: 'released, not burned');
        expect(s.isAnalysisBlocked, isFalse);
        expect(s.canAutoAnalyze, isTrue);
      });
    }

    test('a JSON 401 from the server itself still pauses the scan', () async {
      SharedPreferences.setMockInitialValues({});
      final s = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: _MemKeys());
      await s.setProvider(AiProvider.server);
      await s.setServerBaseUrl('https://10.0.0.5');
      await s.setServerApiKey('k');
      final analyzer = ServerAnalyzer(s,
          normalizer: (b) async => b,
          sleep: (_) async {},
          client: MockClient(
              (_) async => http.Response('{"error": "Unauthorized"}', 401)));
      final out = await PhotoPipeline(
              dao: FakeDao(), analyzer: analyzer, latch: autoScanLatchFor(s))
          .process(_auto(1));
      expect(out.errorKind, AnalysisErrorKind.rejectedKey);
      expect(s.analysisBlockedKind, 'rejectedKey');
    });
  });

  group('two engines, one preferences store', () {
    // The background run is another isolate with its own preferences
    // cache; the foreground never saw what it wrote, and the credentials
    // revision lived in memory only (probes B1/B2).
    const rejected = AnalysisOutcome(
        error: 'The provider rejected the API key. Check Settings.',
        wall: Duration.zero);

    Future<(AppSettings fg, _MemKeys keys)> foreground() async {
      SharedPreferences.setMockInitialValues({});
      final keys = _MemKeys();
      final fg = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: keys);
      await fg.setGeminiApiKey('old');
      return (fg, keys);
    }

    Future<AppSettings> otherIsolate(_MemKeys keys) async {
      SharedPreferences.resetStatic(); // its own cache, the same store
      return AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: keys);
    }

    test('B1: a pause the background armed is lifted by a key edit in the '
        'still-open foreground', () async {
      final (fg, keys) = await foreground();
      final bg = await otherIsolate(keys);
      await PhotoPipeline(
              dao: FakeDao(),
              analyzer: FakeAnalyzer()..nextPhotoOutcome = rejected,
              latch: autoScanLatchFor(bg))
          .process(_auto(1));
      expect(bg.analysisBlockedKind, 'rejectedKey');

      await fg.setGeminiApiKey('new-working-key');
      await fg.reloadAnalysisBlock(); // the next resume
      expect(fg.canAutoAnalyze, isTrue);
      final nextRun = await otherIsolate(keys);
      expect(nextRun.canAutoAnalyze, isTrue,
          reason: 'the next background run scans with the new key');
    });

    test('B3: a photo the open app is handed after the background paused '
        'the scan is released without an upload', () async {
      final (fg, keys) = await foreground();
      // The foreground engine loaded first; its in-memory latch is clear.
      expect(fg.canAutoAnalyze, isTrue);

      final bg = await otherIsolate(keys);
      await PhotoPipeline(
              dao: FakeDao(),
              analyzer: FakeAnalyzer()..nextPhotoOutcome = rejected,
              latch: autoScanLatchFor(bg))
          .process(_auto(1));
      expect(bg.analysisBlockedKind, 'rejectedKey');

      // A photo event queued while the process was frozen reaches the
      // foreground isolate — no resume catch-up ran first.
      final notices = <PhotoOutcome>[];
      var fgCalls = 0;
      final dao = FakeDao();
      final out = await PhotoPipeline(
              dao: dao,
              analyzer: FakeAnalyzer()
                ..nextPhotoOutcome = rejected
                ..onAnalyze = () async => fgCalls++,
              notify: notices.add,
              latch: autoScanLatchFor(fg))
          .process(_auto(2));
      expect(fgCalls, 0, reason: 'no second upload on the rejected key');
      expect(out.retryable, isTrue, reason: 'released for the scan after');
      expect(out.errorKind, AnalysisErrorKind.rejectedKey);
      expect(dao.ledger, isEmpty);
      expect(notices, isEmpty, reason: 'no late rejected-key snackbar');
      expect(fg.analysisBlockedKind, 'rejectedKey');
    });

    test('B2: the old key\'s refusal landing after the edit arms nothing',
        () async {
      final (fg, keys) = await foreground();
      final bg = await otherIsolate(keys);
      // The user replaces the key WHILE the background's photo is at the
      // provider with the old one.
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = rejected
        ..onAnalyze = () => fg.setGeminiApiKey('new');
      final out = await PhotoPipeline(
              dao: FakeDao(), analyzer: analyzer, latch: autoScanLatchFor(bg))
          .process(_auto(1));
      expect(out.retryable, isTrue, reason: 'released all the same');
      expect(bg.isAnalysisBlocked, isFalse);
      await fg.reloadAnalysisBlock();
      expect(fg.canAutoAnalyze, isTrue);
      expect((await otherIsolate(keys)).canAutoAnalyze, isTrue);
    });

    // Hunt r4prefs-2 (2026-12-13): the run keeps the key it loaded, but
    // its refresh before each photo re-read the revision from disk. A key
    // saved in the open app between two photos of one run: the next photo
    // went out with the old key under the new revision, and its refusal
    // parked the new key for 24 h.
    test('B4: a key saved between two photos of a background run is not '
        'parked by the old key\'s refusal', () async {
      final (fg, keys) = await foreground();
      final bg = await otherIsolate(keys);
      await fg.setGeminiApiKey('new-working-key');
      String? sentWith;
      final out = await PhotoPipeline(
              dao: FakeDao(),
              analyzer: FakeAnalyzer()
                ..nextPhotoOutcome = rejected
                ..onAnalyze = () async => sentWith = bg.activeApiKey,
              latch: autoScanLatchFor(bg, rereadProfile: true))
          .process(_auto(2));
      // Review of r4contract-1: the run sent this photo with the key it
      // loaded ('old'); now it sends nothing more once a newer setup is
      // on disk, and the next run loads the new key.
      expect(sentWith, isNull,
          reason: 'nothing goes out on the key the run loaded');
      expect(out.retryable, isTrue, reason: 'released for a later run');
      expect(bg.isAnalysisBlocked, isFalse);
      await fg.reloadAnalysisBlock(); // the open app's next resume
      expect(fg.canAutoAnalyze, isTrue);
      expect((await otherIsolate(keys)).canAutoAnalyze, isTrue,
          reason: 'the next background run scans with the new key');
    });
  });

  // An empty balance (DeepSeek/OpenRouter 402, OpenAI insufficient_quota,
  // Qwen Arrearage …) refuses every photo the same way, but it was
  // released silently: every catch-up re-read, re-decoded and re-uploaded
  // the whole lookback window, and nothing said why logging had stopped
  // (run 7, B6). It now parks the automatic scan like a rejected key, for
  // two hours, and says so once.
  group('an empty provider balance', () {
    Future<(AppSettings, OpenAiCompatAnalyzer, List<int>)> setup(
        {required bool Function() broke}) async {
      SharedPreferences.setMockInitialValues({});
      final s = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: _MemKeys());
      await s.setProvider(AiProvider.deepseek);
      await s.setDeepseekApiKey('sk-test');
      final uploads = <int>[0];
      final analyzer = OpenAiCompatAnalyzer(s,
          endpoint: Uri.parse('https://api.deepseek.test/chat/completions'),
          label: 'DeepSeek',
          keyOf: (s) => s.deepseekApiKey,
          modelOf: (s) => s.deepseekModel,
          normalizer: (b) async => b,
          sleep: (_) async {},
          client: MockClient((_) async {
            uploads[0]++;
            if (broke()) {
              return http.Response(
                  jsonEncode({
                    'error': {
                      'message': 'Insufficient Balance',
                      'type': 'unknown_error'
                    }
                  }),
                  402);
            }
            return http.Response(
                jsonEncode({
                  'choices': [
                    {
                      'message': {
                        'content': jsonEncode({
                          'is_food': true,
                          'total_calories': 420,
                          'meal_description': 'Fried rice',
                        })
                      }
                    }
                  ]
                }),
                200);
          }));
      return (s, analyzer, uploads);
    }

    // The pause lasts two hours, and a top-up edits nothing here: each run
    // after it tries a photo and is refused again. Twelve cards a day, each
    // with its sound, for one account to top up.
    test('tried again every two hours in the background: one card a day, and '
        'one at once when it comes back after a top-up', () async {
      var broke = true;
      final (s, analyzer, uploads) = await setup(broke: () => broke);
      await s.setWatcherEnabled(true);
      final prefs = await SharedPreferences.getInstance();
      final l = localizationsFor(s.appLanguage);
      final intake = EmittingIntake()..batch = [photo(1)];
      final dao = FakeDao();
      final cards = <String>[];
      Future<String?> run() async {
        final recorder = BackgroundRunRecorder(prefs, platform: 'android');
        await recorder.begin();
        await headlessBackfillWith(
          settings: s,
          prefs: prefs,
          intake: intake,
          pipeline: () async => PhotoPipeline(
              dao: dao, analyzer: analyzer, latch: autoScanLatchFor(s)),
          showMealCard: (t, b, {payload}) async => cards.add(t),
          recorder: recorder,
        );
        return recorder.current?.stopReason;
      }

      /// As if the two hours had passed. (Each real run loads the settings
      /// from disk.)
      Future<void> pauseEnds() async {
        await prefs.setString(
            'settings.analysis_blocked_until',
            DateTime.now()
                .toUtc()
                .subtract(const Duration(minutes: 1))
                .toIso8601String());
        await s.reloadAnalysisBlock();
      }

      expect(await run(), BackgroundStop.paused);
      expect(cards, [l.autoScanPausedTitle]);
      for (var hour = 2; hour <= 6; hour += 2) {
        await pauseEnds();
        expect(await run(), BackgroundStop.paused, reason: 'hour $hour');
      }
      expect(uploads[0], 4, reason: 'one try after each pause');
      expect(cards, hasLength(1), reason: 'was 4: a card for each try');

      // A day later it is said once more.
      await s.markAnalysisBlockCard(
          now: DateTime.now().subtract(const Duration(hours: 23)));
      await pauseEnds();
      expect(await run(), BackgroundStop.paused);
      expect(cards, hasLength(2));

      // Topped up: the photo is logged. Empty again: another matter.
      broke = false;
      await pauseEnds();
      expect(await run(), BackgroundStop.done);
      expect(dao.meals, hasLength(1));
      expect(cards.last, l.mealCardAutoTitle);
      broke = true;
      intake.batch = [photo(2)];
      expect(await run(), BackgroundStop.paused);
      expect(cards.last, l.autoScanPausedTitle);
      expect(cards, hasLength(4));
    });

    test('one upload, one notice, then the scan is parked; photos kept',
        () async {
      final (s, analyzer, uploads) = await setup(broke: () => true);
      final notes = <PhotoOutcome>[];
      final dao = FakeDao();
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: analyzer,
          notify: notes.add,
          latch: autoScanLatchFor(s));
      for (var scan = 0; scan < 2; scan++) {
        for (var n = 1; n <= 3; n++) {
          final out = await pipeline.process(_auto(n));
          expect(out.kind, PhotoOutcomeKind.failed);
          expect(out.retryable, isTrue, reason: 'scan $scan photo $n');
          expect(out.errorKind, AnalysisErrorKind.billing);
        }
      }
      expect(uploads[0], 1, reason: 'was 6: every photo, every scan');
      expect(dao.ledger, isEmpty, reason: 'released, never burned');
      expect(notes, hasLength(1));
      expect(outcomeSnackbar(AppLocalizationsZh(), notes.single),
          contains(AppLocalizationsZh().errBilling));
      expect(s.analysisBlockedKind, 'billing');
      expect(s.canAutoAnalyze, isFalse);
      expect(s.canAnalyze, isTrue, reason: 'deliberate adds still analyze');
      await s.reloadAnalysisBlock(); // as the other engine reads it
      expect(s.analysisBlockedKind, 'billing');
      final until = s.analysisBlockedUntil!;
      expect(until.difference(DateTime.now()).inMinutes,
          inInclusiveRange(115, 120));

      // The Settings footer and the background card name it.
      final zh = autoScanPausedLine(AppLocalizationsZh(),
          kind: s.analysisBlockedKind,
          until: until,
          provider: s.provider.name,
          serverBackend: s.serverBackend)!;
      expect(zh, startsWith('监控相册已暂停：'));
      expect(zh, contains('DeepSeek'));
      expect(zh, contains('充值'));
      final en = autoScanPausedLine(AppLocalizationsEn(),
          kind: 'billing',
          until: until,
          provider: 'deepseek',
          serverBackend: 'claude')!;
      expect(en, startsWith('Watch Camera Roll is paused:'));
      expect(en, contains('Test This Provider'));

      // A deliberate add still goes out (it is how the fix is tested).
      final picked = await pipeline.process(IntakePhoto(
          Uint8List.fromList([9, 9, 9]), 'p1', 'IMG_9.jpg',
          deliberate: true));
      expect(uploads[0], 2);
      expect(picked.errorKind, AnalysisErrorKind.billing);
      expect(notes, hasLength(1), reason: 'the dialog shows that one');

      // A passing Test This Provider after the top-up resumes at once.
      await s.credentialsProven(reachedGeneration: true);
      expect(s.analysisBlockedKind, isNull);
      expect(s.canAutoAnalyze, isTrue);
    });

    test('Gemini: a prepaid balance at 0 is a pause too, not three uploads '
        'of every photo at every scan', () async {
      // Google sends the status word of a short rate limit with it, so the
      // photos went out again at every scan and the page said "rate limit".
      SharedPreferences.setMockInitialValues({});
      final s = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: _MemKeys());
      await s.setGeminiApiKey('k');
      var uploads = 0;
      final notes = <PhotoOutcome>[];
      final dao = FakeDao();
      final pipeline = PhotoPipeline(
          dao: dao,
          notify: notes.add,
          latch: autoScanLatchFor(s),
          analyzer: GeminiAnalyzer(s,
              normalizer: (b) async => b,
              sleep: (_) async {},
              client: MockClient((_) async {
                uploads++;
                return http.Response(
                    '{"error":{"code":429,"message":"Your prepayment credits '
                    'are depleted. Please go to AI Studio at '
                    'https://ai.studio/projects to manage your project and '
                    'billing. ","status":"RESOURCE_EXHAUSTED"}}',
                    429);
              })));
      for (var scan = 0; scan < 2; scan++) {
        for (var n = 1; n <= 3; n++) {
          final out = await pipeline.process(_auto(n));
          expect(out.retryable, isTrue, reason: 'scan $scan photo $n');
          expect(out.errorKind, AnalysisErrorKind.billing);
        }
      }
      expect(uploads, 1);
      expect(dao.ledger, isEmpty, reason: 'released, never burned');
      expect(notes, hasLength(1));
      expect(outcomeSnackbar(AppLocalizationsZh(), notes.single),
          contains(AppLocalizationsZh().errBilling));
      expect(s.analysisBlockedKind, 'billing');
      expect(s.canAutoAnalyze, isFalse);
      expect(s.canAnalyze, isTrue, reason: 'deliberate adds still analyze');
    });

    test('a deliberate photo after the top-up lifts it too', () async {
      var broke = true;
      final (s, analyzer, uploads) = await setup(broke: () => broke);
      final dao = FakeDao();
      final pipeline =
          PhotoPipeline(dao: dao, analyzer: analyzer, latch: autoScanLatchFor(s));
      await pipeline.process(_auto(1));
      expect(s.analysisBlockedKind, 'billing');
      broke = false; // topped up at the provider's console
      final out = await pipeline.process(IntakePhoto(
          Uint8List.fromList([7, 7, 7]), 'p7', 'IMG_7.jpg',
          deliberate: true));
      expect(out.kind, PhotoOutcomeKind.saved);
      expect(s.analysisBlockedKind, isNull);
      expect((await pipeline.process(_auto(1))).kind, PhotoOutcomeKind.saved);
      expect(uploads[0], 3);
    });
  });

  // Google refuses the key's project with the status of a bad key: every
  // photo was "The provider rejected the API key", the scan stood still for
  // a day, and a new key, which cannot help, was the only advice.
  test('a Google project that may not use the API: one upload, one notice, '
      'a 2-hour pause that says what to do, and a passing check resumes',
      () async {
    SharedPreferences.setMockInitialValues({});
    final s = await AppSettings.load(
        prefs: await SharedPreferences.getInstance(), keyStore: _MemKeys());
    await s.setGeminiApiKey('k');
    var uploads = 0;
    final notes = <PhotoOutcome>[];
    final dao = FakeDao();
    final pipeline = PhotoPipeline(
        dao: dao,
        notify: notes.add,
        latch: autoScanLatchFor(s),
        analyzer: GeminiAnalyzer(s,
            normalizer: (b) async => b,
            sleep: (_) async {},
            client: MockClient((_) async {
              uploads++;
              return http.Response(
                  '{"error":{"code":403,"message":"The Gemini API free tier '
                  'is not available for this project. To use the Gemini API, '
                  'please set up billing to upgrade to the paid tier.",'
                  '"status":"PERMISSION_DENIED"}}',
                  403);
            })));
    for (var n = 1; n <= 3; n++) {
      final out = await pipeline.process(_auto(n));
      expect(out.errorKind, AnalysisErrorKind.accountBlocked);
      expect(out.retryable, isTrue, reason: 'let go for a later scan');
    }
    expect(uploads, 1);
    expect(dao.ledger, isEmpty, reason: 'released, never burned');
    expect(notes, hasLength(1));
    expect(outcomeSnackbar(AppLocalizationsZh(), notes.single),
        contains(AppLocalizationsZh().errProjectBlocked));
    expect(s.analysisBlockedKind, 'accountBlocked');
    expect(s.canAutoAnalyze, isFalse);
    expect(s.canAnalyze, isTrue, reason: 'deliberate adds still analyze');
    await s.reloadAnalysisBlock(); // as the other engine reads it
    expect(s.analysisBlockedKind, 'accountBlocked');
    final until = s.analysisBlockedUntil!;
    expect(until.difference(DateTime.now()).inMinutes,
        inInclusiveRange(115, 120));
    for (final l in [AppLocalizationsEn(), AppLocalizationsZh()]) {
      final line = autoScanPausedLine(l,
          kind: s.analysisBlockedKind,
          until: until,
          provider: s.provider.name,
          serverBackend: s.serverBackend)!;
      expect(line, contains('Gemini'));
      expect(line, contains(l.testProvider));
    }
    await s.credentialsProven(reachedGeneration: true);
    expect(s.canAutoAnalyze, isTrue);
  });

  // OpenRouter gives a photo that a content filter declined the same 403.
  // One such photo stopped all the others for a day.
  test('one photo OpenRouter declined: only that photo fails, the next one '
      'is still sent', () async {
    SharedPreferences.setMockInitialValues({});
    final s = await AppSettings.load(
        prefs: await SharedPreferences.getInstance(), keyStore: _MemKeys());
    await s.setProvider(AiProvider.openrouter);
    await s.setOpenrouterApiKey('k');
    var uploads = 0;
    final notes = <PhotoOutcome>[];
    final dao = FakeDao();
    final pipeline = PhotoPipeline(
        dao: dao,
        notify: notes.add,
        latch: autoScanLatchFor(s),
        analyzer: OpenAiCompatAnalyzer(s,
            endpoint: Uri.parse('https://openrouter.test/chat/completions'),
            label: 'OpenRouter',
            keyOf: (s) => s.openrouterApiKey,
            modelOf: (s) => s.openrouterModel,
            normalizer: (b) async => b,
            sleep: (_) async {},
            client: MockClient((_) async {
              if (++uploads == 1) {
                return http.Response(
                    '{"error":{"code":403,"message":"The request was '
                    'declined","metadata":{"error_type":'
                    '"content_policy_violation"}}}',
                    403);
              }
              return http.Response(
                  jsonEncode({
                    'choices': [
                      {
                        'message': {
                          'content': jsonEncode({
                            'is_food': true,
                            'total_calories': 420,
                            'meal_description': 'Fried rice',
                          })
                        }
                      }
                    ]
                  }),
                  200);
            })));
    final declined = await pipeline.process(_auto(1));
    expect(declined.errorKind, AnalysisErrorKind.contentBlocked);
    expect(declined.retryable, isFalse);
    expect(dao.ledger.values, contains(IngestionStatus.failed));
    expect(outcomeSnackbar(AppLocalizationsEn(), notes.single),
        contains(AppLocalizationsEn().errContentBlocked));
    expect(s.analysisBlockedKind, isNull);
    expect(s.canAutoAnalyze, isTrue);
    expect((await pipeline.process(_auto(2))).kind, PhotoOutcomeKind.saved);
    expect(uploads, 2);
  });

  // r171 C22, the settings side: the own server refuses a dietary profile
  // over its limit (413 profile_too_large) for every photo until the
  // profile is shortened. The pipeline lets an automatic photo go for it
  // only once the latch holds the kind (#149), and the settings knew no
  // such kind: each automatic photo was uploaded, kept as failed and
  // announced, one by one, on every scan.
  group('a dietary profile too long for the own server', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('the pause lasts 24 h, like a rejected key: only an edit fixes it',
        () async {
      final s = await _onServer('x' * 11);
      final now = DateTime.now();
      await s.blockAutomaticAnalysis('profileTooLong',
          now: now.subtract(const Duration(hours: 23)));
      expect(s.analysisBlockedKind, 'profileTooLong');
      expect(s.canAutoAnalyze, isFalse);
      expect(s.canAnalyze, isTrue, reason: 'deliberate adds still analyze');
      await s.reloadAnalysisBlock(); // as the other engine reads it
      expect(s.analysisBlockedKind, 'profileTooLong');
      await s.blockAutomaticAnalysis('profileTooLong',
          now: now.subtract(const Duration(hours: 24, minutes: 1)));
      expect(s.isAnalysisBlocked, isFalse);
      expect(s.canAutoAnalyze, isTrue);
    });

    test('Test This Provider: a passing key check keeps the pause (it never '
        'sends the profile); a passing photo round-trip lifts it', () async {
      final server = _ProfileServer(maxProfile: 10);
      final s = await _onServer('x' * 11);
      await s.blockAutomaticAnalysis('profileTooLong',
          revision: s.credentialRevision);
      final en = AppLocalizationsEn();
      Future<List<DiagResult>> testProvider() => ProviderDiagnostics(
            settings: createSettingsStore(s),
            analyzer: server.analyzer(s),
            l10n: en,
            client: server.client,
            testImage: () => Uint8List.fromList([1, 2, 3]),
          ).run().toList();
      DiagResult stage(List<DiagResult> rs, String name) =>
          rs.singleWhere((r) => r.stage == name);

      var results = await testProvider();
      expect(stage(results, en.diagStageAuth).status, DiagStatus.pass);
      expect(stage(results, en.diagStagePhoto).status, DiagStatus.fail);
      expect(s.analysisBlockedKind, 'profileTooLong',
          reason: 'the key check proved the key, not the profile: lifted, '
              'the next catch-up uploaded a photo for the same 413 and '
              'posted a second notice');
      expect(s.canAutoAnalyze, isFalse);

      // The owner raises the server's limit: the photo round-trip, which
      // sends the profile, now passes and resumes the scan at once.
      server.maxProfile = 4000;
      results = await testProvider();
      expect(stage(results, en.diagStagePhoto).status, DiagStatus.pass);
      expect(s.analysisBlockedKind, isNull);
      expect(s.canAutoAnalyze, isTrue);
    });

    test('a region pause still waits for a check that reached generation; '
        'a rejected key or an empty balance does not', () async {
      final s = await _onServer('');
      for (final (kind, keyCheckLifts) in const [
        ('regionBlocked', false),
        ('profileTooLong', false),
        ('rejectedKey', true),
        ('billing', true),
        // The own server's key check says whether its AI can run.
        ('serverNotReady', true),
      ]) {
        await s.blockAutomaticAnalysis(kind, revision: s.credentialRevision);
        await s.credentialsProven(reachedGeneration: false);
        expect(s.analysisBlockedKind, keyCheckLifts ? isNull : kind,
            reason: kind);
        await s.credentialsProven(reachedGeneration: true);
        expect(s.analysisBlockedKind, isNull, reason: kind);
      }
    });

    test('editing the profile lifts that pause, and only that one; the next '
        'automatic photo carries the new text', () async {
      final server = _ProfileServer(maxProfile: 10);
      final s = await _onServer('x' * 11);
      final store = createSettingsStore(s);
      await s.blockAutomaticAnalysis('profileTooLong',
          revision: s.credentialRevision);
      expect(s.canAutoAnalyze, isFalse);
      final heard = <String?>[];
      s.addListener(() => heard.add(s.analysisBlockedKind));
      // What the profile page does on every change of its field.
      await store.update(dietaryProfile: 'x' * 10);
      expect(s.analysisBlockedKind, isNull);
      expect(s.canAutoAnalyze, isTrue);
      expect(heard, isNotEmpty);
      expect(heard.last, isNull,
          reason: 'the Settings footer redraws without the pause');
      await s.reloadAnalysisBlock(); // lifted on disk too
      expect(s.analysisBlockedKind, isNull);

      final dao = FakeDao();
      final out = await PhotoPipeline(
              dao: dao, analyzer: server.analyzer(s), latch: autoScanLatchFor(s))
          .process(_auto(1));
      expect(out.kind, PhotoOutcomeKind.saved);
      expect(server.uploads, ['x' * 10]);

      // A profile says nothing about a key, a region or a balance.
      for (final kind in ['rejectedKey', 'regionBlocked', 'billing']) {
        await s.blockAutomaticAnalysis(kind, revision: s.credentialRevision);
        await store.update(dietaryProfile: 'vegetarian');
        expect(s.analysisBlockedKind, kind, reason: kind);
        await s.clearAnalysisBlock();
      }
    });

    test('a pause the background engine armed is lifted by an edit in the '
        'still-open app', () async {
      final keys = _MemKeys();
      final fg = await _onServer('x' * 11, keys: keys);
      SharedPreferences.resetStatic(); // the background run: its own cache
      final bg = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: keys);
      await bg.blockAutomaticAnalysis('profileTooLong',
          revision: bg.credentialRevision);
      expect(bg.analysisBlockedKind, 'profileTooLong');
      expect(fg.analysisBlockedKind, isNull,
          reason: "the open app's copy has not seen it");

      await createSettingsStore(fg).update(dietaryProfile: 'x' * 10);
      SharedPreferences.resetStatic(); // the next background run
      final next = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: keys);
      expect(next.dietaryProfile, 'x' * 10);
      expect(next.analysisBlockedKind, isNull);
      expect(next.canAutoAnalyze, isTrue);
    });

    test('a background run already going when the open app shortens the '
        'profile sends the new text with its next photo', () async {
      // Review of C22, path B: the run's settings are another isolate's
      // snapshot. Its latch refresh re-read the pause the edit lifted, not
      // the profile, so the next photo carried the old text again, re-armed
      // the pause for 24 h and ended with the card asking for the edit the
      // user had just made.
      final server = _ProfileServer(maxProfile: 10);
      final keys = _MemKeys();
      final fg = await _onServer('x' * 11, keys: keys);
      SharedPreferences.resetStatic(); // the background run: its own cache
      final bg = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: keys);
      final dao = FakeDao();
      // Production wiring (runHeadlessBackfill's latch).
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: server.analyzer(bg),
          latch: autoScanLatchFor(bg, rereadProfile: true));

      final first = await pipeline.process(_auto(1));
      expect(first.errorKind, AnalysisErrorKind.profileTooLong);
      expect(bg.analysisBlockedKind, 'profileTooLong');

      // The user shortens it in the open app while the run goes on.
      await createSettingsStore(fg).update(dietaryProfile: 'x' * 10);
      final second = await pipeline.process(_auto(2));
      expect(server.uploads, ['x' * 11, 'x' * 10],
          reason: 'was the old text twice');
      expect(second.kind, PhotoOutcomeKind.saved);
      expect(dao.meals, hasLength(1));
      expect(bg.analysisBlockedKind, isNull);

      SharedPreferences.resetStatic(); // the open app's next resume
      final after = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: keys);
      expect(after.dietaryProfile, 'x' * 10);
      expect(after.analysisBlockedKind, isNull,
          reason: 'was paused for 24 h against the shortened profile');
      expect(after.canAutoAnalyze, isTrue);
    });

    test('only the background run re-reads the profile: in the open app a '
        "refresh that overlaps a keystroke's save keeps the new text",
        () async {
      final s = await _onServer('x' * 11);
      // The open app's latch (di.dart): a refresh already reading the
      // store when the profile page saves a keystroke.
      final refresh = autoScanLatchFor(s).refresh!();
      await s.setDietaryProfile('x' * 10);
      await refresh;
      expect(s.dietaryProfile, 'x' * 10);

      // Why: the same overlap with the re-read on reads the older text
      // back. The background run never writes the profile; the app does.
      final reread = autoScanLatchFor(s, rereadProfile: true).refresh!();
      await s.setDietaryProfile('x' * 9);
      await reread;
      expect(s.dietaryProfile, 'x' * 10,
          reason: "the store's older copy, read back over the save");

      // The wiring: the background run asks for the re-read, the adapter
      // passes it on, and nothing else does.
      final glue = File('lib/ui/background_glue.dart').readAsStringSync();
      expect(
          'latch: autoScanLatchFor(settings, rereadProfile: true),'
              .allMatches(glue),
          hasLength(1));
      expect(
          glue,
          contains(
              'settings.reloadAnalysisBlock(dietaryProfile: rereadProfile)'));
      expect('rereadProfile: true'.allMatches(glue), hasLength(1));
    });
  });

  // r171 C22, the adapter: the pipeline asks the latch which kind it holds
  // (autoScanLatchFor), and lets a profile refusal go only when that is
  // the profile's kind.
  group('the own server refuses the profile: the latch holds it', () {
    setUp(() => SharedPreferences.setMockInitialValues({
          'settings.watcher_enabled': true,
          'settings.lookback_days': 2,
        }));

    test('a 413 profile_too_large: one upload and one notice across scans; '
        'photos kept; a deliberate add still goes out', () async {
      final server = _ProfileServer(maxProfile: 10);
      final s = await _onServer('x' * 11);
      final notes = <PhotoOutcome>[];
      final dao = FakeDao();
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: server.analyzer(s),
          notify: notes.add,
          latch: autoScanLatchFor(s));
      for (var scan = 0; scan < 2; scan++) {
        for (var n = 1; n <= 3; n++) {
          final out = await pipeline.process(_auto(n));
          expect(out.kind, PhotoOutcomeKind.failed);
          expect(out.retryable, isTrue, reason: 'scan $scan photo $n');
          expect(out.errorKind, AnalysisErrorKind.profileTooLong);
        }
      }
      expect(server.uploads, hasLength(1),
          reason: 'was 3: every photo, each kept as failed');
      expect(dao.ledger, isEmpty, reason: 'released, never burned');
      expect(notes, hasLength(1), reason: 'was one per photo');
      final zh = AppLocalizationsZh();
      expect(outcomeSnackbar(zh, notes.single), contains(zh.errProfileTooLong));
      expect(s.analysisBlockedKind, 'profileTooLong');
      expect(s.canAutoAnalyze, isFalse);
      expect(s.canAnalyze, isTrue);
      final until = s.analysisBlockedUntil!;
      expect(until.difference(DateTime.now()).inMinutes,
          inInclusiveRange(24 * 60 - 5, 24 * 60));

      // A deliberate add still goes out (it is how the fix is tested) and
      // keeps its own verdict; the pause stands.
      final picked = await pipeline.process(IntakePhoto(
          Uint8List.fromList([9, 9, 9]), 'p9', 'IMG_9.jpg',
          deliberate: true));
      expect(server.uploads, hasLength(2));
      expect(picked.errorKind, AnalysisErrorKind.profileTooLong);
      expect(s.analysisBlockedKind, 'profileTooLong');
    });

    test('a background run: one upload, then the profile notice; the runs '
        'after it read no photo until the profile is edited', () async {
      final server = _ProfileServer(maxProfile: 10);
      final prefs = await SharedPreferences.getInstance();
      final s = await _onServer('x' * 11);
      final intake = EmittingIntake()..batch = [photo(1), photo(2), photo(3)];
      final dao = FakeDao();
      final cards = <(String, String)>[];
      Future<String?> run() async {
        final recorder = BackgroundRunRecorder(prefs, platform: 'android');
        await recorder.begin();
        await headlessBackfillWith(
          settings: s,
          prefs: prefs,
          intake: intake,
          // Production wiring (runHeadlessBackfill): the settings latch.
          pipeline: () async => PhotoPipeline(
              dao: dao,
              analyzer: server.analyzer(s),
              latch: autoScanLatchFor(s)),
          showMealCard: (t, b, {payload}) async => cards.add((t, b)),
          recorder: recorder,
        );
        return recorder.current?.stopReason;
      }

      expect(await run(), BackgroundStop.paused);
      expect(server.uploads, hasLength(1),
          reason: 'photos 2 and 3 were let go without an upload');
      expect(dao.ledger, isEmpty, reason: 'kept for the scan after the fix');
      final l = localizationsFor(s.appLanguage);
      final until = s.analysisBlockedUntil!;
      expect(cards, [
        (l.autoScanPausedTitle, l.autoScanPausedProfile(dayTimeLabel(l, until)))
      ]);

      expect(await run(), BackgroundStop.paused);
      expect(intake.scans, 1, reason: 'guarded out before reading a photo');
      expect(server.uploads, hasLength(1));
      expect(cards, hasLength(1), reason: 'one notice per pause');

      // Shortened: the next run logs every photo it kept.
      await s.setDietaryProfile('x' * 10);
      expect(await run(), BackgroundStop.done);
      expect(server.uploads, hasLength(4));
      expect(dao.meals, hasLength(3));
    });
  });

  // h4 r4scan-1: the open app's live watcher, as createPhotoIntake wires
  // its scan after each change (Android: canAutoAnalyze alone), bound to
  // the pipeline with the settings latch. Each change used to read every
  // photo taken since in full, only for the pipeline to let it go.
  group('the live watcher while no automatic analysis can succeed', () {
    Future<(int reads, int analyses)> threeChanges(AppSettings s,
        {AnalysisOutcome? reply}) async {
      var t = DateTime(2026, 12, 13, 12, 0);
      var reads = 0;
      var analyses = 0;
      final library = FakePhotoLibrary();
      final intake = LibraryPhotoIntake(
          lookbackDays: () => 2,
          library: library,
          clock: () => t,
          liveScanShouldContinue: () => s.canAutoAnalyze);
      final analyzer = FakeAnalyzer()..onAnalyze = () async => analyses++;
      if (reply != null) analyzer.nextPhotoOutcome = reply;
      PhotoPipeline(
              dao: FakeDao(), analyzer: analyzer, latch: autoScanLatchFor(s))
          .bind(intake);
      await intake.start();
      for (var i = 1; i <= 3; i++) {
        t = t.add(const Duration(minutes: 30));
        library.assets.add(FakeAsset('p$i', 'IMG_$i.jpg', t,
            Uint8List.fromList(List.filled(64, i)),
            onRead: () => reads++));
        library.changeListener!();
        await pumpEventQueue();
      }
      return (reads, analyses);
    }

    test('the rejected-key pause: no photo is read at any change', () async {
      final s = await settingsWith(key: 'k');
      await s.blockAutomaticAnalysis('rejectedKey');
      expect(s.canAutoAnalyze, isFalse);
      final (reads, analyses) = await threeChanges(s);
      expect(reads, 0, reason: 'was 1 + 2 + 3 full reads');
      expect(analyses, 0);
    });

    test('no key: no photo is read, none reaches the analyzer', () async {
      final s = await settingsWith(); // Watch Camera Roll on, no key
      expect(s.canAutoAnalyze, isFalse);
      final (reads, analyses) = await threeChanges(s,
          reply: const AnalysisOutcome(
              error: 'No API key set.', retryable: true, wall: Duration.zero));
      expect(reads, 0, reason: 'each photo was read, hashed, reserved and '
          'refused at every change');
      expect(analyses, 0);
    });
  });

  // h4 review of r4scan-1: the catch-ups (launch, resume, after an iCloud
  // Backup hold, Retry, the Settings switch's sweep) asked canAutoAnalyze
  // once, before they began. Once their first photo armed the pause, every
  // later photo of the lookback window was still read in full (on iPhone,
  // downloaded from iCloud first) only for the latch to let it go. They
  // now ask before each photo, as the app wires them (di.dart, app.dart,
  // settings_screen.dart; production_wiring_test pins the wiring).
  group('a catch-up whose first photo pauses the scan', () {
    Future<(int reads, int analyses)> catchUp(AppSettings s,
        {required bool gated}) async {
      final t = DateTime(2026, 12, 13, 12, 0);
      var reads = 0;
      var analyses = 0;
      final library = FakePhotoLibrary();
      for (var i = 1; i <= 6; i++) {
        library.assets.add(FakeAsset('p$i', 'IMG_$i.jpg',
            t.subtract(Duration(hours: i)),
            Uint8List.fromList(List.filled(64, i)),
            onRead: () => reads++));
      }
      final intake = LibraryPhotoIntake(
          lookbackDays: () => 2, library: library, clock: () => t);
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            error: 'The provider rejected the API key. Check Settings.',
            wall: Duration.zero)
        ..onAnalyze = () async => analyses++;
      PhotoPipeline(
              dao: FakeDao(), analyzer: analyzer, latch: autoScanLatchFor(s))
          .bind(intake);
      await foregroundCatchUp(intake,
          clock: () => t,
          shouldContinue: gated ? () => s.canAutoAnalyze : null);
      await pumpEventQueue();
      return (reads, analyses);
    }

    test('reads no photo after the one that armed the pause', () async {
      final s = await settingsWith(key: 'k');
      final (reads, analyses) = await catchUp(s, gated: true);
      expect(s.analysisBlockedKind, 'rejectedKey');
      expect(analyses, 1);
      expect(reads, 1, reason: 'the other five were read only to be let go');
    });

    test('ungated, as Android was: the whole window is read', () async {
      final s = await settingsWith(key: 'k');
      final (reads, analyses) = await catchUp(s, gated: false);
      expect(s.analysisBlockedKind, 'rejectedKey');
      expect(analyses, 1, reason: 'the latch lets the rest go unsent');
      expect(reads, 6);
    });
  });
}

// r4contract-1 (run 3 decision 1, owner-approved 2026-12-13): the own
// server's Claude plan refuses a model that needs usage credits for every
// photo, for good (telegram_bot.py _api_plan_refused: 503
// claude_unavailable, the CLI's own words, "retry": false). Each automatic
// photo used to be uploaded, burned to 'failed' and announced, one by one;
// a closed-app run burned the backlog in silence. Now it is a pause of its
// own kind: the photo is kept, Watch Camera Roll pauses with ONE notice,
// and choosing another model (or plan, or provider) lifts it.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/coach_strings.dart' show localizationsFor;
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'background_glue_test.dart' show EmittingIntake, photo;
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
    IntakePhoto(Uint8List.fromList([n, n, n]), 'm$n', 'IMG_$n.jpg');

/// The CLI's own words for a model the plan has no credits for.
const _credits = 'Fable 5 requires usage credits.';

/// The own server as telegram_bot.py answers the app: the model in
/// [refused] is refused for good (_api_plan_refused, terminal); any other
/// model is analyzed.
class _PlanServer {
  /// The model this plan has no credits for.
  static const refused = 'fable';

  /// The model each photo upload asked for ('' = the server's default).
  final List<String> uploads = [];

  /// Runs while an upload is at the server, before it answers.
  Future<void> Function()? onUpload;

  late final http.Client client = MockClient((req) async {
    if (req.method == 'GET') return http.Response('ok', 200);
    if (req.url.path == '/api/auth_check') return http.Response('{}', 200);
    if (req.url.path == '/api/analyze_photo') {
      final model = '${(jsonDecode(req.body) as Map)['model'] ?? ''}';
      uploads.add(model);
      await onUpload?.call();
      if (model == refused) {
        return http.Response(
            jsonEncode({
              'error': 'claude_unavailable',
              'reason': _credits,
              'retry': false,
            }),
            503);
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

/// The own server on its Claude plan, asked for [model].
Future<AppSettings> _onPlan(String model, {_MemKeys? keys}) async {
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: keys ?? _MemKeys());
  await s.setProvider(AiProvider.server);
  await s.setServerBaseUrl('https://10.0.0.5');
  await s.setServerApiKey('k');
  await s.setServerBackend('claude');
  await s.setServerModel(model);
  return s;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({
        'settings.watcher_enabled': true,
        'settings.lookback_days': 2,
      }));

  test("the server's terminal credits refusal is its own kind", () {
    expect(
        classifyAnalysisError('The server cannot use the selected model, so '
            'it cannot analyze right now: $_credits.'),
        AnalysisErrorKind.modelRefused);
    expect(
        serverReason('The server cannot use the selected model, so it '
            'cannot analyze right now: $_credits.'),
        'Fable 5 requires usage credits');
    // The server's other 503s keep theirs: busy, "later", a run that
    // answered nothing usable.
    expect(
        classifyAnalysisError('The server cannot analyze right now: the '
            'analysis ran but produced no usable result.'),
        AnalysisErrorKind.serverError);
    expect(
        classifyAnalysisError('The server cannot analyze right now: '
            'Claude usage limit reached.'),
        AnalysisErrorKind.serverError);
    // A provider's own empty balance is still billing.
    expect(classifyAnalysisError('OpenAI credits exhausted (HTTP 402).'),
        AnalysisErrorKind.billing);
  });

  test('the analyzer says the terminal refusal apart; "later" and an '
      'unusable run keep the old line', () async {
    final a = _PlanServer().analyzer(await _onPlan('fable'));
    AnalysisErrorKind kindOf(Object? retry, String reason) =>
        classifyAnalysisError(a.unavailableMessage(jsonEncode({
          'error': 'claude_unavailable',
          'reason': reason,
          'retry': retry,
        })));
    const noSentence = 'this plan cannot serve the selected model right now';
    expect(kindOf(false, _credits), AnalysisErrorKind.modelRefused);
    expect(kindOf(false, noSentence), AnalysisErrorKind.modelRefused);
    expect(kindOf(false, 'this plan cannot serve the selected model (m-5)'),
        AnalysisErrorKind.modelRefused);
    expect(
        serverReason('The server cannot use the selected model, so it cannot '
            'analyze right now: this plan cannot serve the selected model '
            '(m-5).'),
        'm-5');
    expect(kindOf('later', _credits), AnalysisErrorKind.serverError);
    expect(kindOf('later', noSentence), AnalysisErrorKind.serverError);
    expect(kindOf(false, 'the analysis ran but produced no usable result'),
        AnalysisErrorKind.serverError);
  });

  test('open app: one upload and one notice across scans; photos kept; '
      'another model lifts the pause', () async {
    final server = _PlanServer();
    final s = await _onPlan('fable');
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
        expect(out.retryable, isTrue, reason: 'scan $scan photo $n kept');
        expect(out.errorKind, AnalysisErrorKind.modelRefused);
      }
    }
    expect(server.uploads, ['fable'], reason: 'was one upload per photo');
    expect(dao.ledger, isEmpty, reason: 'released, never burned to failed');
    expect(notes, hasLength(1), reason: 'was one notice per photo');
    final en = AppLocalizationsEn();
    expect(outcomeSnackbar(en, notes.single),
        contains(en.errServerModelRefused('Fable 5 requires usage credits')));
    expect(s.analysisBlockedKind, 'modelRefused');
    expect(s.canAutoAnalyze, isFalse);
    expect(s.canAnalyze, isTrue);
    final until = s.analysisBlockedUntil!;
    expect(
        autoScanPausedLine(en,
            kind: s.analysisBlockedKind,
            until: until,
            provider: 'server',
            serverBackend: 'claude'),
        en.autoScanPausedModel(dayTimeLabel(en, until)));

    // A passing key check says nothing about the model; a photo
    // round-trip that went through does.
    await s.credentialsProven(reachedGeneration: false);
    expect(s.analysisBlockedKind, 'modelRefused');

    // Another model: the pause is lifted and the kept photos go through.
    await s.setServerModel('sonnet');
    expect(s.analysisBlockedKind, isNull);
    expect(s.canAutoAnalyze, isTrue);
    final again = await pipeline.process(_auto(1));
    expect(again.kind, PhotoOutcomeKind.saved);
    expect(server.uploads, ['fable', 'sonnet']);
  });

  test('a change of plan or provider lifts it too', () async {
    final s = await _onPlan('fable');
    await s.blockAutomaticAnalysis('modelRefused',
        revision: s.credentialRevision);
    expect(s.analysisBlockedKind, 'modelRefused');
    await s.setServerBackend('glm');
    expect(s.analysisBlockedKind, isNull);

    await s.blockAutomaticAnalysis('modelRefused',
        revision: s.credentialRevision);
    expect(s.analysisBlockedKind, 'modelRefused');
    await s.setProvider(AiProvider.gemini);
    expect(s.analysisBlockedKind, isNull);
  });

  test('a photo round-trip that passes lifts it', () async {
    final s = await _onPlan('fable');
    await s.blockAutomaticAnalysis('modelRefused',
        revision: s.credentialRevision);
    await s.credentialsProven(reachedGeneration: true);
    expect(s.analysisBlockedKind, isNull);
  });

  test('closed app: the background run arms the same kind, posts one card, '
      'keeps the photos; another model resumes', () async {
    final server = _PlanServer();
    final prefs = await SharedPreferences.getInstance();
    final s = await _onPlan('fable');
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
            latch: autoScanLatchFor(s, rereadProfile: true)),
        showMealCard: (t, b, {payload}) async => cards.add((t, b)),
        recorder: recorder,
      );
      return recorder.current?.stopReason;
    }

    expect(await run(), BackgroundStop.paused);
    expect(server.uploads, ['fable'],
        reason: 'photos 2 and 3 were let go without an upload');
    expect(dao.ledger, isEmpty, reason: 'kept, not burned in silence');
    expect(s.analysisBlockedKind, 'modelRefused',
        reason: 'the kind the open app arms');
    final l = localizationsFor(s.appLanguage);
    expect(cards, [(l.autoScanPausedTitle, l.autoScanNoticeModel)]);

    expect(await run(), BackgroundStop.paused);
    expect(server.uploads, hasLength(1));
    expect(cards, hasLength(1), reason: 'one notice per pause');

    await s.setServerModel('sonnet');
    expect(await run(), BackgroundStop.done);
    expect(dao.meals, hasLength(3));
  });

  // Review of r4contract-1: the background run keeps the AppSettings it
  // loaded. Another model chosen in the open app during the run is the
  // fix; the run kept uploading the refused one, every arm was dropped as
  // stale, and each photo got the permanent 'failed' verdict in silence.
  test('closed app: a model chosen in the open app during a run is not '
      'uploaded past; the photos wait for the next run', () async {
    final server = _PlanServer();
    final prefs = await SharedPreferences.getInstance();
    final keys = _MemKeys();
    final bg = await _onPlan('fable', keys: keys); // the run's snapshot
    final app = await AppSettings.load(prefs: prefs, keyStore: keys);
    await app.setServerModel('sonnet'); // the open app, during the run
    final intake = EmittingIntake()..batch = [photo(1), photo(2), photo(3)];
    final dao = FakeDao();
    final cards = <(String, String)>[];
    Future<void> run(AppSettings s) => headlessBackfillWith(
          settings: s,
          prefs: prefs,
          intake: intake,
          pipeline: () async => PhotoPipeline(
              dao: dao,
              analyzer: server.analyzer(s),
              latch: autoScanLatchFor(s, rereadProfile: true)),
          showMealCard: (t, b, {payload}) async => cards.add((t, b)),
        );

    await run(bg);
    expect(server.uploads, isEmpty,
        reason: 'was [fable, fable, fable] on the old snapshot');
    expect(dao.ledger, isEmpty, reason: 'was three permanent failures');
    expect(cards, isEmpty, reason: 'nothing is paused');
    expect(app.analysisBlockedKind, isNull);

    // The next run loads the new model: the kept photos go through.
    await run(await AppSettings.load(prefs: prefs, keyStore: keys));
    expect(server.uploads, ['sonnet', 'sonnet', 'sonnet']);
    expect(dao.meals, hasLength(3));
  });

  test('a photo at the server when another model is chosen is kept, not '
      'failed for good (open app and background run)', () async {
    for (final background in [false, true]) {
      SharedPreferences.setMockInitialValues({
        'settings.watcher_enabled': true,
        'settings.lookback_days': 2,
      });
      final keys = _MemKeys();
      final s = await _onPlan('fable', keys: keys);
      // The open app itself, or another copy on the same store.
      final editor = background
          ? await AppSettings.load(
              prefs: await SharedPreferences.getInstance(), keyStore: keys)
          : s;
      final server = _PlanServer()
        ..onUpload = () => editor.setServerModel('sonnet');
      final notes = <PhotoOutcome>[];
      final dao = FakeDao();
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: server.analyzer(s),
          notify: notes.add,
          latch: autoScanLatchFor(s, rereadProfile: background));
      final out = await pipeline.process(_auto(1));
      expect(out.kind, PhotoOutcomeKind.failed, reason: 'bg $background');
      expect(out.retryable, isTrue,
          reason: 'bg $background: was the permanent verdict');
      expect(dao.ledger, isEmpty, reason: 'bg $background');
      expect(notes, isEmpty, reason: 'bg $background: nothing is paused');
      expect(editor.analysisBlockedKind, isNull, reason: 'bg $background');
      expect(server.uploads, ['fable'], reason: 'bg $background');
    }
  });

  // A provider that does not have the chosen model (a wrong name, or one it
  // switched off) refuses every photo alike: each was uploaded, marked
  // failed for good and announced, or the key was called wrong.
  group('a model the provider does not have', () {
    const served = 'qwen3.7-plus';

    /// [cfg]'s provider, which has only the model [served], and any other
    /// once [opened] says so; asked for one it does not have, it answers
    /// [status] with [code] and [message]. [onRequest] runs while a request
    /// is with the provider, before it answers.
    (OpenAiCompatAnalyzer, List<String>) provider(
        OpenAiCompatAnalyzer cfg, AppSettings s, int status, String code,
        {String message = 'refused',
        bool Function()? opened,
        Future<void> Function()? onRequest}) {
      final uploads = <String>[];
      final client = MockClient((r) async {
        final model = '${(jsonDecode(r.body) as Map)['model']}';
        uploads.add(model);
        await onRequest?.call();
        if (model != served && !(opened?.call() ?? false)) {
          return http.Response(
              jsonEncode({
                'error': {'code': code, 'type': code, 'message': message}
              }),
              status);
        }
        return http.Response(
            jsonEncode({
              'choices': [
                {
                  'finish_reason': 'stop',
                  'message': {
                    'content': jsonEncode({
                      'is_food': true,
                      'total_calories': 420,
                      'meal_description': 'Fried rice',
                    }),
                  },
                }
              ],
            }),
            200);
      });
      return (
        OpenAiCompatAnalyzer(s,
            endpoint: cfg.endpoint,
            label: cfg.label,
            keyOf: cfg.keyOf,
            modelOf: cfg.modelOf,
            notFoundHint: cfg.notFoundHint,
            client: client,
            sleep: (_) async {},
            normalizer: (b) async => b),
        uploads,
      );
    }

    Future<AppSettings> onQwen(String model) async {
      final s = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: _MemKeys());
      await s.setProvider(AiProvider.qwen);
      await s.setQwenApiKey('k');
      await s.setQwenModel(model);
      return s;
    }

    for (final (status, code, message) in [
      (404, 'model_not_found', 'The model `gone` does not exist.'),
      // Alibaba's 403s for a model it switched off.
      (403, 'access_denied', 'Access denied.'),
      (403, 'Endpoint.AccessDenied', 'Workspace endpoint access denied.'),
    ]) {
      test('$status $code: one upload and one notice across scans; photos '
          'kept; another model lifts the pause', () async {
        final s = await onQwen('gone');
        final (analyzer, uploads) = provider(
            createQwenAnalyzer(s), s, status, code,
            message: message);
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
            expect((out.kind, out.retryable, out.errorKind),
                (PhotoOutcomeKind.failed, true, AnalysisErrorKind.badModel),
                reason: 'scan $scan photo $n');
          }
        }
        expect(uploads, ['gone']);
        expect(dao.ledger, isEmpty, reason: 'released, not marked failed');
        expect(notes, hasLength(1));
        final en = AppLocalizationsEn();
        expect(outcomeSnackbar(en, notes.single), contains(en.errBadModel));
        expect(s.analysisBlockedKind, 'badModel');
        final until = s.analysisBlockedUntil!;
        final line = autoScanPausedLine(en,
            kind: s.analysisBlockedKind,
            until: until,
            provider: 'qwen',
            serverBackend: 'claude')!;
        expect(line, en.autoScanPausedModelMissing(dayTimeLabel(en, until)));
        // Both ways out: another model, or a passing key check once the
        // provider offers this one to the account.
        expect(line, contains('choosing another model'));
        expect(line, contains(en.testProvider));

        await s.setQwenModel(served);
        expect(s.analysisBlockedKind, isNull);
        final again = await pipeline.process(_auto(1));
        expect(again.kind, PhotoOutcomeKind.saved);
        expect(uploads, ['gone', served]);
      });
    }

    // These two say it with a 400, as for a request that is not valid, and in
    // the sentence only (http_failure.dart isModelMissingCode).
    for (final (id, message) in [
      (AiProvider.openrouter, 'gone is not a valid model ID'),
      (AiProvider.deepseek, 'Model Not Exist'),
    ]) {
      test('${id.name}, a 400: one upload and one notice; photos kept; a '
          'model it has saves them', () async {
        final s = await AppSettings.load(
            prefs: await SharedPreferences.getInstance(),
            keyStore: _MemKeys());
        await s.setProvider(id);
        final router = id == AiProvider.openrouter;
        final choose = router ? s.setOpenrouterModel : s.setDeepseekModel;
        await (router ? s.setOpenrouterApiKey('k') : s.setDeepseekApiKey('k'));
        await choose('gone');
        final (analyzer, uploads) = provider(
            router ? createOpenRouterAnalyzer(s) : createDeepseekAnalyzer(s),
            s,
            400,
            'invalid_request_error',
            message: message);
        final notes = <PhotoOutcome>[];
        final dao = FakeDao();
        final pipeline = PhotoPipeline(
            dao: dao,
            analyzer: analyzer,
            notify: notes.add,
            latch: autoScanLatchFor(s));
        for (var n = 1; n <= 3; n++) {
          final out = await pipeline.process(_auto(n));
          expect((out.kind, out.retryable, out.errorKind),
              (PhotoOutcomeKind.failed, true, AnalysisErrorKind.badModel),
              reason: 'photo $n');
        }
        expect(uploads, ['gone']);
        expect(dao.ledger, isEmpty, reason: 'released, not marked failed');
        expect(notes, hasLength(1));
        final en = AppLocalizationsEn();
        expect(outcomeSnackbar(en, notes.single),
            contains(router ? en.errBadModelOpenRouter : en.errBadModel));
        expect(s.analysisBlockedKind, 'badModel');

        await choose(served);
        for (var n = 1; n <= 3; n++) {
          expect((await pipeline.process(_auto(n))).kind,
              PhotoOutcomeKind.saved,
              reason: 'photo $n');
        }
        expect(uploads, ['gone', served, served, served]);
      });
    }

    // A server that waited too long says nothing about the photo.
    test('a request that timed out at the provider (408) is tried again, and '
        'the photo kept', () async {
      final s = await onQwen('gone');
      final (analyzer, uploads) = provider(
          createQwenAnalyzer(s), s, 408, 'timeout',
          message: 'Your request timed out');
      final notes = <PhotoOutcome>[];
      final dao = FakeDao();
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: analyzer,
          notify: notes.add,
          latch: autoScanLatchFor(s));
      final out = await pipeline.process(_auto(1));
      expect((out.kind, out.retryable, out.errorKind),
          (PhotoOutcomeKind.failed, true, AnalysisErrorKind.network));
      expect(uploads, hasLength(3));
      expect(dao.ledger, isEmpty, reason: 'released, not marked failed');
      expect(notes, isEmpty, reason: 'nothing for the user to do');
      expect(s.analysisBlockedKind, isNull);
    });

    test('a passing key check, which asks the model, lifts it too', () async {
      final s = await onQwen('gone');
      await s.blockAutomaticAnalysis('badModel',
          revision: s.credentialRevision);
      expect(s.analysisBlockedKind, 'badModel');
      await s.credentialsProven(reachedGeneration: false);
      expect(s.analysisBlockedKind, isNull);
    });

    test('a photo with the provider when another model is chosen is kept, '
        'and the next upload asks the new model', () async {
      final s = await onQwen('gone');
      final (analyzer, uploads) = provider(
          createQwenAnalyzer(s), s, 404, 'model_not_found',
          onRequest: () => s.setQwenModel(served));
      final notes = <PhotoOutcome>[];
      final dao = FakeDao();
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: analyzer,
          notify: notes.add,
          latch: autoScanLatchFor(s));
      final out = await pipeline.process(_auto(1));
      expect((out.kind, out.retryable, out.errorKind),
          (PhotoOutcomeKind.failed, true, AnalysisErrorKind.badModel));
      expect(dao.ledger, isEmpty, reason: 'released, not marked failed');
      expect(notes, isEmpty,
          reason: 'the refusal is of the old model, and nothing is paused');
      expect(s.analysisBlockedKind, isNull);
      final again = await pipeline.process(_auto(1));
      expect(again.kind, PhotoOutcomeKind.saved);
      expect(uploads, ['gone', served]);
    });

    // Ark's 404 for a model that exists: the fix is in its console, so the
    // scan waits 2 hours and not a day, and the key check resumes it.
    test('Doubao, a model the account has not activated: one upload, one '
        'notice, a 2-hour pause, and a passing check resumes', () async {
      final s = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: _MemKeys());
      await s.setProvider(AiProvider.doubao);
      await s.setDoubaoApiKey('k');
      await s.setDoubaoModel('doubao-new');
      var activated = false;
      final (analyzer, uploads) = provider(
          createDoubaoAnalyzer(s), s, 404, 'ModelNotOpen',
          message: 'Your account 2100000000 has not activated the model '
              'doubao-new.',
          opened: () => activated);
      final notes = <PhotoOutcome>[];
      final dao = FakeDao();
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: analyzer,
          notify: notes.add,
          latch: autoScanLatchFor(s));
      for (var n = 1; n <= 3; n++) {
        final out = await pipeline.process(_auto(n));
        expect((out.kind, out.retryable, out.errorKind),
            (PhotoOutcomeKind.failed, true, AnalysisErrorKind.accountBlocked),
            reason: 'photo $n');
      }
      expect(uploads, hasLength(1));
      expect(dao.ledger, isEmpty, reason: 'released, not marked failed');
      expect(notes, hasLength(1));
      expect(s.analysisBlockedKind, 'accountBlocked');
      final until = s.analysisBlockedUntil!;
      expect(until.difference(DateTime.now()).inMinutes,
          inInclusiveRange(115, 120));
      for (final l in [AppLocalizationsEn(), AppLocalizationsZh()]) {
        expect(outcomeSnackbar(l, notes.single),
            contains(l.errModelNotActivatedDoubao));
        expect(
            autoScanPausedLine(l,
                kind: s.analysisBlockedKind,
                until: until,
                provider: 'doubao',
                serverBackend: 'claude'),
            contains(l.testProvider));
      }

      activated = true; // in the Volcengine console
      expect((await analyzer.probeKey('k')).result, KeyProbeResult.ok);
      await s.credentialsProven(reachedGeneration: true);
      expect(s.analysisBlockedKind, isNull);
      expect((await pipeline.process(_auto(1))).kind, PhotoOutcomeKind.saved);
    });

    test('a photo the user picks gets its own verdict and pauses nothing',
        () async {
      final s = await onQwen('gone');
      final (analyzer, _) =
          provider(createQwenAnalyzer(s), s, 404, 'model_not_found');
      final pipeline = PhotoPipeline(
          dao: FakeDao(), analyzer: analyzer, latch: autoScanLatchFor(s));
      final out = await pipeline.process(IntakePhoto(
          Uint8List.fromList([1, 1, 1]), 'm1', 'IMG_1.jpg',
          deliberate: true));
      expect((out.kind, out.retryable, out.errorKind),
          (PhotoOutcomeKind.failed, false, AnalysisErrorKind.badModel));
      expect(s.analysisBlockedKind, isNull);
    });

    test("Gemini's model error pauses nothing: Google answers so to one bad "
        'request, too', () async {
      final s = await onQwen('gone');
      final pipeline = PhotoPipeline(
          dao: FakeDao(),
          analyzer: FakeAnalyzer()
            ..nextPhotoOutcome = const AnalysisOutcome(
                error: 'Gemini model error — check the model name in '
                    'Settings.',
                wall: Duration.zero),
          latch: autoScanLatchFor(s));
      final out = await pipeline.process(_auto(1));
      expect((out.kind, out.retryable, out.errorKind),
          (PhotoOutcomeKind.failed, false, AnalysisErrorKind.badModel));
      expect(s.analysisBlockedKind, isNull);
    });

    test("only Qwen's codes for a model are read so: any other 403 is "
        "still the key's", () async {
      final s = await onQwen('gone');
      for (final (cfg, code, result) in [
        (createQwenAnalyzer(s), 'access_denied', KeyProbeResult.modelNotFound),
        (createQwenAnalyzer(s), 'forbidden', KeyProbeResult.rejected),
        (createDoubaoAnalyzer(s), 'AccessDenied', KeyProbeResult.rejected),
        (createDoubaoAnalyzer(s), 'Model.AccessDenied',
            KeyProbeResult.rejected),
        (createDeepseekAnalyzer(s), 'access_denied', KeyProbeResult.rejected),
      ]) {
        final (analyzer, _) = provider(cfg, s, 403, code);
        expect((await analyzer.probeKey('k')).result, result,
            reason: '${cfg.label} $code');
      }
    });
  });

  test('zh: the pause line follows its siblings', () {
    final zh = AppLocalizationsZh();
    final until = DateTime(2026, 12, 14, 9, 30);
    final now = DateTime(2026, 12, 13, 9, 30);
    final line = autoScanPausedLine(zh,
        kind: 'modelRefused',
        until: until,
        provider: 'server',
        serverBackend: 'claude',
        now: now)!;
    expect(line, startsWith('监控相册已暂停：'));
    expect(line, contains('照片都会保留'));
    expect(line, contains('AI 服务'));
    expect(line, endsWith('（${dayTimeLabel(zh, until, now: now)} 自动再试）。'));
  });

  test('only a missing model offers the check that asks the model', () {
    final until = DateTime(2026, 12, 14, 9, 30);
    for (final l in [AppLocalizationsEn(), AppLocalizationsZh()]) {
      String line(String kind) => autoScanPausedLine(l,
          kind: kind,
          until: until,
          provider: 'qwen',
          serverBackend: 'claude')!;
      expect(line('badModel'), contains(l.testProvider));
      expect(line('modelRefused'), isNot(contains(l.testProvider)),
          reason: "the own server's key check never runs the model");
    }
  });
}

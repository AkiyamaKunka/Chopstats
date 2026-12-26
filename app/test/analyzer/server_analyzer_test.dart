// The "my server (Claude subscription)" provider: the app POSTs to the
// user's own VM, which runs the Claude Code CLI under their subscription.
// What must hold: the right endpoint per call shape, the upload key in the
// header, the app's dietary-profile prompt travelling with the request, and
// server 503 ("CLI busy/unavailable") classified RETRYABLE so the photo
// stays eligible instead of being burned.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart'
    show aiSendGateFor, autoScanLatchFor;
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/diagnostics.dart'
    show DiagStatus, ProviderDiagnostics;
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/silent_client.dart';
import '../ui/fakes.dart' show FakeDao;

class MemoryKeyStore implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// The user's own server on the Claude plan. [allowed]: the user allowed
/// it (the AI consent); Settings' own checks (serverLoginState,
/// serverFeatures) send nothing without that.
Future<AppSettings> serverSettings({
  String? url = 'https://10.0.0.5',
  String? key = 'upload-key',
  String profile = '',
  bool allowed = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: MemoryKeyStore());
  await s.setProvider(AiProvider.server);
  if (url != null) await s.setServerBaseUrl(url);
  if (key != null) await s.setServerApiKey(key);
  if (profile.isNotEmpty) await s.setDietaryProfile(profile);
  if (allowed) await s.setAiConsent('server:claude', granted: true);
  return s;
}

Uint8List jpeg() => Uint8List.fromList([1, 2, 3, 4]);

/// [ServerAnalyzer] with a deadline a test can wait out.
class _ShortDeadlineServer extends ServerAnalyzer {
  _ShortDeadlineServer(super.settings,
      {super.client, super.sleep, super.normalizer});

  @override
  Duration get deadline => const Duration(milliseconds: 200);
}

void main() {
  test('photo call sends the PROFILE, never a caller-authored prompt',
      () async {
    final s = await serverSettings(profile: 'Cantonese home cooking');
    final requests = <http.Request>[];
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      client: MockClient((req) async {
        requests.add(req);
        return http.Response(
            jsonEncode({
              'ok': true,
              'analysis': {
                'is_food': true,
                'total_calories': 610,
                'meal_description': 'Steamed fish'
              },
              'analyzed_by': 'claude',
            }),
            200);
      }),
    );

    final outcome = await analyzer.analyzePhoto(jpeg());
    expect(outcome.isFood, isTrue);
    expect(outcome.analysis!['total_calories'], 610);

    final req = requests.single;
    expect(req.url.toString(), 'https://10.0.0.5/api/analyze_photo');
    expect(req.headers['X-API-Key'], 'upload-key');
    final body = jsonDecode(req.body) as Map<String, dynamic>;
    expect(base64Decode(body['image_b64'] as String), [1, 2, 3, 4]);
    // Only the dietary PROFILE crosses the wire; the server composes the
    // prompt from its own shared/ copy. A caller-authored prompt would be
    // an instruction channel into a CLI whose image path enables Read.
    expect(body['dietary_profile'], 'Cantonese home cooking');
    expect(body.containsKey('prompt'), isFalse);
    expect(body['backend'], 'claude',
        reason: 'the default backend travels explicitly');
  });

  test('the chosen server backend rides every request', () async {
    final s = await serverSettings();
    await s.setServerBackend('glm');
    final requests = <http.Request>[];
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      client: MockClient((req) async {
        requests.add(req);
        return http.Response(
            jsonEncode({
              'ok': true,
              'analysis': {'is_food': true, 'total_calories': 1},
              'result': {'intent': 'x'},
            }),
            200);
      }),
    );
    await analyzer.analyzePhoto(jpeg());
    await analyzer.textIntent('hi');
    expect(requests, hasLength(2),
        reason: 'both call shapes must have been exercised');
    for (final req in requests) {
      expect(jsonDecode(req.body)['backend'], 'glm');
    }
  });

  test('serverBackend PERSISTS across a reload and rejects unknown values',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = MemoryKeyStore();
    final s = await AppSettings.load(prefs: prefs, keyStore: store);
    expect(s.serverBackend, 'claude');
    await s.setServerBackend('doubao');
    // A FRESH load from the same prefs must see the choice — the earlier
    // version of this test only re-read the in-memory field.
    final reloaded = await AppSettings.load(prefs: prefs, keyStore: store);
    expect(reloaded.serverBackend, 'doubao');
    await s.setServerBackend('gpt'); // unknown → safe default
    expect(s.serverBackend, 'claude');
  });

  test('validateKey surfaces a chosen backend that is not ready', () async {
    final s = await serverSettings();
    await s.setServerBackend('glm');
    final analyzer = ServerAnalyzer(s, client: MockClient((_) async {
      return http.Response(
          jsonEncode({
            'ok': true,
            'analyzer': 'enabled',
            'backends': {
              'claude': 'enabled',
              'glm': 'no key (GLM_PLAN_KEY)',
              'doubao': 'ready',
            },
          }),
          200);
    }));
    final msg = await analyzer.validateKey('upload-key');
    expect(msg, contains('GLM_PLAN_KEY'),
        reason: 'a missing server-side plan key must show at TEST time, '
            'not as a 503 on tonight’s dinner photo');

    await s.setServerBackend('doubao');
    expect(await analyzer.validateKey('upload-key'), isNull,
        reason: 'ready backend validates clean');

    await s.setServerBackend('claude');
    expect(await analyzer.validateKey('upload-key'), isNull);
  });

  test('validateKey judges the Claude plan too: its AI off or the command '
      'missing is said, "enabled" is fine', () async {
    final s = await serverSettings();
    for (final (readiness, ready) in const [
      ('off', false),
      ('enabled, CLI missing', false),
      ('enabled', true),
      ('ready', true),
      ('some later word', true),
    ]) {
      final analyzer = ServerAnalyzer(s,
          client: MockClient((_) async => http.Response(
              jsonEncode({
                'ok': true,
                'analyzer': readiness,
                'backends': {'claude': readiness},
              }),
              200)));
      final said = await analyzer.validateKey('upload-key');
      expect(said, ready ? isNull : contains('is not ready: $readiness.'),
          reason: readiness);
    }
  });

  test('validateKey WARNS about an old server when a vendor backend is '
      'chosen (it would silently bill the Claude plan)', () async {
    final s = await serverSettings();
    await s.setServerBackend('glm');
    final analyzer = ServerAnalyzer(s, client: MockClient((_) async {
      return http.Response(jsonEncode({'ok': true, 'analyzer': 'enabled'}), 200);
    }));
    expect(await analyzer.validateKey('upload-key'),
        contains('update the server'),
        reason: 'a real auth_check reply with no backends map IS the '
            'pre-upgrade server — the wrong payer must be said out loud');

    await s.setServerBackend('claude');
    expect(await analyzer.validateKey('upload-key'), isNull,
        reason: 'claude backend on an old server is exactly right');
  });

  test('validateKey does not cry "could not reach" over odd 200 bodies',
      () async {
    // A JSON array / non-map backends previously threw TypeError into the
    // generic catch → 'Could not reach …' about a server that ANSWERED.
    final s = await serverSettings();
    await s.setServerBackend('glm');
    for (final body in ['[]', '"ok"', '{"backends": "yes"}']) {
      final analyzer = ServerAnalyzer(s,
          client: MockClient((_) async => http.Response(body, 200)));
      final msg = await analyzer.validateKey('upload-key');
      expect(msg, isNot(contains('Could not reach')), reason: body);
    }
  });

  test('a 503 with a reason surfaces it VERBATIM — a refused backend must '
      'not look like a network hiccup', () async {
    // The 2026-07-31 incident: GLM selected, no plan key on the server —
    // every request 503ed and the app said only 'network or service
    // issue'. An hour of log archaeology later, this test.
    final s = await serverSettings();
    var calls = 0;
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (_) async {},
      client: MockClient((_) async {
        calls++;
        return http.Response(
            jsonEncode({
              'error': 'claude_unavailable',
              'reason': 'no key (GLM_PLAN_KEY)',
            }),
            503);
      }),
    );
    final out = await analyzer.analyzePhoto(jpeg());
    expect(out.retryable, isTrue, reason: 'config is fixable; keep photos');
    expect(calls, 1,
        reason: 'a 503 with no retry verdict must NOT spin — seconds '
            'cannot add a plan key');
    expect(out.error, contains('GLM_PLAN_KEY'),
        reason: 'the server said exactly what is missing — repeat it');
    // A bare 503 (busy CLI) keeps the generic transient message.
    final busy = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (_) async {}, // the real pauses took 15 s of every run
      client: MockClient((_) async =>
          http.Response('{"error": "claude_unavailable"}', 503)),
    );
    final busyOut = await busy.analyzePhoto(jpeg());
    expect(busyOut.retryable, isTrue);
    expect(busyOut.error, isNot(contains('GLM_PLAN_KEY')));
  });

  test('a server that cannot run its AI is a problem of its own, sent one '
      'photo and no more; other 503s without a verdict stay a hiccup',
      () async {
    final s = await serverSettings();
    Future<(AnalysisOutcome, int)> ask(Map<String, Object?> body) async {
      var calls = 0;
      final out = await ServerAnalyzer(
        s,
        normalizer: (b) async => b,
        sleep: (_) async {},
        client: MockClient((_) async {
          calls++;
          return http.Response(
              jsonEncode({'error': 'claude_unavailable', ...body}), 503);
        }),
      ).analyzePhoto(jpeg());
      return (out, calls);
    }

    // backend_status()'s words in claude_analyzer.py, and how each is said.
    final en = AppLocalizationsEn(), zh = AppLocalizationsZh();
    for (final (reason, gap, name) in const [
      ('off', 'off', ''),
      ('enabled, CLI missing', 'cli', ''),
      ('no key (GLM_PLAN_KEY)', 'key', 'GLM_PLAN_KEY'),
      ('no key (DOUBAO_PLAN_KEY)', 'key', 'DOUBAO_PLAN_KEY'),
      ('key set, npx missing (vision MCP needs node)', 'npx', ''),
    ]) {
      final (out, calls) = await ask({'reason': reason});
      expect(calls, 1, reason: reason);
      expect(out.retryable, isTrue, reason: '$reason: the photo is kept');
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.serverNotReady,
          reason: reason);
      for (final l in [en, zh]) {
        expect(
            outcomeBody(
                l,
                PhotoOutcome(PhotoOutcomeKind.failed, out.error!,
                    retryable: true,
                    errorKind: AnalysisErrorKind.serverNotReady,
                    detail: out.error)),
            l.errServerNotReady(gap, name),
            reason: reason);
      }
    }
    expect(en.errServerNotReady('key', 'GLM_PLAN_KEY'),
        'Your server cannot run its AI: GLM_PLAN_KEY is not set on it.');
    expect(zh.errServerNotReady('cli', ''),
        '你的服务器无法运行 AI：服务器上没有 claude 命令。');

    for (final body in [
      {'reason': 'the analyzer is resting'},
      {'reason': 'off', 'retry': 'later'},
      {'reason': 'off for the night'},
    ]) {
      final (out, _) = await ask(body);
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.serverError,
          reason: '$body');
      expect(out.retryable, isTrue, reason: '$body');
    }
  });

  test('a used-up plan is said with the time the server gives, and one '
      'without a usable time stays a hiccup', () async {
    final s = await serverSettings();
    final hour = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    var calls = 0;
    Future<AnalysisOutcome> ask(Object? at, {String? code = 'plan_limit'}) =>
        ServerAnalyzer(
          s,
          normalizer: (b) async => b,
          sleep: (_) async {},
          client: MockClient((_) async {
            calls++;
            return http.Response(
                jsonEncode({
                  'error': 'claude_unavailable',
                  'reason': 'You have hit your usage limit',
                  'retry': 'later',
                  'code': code,
                  'resets_at': at,
                }),
                503);
          }),
        ).analyzePhoto(jpeg());

    final out = await ask(hour);
    expect(calls, 1);
    expect(out.retryable, isTrue);
    expect(classifyAnalysisError(out.error), AnalysisErrorKind.serverPlanLimit);
    expect(serverPlanLimitUntil(out.error),
        DateTime.fromMillisecondsSinceEpoch(hour * 1000));

    // The weekly limit of one model is not the plan's.
    final model = await ask(hour, code: 'model_limit');
    expect(
        classifyAnalysisError(model.error), AnalysisErrorKind.serverModelLimit);
    expect(model.retryable, isTrue);
    expect(serverPlanLimitUntil(model.error),
        DateTime.fromMillisecondsSinceEpoch(hour * 1000));

    for (final (at, code) in [
      (hour - 7200, 'plan_limit'),
      (0, 'plan_limit'),
      (hour * 1000, 'plan_limit'), // milliseconds by mistake
      ('$hour', 'plan_limit'),
      (null, 'plan_limit'),
      (hour, null),
      (hour, 'some_other_limit'),
      (hour - 7200, 'model_limit'),
    ]) {
      final out = await ask(at, code: code);
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.serverError,
          reason: '$at $code');
      expect(out.retryable, isTrue);
    }
  });

  test('a BUSY 503 retries in place; an already-answered 503 does NOT',
      () async {
    // The server now says which kind of 503 this is. Retrying a run that
    // already happened spends another 120 s CLI run of the subscription
    // for the same answer (review 2026-07-31).
    final s = await serverSettings();
    var calls = 0;
    final terminal = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (_) async {},
      client: MockClient((_) async {
        calls++;
        return http.Response(
            jsonEncode({
              'error': 'claude_unavailable',
              'reason': 'the analysis ran but produced no usable result',
              'retry': false,
            }),
            503);
      }),
    );
    final terminalOut = await terminal.analyzePhoto(jpeg());
    expect(calls, 1, reason: 'terminal 503 must not spend two more runs');
    expect(terminalOut.retryable, isFalse,
        reason: 'the run ALREADY answered — a watcher that keeps '
            're-offering this photo re-spends a full CLI run every scan');

    calls = 0;
    final busy = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (_) async {},
      client: MockClient((_) async {
        calls++;
        return http.Response(
            jsonEncode({
              'error': 'claude_unavailable',
              'reason': 'the analyzer is busy with another photo',
              'retry': true,
            }),
            503);
      }),
    );
    final out = await busy.analyzePhoto(jpeg());
    expect(calls, 3, reason: 'a busy CLI is exactly what retries are for');
    expect(out.retryable, isTrue);
  });

  test('a text intent WAITS OUT a busy server instead of failing at once',
      () async {
    // The server answers /api/text_intent with an instant 503 retry:true
    // while a photo run holds its CLI lock — which the auto-scan does every
    // time the app opens. A single attempt turned the owner's corrections
    // and described meals into "联系 AI 失败" exactly then.
    final s = await serverSettings();
    final sleeps = <Duration>[];
    final paths = <String>[];
    final analyzer = ServerAnalyzer(
      s,
      sleep: (d) async => sleeps.add(d),
      client: MockClient((req) async {
        paths.add(req.url.path);
        if (paths.length <= 2) {
          return http.Response(
              jsonEncode({
                'error': 'claude_unavailable',
                'reason': 'the analyzer is busy',
                'retry': true,
              }),
              503);
        }
        return http.Response(
            jsonEncode({
              'ok': true,
              'result': {'intent': 'correction', 'meal_index': 1},
              'analyzed_by': 'claude',
            }),
            200);
      }),
    );
    final out = await analyzer.textIntent('make lunch 600 kcal');
    expect(out, {'intent': 'correction', 'meal_index': 1});
    expect(paths, List.filled(3, '/api/text_intent'));
    expect(sleeps, [const Duration(seconds: 5), const Duration(seconds: 10)]);

    // Bounded: a server that stays busy gets 7 attempts (~105 s of waits,
    // enough for one photo run), then the caller's error, never a hang.
    sleeps.clear();
    var calls = 0;
    final stuck = ServerAnalyzer(
      s,
      sleep: (d) async => sleeps.add(d),
      client: MockClient((_) async {
        calls++;
        return http.Response(
            jsonEncode({
              'error': 'claude_unavailable',
              'reason': 'the analyzer is busy',
              'retry': true,
            }),
            503);
      }),
    );
    expect(await stuck.textIntent('hi'), isNull);
    expect(calls, 7);
    expect(sleeps.fold<int>(0, (t, d) => t + d.inSeconds), 105);
  });

  test('a text intent does NOT wait on any 503 but the busy verdict',
      () async {
    final s = await serverSettings();
    for (final body in [
      // The run happened and answered: terminal.
      jsonEncode({
        'error': 'claude_unavailable',
        'reason': 'the analysis ran but produced no usable result',
        'retry': false,
      }),
      // "later": a closed usage window — seconds cannot reopen it.
      jsonEncode({
        'error': 'claude_unavailable',
        'reason': 'You have hit your usage limit.',
        'retry': 'later',
      }),
      // No verdict at all (old server / bare 503).
      '{"error": "claude_unavailable"}',
    ]) {
      var calls = 0;
      final sleeps = <Duration>[];
      final analyzer = ServerAnalyzer(
        s,
        sleep: (d) async => sleeps.add(d),
        client: MockClient((_) async {
          calls++;
          return http.Response(body, 503);
        }),
      );
      expect(await analyzer.textIntent('hi'), isNull, reason: body);
      expect(calls, 1, reason: body);
      expect(sleeps, isEmpty, reason: body);
    }
  });

  test('the own server is told which photos the automatic scan found, but '
      'for the first one of a look the user asked for', () async {
    final s = await serverSettings();
    final marked = <Object?>[];
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (_) async {},
      client: MockClient((req) async {
        marked.add((jsonDecode(req.body) as Map)['automatic']);
        return http.Response(
            jsonEncode({
              'ok': true,
              'analysis': {'is_food': false},
              'analyzed_by': 'claude',
            }),
            200);
      }),
    );
    final latch = autoScanLatchFor(s);
    final pipeline = PhotoPipeline(
        dao: FakeDao(),
        analyzer: analyzer,
        latch: latch,
        hasher: (bytes) async => 'hash-${bytes.first}',
        thumbnailer: (_) async => null);
    Future<void> photo(int n, {bool byHand = false}) =>
        pipeline.process(IntakePhoto(Uint8List.fromList([n, 0, 0]), 'p$n',
            'IMG_$n.jpg', deliberate: byHand));
    await photo(1);
    await photo(2, byHand: true);
    await s.endScanWait(); // Retry on Today
    await photo(3);
    await photo(4);
    expect(marked, [true, null, null, true]);
    // Its text requests and its own test photo say nothing of the kind.
    marked.clear();
    await analyzer.textIntent('make lunch 600 kcal');
    await analyzer.analyzePhoto(jpeg());
    expect(marked, [null, null]);
  });

  test('the own server says when a closed usage window opens (Retry-After)',
      () async {
    final s = await serverSettings();
    var calls = 0;
    final out = await ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (_) async {},
      client: MockClient((_) async {
        calls++;
        return http.Response(
            jsonEncode({
              'error': 'claude_unavailable',
              'reason': 'You have hit your usage limit.',
              'retry': 'later',
            }),
            503,
            headers: {'retry-after': '1140'});
      }),
    ).analyzePhoto(jpeg());
    expect(calls, 1);
    expect(out.retryable, isTrue);
    expect(out.retryAfter, const Duration(minutes: 19));
  });

  test('a leftover estimate WAITS OUT a busy server like a text intent',
      () async {
    // /api/analyze_leftover answers the same instant 503 retry:true while
    // the auto-scan's photo run holds the CLI lock; one attempt showed the
    // leftover screen's "couldn't estimate" error exactly then.
    final s = await serverSettings();
    final sleeps = <Duration>[];
    final bodies = <String>[];
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (d) async => sleeps.add(d),
      client: MockClient((req) async {
        expect(req.url.path, '/api/analyze_leftover');
        bodies.add(req.body);
        if (bodies.length <= 2) {
          return http.Response(
              jsonEncode({
                'error': 'claude_unavailable',
                'reason': 'the analyzer is busy with another request',
                'retry': true,
              }),
              503);
        }
        return http.Response(
            jsonEncode({
              'ok': true,
              'leftover': {'eaten_fraction': 0.5},
              'analyzed_by': 'claude',
            }),
            200);
      }),
    );
    final out = await analyzer.leftoverIntent(jpeg(), '{"total_kcal":600}');
    expect(out, {'eaten_fraction': 0.5});
    expect(bodies, hasLength(3));
    expect(bodies.toSet(), hasLength(1), reason: 'the same photo is resent');
    expect(sleeps, [const Duration(seconds: 5), const Duration(seconds: 10)]);

    // Bounded exactly like the text path: 7 attempts, ~105 s, then null.
    sleeps.clear();
    var calls = 0;
    final stuck = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (d) async => sleeps.add(d),
      client: MockClient((_) async {
        calls++;
        return http.Response(
            jsonEncode({
              'error': 'claude_unavailable',
              'reason': 'the analyzer is busy with another request',
              'retry': true,
            }),
            503);
      }),
    );
    expect(await stuck.leftoverIntent(jpeg(), '{}'), isNull);
    expect(calls, 7);
    expect(sleeps.fold<int>(0, (t, d) => t + d.inSeconds), 105);

    // The busy wait keeps the receipt rule: a wrong-backend reply after
    // the wait is still refused.
    await s.setServerBackend('glm');
    var n = 0;
    final drifted = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (_) async {},
      client: MockClient((_) async => ++n == 1
          ? http.Response(
              jsonEncode({
                'error': 'claude_unavailable',
                'reason': 'the analyzer is busy',
                'retry': true,
              }),
              503)
          : http.Response(
              jsonEncode({
                'leftover': {'eaten_fraction': 0.5},
                'analyzed_by': 'claude',
              }),
              200)),
    );
    expect(await drifted.leftoverIntent(jpeg(), '{}'), isNull);
    expect(n, 2);
  });

  test('a leftover estimate does NOT wait on any 503 but the busy verdict',
      () async {
    final s = await serverSettings();
    for (final body in [
      jsonEncode({
        'error': 'claude_unavailable',
        'reason': 'the estimation ran but produced no usable result',
        'retry': false,
      }),
      jsonEncode({
        'error': 'claude_unavailable',
        'reason': 'You have hit your usage limit.',
        'retry': 'later',
      }),
      '{"error": "claude_unavailable"}',
    ]) {
      var calls = 0;
      final sleeps = <Duration>[];
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async => b,
        sleep: (d) async => sleeps.add(d),
        client: MockClient((_) async {
          calls++;
          return http.Response(body, 503);
        }),
      );
      expect(await analyzer.leftoverIntent(jpeg(), '{}'), isNull,
          reason: body);
      expect(calls, 1, reason: body);
      expect(sleeps, isEmpty, reason: body);
    }
  });

  test('a "retry": "later" 503 keeps the photo WITHOUT spinning in place',
      () async {
    // Server fix 2026-10-07: a closed Claude-plan usage window and a CLI
    // timeout used to answer retry:false, and the photo was burned for
    // good while the UI promised an automatic retry. The server now sends
    // the NON-BOOL "later" for those, which this already-installed reader
    // takes as "no verdict": the outcome stays retryable (the watcher
    // offers the photo again next scan) and there is no in-place retry
    // (seconds cannot reopen a usage window). Pinned here so the reader
    // never "helpfully" starts treating a string as true or false.
    final s = await serverSettings();
    for (final reason in [
      'You have hit your usage limit. It resets at 3pm.',
      'the analysis timed out after 120 s',
    ]) {
      var calls = 0;
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async => b,
        sleep: (_) async {},
        client: MockClient((_) async {
          calls++;
          return http.Response(
              jsonEncode({
                'error': 'claude_unavailable',
                'reason': reason,
                'retry': 'later',
              }),
              503);
        }),
      );
      final out = await analyzer.analyzePhoto(jpeg());
      expect(calls, 1,
          reason: '"later" must not spin in place ($reason)');
      expect(out.retryable, isTrue,
          reason: 'the photo must survive until the window reopens '
              '($reason)');
      expect(out.error, contains(reason),
          reason: 'the server said why — repeat it');
    }
  });

  group('pipeline: what the user is told about a 503', () {
    // Snackbars fire only for PERMANENT failures; the retry:false one used
    // to promise 稍后会自动重试 for a photo no scan ever offers again, with
    // no reason (2026-10-12).
    Future<(PhotoOutcome, List<PhotoOutcome>)> run(Object? retry) async {
      final s = await serverSettings();
      final notes = <PhotoOutcome>[];
      final pipeline = PhotoPipeline(
          dao: FakeDao(),
          analyzer: ServerAnalyzer(s,
              normalizer: (b) async => b,
              sleep: (_) async {},
              client: MockClient((_) async => http.Response(
                  jsonEncode({
                    'error': 'claude_unavailable',
                    'reason': 'Fable 5 requires usage credits.',
                    'retry': retry,
                  }),
                  503))),
          notify: notes.add);
      final out = await pipeline.process(
          IntakePhoto(jpeg(), 'a1', 'IMG_1.jpg', deliberate: true));
      return (out, notes);
    }

    test('retry:false: the snackbar names the reason, no automatic retry',
        () async {
      final (out, notes) = await run(false);
      expect(out.retryable, isFalse);
      final zh = outcomeSnackbar(AppLocalizationsZh(), notes.single);
      expect(zh, contains('Fable 5 requires usage credits'));
      // A credits refusal repeats on every retry until another model is
      // chosen: where to choose one comes before where the photo waits.
      const model = '设置 › AI 服务 › 你自己的服务器 › 模型';
      expect(zh, contains(model));
      expect(zh.indexOf('照片覆盖检查'), greaterThan(zh.indexOf(model)));
      expect(zh, isNot(contains('自动重试')));
      expect(outcomeSnackbar(AppLocalizationsEn(), notes.single),
          isNot(contains('retried later')));
    });

    test('retry:"later": kept, released, and the old wording holds', () async {
      final (out, notes) = await run('later');
      expect(out.retryable, isTrue);
      expect(notes, isEmpty, reason: 'transient failures stay silent');
      expect(outcomeBody(AppLocalizationsZh(), out),
          AppLocalizationsZh().errServerFailed);
      expect(outcomeBody(AppLocalizationsZh(), out), contains('自动重试'));
    });
  });

  test('probeKey uses the FREE auth_check — never a CLI run — and keeps '
      'the readiness verdicts', () async {
    // The regression this pins (caught 2026-07-31, same day it shipped):
    // switching diagnostics from validateKey to probeKey made the SERVER
    // provider inherit the base probe, which posts a 'ping' prompt to
    // /api/text_intent — a full CLI run under the owner's subscription
    // whose prose reply then fails the JSON contract, so a healthy setup
    // was reported as "The key was not accepted" and the remaining
    // stages never ran.
    final s = await serverSettings();
    final paths = <String>[];
    ServerAnalyzer make(String body, int status) => ServerAnalyzer(s,
        normalizer: (b) async => b,
        client: MockClient((req) async {
          paths.add(req.url.path);
          return http.Response(body, status);
        }));

    final ok = await make(
            jsonEncode({'ok': true, 'backends': {'claude': 'enabled'}}), 200)
        .probeKey('upload-key');
    expect(paths, ['/api/auth_check'],
        reason: 'the probe must not spend a model call');
    expect(ok.result, KeyProbeResult.ok);

    // A server-side config fact is NOT a rejected key.
    paths.clear();
    await s.setServerBackend('glm');
    final notReady = await make(
        jsonEncode({
          'ok': true,
          'backends': {'glm': 'no key (GLM_PLAN_KEY)'},
        }),
        200).probeKey('upload-key');
    expect(notReady.result, isNot(KeyProbeResult.rejected),
        reason: 'the upload key WAS accepted; the plan key is missing');
    expect(notReady.message, contains('GLM_PLAN_KEY'));

    // A genuinely rejected key still rejects.
    paths.clear();
    final bad = await make('{"error": "Unauthorized"}', 401)
        .probeKey('upload-key');
    expect(bad.result, KeyProbeResult.rejected);
  });

  // Caddy in front of Flask (docs/SERVER_TLS.md) answers an empty 502 while
  // Flask is down or restarting, and that is when people open Test AI
  // provider. The probe called it "The key was not accepted" with "Re-copy
  // the key", for a key the server never saw: the server answers a wrong
  // key with its own JSON 401. The base probeKey's rule holds here too: a
  // transient failure is "try again", with the evidence verbatim.
  test('probeKey: a proxy 5xx, a 429, a timeout or a dropped connection is '
      'not a rejected key', () async {
    final s = await serverSettings();
    Future<KeyProbe> probe(Future<http.Response> Function() answer) =>
        ServerAnalyzer(s,
                normalizer: (b) async => b,
                sleep: (_) async {},
                client: MockClient((_) => answer()))
            .probeKey('upload-key');

    for (final status in [500, 502, 503, 504]) {
      for (final body in ['', '<html><body>$status</body></html>']) {
        final p = await probe(() async => http.Response(body, status,
            headers: {'content-type': 'text/html'}));
        expect(p.result, KeyProbeResult.rateLimited,
            reason: 'HTTP $status "$body": ${p.message}');
        expect(p.message, 'Server answered HTTP $status.');
      }
    }
    final limited = await probe(() async => http.Response('', 429));
    expect(limited.result, KeyProbeResult.rateLimited);
    expect(limited.message, 'Server answered HTTP 429.');
    final slow = await probe(() async => throw TimeoutException('t'));
    expect(slow.result, KeyProbeResult.rateLimited);
    expect(slow.message, 'Server did not respond (timeout).');
    final dropped = await probe(
        () async => throw http.ClientException('Connection reset'));
    expect(dropped.result, KeyProbeResult.rateLimited);
    expect(dropped.message, 'Could not reach https://10.0.0.5.');

    // The server's own refusal still rejects, 401 and 403 alike.
    for (final status in [401, 403]) {
      final refused = await probe(
          () async => http.Response('{"error": "Unauthorized"}', status));
      expect(refused.result, KeyProbeResult.rejected, reason: '$status');
      expect(refused.message, 'Your server rejected that key.');
    }
  });

  // The same on the page, through the store and stages the Test AI provider
  // button builds.
  for (final (locale, l) in [
    ('en', AppLocalizationsEn() as AppLocalizations),
    ('zh', AppLocalizationsZh() as AppLocalizations),
  ]) {
    test('Test AI provider ($locale): a server down behind its proxy is not '
        'a rejected key, and the checks go on', () async {
      final s = await serverSettings(allowed: true);
      final sent = <String>[];
      final client = MockClient((req) async {
        sent.add('${req.method} ${req.url.path}');
        return http.Response('', 502);
      });
      final results = await ProviderDiagnostics(
        settings: createSettingsStore(s),
        analyzer: ServerAnalyzer(s,
            client: client, normalizer: (b) async => b, sleep: (_) async {}),
        l10n: l,
        client: client,
      ).run().toList();
      expect(sent, contains('POST /api/auth_check'));
      final auth = results.singleWhere((r) => r.stage == l.diagStageAuth);
      expect(auth.status, DiagStatus.warn);
      expect(auth.summary, isNot(l.diagKeyRejected));
      expect(auth.fix, isNot(l.diagFixRecopyKey));
      // Nobody checked the key: not "The key works, but the provider is
      // rate-limiting" either (review of the settings lane).
      expect(auth.summary, l.diagServerKeyNotChecked);
      expect(auth.fix, l.diagFixServerUnreachable);
      expect(auth.detail, 'Server answered HTTP 502.');
      final photo = results.singleWhere((r) => r.stage == l.diagStagePhoto);
      expect(photo.summary, l.diagPhotoTempFail);
    });

    // Review of the settings lane: an address an older app saved with a
    // path ('…/api', still sent to as typed) asks POST /api/api/auth_check,
    // and Flask answers its HTML 404. The page said "The key was not
    // accepted" with "Re-copy the key"; the address line was only in the
    // English detail.
    test('Test AI provider ($locale): a 404 from the server is the address, '
        'not the key', () async {
      final s = await serverSettings(url: 'https://10.0.0.5/api',
          allowed: true);
      final sent = <String>[];
      final client = MockClient((req) async {
        sent.add('${req.method} ${req.url.path}');
        return http.Response('<!doctype html><title>404 Not Found</title>',
            404, headers: {'content-type': 'text/html; charset=utf-8'});
      });
      final results = await ProviderDiagnostics(
        settings: createSettingsStore(s),
        analyzer: ServerAnalyzer(s,
            client: client, normalizer: (b) async => b, sleep: (_) async {}),
        l10n: l,
        client: client,
      ).run().toList();
      expect(sent, ['GET /api', 'POST /api/api/auth_check']);
      final auth = results.last;
      expect(auth.stage, l.diagStageAuth);
      expect(auth.status, DiagStatus.fail);
      expect(auth.summary, l.errBadServerAddress);
      expect(auth.fix, l.diagFixServerAddress);
      expect(auth.detail, contains('HTTP 404'));
    });

    // One no request can be built on (a query or a fragment swallows the
    // /api/… the app appends; a letter O in the port does not parse):
    // nothing is sent to it, the probe included, and the key check would
    // only have called the key rejected.
    for (final url in [
      'https://10.0.0.5/?',
      'https://10.0.0.5:5OOO',
      'https://10.0.0.5:65536', // hunt r2setup-2
    ]) {
      test('Test AI provider ($locale): "$url" stops at Configuration, '
          'contacting nothing', () async {
        final s = await serverSettings(url: url, allowed: true);
        final sent = <String>[];
        final client = MockClient((req) async {
          sent.add('${req.method} ${req.url}');
          return http.Response('', 200);
        });
        final results = await ProviderDiagnostics(
          settings: createSettingsStore(s),
          analyzer: ServerAnalyzer(s,
              client: client,
              normalizer: (b) async => b,
              sleep: (_) async {}),
          l10n: l,
          client: client,
        ).run().toList();
        expect(sent, isEmpty);
        expect(results.single.stage, l.diagStageConfiguration);
        expect(results.single.status, DiagStatus.fail);
        expect(results.single.summary, l.errBadServerAddress);
        expect(results.single.fix, l.diagFixServerAddress);
      });
    }

    test('Test AI provider ($locale): a server that cannot run its AI is '
        'said so, and nothing more is sent to it', () async {
      final s = await serverSettings(allowed: true);
      final sent = <String>[];
      final client = MockClient((req) async {
        sent.add('${req.method} ${req.url.path}');
        return http.Response(
            jsonEncode({
              'ok': true,
              'backends': {'claude': 'off'},
            }),
            200);
      });
      final results = await ProviderDiagnostics(
        settings: createSettingsStore(s),
        analyzer: ServerAnalyzer(s,
            client: client, normalizer: (b) async => b, sleep: (_) async {}),
        l10n: l,
        client: client,
      ).run().toList();
      expect(sent, ['GET ', 'POST /api/auth_check']);
      expect(results.last.stage, l.diagStageAuth);
      expect(results.last.status, DiagStatus.fail);
      expect(results.last.summary, l.errServerNotReady('off', ''));
    });

    // Control: a server that accepted the key but whose plan is not ready
    // keeps the line it had (the key works).
    test('Test AI provider ($locale): a backend not ready keeps its line',
        () async {
      final s = await serverSettings(allowed: true);
      await s.setServerBackend('glm');
      await s.setAiConsent('server:glm', granted: true);
      final client = MockClient((req) async => req.url.path ==
              '/api/auth_check'
          ? http.Response(
              jsonEncode({
                'ok': true,
                'backends': {'claude': 'ready', 'glm': 'no key'}
              }),
              200)
          : http.Response('', 200));
      final results = await ProviderDiagnostics(
        settings: createSettingsStore(s),
        analyzer: ServerAnalyzer(s,
            client: client, normalizer: (b) async => b, sleep: (_) async {}),
        l10n: l,
        client: client,
      ).run().toList();
      final auth = results.singleWhere((r) => r.stage == l.diagStageAuth);
      expect(auth.status, DiagStatus.warn);
      expect(auth.summary, l.diagRateLimited);
      expect(auth.detail, contains('backend is not ready'));
    });
  }

  test('a reply analyzed by the WRONG backend is refused, not logged',
      () async {
    final s = await serverSettings();
    await s.setServerBackend('glm');
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      client: MockClient((_) async => http.Response(
          jsonEncode({
            'ok': true,
            'analysis': {'is_food': true, 'total_calories': 500},
            'analyzed_by': 'claude', // pre-upgrade server: wrong payer
          }),
          200)),
    );
    final out = await analyzer.analyzePhoto(jpeg());
    expect(out.analysis, isNull,
        reason: 'accepting it would spend the Claude plan forever while '
            'the user believes GLM pays');
    expect(out.retryable, isFalse,
        reason: 'a retry spends the wrong plan again');
    expect(out.error, contains('update the server'));

    await s.setServerBackend('claude');
    final ok = await analyzer.analyzePhoto(jpeg());
    expect(ok.isFood, isTrue, reason: 'matching payer sails through');
  });

  test('text intent hits /api/text_intent and unwraps result', () async {
    final s = await serverSettings();
    final requests = <http.Request>[];
    final analyzer = ServerAnalyzer(s, client: MockClient((req) async {
      requests.add(req);
      return http.Response(
          jsonEncode({
            'ok': true,
            'result': {'intent': 'correction', 'meal_index': 1},
          }),
          200);
    }));

    final out = await analyzer.textIntent('make lunch 600 kcal');
    expect(out, {'intent': 'correction', 'meal_index': 1});
    expect(requests.single.url.path, '/api/text_intent');
    expect(jsonDecode(requests.single.body)['prompt'], 'make lunch 600 kcal');
    expect(jsonDecode(requests.single.body).containsKey('image_b64'), isFalse);
  });

  test('bare-array text replies still normalize (§4.1 parity)', () async {
    final s = await serverSettings();
    final analyzer = ServerAnalyzer(s, client: MockClient((_) async {
      return http.Response(
          jsonEncode({
            'ok': true,
            'result': [
              {'intent': 'correction'},
              {'intent': 'delete_meal'},
            ],
          }),
          200);
    }));
    final out = await analyzer.textIntent('two things');
    expect(out!['actions'], hasLength(2));
  });

  test('503 (CLI busy / not configured) is RETRYABLE, not a burned photo',
      () async {
    final s = await serverSettings();
    final sleeps = <Duration>[];
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (d) async => sleeps.add(d),
      client: MockClient((_) async => http.Response(
          jsonEncode({'error': 'claude_unavailable'}), 503)),
    );
    final outcome = await analyzer.analyzePhoto(jpeg());
    expect(outcome.analysis, isNull);
    expect(outcome.retryable, isTrue,
        reason: 'a busy subscription CLI must not mark the photo failed');
    expect(sleeps, hasLength(2)); // bounded in-place retries, then give up
  });

  test('401 from the server is a permanent key error', () async {
    final s = await serverSettings();
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      client: MockClient((_) async =>
          http.Response(jsonEncode({'error': 'Unauthorized'}), 401)),
    );
    final outcome = await analyzer.analyzePhoto(jpeg());
    expect(outcome.retryable, isFalse);
    expect(outcome.error, contains('key'));
  });

  test('a missing server address is reported, never a bogus relative URL',
      () async {
    final s = await serverSettings(url: null);
    var calls = 0;
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      client: MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      }),
    );
    final outcome = await analyzer.analyzePhoto(jpeg());
    expect(calls, 0);
    expect(outcome.error, contains('server address'));
    expect(outcome.retryable, isTrue); // the user can still add it
    // A URL-less server provider must read as "no key" to the guards.
    expect(s.activeApiKey, isNull);
  });

  test('validateKey uses /api/auth_check (never /ping) and maps outcomes',
      () async {
    final s = await serverSettings();
    final seen = <http.BaseRequest>[];
    Future<String?> validate(int status) {
      final analyzer = ServerAnalyzer(s, client: MockClient((req) async {
        seen.add(req);
        return http.Response('{}', status);
      }));
      return analyzer.validateKey('upload-key');
    }

    expect(await validate(200), isNull);
    // NOT /ping: that endpoint stamps the Termux watcher's heartbeat, so
    // testing the connection would forge watcher liveness and mute the
    // stale-watcher outage alert.
    expect(seen.single.url.path, '/api/auth_check');
    expect(seen.map((r) => r.url.path), isNot(contains('/ping')));
    expect(seen.single.headers['X-API-Key'], 'upload-key');
    expect(await validate(401), contains('rejected'));
    expect(await validate(500), contains('500'));
  });

  test('serverLoginState: only a JSON 401/403 is a rejected key; a portal '
      'or filter page answering one is "unreachable"', () async {
    final s = await serverSettings(allowed: true);
    Future<String?> state(http.Response reply) => ServerAnalyzer(s,
            client: MockClient((_) async => reply))
        .serverLoginState();

    expect(await state(http.Response('{"error": "Unauthorized"}', 401)),
        'rejected');
    expect(await state(http.Response('{}', 403)), 'rejected');
    expect(await state(http.Response('Login required', 401)), 'unreachable');
    expect(
        await state(http.Response('<html>403 Forbidden</html>', 403,
            headers: {'content-type': 'text/html'})),
        'unreachable');
    expect(await state(http.Response('[]', 403)), 'unreachable',
        reason: 'a JSON array is not the server\'s error object');
    expect(await state(http.Response('{"claude_login": "token"}', 200)),
        'token');
    expect(await state(http.Response('{"ok": true}', 200)), isNull,
        reason: 'an older server: the page hides the row');
    expect(await state(http.Response('{}', 500)), 'unreachable');
  });

  // Android QA Q2: with sharing stopped, a cold start still sent POST
  // /api/auth_check with the upload key (Settings' Restaurant nutrition
  // group asks the server what it supports). The consent says nothing is
  // sent before Allow and nothing more after Stop Sharing, so Settings' own
  // two checks send nothing then either.
  group('Settings\' checks send nothing while the server is not allowed', () {
    Future<(ServerAnalyzer, List<http.BaseRequest>)> counted(
        AppSettings s) async {
      final seen = <http.BaseRequest>[];
      final analyzer = ServerAnalyzer(s, client: MockClient((req) async {
        seen.add(req);
        return http.Response(
            jsonEncode({
              'ok': true,
              'claude_login': 'token',
              'features': {'restaurant_lookup': true, 'lookup_jobs': true},
            }),
            200);
      }));
      return (analyzer, seen);
    }

    test('never allowed: no request, so no upload key', () async {
      final (a, seen) = await counted(await serverSettings());
      expect(await a.serverLoginState(), isNull);
      expect(await a.serverFeatures(), isNull);
      expect(seen, isEmpty);
    });

    test('Stop Sharing: no request from then on; Allow again: one each',
        () async {
      final s = await serverSettings(allowed: true);
      final (a, seen) = await counted(s);
      expect(await a.serverLoginState(), 'token');
      expect(await a.serverFeatures(), isNotNull);
      expect(seen.map((r) => r.url.path),
          ['/api/auth_check', '/api/auth_check']);

      seen.clear();
      await s.setAiConsent('server:claude', granted: false); // Stop Sharing
      expect(await a.serverLoginState(), isNull);
      expect(await a.serverFeatures(), isNull);
      expect(seen, isEmpty);

      await s.setAiConsent('server:claude', granted: true);
      expect(await a.serverLoginState(), 'token');
      expect(await a.serverFeatures(), isNotNull);
      expect(seen, hasLength(2));
    });

    test('another plan allowed is not this one', () async {
      final s = await serverSettings();
      await s.setAiConsent('server:glm', granted: true);
      await s.setAiConsent('gemini', granted: true);
      final (a, seen) = await counted(s);
      expect(await a.serverLoginState(), isNull);
      expect(await a.serverFeatures(), isNull);
      expect(seen, isEmpty);
      // On the GLM plan, that grant is the one that counts.
      await s.setServerBackend('glm');
      expect(await a.serverFeatures(), isNotNull);
      expect(seen, hasLength(1));
    });
  });

  group('serverFeatures (restaurant assist R1)', () {
    Future<(ServerFeatures?, List<http.BaseRequest>)> probe(
        http.Response Function() reply,
        {String? url = 'https://10.0.0.5', String? key = 'upload-key'}) async {
      final s = await serverSettings(url: url, key: key, allowed: true);
      final seen = <http.BaseRequest>[];
      final analyzer = ServerAnalyzer(s, client: MockClient((req) async {
        seen.add(req);
        return reply();
      }));
      return (await analyzer.serverFeatures(), seen);
    }

    test('reads the features map from the FREE auth_check', () async {
      final (f, seen) = await probe(() => http.Response(
          jsonEncode({
            'ok': true,
            'backends': {'claude': 'enabled'},
            'features': {
              'estimate_confidence': true,
              'restaurant_lookup': true,
              'lookup_jobs': false,
            },
          }),
          200));
      expect(seen.single.url.path, '/api/auth_check');
      expect(seen.single.headers['X-API-Key'], 'upload-key');
      expect(
          f,
          const ServerFeatures(
              reported: true,
              estimateConfidence: true,
              restaurantLookup: true));
    });

    test('an OLD server (a 200 without the map) has every capability off',
        () async {
      // Exactly what the VM answers until its next deploy.
      final (f, _) = await probe(() => http.Response(
          jsonEncode({
            'ok': true,
            'analyzer': 'enabled',
            'backends': {'claude': 'enabled'},
            'claude_login': 'token',
          }),
          200));
      expect(f, ServerFeatures.oldServer);
      expect(f!.reported, isFalse);
      expect(f.estimateConfidence, isFalse);
      expect(f.restaurantLookup, isFalse);
      expect(f.lookupJobs, isFalse);
    });

    test('only a literal true switches a capability on', () async {
      final (f, _) = await probe(() => http.Response(
          jsonEncode({
            'ok': true,
            'features': {
              'estimate_confidence': 'true',
              'restaurant_lookup': 1,
              'lookup_jobs': null,
            },
          }),
          200));
      expect(f, const ServerFeatures(reported: true));
      final (g, _) = await probe(() =>
          http.Response(jsonEncode({'ok': true, 'features': 'all'}), 200));
      expect(g, ServerFeatures.oldServer,
          reason: 'a features value that is not a map is no promise');
    });

    test('null when the server could not be asked', () async {
      for (final reply in [
        () => http.Response(jsonEncode({'error': 'Unauthorized'}), 401),
        () => http.Response('<html>Wi-Fi login</html>', 200),
        () => http.Response('[1, 2]', 200),
        () => http.Response('{}', 500),
        () => http.Response('', 302),
        () => throw http.ClientException('offline'),
      ]) {
        final (f, _) = await probe(reply);
        expect(f, isNull);
      }
    });

    test('no address or no key: null, and no network call', () async {
      final (a, seenA) = await probe(() => fail('no call'), url: null);
      final (b, seenB) = await probe(() => fail('no call'), key: null);
      expect(a, isNull);
      expect(b, isNull);
      expect(seenA, isEmpty);
      expect(seenB, isEmpty);
    });
  });

  test('validateKey refuses before an address is set', () async {
    final s = await serverSettings(url: null);
    final analyzer = ServerAnalyzer(s, client: MockClient((_) async {
      fail('must not call the network without an address');
    }));
    expect(await analyzer.validateKey('k'), contains('server address'));
  });

  test('no answer within the deadline: the own server is asked again, and '
      'has the answer of the run it finished meanwhile', () async {
    final s = await serverSettings();
    final client = SilentClient();
    final analyzer = _ShortDeadlineServer(s,
        client: client,
        sleep: (_) async {},
        normalizer: (b) async => b);
    final out = await analyzer.analyzePhoto(jpeg());
    expect(client.sent, 3);
    expect(client.closed, 0);
    expect(out.retryable, isTrue);
  });

  test('server provider allows far longer than the 90s API deadline',
      () async {
    final s = await serverSettings();
    final analyzer = ServerAnalyzer(s, client: MockClient((_) async =>
        http.Response('{}', 200)));
    // The server runs a Claude CLI analysis behind a synchronous handler;
    // giving up at 90 s abandons work that is still running and the retry
    // only meets the server's own single-flight lock.
    expect(analyzer.deadline.inSeconds, greaterThanOrEqualTo(240));
  });

  test('startClaudeAuth returns the official URL; completes with null on 200',
      () async {
    final s = await serverSettings(allowed: true);
    final calls = <http.Request>[];
    final analyzer = ServerAnalyzer(s, client: MockClient((req) async {
      calls.add(req);
      if (req.url.path == '/api/claude_auth/start') {
        return http.Response(
            jsonEncode({
              'ok': true,
              'url': 'https://claude.ai/oauth/authorize?code=true&x=1',
            }),
            200);
      }
      return http.Response(jsonEncode({'ok': true}), 200);
    }));

    final started = await analyzer.startClaudeAuth();
    expect(started.error, isNull);
    expect(started.url, startsWith('https://claude.ai/oauth/authorize'));
    expect(calls.single.headers['X-API-Key'], 'upload-key');

    expect(await analyzer.completeClaudeAuth('code#state'), isNull);
    expect(jsonDecode(calls.last.body)['code'], 'code#state');
    expect(calls.last.url.path, '/api/claude_auth/complete');
  });

  test('auth failures surface the server reason, never a crash', () async {
    final s = await serverSettings(allowed: true);
    final analyzer = ServerAnalyzer(s, client: MockClient((req) async {
      // charset header matters: Flask sends UTF-8, and http.Response's
      // default (latin-1) cannot encode the reason's em dash.
      return http.Response(
          jsonEncode({'error': 'complete_failed',
                      'reason': 'the sign-in expired — start again'}),
          502,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }));
    final started = await analyzer.startClaudeAuth();
    expect(started.url, isNull);
    expect(started.error, contains('expired'));
    expect(await analyzer.completeClaudeAuth('x'), contains('expired'));
  });

  test('Connect Claude gives up on a reply body that stalls after the '
      'headers instead of spinning forever (review 171, C27)', () async {
    // The deadline covered only the headers, so a body that stalled after
    // them left Connect Claude spinning until the user left the page —
    // right after pasting the one-time code, for the complete call.
    final s = await serverSettings(allowed: true);
    final bodies = <StreamController<List<int>>>[];
    addTearDown(() {
      for (final b in bodies) {
        unawaited(b.close());
      }
    });
    final analyzer = _ShortDeadlineServer(s,
        client: MockClient.streaming((req, _) async {
      final body = StreamController<List<int>>(); // never closes
      bodies.add(body);
      return http.StreamedResponse(body.stream, 200,
          headers: {'content-type': 'application/json'});
    }));
    final started = await analyzer.startClaudeAuth().timeout(
        const Duration(seconds: 3),
        onTimeout: () => fail('start outlived its deadline'));
    expect(started.url, isNull);
    expect(started.error, isNotNull);
    final completed = await analyzer.completeClaudeAuth('code#state').timeout(
        const Duration(seconds: 3),
        onTimeout: () => fail('complete outlived its deadline'));
    expect(completed, isNotNull);
    expect(bodies, hasLength(2));
  });

  // Connect Claude asks first (subscription_page.dart); without the
  // consent the analyzer sends nothing either, with no words of its own
  // (the page says it could not start).
  test('startClaudeAuth sends nothing while the server is not allowed',
      () async {
    final s = await serverSettings();
    final seen = <http.BaseRequest>[];
    final analyzer = ServerAnalyzer(s, client: MockClient((req) async {
      seen.add(req);
      return http.Response(
          jsonEncode({'ok': true, 'url': 'https://claude.ai/oauth/x'}), 200);
    }));
    var started = await analyzer.startClaudeAuth();
    expect((started.url, started.error), (null, null), reason: 'never allowed');
    await s.setAiConsent('server:claude', granted: true);
    started = await analyzer.startClaudeAuth();
    expect(started.url, 'https://claude.ai/oauth/x');
    expect(seen, hasLength(1));
    await s.setAiConsent('server:claude', granted: false); // Stop Sharing
    started = await analyzer.startClaudeAuth();
    expect((started.url, started.error), (null, null), reason: 'stopped');
    expect(seen, hasLength(1));
  });

  test('startClaudeAuth refuses without an address/key', () async {
    final s = await serverSettings(url: null);
    final analyzer = ServerAnalyzer(s, client: MockClient((_) async {
      fail('must not call the network unconfigured');
    }));
    final started = await analyzer.startClaudeAuth();
    expect(started.error, contains('address'));
  });

  test('MultiProviderAnalyzer routes to the server when selected', () async {
    final s = await serverSettings();
    final paths = <String>[];
    final analyzer = createMultiProviderAnalyzer(s,
        client: MockClient((req) async {
      paths.add(req.url.path);
      return http.Response(
          jsonEncode({'ok': true, 'result': {'intent': 'query'}}), 200);
    }));
    await analyzer.textIntent('what did I eat');
    expect(paths, ['/api/text_intent']);
  });

  test('a coded 400 is TERMINAL and names the code (2026-09-29 blank 400)',
      () async {
    // The owner's phone got one bare `analyze_photo 400` and the outcome
    // said "HTTP 400" — no code on either end. The server's own codes
    // (bad_model, bad_recent_meals, …) now travel into the message.
    final s = await serverSettings();
    var calls = 0;
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (_) async {},
      client: MockClient((_) async {
        calls++;
        return http.Response(jsonEncode({'error': 'bad_model'}), 400);
      }),
    );
    final out = await analyzer.analyzePhoto(jpeg());
    expect(calls, 1, reason: 'a wrong request reproduces itself');
    expect(out.retryable, isFalse);
    expect(out.error, 'The server rejected this request (bad_model).');
    expect(classifyAnalysisError(out.error), AnalysisErrorKind.serverRejected);
    // A 400 without a code (proxy page, old server) keeps the generic line.
    final bare = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      client: MockClient((_) async => http.Response('<html>nope</html>', 400)),
    );
    final bareOut = await bare.analyzePhoto(jpeg());
    expect(bareOut.retryable, isFalse);
    expect(bareOut.error, isNot(contains('rejected this request')));
  });

  // r171 C22: the app sends the dietary profile with every photo, and the
  // server refuses one over its API_PROFILE_MAX_CHARS (4000 by default)
  // with 413 profile_too_large. The outcome said "Provider request
  // failed: HTTP 413", which named nothing the user could change.
  test('a 413 for the dietary profile says to shorten it; the photo\'s '
      'verdict stays terminal', () async {
    final s = await serverSettings(profile: 'vegetarian ' * 500);
    var calls = 0;
    Object? sent;
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (b) async => b,
      sleep: (_) async {},
      client: MockClient((req) async {
        calls++;
        sent = (jsonDecode(req.body) as Map)['dietary_profile'];
        return http.Response(jsonEncode({'error': 'profile_too_large'}), 413);
      }),
    );
    final out = await analyzer.analyzePhoto(jpeg());
    expect(calls, 1, reason: 'the same profile is refused again');
    expect(sent, s.dietaryProfile, reason: 'sent as the user wrote it');
    expect(out.retryable, isFalse);
    expect(
        out.error,
        'Your dietary profile is too long for your server: shorten it in '
        'Settings › Dietary Profile, then retry the photo.');
    expect(classifyAnalysisError(out.error), AnalysisErrorKind.profileTooLong,
        reason: 'its own kind: the outcome line and the scan pause say to '
            'shorten the profile, and nothing points elsewhere');
    // A 413 that names no code (a proxy's size limit) keeps the generic
    // line, as does a code the app does not know.
    for (final body in ['<html>too big</html>', '{"error":"image_too_large"}']) {
      final other = ServerAnalyzer(s,
          normalizer: (b) async => b,
          client: MockClient((_) async => http.Response(body, 413)));
      final otherOut = await other.analyzePhoto(jpeg());
      expect(otherOut.retryable, isFalse, reason: body);
      expect(otherOut.error, 'Provider request failed: HTTP 413', reason: body);
    }
  });

  test('pipeline: an automatic photo refused for the profile is kept for a '
      'retry, and the snackbar names the profile', () async {
    final s = await serverSettings(profile: 'x' * 4001);
    final notes = <PhotoOutcome>[];
    final pipeline = PhotoPipeline(
        dao: FakeDao(),
        analyzer: ServerAnalyzer(s,
            normalizer: (b) async => b,
            sleep: (_) async {},
            client: MockClient((_) async => http.Response(
                jsonEncode({'error': 'profile_too_large'}), 413))),
        notify: notes.add);
    final out =
        await pipeline.process(IntakePhoto(jpeg(), 'a1', 'IMG_1.jpg'));
    expect(out.kind, PhotoOutcomeKind.failed);
    expect(out.retryable, isFalse);
    for (final l in [AppLocalizationsEn(), AppLocalizationsZh()]) {
      final line = outcomeSnackbar(l, notes.single);
      // In the app's language (errProfileTooLong): the English line is
      // ServerAnalyzer's own words, the Chinese one names 「设置 › 饮食偏好」.
      expect(line, contains(l.errProfileTooLong), reason: l.localeName);
      expect(line, isNot(contains('HTTP 413')), reason: l.localeName);
    }
    expect(AppLocalizationsEn().errProfileTooLong,
        contains('Settings › Dietary Profile'));
    expect(AppLocalizationsZh().errProfileTooLong, contains('「设置 › 饮食偏好」'));
  });

  test('an undecodable NON-JPEG original is never uploaded (HEIC, 2026-09-30)',
      () async {
    // What the iPhone did before the fix: the Dart decoder cannot read
    // HEIC, the raw original went up labelled image/jpeg, and the model
    // answered is_food:false for every camera photo.
    final s = await serverSettings();
    var calls = 0;
    final analyzer = ServerAnalyzer(
      s,
      normalizer: (_) async => null, // both decoders failed
      client: MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      }),
    );
    final heicLike = Uint8List.fromList(
        [0, 0, 0, 0x24, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63, 1, 2]);
    final out = await analyzer.analyzePhoto(heicLike);
    expect(calls, 0, reason: 'never ask a model about bytes it cannot read');
    expect(out.error, contains('not a JPEG'));
    expect(out.retryable, isFalse);
    expect(classifyAnalysisError(out.error), AnalysisErrorKind.badPhoto);
  });

  // Hotel / airport / campus Wi-Fi before sign-in: the portal intercepts
  // port 80 — the owner's plain-HTTP server — and answers every POST with
  // its login page (200 text/html) or a redirect to it (302/307).
  Map<String, http.Response Function()> captivePortal() => {
        'HTML 200': () => http.Response(
            '<!DOCTYPE html><html><body><h1>Welcome to Hotel Wi-Fi</h1>'
            '<form action="/login"><button>Connect</button></form>'
            '</body></html>',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'}),
        '302': () => http.Response('', 302,
            headers: {'location': 'http://portal.example/login'}),
        '307': () => http.Response('<html>Redirecting</html>', 307,
            headers: {'location': 'http://portal.example/login'}),
        // A web filter / portal answering 403 or 401 with its own page:
        // the server's 401 is JSON {"error":"Unauthorized"}, so these were
        // never its verdict on the key (review 2026-10-12).
        'HTML 403': () => http.Response(
            '<html><body><h1>403 Forbidden</h1>Access denied by web filter'
            '</body></html>',
            403,
            headers: {'content-type': 'text/html'}),
        'text 401': () => http.Response('Login required', 401),
      };

  test('a captive portal answering for the server (HTML 200, 302, 307) is '
      'TRANSIENT: one call, no in-place sleep, the photo survives', () async {
    // The app read the portal's answer as the SERVER's verdict — permanent
    // 'unexpected response shape' / 'HTTP 302' — so each backlog photo was
    // tombstoned 'failed' in seconds, with a raw English snackbar, and the
    // automatic scan never reclaims 'failed' (loop find 2026-10-10). The
    // server was never reached: nothing was spent, nothing was answered.
    final s = await serverSettings();
    for (final entry in captivePortal().entries) {
      var calls = 0;
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async => b,
        sleep: (_) async => fail('${entry.key}: a login page does not '
            'change in 15 s — in-place sleeps would only eat the iOS '
            'background-refresh budget'),
        client: MockClient((_) async {
          calls++;
          return entry.value();
        }),
      );
      final out = await analyzer.analyzePhoto(jpeg());
      expect(out.analysis, isNull, reason: entry.key);
      expect(out.retryable, isTrue,
          reason: '${entry.key}: the server was never reached — the photo '
              'must stay eligible for the next scan, not burn');
      expect(calls, 1, reason: entry.key);
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.network,
          reason: '${entry.key}: ${out.error} — the localized errNetwork '
              'line, not raw English');
      // A chat correction on the same Wi-Fi: same class, still one call.
      final text = await analyzer.textIntentOutcome('改成两碗');
      expect(text.json, isNull, reason: entry.key);
      expect(classifyAnalysisError(text.error), AnalysisErrorKind.network,
          reason: '${entry.key}: ${text.error}');
      expect(calls, 2, reason: entry.key);
    }
  });

  test('测试 AI 服务 on a captive portal names the portal — never "key OK", '
      'never "key rejected"', () async {
    // Same interception on /api/auth_check: an HTML 200 used to validate
    // the key (null) while every photo failed, and a 302 was 'Server
    // answered HTTP 302.' → rejected → "re-copy the key" for a key that
    // was never looked at.
    final s = await serverSettings();
    for (final entry in captivePortal().entries) {
      final analyzer = ServerAnalyzer(s,
          client: MockClient((_) async => entry.value()));
      final msg = await analyzer.validateKey('upload-key');
      expect(msg, isNotNull, reason: '${entry.key}: a portal page proves '
          'nothing about the server');
      expect(msg, contains('portal'), reason: entry.key);
      expect(msg, isNot(contains('Could not reach')), reason: entry.key);
      final probe = await analyzer.probeKey('upload-key');
      expect(probe.result, isNot(KeyProbeResult.ok), reason: entry.key);
      expect(probe.result, isNot(KeyProbeResult.rejected),
          reason: '${entry.key}: ${probe.message} — the upload key was '
              'never evaluated; "re-copy the key" is the wrong fix');
      expect(probe.message, msg, reason: entry.key);
    }
  });

  test('a JSON 200 WITHOUT a payload stays PERMANENT — only a non-JSON '
      'body is an interception', () async {
    // The other half of the rule: these ARE the server's answers (version
    // drift, a wrong path that still speaks JSON). A retry re-spends a
    // full CLI run of the subscription for the same answer, and the
    // watcher would do so on every scan.
    final s = await serverSettings();
    for (final body in ['{"ok": true}', '{}', '[]', '"ok"']) {
      var calls = 0;
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async => b,
        sleep: (_) async {},
        client: MockClient((_) async {
          calls++;
          return http.Response(body, 200,
              headers: {'content-type': 'application/json'});
        }),
      );
      final out = await analyzer.analyzePhoto(jpeg());
      expect(out.analysis, isNull, reason: body);
      expect(out.retryable, isFalse,
          reason: '$body: the server ANSWERED; a retry re-spends a CLI run');
      expect(out.error, contains('unexpected response shape'), reason: body);
      expect(calls, 1, reason: body);
    }
  });

  // The compacts used to ride a shared field that every analyzePhoto call
  // overwrote first thing: the diagnostics test photo (same instance,
  // outside the pipeline's FIFO) wiped the leftover candidates of the
  // photo in flight, which was then saved as a new meal (run 7, B18).
  group('recent_meals belong to their own call', () {
    const compacts = [
      {
        'time': '12:10',
        'meal_description': 'Beef noodles',
        'total_calories': 640,
        'food_items': <Object>[],
      },
    ];
    final big = Uint8List.fromList(List<int>.filled(64, 7));
    final tiny = Uint8List.fromList([9]);
    String ok() => jsonEncode({
          'ok': true,
          'analysis': {'is_food': true, 'total_calories': 1},
          'analyzed_by': 'claude',
        });
    Map<String, dynamic> sentFor(List<http.Request> reqs, Uint8List bytes) =>
        jsonDecode(reqs.lastWhere((r) =>
                (jsonDecode(r.body) as Map)['image_b64'] ==
                base64Encode(bytes)).body)
            as Map<String, dynamic>;

    test('a second call during the first one\'s decode', () async {
      final s = await serverSettings();
      final requests = <http.Request>[];
      final hold = Completer<void>();
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async {
          if (b.length == big.length) await hold.future;
          return b;
        },
        client: MockClient((req) async {
          requests.add(req);
          return http.Response(ok(), 200);
        }),
      );
      final first = analyzer.analyzePhoto(big, recentMeals: compacts);
      await analyzer.analyzePhoto(tiny); // the diagnostics test image
      hold.complete();
      expect((await first).isFood, isTrue);
      expect(sentFor(requests, big)['recent_meals'], compacts);
      expect(sentFor(requests, tiny).containsKey('recent_meals'), isFalse);
    });

    test('a second call during the first one\'s busy-retry sleep', () async {
      final s = await serverSettings();
      final requests = <http.Request>[];
      final napping = Completer<void>();
      final wake = Completer<void>();
      var bigCalls = 0;
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async => b,
        sleep: (_) async {
          napping.complete();
          await wake.future;
        },
        client: MockClient((req) async {
          requests.add(req);
          final isBig = (jsonDecode(req.body) as Map)['image_b64'] ==
              base64Encode(big);
          if (isBig && ++bigCalls == 1) {
            return http.Response(
                jsonEncode({
                  'error': 'claude_unavailable',
                  'reason': 'the analyzer is busy with another request',
                  'retry': true,
                }),
                503);
          }
          return http.Response(ok(), 200);
        }),
      );
      final first = analyzer.analyzePhoto(big, recentMeals: compacts);
      await napping.future;
      await analyzer.analyzePhoto(tiny);
      wake.complete();
      expect((await first).isFood, isTrue);
      expect(bigCalls, 2);
      expect(sentFor(requests, big)['recent_meals'], compacts,
          reason: 'the retried request still carries the compacts');
    });

    test('a direct provider still puts them in the prompt only', () async {
      SharedPreferences.setMockInitialValues({});
      final s = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: MemoryKeyStore());
      await s.setProvider(AiProvider.openai);
      await s.setOpenaiApiKey('sk-test');
      final bodies = <String>[];
      final analyzer = OpenAiAnalyzer(s,
          normalizer: (b) async => b,
          client: MockClient((req) async {
            bodies.add(req.body);
            return http.Response(
                jsonEncode({
                  'choices': [
                    {
                      'message': {'content': '{"is_food": false}'}
                    }
                  ]
                }),
                200);
          }));
      await analyzer.analyzePhoto(big, recentMeals: compacts);
      expect(bodies.single, contains('Beef noodles'));
      expect(bodies.single, isNot(contains('recent_meals')));
    });
  });

  // The receipt was compared with the LIVE setting: switching the plan
  // during a 20-60 s photo run threw away the correct reply (paid for on
  // the plan the request named) and failed the photo for good with
  // "update the server" (run 7, B3). A pre-upgrade server's wrong payer
  // is still refused (the test above).
  group('a plan switched mid-request', () {
    String reply(String by, {bool text = false}) => jsonEncode({
          'ok': true,
          if (!text) 'analysis': {'is_food': true, 'total_calories': 520},
          if (text) 'result': {'intent': 'chat'},
          'leftover': {'eaten_fraction': 0.5},
          'analyzed_by': by,
        });
    String sentBackendOf(http.Request req) =>
        (jsonDecode(req.body) as Map)['backend'] as String;

    test('the photo reply is checked against the backend it asked for',
        () async {
      final s = await serverSettings();
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async => b,
        client: MockClient((req) async {
          final sent = sentBackendOf(req);
          await s.setServerBackend('glm'); // the user switches meanwhile
          return http.Response(reply(sent), 200);
        }),
      );
      final out = await analyzer.analyzePhoto(jpeg());
      expect(out.error, isNull);
      expect(out.isFood, isTrue);
      expect(out.analysis!['total_calories'], 520);
    });

    test('the same for a leftover estimate', () async {
      final s = await serverSettings();
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async => b,
        client: MockClient((req) async {
          final sent = sentBackendOf(req);
          await s.setServerBackend('doubao');
          return http.Response(reply(sent), 200);
        }),
      );
      expect(await analyzer.leftoverIntent(jpeg(), '{}'),
          {'eaten_fraction': 0.5});
      // And a wrong payer for the backend it DID ask for is still refused.
      final drifted = ServerAnalyzer(s,
          normalizer: (b) async => b,
          client: MockClient((_) async => http.Response(reply('claude'), 200)));
      expect(await drifted.leftoverIntent(jpeg(), '{}'), isNull);
    });

    test('overlapping calls each keep their own receipt', () async {
      final s = await serverSettings();
      final photoArrived = Completer<void>();
      final release = Completer<void>();
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async => b,
        client: MockClient((req) async {
          final sent = sentBackendOf(req);
          if (req.url.path == '/api/analyze_photo') {
            photoArrived.complete();
            await release.future;
          }
          return http.Response(
              reply(sent, text: req.url.path == '/api/text_intent'), 200);
        }),
      );
      final photo = analyzer.analyzePhoto(jpeg());
      await photoArrived.future;
      await s.setServerBackend('glm');
      final text = await analyzer.textIntentOutcome('hi');
      expect(text.error, isNull);
      expect(text.json, {'intent': 'chat'});
      release.complete();
      final out = await photo;
      expect(out.error, isNull, reason: 'sent on claude, answered by claude');
      expect(out.isFood, isTrue);
    });

    test('pipeline: the photo is saved, not failed', () async {
      final s = await serverSettings();
      final dao = FakeDao();
      final notes = <PhotoOutcome>[];
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: ServerAnalyzer(s,
              normalizer: (b) async => b,
              client: MockClient((req) async {
                final sent = sentBackendOf(req);
                await s.setServerBackend('glm');
                return http.Response(reply(sent), 200);
              })),
          notify: notes.add);
      final out = await pipeline
          .process(IntakePhoto(jpeg(), 'a1', 'IMG_1.HEIC'));
      expect(out.kind, PhotoOutcomeKind.saved);
      expect(dao.ledger.values, [IngestionStatus.saved]);
      expect(dao.meals, hasLength(1));
      for (final n in notes) {
        expect(n.message, isNot(contains('update the server')));
      }
    });

    // The plan was read again for each attempt, after the decode and after
    // every retry's wait: a plan switched meanwhile got the photo or the
    // typed text, though the consent check had passed for the plan before
    // it — GLM or Doubao, whose consent and mainland-China note the user
    // never saw (review 171, C11). A call keeps the plan it started with,
    // and the plan's model and effort choice follows that plan.
    String busy() => jsonEncode({
          'error': 'claude_unavailable',
          'reason': 'the analyzer is busy with another request',
          'retry': true,
        });
    Map<String, dynamic> bodyOf(http.Request req) =>
        jsonDecode(req.body) as Map<String, dynamic>;

    test('a photo keeps its plan through the decode and a busy retry',
        () async {
      final s = await serverSettings();
      await s.setServerModel('haiku');
      final bodies = <Map<String, dynamic>>[];
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async {
          await s.setServerBackend('doubao'); // during the decode
          return b;
        },
        sleep: (_) => s.setServerBackend('glm'), // during the retry's wait
        client: MockClient((req) async {
          bodies.add(bodyOf(req));
          return bodies.length == 1
              ? http.Response(busy(), 503)
              : http.Response(reply(sentBackendOf(req)), 200);
        }),
      );
      final out = await analyzer.analyzePhoto(jpeg());
      expect([for (final b in bodies) b['backend']], ['claude', 'claude']);
      expect([for (final b in bodies) b['model']], ['haiku', 'haiku']);
      expect(out.isFood, isTrue);
    });

    test('a text intent keeps its plan through the busy wait', () async {
      final s = await serverSettings();
      final sent = <String>[];
      final analyzer = ServerAnalyzer(
        s,
        sleep: (_) => s.setServerBackend('glm'),
        client: MockClient((req) async {
          sent.add(sentBackendOf(req));
          return sent.length < 3
              ? http.Response(busy(), 503)
              : http.Response(reply(sentBackendOf(req), text: true), 200);
        }),
      );
      final out = await analyzer.textIntentOutcome('I had 2 eggs');
      expect(sent, ['claude', 'claude', 'claude']);
      expect(out.json, {'intent': 'chat'});

      // textIntent (the plain reply) is the same call.
      await s.setServerBackend('claude');
      sent.clear();
      expect(await analyzer.textIntent('I had 2 eggs'), {'intent': 'chat'});
      expect(sent, ['claude', 'claude', 'claude']);
    });

    test('a leftover estimate keeps its plan through the decode', () async {
      final s = await serverSettings();
      await s.setServerModel('haiku');
      final bodies = <Map<String, dynamic>>[];
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async {
          await s.setServerBackend('glm');
          return b;
        },
        client: MockClient((req) async {
          bodies.add(bodyOf(req));
          return http.Response(reply(sentBackendOf(req)), 200);
        }),
      );
      expect(await analyzer.leftoverIntent(jpeg(), '{}'),
          {'eaten_fraction': 0.5});
      expect(bodies.single['backend'], 'claude');
      expect(bodies.single['model'], 'haiku');
    });

    test('pipeline: a photo let through for the Claude plan never reaches '
        'the GLM plan picked during its retry wait', () async {
      final s = await serverSettings();
      await s.setAiConsent('server:claude', granted: true);
      final sent = <String>[];
      final dao = FakeDao();
      final out = await PhotoPipeline(
        dao: dao,
        analyzer: ServerAnalyzer(s,
            normalizer: (b) async => b,
            sleep: (_) => s.setServerBackend('glm'),
            client: MockClient((req) async {
              sent.add(sentBackendOf(req));
              return sent.length == 1
                  ? http.Response(busy(), 503)
                  : http.Response(reply(sentBackendOf(req)), 200);
            })),
        sendGate: aiSendGateFor(s),
      ).process(IntakePhoto(jpeg(), 'a1', 'IMG_1.HEIC'));
      expect(s.hasAiConsent('server:glm'), isFalse);
      expect(sent, ['claude', 'claude']);
      expect(out.kind, PhotoOutcomeKind.saved);
      expect(dao.meals, hasLength(1));
    });
  });

  // A letter O typed for a zero in the port ('https://…:5OOO') made Uri.parse
  // throw OUTSIDE _post's try: analyzePhoto broke its never-throws contract
  // and the pipeline burned every automatic photo to 'failed', unannounced
  // (run 7, B2). Now it is user state, like a missing address.
  group('an address that is not a URL', () {
    const badPort = 'https://10.0.0.5:5OOO';

    test('a photo: kept, never sent, never decoded, never a throw', () async {
      final s = await serverSettings(url: badPort);
      var calls = 0, decodes = 0;
      final analyzer = ServerAnalyzer(
        s,
        normalizer: (b) async {
          decodes++;
          return b;
        },
        client: MockClient((_) async {
          calls++;
          return http.Response('{}', 200);
        }),
      );
      final out = await analyzer.analyzePhoto(jpeg());
      expect(out.analysis, isNull);
      expect(out.retryable, isTrue);
      expect(out.error, contains('server address'));
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.noServerKey);
      expect(calls, 0);
      expect(decodes, 0, reason: 'each scan would decode every photo again');
      // Through the multi-provider front door too.
      final multi = MultiProviderAnalyzer(s,
          client: MockClient((_) async => http.Response('{}', 200)));
      expect((await multi.analyzePhoto(jpeg())).retryable, isTrue);
    });

    test('a text intent and the key check say so, never throw', () async {
      final s = await serverSettings(url: 'https://[::1');
      var calls = 0;
      final analyzer = ServerAnalyzer(s,
          normalizer: (b) async => b,
          client: MockClient((_) async {
            calls++;
            return http.Response('{}', 200);
          }));
      final text = await analyzer.textIntentOutcome('lunch 500 kcal');
      expect(text.json, isNull);
      expect(text.error, contains('server address'));
      expect(await analyzer.validateKey('upload-key'),
          contains('not a valid web address'));
      expect((await analyzer.probeKey('upload-key')).message,
          contains('not a valid web address'));
      expect(await analyzer.leftoverIntent(jpeg(), '{}'), isNull);
      expect(calls, 0);
    });

    test('pipeline: automatic photos are released, not burned', () async {
      final s = await serverSettings(url: badPort);
      final dao = FakeDao();
      final notes = <PhotoOutcome>[];
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: ServerAnalyzer(s,
              normalizer: (b) async => b,
              client: MockClient((_) async => http.Response('{}', 200))),
          notify: notes.add);
      for (var i = 0; i < 3; i++) {
        final out = await pipeline.process(IntakePhoto(
            Uint8List.fromList([i, 1, 2]), 'a$i', 'IMG_$i.HEIC'));
        expect(out.retryable, isTrue);
        expect(out.errorKind, AnalysisErrorKind.noServerKey);
      }
      expect(dao.ledger.values, isNot(contains(IngestionStatus.failed)));
      expect(notes, isEmpty);
    });

    test('the user is told the address is wrong, not missing', () async {
      final s = await serverSettings(url: badPort);
      final out = await ServerAnalyzer(s, normalizer: (b) async => b)
          .analyzePhoto(jpeg());
      final o = PhotoOutcome(PhotoOutcomeKind.failed, out.error!,
          retryable: true,
          errorKind: classifyAnalysisError(out.error),
          detail: out.error);
      final zh = AppLocalizationsZh(), en = AppLocalizationsEn();
      expect(outcomeBody(zh, o, deliberate: true), zh.errBadServerAddress);
      expect(outcomeBody(en, o), en.errBadServerAddress);
      // A missing address keeps its own words.
      final unset = await ServerAnalyzer(await serverSettings(url: null),
              normalizer: (b) async => b)
          .analyzePhoto(jpeg());
      final o2 = PhotoOutcome(PhotoOutcomeKind.failed, unset.error!,
          retryable: true,
          errorKind: classifyAnalysisError(unset.error),
          detail: unset.error);
      expect(outcomeBody(zh, o2), zh.errNoServerKey);
    });

    // The app appends /api/… to the address as typed: '…/?' sent every
    // photo to POST /?/api/analyze_photo and '…#top' to POST /, each a 404
    // that burned the photo with a raw English line (settings-2). Such an
    // address is now as unusable as one that does not parse. So is a host
    // no DNS name or IP holds (hunt r4input2-2): the key check dialled
    // 'chop.example.com%E2%80%8B', and each photo failed as a dropped
    // connection, tried again. And a path that holds such a character
    // (its review): POST /%E2%80%8B/api/analyze_photo, a 404 that failed
    // the photo for good.
    for (final url in [
      'https://10.0.0.5/?',
      'https://10.0.0.5?x=1',
      'https://10.0.0.5#top',
      'https://chop.example.com\u200b',
      'https://203.0.113.5\uff1a8443',
      'https://10.0.0.5/\u200b',
    ]) {
      test('"$url": nothing is sent on any path, the photo kept', () async {
        final s = await serverSettings(url: url, allowed: true);
        final seen = <String>[];
        var decodes = 0;
        final analyzer = ServerAnalyzer(s,
            normalizer: (b) async {
              decodes++;
              return b;
            },
            sleep: (_) async {},
            client: MockClient((req) async {
              seen.add('${req.method} ${req.url}');
              return http.Response('<html>404</html>', 404,
                  headers: {'content-type': 'text/html'});
            }));
        final out = await analyzer.analyzePhoto(jpeg());
        expect(out.retryable, isTrue, reason: '${out.error}');
        expect(classifyAnalysisError(out.error), AnalysisErrorKind.noServerKey);
        expect(out.error, contains('not a valid web address'));
        expect(decodes, 0);
        final text = await analyzer.textIntentOutcome('lunch 500 kcal');
        expect(text.error, contains('not a valid web address'));
        expect(await analyzer.validateKey('upload-key'),
            contains('not a valid web address'));
        expect(await analyzer.leftoverIntent(jpeg(), '{}'), isNull);
        expect(decodes, 0, reason: 'a leftover is not decoded for nothing');
        expect(await analyzer.serverLoginState(), 'unreachable');
        expect(await analyzer.serverFeatures(), isNull);
        expect((await analyzer.startClaudeAuth()).url, isNull);
        expect(seen, isEmpty);
      });
    }

    // The address field takes only the server's address now, but one saved
    // before with a path is sent to as typed (nothing that works today
    // stops working), so '…/api' asks POST /api/api/analyze_photo: Flask's
    // HTML 404. The photo stays failed, as before — a retry would upload it
    // again for the same 404, and Retry all recovers it once the address is
    // fixed — but the line names the address in the app's language, not
    // 'Provider request failed: HTTP 404', and says nothing of the key.
    test('a 404 from the server names the server address', () async {
      final s = await serverSettings(url: 'https://10.0.0.5/api');
      final seen = <String>[];
      final analyzer = ServerAnalyzer(s,
          normalizer: (b) async => b,
          sleep: (_) async {},
          client: MockClient((req) async {
            seen.add(req.url.path);
            return http.Response('<html>404 Not Found</html>', 404,
                headers: {'content-type': 'text/html'});
          }));
      final out = await analyzer.analyzePhoto(jpeg());
      expect(seen, ['/api/api/analyze_photo']);
      expect(out.retryable, isFalse,
          reason: 'a retry uploads the photo again for the same 404');
      expect(out.error, contains('server address'));
      expect(out.error, contains('HTTP 404'));
      expect(out.error!.toLowerCase(), isNot(contains('key')));
      final o = PhotoOutcome(PhotoOutcomeKind.failed, out.error!,
          errorKind: classifyAnalysisError(out.error), detail: out.error);
      expect(o.errorKind, AnalysisErrorKind.noServerKey);
      final zh = AppLocalizationsZh(), en = AppLocalizationsEn();
      expect(outcomeBody(zh, o), zh.errBadServerAddress);
      expect(outcomeBody(en, o), en.errBadServerAddress);
      for (final line in [outcomeBody(zh, o), outcomeSnackbar(zh, o)]) {
        expect(line, contains('服务器地址'));
        expect(line, isNot(matches(RegExp('[a-z]{4,}'))), reason: line);
      }
      final text = await analyzer.textIntentOutcome('lunch 500 kcal');
      expect(seen.last, '/api/api/text_intent');
      expect(classifyAnalysisError(text.error), AnalysisErrorKind.noServerKey);
      expect(text.error, contains('not a valid web address'));
      expect(await analyzer.validateKey('upload-key'),
          allOf(contains('server address'), contains('HTTP 404')));
      final probe = await analyzer.probeKey('upload-key');
      expect(probe.message, allOf(contains('server address'), contains('HTTP 404')));
    });
  });

  // Plain http:// (owner decision 2026-11-13: refuse it everywhere). With
  // the https switch on, NOTHING reaches the address on any path: no photo,
  // no meal text, no X-API-Key. Each case counts the requests the client
  // saw. With the switch off the old behaviour holds.
  // Review of PR 74: every call reads the saved address and key as it is
  // built, so a new address saved before its key (the address field saves
  // as the key field is tapped) sent the previous server's key there: the
  // Restaurant group's free check, an automatic photo, Connect Claude.
  // The key now goes only to the host it was saved for; each path says so
  // as user state, and sends nothing.
  group('an upload key saved for another server address', () {
    test('nothing is sent on any path, each says why', () async {
      final s = await serverSettings(url: 'https://a.example', allowed: true);
      await s.setServerBaseUrl('https://b.example');
      final seen = <http.BaseRequest>[];
      var decodes = 0;
      final a = ServerAnalyzer(s,
          normalizer: (b) async {
            decodes++;
            return b;
          },
          client: MockClient((req) async {
            seen.add(req);
            return http.Response(
                jsonEncode({'ok': true, 'url': 'https://claude.ai/oauth/x'}),
                200);
          }));
      final photo = await a.analyzePhoto(jpeg());
      expect(photo.error, kServerKeyOtherHostMessage);
      expect(photo.retryable, isTrue, reason: 'kept for the right key');
      expect(classifyAnalysisError(photo.error), AnalysisErrorKind.noServerKey);
      expect(decodes, 0, reason: 'checked before the decode');
      expect((await a.textIntentOutcome('lunch 500 kcal')).error,
          kServerKeyOtherHostMessage);
      expect(await a.leftoverIntent(jpeg(), '{}'), isNull);
      expect(await a.validateKey('upload-key'), kServerKeyOtherHostMessage);
      expect(await a.serverLoginState(), isNull);
      expect(await a.serverFeatures(), isNull);
      final started = await a.startClaudeAuth();
      expect((started.url, started.error), (null, null));
      expect(await a.completeClaudeAuth('code#state'), isNotNull);
      await expectLater(
          a.client.post(Uri.parse('https://b.example/api/new_endpoint'),
              headers: {'X-API-Key': 'upload-key'}),
          throwsA(isA<http.ClientException>()),
          reason: 'a method added later is refused at the client');
      expect(seen, isEmpty, reason: 'the key went nowhere');

      // This server's own key: the free check goes, with it, to b only.
      await s.setServerApiKey('key-b');
      expect(await a.serverFeatures(), isNotNull);
      expect(seen.single.url.host, 'b.example');
      expect(seen.single.headers['X-API-Key'], 'key-b');
    });

    // Review of 2026-11-20 (PN-1, UPG-1, UX-2): a key 1.7.0 stored as
    // plain text, found by an update with no address naming a host (or by
    // an iPhone reinstall's first launch), has no known server. It is not
    // the upload key: no path builds a request with it, and each says no
    // key is set (not "saved for another server address", which may be
    // false and pointed at a row the page did not show then).
    test('a key saved without its server address: nothing is sent on any '
        'path, each says no key is set; Use this key sends it to that '
        'address alone', () async {
      SharedPreferences.setMockInitialValues({
        'settings.provider': 'server',
        'settings.server_backend': 'claude',
        'settings.server_base_url': '',
        'settings.ai_consent_routes': <String>['server:claude'],
      });
      final keys = MemoryKeyStore()..data['server_api_key'] = 'upload-key';
      final s = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: keys);
      await s.setServerBaseUrl('https://b.example');
      expect(s.serverKeyHostUnknown, isTrue);
      final seen = <http.BaseRequest>[];
      final client = MockClient((req) async {
        seen.add(req);
        return http.Response(
            jsonEncode({'ok': true, 'url': 'https://claude.ai/oauth/x'}), 200);
      });
      final a =
          ServerAnalyzer(s, normalizer: (b) async => b, client: client);
      // What the app's analyzer says (MultiProviderAnalyzer).
      final photo =
          await MultiProviderAnalyzer(s, client: client).analyzePhoto(jpeg());
      expect(photo.retryable, isTrue, reason: 'kept');
      expect(classifyAnalysisError(photo.error), AnalysisErrorKind.noServerKey);
      expect(isServerKeyOtherHostMessage(photo.error), isFalse);
      final o = PhotoOutcome(PhotoOutcomeKind.failed, photo.error!,
          retryable: true,
          errorKind: classifyAnalysisError(photo.error),
          detail: photo.error);
      final zh = AppLocalizationsZh(), en = AppLocalizationsEn();
      expect(outcomeBody(en, o), en.errNoServerKey);
      expect(outcomeBody(zh, o, deliberate: true), zh.errNoServerKey);
      // Every server path, called straight.
      expect((await a.analyzePhoto(jpeg())).error, isNotNull);
      expect(
          isServerKeyOtherHostMessage(
              (await a.textIntentOutcome('lunch 500 kcal')).error),
          isFalse);
      expect(await a.leftoverIntent(jpeg(), '{}'), isNull);
      expect(await a.validateKey(s.serverApiKey ?? ''),
          'Enter your server upload key.');
      expect(await a.serverLoginState(), isNull);
      expect(await a.serverFeatures(), isNull);
      expect((await a.startClaudeAuth()).url, isNull);
      await expectLater(
          a.client.post(Uri.parse('https://b.example/api/new_endpoint'),
              headers: {'X-API-Key': 'upload-key'}),
          throwsA(isA<http.ClientException>()),
          reason: 'refused at the client too');
      expect(seen, isEmpty, reason: 'the key went nowhere');

      await s.bindServerKeyToAddress();
      expect(await a.serverFeatures(), isNotNull);
      expect(seen.single.url.host, 'b.example');
      expect(seen.single.headers['X-API-Key'], 'upload-key');
    });

    test('the same server at a new address: the saved key, bound to it, '
        'goes there', () async {
      final s = await serverSettings(url: 'https://a.example', allowed: true);
      await s.setServerBaseUrl('https://203.0.113.5');
      final seen = <http.BaseRequest>[];
      final a = ServerAnalyzer(s, client: MockClient((req) async {
        seen.add(req);
        return http.Response(jsonEncode({'ok': true}), 200);
      }));
      expect(await a.serverFeatures(), isNull);
      await s.bindServerKeyToAddress();
      expect(await a.serverFeatures(), isNotNull);
      expect(seen.single.url.host, '203.0.113.5');
      expect(seen.single.headers['X-API-Key'], 'upload-key');
    });
  });

  group('a plain http:// server address', () {
    // Each case sets the switch itself, so flipping kRequireHttpsServer
    // changes no result here (server_transport_test pins the value).
    setUp(() => debugRequireHttpsServerOverride = true);
    tearDown(() => debugRequireHttpsServerOverride = null);

    Future<(ServerAnalyzer, List<http.BaseRequest>, List<int>)> analyzerAt(
        String url) async {
      // Allowed: what holds the requests back here is the address alone.
      final s = await serverSettings(url: url, allowed: true);
      final seen = <http.BaseRequest>[];
      final decodes = <int>[];
      final analyzer = ServerAnalyzer(s,
          normalizer: (b) async {
            decodes.add(b.length);
            return b;
          },
          sleep: (_) async {},
          client: MockClient((req) async {
            seen.add(req);
            return http.Response(
                jsonEncode({
                  'ok': true,
                  'analysis': {'is_food': true, 'total_calories': 500},
                  'result': {'ok': true},
                  'analyzed_by': 'claude',
                  'url': 'https://claude.ai/oauth/authorize?x=1',
                  'claude_login': 'token',
                  'backends': {'claude': 'enabled'},
                  'leftover': {'items': []},
                }),
                200);
          }));
      return (analyzer, seen, decodes);
    }

    for (final url in [
      'http://10.0.0.5',
      'HTTP://h.example:5000',
      'h.example',
    ]) {
      test('switch on: "$url" gets nothing on any path', () async {
        final (a, seen, decodes) = await analyzerAt(url);
        final photo = await a.analyzePhoto(jpeg());
        expect(photo.analysis, isNull);
        expect(photo.error, kServerNeedsHttpsMessage);
        expect(photo.retryable, isTrue,
            reason: 'user state: the photo is kept for an https address');
        expect(classifyAnalysisError(photo.error),
            AnalysisErrorKind.noServerKey);
        expect(decodes, isEmpty, reason: 'checked before the decode');
        final text = await a.textIntentOutcome('lunch 500 kcal');
        expect(text.json, isNull);
        expect(text.error, kServerNeedsHttpsMessage);
        expect(await a.leftoverIntent(jpeg(), '{}'), isNull);
        expect(await a.validateKey('upload-key'), kServerNeedsHttpsMessage);
        final probe = await a.probeKey('upload-key');
        expect(probe.result, KeyProbeResult.rejected);
        expect(probe.message, kServerNeedsHttpsMessage);
        expect(await a.serverLoginState(), isNull);
        expect(await a.serverFeatures(), isNull);
        final started = await a.startClaudeAuth();
        expect(started.url, isNull);
        expect(started.error, kServerNeedsHttpsMessage);
        expect(await a.completeClaudeAuth('code#state'),
            kServerNeedsHttpsMessage);
        expect(seen, isEmpty, reason: 'not one request, so no upload key');
        // And through the multi-provider front door.
        final multi = MultiProviderAnalyzer(a.settings,
            client: MockClient((req) async {
          seen.add(req);
          return http.Response('{}', 200);
        }));
        expect((await multi.analyzePhoto(jpeg())).error,
            kServerNeedsHttpsMessage);
        expect(seen, isEmpty);
      });
    }

    test('switch on: https:// is sent as always', () async {
      final (a, seen, _) = await analyzerAt('https://10.0.0.5');
      expect((await a.analyzePhoto(jpeg())).analysis, isNotNull);
      expect(seen.single.url.toString(), 'https://10.0.0.5/api/analyze_photo');
      expect(seen.single.headers['X-API-Key'], 'upload-key');
    });

    test('switch on: a debug build (tests) keeps http:// to this device',
        () async {
      final (a, seen, _) = await analyzerAt('http://127.0.0.1:5000');
      expect((await a.analyzePhoto(jpeg())).analysis, isNotNull);
      expect(seen.single.url.toString(),
          'http://127.0.0.1:5000/api/analyze_photo');
    });

    test('switch on: the refusal reads as its own line in both languages',
        () async {
      final (a, _, _) = await analyzerAt('http://10.0.0.5');
      final out = await a.analyzePhoto(jpeg());
      final o = PhotoOutcome(PhotoOutcomeKind.failed, out.error!,
          retryable: true,
          errorKind: classifyAnalysisError(out.error),
          detail: out.error);
      final zh = AppLocalizationsZh(), en = AppLocalizationsEn();
      expect(outcomeBody(en, o), en.errServerNeedsHttps);
      expect(outcomeBody(zh, o, deliberate: true), zh.errServerNeedsHttps);
      expect(retryReason(zh, o), zh.reasonServerNeedsHttps);
    });

    test('switch off: http:// is sent, upload key and all', () async {
      debugRequireHttpsServerOverride = false;
      final (a, seen, _) = await analyzerAt('http://10.0.0.5');
      expect((await a.analyzePhoto(jpeg())).analysis, isNotNull);
      expect(await a.validateKey('upload-key'), isNull);
      expect(seen.map((r) => r.url.toString()), [
        'http://10.0.0.5/api/analyze_photo',
        'http://10.0.0.5/api/auth_check',
      ]);
      expect(seen.first.headers['X-API-Key'], 'upload-key');
    });
  });

  // Hunt r2setup-2: a port no socket can use ('…:65536', a digit too many;
  // or one past any integer, which made Uri.port throw) was sent to:
  // dart:io threw 'Invalid port' at the connect, and every photo was tried
  // three times with 15 s of waits under a "network" line, at every scan.
  // It is an address no request can be built on now: the address line,
  // the photo kept, nothing decoded, nothing sent, no wait.
  group('a port no socket can use', () {
    for (final url in [
      'https://h.example:65536',
      'https://h.example:99999999999999999999',
    ]) {
      test('"$url": the address line on every path, nothing sent or '
          'decoded, no wait', () async {
        final s = await serverSettings(url: url, allowed: true);
        final seen = <http.BaseRequest>[];
        final sleeps = <Duration>[];
        var decodes = 0;
        final a = ServerAnalyzer(s,
            normalizer: (b) async {
              decodes++;
              return b;
            },
            sleep: (d) async => sleeps.add(d),
            client: MockClient((req) async {
              seen.add(req);
              return http.Response('{}', 200);
            }));
        final photo = await a.analyzePhoto(jpeg());
        expect(photo.analysis, isNull);
        expect(photo.retryable, isTrue, reason: 'kept for a fixed address');
        expect(isBadServerAddress(photo.error!), isTrue, reason: photo.error);
        expect(classifyAnalysisError(photo.error),
            AnalysisErrorKind.noServerKey);
        final text = await a.textIntentOutcome('lunch 500 kcal');
        expect(isBadServerAddress(text.error!), isTrue, reason: text.error);
        expect(await a.leftoverIntent(jpeg(), '{}'), isNull);
        expect(isBadServerAddress(await a.validateKey('upload-key') ?? ''),
            isTrue);
        expect((await a.probeKey('upload-key')).result,
            KeyProbeResult.rejected);
        expect(isBadServerAddress((await a.startClaudeAuth()).error ?? ''),
            isTrue);
        expect(isBadServerAddress(await a.completeClaudeAuth('c#s') ?? ''),
            isTrue);
        expect(await a.serverLoginState(), 'unreachable');
        expect(await a.serverFeatures(), isNull);
        expect(seen, isEmpty);
        expect(sleeps, isEmpty, reason: 'no wait in place');
        expect(decodes, 0, reason: 'checked before the decode');
        // The automatic scan pauses for it, as for any such address.
        expect(s.autoAnalysisBadAddress, isTrue);
      });
    }
  });

  // Hunt r2setup-2: an upload key with a character no HTTP header carries
  // (a zero-width space picked up by a copy, an accented letter, a control
  // character), saved by the key field or by a setup link before the link
  // refused it. dart:io refused the header before anything left the phone,
  // and the analyzer took that for a dropped connection: three tries and
  // 15 s of waits per photo at every scan, under a "network" line that
  // pointed away from the key. Nothing is built with such a key now; each
  // path says it is the key, and the photo is kept for a key copied again.
  group('an upload key no request can carry', () {
    const zeroWidth = 'k1234567890abc\u200bdef';

    test('nothing is sent on any path, each says it is the key', () async {
      final s = await serverSettings(key: zeroWidth, allowed: true);
      expect(s.serverApiKey, zeroWidth, reason: 'saved as it was copied');
      final seen = <http.BaseRequest>[];
      final sleeps = <Duration>[];
      var decodes = 0;
      final a = ServerAnalyzer(s,
          normalizer: (b) async {
            decodes++;
            return b;
          },
          sleep: (d) async => sleeps.add(d),
          client: MockClient((req) async {
            seen.add(req);
            return http.Response(
                jsonEncode({'ok': true, 'url': 'https://claude.ai/oauth/x'}),
                200);
          }));
      final photo = await a.analyzePhoto(jpeg());
      expect(photo.error, kServerKeyUnsendableMessage);
      expect(photo.retryable, isTrue, reason: 'kept for the key copied again');
      expect(classifyAnalysisError(photo.error),
          AnalysisErrorKind.noServerKey);
      expect(decodes, 0, reason: 'checked before the decode');
      expect((await a.textIntentOutcome('lunch 500 kcal')).error,
          kServerKeyUnsendableMessage);
      expect(await a.leftoverIntent(jpeg(), '{}'), isNull);
      expect(await a.validateKey(zeroWidth), kServerKeyUnsendableMessage);
      final probe = await a.probeKey(zeroWidth);
      expect(probe.result, KeyProbeResult.rejected,
          reason: 'Test AI provider says to copy the key again');
      expect(probe.message, kServerKeyUnsendableMessage);
      expect(await a.serverLoginState(), 'rejected');
      expect(await a.serverFeatures(), isNull);
      expect((await a.startClaudeAuth()).error, kServerKeyUnsendableMessage);
      expect(await a.completeClaudeAuth('code#state'),
          kServerKeyUnsendableMessage);
      expect(seen, isEmpty, reason: 'not one request was built with it');
      expect(sleeps, isEmpty, reason: 'no wait in place');
      // Through the multi-provider front door too.
      final multi = MultiProviderAnalyzer(s,
          client: MockClient((req) async {
        seen.add(req);
        return http.Response('{}', 200);
      }));
      expect((await multi.analyzePhoto(jpeg())).error,
          kServerKeyUnsendableMessage);
      expect(seen, isEmpty);

      // The same key copied again, clean: sent as always.
      await s.setServerApiKey('k1234567890abcdef');
      expect(await a.serverFeatures(), isNotNull);
      expect(seen.single.headers['X-API-Key'], 'k1234567890abcdef');
    });

    test('the user is told to copy the key again, in the app language',
        () async {
      final s = await serverSettings(key: zeroWidth);
      final out = await ServerAnalyzer(s,
              normalizer: (b) async => b,
              sleep: (_) async {},
              client: MockClient((_) async => http.Response('{}', 200)))
          .analyzePhoto(jpeg());
      final o = PhotoOutcome(PhotoOutcomeKind.failed, out.error!,
          retryable: true,
          errorKind: classifyAnalysisError(out.error),
          detail: out.error);
      final zh = AppLocalizationsZh(), en = AppLocalizationsEn();
      expect(outcomeBody(en, o), en.errServerKeyUnsendable);
      expect(outcomeBody(zh, o, deliberate: true), zh.errServerKeyUnsendable);
      expect(retryReason(zh, o), zh.reasonServerKeyUnsendable);
      expect(retryReason(en, o), en.reasonServerKeyUnsendable);
      // A shared photo: fix it, then share again (as for the address).
      expect(isUnusableServerAddress(o.message), isTrue);
    });

    for (final (locale, l) in [
      ('en', AppLocalizationsEn() as AppLocalizations),
      ('zh', AppLocalizationsZh() as AppLocalizations),
    ]) {
      test('Test AI provider ($locale): the key is not accepted, copy it '
          'again; the key goes nowhere', () async {
        final s = await serverSettings(key: zeroWidth, allowed: true);
        final sent = <http.BaseRequest>[];
        final client = MockClient((req) async {
          sent.add(req);
          return http.Response('', 200);
        });
        final results = await ProviderDiagnostics(
          settings: createSettingsStore(s),
          analyzer: ServerAnalyzer(s,
              client: client,
              normalizer: (b) async => b,
              sleep: (_) async {}),
          l10n: l,
          client: client,
        ).run().toList();
        final auth = results.last;
        expect(auth.stage, l.diagStageAuth);
        expect(auth.status, DiagStatus.fail);
        expect(auth.summary, l.diagKeyRejected);
        expect(auth.fix, l.diagFixRecopyKey);
        expect(sent.where((r) => r.headers.keys
                .any((k) => k.toLowerCase() == 'x-api-key')),
            isEmpty);
      });
    }
  });
}

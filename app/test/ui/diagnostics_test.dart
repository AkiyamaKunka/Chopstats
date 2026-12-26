// The staged provider checks behind the "Test AI provider" page. Each
// stage maps a distinct failure class from the provider feedback matrix;
// these tests prove each class lands in the right stage with an
// actionable fix — the page exists because a refused backend spent an
// hour looking like "the API is broken" (2026-07-31).
import 'dart:io' show HandshakeException, OSError;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:calorie_tracker/core/cjk_spacing.dart';
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/assist/assist_local_state.dart'
    show AssistDecisionEntry;
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/glasses_check.dart';
import 'package:calorie_tracker/services/photo/photo_changes.dart';
import 'package:calorie_tracker/ui/diagnostics.dart';
import 'package:calorie_tracker/ui/outcome_text.dart' show dayTimeLabel;
import 'package:calorie_tracker/ui/provider_names.dart';
import 'package:calorie_tracker/ui/restaurant_assist_controls.dart'
    show RestaurantLookupsDiagnostics;
import 'package:calorie_tracker/ui/screens/diagnostics_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/background_scan_page.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart' show AppColors;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/app_theme_harness.dart' show pumpApp;
import 'fakes.dart';

Uint8List _img() => Uint8List.fromList(List.filled(32, 9));

/// WCAG contrast ratio of [a] on [b].
double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

ProviderDiagnostics _diag({
  FakeSettings? settings,
  FakeAnalyzer? analyzer,
  http.Client? client,
  AppLocalizations? l10n,
}) =>
    ProviderDiagnostics(
      settings: settings ?? FakeSettings(),
      analyzer: analyzer ?? _okAnalyzer(),
      // English l10n keeps every existing stage/summary assertion below
      // byte-identical to the strings this page shipped with.
      l10n: l10n ?? AppLocalizationsEn(),
      client: client ?? MockClient((_) async => http.Response('ok', 404)),
      testImage: _img,
    );

FakeAnalyzer _okAnalyzer() => FakeAnalyzer()
  ..nextTextIntent = {'ok': true}
  ..nextPhotoOutcome = const AnalysisOutcome(
      analysis: {'is_food': false, 'reason': 'a test disc'},
      isFood: false,
      wall: Duration.zero);

void main() {
  test('all six stages pass on a healthy setup', () async {
    final results = await _diag().run().toList();
    expect(results, hasLength(6));
    expect(results.map((r) => r.status).toSet(), {DiagStatus.pass});
    expect(results.first.stage, 'Configuration');
    expect(results.last.stage, 'Quota');
  });

  test('missing key stops at Configuration with a fix', () async {
    final results =
        await _diag(settings: FakeSettings(apiKey: '')).run().toList();
    expect(results, hasLength(1));
    expect(results.single.status, DiagStatus.fail);
    expect(results.single.fix, contains('Settings'));
  });

  test('server provider without an address stops at Configuration',
      () async {
    final settings = FakeSettings(apiKey: 'k')..provider = 'server';
    final results = await _diag(settings: settings).run().toList();
    expect(results.single.summary, contains('server address'));
  });

  test('unreachable intl endpoint gives the reachability fix, and stops',
      () async {
    final results = await _diag(
      client: MockClient((_) async => throw Exception('network is down')),
    ).run().toList();
    expect(results, hasLength(2));
    expect(results.last.stage, 'Endpoint reachability');
    expect(results.last.status, DiagStatus.fail);
    // English is neutral (owner decision R-F11, 2026-10-29); the Chinese
    // fix keeps the VPN hint — gemini is unreachable from mainland China
    // without one.
    expect(results.last.fix, AppLocalizationsEn().diagFixVpn);
    expect(results.last.fix, isNot(contains('VPN')));
    expect(AppLocalizationsZh().diagFixVpn, contains('VPN'));
  });

  // Owner decision 2026-11-13: a server address that is not https:// is
  // sent nothing, so the test page stops at Configuration and contacts
  // nothing — not even the reachability probe — and says how to fix it.
  for (final locale in ['en', 'zh']) {
    test('a plain http:// server stops at Configuration, contacting '
        'nothing ($locale)', () async {
      debugRequireHttpsServerOverride = true;
      addTearDown(() => debugRequireHttpsServerOverride = null);
      final l = locale == 'zh' ? AppLocalizationsZh() : AppLocalizationsEn();
      final settings = FakeSettings()
        ..provider = 'server'
        ..apiKey = 'k'
        ..serverBaseUrl = 'http://h.test';
      var contacted = 0;
      final analyzer = _okAnalyzer()
        ..onProbeKey = (_) async {
          contacted++;
          return const KeyProbe(KeyProbeResult.ok);
        };
      final results = await _diag(
              settings: settings,
              analyzer: analyzer,
              l10n: l,
              client: MockClient((_) async {
                contacted++;
                return http.Response('ok', 404);
              }))
          .run()
          .toList();
      expect(results, hasLength(1));
      expect(results.single.stage, l.diagStageConfiguration);
      expect(results.single.status, DiagStatus.fail);
      expect(results.single.summary, l.diagServerNeedsHttps);
      expect(results.single.fix, l.diagFixServerHttps);
      expect(contacted, 0);
    });

    // Review of PR 74: the upload key goes only to the host it was saved
    // for, so the key check would only have called it rejected.
    test('an upload key saved for another address stops at Configuration, '
        'contacting nothing ($locale)', () async {
      final l = locale == 'zh' ? AppLocalizationsZh() : AppLocalizationsEn();
      final settings = FakeSettings()
        ..provider = 'server'
        ..apiKey = 'k'
        ..serverBaseUrl = 'https://new.example'
        ..keySavedFor = 'old.example';
      var contacted = 0;
      final analyzer = _okAnalyzer()
        ..onProbeKey = (_) async {
          contacted++;
          return const KeyProbe(KeyProbeResult.ok);
        };
      final results = await _diag(
              settings: settings,
              analyzer: analyzer,
              l10n: l,
              client: MockClient((_) async {
                contacted++;
                return http.Response('ok', 404);
              }))
          .run()
          .toList();
      expect(results, hasLength(1));
      expect(results.single.stage, l.diagStageConfiguration);
      expect(results.single.status, DiagStatus.fail);
      expect(results.single.summary, l.diagServerKeyOtherHost);
      expect(results.single.fix, l.diagFixServerKeyOtherHost);
      expect(contacted, 0);
      // The key its own again: checked as before.
      settings.keySavedFor = null;
      final ok = await _diag(settings: settings, analyzer: _okAnalyzer(), l10n: l)
          .run()
          .toList();
      expect(ok.first.status, DiagStatus.pass);
    });
  }

  test('a plain http:// server with the https switch off is checked as '
      'before', () async {
    debugRequireHttpsServerOverride = false;
    addTearDown(() => debugRequireHttpsServerOverride = null);
    final settings = FakeSettings()
      ..provider = 'server'
      ..apiKey = 'k'
      ..serverBaseUrl = 'http://h.test';
    final probed = <Uri>[];
    final results = await _diag(
            settings: settings,
            client: MockClient((req) async {
              probed.add(req.url);
              return http.Response('ok', 404);
            }))
        .run()
        .toList();
    expect(results.first.status, DiagStatus.pass);
    expect(probed, [Uri.parse('http://h.test')]);
  });

  // Android review 2026-11-19 (R13): the reachability probe went around
  // the https-only client in front of the server
  // (services/server_http_client.dart) and followed a 3xx, so a server, or
  // a proxy or sign-in gateway in front of it, that redirected to an
  // http:// address or another host had a request sent there, and the
  // stage passed on that other address's answer. A 3xx is now the answer
  // itself: the address answered, and the probe goes no further.
  // diagnostics_redirect_test.dart runs this on real sockets.
  for (final (provider, address) in const [
    ('server', 'https://h.test'),
    ('openai', 'https://api.openai.com/'),
  ]) {
    test('the $provider probe follows no redirect: a 302 is the answer',
        () async {
      final settings = FakeSettings()
        ..provider = provider
        ..apiKey = 'k'
        ..serverBaseUrl = provider == 'server' ? address : '';
      final probed = <http.BaseRequest>[];
      final results = await _diag(
              settings: settings,
              client: MockClient((req) async {
                probed.add(req);
                return http.Response('', 302,
                    headers: {'location': 'http://203.0.113.5:5000/'});
              }))
          .run()
          .toList();
      expect(probed.map((r) => r.url), [Uri.parse(address)]);
      expect(probed.single.followRedirects, isFalse);
      expect(results[1].stage, 'Endpoint reachability');
      expect(results[1].status, DiagStatus.pass);
      expect(results, hasLength(6));
    });
  }

  // Review of the settings lane: the probe goes through the https-only
  // client for a provider's own address too, and that client names a
  // certificate that fails verification. For OpenAI, with the phone's date
  // wrong, the detail read "Your server's https certificate … Check the
  // server's https setup": the user has no server. It names the host.
  test('a provider\'s certificate failure is not called the server\'s',
      () async {
    final results = await _diag(
      settings: FakeSettings()
        ..provider = 'openai'
        ..apiKey = 'k',
      client: MockClient((_) async => throw const HandshakeException(
          'Handshake error in client',
          OSError('\n\tCERTIFICATE_VERIFY_FAILED: certificate is not yet '
              'valid(handshake.cc:393)'))),
    ).run().toList();
    final endpoint = results.last;
    expect(endpoint.stage, 'Endpoint reachability');
    expect(endpoint.status, DiagStatus.fail);
    expect(endpoint.detail, contains('api.openai.com'));
    expect(endpoint.detail, contains('certificate is not yet valid'));
    expect(endpoint.detail!.toLowerCase(), isNot(contains('your server')));
    expect(endpoint.detail!.toLowerCase(), isNot(contains("server's")));
  });

  // settings-5: the own server's certificate failed verification (a
  // renewal that failed, the server's own local CA, the phone's date). The
  // page said "Could not reach your server at all." with "Check the server
  // address, that the server is running, and your network": the server had
  // answered with its certificate, and the address was right. It now names
  // the certificate and where it is fixed, and still stops there.
  for (final (locale, l) in [
    ('en', AppLocalizationsEn() as AppLocalizations),
    ('zh', AppLocalizationsZh() as AppLocalizations),
  ]) {
    test("the own server's certificate failure names the certificate and "
        'its fix ($locale)', () async {
      var probes = 0;
      final analyzer = _okAnalyzer()
        ..onProbeKey = (_) async => fail('no key check after the handshake '
            'failed');
      final results = await _diag(
        settings: FakeSettings()
          ..provider = 'server'
          ..apiKey = 'k'
          ..serverBaseUrl = 'https://203.0.113.7',
        analyzer: analyzer,
        l10n: l,
        client: MockClient((_) async {
          probes++;
          throw const HandshakeException(
              'Handshake error in client',
              OSError('\n\tCERTIFICATE_VERIFY_FAILED: certificate has '
                  'expired(handshake.cc:393)'));
        }),
      ).run().toList();
      expect(probes, 1);
      final endpoint = results.last;
      expect(endpoint.stage, l.diagStageEndpoint);
      expect(endpoint.status, DiagStatus.fail);
      expect(endpoint.summary, l.diagServerCertificate);
      expect(endpoint.fix, l.diagFixServerCertificate);
      expect(endpoint.detail, contains('certificate has expired'));
      expect(endpoint.detail, contains('203.0.113.7'));
    });

    // Its twin (review of this lane): an https:// address where what
    // answers does not speak https at all (Flask's http port, :5000, or a
    // Wi-Fi sign-in page). The page said "Could not reach your server at
    // all." with "check that the server is running, and your network",
    // while a photo at the same moment said errServerNotHttps. It now says
    // what the photo line says, with the fix at the port or the Wi-Fi.
    test('an own server that answers without https says so, with its fix '
        '($locale)', () async {
      var probes = 0;
      final analyzer = _okAnalyzer()
        ..onProbeKey = (_) async => fail('no key check after the handshake '
            'failed');
      final results = await _diag(
        settings: FakeSettings()
          ..provider = 'server'
          ..apiKey = 'k'
          ..serverBaseUrl = 'https://203.0.113.7:5000',
        analyzer: analyzer,
        l10n: l,
        client: MockClient((_) async {
          probes++;
          throw const HandshakeException(
              'Handshake error in client',
              OSError('\n\tWRONG_VERSION_NUMBER(tls_record.cc:242)'));
        }),
      ).run().toList();
      expect(probes, 1);
      final endpoint = results.last;
      expect(endpoint.stage, l.diagStageEndpoint);
      expect(endpoint.status, DiagStatus.fail);
      expect(endpoint.summary, l.diagServerNotHttps);
      expect(endpoint.fix, l.diagFixServerNotHttps);
      expect(endpoint.summary,
          isNot(l.diagEndpointUnreachable(l.diagTargetYourServer)));
      expect(endpoint.fix, isNot(l.diagFixServerUnreachable));
      expect(endpoint.detail, contains('WRONG_VERSION_NUMBER'));
      expect(endpoint.detail, contains('203.0.113.7'));
    });

    // Control: a provider's address answered without https (a Wi-Fi
    // sign-in page, likelier there) keeps the "could not reach" line and
    // the network fix; the user has no server or port to check.
    test("a provider's answer without https keeps its lines ($locale)",
        () async {
      final results = await _diag(
        settings: FakeSettings()
          ..provider = 'qwen'
          ..apiKey = 'k',
        l10n: l,
        client: MockClient((_) async => throw const HandshakeException(
            'Handshake error in client',
            OSError('\n\tWRONG_VERSION_NUMBER(tls_record.cc:242)'))),
      ).run().toList();
      final endpoint = results.last;
      expect(endpoint.stage, l.diagStageEndpoint);
      expect(endpoint.status, DiagStatus.fail);
      expect(endpoint.summary,
          l.diagEndpointUnreachable(providerLabel('qwen')));
      expect(endpoint.fix, l.diagFixNetwork);
      expect(endpoint.detail, contains('dashscope.aliyuncs.com'));
    });

    // Control: a server nothing answers for keeps the lines it had.
    test('an own server that cannot be reached keeps its lines ($locale)',
        () async {
      final results = await _diag(
        settings: FakeSettings()
          ..provider = 'server'
          ..apiKey = 'k'
          ..serverBaseUrl = 'https://203.0.113.7',
        l10n: l,
        client: MockClient(
            (_) async => throw http.ClientException('Connection refused')),
      ).run().toList();
      final endpoint = results.last;
      expect(endpoint.stage, l.diagStageEndpoint);
      expect(endpoint.status, DiagStatus.fail);
      expect(endpoint.summary,
          joinCjkSpaces(l.diagEndpointUnreachable(l.diagTargetYourServer)));
      expect(endpoint.fix, l.diagFixServerUnreachable);
    });
  }

  test("the Chinese endpoint lines: a space beside a Latin name, none "
      'inside Chinese', () async {
    final zh = AppLocalizationsZh();
    Future<String> line(FakeSettings settings, {required bool answers}) async {
      final results = await _diag(
        settings: settings,
        l10n: zh,
        client: MockClient((_) async => answers
            ? http.Response('ok', 404)
            : throw http.ClientException('Connection refused')),
      ).run().toList();
      return results
          .singleWhere((r) => r.stage == zh.diagStageEndpoint)
          .summary;
    }

    FakeSettings server() => FakeSettings()
      ..provider = 'server'
      ..apiKey = 'k'
      ..serverBaseUrl = 'https://203.0.113.7';
    expect(await line(FakeSettings(), answers: true), 'Gemini 的接口有响应。');
    expect(await line(FakeSettings(), answers: false), '完全连不上 Gemini。');
    expect(await line(server(), answers: true), '服务器的接口有响应。');
    expect(await line(server(), answers: false), '完全连不上你的服务器。');
  });

  test('a passing key probe tells the store the credentials work — the '
      'automatic-scan pause lifts without a key edit', () async {
    // Review 2026-10-12: the owner who fixed the account at the provider's
    // console and pressed 测试当前服务 still waited a day for the scan.
    final settings = FakeSettings();
    await _diag(settings: settings).run().toList();
    // Probe OK (a generation call for a direct provider), then the photo
    // round-trip.
    expect(settings.credentialsProvenCalls, [true, true]);

    // The server's probe is its auth check — no generation endpoint — so
    // that alone must not lift a region pause; its photo round-trip may.
    final server = FakeSettings()
      ..provider = 'server'
      ..apiKey = 'k'
      ..serverBaseUrl = 'https://h.test';
    await _diag(settings: server).run().toList();
    expect(server.credentialsProvenCalls, [false, true]);

    // A rejected probe proves nothing.
    final refused = FakeSettings();
    await _diag(
            settings: refused,
            analyzer: _okAnalyzer()
              ..onValidateKey = (_) async => 'The provider rejected the key.')
        .run()
        .toList();
    expect(refused.credentialsProvenCalls, isEmpty);
  });

  test('rejected key stops at Authentication; out-of-credit only WARNS '
      'and continues', () async {
    final rejected = _okAnalyzer()
      ..onValidateKey = (_) async => 'The provider rejected the API key.';
    var results = await _diag(analyzer: rejected).run().toList();
    expect(results.last.stage, 'Authentication');
    expect(results.last.status, DiagStatus.fail);

    // probeKey, NOT validateKey: validateKey ACCEPTS a quota-class reply
    // (the key did authenticate), so an empty account is invisible to it —
    // this stage used to pin a string no production analyzer could ever
    // return, i.e. a fake-only contract (review 2026-07-31).
    final broke = _okAnalyzer()
      ..onProbeKey = (_) async => const KeyProbe(KeyProbeResult.outOfCredit,
          message: 'Provider balance or credits exhausted.');
    results = await _diag(analyzer: broke).run().toList();
    final auth = results.firstWhere((r) => r.stage == 'Authentication');
    expect(auth.status, DiagStatus.warn);
    expect(auth.summary, contains('cannot pay'));
    expect(auth.fix, contains('free tier'));
    expect(results, hasLength(6),
        reason: 'out-of-credit is a warning, not a dead stop — the later '
            'stages still tell the user what else works');
  });

  // The daily quota of Gemini's free tier reaches the key check as
  // outOfCredit, since no balance can run out there. The page told the user
  // to add credit, showed the analyzer's English line with a raw time on
  // the Chinese page too, and said to run the photo again in a minute.
  for (final (locale, l) in <(String, AppLocalizations)>[
    ('en', AppLocalizationsEn()),
    ('zh', AppLocalizationsZh()),
  ]) {
    test("a used-up daily quota is named as one, with the quota's fix "
        '($locale)', () async {
      const paused = 'Gemini daily free-tier quota exhausted — analysis '
          'paused until 2026-12-21T02:00:00.000 (~11h 59m left). Photos are '
          'kept as failed and can be retried later.';
      for (final watching in [true, false]) {
        final results = await _diag(
          settings: FakeSettings(watcherEnabled: watching)
            ..isQuotaPaused = true,
          analyzer: FakeAnalyzer()
            ..onProbeKey = ((_) async => const KeyProbe(
                KeyProbeResult.outOfCredit,
                message: paused))
            ..nextPhotoOutcome = const AnalysisOutcome(
                error: paused, retryable: true, wall: Duration.zero),
          l10n: l,
        ).run().toList();
        DiagResult row(String stage) =>
            results.singleWhere((r) => r.stage == stage);
        final fix = watching ? l.diagFixQuota : l.diagFixQuotaPlay;

        final auth = row(l.diagStageAuth);
        expect(auth.status, DiagStatus.warn);
        expect(auth.summary, l.diagDailyQuotaUsed);
        expect(auth.detail, isNull, reason: 'the summary says all of it');
        expect(auth.fix, fix);

        final photo = row(l.diagStagePhoto);
        expect(photo.status, DiagStatus.fail);
        expect(photo.summary, l.diagPhotoTempFail);
        expect(photo.detail, l.diagQuotaPaused);
        expect(photo.fix, fix);
      }
    });

    for (final (why, fix) in [
      ('(API 401); connect Claude again from the app', l.errServerSignInText),
      (
        '(API 403): its plan has ended or a payment is past due; renew it '
            'at claude.ai',
        l.errServerPlanEnded
      ),
    ]) {
      test("the own server's refused Claude sign-in is no temporary problem "
          '($why, $locale)', () async {
        final results = await _diag(
          settings: FakeSettings(watcherEnabled: true),
          analyzer: FakeAnalyzer()
            ..nextPhotoOutcome = AnalysisOutcome(
                error: "The server cannot analyze right now: the server's "
                    'Claude sign-in was refused $why.',
                retryable: true,
                wall: Duration.zero),
          l10n: l,
        ).run().toList();
        final photo =
            results.singleWhere((r) => r.stage == l.diagStagePhoto);
        expect(photo.status, DiagStatus.fail);
        expect(photo.summary, l.diagPhotoPermFail);
        expect(photo.fix, fix);
      });
    }

    for (final whose in ['plan', 'model']) {
      test("the own server's used-up $whose is said with the phone's time "
          '($locale)', () async {
        final at = DateTime.now().add(const Duration(days: 3));
        final results = await _diag(
          settings: FakeSettings(watcherEnabled: true),
          analyzer: FakeAnalyzer()
            ..nextPhotoOutcome = AnalysisOutcome(
                error: "The server's Claude $whose has reached its limit "
                    'until ${at.toUtc().toIso8601String()}, so it cannot '
                    "analyze right now: You've hit your limit.",
                retryable: true,
                wall: Duration.zero),
          l10n: l,
        ).run().toList();
        final photo =
            results.singleWhere((r) => r.stage == l.diagStagePhoto);
        expect(photo.status, DiagStatus.fail);
        expect(photo.summary, l.diagPhotoLimit);
        final time = dayTimeLabel(l, at);
        expect(
            photo.fix,
            whose == 'plan'
                ? l.errServerPlanLimitText(time)
                : l.errServerModelLimitText(time));
        for (final r in results) {
          expect('${r.summary} ${r.detail} ${r.fix}',
              isNot(matches(RegExp(r'\d{4}-\d\d-\d\dT'))));
        }
      });
    }

    // Control: an account that cannot pay keeps the top-up line, Gemini's
    // included (its balance and its spending cap end in the same line as
    // the other providers').
    test('an empty balance keeps the top-up fix ($locale)', () async {
      const empty = 'Provider balance or credits exhausted — check your '
          'Gemini billing.';
      final results = await _diag(
        analyzer: _okAnalyzer()
          ..onProbeKey = ((_) async =>
              const KeyProbe(KeyProbeResult.outOfCredit, message: empty)),
        l10n: l,
      ).run().toList();
      final auth = results.singleWhere((r) => r.stage == l.diagStageAuth);
      expect(auth.summary, l.diagOutOfCredit);
      expect(auth.detail, empty);
      expect(auth.fix, l.diagFixTopUp);
    });

    // The photo row called it a busy server, to be tried in a minute.
    test('a photo refused for the balance says the same ($locale)', () async {
      const empty = 'Provider balance or credits exhausted — check your '
          'Gemini billing.';
      final results = await _diag(
        analyzer: _okAnalyzer()
          ..onProbeKey = ((_) async =>
              const KeyProbe(KeyProbeResult.outOfCredit, message: empty))
          ..nextPhotoOutcome =
              const AnalysisOutcome(
                  error: empty, retryable: true, wall: Duration.zero),
        l10n: l,
      ).run().toList();
      final photo = results.singleWhere((r) => r.stage == l.diagStagePhoto);
      expect(photo.status, DiagStatus.fail);
      expect(photo.summary, l.diagPhotoPermFail);
      expect(photo.fix, l.diagFixTopUp);
    });
  }

  test('a rate-limited key warns differently from an empty account',
      () async {
    final limited = _okAnalyzer()
      ..onProbeKey = (_) async => const KeyProbe(KeyProbeResult.rateLimited,
          message: 'Rate limit hit.');
    final results = await _diag(analyzer: limited).run().toList();
    final auth = results.firstWhere((r) => r.stage == 'Authentication');
    expect(auth.status, DiagStatus.warn);
    expect(auth.summary, contains('rate-limiting'));
    expect(auth.fix, contains('Wait'),
        reason: 'waiting fixes a rate limit; it never fixes a dead balance');
  });

  test('a key check without a usable answer says nothing good of the key: '
      'nobody checked it', () async {
    for (final (provider, message) in [
      ('gemini', 'Error contacting Gemini (network or service issue).'),
      ('openai', 'Error contacting the provider (network or service issue).'),
    ]) {
      for (final (l, said) in [
        (
          AppLocalizationsEn(),
          'The key could not be checked: no usable answer came from the '
              'provider.'
        ),
        (AppLocalizationsZh(), '无法检查 Key：没有从服务商得到可用的回应。'),
      ]) {
        final lost = _okAnalyzer()
          ..onProbeKey = (_) async =>
              KeyProbe(KeyProbeResult.rateLimited, message: message);
        final results = await _diag(
                settings: FakeSettings()
                  ..provider = provider
                  ..apiKey = 'k',
                analyzer: lost,
                l10n: l)
            .run()
            .toList();
        final auth = results.firstWhere((r) => r.stage == l.diagStageAuth);
        expect(auth.status, DiagStatus.warn);
        expect(auth.summary, said, reason: provider);
        expect(auth.detail, message);
        // Trouble that passes, whichever of the two it is.
        expect(auth.fix, l.diagFixWaitRateLimitPlay,
            reason: 'Watch Camera Roll is off here');
        expect(results, hasLength(6), reason: 'the other checks go on');
      }
    }
  });

  test('a wrong model id stops at Authentication naming the MODEL, never '
      '"re-copy the key"', () async {
    // A retired or mistyped model id used to read "The key was not
    // accepted" with a re-copy-the-key fix — for a key that worked.
    final badModel = _okAnalyzer()
      ..onProbeKey = (_) async => const KeyProbe(
          KeyProbeResult.modelNotFound,
          message: 'GLM model not found — check the model name in '
              'Settings.');
    final results = await _diag(
            settings: FakeSettings(model: 'gemini-9.9-nope'),
            analyzer: badModel)
        .run()
        .toList();
    expect(results.last.stage, 'Authentication');
    expect(results.last.status, DiagStatus.fail);
    expect(results.last.summary, contains('"gemini-9.9-nope"'));
    expect(results.last.summary, isNot(contains('not accepted')));
    expect(results.last.detail, contains('model not found'));
    expect(results.last.fix, AppLocalizationsEn().diagFixPickModel);
    expect(results.last.fix, isNot(contains('Re-copy')));
    // The owner reads the Chinese page.
    expect(AppLocalizationsZh().diagModelNotFound('gemini-9.9-nope'),
        allOf(contains('找不到模型'), isNot(contains('未被接受'))));
  });

  test('a Gemini model for paid projects only is not called missing',
      () async {
    final results = await _diag(
            settings: FakeSettings(model: 'gemini-3.1-pro-preview'),
            analyzer: _okAnalyzer()
              ..onProbeKey = (_) async => const KeyProbe(
                  KeyProbeResult.modelNotFound,
                  message: 'Gemini model not found in the free tier — choose '
                      'another model in Settings, or turn on billing in '
                      'Google AI Studio.'))
        .run()
        .toList();
    expect(results.last.status, DiagStatus.fail);
    expect(results.last.summary, AppLocalizationsEn().errModelNotFree);
  });

  test('a region-blocked Gemini stops at Authentication with a VPN fix, '
      'never "re-copy the key"', () async {
    final blocked = _okAnalyzer()
      ..onProbeKey = (_) async => const KeyProbe(
          KeyProbeResult.regionBlocked,
          message: 'Gemini is not available from your current network '
              'region (check the VPN).');
    final results = await _diag(analyzer: blocked).run().toList();
    expect(results.last.stage, 'Authentication');
    expect(results.last.status, DiagStatus.fail);
    expect(results.last.summary,
        AppLocalizationsEn().errRegionBlocked('Gemini'));
    expect(results.last.fix, AppLocalizationsEn().diagFixVpnRegion('Gemini'));
    expect(results.last.fix, isNot(contains('Re-copy')));
    expect(AppLocalizationsZh().errRegionBlocked('OpenAI'), contains('VPN'));
  });

  test('a Google project that may not use the API stops at Authentication '
      'and names the project, never "re-copy the key"', () async {
    final blocked = _okAnalyzer()
      ..onProbeKey = (_) async => const KeyProbe(
          KeyProbeResult.accountBlocked,
          message: 'Gemini does not let this project use the API: verify it '
              'or turn on billing in Google AI Studio. A new key in the same '
              'project does not help.');
    for (final l in [AppLocalizationsEn(), AppLocalizationsZh()]) {
      final results = await _diag(analyzer: blocked, l10n: l).run().toList();
      expect(results.last.stage, l.diagStageAuth);
      expect(results.last.status, DiagStatus.fail);
      expect(results.last.summary, l.errProjectBlocked);
      expect(results.last.fix, isNull, reason: 'the line says what to do');
      expect(results.last.detail, isNull, reason: 'it would say it twice');
    }
  });

  test('a key check refused for another reason is no verdict on the key: '
      'the row warns with the answer, and the other checks run', () async {
    const said = 'Provider request failed: HTTP 400 — Unsupported parameter';
    final unclear = _okAnalyzer()
      ..onProbeKey = (_) async =>
          const KeyProbe(KeyProbeResult.unclear, message: said);
    final settings = FakeSettings();
    final results =
        await _diag(settings: settings, analyzer: unclear).run().toList();
    final auth = results.firstWhere((r) => r.stage == 'Authentication');
    expect(auth.status, DiagStatus.warn);
    expect(auth.summary, AppLocalizationsEn().diagKeyCheckUnclear);
    expect(auth.detail, said);
    expect(auth.fix, isNull, reason: 'never "re-copy the key"');
    expect(results, hasLength(6));
    expect([for (final r in results.skip(3)) r.status],
        everyElement(DiagStatus.pass));
    expect(settings.credentialsProvenCalls, [true],
        reason: 'the photo round-trip proves the key, the check did not');
  });

  testWidgets('a stage that THROWS is reported, never silently green',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final boom = _okAnalyzer()
      ..onProbeKey = (_) async => throw StateError('provider exploded');
    await tester.pumpWidget(MaterialApp(
        home: DiagnosticsScreen(diagnostics: _diag(analyzer: boom))));
    await tester.tap(find.byKey(const Key('runDiagnostics')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Everything works'), findsNothing,
        reason: 'a half-finished run must never wear the green verdict');
    expect(find.text('Test run'), findsOneWidget);
    expect(find.textContaining('provider exploded'), findsOneWidget);
  });

  test('junk text reply warns; photo failure carries the verbatim error '
      'and retryability', () async {
    final analyzer = _okAnalyzer()
      ..nextTextIntent = null
      ..nextPhotoOutcome = const AnalysisOutcome(
          error: 'Doubao model not found — Ark needs the EXACT versioned '
              'ID from its model list.',
          retryable: false,
          wall: Duration.zero);
    final results = await _diag(analyzer: analyzer).run().toList();
    expect(results.firstWhere((r) => r.stage == 'Text analysis').status,
        DiagStatus.warn);
    final photo = results.firstWhere((r) => r.stage == 'Photo analysis');
    expect(photo.status, DiagStatus.fail);
    expect(photo.summary, contains('retrying will not fix'));
    expect(photo.detail, contains('EXACT versioned ID'),
        reason: 'the provider-specific message must reach the user');
  });

  test('a failed text request never claims photos work when the photo '
      'request failed too, and only then suggests a model change',
      () async {
    // textIntent returns null for every failure (busy server, closed
    // Claude window, timeout, junk reply). On a closed window the photo
    // row failed for the same reason while this row still said "photo
    // analysis can still work" and prescribed a model change.
    final en = AppLocalizationsEn();
    final bothDown = _okAnalyzer()
      ..nextTextIntent = null
      ..nextPhotoOutcome = const AnalysisOutcome(
          error: 'Claude usage window is closed — try again later.',
          retryable: true,
          wall: Duration.zero);
    var results = await _diag(analyzer: bothDown).run().toList();
    expect(results, hasLength(6));
    expect(results.map((r) => r.stage).toList().sublist(3, 5),
        ['Text analysis', 'Photo analysis'],
        reason: 'the text row still comes before the photo row');
    var text = results.firstWhere((r) => r.stage == 'Text analysis');
    expect(text.status, DiagStatus.warn);
    expect(text.summary, isNot(contains('did not return usable JSON')),
        reason: 'a busy or closed server is not the model\'s JSON');
    expect(text.detail, isNot(contains('can still work')));
    expect(text.detail, en.diagTextBadPhotoAlsoFailed);
    expect(text.fix, isNot(contains('pick a different model')));
    expect(text.fix, en.diagFixTextFollowPhoto);
    final zh = AppLocalizationsZh();
    expect(zh.diagTextBadPhotoAlsoFailed, isNot(contains('仍然可以')));
    expect(zh.diagTextBad, isNot(startsWith('模型没有')));

    // Photo fine, text broken: the model's text output is the suspect,
    // so the conditional model-change fix stays.
    final textOnly = _okAnalyzer()..nextTextIntent = null;
    results = await _diag(analyzer: textOnly).run().toList();
    text = results.firstWhere((r) => r.stage == 'Text analysis');
    expect(text.detail, en.diagTextBadDetail);
    expect(text.fix, en.diagFixTextPickModel);
    expect(zh.diagFixTextPickModel, contains('照片分析正常'));
  });

  test('quota pause surfaces as a warning with the until-time', () async {
    final settings = FakeSettings()
      ..isQuotaPaused = true
      ..quotaPauseUntil = DateTime(2026, 7, 31, 22, 0);
    final results = await _diag(settings: settings).run().toList();
    final quota = results.firstWhere((r) => r.stage == 'Quota');
    expect(quota.status, DiagStatus.warn);
    expect(quota.detail, contains('2026-07-31'));
  });

  test('the Chinese page names the provider and plan as the settings do, '
      'never by raw id', () async {
    // The owner's 测试 AI 服务 read '服务“qwen”已配置 Key' and 'qwen的接口有
    // 响应' while every other screen says 'Qwen 通义千问'; the server row
    // read '后端：claude' beside a Settings row that says 'Claude 订阅'
    // (since R-F5, 2026-10-29: 你服务器上的 Claude).
    final zh = AppLocalizationsZh();
    final qwen = FakeSettings()
      ..provider = 'qwen'
      ..apiKey = 'k';
    var results = await ProviderDiagnostics(
      settings: qwen,
      analyzer: _okAnalyzer(),
      l10n: zh,
      client: MockClient((_) async => http.Response('ok', 404)),
      testImage: _img,
    ).run().take(2).toList();
    expect(results[0].summary, contains('Qwen 通义千问'));
    expect(results[1].summary, contains('Qwen 通义千问'));
    for (final r in results) {
      expect(r.summary, isNot(contains('“qwen”')));
      expect(r.summary, isNot(startsWith('qwen')));
    }

    results = await ProviderDiagnostics(
      settings: qwen,
      analyzer: _okAnalyzer(),
      l10n: zh,
      client: MockClient((_) async => throw Exception('network is down')),
      testImage: _img,
    ).run().toList();
    expect(results.last.summary, zh.diagEndpointUnreachable('Qwen 通义千问'));

    final plan = FakeSettings()
      ..provider = 'server'
      ..apiKey = 'k'
      ..serverBaseUrl = 'https://example.invalid'
      ..serverBackend = 'claude';
    results = await ProviderDiagnostics(
      settings: plan,
      analyzer: _okAnalyzer(),
      l10n: zh,
      client: MockClient((_) async => http.Response('ok', 404)),
      testImage: _img,
    ).run().take(1).toList();
    expect(results.single.summary, contains('你服务器上的 Claude'));
    expect(results.single.summary, isNot(contains('：claude')));
  });

  test('a rejected key with no evidence shows no English detail line',
      () async {
    // probeKey now leaves a genuine auth refusal message-less; the card
    // under 'Key 未被接受' used to repeat it in English.
    final rejected = _okAnalyzer()
      ..onProbeKey = (_) async => const KeyProbe(KeyProbeResult.rejected);
    final results = await _diag(analyzer: rejected).run().toList();
    expect(results.last.stage, 'Authentication');
    expect(results.last.status, DiagStatus.fail);
    expect(results.last.detail, isNull);
    expect(results.last.fix, AppLocalizationsEn().diagFixRecopyKey);
  });

  test('own-server row values name the AI and the server, never a plan',
      () {
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();
    // Owner decision R-F5 (2026-10-29): no 'Plan' / '订阅'. English widths
    // are pinned by row_fit_layout_test ('Claude via your server' cut the
    // root row's 'AI Provider' title at 375 pt).
    expect(providerDisplayLabel(en, 'server', 'claude'), 'Claude (server)');
    expect(providerDisplayLabel(en, 'server', 'glm'), 'GLM (server)');
    expect(providerDisplayLabel(en, 'server', 'doubao'), 'Doubao (server)');
    expect(providerDisplayLabel(zh, 'server', 'claude'), '你服务器上的 Claude');
    expect(providerDisplayLabel(zh, 'server', 'glm'), '你服务器上的 GLM');
    expect(providerDisplayLabel(zh, 'server', 'doubao'), '你服务器上的豆包');
    expect(providerDisplayLabel(zh, 'qwen', 'claude'), 'Qwen 通义千问');
    // Where the page already says "your own server", the bare AI name.
    expect(serverPlanName(en, 'claude'), 'Claude');
    expect(serverPlanName(zh, 'doubao'), '豆包');
  });

  test('the welcome card and the VPN fix list DeepSeek as mainland-direct',
      () {
    // The API Key page tags DeepSeek 中国直连 and lists it first in its
    // footer; the welcome card one tap earlier still said only Qwen,
    // Doubao or GLM work without a VPN (stale since DeepSeek landed).
    // Chinese only since the owner's R-F11 decision (2026-10-29): the
    // English card and fix carry no mainland-China advice at all.
    final zh = AppLocalizationsZh();
    expect(zh.settingsWelcomeBody, contains('DeepSeek'));
    expect(zh.diagFixVpn, contains('DeepSeek'));
    // OpenRouter is not VPN-tagged, so the card must not lump it in.
    expect(zh.settingsWelcomeBody, isNot(contains('其余服务')));
    final en = AppLocalizationsEn();
    for (final text in [en.settingsWelcomeBody, en.diagFixVpn]) {
      expect(text, isNot(contains('VPN')));
      expect(text, isNot(contains('China')));
    }
  });

  testWidgets('the screen streams results and renders the verdict',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: DiagnosticsScreen(diagnostics: _diag())));
    await tester.tap(find.byKey(const Key('runDiagnostics')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('diagVerdict')), findsOneWidget);
    expect(find.textContaining('Everything works'), findsOneWidget);
    expect(find.text('Photo analysis'), findsOneWidget);
  });

  // Privacy lane item 5: what Android's own backup would carry, against
  // its 25 MB per-app limit (meal pictures live in the database).
  group('the Android backup size', () {
    const mb = 1024 * 1024;
    Future<void> open(WidgetTester tester, Future<int?> Function()? load,
        {Locale locale = const Locale('en')}) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DiagnosticsScreen(
              diagnostics: _diag(),
              loadBackgroundRuns: () async => [],
              loadLateImports: () async => null,
              loadGlassesChecks: () async => [],
              loadBackupSize: load)));
      await tester.pumpAndSettle();
    }

    for (final (locale, l) in [
      (const Locale('en'), AppLocalizationsEn() as AppLocalizations),
      (const Locale('zh'), AppLocalizationsZh() as AppLocalizations),
    ]) {
      testWidgets('shows the size (${locale.languageCode})', (tester) async {
        await open(tester, () async => 3 * mb + mb ~/ 5, locale: locale);
        final section = find.byKey(const Key('diagBackupSize'));
        expect(section, findsOneWidget);
        expect(find.text(l.diagBackupSizeTitle), findsOneWidget);
        expect(find.text(l.diagBackupSizeLine('3.2 MB')), findsOneWidget);
        expect(find.text(l.backupSizeNearLimit('3.2 MB')), findsNothing);
      });
    }

    testWidgets('over 20 MB it says to keep a copy', (tester) async {
      await open(tester, () async => 23 * mb);
      expect(find.text(AppLocalizationsEn().backupSizeNearLimit('23.0 MB')),
          findsOneWidget);
    });

    testWidgets('no loader (iPhone) or no size: no section', (tester) async {
      await open(tester, null);
      expect(find.byKey(const Key('diagBackupSize')), findsNothing);
      await open(tester, () async => null);
      expect(find.byKey(const Key('diagBackupSize')), findsNothing);
      await open(tester, () async => throw StateError('unreadable'));
      expect(find.byKey(const Key('diagBackupSize')), findsNothing);
    });
  });

  testWidgets('problems show the count and the fixes', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final analyzer = _okAnalyzer()
      ..nextPhotoOutcome = const AnalysisOutcome(
          error: 'quota hit', retryable: true, wall: Duration.zero);
    await tester.pumpWidget(MaterialApp(
        home: DiagnosticsScreen(
            diagnostics: _diag(analyzer: analyzer))));
    await tester.tap(find.byKey(const Key('runDiagnostics')));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 problem'), findsOneWidget);
    expect(find.textContaining('temporary problem'), findsOneWidget);
  });

  // Each check's state was a Material green or orange icon, 2.78:1 and
  // 2.16:1 on the white card, and nothing a screen reader could read: the
  // card was read as the check's name and summary only.
  for (final dark in const [false, true]) {
    testWidgets('each check says whether it passed, warned or failed, in '
        "the theme's status colours (${dark ? 'dark' : 'light'})",
        (tester) async {
      final handle = tester.ensureSemantics();
      final analyzer = _okAnalyzer()
        ..nextTextIntent = null // Text analysis warns
        ..nextPhotoOutcome = const AnalysisOutcome(
            error: 'model not found',
            retryable: false, // Photo analysis fails
            wall: Duration.zero);
      await pumpApp(
          tester, DiagnosticsScreen(diagnostics: _diag(analyzer: analyzer)),
          size: const Size(800, 2400),
          brightness: dark ? Brightness.dark : Brightness.light);
      await tester.tap(find.byKey(const Key('runDiagnostics')));
      await tester.pumpAndSettle();
      final l = AppLocalizationsEn();
      final c = dark ? AppColors.dark : AppColors.light;
      final problems = <String>[];
      for (final (stage, status, color) in [
        ('Configuration', l.diagStatusPass, c.success),
        ('Text analysis', l.diagStatusWarn, c.warning),
        ('Photo analysis', l.diagStatusFail, c.danger),
      ]) {
        final card = find.ancestor(
            of: find.text(stage), matching: find.byType(Card));
        final icon = tester.widget<Icon>(
            find.descendant(of: card, matching: find.byType(Icon)));
        if (icon.color != color) problems.add('$stage: ${icon.color}');
        final ratio = _contrast(icon.color!, c.cell);
        if (ratio < 3) {
          problems.add('$stage: ${ratio.toStringAsFixed(2)}:1 on the card');
        }
        // Said first, then the check's name: "Failed, Photo analysis, …".
        final label = tester.getSemantics(card).label;
        if (!label.startsWith('$status\n$stage')) {
          problems.add('$stage reads "$label"');
        }
      }
      expect(problems, isEmpty);
      expect(Theme.of(tester.element(find.byType(Card).first)).cardTheme.color,
          c.cell,
          reason: 'the cards are the cell colour the ratios were taken on');
      handle.dispose();
    });
  }

  // The verdict sent the reader to "the red/orange rows" (下面红色/橙色的行).
  // The warning sign is the theme's warning colour, amber in light mode and
  // yellow in dark, so in dark mode no row was orange; and a colour points
  // nowhere for a colour-blind reader. The verdict names no colour now, only
  // the problems' own rows, and each of those rows says what to do.
  for (final dark in const [false, true]) {
    for (final zh in const [false, true]) {
      testWidgets('the verdict names no colour, and each row it points to '
          "says what to do (${zh ? 'zh' : 'en'}, ${dark ? 'dark' : 'light'})",
          (tester) async {
        final AppLocalizations l =
            zh ? AppLocalizationsZh() : AppLocalizationsEn();
        final analyzer = _okAnalyzer()
          ..nextTextIntent = null // Text analysis warns
          ..nextPhotoOutcome = const AnalysisOutcome(
              error: 'model not found',
              retryable: false, // Photo analysis fails
              wall: Duration.zero);
        await pumpApp(tester,
            DiagnosticsScreen(diagnostics: _diag(analyzer: analyzer, l10n: l)),
            size: const Size(800, 2400),
            locale: Locale(zh ? 'zh' : 'en'),
            brightness: dark ? Brightness.dark : Brightness.light);
        await tester.tap(find.byKey(const Key('runDiagnostics')));
        await tester.pumpAndSettle();
        final verdict = tester
            .widget<Text>(find.descendant(
                of: find.byKey(const Key('diagVerdict')),
                matching: find.byType(Text)))
            .data!;
        expect(verdict, l.diagVerdictProblems(2));
        expect(
            verdict,
            isNot(matches(RegExp(
                r'\b(red|orange|yellow|amber|green)\b|[红橙黄绿]',
                caseSensitive: false))));
        // The rows it points to: each check that did not pass shows its fix.
        for (final stage in [l.diagStageText, l.diagStagePhoto]) {
          final card =
              find.ancestor(of: find.text(stage), matching: find.byType(Card));
          expect(
              find.descendant(of: card, matching: find.textContaining('→ ')),
              findsOneWidget,
              reason: stage);
        }
      });
    }
  }

  // 2026-10-18: what the background scans did, from their own record.
  group('recent background scans', () {
    final t0 = DateTime.utc(2026, 10, 18, 3, 0);
    // Labelled by the run after it (background_runs.dart).
    final killed = BackgroundRunRecord(
        start: t0,
        platform: 'ios',
        stage: BackgroundRunStage.photo,
        enumerated: 3,
        offered: 2,
        analyzed: 1,
        saved: 1,
        stopReason: BackgroundStop.stoppedBySystem,
        watermarkBefore: DateTime.utc(2026, 10, 11, 2, 26));
    final budget = BackgroundRunRecord(
        start: t0.subtract(const Duration(minutes: 30)),
        end: t0.subtract(const Duration(minutes: 29, seconds: 46)),
        platform: 'ios',
        stage: BackgroundRunStage.done,
        stopReason: BackgroundStop.budget,
        released: 2);
    final failed = BackgroundRunRecord(
        start: t0.subtract(const Duration(hours: 1)),
        end: t0.subtract(const Duration(hours: 1)),
        platform: 'ios',
        stage: BackgroundRunStage.done,
        stopReason: 'error:PlatformException');

    Future<void> pump(WidgetTester tester, List<BackgroundRunRecord> runs,
        {Locale? locale}) async {
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates:
              locale == null ? null : AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DiagnosticsScreen(
              diagnostics: _diag(), loadBackgroundRuns: () async => runs)));
      await tester.pumpAndSettle();
    }

    testWidgets('a killed run shows the step it was on and its counts; '
        'finished ones say how they ended', (tester) async {
      await pump(tester, [killed, budget, failed]);
      expect(find.text('Recent background scans'), findsOneWidget);
      expect(
          find.text('Ended by the system before it finished — last step: '
              'processing a photo.'),
          findsOneWidget);
      expect(find.textContaining('did not finish'), findsOneWidget);
      expect(
          find.text('Photos: 3 listed, 2 read, 1 processed, 1 logged, '
              '0 left for later'),
          findsOneWidget);
      expect(find.textContaining('2026-10-'), findsWidgets);
      expect(find.text('Used its time; the rest waits for the next scan.'),
          findsOneWidget);
      expect(find.textContaining('14 s'), findsOneWidget);
      expect(find.text('Stopped by an error (PlatformException).'),
          findsOneWidget);
    });

    // Review (finding 11): the label was written and never shown.
    testWidgets('an entry no later run has labelled yet reads "not finished '
        'yet", not "ended by the system"', (tester) async {
      final open = BackgroundRunRecord(
          start: t0.add(const Duration(minutes: 30)),
          platform: 'android',
          stage: BackgroundRunStage.scan);
      await pump(tester, [open, killed]);
      expect(
          find.text('Not finished yet — still running, or stopped since; '
              'last step: listing photos.'),
          findsOneWidget);
      expect(
          find.text('Ended by the system before it finished — last step: '
              'processing a photo.'),
          findsOneWidget);
      final l = AppLocalizationsEn();
      expect(backgroundRunVerdict(l, open), isNot(contains('Ended')));
    });

    // 2026-11-28: an iPhone scan reads no photo while sharing with the AI
    // service is stopped, and its card says so.
    testWidgets('an iPhone scan not run while sharing with the AI service is '
        'stopped says so', (tester) async {
      final stopped = BackgroundRunRecord(
          start: t0.add(const Duration(minutes: 40)),
          end: t0.add(const Duration(minutes: 40, seconds: 3)),
          platform: 'ios',
          stopReason: BackgroundStop.noConsent);
      await pump(tester, [stopped]);
      expect(find.text('Not run: sharing with the AI service is stopped.'),
          findsOneWidget);
      expect(backgroundRunVerdict(AppLocalizationsEn(), stopped),
          'Not run: sharing with the AI service is stopped.');
      expect(backgroundRunVerdict(AppLocalizationsZh(), stopped),
          '没有运行：已停止向 AI 服务发送内容。');
    });

    testWidgets('in Chinese', (tester) async {
      await pump(tester, [killed], locale: const Locale('zh'));
      expect(find.text('最近的后台扫描'), findsOneWidget);
      expect(find.text('在完成前被系统结束，最后一步：处理照片。'), findsOneWidget);
      expect(find.text('照片：列出 3，读取 2，处理完 1，记录 1，留待之后 0'),
          findsOneWidget);
      expect(find.textContaining('未完成'), findsOneWidget);
    });

    // 2026-11-28: the scan does not read a photo again that has its
    // verdict (a meal, not food, …), so "listed" and "read" drift apart;
    // the card says where the difference went, and says nothing when there
    // is none.
    testWidgets('photos already checked and not read again get their own '
        'line, only when there are any', (tester) async {
      final skipped = BackgroundRunRecord(
          start: t0,
          end: t0.add(const Duration(seconds: 3)),
          platform: 'ios',
          stage: BackgroundRunStage.done,
          stopReason: BackgroundStop.done,
          enumerated: 5,
          offered: 1,
          analyzed: 1,
          saved: 1,
          alreadyLogged: 4);
      await pump(tester, [skipped, budget]);
      expect(
          find.text('Photos: 5 listed, 1 read, 1 processed, 1 logged, '
              '0 left for later'),
          findsOneWidget);
      expect(find.text('Already checked, not read again: 4'), findsOneWidget);
      expect(find.textContaining('Already checked'), findsOneWidget,
          reason: 'not under the run that skipped none');
      await pump(tester, [skipped], locale: const Locale('zh'));
      expect(find.text('之前已检查，不再读取：4'), findsOneWidget);
    });

    // 2026-11-28: "3 left for later" said nothing about why. On
    // 2026-11-27 the phone could not answer "why was nothing logged".
    // The words for "unreachable" and "deadline" in the lines below
    // changed with the review of 2026-11-28, and those for "busy" with its
    // second round: each now says both cases it is recorded for (the test
    // after "in Chinese" says why). In that round the Chinese "deadline"
    // also took the app's word for a save, 保存 (it said 存好).
    group('why photos were left for later', () {
      BackgroundRunRecord left(Map<String, int> why, {int? released}) =>
          BackgroundRunRecord(
              start: t0,
              end: t0.add(const Duration(seconds: 22)),
              platform: 'ios',
              stage: BackgroundRunStage.done,
              stopReason: BackgroundStop.budget,
              enumerated: 6,
              offered: 2,
              analyzed: 1,
              released: released ?? why.values.fold<int>(0, (a, b) => a + b),
              left: why);

      testWidgets('each reason with its count, under the counts',
          (tester) async {
        await pump(tester, [
          left({
            BackgroundLeft.busy: 1,
            BackgroundLeft.notOffered: 3,
            BackgroundLeft.deadline: 1,
          }),
        ]);
        expect(
            find.text('Photos: 6 listed, 2 read, 1 processed, 0 logged, '
                '5 left for later'),
            findsOneWidget);
        final why = find.text('Why they were left: the AI service was busy, '
            'or a rate limit was hit (1); the scan\'s time ran out before the '
            'AI service answered, or before its answer was saved (1); not '
            'started, the scan\'s time was over (3)');
        expect(why, findsOneWidget);
        expect(
            tester.getTopLeft(why).dy,
            greaterThan(tester
                .getTopLeft(find.textContaining('5 left for later'))
                .dy));
      });

      testWidgets('in Chinese', (tester) async {
        await pump(
            tester,
            [
              left({
                BackgroundLeft.unreachable: 2,
                BackgroundLeft.preparing: 1,
                BackgroundLeft.other: 1,
              }),
            ],
            locale: const Locale('zh'));
        expect(
            find.text('留待之后的原因：连不上 AI 服务，或 AI 服务返回了错误（2）；'
                '照片还没发出，扫描时间就用完了（1）；其他原因（1）'),
            findsOneWidget);
      });

      // Review, 2026-11-28: a label has to be true of every case its
      // reason is recorded for, and three reasons cover two cases each.
      // "Unreachable" is no answer at all, or a server error (a 5xx that
      // is not "busy": run_traffic.dart, and the analyzers' own "network
      // or service issue"). "Deadline" is a request out and unanswered, or
      // an answer that had come and was not saved yet (CutOffAt.waiting).
      // The labels said only the first half: "could not be reached" of a
      // server that answered 500, and "before the AI service answered" of
      // an answer that was in. "Busy" (its second round) is a busy server,
      // or a rate limit: a 429 heard before the cut (run_traffic.dart), and
      // the verdicts of a key over its limit, such as Gemini's per-minute
      // one (backgroundLeftFor: rateLimited). The label said only "busy"
      // of a rate limit, which the app calls rate-limiting everywhere else
      // (errRateLimited, reasonRateLimited).
      test('a reason that covers two cases says both, in both languages',
          () {
        final en = AppLocalizationsEn(), zh = AppLocalizationsZh();
        expect(en.diagBgLeftBusy(1),
            'the AI service was busy, or a rate limit was hit (1)');
        expect(
            en.diagBgLeftUnreachable(2),
            'the AI service could not be reached, or answered with an error '
            '(2)');
        expect(
            en.diagBgLeftDeadline(1),
            'the scan\'s time ran out before the AI service answered, or '
            'before its answer was saved (1)');
        expect(zh.diagBgLeftBusy(1), 'AI 服务繁忙，或正在限流（1）');
        expect(zh.diagBgLeftUnreachable(2), '连不上 AI 服务，或 AI 服务返回了错误（2）');
        // 保存, the word the app's other Chinese strings use for a save;
        // it said 存好 (review, 2026-11-28, second round).
        expect(zh.diagBgLeftDeadline(1), 'AI 服务还没回复，或回复还没保存，扫描时间就用完了（1）');
      });

      testWidgets('a run that recorded none (every earlier version) gets no '
          'line', (tester) async {
        await pump(tester, [left(const {}, released: 2), killed]);
        expect(find.textContaining('2 left for later'), findsOneWidget);
        expect(find.textContaining('Why they were left'), findsNothing);
      });

      test('every reason has its own words, in both languages; one this '
          'version does not know is "another reason"', () {
        for (final l in <AppLocalizations>[
          AppLocalizationsEn(),
          AppLocalizationsZh(),
        ]) {
          final lines = {
            for (final reason in BackgroundLeft.all)
              backgroundRunLeftLine(l, left({reason: 4})),
          };
          expect(lines, hasLength(BackgroundLeft.all.length));
          for (final line in lines) {
            expect(line, contains('4'));
          }
          expect(backgroundRunLeftLine(l, left(const {})), isNull);
          // A later version's reason, next to this version's "other".
          expect(
              backgroundRunLeftLine(
                  l, left({'a_later_reason': 2, BackgroundLeft.other: 1})),
              backgroundRunLeftLine(l, left({BackgroundLeft.other: 3})));
        }
        expect(
            backgroundRunLeftLine(AppLocalizationsEn(),
                left({BackgroundLeft.preparing: 1, BackgroundLeft.other: 2})),
            'Why they were left: the scan\'s time ran out before the photo '
            'was sent (1); another reason (2)');
        expect(
            backgroundRunLeftLine(AppLocalizationsZh(),
                left({BackgroundLeft.busy: 1, BackgroundLeft.deadline: 1,
                    BackgroundLeft.notOffered: 2})),
            // Busy and deadline as "a reason that covers two cases says
            // both" pins them.
            '留待之后的原因：AI 服务繁忙，或正在限流（1）；'
            'AI 服务还没回复，或回复还没保存，扫描时间就用完了（1）；'
            '扫描时间已到，没有开始（2）');
      });
    });

    testWidgets('only the latest five are listed', (tester) async {
      final runs = [
        for (var i = 0; i < 7; i++)
          BackgroundRunRecord(
              start: t0.subtract(Duration(minutes: 30 * i)),
              end: t0.subtract(Duration(minutes: 30 * i)),
              platform: 'android',
              stage: BackgroundRunStage.done,
              stopReason: BackgroundStop.done),
      ];
      await pump(tester, runs);
      expect(find.text('Finished.'), findsNWidgets(diagBackgroundRunsShown));
    });

    testWidgets('no record yet says so', (tester) async {
      await pump(tester, const []);
      expect(find.text('No background scan has been recorded yet.'),
          findsOneWidget);
    });

    test('every stop reason has its own words', () {
      final l = AppLocalizationsEn();
      BackgroundRunRecord ended(String reason) => BackgroundRunRecord(
          start: t0,
          end: t0,
          platform: 'ios',
          stage: BackgroundRunStage.done,
          stopReason: reason);
      final lines = {
        for (final r in [
          BackgroundStop.done,
          BackgroundStop.budget,
          BackgroundStop.paused,
          BackgroundStop.noKey,
          BackgroundStop.watcherOff,
          BackgroundStop.noPermission,
          'error:StateError',
        ])
          backgroundRunVerdict(l, ended(r)),
      };
      expect(lines, hasLength(7));
      expect(backgroundRunVerdict(l, ended('error:StateError')),
          'Stopped by an error (StateError).');
    });
  });

  // Design G1b: what the change history caught for the automatic scan.
  group('late imports', () {
    final now = DateTime(2026, 10, 23, 12);
    final lastAt = DateTime(2026, 10, 23, 11, 30);
    LateImportStats stats(String status) => LateImportStats(caught: [
          DateTime(2026, 10, 12, 9), // older than 7 days
          DateTime(2026, 10, 20, 9),
          DateTime(2026, 10, 22, 19),
        ], lastAt: lastAt, lastStatus: status);

    Future<void> pump(WidgetTester tester, LateImportStats? record,
        {Locale? locale, Size size = const Size(800, 4000), double scale = 1}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      if (scale != 1) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates:
              locale == null ? null : AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DiagnosticsScreen(
              diagnostics: _diag(),
              loadBackgroundRuns: () async => const [],
              loadLateImports: () async => record,
              now: () => now)));
      await tester.pumpAndSettle();
    }

    testWidgets('how many were caught this week and when it last looked',
        (tester) async {
      await pump(tester, stats('ok'));
      expect(find.text('Late imports (other apps, glasses)'), findsOneWidget);
      expect(find.text('2 caught in 7 days · last ${localStamp(lastAt)}'),
          findsOneWidget);
      expect(find.text('History expired — rescanning'), findsNothing);
      expect(find.text('Needs iOS 16'), findsNothing);
    });

    testWidgets('a rescan in progress says so', (tester) async {
      await pump(tester, stats(lateImportRescanning));
      expect(find.text('History expired — rescanning'), findsOneWidget);
    });

    testWidgets('an iPhone without the change history says so',
        (tester) async {
      await pump(tester, stats('unsupported'));
      expect(find.text('Needs iOS 16'), findsOneWidget);
    });

    testWidgets('in Chinese', (tester) async {
      await pump(tester, stats(lateImportRescanning),
          locale: const Locale('zh'));
      expect(find.text('后导入的照片（其他 App、眼镜）'), findsOneWidget);
      expect(find.text('7 天内补录 2 张 · 最近 ${localStamp(lastAt)}'),
          findsOneWidget);
      expect(find.text('历史已过期 — 正在重新扫描'), findsOneWidget);
    });

    testWidgets('no record (Android, or never looked): no section',
        (tester) async {
      await pump(tester, null);
      expect(find.byKey(const Key('diagLateImports')), findsNothing);
    });

    // The row wraps rather than cut: a narrow phone at the largest text
    // size, both languages.
    for (final locale in [const Locale('en'), const Locale('zh')]) {
      testWidgets('fits a 320-pt phone at 2x text ($locale)', (tester) async {
        await pump(tester, stats(lateImportRescanning),
            locale: locale, size: const Size(320, 6000), scale: 2);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('diagLateImports')), findsOneWidget);
      });
    }

    test('status lines exist only where they help', () {
      final l = AppLocalizationsEn();
      expect(lateImportStatusLine(l, null), isNull);
      expect(lateImportStatusLine(l, 'ok'), isNull);
      expect(lateImportStatusLine(l, 'denied'), isNull);
      expect(lateImportStatusLine(l, lateImportRescanning),
          'History expired — rescanning');
      expect(lateImportStatusLine(AppLocalizationsZh(), 'unsupported'),
          '需要 iOS 16');
    });
  });

  // Design G3: what the automatic intake did with each glasses photo.
  group('glasses check', () {
    final now = DateTime(2026, 10, 24, 13);
    final healthy = GlassesCheckEntry(
        assetId: 'g1',
        at: DateTime(2026, 10, 24, 12, 45),
        outcome: GlassesCheckOutcome.logged,
        signal: 'filename',
        make: 'Meta AI',
        model: 'Ray-Ban Meta Smart Glasses 2',
        lagSeconds: 32 * 60,
        hasGps: true,
        gpsFixDeltaSeconds: 20,
        foodScore: 0.63);
    final waiting = GlassesCheckEntry(
        assetId: 'g2',
        at: DateTime(2026, 10, 24, 12, 40),
        outcome: GlassesCheckOutcome.appWait,
        signal: 'exif');

    Future<void> pump(WidgetTester tester, List<GlassesCheckEntry> rows,
        {Locale? locale,
        Size size = const Size(800, 4000),
        double scale = 1}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      if (scale != 1) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates:
              locale == null ? null : AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DiagnosticsScreen(
              diagnostics: _diag(),
              loadBackgroundRuns: () async => const [],
              loadLateImports: () async => null,
              loadGlassesChecks: () async => rows,
              now: () => now)));
      await tester.pumpAndSettle();
    }

    testWidgets('one row per photo: outcome, signal, Make / Model, lag, GPS, '
        'food score', (tester) async {
      await pump(tester, [healthy, waiting]);
      expect(find.text('Glasses check'), findsOneWidget);
      expect(find.text('${localStamp(healthy.at)} · logged'), findsOneWidget);
      expect(
          find.text(
              'Signal: filename · Meta AI / Ray-Ban Meta Smart Glasses 2'),
          findsOneWidget);
      expect(
          find.text('import lag 32 min · GPS yes · GPS time +0:20 · '
              'food 0.63'),
          findsOneWidget);
      expect(find.text('${localStamp(waiting.at)} · waiting for the app to '
          'open'), findsOneWidget);
      expect(find.text('Signal: EXIF · — / —'), findsOneWidget);
      expect(find.text('import lag unknown · GPS no · food —'),
          findsOneWidget);
    });

    testWidgets('in Chinese', (tester) async {
      await pump(tester, [healthy], locale: const Locale('zh'));
      expect(find.text('眼镜检查'), findsOneWidget);
      expect(find.text('${localStamp(healthy.at)} · 已记录'), findsOneWidget);
      expect(find.text('导入延迟 32 分钟 · 有 GPS · GPS 时间差 +0:20 · 食物分 0.63'),
          findsOneWidget);
    });

    testWidgets('none yet says so', (tester) async {
      await pump(tester, const []);
      expect(find.byKey(const Key('diagGlassesCheck')), findsOneWidget);
      expect(find.text('No Meta glasses photos in the past 14 days.'),
          findsOneWidget);
    });

    for (final locale in [const Locale('en'), const Locale('zh')]) {
      testWidgets('fits a 320-pt phone at 2x text ($locale)', (tester) async {
        await pump(tester, [healthy, waiting],
            locale: locale, size: const Size(320, 8000), scale: 2);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('diagGlassesCheck')), findsOneWidget);
      });
    }

    test('every outcome has words, in both languages', () {
      for (final l in <AppLocalizations>[
        AppLocalizationsEn(),
        AppLocalizationsZh(),
      ]) {
        final words = {
          for (final o in GlassesCheckOutcome.all) glassesOutcomeLabel(l, o),
        };
        expect(words, hasLength(GlassesCheckOutcome.all.length),
            reason: 'each outcome reads differently');
      }
      expect(glassesOutcomeLabel(AppLocalizationsEn(), 'not_food'), 'not food');
      expect(glassesOutcomeLabel(AppLocalizationsEn(), 'preview_wait'),
          'waiting for full size');
      expect(glassesOutcomeLabel(AppLocalizationsEn(), 'excluded'), 'excluded');
      expect(glassesOutcomeLabel(AppLocalizationsEn(), 'duplicate'),
          'duplicate');
    });

    test('durations and clock differences', () {
      final l = AppLocalizationsEn();
      expect(diagDuration(l, 0), '<1 min');
      expect(diagDuration(l, 59), '<1 min');
      expect(diagDuration(l, 60), '1 min');
      expect(diagDuration(l, 32 * 60 + 40), '32 min');
      expect(diagDuration(l, 2 * 3600 + 5 * 60), '2 h 5 min');
      expect(diagDuration(l, 3 * 86400), '3 d');
      expect(diagDuration(l, -90), '-1 min');
      expect(diagDuration(AppLocalizationsZh(), 2 * 3600 + 5 * 60),
          '2 小时 5 分钟');
      expect(signedClock(20), '+0:20');
      expect(signedClock(-725), '-12:05');
      expect(signedClock(3723), '+1:02:03');
      expect(signedClock(0), '+0:00');
    });
  });

  // The sections above are one widget, shared with Settings › Photos ›
  // Background scan (settings/background_scan_page.dart).
  group('the automatic intake\'s sections together', () {
    Widget screen({void Function()? onRead}) => DiagnosticsScreen(
          diagnostics: _diag(),
          loadBackgroundRuns: () async {
            onRead?.call();
            return const [];
          },
          loadLateImports: () async => null,
          loadGlassesChecks: () async => const [],
        );

    testWidgets('each is a stop of its own for a screen reader',
        (tester) async {
      final handle = tester.ensureSemantics();
      final l = AppLocalizationsEn();
      await pumpApp(tester, screen());
      // The title is a heading of its own, before what the section says.
      for (final (title, text, other) in [
        (l.diagBgRunsTitle, l.diagBgRunsNone, l.diagGlassesNone),
        (l.diagGlassesTitle, l.diagGlassesNone, l.diagBgRunsNone),
      ]) {
        expect(tester.getSemantics(find.text(title)).label, title);
        final said = tester.getSemantics(find.text(text));
        expect(said.label, contains(text));
        expect(said.label, isNot(contains(other)));
      }
      handle.dispose();
    });

    // The page is a lazy list: what scrolls far out of sight is dropped.
    // Read again on the way back, the sections would be gone for a moment
    // and the list would jump.
    testWidgets('scrolled out of sight and back, they are not read again',
        (tester) async {
      var reads = 0;
      await pumpApp(tester, screen(onRead: () => reads++),
          size: const Size(390, 300));
      await tester.tap(find.byKey(const Key('runDiagnostics')));
      await tester.pumpAndSettle();
      final section = find.byKey(const Key('diagBackgroundRuns'));
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(section, 150, scrollable: list);
      await tester.pumpAndSettle();
      expect(reads, 1);
      await tester.scrollUntilVisible(
          find.byKey(const Key('runDiagnostics')), -150,
          scrollable: list);
      await tester.pumpAndSettle();
      expect(section, findsNothing, reason: 'out of sight');
      await tester.scrollUntilVisible(section, 150, scrollable: list);
      await tester.pumpAndSettle();
      expect(reads, 1);
    });
  });

  group('restaurant lookups (design R7b)', () {
    final decisions = [
      AssistDecisionEntry(
          at: DateTime(2026, 10, 24, 12, 31),
          code: 'not_grounded',
          oldKcal: 540,
          newKcal: 590,
          provider: 'claude_plan'),
      AssistDecisionEntry(
          at: DateTime(2026, 10, 24, 12, 40),
          code: 'lookup_timeout',
          provider: 'anthropic'),
      AssistDecisionEntry(
          at: DateTime(2026, 10, 24, 12, 45),
          code: 'user_reverted',
          oldKcal: 1590,
          newKcal: 1540,
          provider: 'openrouter'),
      AssistDecisionEntry(at: DateTime(2026, 10, 24, 12, 50), code: 'zone'),
    ];

    Future<void> pump(WidgetTester tester,
        {RestaurantLookupsDiagnostics? diag,
        ({int low, int medium, int high, int unknown})? counts,
        Locale? locale,
        Size size = const Size(800, 4000),
        double scale = 1}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      if (scale != 1) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates:
              locale == null ? null : AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DiagnosticsScreen(
            diagnostics: _diag(),
            loadBackgroundRuns: () async => const [],
            loadLateImports: () async => null,
            loadGlassesChecks: () async => const [],
            loadRestaurantLookups: diag == null ? null : () async => diag,
            loadConfidence: counts == null ? null : () async => counts,
          )));
      await tester.pumpAndSettle();
    }

    testWidgets('today against the cap, the last code, then the decisions '
        'newest first: codes, kcal and providers only', (tester) async {
      await pump(tester,
          diag: RestaurantLookupsDiagnostics(
              today: 3, cap: 20, decisions: decisions),
          counts: (low: 2, medium: 5, high: 9, unknown: 1));
      expect(find.text('Restaurant lookups'), findsOneWidget);
      expect(find.text('Today 3/20 · last zone'), findsOneWidget);
      final lines = [
        '${localStamp(decisions[3].at)} · zone',
        '${localStamp(decisions[2].at)} · user_reverted · 1,590 → 1,540 kcal '
            '· OpenRouter',
        '${localStamp(decisions[1].at)} · lookup_timeout · Claude',
        '${localStamp(decisions[0].at)} · not_grounded · 540 → 590 kcal · '
            'Claude (server)',
      ];
      for (final line in lines) {
        expect(find.text(line), findsOneWidget, reason: line);
      }
      // Newest first.
      final ys = [
        for (final line in lines) tester.getTopLeft(find.text(line)).dy,
      ];
      expect([...ys]..sort(), ys);
      expect(find.text('AI confidence (14 days)'), findsOneWidget);
      expect(find.text('Low 2 · Medium 5 · High 9 · Not given 1'),
          findsOneWidget);
    });

    testWidgets('in Chinese; none yet says so', (tester) async {
      await pump(tester,
          diag: const RestaurantLookupsDiagnostics(today: 0, cap: 20),
          counts: (low: 0, medium: 0, high: 0, unknown: 0),
          locale: const Locale('zh'));
      expect(find.text('餐厅查询'), findsOneWidget);
      expect(find.text('今天 0/20 · 最近 —'), findsOneWidget);
      expect(find.text('还没有餐厅查询的决定。'), findsOneWidget);
      expect(find.text('AI 把握程度（14 天）'), findsOneWidget);
      expect(find.text('低 0 · 中 0 · 高 0 · 未给出 0'), findsOneWidget);
    });

    // Owner decision 2026-11-05: what "When unsure" goes by is low
    // confidence, and medium only with a printed chain brand (the
    // auto_branding trigger).
    for (final (locale, intro) in const [
      (
        Locale('en'),
        'How sure your AI said it was about each photo meal. "When unsure" '
            'looks up low-confidence restaurant meals, and medium-confidence '
            "ones that show a chain's brand.",
      ),
      (
        Locale('zh'),
        'AI 对每餐照片估算的把握程度。「不确定时」会查询把握低的餐厅餐，'
            '以及把握中等且印有连锁品牌的餐厅餐。',
      ),
    ]) {
      testWidgets('the confidence counts say what "When unsure" looks up '
          '($locale)', (tester) async {
        await pump(tester,
            diag: const RestaurantLookupsDiagnostics(today: 0, cap: 20),
            counts: (low: 2, medium: 5, high: 9, unknown: 1),
            locale: locale);
        expect(
            find.descendant(
                of: find.byKey(const Key('diagConfidence')),
                matching: find.text(intro)),
            findsOneWidget);
      });
    }

    testWidgets('no assist (tests, the background engine): no section',
        (tester) async {
      await pump(tester);
      expect(find.byKey(const Key('diagRestaurantLookups')), findsNothing);
      expect(find.byKey(const Key('diagConfidence')), findsNothing);
    });

    testWidgets('a section whose read fails is left out', (tester) async {
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          home: DiagnosticsScreen(
        diagnostics: _diag(),
        loadBackgroundRuns: () async => const [],
        loadLateImports: () async => null,
        loadGlassesChecks: () async => const [],
        loadRestaurantLookups: () async => throw StateError('disk'),
        loadConfidence: () async => throw StateError('db'),
      )));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('diagRestaurantLookups')), findsNothing);
    });

    for (final locale in [const Locale('en'), const Locale('zh')]) {
      testWidgets('fits a 320-pt phone at 2x text ($locale)', (tester) async {
        await pump(tester,
            diag: RestaurantLookupsDiagnostics(
                today: 3, cap: 20, decisions: decisions),
            counts: (low: 12, medium: 25, high: 109, unknown: 31),
            locale: locale,
            size: const Size(320, 8000),
            scale: 2);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('diagRestaurantLookups')), findsOneWidget);
      });
    }

    test('confidence counts: photo food meals only, unknown when unsaid', () {
      Meal m(String source, Map<String, dynamic> a) => Meal(
          id: 1,
          date: '2026-10-24',
          time: '12:00 PM',
          timestamp: '2026-10-24T12:00:00',
          source: source,
          analysis: a);
      final counts = confidenceCounts([
        m(MealSource.appWatch, {'is_food': true, 'estimate_confidence': 'low'}),
        m(MealSource.appPhoto, {'is_food': true, 'estimate_confidence': 'high'}),
        m(MealSource.appWatch,
            {'is_food': true, 'estimate_confidence': 'medium'}),
        m(MealSource.appWatch, {'is_food': true}),
        m(MealSource.appWatch, {'is_food': true, 'estimate_confidence': 'meh'}),
        m(MealSource.appWatch,
            {'is_food': false, 'estimate_confidence': 'low'}),
        m(MealSource.manualText,
            {'is_food': true, 'estimate_confidence': 'low'}),
        m(MealSource.appManual,
            {'is_food': true, 'estimate_confidence': 'low'}),
      ]);
      expect(counts, (low: 1, medium: 1, high: 1, unknown: 2));
    });

    test('a decision line names no restaurant or place: the entry has none',
        () {
      final l = AppLocalizationsEn();
      final line = restaurantDecisionLine(l, decisions[0]);
      expect(line, '${localStamp(decisions[0].at)} · not_grounded · '
          '540 → 590 kcal · Claude (server)');
      // The log entry's JSON has exactly these fields.
      expect(decisions[0].toJson().keys.toSet(),
          {'at', 'code', 'old_kcal', 'new_kcal', 'provider'});
    });
  });
}

// settings-4: Connect Claude showed English lines in the Chinese UI. The
// analyzer's start and complete calls returned the server's own English
// reasons (claude_auth.py), 'Server answered HTTP 503.' for a missing CLI
// or a refused key, and 'Could not reach the server.' for anything thrown,
// a Flask HTML 500 included: a server that answered was called
// unreachable. The page showed each verbatim. Now the analyzer tells each
// failure apart, in English like its other lines, and the page words it
// in the app's language; an unknown server reason is shown only after a
// lead of the page's.
//
// Production wiring: the real AppSettings behind createSettingsStore, the
// real ServerAnalyzer's startClaudeAuth and completeClaudeAuth, and a
// MockClient answering with the exact bodies the Flask routes send.
import 'dart:convert';
import 'dart:io' show File, HandshakeException, OSError;

import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/screens/settings/subscription_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../analyzer/server_analyzer_test.dart' show serverSettings;

/// What the Flask routes answer (telegram_bot.py api_claude_auth_*).
http.Response _json(Object body, int status) => http.Response(
    jsonEncode(body), status,
    headers: {'content-type': 'application/json; charset=utf-8'});

http.Response _startFailed(String reason) =>
    _json({'error': 'start_failed', 'reason': reason}, 502);

http.Response _completeFailed(String reason) =>
    _json({'error': 'complete_failed', 'reason': reason}, 502);

final _ok = _json({'ok': true, 'url': 'https://claude.ai/oauth/authorize?x=1'},
    200);

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final zh = lookupAppLocalizations(const Locale('zh'));

  /// The snackbar Connect Claude ends with, in [locale], when the server
  /// answers start with [onStart] and complete with [onComplete].
  /// [key]: the saved upload key; [sent] collects the requests made,
  /// [opened] the addresses opened; [allowed]: whether sharing with the
  /// server was allowed already.
  Future<String> connect(WidgetTester tester,
      {required Locale locale,
      required Future<http.Response> Function() onStart,
      Future<http.Response> Function()? onComplete,
      String key = 'upload-key',
      List<http.BaseRequest>? sent,
      List<Uri>? opened,
      bool allowed = true}) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final s = await serverSettings(key: key, allowed: allowed);
    final analyzer = ServerAnalyzer(s,
        normalizer: (b) async => b,
        sleep: (_) async {},
        client: MockClient((req) async {
          sent?.add(req);
          return req.url.path.endsWith('/start') ? onStart() : onComplete!();
        }));
    await tester.pumpWidget(MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SubscriptionProviderPage(
        settings: createSettingsStore(s),
        startClaudeAuth: analyzer.startClaudeAuth,
        completeClaudeAuth: analyzer.completeClaudeAuth,
        openUrl: (url) async {
          opened?.add(url);
          return true;
        },
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('connectClaudeButton')));
    // Fixed pumps: the busy spinner animates while the dialog is up.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    if (onComplete != null) {
      await tester.enterText(
          find.byKey(const Key('claudeAuthCodeField')), 'abc#state');
      await tester.tap(find.byKey(const Key('claudeAuthSubmit')));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }
    final bar = find.descendant(
        of: find.byType(SnackBar), matching: find.byType(Text));
    expect(bar, findsOneWidget);
    return tester.widget<Text>(bar).data!;
  }

  /// No English word of four letters or more: the line is Chinese (the
  /// https and HTTP names and Claude aside).
  Matcher noEnglish = isNot(matches(RegExp(
      r'\b(?!(?:https|HTTP|Claude|Anthropic)\b)[A-Za-z]{4,}\b')));

  final cases = <(String, Future<http.Response> Function(), String Function(AppLocalizations))>[
    (
      'the CLI is missing (503 claude_cli_missing)',
      () async => _json({'error': 'claude_cli_missing'}, 503),
      (l) => l.connectCliMissing,
    ),
    (
      'a wrong upload key (401 Unauthorized)',
      () async => _json({'error': 'Unauthorized'}, 401),
      (l) => l.connectKeyRejected,
    ),
    (
      'a dropped connection',
      () async => throw http.ClientException('Connection reset by peer'),
      (l) => l.connectUnreachable,
    ),
    (
      'a Flask HTML 500: the server answered',
      () async => http.Response('<!doctype html><title>500</title>', 500,
          headers: {'content-type': 'text/html'}),
      (l) => l.connectServerAnswered('500'),
    ),
    (
      'an empty 502 from the proxy in front of a stopped server',
      () async => http.Response('', 502),
      (l) => l.connectServerAnswered('502'),
    ),
    (
      'a sign-in replaced by a newer one',
      () async => _startFailed('a newer sign-in (or a cancel) replaced this '
          'one before its link was ready'),
      (l) => l.connectExpired,
    ),
    (
      // Review of the settings lane: the server has no route that answers
      // 404 (claude_auth routes since 2026-07-26), so a 404 is the address
      // ('…/api' saved by an older app, or another web server there), not
      // "Check that it is running and up to date".
      'Flask\'s HTML 404: the address leads to no Connect Claude',
      () async => http.Response('<!doctype html><title>404 Not Found</title>',
          404, headers: {'content-type': 'text/html; charset=utf-8'}),
      (l) => l.errBadServerAddress,
    ),
    (
      'a certificate that fails verification',
      () async => throw const HandshakeException('Handshake error in client',
          OSError('CERTIFICATE_VERIFY_FAILED: certificate has expired')),
      (l) => l.connectCertificateFailed,
    ),
  ];

  for (final (name, onStart, line) in cases) {
    for (final (locale, l) in [
      (const Locale('zh'), zh),
      (const Locale('en'), en),
    ]) {
      testWidgets('start: $name (${locale.languageCode})', (tester) async {
        final shown = await connect(tester, locale: locale, onStart: onStart);
        expect(shown, line(l));
        if (locale.languageCode == 'zh') expect(shown, noEnglish);
      });
    }
  }

  for (final (name, reason, line) in [
    (
      'a wrong code',
      'sign-in failed — the code was not accepted',
      (AppLocalizations l) => l.connectCodeRejected,
    ),
    (
      'a code that does not look like one',
      'that does not look like a valid code',
      (AppLocalizations l) => l.connectCodeRejected,
    ),
    (
      'an expired sign-in',
      'the sign-in expired — start again',
      (AppLocalizations l) => l.connectExpired,
    ),
    (
      'no sign-in in progress',
      'no sign-in in progress — start again',
      (AppLocalizations l) => l.connectExpired,
    ),
  ]) {
    testWidgets('complete: $name (zh)', (tester) async {
      final shown = await connect(tester,
          locale: const Locale('zh'),
          onStart: () async => _ok,
          onComplete: () async => _completeFailed(reason));
      expect(shown, line(zh));
      expect(shown, noEnglish);
    });
  }

  // Hunt r2setup-2: a saved upload key with a character no request can
  // carry (a zero-width space from a copy). dart:io refused the header,
  // and the page said it could not reach the server. Nothing is sent now,
  // and the page says to copy the key again, in the app's language.
  // Review of the setup lane: said before the sharing question, as a key
  // saved for another address is: Allow could only lead to this line.
  for (final (locale, l) in [
    (const Locale('zh'), zh),
    (const Locale('en'), en),
  ]) {
    testWidgets('start: an upload key no request can carry is said first, '
        'asking nothing (${locale.languageCode})', (tester) async {
      final sent = <http.BaseRequest>[];
      final shown = await connect(tester,
          locale: locale,
          onStart: () async => _ok,
          key: 'k1234567890abc\u200bdef',
          sent: sent,
          allowed: false);
      expect(find.byKey(const Key('aiConsentDialog')), findsNothing);
      expect(shown, l.errServerKeyUnsendable);
      if (locale.languageCode == 'zh') expect(shown, noEnglish);
      expect(sent, isEmpty);
    });
  }

  // The page that opens is called Anthropic's in the dialog after it, so a
  // server must not choose another: a copy of the sign-in page would get
  // the user's password.
  for (final link in [
    'https://claude-login.example/oauth/authorize',
    'http://claude.ai.example/oauth/authorize',
    'tel:+15550100',
    'https://claude.ai:oauth', // does not parse
  ]) {
    testWidgets('start: an address that is not Anthropic\'s opens nothing and '
        'asks for no code: $link', (tester) async {
      for (final (locale, l) in [
        (const Locale('zh'), zh),
        (const Locale('en'), en),
      ]) {
        final opened = <Uri>[];
        final shown = await connect(tester,
            locale: locale,
            onStart: () async => _json({'ok': true, 'url': link}, 200),
            opened: opened);
        expect(shown, l.connectNotAnthropic);
        if (locale.languageCode == 'zh') expect(shown, noEnglish);
        expect(opened, isEmpty);
        expect(find.byKey(const Key('claudeAuthCodeField')), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('start: Anthropic\'s own address is opened as it was sent',
      (tester) async {
    final opened = <Uri>[];
    await connect(tester,
        locale: const Locale('en'),
        onStart: () async => _ok,
        onComplete: () async => _json({'ok': true}, 200),
        opened: opened);
    expect(opened, [Uri.parse('https://claude.ai/oauth/authorize?x=1')]);
  });

  test('connectClaudeErrorText words the analyzer\'s unsendable-key line',
      () {
    expect(connectClaudeErrorText(en, kServerKeyUnsendableMessage),
        en.errServerKeyUnsendable);
    expect(connectClaudeErrorText(zh, kServerKeyUnsendableMessage),
        zh.errServerKeyUnsendable);
  });

  testWidgets('an unknown server reason is shown after a lead in the '
      'app\'s language', (tester) async {
    final shown = await connect(tester,
        locale: const Locale('zh'),
        onStart: () async =>
            _startFailed('the CLI did not produce a sign-in URL'));
    expect(shown,
        zh.connectFailedReason('the CLI did not produce a sign-in URL'));
    expect(shown, startsWith('无法连接 Claude'));
  });

  testWidgets('control: a success still says Claude is connected',
      (tester) async {
    final shown = await connect(tester,
        locale: const Locale('zh'),
        onStart: () async => _ok,
        onComplete: () async => _json({'ok': true}, 200));
    expect(shown, zh.connectDone);
  });

  test('the analyzer: a server that answered is not called unreachable, '
      'and a refused key is not "HTTP 401"', () async {
    final s = await serverSettings(allowed: true);
    ServerAnalyzer at(http.Response r) => ServerAnalyzer(s,
        normalizer: (b) async => b, client: MockClient((_) async => r));
    final html500 = at(http.Response('<html>500</html>', 500));
    expect((await html500.startClaudeAuth()).error,
        'Server answered HTTP 500.');
    expect(await html500.completeClaudeAuth('x'), 'Server answered HTTP 500.');
    final refused = at(_json({'error': 'Unauthorized'}, 401));
    expect((await refused.startClaudeAuth()).error,
        kConnectKeyRejectedMessage);
    expect(await refused.completeClaudeAuth('x'), kConnectKeyRejectedMessage);
    final noUrl = at(_json({'ok': true}, 200));
    expect((await noUrl.startClaudeAuth()).error, 'Server answered HTTP 200.');
    final notFound = at(http.Response('<html>404</html>', 404));
    for (final error in [
      (await notFound.startClaudeAuth()).error,
      await notFound.completeClaudeAuth('x'),
    ]) {
      expect(error, allOf(contains('server address'), contains('HTTP 404')));
    }
  });

  // The twin: the app tells the server's sign-in failures apart by their
  // words (claude_auth.py sends no code of its own for each). A reworded
  // reason there must fail here, not fall back to the raw English line.
  test('every reason the app words is one claude_auth.py still sends', () {
    final source = File('../claude_auth.py').readAsStringSync();
    for (final reason in [
      'sign-in failed — the code was not accepted',
      'that does not look like a valid code',
      'the sign-in expired — start again',
      'no sign-in in progress — start again',
      'a newer sign-in (or a cancel) replaced this ',
    ]) {
      expect(source, contains(reason));
    }
    final routes = File('../telegram_bot.py').readAsStringSync();
    expect(routes, contains('{"error": "claude_cli_missing"}), 503'));
    expect(routes, contains('{"error": "Unauthorized"}), 401'));
  });
}

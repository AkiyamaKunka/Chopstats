// The https switch for the user's own server (core/server_transport.dart):
// the owner's decision (2026-11-13) is to refuse plain http everywhere, so
// it ships ON; the rules below hold in both positions, and the release
// rule (no loopback exception) is pinned with debugBuild: false.
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/core/setup_link.dart' show parseSetupLink;
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => debugRequireHttpsServerOverride = null);

  // THE pin: the only test that fails when kRequireHttpsServer is flipped.
  // Every other test of the switch sets debugRequireHttpsServerOverride
  // and covers both positions.
  test('the switch ships on: plain http is refused (owner, 2026-11-13)', () {
    expect(kRequireHttpsServer, isTrue);
    expect(requireHttpsServer, isTrue);
  });

  test('the override wins over the const, both ways', () {
    debugRequireHttpsServerOverride = false;
    expect(requireHttpsServer, isFalse);
    debugRequireHttpsServerOverride = true;
    expect(requireHttpsServer, isTrue);
  });

  test('an http:// address is cleartext, in any letter case', () {
    expect(isCleartextServerUrl('http://10.0.0.5'), isTrue);
    expect(isCleartextServerUrl('  HTTP://h.example:5000 '), isTrue);
    expect(isCleartextServerUrl('https://h.example'), isFalse);
    expect(isCleartextServerUrl(''), isFalse);
    expect(isCleartextServerUrl('h.example'), isFalse);
  });

  test('loopback is localhost, 127.0.0.0/8 and ::1 only', () {
    for (final url in [
      'http://localhost:5000',
      'http://LOCALHOST',
      'http://127.0.0.1:5000',
      'http://127.8.9.10',
      'http://[::1]:8080',
    ]) {
      expect(isLoopbackServerUrl(url), isTrue, reason: url);
    }
    for (final url in [
      'http://10.0.0.5',
      'http://127.0.0.1.example.com',
      'http://localhost.example.com',
      'http://128.0.0.1',
      'http://[::2]',
      '',
    ]) {
      expect(isLoopbackServerUrl(url), isFalse, reason: url);
    }
  });

  group('switch ON (the shipped value)', () {
    test('everything that is not https:// is refused, in a release build',
        () {
      for (final url in [
        'http://10.0.0.5',
        'HTTP://h.example',
        ' http://h.example:5000/ ',
        'http://127.0.0.1:5000',
        'http://localhost',
        '10.0.0.5:5000',
        'h.example',
        'ftp://h.example',
      ]) {
        expect(serverAddressRefused(url, require: true, debugBuild: false),
            isTrue,
            reason: url);
      }
    });

    test('https:// passes, and an empty address is not "refused" (it is '
        'missing, said on its own)', () {
      for (final url in ['https://h.example', ' HTTPS://10.0.0.5:8443 ', '']) {
        expect(serverAddressRefused(url, require: true, debugBuild: false),
            isFalse,
            reason: url);
      }
    });

    test('a debug build keeps http:// to this device only', () {
      expect(
          serverAddressRefused('http://127.0.0.1:5000',
              require: true, debugBuild: true),
          isFalse);
      expect(
          serverAddressRefused('http://localhost:5000',
              require: true, debugBuild: true),
          isFalse);
      expect(
          serverAddressRefused('http://10.0.0.5',
              require: true, debugBuild: true),
          isTrue);
      expect(
          serverAddressRefused('localhost:5000',
              require: true, debugBuild: true),
          isTrue,
          reason: 'no scheme: not an http:// address at all');
    });

    test('without require:, it reads the switch', () {
      debugRequireHttpsServerOverride = true;
      expect(serverAddressRefused('http://10.0.0.5'), isTrue);
      debugRequireHttpsServerOverride = false;
      expect(serverAddressRefused('http://10.0.0.5'), isFalse);
    });
  });

  group('switch OFF', () {
    test('nothing is refused', () {
      for (final url in ['http://10.0.0.5', 'h.example', 'https://h']) {
        expect(serverAddressRefused(url, require: false, debugBuild: false),
            isFalse,
            reason: url);
      }
    });
  });

  test('the refusal line names the server address (user state, the photo '
      'kept) and is recognised', () {
    expect(kServerNeedsHttpsMessage.toLowerCase(), contains('server address'));
    expect(isServerNeedsHttpsMessage(kServerNeedsHttpsMessage), isTrue);
    expect(isServerNeedsHttpsMessage('Could not reach the server.'), isFalse);
    expect(isServerNeedsHttpsMessage(null), isFalse);
  });

  // settings-5: the line for a server certificate that fails verification
  // is recognised, and until the app has a line of its own for it, it is
  // read as a network problem the photo is kept through (in the app's
  // language), never as the key or the address.
  test('the certificate line is recognised, and read as network', () {
    final line = serverCertificateMessage('203.0.113.7');
    expect(isServerCertificateMessage(line), isTrue);
    expect(
        isServerCertificateMessage(
            '$line (CERTIFICATE_VERIFY_FAILED: certificate has expired)'),
        isTrue);
    expect(isServerCertificateMessage('Could not reach the server.'), isFalse);
    expect(isServerCertificateMessage(serverNotHttpsMessage('h.example')),
        isFalse);
    expect(isServerCertificateMessage(null), isFalse);
    expect(classifyAnalysisError(line), AnalysisErrorKind.network);
    expect(
        classifyAnalysisError(
            '$line (CERTIFICATE_VERIFY_FAILED: certificate has expired)'),
        AnalysisErrorKind.network);
  });

  // The app appends /api/… to the address as typed: a query or a fragment
  // swallows that path, and every photo went to the server's root, a 404
  // (settings-2). The setup link refuses these addresses
  // (core/setup_link.dart); so does the address field now.
  test('an address that cannot carry the app\'s requests is unusable', () {
    for (final url in [
      'https://10.0.0.5:5OOO', // a letter O in the port
      'https://[::1',
      'https://my.server.example/?',
      'https://my.server.example?x=1',
      'https://my.server.example#top',
      'https://my.server.example/#',
    ]) {
      expect(serverAddressUnusable(url), isTrue, reason: url);
    }
    for (final url in [
      '', // "no address" is said on its own
      'https://my.server.example',
      'https://my.server.example/',
      ' https://my.server.example ',
      'https://203.0.113.5:8443',
      'https://[2001:db8::1]:8443',
      // A path is left alone: a server behind a path-prefixed proxy is
      // reached that way.
      'https://my.server.example/chopstats',
      // No host yet, on the way to another address: the key field's case.
      'https://',
    ]) {
      expect(serverAddressUnusable(url), isFalse, reason: url);
    }
  });

  // Hunt r2setup-2: a port no socket can use passed as an address. dart:io
  // throws at the connect ('Invalid port'), and the analyzer took that for
  // a dropped connection: three tries and 15 s of waits per photo, at every
  // scan, under a "network" line. It is an address no request can be built
  // on now, with the analyzer's address line, the paused automatic scan
  // and the field's refusal. A port past any integer made Uri.port throw.
  // Port 0 stays usable: dart:io sends to the scheme's own port for it.
  test('a port above 65535, or past any integer, is unusable', () {
    for (final url in [
      'https://h.example:65536',
      'https://h.example:99999',
      'https://10.0.0.7:123456',
      'https://h.example:99999999999999999999',
      'https://[2001:db8::1]:70000',
    ]) {
      expect(serverAddressUnusable(url), isTrue, reason: url);
      expect(serverAddressFieldRefuses(url), isTrue, reason: url);
    }
    for (final url in [
      'https://h.example:1',
      'https://h.example:65535',
      'https://[2001:db8::1]:65535',
      'https://h.example:0',
    ]) {
      expect(serverAddressUnusable(url), isFalse, reason: url);
    }
  });

  // Hunt r4input2-2: a host with a character no DNS name or IP holds (a
  // zero-width space from a paste, a space, the Chinese keyboard's
  // full-width colon, full stop or digits, a non-ASCII letter: dart:io
  // sends no punycode) was saved and counted usable. Uri percent-encodes
  // these into the host ('chop.example.com%E2%80%8B'), dart:io looked that
  // name up, and every photo failed as a dropped connection, retried at
  // every scan. An IPv6 literal and its %25 zone are left alone.
  test('a host no DNS name or IP can be is unusable', () {
    for (final url in [
      'https://chop.example.com\u200b',
      'https://203.0.113.5：8443',
      'https://chop。example.com',
      'https://２０３.0.113.5:8443',
      'https://chop example.com',
      'https://bücher.example',
      'https://chop.example.com\u200b/prefix',
    ]) {
      expect(Uri.parse(url).host, contains('%'), reason: url);
      expect(serverAddressRefused(url, require: true), isFalse, reason: url);
      expect(serverAddressUnusable(url), isTrue, reason: url);
      expect(serverAddressFieldRefuses(url), isTrue, reason: url);
    }
    for (final url in [
      'https://[::1]:8443',
      'https://[fe80::1%25en0]:8443',
      'https://user:p%40ss@chop.example.com',
      'https://my_server.lan',
      'https://chop.example.com/prefix',
      'https://chop.example.com/a%20b',
      'https://203.0.113.5:8443',
      'https://CHOP.Example.com',
    ]) {
      expect(serverAddressUnusable(url), isFalse, reason: url);
      expect(serverAddressFieldRefuses(url), isFalse, reason: url);
    }
  });

  // Review of hunt r4input2-2: an invisible character a copy picks up (a
  // zero-width space, a word joiner, a direction mark) after the '/' of
  // 'https://10.0.0.7/' lands in the path, which these rules take as a
  // proxy prefix: it was saved and counted usable, and every photo went to
  // '/%E2%80%8B/api/analyze_photo', a 404 that failed it for good, while
  // the field showed only the address. No real prefix holds one. A path
  // whose escapes are not UTF-8 ('/%E2', a cut paste) threw a
  // FormatException out of serverAddressFieldRefuses, as the field was
  // saved or the page built over a saved one.
  test('a path holding an invisible character, or escapes that are not '
      'UTF-8, is unusable', () {
    for (final url in [
      'https://10.0.0.7/\u200b',
      'https://chop.example.com/chop\u200b',
      'https://chop.example.com/\u2060chop',
      'https://chop.example.com/\u200e',
      'https://chop.example.com/\ufeffchop',
      'https://chop.example.com/%E2%80%8B',
      'https://chop.example.com/%E2',
    ]) {
      expect(serverAddressRefused(url, require: true), isFalse, reason: url);
      expect(serverAddressUnusable(url), isTrue, reason: url);
      expect(serverAddressFieldRefuses(url), isTrue, reason: url);
    }
    for (final url in [
      'https://chop.example.com/chop',
      'https://chop.example.com/a%20b',
      'https://chop.example.com/路径',
      'https://chop.example.com/%E8%B7%AF',
    ]) {
      expect(serverAddressUnusable(url), isFalse, reason: url);
      expect(serverAddressFieldRefuses(url), isFalse, reason: url);
    }
  });

  // The same copy leaves the invisible character at either end of the
  // field's text far more often than inside it: in front of 'https://' the
  // address was refused as "Needs https://" under a field that showed
  // https://; after the address it was saved into the path (above). The
  // field drops them at the ends, as it drops spaces; one inside is left
  // for the rules to refuse.
  test('the field drops the invisible characters a copy leaves at its ends',
      () {
    for (final (typed, kept) in [
      ('https://10.0.0.7/\u200b', 'https://10.0.0.7/'),
      ('\u200bhttps://10.0.0.7', 'https://10.0.0.7'),
      ('https://10.0.0.7\u200b', 'https://10.0.0.7'),
      (' \u2060 https://10.0.0.7 \u200e\n', 'https://10.0.0.7'),
      ('\ufeff\u202ahttps://10.0.0.7\u202c', 'https://10.0.0.7'),
      (' https://10.0.0.7 ', 'https://10.0.0.7'),
      ('\u200b', ''),
      ('', ''),
      ('https://10.0.\u200b0.7', 'https://10.0.\u200b0.7'),
      ('https://10.0.0.7/\u200bchop', 'https://10.0.0.7/\u200bchop'),
      ('https：//10.0.0.7', 'https：//10.0.0.7'),
      ('https://bücher.example/路径', 'https://bücher.example/路径'),
    ]) {
      expect(serverAddressFromField(typed), kept, reason: typed);
    }
    final pasted = serverAddressFromField('\u200bhttps://h.example');
    expect(serverAddressRefused(pasted, require: true), isFalse);
  });

  // Hunt r2setup-2: what an HTTP header can carry as the upload key, as
  // dart:io checks a header value (printable ASCII, a space, a tab). A key
  // with anything else never left the phone, and the failure read as a
  // network problem.
  test('serverKeySendable: what dart:io puts in a header', () {
    for (final k in [
      'upload-key',
      'Ab3-_xYz9_q-7wE2',
      r'~!@#$%^&*()+=[]{}|;:,.<>?/' "'" '"`',
      'a space', // sent; the server judges the key
      'a\ttab',
      'del\u007f',
    ]) {
      expect(serverKeySendable(k), isTrue, reason: '${k.codeUnits}');
    }
    for (final k in [
      'k1234567890abc\u200bdef', // a zero-width space, from a copy
      'k1234567890abcd\u00e9',
      'k1234567890abc\u0000def',
      'line\nbreak',
      'k\r',
      'no-break\u00a0space',
      '\u{1F511}key',
    ]) {
      expect(serverKeySendable(k), isFalse, reason: '${k.codeUnits}');
    }
    // Its line names the upload key: user state, the photo kept.
    expect(classifyAnalysisError(kServerKeyUnsendableMessage),
        AnalysisErrorKind.noServerKey);
    expect(isServerKeyUnsendableMessage(kServerKeyUnsendableMessage), isTrue);
    for (final other in [
      kServerKeyOtherHostMessage,
      kServerNeedsHttpsMessage,
      serverCertificateMessage('h.example'),
    ]) {
      expect(isServerKeyUnsendableMessage(other), isFalse, reason: other);
    }
    expect(kServerKeyUnsendableMessage, isNot(contains('server address')),
        reason: 'it is the key, not the address');
  });

  // What the address field refuses (settings-2): an address no request can
  // be built on ([serverAddressUnusable]), and a path naming the API —
  // '/api' or '/api/auth_check', the docs' curl URL pasted, less or with
  // its end — which asked POST /api/api/analyze_photo, a 404 burning every
  // photo. Any other path (a server behind a path-prefixed proxy) and
  // user:password@ worked before and are taken as before: refusing them is
  // the owner's call (review of the settings lane). A saved one is still
  // sent to as typed (not [serverAddressUnusable]).
  group('what the address field refuses', () {
    const refused = [
      'https://h.example/api',
      'https://h.example/api/',
      'https://h.example/api/auth_check',
      'https://h.example/API',
      'https://h.example/chopstats/api/auth_check',
      'https://h.example/?',
      'https://h.example#top',
      'https://h.example:5OOO',
      'https://h.example:65536',
      'https://h.example:99999999999999999999',
    ];
    const taken = [
      'https://h.example',
      'https://h.example/', // saved without its '/'
      'https://h.example:8443',
      'https://[2001:db8::1]:8443',
      ' https://h.example ',
      // A server behind a path-prefixed proxy, reached that way today.
      'https://h.example/chopstats',
      'https://h.example/chopstats/',
      'https://h.example/apis',
      // Basic auth in the address, which dart:io sends as such.
      'https://u:p@h.example',
    ];

    test('refused and taken', () {
      for (final url in refused) {
        expect(serverAddressFieldRefuses(url), isTrue, reason: url);
      }
      for (final url in taken) {
        expect(serverAddressFieldRefuses(url), isFalse, reason: url);
      }
      expect(serverAddressFieldRefuses(''), isFalse,
          reason: 'clearing the field is said on its own');
      // On the way to another address: the upload key field's case, which
      // server_key_host_test pins through the field.
      expect(serverAddressFieldRefuses('https://'), isFalse);
      // Sent to as typed when saved before: only the field refuses a path.
      expect(serverAddressUnusable('https://h.example/api'), isFalse);
    });

    test('never more than the setup link refuses', () {
      Uri link(String server) => Uri(
          scheme: 'bitewise',
          host: 'setup',
          queryParameters: {'server': server.trim(), 'key': 'abcdefgh12'});
      for (final url in refused) {
        expect(parseSetupLink(link(url)), isNull, reason: url);
      }
      // The link takes just the server's address: it also refuses a path
      // or user:password@ the field takes.
      expect(parseSetupLink(link('https://h.example/chopstats')), isNull);
      expect(parseSetupLink(link('https://h.example')), isNotNull);
    });
  });

  // Connect Claude opens the address and says the page that opened is
  // Anthropic's.
  group('the sign-in address a server sends for Connect Claude', () {
    test('an https address of Anthropic is opened', () {
      for (final link in [
        'https://claude.ai/oauth/authorize?code=true&client_id=1#x',
        'https://claude.com/cai/oauth/authorize',
        'https://platform.claude.com/oauth/authorize',
        'https://console.anthropic.com/oauth/authorize',
        'HTTPS://Claude.AI/oauth/authorize',
        'https://claude.ai:443/oauth/authorize',
      ]) {
        expect(claudeSignInLink(link), Uri.parse(link), reason: link);
      }
    });

    test('no other address is', () {
      for (final link in [
        'https://claude-login.example/oauth/authorize',
        'https://claude.ai.login.example/oauth/authorize',
        'https://notclaude.ai/oauth/authorize',
        'https://claude-ai/oauth/authorize',
        'http://claude.ai/oauth/authorize',
        'http://claude.ai.example/oauth/authorize',
        // What stands before the @ is a user name.
        'https://claude.ai@login.example/oauth/authorize',
        'https://claude.ai%2f@login.example/oauth/authorize',
        'https://user:word@claude.ai/oauth/authorize',
        'https://claude.ai:8443/oauth/authorize',
        'https://login.example%2f.claude.ai/oauth/authorize',
        r'https://login.example\.claude.ai/oauth/authorize',
        'https://login.example#.claude.ai/oauth/authorize',
        'https://login.example?.claude.ai/oauth/authorize',
        'https://claude\u3002ai/oauth/authorize',
        'https://cl\u0430ude.ai/oauth/authorize', // a Cyrillic letter
        'https://.claude.ai/oauth/authorize',
        'https:claude.ai/oauth/authorize',
        '//claude.ai/oauth/authorize',
        'claude.ai/oauth/authorize',
        'intent://claude.ai/#Intent;scheme=https;package=app.example;end',
        'tel:+15550100',
        'sms:+15550100?body=hi',
        // These two do not parse.
        'https://claude.ai:oauth',
        'http://[',
        '',
      ]) {
        expect(claudeSignInLink(link), isNull, reason: link);
      }
    });
  });
}

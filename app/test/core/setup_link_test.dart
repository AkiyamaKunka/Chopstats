import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/core/setup_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Uri link(String qs) => Uri.parse('bitewise://setup?$qs');
  const key = 'k1234567890abcdef';
  tearDown(() => debugRequireHttpsServerOverride = null);

  test('a well-formed link parses to an origin, the key and the backend', () {
    final l = parseSetupLink(link('server=https%3A%2F%2F10.0.0.7&key=$key'))!;
    expect(l.server, 'https://10.0.0.7');
    expect(l.key, key);
    expect(l.backend, 'claude', reason: 'default');
    expect(l.keyTail, 'cdef');
  });

  test('explicit port and https survive; a trailing slash is dropped', () {
    expect(
        parseSetupLink(link('server=https%3A%2F%2Fh.example%3A8443%2F&key=$key'))!
            .server,
        'https://h.example:8443');
  });

  test('an IPv6 server keeps its brackets', () {
    expect(
        parseSetupLink(link('server=${Uri.encodeQueryComponent('https://[2001:db8::1]:8443')}&key=$key'))!
            .server,
        'https://[2001:db8::1]:8443');
    expect(
        parseSetupLink(link('server=${Uri.encodeQueryComponent('https://[2001:db8::1]')}&key=$key'))!
            .server,
        'https://[2001:db8::1]');
    // A debug build's own loopback, the one http it may use.
    expect(
        parseSetupLink(link('server=${Uri.encodeQueryComponent('http://[::1]:5000')}&key=$key'))!
            .server,
        'http://[::1]:5000');
  });

  test('backend is validated', () {
    expect(parseSetupLink(link('server=https%3A%2F%2Fh&key=$key&backend=glm'))!.backend,
        'glm');
    expect(parseSetupLink(link('server=https%3A%2F%2Fh&key=$key&backend=gemini')),
        isNull);
    expect(parseSetupLink(link('server=https%3A%2F%2Fh&key=$key&backend=GLM'))!
            .backend,
        'glm');
  });

  // Hunt r2setup-3: an empty backend= (scripts/provision_phone.sh wrote one
  // for a blank BACKEND= line) made the whole link "not valid", though a
  // link without the parameter means claude. Empty is left out, as an
  // optional parameter is.
  test('an empty or blank backend= means claude, as a missing one does', () {
    for (final qs in ['backend=', 'backend=%20', 'backend=%20%20']) {
      final uri = link('server=https%3A%2F%2Fh.example&key=$key&$qs');
      expect(parseSetupLink(uri)?.backend, 'claude', reason: qs);
      expect(setupLinkNeedsHttps(uri), isFalse, reason: qs);
    }
    // An http:// server with it is still "needs https", not malformed.
    debugRequireHttpsServerOverride = true;
    final http = link('server=http%3A%2F%2Fh.example&key=$key&backend=');
    expect(parseSetupLink(http), isNull);
    expect(setupLinkNeedsHttps(http), isTrue);
  });

  // Both switch positions: with plain http refused, an http:// variant
  // would be null for that reason alone, so each shape is tried as https
  // too, and with the switch off as http.
  for (final require in [true, false]) {
    test('rejects anything that is not a bare http(s) origin '
        '(https switch ${require ? 'on' : 'off'})', () {
      debugRequireHttpsServerOverride = require;
      for (final bad in [
        'ftp://h', 'h', 'http://', 'http://h/api', 'http://h?x=1', 'http://h#f',
        'http://user:pw@h', 'javascript:alert(1)',
        'https://', 'https://h/api', 'https://h?x=1', 'https://h#f',
        'https://user:pw@h',
      ]) {
        expect(
            parseSetupLink(
                link('server=${Uri.encodeQueryComponent(bad)}&key=$key')),
            isNull,
            reason: bad);
        expect(
            setupLinkNeedsHttps(
                link('server=${Uri.encodeQueryComponent(bad)}&key=$key')),
            isFalse,
            reason: '$bad is malformed, not "needs https"');
      }
    });
  }

  test('rejects short, whitespace-bearing or missing keys', () {
    expect(parseSetupLink(link('server=https%3A%2F%2Fh&key=short')), isNull);
    expect(parseSetupLink(link('server=https%3A%2F%2Fh&key=has%20space12345')),
        isNull);
    expect(parseSetupLink(link('server=https%3A%2F%2Fh')), isNull);
  });

  // Hunt r2setup-2: a port no socket can use (a digit too many in the
  // script's SERVER_URL) was taken, and every request then failed at the
  // connect as a "network" problem, photo after photo. A port past any
  // integer made Uri.port throw out of the parser itself.
  test('a port outside 1-65535 is not an address, and never a throw', () {
    for (final server in [
      'https://h.example:65536',
      'https://h.example:99999',
      'https://10.0.0.7:123456',
      'https://h.example:99999999999999999999',
      'https://[2001:db8::1]:70000',
      'https://h.example:0',
      // Malformed before it is http: not "needs https".
      'http://h.example:65536',
      'http://h.example:99999999999999999999',
    ]) {
      final uri = link('server=${Uri.encodeQueryComponent(server)}&key=$key');
      expect(parseSetupLink(uri), isNull, reason: server);
      expect(setupLinkNeedsHttps(uri), isFalse, reason: server);
    }
    for (final server in [
      'https://h.example:1',
      'https://h.example:65535',
      'https://[2001:db8::1]:65535',
    ]) {
      expect(
          parseSetupLink(
                  link('server=${Uri.encodeQueryComponent(server)}&key=$key'))!
              .server,
          server);
    }
  });

  // Hunt r4input2-2: a host no DNS name or IP holds was taken, and the
  // saved address could reach nothing (Uri percent-encodes the character
  // into the host, which dart:io looks up as written).
  test('a host no DNS name or IP can be is not an address', () {
    for (final server in [
      'https://chop.example.com\u200b',
      'https://203.0.113.5\uff1a8443',
      'https://chop\u3002example.com',
      'https://chop example.com',
      'https://b\u00fccher.example',
      // Malformed before it is http: not "needs https".
      'http://chop.example.com\u200b',
    ]) {
      final uri = link('server=${Uri.encodeQueryComponent(server)}&key=$key');
      expect(parseSetupLink(uri), isNull, reason: server);
      expect(setupLinkNeedsHttps(uri), isFalse, reason: server);
    }
    for (final server in [
      'https://chop.example.com',
      'https://[2001:db8::1]:8443',
      'https://my_server.lan',
    ]) {
      expect(
          parseSetupLink(
                  link('server=${Uri.encodeQueryComponent(server)}&key=$key'))!
              .server,
          server);
    }
  });

  // Review of the setup lane: a percent-escape that is not UTF-8 (the
  // accented-letter key, escaped as Latin-1 %E9 by an encoder that is not
  // UTF-8, or any %FF) made Uri.queryParameters throw out of the parser.
  // The app's link handler had already noted the link, so no "not valid"
  // line came, and the error escaped. It is not a link, as anything
  // malformed is not.
  test('a percent-escape that is not UTF-8 is not a link, and never a throw',
      () {
    for (final qs in [
      'server=https%3A%2F%2Fh.example&key=k1234567890%FFabc',
      'server=https%3A%2F%2Fh.example&key=k1234567890abcd%E9',
      'server=https%3A%2F%2Fh.example%FF&key=$key',
      'server=https%3A%2F%2Fh.example&key=$key&backend=%FF',
      'server=https%3A%2F%2Fh.example&key=$key&x%FF=1',
      'server=http%3A%2F%2Fh.example&key=k1234567890%FFabc',
    ]) {
      for (final require in [true, false]) {
        debugRequireHttpsServerOverride = require;
        expect(parseSetupLink(link(qs)), isNull, reason: '$qs $require');
        expect(setupLinkNeedsHttps(link(qs)), isFalse,
            reason: '$qs $require');
      }
    }
  });

  // Hunt r2setup-2: dart:io refuses a header value with a character
  // outside printable ASCII, so a key carrying one (a zero-width space
  // from a copy, an accented letter, a control character) was saved and
  // then never left the phone: every request failed as a "network"
  // problem. The link takes printable ASCII only, as the server's keys are.
  test('rejects a key with a character no request can carry', () {
    for (final bad in [
      'k1234567890abc\u200bdef', // a zero-width space, from a copy
      'k1234567890abcd\u00e9',
      'k1234567890abc\u0000def',
      'k1234567890abc\u007fdef',
      'k1234567890abc\tdef',
      'k1234567890abc\u00a0def', // a no-break space
    ]) {
      expect(
          parseSetupLink(link('server=https%3A%2F%2Fh'
              '&key=${Uri.encodeQueryComponent(bad)}')),
          isNull,
          reason: '${bad.codeUnits}');
    }
    // The server's own keys (secrets.token_urlsafe) and any other printable
    // ASCII still parse.
    for (final good in [
      'Ab3-_xYz9_q-7wE2Rt5uI8oP0aS1dF4gH6jK',
      r'k1234567890~!@$%^*()+=[]{}|;:,.<>?/',
    ]) {
      expect(
          parseSetupLink(link('server=https%3A%2F%2Fh'
                  '&key=${Uri.encodeQueryComponent(good)}'))!
              .key,
          good);
    }
  });

  group('a plain http:// server (owner decision 2026-11-13)', () {
    setUp(() => debugRequireHttpsServerOverride = true);
    final httpLink = link('server=http%3A%2F%2F10.0.0.7&key=$key');

    test('switch on: refused, and said as "needs https"', () {
      expect(parseSetupLink(httpLink), isNull);
      expect(setupLinkNeedsHttps(httpLink), isTrue);
      final upper = link('server=HTTP%3A%2F%2Fh.example%3A5000&key=$key');
      expect(parseSetupLink(upper), isNull);
      expect(setupLinkNeedsHttps(upper), isTrue);
    });

    test('switch on: a malformed http link is still just invalid', () {
      expect(setupLinkNeedsHttps(link('server=http%3A%2F%2Fh&key=short')),
          isFalse);
      expect(
          setupLinkNeedsHttps(
              link('server=http%3A%2F%2Fh&key=$key&backend=gemini')),
          isFalse);
      expect(setupLinkNeedsHttps(Uri.parse('bitewise://other?server=http%3A%2F%2Fh&key=$key')),
          isFalse);
    });

    test('switch on: https passes and is not "needs https"', () {
      final ok = link('server=https%3A%2F%2F10.0.0.7&key=$key');
      expect(parseSetupLink(ok)!.server, 'https://10.0.0.7');
      expect(setupLinkNeedsHttps(ok), isFalse);
    });

    test('switch on: a debug build (this test run) keeps http:// to this '
        'device', () {
      final local = link('server=http%3A%2F%2F127.0.0.1%3A5000&key=$key');
      expect(parseSetupLink(local)!.server, 'http://127.0.0.1:5000');
      expect(setupLinkNeedsHttps(local), isFalse);
    });

    test('switch off: accepted as before', () {
      debugRequireHttpsServerOverride = false;
      final l = parseSetupLink(httpLink)!;
      expect(l.server, 'http://10.0.0.7');
      expect(setupLinkNeedsHttps(httpLink), isFalse);
    });
  });

  test('wrong scheme or host is not a setup link at all', () {
    expect(parseSetupLink(Uri.parse('https://setup?server=http%3A%2F%2Fh&key=$key')),
        isNull);
    expect(parseSetupLink(Uri.parse('bitewise://other?server=http%3A%2F%2Fh&key=$key')),
        isNull);
  });

  test('only the bitewise scheme counts as ours, case-insensitively', () {
    expect(isSetupLinkScheme(link('server=http%3A%2F%2Fh&key=$key')), isTrue);
    expect(isSetupLinkScheme(Uri.parse('BITEWISE://setup?key=$key')), isTrue);
    // The iOS share extension's hand-off to the host app (receive_sharing_intent).
    expect(
        isSetupLinkScheme(
            Uri.parse('ShareMedia-dev.calorietracker.calorieTracker:share')),
        isFalse);
    expect(isSetupLinkScheme(Uri.parse('https://setup?key=$key')), isFalse);
  });
}

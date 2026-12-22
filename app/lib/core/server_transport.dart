/// How the app talks to the user's OWN server: only over https://.
///
/// A plain http:// address carries the meal photos, the typed meal text
/// and the X-API-Key upload key across the network unencrypted (sweep
/// finding P0 read them off the socket). Google Play's User Data policy
/// asks for modern cryptography such as HTTPS for personal and sensitive
/// data in transit (answer/10144311), and the owner decided on 2026-11-13
/// to refuse plain http everywhere: iPhone, the GitHub APK and Play.
///
/// [kRequireHttpsServer] is that decision, in one place. Every path that
/// reaches the server reads it through [serverAddressRefused]:
/// - ServerAnalyzer (photos, meal text, leftovers, the key test, the
///   Claude sign-in, the server's login and feature checks),
/// - ServerLookupClient (restaurant lookups),
/// - the Garmin fetch,
/// - the setup link (parseSetupLink refuses an http:// server),
/// - Settings › Your own server (an http:// address is not saved, and a
///   saved one shows "needs https"),
/// - the Test AI Provider page (no reachability probe).
///
/// Turned off, the app still sends to an http:// address and says so
/// instead: a line in the consent text and a warning under the address.
///
/// The upload key is bound the same way to the host it was saved for
/// ([serverKeyHostOf]): a request carrying its text to any other host never
/// reaches the network (services/server_http_client.dart), and the server
/// page's key field shows it only at that host ([serverKeyShownAt]).
library;

import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;

/// The one switch: true = nothing is ever sent to an http:// server
/// address (owner decision, 2026-11-13). False brings back the earlier
/// behaviour with a warning: the consent text and the server page say
/// that what is sent travels unencrypted.
const bool kRequireHttpsServer = true;

/// Tests only: runs a test with the switch in the other position. Null
/// (always, outside tests) = [kRequireHttpsServer].
@visibleForTesting
bool? debugRequireHttpsServerOverride;

/// The switch as the app reads it.
bool get requireHttpsServer =>
    debugRequireHttpsServerOverride ?? kRequireHttpsServer;

/// Whether [url] is a plain http:// address (any letter case, spaces
/// around it ignored).
bool isCleartextServerUrl(String url) {
  final t = url.trim().toLowerCase();
  return t.startsWith('http://');
}

/// Whether [url]'s host is this device itself: localhost, 127.0.0.0/8 or
/// ::1. Traffic to it never leaves the device.
bool isLoopbackServerUrl(String url) {
  final u = Uri.tryParse(url.trim());
  if (u == null) return false;
  final host = u.host.toLowerCase();
  if (host == 'localhost' || host == '::1') return true;
  final parts = host.split('.');
  return parts.length == 4 &&
      parts.first == '127' &&
      parts.every((p) => int.tryParse(p) != null);
}

/// Whether nothing may be sent to the saved server address [url]: the
/// switch is on, the address is set, and it does not start with
/// https://. An address with no scheme or another one ('10.0.0.5:5000',
/// 'ftp://…') is refused too: the only address the app sends to is an
/// https:// one.
///
/// The one exception: a DEBUG build may use http:// to this device
/// itself (localhost, 127.x.x.x, ::1) — a local test server, or one
/// reached through `adb reverse`. A release build never does: [debugBuild]
/// is false there.
bool serverAddressRefused(String url,
    {bool? require, bool debugBuild = kDebugMode}) {
  if (!(require ?? requireHttpsServer)) return false;
  final t = url.trim();
  if (t.isEmpty) return false; // "no address" is said on its own
  if (t.toLowerCase().startsWith('https://')) return false;
  if (debugBuild && isCleartextServerUrl(t) && isLoopbackServerUrl(t)) {
    return false;
  }
  return true;
}

/// Whether the server address [url] cannot carry the app's requests: it is
/// set, and it does not parse as a web address ('…:5OOO', a letter O in the
/// port), names a port no socket can use (above 65535, a digit too many,
/// which dart:io refused at the connect while the analyzer retried every
/// photo as a dropped connection: hunt r2setup-2), names a host no DNS name
/// or IP holds ([_hostUsable]: a zero-width space from a paste, a space,
/// the Chinese keyboard's full-width colon, full stop or digits, a
/// non-ASCII letter; hunt r4input2-2), has a path that holds an invisible
/// character or escapes that are not UTF-8 ([_pathUsable]), or it carries
/// a query (?…) or a fragment (#…). The app appends
/// /api/… to the address as typed, so a query or a fragment swallows that
/// path: every photo went to the server's root and came back a 404. The
/// setup link refuses these (core/setup_link.dart), and the address field
/// does too. To one saved before, ServerAnalyzer sends nothing (photos,
/// text, the key check, Connect Claude, the sign-in state), the automatic
/// scan does not run (AppSettings.autoAnalysisBadAddress), and Test AI
/// provider stops at its first check; the restaurant lookups and the
/// Garmin fetch still build their URLs on it, so they reach the same
/// host's root and read its 404 (review of the settings lane: theirs to
/// follow). Any other path is left alone: a server behind a path-prefixed
/// proxy is reached that way. An address that is not https:// has its own rule
/// ([serverAddressRefused]), and one that names no host yet ('https://', on
/// the way to another address) is the upload key field's case
/// ([serverKeyShownAt]).
bool serverAddressUnusable(String url) {
  final t = url.trim();
  if (t.isEmpty) return false; // "no address" is said on its own
  final u = Uri.tryParse(t);
  return u == null ||
      u.hasQuery ||
      u.hasFragment ||
      !_portUsable(u) ||
      !_hostUsable(u) ||
      !_pathUsable(u);
}

/// Whether [u]'s path is one a proxy prefix can be: its escapes are UTF-8,
/// and it holds no invisible character ([_isInvisibleMark]). A copy leaves
/// a zero-width space after the '/' of 'https://10.0.0.7/' (the field drops
/// one at its ends now: [serverAddressFromField]); saved before, it sent
/// every photo to '/%E2%80%8B/api/analyze_photo', a 404 that failed it for
/// good, while the field showed only the address. A path whose escapes
/// are not UTF-8 ('/%E2', a cut paste) threw out of
/// [serverAddressFieldRefuses] as the field was saved or the page built
/// over a saved one. No real prefix holds either (review of hunt
/// r4input2-2).
bool _pathUsable(Uri u) {
  final String path;
  try {
    path = Uri.decodeComponent(u.path);
  } on FormatException {
    return false;
  } on ArgumentError {
    return false;
  }
  return !path.codeUnits.any(_isInvisibleMark);
}

/// The invisible characters a copy picks up from a web page or a chat: the
/// zero-width space, non-joiner and joiner, the direction marks and
/// embeddings, the word joiner and its kin, and the byte-order mark (the
/// set core/coerce.dart drops from brand text). Each is one UTF-16 code
/// unit, never half of a surrogate pair.
bool _isInvisibleMark(int c) =>
    c == 0x061C ||
    (c >= 0x200B && c <= 0x200F) ||
    (c >= 0x202A && c <= 0x202E) ||
    (c >= 0x2060 && c <= 0x2064) ||
    (c >= 0x2066 && c <= 0x2069) ||
    c == 0xFEFF;

/// What the address field's [text] is checked and saved as: spaces and line
/// breaks around it dropped, and so are the invisible characters a copy
/// leaves at either end ([_isInvisibleMark]: a zero-width space, a word
/// joiner, a direction mark). After 'https://10.0.0.7/' one was saved into
/// the path ([_pathUsable]); in front of 'https://' the field said "Needs
/// https://" under an address that showed https:// (review of hunt
/// r4input2-2). One inside the address is left as typed, for the rules
/// above to refuse.
String serverAddressFromField(String text) {
  var t = text.trim();
  while (t.isNotEmpty) {
    var start = 0;
    var end = t.length;
    while (start < end && _isInvisibleMark(t.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _isInvisibleMark(t.codeUnitAt(end - 1))) {
      end--;
    }
    if (start == 0 && end == t.length) break;
    t = t.substring(start, end).trim();
  }
  return t;
}

/// Whether [u]'s host is one dart:io can look up. Uri percent-encodes
/// every character a host name cannot hold ('chop.example.com%E2%80%8B',
/// '203.0.113.5%EF%BC%9A8443'), and dart:io dials the host as written (no
/// decoding, no punycode), so a '%' in it is a name no DNS lookup finds:
/// every photo failed as a dropped connection and was tried again. An IPv6
/// literal ('[fe80::1%25en0]', its zone) is left alone.
bool _hostUsable(Uri u) => u.host.contains(':') || !u.host.contains('%');

/// Whether [u]'s port, when it names one, is one a socket can use: up to
/// 65535 (dart:io sends port 0 to the scheme's own port). One past any
/// integer ('…:99999999999999999999') parses, and Uri.port throws for it.
bool _portUsable(Uri u) {
  if (!u.hasPort) return true;
  try {
    return u.port <= 65535;
  } on FormatException {
    return false;
  }
}

/// Whether the address field refuses [url] (settings-2): it is set, and
/// no request can be built on it ([serverAddressUnusable]: it does not
/// parse, names a port or a host no request can reach, has an invisible
/// character in its path, or carries a query or a fragment), or its path
/// names the API
/// ('/api', '/api/auth_check': the docs' curl URL pasted, less or with its
/// end), which asked POST /api/api/analyze_photo, a 404 for every photo.
/// The app appends /api/… itself. Any other path (a server behind a
/// path-prefixed proxy) and user:password@ (basic auth, which dart:io
/// sends) are taken, as they were: they worked, and the setup link's
/// stricter "origin only" (core/setup_link.dart) is the owner's call for
/// the field (review of the settings lane). A trailing '/' is fine: it is
/// not saved. One saved before with a path is left alone and still sent to
/// as typed. One that names no host yet ('https://', on the way to another
/// address) is the upload key field's case ([serverKeyShownAt]).
bool serverAddressFieldRefuses(String url) {
  final t = url.trim();
  if (t.isEmpty) return false;
  if (serverAddressUnusable(t)) return true;
  return Uri.parse(t).pathSegments.any((s) => s.toLowerCase() == 'api');
}

/// How the own server's key check begins a line for a server that
/// accepted the upload key but is not ready for the plan picked
/// (ServerAnalyzer.validateKey: a backend not ready, or a server that
/// predates backend selection). Test AI provider tells these apart from a
/// check that reached no verdict on the key (a proxy's 5xx, a timeout, a
/// dropped connection), which says the key was not checked
/// (ui/diagnostics.dart).
const String kServerKeyCheckedLead = 'Server reachable, but';

/// Whether [message] is such a line: the key was accepted.
bool isServerKeyCheckedMessage(String? message) =>
    message != null && message.startsWith(kServerKeyCheckedLead);

/// What the own server is missing before it can run any analysis on the
/// plan picked, out of the words it gives for it (claude_analyzer.py
/// status_label and backend_status): the `reason` of a 503 with no "retry",
/// or the readiness that /api/auth_check lists. [text] is those words, or a
/// line that ends with them after a colon. [gap] is 'off' (the AI is
/// switched off), 'cli' or 'npx' (that command is missing), or 'key' with
/// the [name] of the setting that holds the plan's key.
///
/// Null for any other words: a server that is ready, or an older one, whose
/// 503s without a "retry" mean other things too.
({String gap, String name})? serverSetupGap(String? text) {
  var words = (text ?? '').trim();
  final colon = words.lastIndexOf(': ');
  if (colon >= 0) words = words.substring(colon + 2);
  while (words.endsWith('.')) {
    words = words.substring(0, words.length - 1).trimRight();
  }
  if (words == 'off') return (gap: 'off', name: '');
  if (words == 'enabled, CLI missing') return (gap: 'cli', name: '');
  if (words.startsWith('key set, npx missing')) return (gap: 'npx', name: '');
  final key = RegExp(r'^no key \(([A-Z_]{1,40})\)$').firstMatch(words);
  return key == null ? null : (gap: 'key', name: key.group(1)!);
}

/// What a request to [host] reports when its https certificate fails
/// verification (settings-5): it expired (a 160-hour IP certificate whose
/// renewal failed, docs/SERVER_TLS.md route A), or it is not from an
/// authority the phone trusts (Caddy's own local CA), or it names another
/// host, or the phone's date is wrong. Verification is never turned off;
/// the failure is named, and no request waits it out in place, as a
/// certificate does not verify a few seconds later. It names [host], never
/// "your server": Test AI provider's reachability probe goes through the
/// same client for a provider's own address (ui/diagnostics.dart), where
/// the user may have no server at all (review of the settings lane). Until
/// the app has a line of its own for it, it carries 'network or service',
/// so classifyAnalysisError reads it as a network problem the photo is
/// kept through, in the app's language.
String serverCertificateMessage(String host) =>
    'The https certificate could not be verified for $host (network or '
    'service issue): it may have expired or not be from an authority the '
    "phone trusts, or the phone's date may be wrong.";

/// Whether [message] is a [serverCertificateMessage], with or without the
/// system's own reason after it.
bool isServerCertificateMessage(String? message) =>
    message != null &&
    message.contains('https certificate could not be verified');

/// What a request to [host] reports when what answers there does not speak
/// TLS at all (dart:io names it BoringSSL's WRONG_VERSION_NUMBER): an
/// https:// address on the server's plain http port (http://host:5000 given
/// https:// alone), or a Wi-Fi sign-in page answering in plain text. Like a
/// certificate, the same answer comes back a few seconds later, so no
/// request waits it out in place (review of the settings lane); it carries
/// 'network or service' for the same reason, and names no 'server
/// address', which would read as a saved address nothing is sent to.
String serverNotHttpsMessage(String host) =>
    'No https answer came from $host (network or service issue): the '
    "address may lead to the server's http port, or a Wi-Fi sign-in page "
    'may be answering instead.';

/// Connect Claude's failures (ServerAnalyzer.startClaudeAuth and
/// completeClaudeAuth), in English like the analyzers' other lines. The
/// Connect Claude page words each in the app's language
/// (subscription_page.dart connectClaudeErrorText, settings-4); any other
/// line is the server's own reason (claude_auth.py), shown after a lead of
/// the page's. 'Server answered HTTP 502.' ([connectAnsweredStatusOf]) is a
/// server that answered with nothing to go on: not "could not reach".
const String kConnectUnreachableMessage = 'Could not reach the server.';
const String kConnectKeyRejectedMessage = 'Your server rejected that key.';
const String kConnectCliMissingMessage =
    'The Claude CLI is not installed on your server.';
const String kConnectExpiredMessage =
    'The sign-in expired or was replaced — start again.';
const String kConnectCodeRejectedMessage =
    'The code was not accepted — start again.';

/// The status of a 'Server answered HTTP 502.' line, or null.
String? connectAnsweredStatusOf(String message) =>
    RegExp(r'^Server answered HTTP (\d{3})\.$').firstMatch(message)?.group(1);

/// The sign-in address [link] a server sent for Connect Claude, or null
/// when it is not one of Anthropic's: https, on one of Anthropic's domains
/// or a host under one, with no user name and no port. The app says that
/// the page it opened is Anthropic's, and the user signs in there, so a
/// server that someone else controls must not name another. Open what this
/// returns, not [link]: a browser can read [link] in another way.
Uri? claudeSignInLink(String link) {
  final uri = Uri.tryParse(link);
  if (uri == null || !uri.isScheme('https')) return null;
  if (uri.userInfo.isNotEmpty || uri.hasPort) return null;
  return _anthropicHost.hasMatch(uri.host) ? uri : null;
}

/// All of Anthropic's domains: which one `claude setup-token` prints is up
/// to the version of the tool on the server.
final RegExp _anthropicHost = RegExp(
    r'^(?:[a-z0-9-]+\.)*(?:claude\.ai|claude\.com|anthropic\.com)$');

/// What a send to a refused address reports, in English like the
/// analyzers' other lines. It names the 'server address', so
/// classifyAnalysisError reads it as user state (the photo is kept, not
/// burned), and outcome_text tells it apart by [isServerNeedsHttpsMessage].
const String kServerNeedsHttpsMessage =
    'Your server address does not start with https:// — Chopstats sends '
    'nothing to a plain http:// server. Change it to https:// in Settings.';

/// Whether [message] is [kServerNeedsHttpsMessage].
bool isServerNeedsHttpsMessage(String? message) =>
    message != null && message.contains('sends nothing to a plain http://');

/// Whether an HTTP request can carry [key] as its X-API-Key header, by
/// dart:io's rule for a header value: printable ASCII, a space or a tab,
/// nothing else. dart:io refuses any other before the request leaves the
/// phone, so a key with a zero-width space picked up by a copy, an accented
/// letter or a control character was saved, and every request with it then
/// failed as a dropped connection: three tries and 15 s of waits per
/// photo, at every scan, under a "network" line (hunt r2setup-2).
/// ServerAnalyzer builds no request with such a key and says
/// [kServerKeyUnsendableMessage]; the setup link takes printable ASCII
/// only (core/setup_link.dart).
bool serverKeySendable(String key) =>
    key.codeUnits.every((c) => (c > 0x1F && c < 0x80) || c == 0x09);

/// What a send with a saved upload key no request can carry
/// ([serverKeySendable]) reports, in English like the analyzers' other
/// lines. It names the 'server upload key', so classifyAnalysisError reads
/// it as user state (the photo is kept for the key copied again, with no
/// retry in place), and outcome_text tells it apart by
/// [isServerKeyUnsendableMessage]. It never quotes the key.
const String kServerKeyUnsendableMessage =
    'Your server upload key has a character that cannot be sent in a '
    'request (an invisible space or a letter from a copy, perhaps). Copy '
    'the key again into Settings.';

/// Whether [message] is [kServerKeyUnsendableMessage].
bool isServerKeyUnsendableMessage(String? message) =>
    message != null &&
    message.contains('has a character that cannot be sent');

/// The host an upload key saved for the server address [url] is bound to:
/// its host, lowercased, or null when [url] names none ('', an address
/// with no scheme). The key is only ever sent to that host
/// (services/server_http_client.dart): a key saved for one server never
/// goes to an address typed for another (review of PR 74).
String? serverKeyHostOf(String url) {
  final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
  return host.isEmpty ? null : host;
}

/// Whether the upload key, saved for [keyHost] (AppSettings.serverKeyHost),
/// is for another host than the server address [url]: nothing is sent
/// with it there. False when there is no address to send to.
bool serverKeyForOtherHost(String? keyHost, String url) {
  final host = serverKeyHostOf(url);
  return host != null && keyHost != host;
}

/// Whether the upload key bound to [keyHost] is the server address [url]'s
/// to show and to edit (the server page's key field): bound to its host,
/// or to none yet (a key typed before any address; it binds to the first
/// one saved). Not while it is bound to another host, nor to any host while
/// [url] names none ('' or 'https://'): the text of a key saved for one
/// host is never in the field to be edited into another's key (review of
/// PR 74).
bool serverKeyShownAt(String? keyHost, String url) =>
    keyHost == null || keyHost == serverKeyHostOf(url);

/// What a send whose upload key was saved for another server address
/// reports, in English like the analyzers' other lines. It names the
/// 'server upload key', so classifyAnalysisError reads it as user state
/// (the photo is kept, not burned), and outcome_text tells it apart by
/// [isServerKeyOtherHostMessage].
const String kServerKeyOtherHostMessage =
    'Your server upload key was saved for another server address, and '
    'Chopstats sends it only there. Paste this server\'s upload key in '
    'Settings, or use the saved one for it.';

/// Whether [message] is [kServerKeyOtherHostMessage].
bool isServerKeyOtherHostMessage(String? message) =>
    message != null && message.contains('saved for another server address');

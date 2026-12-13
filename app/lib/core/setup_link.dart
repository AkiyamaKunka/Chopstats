/// One-click server setup (2026-09-28): the phone never types a server
/// address or a 48-character upload key. A link of the form
///
///   `bitewise://setup?server=<http(s) origin>&key=<upload key>[&backend=claude]`
///
/// (backend: claude, glm or doubao; left out, empty or blank means claude)
///
/// arrives via the OS (a QR scanned by the camera, or `devicectl
/// --payload-url` from the Mac) and the app asks ONE question — confirm —
/// before saving. Parsing is pure and strict: anything malformed is
/// rejected rather than guessed, because a crafted link could otherwise
/// point the app's photo uploads at a stranger's server.
///
/// A plain http:// server is refused while the https switch is on
/// (core/server_transport.dart, owner decision 2026-11-13): the app would
/// send it nothing, so it is not set up; [setupLinkNeedsHttps] tells that
/// refusal apart from a malformed link, so the app can say why.
library;

import 'server_transport.dart'
    show serverAddressRefused, serverAddressUnusable;

const Set<String> kSetupBackends = {'claude', 'glm', 'doubao'};

/// The same link arriving again this soon is the same arrival: app_links'
/// link stream also carries the link that cold-started the app, which the
/// initial-link read already delivered (seen with `simctl openurl` on a
/// cold start: two confirmations for one link). A link opened again later
/// asks again.
const Duration setupLinkRepeatWindow = Duration(seconds: 5);

class SetupLink {
  const SetupLink(
      {required this.server, required this.key, required this.backend});

  /// Origin only (scheme://host[:port]); the client appends /api/... itself.
  final String server;
  final String key;
  final String backend;

  /// The last four characters of the key, for the confirmation sheet.
  String get keyTail =>
      key.length <= 4 ? key : key.substring(key.length - 4);
}

/// True only for the app's own `bitewise://` scheme. app_links forwards
/// EVERY URL the OS opens to the app — on iOS that includes the
/// `ShareMedia-<bundle>:share` bounce receive_sharing_intent uses to hand a
/// shared photo from the extension to the host app (Runner/Info.plist) — and
/// those are not setup links at all, so the UI must ignore them silently
/// rather than report a bad link.
bool isSetupLinkScheme(Uri uri) => uri.scheme.toLowerCase() == 'bitewise';

/// Null for anything that is not a well-formed setup link, and for one
/// whose server the app may not send to ([setupLinkNeedsHttps]).
SetupLink? parseSetupLink(Uri uri) {
  final link = _parse(uri);
  if (link == null || serverAddressRefused(link.server)) return null;
  return link;
}

/// Whether [uri] is a well-formed setup link refused only because its
/// server is not https:// (core/server_transport.dart).
bool setupLinkNeedsHttps(Uri uri) {
  final link = _parse(uri);
  return link != null && serverAddressRefused(link.server);
}

SetupLink? _parse(Uri uri) {
  if (!isSetupLinkScheme(uri)) return null;
  if (uri.host.toLowerCase() != 'setup') return null;
  // A percent-escape that is not UTF-8 (%FF, or an accented letter escaped
  // as Latin-1) makes queryParameters throw: not a link, never a throw
  // (review of the setup lane; app.dart's handler said nothing for it).
  final Map<String, String> q;
  try {
    q = uri.queryParameters;
  } on FormatException {
    return null;
  }
  final server = (q['server'] ?? '').trim();
  final key = (q['key'] ?? '').trim();
  // An empty or blank backend= is left out, as an optional parameter is:
  // it meant claude, and the whole link was refused as "not valid" (hunt
  // r2setup-3; scripts/provision_phone.sh wrote one for a blank BACKEND=).
  final givenBackend = (q['backend'] ?? '').trim().toLowerCase();
  final backend = givenBackend.isEmpty ? 'claude' : givenBackend;

  final s = Uri.tryParse(server);
  if (s == null) return null;
  if (s.scheme != 'http' && s.scheme != 'https') return null;
  if (s.host.isEmpty || s.hasQuery || s.fragment.isNotEmpty) return null;
  if (s.path.isNotEmpty && s.path != '/') return null; // origin only
  if (s.userInfo.isNotEmpty) return null;
  // A host no DNS name or IP holds (a zero-width space picked up by a
  // copy, the Chinese keyboard's full-width colon or full stop: hunt
  // r4input2-2) is no address either; saved, it would only pause the
  // automatic scan (core/server_transport.dart serverAddressUnusable).
  if (serverAddressUnusable(server)) return null;
  // A port a socket can use, 1 to 65535: a digit too many in the script's
  // SERVER_URL was taken, and every request then failed at the connect
  // (hunt r2setup-2). Read with care: one past any integer parses, and
  // Uri.port throws for it. Stricter than a saved address on purpose: :0
  // works there (dart:io sends to the scheme's port; serverAddressUnusable
  // takes it), but a link names the port it means, so a :0 in one is a
  // typo and is refused, as scripts/provision_phone.sh refuses it.
  int? port;
  if (s.hasPort) {
    try {
      port = s.port;
    } on FormatException {
      return null;
    }
    if (port < 1 || port > 65535) return null;
  }

  if (key.length < 8 || key.length > 256) return null;
  if (!_keyCharacters.hasMatch(key)) return null;
  if (!kSetupBackends.contains(backend)) return null;

  // An IPv6 host goes back in its brackets: Uri.host drops them, and
  // 'https://2001:db8::1:8443' is not an address.
  final host = s.host.contains(':') ? '[${s.host}]' : s.host;
  final origin = '${s.scheme}://$host${port == null ? '' : ':$port'}';
  return SetupLink(server: origin, key: key, backend: backend);
}

/// What an upload key in a link is made of: printable ASCII, as the
/// server's keys are; no space. A key with anything else (a zero-width
/// space picked up by a copy, an accented letter, a control character) was
/// saved, and no request could carry it in its header: every one failed
/// before it left the phone (hunt r2setup-2; core/server_transport.dart
/// serverKeySendable). Stricter than serverKeySendable on purpose: DEL
/// (0x7F) and a tab can go in a header, and a key saved with one is still
/// sent, but no server key holds one, so a link carrying one is a bad copy
/// and is refused, as scripts/provision_phone.sh refuses it.
final RegExp _keyCharacters = RegExp(r'^[\x21-\x7E]+$');

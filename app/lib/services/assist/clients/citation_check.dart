/// The chain's own domains as a client hands them to a provider's search
/// filter.
///
/// Whether an answer's source counts (a page the search returned, on the
/// chain's own domain, with the published numbers in its text) is not
/// decided here: decideAssist does that for every client
/// (core/restaurant_assist_logic.dart).
library;

import '../../../core/chain_match.dart' show normalizeHost;

final RegExp _scheme = RegExp(r'^https?://', caseSensitive: false);

String _stripWww(String host) =>
    host.startsWith('www.') ? host.substring(4) : host;

/// A table/filter domain in canonical form, or null when it is not a
/// plain ASCII host name (`chipotle.com`, not a URL).
String? canonicalDomain(String raw) {
  var d = raw.trim().replaceFirst(_scheme, '');
  while (d.endsWith('/')) {
    d = d.substring(0, d.length - 1);
  }
  final host = normalizeHost(d);
  return host == null ? null : _stripWww(host);
}

/// [domains] canonicalized, de-duplicated, at most [max] — what a client
/// passes to a provider's domain filter.
List<String> cleanDomains(Iterable<String> domains, {int max = 5}) {
  final out = <String>[];
  for (final d in domains) {
    final c = canonicalDomain(d);
    if (c != null && !out.contains(c)) out.add(c);
    if (out.length >= max) break;
  }
  return out;
}

/// Why the automatic scan (Watch Camera Roll) sends nothing until something
/// changes, what to do about it and when it is next tried: in full in
/// Settings' Photos group, short on Today's photo row.
library;

import '../core/server_transport.dart'
    show serverAddressRefused, serverAddressUnusable;
import '../l10n/app_localizations.dart';
import 'outcome_text.dart'
    show autoScanPausedLine, autoScanPausedNotice, dayTimeLabel;
import 'services.dart' show SettingsStore, serverKeyForOtherAddress;

/// Null while nothing holds the scan, and without a key, which both screens
/// ask for in their own words. Otherwise the scan does not run at all: the
/// own server's address is not https://, or no request can be built on it (a
/// query, a fragment, or it does not parse), or its upload key was saved for
/// another address, so nothing is sent to it. Or it is paused: the daily
/// limit, or a refusal every photo would meet (AppSettings.autoScanHeldKind).
String? autoScanPausedText(AppLocalizations l, SettingsStore s) {
  if (s.provider == 'server' && serverAddressRefused(s.serverBaseUrl)) {
    return l.autoScanNeedsHttps;
  }
  if (s.provider == 'server' && serverAddressUnusable(s.serverBaseUrl)) {
    return l.autoScanBadServerAddress;
  }
  if (serverKeyForOtherAddress(s)) return l.autoScanServerKeyOtherHost;
  final limit = s.isQuotaPaused ? s.quotaPauseUntil : null;
  if (limit != null) {
    return l.autoScanWaiting(l.reasonQuotaPaused, dayTimeLabel(l, limit));
  }
  final until = s.autoScanBlockedUntil;
  if (until == null) return null;
  return autoScanPausedLine(l,
      kind: s.autoScanBlockedKind,
      until: until,
      provider: s.provider,
      serverBackend: s.serverBackend);
}

/// [autoScanPausedText] in the few words Today's row has room for: its title
/// has said that logging is paused, and its button leads to the fix.
String? autoScanPausedShort(AppLocalizations l, SettingsStore s) {
  final full = autoScanPausedText(l, s);
  if (full == null || _nothingCanBeSent(s)) return full;
  final limit = s.isQuotaPaused ? s.quotaPauseUntil : null;
  if (limit != null) return l.todayScanPausedLimit(dayTimeLabel(l, limit));
  final until = s.autoScanBlockedUntil;
  // The own server's key is not an API key: its notice says which it is.
  if (s.autoScanBlockedKind == 'rejectedKey' &&
      s.provider != 'server' &&
      until != null) {
    return l.todayScanPausedKey(dayTimeLabel(l, until));
  }
  return autoScanPausedNotice(l,
          kind: s.autoScanBlockedKind,
          provider: s.provider,
          serverBackend: s.serverBackend) ??
      full;
}

/// The own server's address or key keeps the scan from sending anything.
bool _nothingCanBeSent(SettingsStore s) =>
    s.provider == 'server' &&
        (serverAddressRefused(s.serverBaseUrl) ||
            serverAddressUnusable(s.serverBaseUrl)) ||
    serverKeyForOtherAddress(s);

/// Whether the pause is ended where the key is entered (the own server's
/// address and key on its page), and not by another service or model.
bool autoScanFixIsConnection(SettingsStore s) =>
    _nothingCanBeSent(s) ||
    s.autoScanBlockedKind == 'rejectedKey' ||
    s.autoScanBlockedKind == 'unsendableKey';

/// Where the user ends the pause [autoScanPausedText] tells of; [none] where
/// it ends by itself (the daily limit). A dietary profile that is too long
/// is shortened on its own page.
enum AutoScanFix { none, provider, dietaryProfile }

AutoScanFix autoScanPausedFix(SettingsStore s) {
  if (_nothingCanBeSent(s)) return AutoScanFix.provider;
  if (s.isQuotaPaused && s.quotaPauseUntil != null) return AutoScanFix.none;
  if (s.autoScanBlockedUntil == null) return AutoScanFix.none;
  return s.autoScanBlockedKind == 'profileTooLong'
      ? AutoScanFix.dietaryProfile
      : AutoScanFix.provider;
}

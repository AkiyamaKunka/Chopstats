/// Why the automatic scan (Watch Camera Roll) sends nothing until something
/// changes, what to do about it and when it is next tried: one sentence, the
/// same in Settings' Photos group and on Today's row of waiting photos.
library;

import '../core/server_transport.dart'
    show serverAddressRefused, serverAddressUnusable;
import '../l10n/app_localizations.dart';
import 'outcome_text.dart' show autoScanPausedLine, dayTimeLabel;
import 'services.dart' show SettingsStore, serverKeyForOtherAddress;

/// Whether the way to end the pause [autoScanPausedText] tells of is on the
/// AI Provider page: a key, a model, an address, or Test This Provider.
/// The daily limit ends by itself, and a dietary profile that is too long is
/// shortened on its own page.
bool autoScanFixedInProvider(SettingsStore s) =>
    !s.isQuotaPaused && s.autoScanBlockedKind != 'profileTooLong';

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

/// Where the user ends the pause [autoScanPausedText] tells of; [none] where
/// it ends by itself.
enum AutoScanFix { none, provider, dietaryProfile }

AutoScanFix autoScanPausedFix(SettingsStore s) {
  if (s.provider == 'server' &&
      (serverAddressRefused(s.serverBaseUrl) ||
          serverAddressUnusable(s.serverBaseUrl))) {
    return AutoScanFix.provider;
  }
  if (serverKeyForOtherAddress(s)) return AutoScanFix.provider;
  if (s.isQuotaPaused && s.quotaPauseUntil != null) return AutoScanFix.none;
  if (s.autoScanBlockedUntil == null) return AutoScanFix.none;
  return s.autoScanBlockedKind == 'profileTooLong'
      ? AutoScanFix.dietaryProfile
      : AutoScanFix.provider;
}

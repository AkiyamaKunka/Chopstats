/// Garmin daily summary via the user's own server (spec §9, 2026-08-02).
///
/// The server holds the Garmin session token (garmin.py) and exposes one
/// pure read: POST /api/garmin_daily {date}. This client is deliberately
/// dumb — configured-or-null, available-or-null — because its ONE consumer
/// is a cosmetic line on Today that must never block or error the screen.
/// Today calls the fetch at every reload. The server repeats its answer for
/// a date for 10 minutes, so the fetch keeps the last one as long and sends
/// nothing meanwhile.
library;

import 'dart:async' show TimeoutException;
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/ai_consent.dart' show aiConsentRoute;
import '../core/coerce.dart' show safeNumber;
import '../core/mainland_edition.dart' show mainlandEdition;
import '../core/server_transport.dart' show serverAddressUnusable;
import 'http_reply.dart';
import 'server_http_client.dart' show HttpsOnlyServerClient;
import 'settings/app_settings.dart';

/// One day's activity as Today consumes it.
class GarminDaily {
  const GarminDaily({
    required this.activeCalories,
    required this.steps,
    required this.distanceM,
    required this.activityCount,
    this.signInRefused = false,
  });

  /// No numbers: Garmin no longer accepts the server's sign-in, so none will
  /// come until the owner makes a new one.
  const GarminDaily.signInRefused()
      : this(
            activeCalories: 0,
            steps: 0,
            distanceM: 0,
            activityCount: 0,
            signInRefused: true);
  final double activeCalories;
  final double steps;
  final double distanceM;
  final int activityCount;
  final bool signInRefused;
}

typedef GarminDailyFetch = Future<GarminDaily?> Function(String date);

/// How long a reply is waited for.
const Duration _replyLimit = Duration(seconds: 8);

/// The last request, kept so that the calls after it get its reply instead
/// of sending the same one again.
class _LastRequest {
  _LastRequest(this.what, this.sentAt, this.reply);

  /// The address, the key that may go to it, and the date.
  final (Uri, String?, String) what;
  final DateTime sentAt;
  final Future<http.Response> reply;

  /// How long after [sentAt] the next calls take this reply: 10 minutes once
  /// the server answered, a minute when the request failed, and while it is
  /// out only as long as it is waited for. A server that needs longer than
  /// that finishes all the same, and has its answer ready for a later call.
  Duration holds = _replyLimit;

  bool holdsAt(DateTime now) {
    final age = now.difference(sentAt);
    return !age.isNegative && age < holds; // negative: the clock was set back
  }
}

/// Build the fetch, or return null when the server is not configured —
/// callers treat null-fetch and null-result identically (no line drawn).
///
/// It asks only while the server, on its current plan, is a recipient the
/// user allows: Settings › Stop Sharing with your own server says nothing
/// more is sent there, and this request carries the date and the upload
/// key — Today sent them on every reload after it (review 171). And only
/// at an https:// address while the https switch is on: the request goes
/// through an HttpsOnlyServerClient (server_http_client.dart), which
/// refuses any other (plain http would carry the upload key in clear) and
/// never follows a redirect. A refusal is a failure like any other here:
/// no line today. Nor is anything asked at an address no request can be
/// built on ([serverAddressUnusable]: one an older app saved with a query
/// or a fragment, which would swallow /api/garmin_daily and send the date
/// and the upload key to the server's root; or one that does not parse),
/// as ServerAnalyzer sends nothing there. Nor in the mainland edition, which
/// has no own server.
///
/// All of that is checked at every call, also when the reply kept from the
/// last request ([_LastRequest]) is used instead of a new one: no line shows
/// where nothing would be sent. [clock] is for tests.
GarminDailyFetch makeGarminDailyFetch(AppSettings settings,
    {http.Client? client, DateTime Function()? clock}) {
  final http.Client c = HttpsOnlyServerClient.wrap(client,
      keyFor: settings.serverKeyFor);
  final now = clock ?? DateTime.now;
  _LastRequest? last;
  return (String date) async {
    final base = settings.serverBaseUrl.trim();
    final key = settings.serverApiKey?.trim() ?? '';
    if (mainlandEdition ||
        base.isEmpty ||
        key.isEmpty ||
        serverAddressUnusable(base) ||
        !settings.hasAiConsent(
            aiConsentRoute('server', settings.serverBackend))) {
      last = null; // nothing may be asked, so nothing is kept
      return null;
    }
    _LastRequest? request;
    try {
      final url = Uri.parse('$base/api/garmin_daily');
      // The key as the client above lets it go to that host: none when it
      // was saved for another.
      final what = (url, settings.serverKeyFor(url.host), date);
      final at = now();
      request = last;
      if (request == null || request.what != what || !request.holdsAt(at)) {
        final req = http.Request('POST', url)
          ..headers['Content-Type'] = 'application/json'
          ..headers['X-API-Key'] = key
          ..body = jsonEncode({'date': date});
        request = last = _LastRequest(
            what, at, c.send(req).then(readReply).timeout(_replyLimit));
      }
      final resp = await request.reply;
      final answered = _serverAnswer(resp.statusCode, resp.body) != null;
      request.holds = Duration(minutes: answered ? 10 : 1);
      return parseGarminDailyBody(resp.statusCode, resp.body);
    } on TimeoutException {
      return null; // not held: the next call asks again
    } catch (_) {
      // Held for a minute, but not one that failed later than a reply is
      // waited for: the app was away then and its connection was cut, which
      // says nothing of the server.
      if (request != null && request.holdsAt(now())) {
        request.holds = const Duration(minutes: 1);
      }
      return null; // cosmetic feature: any failure means "no line today"
    }
  };
}

/// What the server says of a day, with or without numbers; null when the
/// reply is not its answer (an error, a Wi-Fi sign-in page).
Map<String, dynamic>? _serverAnswer(int statusCode, String body) {
  if (statusCode != 200) return null;
  try {
    final decoded = jsonDecode(body);
    return decoded is Map<String, dynamic> && decoded['available'] is bool
        ? decoded
        : null;
  } catch (_) {
    return null;
  }
}

/// Pure response → summary mapping (exported for tests): anything that is
/// not a 200 with available:true is "no data", never an error. Except a
/// refused sign-in, which does not pass by itself; an older server does not
/// tell it from a day without data.
GarminDaily? parseGarminDailyBody(int statusCode, String body) {
  final decoded = _serverAnswer(statusCode, body);
  if (decoded == null) return null;
  if (decoded['available'] != true) {
    return decoded['reason'] == 'sign_in'
        ? const GarminDaily.signInRefused()
        : null;
  }
  // safeNumber shape: NaN/Infinity/absurd magnitudes → 0. Infinity passed
  // the Today screen's `> 0` guard and crashed formatKcal (pressure-test
  // find, 2026-08-03) — this parser exists to treat responses as
  // untrusted, so it must sanitize magnitude too.
  double num_(Object? v) => safeNumber(v).toDouble();
  return GarminDaily(
    activeCalories: num_(decoded['active_calories']),
    steps: num_(decoded['steps']),
    distanceM: num_(decoded['distance_m']),
    activityCount:
        decoded['activity_count'] is int ? decoded['activity_count'] as int : 0,
  );
}

/// Garmin daily summary via the user's own server (spec §9, 2026-08-02).
///
/// The server holds the Garmin session token (garmin.py) and exposes one
/// pure read: POST /api/garmin_daily {date}. This client is deliberately
/// dumb — configured-or-null, available-or-null — because its ONE consumer
/// is a cosmetic line on Today that must never block or error the screen.
/// The server caches per date (10 min), so calling on every tab select is
/// fine.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/ai_consent.dart' show aiConsentRoute;
import '../core/coerce.dart' show safeNumber;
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
  });
  final double activeCalories;
  final double steps;
  final double distanceM;
  final int activityCount;
}

typedef GarminDailyFetch = Future<GarminDaily?> Function(String date);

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
/// as ServerAnalyzer sends nothing there.
GarminDailyFetch makeGarminDailyFetch(AppSettings settings,
    {http.Client? client}) {
  final http.Client c = HttpsOnlyServerClient.wrap(client,
      keyFor: settings.serverKeyFor);
  return (String date) async {
    final base = settings.serverBaseUrl.trim();
    final key = settings.serverApiKey?.trim() ?? '';
    if (base.isEmpty || key.isEmpty || serverAddressUnusable(base)) {
      return null;
    }
    if (!settings.hasAiConsent(
        aiConsentRoute('server', settings.serverBackend))) {
      return null;
    }
    try {
      final req = http.Request('POST', Uri.parse('$base/api/garmin_daily'))
        ..headers['Content-Type'] = 'application/json'
        ..headers['X-API-Key'] = key
        ..body = jsonEncode({'date': date});
      final resp = await c
          .send(req)
          .then(readReply)
          .timeout(const Duration(seconds: 8));
      return parseGarminDailyBody(resp.statusCode, resp.body);
    } catch (_) {
      return null; // cosmetic feature: any failure means "no line today"
    }
  };
}

/// Pure response → summary mapping (exported for tests): anything that is
/// not a 200 with available:true is "no data", never an error.
GarminDaily? parseGarminDailyBody(int statusCode, String body) {
  if (statusCode != 200) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (decoded is! Map || decoded['available'] != true) return null;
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

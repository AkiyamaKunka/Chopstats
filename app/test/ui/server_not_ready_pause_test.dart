// The own server cannot run its AI at all: it is switched off there, or a
// command it needs is missing (telegram_bot.py _backend_unavailable: a 503
// with that reason and no "retry"). Every photo is refused the same way, so
// Watch Camera Roll pauses with one notice, as for a refused model, and the
// photos are kept.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/coach_strings.dart' show localizationsFor;
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'background_glue_test.dart' show EmittingIntake, photo;
import 'fakes.dart' show FakeDao;

class _MemKeys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// The own server; [missing] is what it says it lacks, null once it is
/// fixed.
class _Server {
  String? missing = 'enabled, CLI missing';
  int uploads = 0;

  late final http.Client client = MockClient((req) async {
    if (req.url.path == '/api/auth_check') {
      return http.Response(
          jsonEncode({
            'ok': true,
            'backends': {'claude': missing ?? 'enabled'},
          }),
          200);
    }
    uploads++;
    if (missing != null) {
      return http.Response(
          jsonEncode({'error': 'claude_unavailable', 'reason': missing}), 503);
    }
    return http.Response(
        jsonEncode({
          'ok': true,
          'analysis': {
            'is_food': true,
            'total_calories': 420,
            'meal_description': 'Fried rice',
          },
        }),
        200);
  });

  ServerAnalyzer analyzer(AppSettings s) => ServerAnalyzer(s,
      normalizer: (b) async => b, sleep: (_) async {}, client: client);
}

Future<AppSettings> _onServer() async {
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(), keyStore: _MemKeys());
  await s.setProvider(AiProvider.server);
  await s.setServerBaseUrl('https://10.0.0.5');
  await s.setServerApiKey('k');
  return s;
}

IntakePhoto _auto(int n, {bool deliberate = false}) =>
    IntakePhoto(Uint8List.fromList([n, n, n]), 'm$n', 'IMG_$n.jpg',
        deliberate: deliberate);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({
        'settings.watcher_enabled': true,
        'settings.lookback_days': 2,
      }));

  test('open app: one upload and one notice across scans, the photos kept; a '
      'passing key check resumes', () async {
    final server = _Server();
    final s = await _onServer();
    final notes = <PhotoOutcome>[];
    final dao = FakeDao();
    final pipeline = PhotoPipeline(
        dao: dao,
        analyzer: server.analyzer(s),
        notify: notes.add,
        latch: autoScanLatchFor(s));
    for (var scan = 0; scan < 2; scan++) {
      for (var n = 1; n <= 3; n++) {
        final out = await pipeline.process(_auto(n));
        expect(out.retryable, isTrue, reason: 'scan $scan photo $n kept');
        expect(out.errorKind, AnalysisErrorKind.serverNotReady);
      }
    }
    expect(server.uploads, 1);
    expect(dao.ledger, isEmpty);
    final en = AppLocalizationsEn();
    expect(outcomeSnackbar(en, notes.single),
        en.outcomeFailedKeptMsg(en.errServerNotReady('cli', '')));
    expect(s.canAutoAnalyze, isFalse);
    expect(s.canAnalyze, isTrue);
    for (final l in [en, AppLocalizationsZh()]) {
      final until = s.analysisBlockedUntil!;
      expect(
          autoScanPausedLine(l,
              kind: s.analysisBlockedKind,
              until: until,
              provider: 'server',
              serverBackend: 'claude'),
          l.autoScanPausedServer(dayTimeLabel(l, until)));
    }

    // Fixed on the server: the free key check says so, and its page lifts
    // the pause (diagnostics.dart calls credentialsProven).
    server.missing = null;
    expect((await server.analyzer(s).probeKey('k')).result, KeyProbeResult.ok);
    await s.credentialsProven(reachedGeneration: false);
    expect(s.canAutoAnalyze, isTrue);
    expect((await pipeline.process(_auto(1))).kind, PhotoOutcomeKind.saved);
  });

  test('a photo added by hand is sent during the pause, and one that goes '
      'through ends it', () async {
    final server = _Server();
    final s = await _onServer();
    final pipeline = PhotoPipeline(
        dao: FakeDao(), analyzer: server.analyzer(s), latch: autoScanLatchFor(s));
    await pipeline.process(_auto(1));
    expect(s.canAutoAnalyze, isFalse);
    final refused = await pipeline.process(_auto(2, deliberate: true));
    expect(server.uploads, 2);
    final en = AppLocalizationsEn();
    expect(outcomeBody(en, refused, deliberate: true),
        en.errServerNotReady('cli', ''));
    server.missing = null;
    final picked = await pipeline.process(_auto(2, deliberate: true));
    expect(picked.kind, PhotoOutcomeKind.saved);
    expect(s.canAutoAnalyze, isTrue);
  });

  test('the pause ends by itself after two hours', () async {
    final s = await _onServer();
    final now = DateTime.now();
    await s.blockAutomaticAnalysis('serverNotReady',
        revision: s.credentialRevision, now: now);
    expect(s.analysisBlockedUntil!.difference(now), const Duration(hours: 2));
    await s.blockAutomaticAnalysis('serverNotReady',
        revision: s.credentialRevision,
        now: now.subtract(const Duration(hours: 2)));
    expect(s.canAutoAnalyze, isTrue);
  });

  test('closed app: the run pauses too and posts one card', () async {
    final server = _Server();
    final prefs = await SharedPreferences.getInstance();
    final s = await _onServer();
    final intake = EmittingIntake()..batch = [photo(1), photo(2), photo(3)];
    final dao = FakeDao();
    final cards = <(String, String)>[];
    Future<String?> run() async {
      final recorder = BackgroundRunRecorder(prefs, platform: 'android');
      await recorder.begin();
      await headlessBackfillWith(
        settings: s,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(
            dao: dao,
            analyzer: server.analyzer(s),
            latch: autoScanLatchFor(s, rereadProfile: true)),
        showMealCard: (t, b, {payload}) async => cards.add((t, b)),
        recorder: recorder,
      );
      return recorder.current?.stopReason;
    }

    expect(await run(), BackgroundStop.paused);
    expect(await run(), BackgroundStop.paused);
    expect(server.uploads, 1);
    expect(dao.ledger, isEmpty);
    final l = localizationsFor(s.appLanguage);
    expect(cards, [
      (
        l.autoScanPausedTitle,
        l.autoScanPausedServer(dayTimeLabel(l, s.analysisBlockedUntil!))
      )
    ]);
  });
}

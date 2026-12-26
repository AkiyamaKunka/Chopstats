/// Every client the app makes for itself gives up on a machine that does
/// not take the connection.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/connect_limit.dart';
import 'package:calorie_tracker/services/photo/run_traffic.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the analyzers and the background run connect within the limit',
      () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load(
        prefs: await SharedPreferences.getInstance(),
        keyStore: _Keys());
    final made = <_Client>[];
    await HttpOverrides.runZoned(() async {
      GeminiAnalyzer(settings);
      OpenAiAnalyzer(settings);
      ServerAnalyzer(settings);
      await expectLater(
          RunTraffic().send(http.Request('GET', Uri.parse('https://a.example'))),
          throwsA(isA<http.ClientException>()));
    }, createHttpClient: (_) {
      made.add(_Client());
      return made.last;
    });
    expect(made, hasLength(greaterThanOrEqualTo(4)));
    expect(made.map((c) => c.connectionTimeout), everyElement(connectLimit));
  });

  test('a server that is off is a network failure, and the photo is kept',
      () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load(
        prefs: await SharedPreferences.getInstance(),
        keyStore: _Keys());
    await settings.setProvider(AiProvider.server);
    await settings.setServerBaseUrl('https://10.0.0.5');
    await settings.setServerApiKey('upload-key');
    await HttpOverrides.runZoned(() async {
      final out = await ServerAnalyzer(settings,
              normalizer: (b) async => b, sleep: (_) async {})
          .analyzePhoto(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1]));
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.network);
      expect(out.retryable, isTrue);
    }, createHttpClient: (_) => _Client());
  });
}

/// dart:io's client as far as [http.Client] sets it up; every connection
/// times out.
class _Client implements HttpClient {
  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      Future.error(const SocketException('HTTP connection timed out'));

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Keys implements SecureKeyStore {
  final Map<String, String> _saved = {};

  @override
  Future<String?> read(String key) async => _saved[key];

  @override
  Future<void> write(String key, String value) async => _saved[key] = value;

  @override
  Future<void> delete(String key) async => _saved.remove(key);
}

// The Gemini model name the user types is one path segment of the address
// (hunt h4-keys2). It went into the URL as typed, so a '#' moved
// ':generateContent?key=' into the fragment (never sent) and a '?' made the
// key part of another query value: Google got no key and the user was told
// the key was rejected. A '/' added a path segment and a real escape such
// as '%2F' was read as that escape, so the request went to another address.
// The name is now encoded as that one segment, so Google gets it as typed
// and a bad name gets the existing "check the model name" line; the key
// stays the only query parameter, encoded exactly as before. A stray '%', a
// space, '&' and '=' already reached Google as typed (Uri.parse escaped the
// first two, and a path segment may hold the others), so those cases only
// pin the new encoding. Every other analyzer and lookup client puts the
// model in the JSON body, and the diagnostics probe uses fixed addresses.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Keys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

Future<AppSettings> _settings(String model, {String key = 'test-key'}) async {
  SharedPreferences.setMockInitialValues({});
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(), keyStore: _Keys());
  await s.setGeminiApiKey(key);
  await s.setModel(model);
  return s;
}

const _foodJson = '{"is_food": true, "food_items": '
    '[{"name": "Toast", "estimated_calories": 120}], "total_calories": 120, '
    '"meal_description": "Toast"}';

http.Response _json(int status, Object body) => http.Response(
    jsonEncode(body), status,
    headers: {'content-type': 'application/json; charset=utf-8'});

/// Google as far as routing goes: no key, no caller (403
/// PERMISSION_DENIED); a path that is not one model's generateContent, or
/// a model it does not serve, NOT_FOUND; [served] answers.
http.Response _google(http.Request req, {String served = 'gemini-2.5-flash'}) {
  final key = req.url.queryParameters['key'];
  if (key == null || key.isEmpty) {
    return _json(403, {
      'error': {
        'code': 403,
        'message': "Method doesn't allow unregistered callers (callers "
            'without established identity). Please use API Key or other '
            'form of API consumer identity to call this API.',
        'status': 'PERMISSION_DENIED',
      }
    });
  }
  final segs = req.url.pathSegments;
  final ok = segs.length == 3 &&
      segs[0] == 'v1beta' &&
      segs[1] == 'models' &&
      segs[2] == '$served:generateContent';
  if (!ok) {
    final name = segs.length == 3 ? segs[2].split(':').first : segs.join('/');
    return _json(404, {
      'error': {
        'code': 404,
        'message': 'models/$name is not found for API version v1beta, or '
            'is not supported for generateContent.',
        'status': 'NOT_FOUND',
      }
    });
  }
  return _json(200, {
    'candidates': [
      {
        'content': {
          'parts': [
            {'text': _foodJson}
          ]
        }
      }
    ]
  });
}

/// Model names a user can type with characters a URL escapes or reads
/// specially. Before the fix the '#', '?', '/' and '%2F' names did not
/// reach Google as typed; the stray '%', the space and the '&' and '=' did
/// (see the top of this file), so those three only pin the encoding.
const _oddModels = <String, String>{
  'a #': 'gemini-2.5-flash#2',
  'a ?': 'gemini-2.5-flash?x=1',
  'a / (a resource name)': 'models/gemini-2.5-flash',
  'a % that is no escape': 'gemini-2.5-flash%zz',
  'a % escape': 'gemini-2.5-flash%2F',
  'a space': 'gemini 2.5 flash',
  'an & and an =': 'gemini-2.5-flash&key=x',
};

const _modelLine = 'Gemini model error — check the model name in Settings.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final photo = Uint8List.fromList(List.generate(32, (i) => i));

  GeminiAnalyzer analyzer(AppSettings s, List<http.Request> requests) =>
      GeminiAnalyzer(s,
          client: MockClient((req) async {
            requests.add(req);
            return _google(req);
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);

  for (final MapEntry(key: what, value: model) in _oddModels.entries) {
    test('a model name with $what reaches Google as that name, with the key',
        () async {
      final requests = <http.Request>[];
      final out =
          await analyzer(await _settings(model), requests).analyzePhoto(photo);
      final req = requests.single;
      expect(req.url.scheme, 'https');
      expect(req.url.host, 'generativelanguage.googleapis.com');
      expect(req.url.pathSegments, ['v1beta', 'models', '$model:generateContent']);
      expect(req.url.hasFragment, isFalse);
      expect(req.url.queryParameters, {'key': 'test-key'});
      expect(req.url.query, 'key=test-key');
      // The existing bad-model line, not a rejected key.
      expect(out.error, _modelLine);
    });
  }

  test('a key check and the diagnostics probe name the model, not the key',
      () async {
    final requests = <http.Request>[];
    final g = analyzer(await _settings('gemini-2.5-flash?x'), requests);
    final probe = await g.probeKey('test-key');
    expect(probe.result, KeyProbeResult.modelNotFound);
    expect(probe.message, _modelLine);
    expect(await g.validateKey('test-key'), _modelLine);
    for (final r in requests) {
      expect(r.url.queryParameters, {'key': 'test-key'});
      expect(r.url.pathSegments.last, 'gemini-2.5-flash?x:generateContent');
    }
  });

  test('a good model name and key: the same address as before', () async {
    final requests = <http.Request>[];
    final out = await analyzer(await _settings('gemini-2.5-flash'), requests)
        .analyzePhoto(photo);
    expect(out.error, isNull);
    expect(requests.single.url.toString(),
        'https://generativelanguage.googleapis.com/v1beta/models/'
        'gemini-2.5-flash:generateContent?key=test-key');
  });

  test('the key is encoded as a query value exactly as before', () async {
    const key = r'sk-test+/=&?#%AbC';
    final requests = <http.Request>[];
    await analyzer(await _settings('gemini-2.5-flash', key: key), requests)
        .analyzePhoto(photo);
    final url = requests.single.url;
    expect(url.query, 'key=${Uri.encodeQueryComponent(key)}');
    expect(url.queryParameters, {'key': key});
    expect(url.toString(),
        'https://generativelanguage.googleapis.com/v1beta/models/'
        'gemini-2.5-flash:generateContent?key=${Uri.encodeQueryComponent(key)}');
  });
}

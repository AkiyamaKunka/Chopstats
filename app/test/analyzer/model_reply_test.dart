// How a model's reply becomes an outcome, for all ten providers (rfa-2,
// 2026-12-12).
//
// A photo reply is an analysis only as a JSON object whose is_food
// coerces; prose, any other JSON and an uncoercible is_food each fail
// with a fixed English line, after one request and for good. A photo no
// decoder could read fails before any request. A text reply is a JSON
// object, a bare array carried as {'actions': [...]}, or "not JSON". A
// leftover reply is a JSON object or nothing.
//
// Prose around the JSON is tolerated, brackets in it included: when the
// whole reply and its first-to-last cut both fail, the one balanced
// object (or array of objects) in it that decodes is the reply; two of
// them, a broken one, or a reply cut short, are no reply (r3parse-1,
// 2026-12-13).
//
// core/outcome_kind.dart turns those English lines into localized text by
// substring, so each line is pinned here word for word, with its kind: a
// reworded line would show English in the Chinese app, and nothing else
// would fail. GeminiAnalyzer and _HttpVisionAnalyzer (OpenAI, Anthropic,
// the user's own server and the six OpenAI-compatible providers) answer
// every row they can carry. The own server parses the model's reply
// itself and sends JSON, so it skips prose and null payloads; its
// leftover is the server's `leftover` object as sent, never read by
// model_reply.dart, so its leftover rows run in a test of their own.
// GeminiAnalyzer and _HttpVisionAnalyzer each carried a copy of these
// rules until they moved to lib/services/analyzer/model_reply.dart; the
// last group fails if a copy comes back.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/source_code.dart' show appRoot, codeOf;
import 'server_analyzer_test.dart' show MemoryKeyStore;

typedef _Normalizer = Future<Uint8List?> Function(Uint8List);

const _unreadable = "Couldn't understand the AI response.";
const _unusable = 'The AI returned an unusable analysis.';
const _notJpeg =
    'Could not process this photo (decode failed and it is not a JPEG).';
const _tooLarge = 'Could not process this photo (decode failed and it is '
    'too large to send unprocessed).';

/// Photo replies that fail, and the line each fails with.
const _photoFailures = <String, String>{
  "Sorry, I can't see any food in this photo.": _unreadable,
  // Braces around no JSON: the parser's second try fails too.
  'The plate holds {rice and fish}.': _unreadable,
  '[1, 2, 3]': _unusable,
  '"a plate of rice"': _unusable,
  '42': _unusable,
  'null': _unusable,
  '{"total_calories": 500}': _unusable, // no is_food
  '{"is_food": "maybe", "total_calories": 500}': _unusable,
  '{"is_food": null}': _unusable,
  // Food, but nothing of it: no name, no foods, no calories.
  '{"is_food": true}': _unusable,
  '{"is_food": true, "total_calories": null, "food_items": []}': _unusable,
  '{"is_food": true, "meals": [{"total_calories": 500}]}': _unusable,
  // A list of two is no analysis.
  '[{"is_food": true, "total_calories": 5}, {"is_food": true}]': _unusable,
  // Prose with brackets: two answers, a broken object, no object at all.
  '{"is_food": true} and {"is_food": false}': _unreadable,
  '{"is_food": true, [src](https://x) "total_calories": 650}': _unreadable,
  'Sorry [1], I cannot {see} it': _unreadable,
  // A reply cut short: the complete item inside it is no analysis
  // (r3parse-1 review).
  '{"is_food": true, "food_items": [{"name": "Rice", '
      '"estimated_calories": 200}, {"name": "Chi': _unreadable,
};

/// Photo replies that are analyses: is_food is coerced and written back,
/// every other field stays as the model wrote it.
const _photoAnalyses = <String, Map<String, Object?>>{
  '{"is_food": "yes", "total_calories": "lots"}': {
    'is_food': true,
    'total_calories': 'lots',
  },
  '{"is_food": 0, "reason": "a sock"}': {'is_food': false, 'reason': 'a sock'},
  // One analysis in a list of its own.
  '[{"is_food": true, "total_calories": 650}]': {
    'is_food': true,
    'total_calories': 650,
  },
  // A name alone is a meal: the user can give it its number.
  '{"is_food": true, "meal_description": "Ramen"}': {
    'is_food': true,
    'meal_description': 'Ramen',
  },
  // One bracket in the prose around the JSON (r3parse-1).
  '```json\n{"is_food": true, "total_calories": 650}\n```\n\n'
      'Note: the broth is about 500 ml [2 cups].': {
    'is_food': true,
    'total_calories': 650,
  },
  '{"is_food": true, "total_calories": 650}\n\n'
      'Portions judged from the bowl size [1].': {
    'is_food': true,
    'total_calories': 650,
  },
  '[Estimate] Here is the analysis:\n'
      '{"is_food": "yes", "total_calories": 650}': {
    'is_food': true,
    'total_calories': 650,
  },
  'Answer in the {requested} format:\n'
      '{"is_food": 1, "food_items": [{"name": "soup"}]}': {
    'is_food': true,
    'food_items': [
      {'name': 'soup'}
    ],
  },
};

/// Text replies and the JSON each carries; null = "not JSON".
const _textReplies = <String, Map<String, Object?>?>{
  '{"intent": "chat", "reply": "hi"}': {'intent': 'chat', 'reply': 'hi'},
  '[{"intent": "chat"}]': {
    'actions': [
      {'intent': 'chat'}
    ],
  },
  '[]': {'actions': []},
  'Sure, you had a coffee.': null,
  'Noted: {one coffee}': null,
  '42': null,
  'true': null,
  '"a coffee"': null,
  'null': null,
  // One bracket in the prose around the JSON (r3parse-1).
  '{"intent": "chat", "reply": "hi"}\n\nSee [1].': {
    'intent': 'chat',
    'reply': 'hi',
  },
  'Here: [{"intent": "delete", "meal_indices": [2]}] (see [1])': {
    'actions': [
      {
        'intent': 'delete',
        'meal_indices': [2]
      }
    ],
  },
  '{"actions":[{"intent":"delete","meal_indices":[2]}], oops}': null,
  'Sorry [1], I cannot {see} it': null,
  // A reply cut short: the complete action inside it is no reply, so a
  // meal is not logged while the weight after it is lost (r3parse-1
  // review).
  '{"intent": "multi", "actions": [{"intent": "new_meal", '
      '"meal_description": "Beef noodle soup"}, '
      '{"intent": "log_weight", "weight_k': null,
  '[{"intent": "new_meal", "meal_description": "Noodles"},\n  ': null,
};

/// Leftover replies and the map each gives; null = nothing.
const _leftoverReplies = <String, Map<String, Object?>?>{
  '{"same_meal": true, "leftover_fraction": 0.5}': {
    'same_meal': true,
    'leftover_fraction': 0.5,
  },
  '[{"same_meal": true}]': null,
  'Half of it is left.': null,
  '42': null,
  'null': null,
  // One bracket in the prose around the JSON (r3parse-1); two answers.
  '[Estimate] {"same_meal": true, "leftover_fraction": 0.5}': {
    'same_meal': true,
    'leftover_fraction': 0.5,
  },
  '{"same_meal": true, "leftover_fraction": 0.5}\n{"same_meal": false}':
      null,
  // A reply cut short (r3parse-1 review).
  '{"same_meal": true, "leftover_fraction": 0.5, "items": '
      '[{"name": "rice", "fraction": 0.5}, {"na': null,
};

const _utf8Json = {'content-type': 'application/json; charset=utf-8'};

String _geminiBody(String text) => jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': text}
            ]
          }
        }
      ]
    });

String _chatBody(String text) => jsonEncode({
      'choices': [
        {
          'message': {'role': 'assistant', 'content': text}
        }
      ]
    });

String _anthropicBody(String text) => jsonEncode({
      'content': [
        {'type': 'text', 'text': text}
      ]
    });

/// The user's own server parses the model's reply itself and sends the
/// payload as JSON (`analysis` for a photo, `result` for a text).
String _serverBody(String text, {required bool photo}) =>
    jsonEncode({'ok': true, photo ? 'analysis' : 'result': jsonDecode(text)});

/// Whether the server can carry [text]: prose never reaches the app's
/// parser from there, and a null payload is no answer at all
/// (server_analyzer_test covers both).
bool _serverCarries(String text) {
  try {
    return jsonDecode(text) != null;
  } on FormatException {
    return false;
  }
}

/// The user's own server parses the model's leftover reply itself too and
/// sends the estimate as JSON under `leftover`.
String _serverLeftoverBody(String text) =>
    jsonEncode({'ok': true, 'leftover': jsonDecode(text)});

class _Provider {
  const _Provider(this.provider, this.make, this.body, {this.server = false});
  final AiProvider provider;
  final AnalyzerService Function(AppSettings, http.Client, _Normalizer) make;

  /// The HTTP 200 body whose model reply is [text].
  final String Function(String text, {required bool photo}) body;

  /// The user's own server: replies are JSON, and its leftover path is
  /// its own.
  final bool server;

  String get name => provider.name;
  bool carries(String text) => !server || _serverCarries(text);
}

OpenAiCompatAnalyzer _compat(OpenAiCompatAnalyzer cfg, AppSettings s,
        http.Client c, _Normalizer n) =>
    OpenAiCompatAnalyzer(s,
        endpoint: cfg.endpoint,
        label: cfg.label,
        keyOf: cfg.keyOf,
        modelOf: cfg.modelOf,
        supportsJsonMode: cfg.supportsJsonMode,
        extraBody: cfg.extraBody,
        extraHeaders: cfg.extraHeaders,
        notFoundHint: cfg.notFoundHint,
        client: c,
        sleep: (_) async {},
        normalizer: n);

String _chat(String text, {required bool photo}) => _chatBody(text);

final _providers = <_Provider>[
  _Provider(
      AiProvider.gemini,
      (s, c, n) =>
          GeminiAnalyzer(s, client: c, sleep: (_) async {}, normalizer: n),
      (text, {required bool photo}) => _geminiBody(text)),
  _Provider(
      AiProvider.openai,
      (s, c, n) =>
          OpenAiAnalyzer(s, client: c, sleep: (_) async {}, normalizer: n),
      _chat),
  _Provider(
      AiProvider.anthropic,
      (s, c, n) =>
          AnthropicAnalyzer(s, client: c, sleep: (_) async {}, normalizer: n),
      (text, {required bool photo}) => _anthropicBody(text)),
  _Provider(
      AiProvider.server,
      (s, c, n) =>
          ServerAnalyzer(s, client: c, sleep: (_) async {}, normalizer: n),
      _serverBody,
      server: true),
  _Provider(AiProvider.qwen,
      (s, c, n) => _compat(createQwenAnalyzer(s, client: c), s, c, n), _chat),
  _Provider(AiProvider.doubao,
      (s, c, n) => _compat(createDoubaoAnalyzer(s, client: c), s, c, n), _chat),
  _Provider(AiProvider.glm,
      (s, c, n) => _compat(createGlmAnalyzer(s, client: c), s, c, n), _chat),
  _Provider(
      AiProvider.deepseek,
      (s, c, n) => _compat(createDeepseekAnalyzer(s, client: c), s, c, n),
      _chat),
  _Provider(AiProvider.xai,
      (s, c, n) => _compat(createXaiAnalyzer(s, client: c), s, c, n), _chat),
  _Provider(
      AiProvider.openrouter,
      (s, c, n) => _compat(createOpenRouterAnalyzer(s, client: c), s, c, n),
      _chat),
];

Future<AppSettings> _settingsFor(AiProvider p) async {
  SharedPreferences.setMockInitialValues({});
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: MemoryKeyStore());
  await s.setProvider(p);
  switch (p) {
    case AiProvider.gemini:
      await s.setGeminiApiKey('gk');
    case AiProvider.openai:
      await s.setOpenaiApiKey('ok');
    case AiProvider.anthropic:
      await s.setAnthropicApiKey('ak');
    case AiProvider.server:
      await s.setServerBaseUrl('https://10.0.0.5');
      await s.setServerApiKey('uk');
    case AiProvider.qwen:
      await s.setQwenApiKey('qk');
    case AiProvider.doubao:
      await s.setDoubaoApiKey('dk');
    case AiProvider.glm:
      await s.setGlmApiKey('zk');
    case AiProvider.deepseek:
      await s.setDeepseekApiKey('sk');
    case AiProvider.xai:
      await s.setXaiApiKey('xk');
    case AiProvider.openrouter:
      await s.setOpenrouterApiKey('rk');
  }
  return s;
}

/// [p]'s analyzer answering every request with HTTP 200 [body], and the
/// requests it sent.
Future<(AnalyzerService, List<http.Request>)> _analyzer(_Provider p,
    {String body = '{}', _Normalizer? normalizer}) async {
  final s = await _settingsFor(p.provider);
  final sent = <http.Request>[];
  final a = p.make(
      s,
      MockClient((req) async {
        sent.add(req);
        return http.Response(body, 200, headers: _utf8Json);
      }),
      normalizer ?? (b) async => b);
  return (a, sent);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final photo = Uint8List.fromList(List.filled(64, 7));

  test('each English line keeps its localized kind', () {
    const kinds = {
      _unreadable: AnalysisErrorKind.badResponse,
      _unusable: AnalysisErrorKind.badResponse,
      _notJpeg: AnalysisErrorKind.badPhoto,
      _tooLarge: AnalysisErrorKind.badPhoto,
    };
    kinds.forEach((line, kind) {
      expect(classifyAnalysisError(line), kind, reason: line);
    });
  });

  for (final p in _providers) {
    group('${p.name}:', () {
      test('a photo reply that is no analysis fails for good, its line '
          'word for word', () async {
        for (final MapEntry(key: reply, value: line)
            in _photoFailures.entries) {
          if (!p.carries(reply)) continue;
          final (a, sent) =
              await _analyzer(p, body: p.body(reply, photo: true));
          final out = await a.analyzePhoto(photo);
          final why = '${p.name} <- $reply';
          expect(out.error, line, reason: why);
          expect(classifyAnalysisError(out.error),
              AnalysisErrorKind.badResponse,
              reason: why);
          expect(out.analysis, isNull, reason: why);
          expect(out.isFood, isFalse, reason: why);
          expect(out.retryable, isFalse,
              reason: '$why: the model answered; a retry re-spends for '
                  'the same answer');
          expect(sent, hasLength(1), reason: '$why: never retried in place');
        }
      });

      test('a photo reply with a coercible is_food is the analysis, '
          'is_food written back and the rest raw', () async {
        for (final MapEntry(key: reply, value: analysis)
            in _photoAnalyses.entries) {
          if (!p.carries(reply)) continue;
          final (a, sent) =
              await _analyzer(p, body: p.body(reply, photo: true));
          final out = await a.analyzePhoto(photo);
          final why = '${p.name} <- $reply';
          expect(out.error, isNull, reason: why);
          expect(out.analysis, analysis, reason: why);
          expect(out.isFood, analysis['is_food'], reason: why);
          expect(out.retryable, isFalse, reason: why);
          expect(sent, hasLength(1), reason: why);
        }
      });

      test('a photo no decoder could read fails before any request',
          () async {
        // An iPhone camera photo's head ("ftypheic"): not a JPEG.
        final heicLike = Uint8List.fromList(
            [0, 0, 0, 0x24, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63]);
        // JPEG magic, at the 5 MB limit of the unprocessed fallback.
        final bigJpeg = Uint8List(5 * 1024 * 1024)
          ..setAll(0, const [0xFF, 0xD8, 0xFF, 0xE0]);
        final cases = {heicLike: _notJpeg, bigJpeg: _tooLarge};
        for (final MapEntry(key: bytes, value: line) in cases.entries) {
          final (a, sent) =
              await _analyzer(p, normalizer: (_) async => null);
          final out = await a.analyzePhoto(bytes);
          final why = '${p.name} <- ${bytes.length} bytes';
          expect(out.error, line, reason: why);
          expect(classifyAnalysisError(out.error), AnalysisErrorKind.badPhoto,
              reason: why);
          expect(out.analysis, isNull, reason: why);
          expect(out.retryable, isFalse, reason: why);
          expect(sent, isEmpty,
              reason: '$why: never ask a model about bytes it cannot read');
        }
      });

      test('a text reply is a JSON object, a bare array as actions, or not '
          'JSON', () async {
        for (final MapEntry(key: reply, value: json)
            in _textReplies.entries) {
          if (!p.carries(reply)) continue;
          final (a, sent) =
              await _analyzer(p, body: p.body(reply, photo: false));
          expect(a, isA<TextIntentExplainer>());
          final out =
              await (a as TextIntentExplainer).textIntentOutcome('p');
          final why = '${p.name} <- $reply';
          expect(out.json, json, reason: why);
          expect(out.notJson, json == null, reason: why);
          expect(out.error, isNull,
              reason: '$why: the request went through');
          expect(sent, hasLength(1), reason: why);
        }
      });

      if (!p.server) {
        test('a leftover reply is a JSON object or nothing', () async {
          for (final MapEntry(key: reply, value: leftover)
              in _leftoverReplies.entries) {
            final (a, sent) =
                await _analyzer(p, body: p.body(reply, photo: true));
            final out = await a.leftoverIntent(photo, '{}');
            final why = '${p.name} <- $reply';
            expect(out, leftover, reason: why);
            expect(sent, hasLength(1), reason: why);
          }
        });
      } else {
        // ServerAnalyzer.leftoverIntent takes the server's `leftover`
        // object as sent: leftoverFromReply never sees it. The same table
        // runs here, so a row added for the other nine fails here unless
        // the server's own path agrees.
        test('a leftover reply is a JSON object or nothing, read from its '
            'own envelope', () async {
          for (final MapEntry(key: reply, value: leftover)
              in _leftoverReplies.entries) {
            if (!p.carries(reply)) continue;
            final (a, sent) =
                await _analyzer(p, body: _serverLeftoverBody(reply));
            final out = await a.leftoverIntent(photo, '{}');
            final why = '${p.name} <- $reply';
            expect(out, leftover, reason: why);
            expect(sent, hasLength(1), reason: why);
            expect(sent.single.url.path, '/api/analyze_leftover',
                reason: why);
          }
        });
      }
    });
  }

  // Two copies drifted apart silently: a rule changed in one left the
  // other providers on the old one. Comments do not count.
  group('only model_reply.dart spells', () {
    const markers = [
      "Couldn't understand the AI response.",
      'The AI returned an unusable analysis.',
      'Could not process this photo (decode failed and it is ',
      'TextIntentOutcome(null, notJson: true)',
      "TextIntentOutcome({'actions': parsed})",
      'return parsed is Map ? Map<String, dynamic>.from(parsed) : null;',
      'parseAiJson(',
      'coerceIsFood(',
    ];
    for (final m in markers) {
      test(m, () {
        final holders = [
          for (final f in Directory('${appRoot().path}/lib/services/analyzer')
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart')))
            if (codeOf(f.readAsStringSync()).contains(m))
              f.uri.pathSegments.last,
        ];
        expect(holders, ['model_reply.dart'], reason: 'spelled in $holders');
      });
    }
  });
}

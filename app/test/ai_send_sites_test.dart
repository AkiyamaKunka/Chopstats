// A tripwire for new AI send paths (review N6, 2026-12-12).
//
// App Store 5.1.2(i): meal data goes to an AI service only after the user
// allowed that recipient. Every path that sends today is gated and tested
// (ai_consent_test, ai_send_gate_test, the pipeline pins in
// production_wiring_test). What nothing caught was a NEW path: a
// "Re-analyze" button, a second describe box or a helper that calls the
// analyzer directly would ship without the question, and no test would
// fail.
//
// So the places in lib/ that can send are pinned here. Adding one fails
// this test on purpose: gate the new path first (ensureAiConsent before
// the send, or the photo pipeline's AiSendGate), then add it to the list.
// This test does not check HOW a path is gated; the consent tests do.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/source_code.dart';

/// The calls (and tear-offs) that hand meal data, a photo or a key to an
/// AI service: the AnalyzerService, TextIntentExplainer and LeftoverExplainer
/// methods, the NL executor's entry points, the meal-note corrector, and the
/// restaurant assist's LookupClient submit and poll.
final _send = RegExp(r'\.(analyzePhoto|textIntent|textIntentOutcome|'
    r'leftoverIntent|leftoverOutcome|probeKey|validateKey|describeMeal|'
    r'handleText|correctMeal|submit|poll)\b|'
    r'\b(askTextIntent|askLeftover)\b');

/// The transports and the contracts themselves: what they do is the send.
const _transports = [
  'lib/services/analyzer/',
  'lib/services/assist/clients/',
  'lib/l10n/',
  'lib/core/contracts.dart',
];

/// Every send outside the transports, by file (sorted, with repeats).
const _expectedSends = {
  // Each photo, behind the pipeline's AiSendGate (pinned in
  // production_wiring_test: one send, right after the last check).
  'lib/ui/photo_pipeline.dart': ['analyzePhoto'],
  // Settings › AI provider › Test: built only after ensureAiConsent and
  // run only on the page the row then opens (below).
  'lib/ui/diagnostics.dart': ['analyzePhoto', 'probeKey', 'textIntent'],
  // Settings › API Key: whether the key just pasted or typed works, with
  // ensureAiConsent first (below, and api_key_step_test).
  'lib/ui/screens/settings/api_key_page.dart': ['probeKey'],
  // Describe a meal: the page and the row ask with ensureAiConsent before
  // they put a description in line, and the line looks again (below).
  'lib/ui/described_meals.dart': ['describeMeal'],
  // Fix meals: ensureAiConsent first (below).
  'lib/ui/screens/fix_meal_screen.dart': ['handleText'],
  // Leftovers: ensureAiConsent first (below).
  'lib/ui/screens/leftover_flow.dart': ['askLeftover'],
  // Edit meal's note: ensureMealNoteConsent first (below).
  'lib/ui/screens/meal_editor_screen.dart': ['correctMeal'],
  // The NL executor's three prompts (describe, fix, note): reached only
  // through the gated calls above.
  'lib/services/nl/executor.dart': [
    'askTextIntent',
    'askTextIntent',
    'askTextIntent',
  ],
  // The keep-alive wrapper forwards the gated calls above; it starts none.
  'lib/services/analysis_keep_alive.dart': [
    'correctMeal',
    'describeMeal',
    'handleText',
  ],
  // Restaurant lookups: one submit and one poll, behind the assist's own
  // consent (pinned in production_wiring_test).
  'lib/services/assist/meal_assist.dart': ['poll', 'submit'],
  // Not an AI send: iOS's background-task request (BGTaskScheduler).
  'lib/services/photo/background_schedule.dart': ['submit'],
};

/// The only files in lib/ that open an HTTP client: the AI transports,
/// the restaurant lookup clients, the user's own server, Garmin via that
/// server, the background run's client, and the connectivity probe; and
/// the reader of their replies, which sends nothing.
const _httpFiles = {
  'lib/services/analyzer/gemini_analyzer.dart',
  'lib/services/analyzer/provider_analyzers.dart',
  'lib/services/assist/clients/http_lookup_client.dart',
  'lib/services/assist/clients/lookup_clients.dart',
  'lib/services/assist/clients/server_lookup_client.dart',
  // Makes the client with the limit on connecting that the files here send
  // with; it sends nothing itself.
  'lib/services/connect_limit.dart',
  'lib/services/garmin_client.dart',
  'lib/services/http_reply.dart',
  'lib/services/photo/run_traffic.dart',
  'lib/services/server_http_client.dart',
  'lib/ui/background_glue.dart',
  'lib/ui/diagnostics.dart',
};

/// lib/'s Dart files, by path from the app root, comments removed.
Map<String, String> _libCode() {
  final root = appRoot().path;
  return {
    for (final f in Directory('$root/lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart')))
      f.path.substring(root.length + 1): codeOf(f.readAsStringSync()),
  };
}

/// Offsets of the lines in [code] that start a class member: indented two
/// spaces, and not a closing brace or a parameter list's tail.
List<int> _memberStarts(String code) => [
      for (final m in RegExp(r'\n  (?=[^\s})\]])').allMatches(code))
        m.start + 1,
    ];

/// The member (method, getter, constructor) of [code] that contains
/// [offset]: its start, and its braced body's end.
({int start, int end}) _memberAround(String code, int offset) {
  final starts = _memberStarts(code).where((s) => s <= offset).toList();
  expect(starts, isNotEmpty, reason: 'offset $offset is in no member');
  final start = starts.last;
  // Past the parameter list: a `{` in it opens named parameters.
  final paren = code.indexOf('(', start);
  final brace = code.indexOf('{', start);
  final from = paren != -1 && paren < brace
      ? paren + _callAt(code, paren).length
      : start;
  final body = braceBlock(code, from);
  final end = code.indexOf(body, from) + body.length;
  expect(offset, lessThan(end),
      reason: 'offset $offset is outside the member at $start');
  return (start: start, end: end);
}

/// Every [pattern] use in [path] (declarations, which start a member line,
/// left out) comes after `await [gate](` in the same member.
void _expectGated(Map<String, String> lib, String path, Pattern pattern,
    {String gate = 'ensureAiConsent'}) {
  final code = lib[path]!;
  final declarations = _memberStarts(code).toSet();
  var uses = 0;
  for (final m in pattern.allMatches(code)) {
    final lineStart = code.lastIndexOf('\n', m.start) + 1;
    final line = code.substring(lineStart, code.indexOf('\n', m.start));
    if (declarations.contains(lineStart) &&
        RegExp(r'^\s*(?:[\w<>?,\[\] ]+\s)?_?\w+\(').hasMatch(line) &&
        !line.contains('await ') &&
        !line.contains('=')) {
      continue; // the member's own declaration
    }
    uses++;
    final member = _memberAround(code, m.start);
    final before = code.substring(member.start, m.start);
    expect(before, contains('await $gate('),
        reason: '$path: "${m.group(0)}" at offset ${m.start} is not after '
            'await $gate( in its method. Ask for the consent before this '
            'send; then update this test.');
  }
  expect(uses, greaterThan(0), reason: '$path has no ${pattern.toString()}');
}

/// The one call in [code] that starts at [start] (its opening name and
/// parenthesis), through its matching parenthesis.
String _callAt(String code, int start) {
  final open = code.indexOf('(', start);
  var depth = 0;
  for (var i = open; i < code.length; i++) {
    if (code[i] == '(') depth++;
    if (code[i] == ')' && --depth == 0) return code.substring(start, i + 1);
  }
  fail('no end for the call at $start');
}

void main() {
  test('the places that can send to an AI are exactly these', () {
    final found = <String, List<String>>{};
    for (final MapEntry(key: path, value: code) in _libCode().entries) {
      if (_transports.any(path.startsWith)) continue;
      final sends = [
        for (final m in _send.allMatches(code)) m.group(1) ?? m.group(2)!,
      ]..sort();
      if (sends.isNotEmpty) found[path] = sends;
    }
    expect(found, _expectedSends,
        reason: 'a place that can send meal data to an AI was added, moved '
            'or removed. Gate a new one first (ensureAiConsent before the '
            'send, or the pipeline\'s AiSendGate), then list it here.');
  });

  test('the UI sends each come after the consent question, in the same '
      'method', () {
    final lib = _libCode();
    _expectGated(lib, 'lib/ui/screens/fix_meal_screen.dart', '.handleText');
    _expectGated(lib, 'lib/ui/screens/leftover_flow.dart', 'askLeftover(');
    _expectGated(
        lib, 'lib/ui/screens/settings/api_key_page.dart', '.probeKey');
    _expectGated(lib, 'lib/ui/screens/meal_editor_screen.dart', '.correctMeal',
        gate: 'ensureMealNoteConsent');
  });

  test('a described meal: in line only after the consent question, and '
      'sent only while the answer stands', () {
    final lib = _libCode();
    const page = 'lib/ui/screens/add_flow.dart';
    const row = 'lib/ui/widgets/described_meals_rows.dart';
    for (final call in ['widget.line.add(', 'widget.line.replace(']) {
      _expectGated(lib, page, call);
    }
    _expectGated(lib, row, 'widget.line.retry(');
    // What else could put one in line, anywhere: none.
    final calls = <String, int>{};
    for (final MapEntry(key: path, value: code) in lib.entries) {
      if (!code.contains('described_meals.dart')) continue;
      final n = RegExp(r'\b(?:line|describedMeals|described)\??'
              r'\.(?:add|replace|retry)\(')
          .allMatches(code)
          .length;
      if (n > 0) calls[path] = n;
    }
    expect(calls, {page: 2, row: 1});
    // The line's own look, right before its one send: a consent withdrawn
    // since, or another AI, sends nothing.
    final line = lib['lib/ui/described_meals.dart']!;
    final send = line.indexOf('executor.describeMeal(');
    final (:start, end: _) = _memberAround(line, send);
    expect(
        squeezed(line.substring(start, send)),
        endsWith('if (aiConsentNeeded(settings)) { '
            '_fail(entry, entry._sent ? null : _l.aiConsentDeclined); '
            'return null; } '
            'entry._sent = true; outcome = await'));
  });

  test('Settings › Test builds the diagnostics only after the consent '
      'question', () {
    final lib = _libCode();
    final built = <String, int>{};
    for (final MapEntry(key: path, value: code) in lib.entries) {
      for (final m in RegExp(r'\b(DiagnosticsScreen|ProviderDiagnostics)\(')
          .allMatches(code)) {
        final declaring = code.contains('class ${m.group(1)} ');
        final lineStart = code.lastIndexOf('\n', m.start) + 1;
        if (declaring && _memberStarts(code).contains(lineStart)) continue;
        built['$path ${m.group(1)}'] = (built['$path ${m.group(1)}'] ?? 0) + 1;
      }
    }
    expect(built, {
      'lib/ui/screens/settings/provider_page.dart DiagnosticsScreen': 1,
      'lib/ui/screens/settings/provider_page.dart ProviderDiagnostics': 1,
    }, reason: 'the provider test sends a photo, a prompt and the key: '
        'build it only behind ensureAiConsent');
    final page = lib['lib/ui/screens/settings/provider_page.dart']!;
    final onTap =
        page.lastIndexOf('onTap:', page.indexOf('DiagnosticsScreen('));
    final handler = braceBlock(page, onTap);
    final inHandler = page.indexOf(handler, onTap);
    // Both in the Test row's own onTap, after the question: the page, and
    // the diagnostics whose run() sends the key, a prompt and a photo.
    for (final built in const ['DiagnosticsScreen(', 'ProviderDiagnostics(']) {
      final at = page.indexOf(built);
      expect(at, inInclusiveRange(inHandler, inHandler + handler.length),
          reason: '$built is built in the row\'s own onTap');
      expect(page.substring(inHandler, at), contains('await ensureAiConsent('),
          reason: '$built comes after the consent question');
    }
  });

  test('the provider test runs in one place: the page the Test row opens',
      () {
    // ProviderDiagnostics.run() is the send. A run started anywhere else,
    // even in the row's onTap ahead of the question, would send before
    // it. A zero-argument .run() call or a .run tear-off, outside the
    // page that runs it on Run checks, fails this.
    final lib = _libCode();
    final runs = <String, int>{};
    for (final MapEntry(key: path, value: code) in lib.entries) {
      final n = RegExp(r'\.run\s*\(\s*\)|\.run\b(?!\s*[(<])')
          .allMatches(code)
          .length;
      if (n > 0) runs[path] = n;
    }
    expect(runs, {'lib/ui/screens/diagnostics_screen.dart': 1},
        reason: 'run the provider test only on its page, which the Test '
            'row opens after ensureAiConsent');
    expect(squeezed(lib['lib/ui/screens/diagnostics_screen.dart']!),
        contains('await for (final r in widget.diagnostics.run())'));
  });

  test('photo pipelines: two with the AI send gate, and add-flow\'s '
      'fallback, whose every run follows the consent question', () {
    final lib = _libCode();
    final built = <String>[];
    for (final MapEntry(key: path, value: code) in lib.entries) {
      for (final m in RegExp(r'\bPhotoPipeline\(').allMatches(code)) {
        final lineStart = code.lastIndexOf('\n', m.start) + 1;
        if (path == 'lib/ui/photo_pipeline.dart' &&
            _memberStarts(code).contains(lineStart)) {
          continue; // the constructor
        }
        built.add(path);
        final call = squeezed(_callAt(code, m.start));
        if (path == 'lib/ui/di.dart') {
          expect(call, contains('sendGate: aiSendGateFor(settings),'));
        } else if (path == 'lib/ui/background_glue.dart') {
          expect(call,
              contains('sendGate: aiSendGateFor(settings, rereadFromDisk: '
                  'true),'));
        }
        // add_flow's fallback may get a gate of its own one day: that is
        // welcome, so nothing here pins it out. The question before
        // every use of it (below) is checked either way.
      }
    }
    expect(built..sort(), [
      'lib/ui/background_glue.dart',
      'lib/ui/di.dart',
      'lib/ui/screens/add_flow.dart',
    ], reason: 'a new pipeline sends photos: give it the AiSendGate '
        '(aiSendGateFor), or run it only after ensureAiConsent');
    // add_flow's fallback has no gate of its own: it runs in _process,
    // which two things call. _analyze takes the system picker's photo, and
    // every _analyze (the picker, Retry) follows the question. The line of
    // the grid's photos (picked_photo_queue.dart) gets one from _add and
    // goes on from _goOn, and every one of those follows it too.
    const path = 'lib/ui/screens/add_flow.dart';
    final addFlow = lib[path]!;
    String memberWith(int offset) {
      final (:start, :end) = _memberAround(addFlow, offset);
      return squeezed(addFlow.substring(start, end));
    }

    expect(memberWith(addFlow.indexOf('PhotoPipeline(')),
        startsWith('Future<PhotoOutcome> _process(IntakePhoto photo) {'),
        reason: 'the fallback pipeline is built inside _process');
    expect([
      for (final m in RegExp(r'\b_process\b').allMatches(addFlow))
        memberWith(m.start).split('(').first,
    ], [
      'void initState', // the line's
      'Future<PhotoOutcome> _process',
      'Future<void> _analyze',
    ]);
    for (final (call, where) in [
      ('_line.add(', 'void _add('),
      ('_line.retry(', 'void _goOn('),
    ]) {
      expect(call.allMatches(addFlow), hasLength(1), reason: call);
      expect(memberWith(addFlow.indexOf(call)), startsWith(where),
          reason: call);
    }
    for (final send in const ['_analyze', '_add', '_goOn']) {
      _expectGated(lib, path, RegExp('\\b$send\\('));
    }
  });

  test('only these files open an HTTP client', () {
    final found = <String>{
      for (final MapEntry(key: path, value: code) in _libCode().entries)
        if (RegExp(r'''import\s+['"]package:http/''').hasMatch(code) ||
            RegExp(r'\bHttpClient\(').hasMatch(code))
          path,
    };
    expect(found, _httpFiles,
        reason: 'a new file can reach the network: if it can send meal '
            'data to an AI, gate it and list its sends above');
  });
}

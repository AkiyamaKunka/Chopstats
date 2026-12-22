// The on-device end-to-end test (integration_test/e2e_test.dart) runs only
// on a simulator or phone through scripts/run_e2e_ios.sh and
// run_e2e_android.sh, never in CI, so a copy change in lib/ can leave its
// failure probe looking for a sentence the app no longer shows. When Log ›
// From recent photos stopped printing the raw PlatformException (r3l10n-2),
// its listing error became "Couldn't load your photos." in an InlineError,
// and the Add-photo probe still searched for 'Could not load photos': a
// listing error on the device would have been reported as a slow grid.
// These pins read its source the way production_wiring_test reads lib/.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _appRoot() {
  var dir = Directory.current;
  while (!File('${dir.path}/pubspec.yaml').existsSync()) {
    dir = dir.parent;
  }
  return dir;
}

String _source(String path) =>
    File('${_appRoot().path}/$path').readAsStringSync();

/// The Add-photo probe's body: from its declaration to the brace that
/// closes it at column 0.
String _probe() {
  final src = _source('integration_test/e2e_test.dart');
  const declaration = 'String _addPhotoScreenProbe(';
  final start = src.indexOf(declaration);
  expect(start, isNot(-1), reason: '"$declaration" not found');
  final end = src.indexOf('\n}\n', start);
  expect(end, isNot(-1), reason: 'no end for "$declaration"');
  return src.substring(start, end);
}

/// A plain string literal, single- or double-quoted, with no escape and
/// no interpolation.
const _literal = r'''(?:'([^'\\$]*)'|"([^"\\$]*)")''';

List<String> _literals(String pattern, String source) => RegExp(pattern)
    .allMatches(source)
    .map((m) => m[1] ?? m[2]!)
    .toList();

void main() {
  test('the Add-photo probe finds the listing error by the key the screen '
      'builds, not by its words', () {
    final probe = _probe();
    expect(probe, contains("find.byKey(const Key('addPhotosLoadError'))"));
    expect(_source('lib/ui/screens/add_flow.dart'),
        contains("key: const Key('addPhotosLoadError')"));
    // The screen no longer shows the error itself, so there is nothing of
    // it for the probe to print.
    expect(probe, isNot(contains('.data')));
  });

  test('every text the Add-photo probe looks for is a current English '
      'string', () {
    final probe = _probe();
    final arb = jsonDecode(_source('lib/l10n/app_en.arb'))
        as Map<String, dynamic>;
    final english = [
      for (final e in arb.entries)
        if (!e.key.startsWith('@') && e.value is String) e.value as String,
    ];

    final exact = _literals(r'find\.text\(' '$_literal' r'\)', probe);
    final partial =
        _literals(r'find\.textContaining\(' '$_literal' r'\)', probe);
    // The outcome dialogs' titles, looked up one by one with find.text(t).
    final list = RegExp(r'outcomeTitles = \[([^\]]*)\]').firstMatch(probe);
    expect(list, isNotNull, reason: 'outcomeTitles not found');
    final titles = _literals(_literal, list![1]!);
    expect(titles, isNotEmpty);

    // Every find.text / find.textContaining in the probe was read: none
    // has an argument this test cannot check.
    final calls =
        RegExp(r'find\.text(?:Containing)?\(').allMatches(probe).length;
    final loopCalls = RegExp(r'find\.text\(t\)').allMatches(probe).length;
    expect(exact.length + partial.length + loopCalls, calls,
        reason: 'a find.text or find.textContaining argument is not a '
            'plain literal');

    for (final s in [...exact, ...titles]) {
      expect(english, contains(s),
          reason: "'$s' is no longer an English string of the app");
    }
    for (final s in partial) {
      expect(english.any((v) => v.contains(s)), isTrue,
          reason: "no English string of the app contains '$s'");
    }
  });

  test("the photo stage waits for the result sheet's own keys", () {
    final keys = _literals(r'Key\(' '$_literal' r'\)',
            _source('integration_test/e2e_test.dart'))
        .where((k) => k.startsWith('mealResult'))
        .toSet();
    expect(keys, isNotEmpty);
    final sheet = _source('lib/ui/widgets/meal_result_sheet.dart');
    for (final key in keys) {
      expect(sheet, contains("Key('$key')"));
    }
  });
}

/// parseAiJson and a reply part nested deeper than Python's json.loads goes
/// (spec §3.4). The app's jsonDecode has no depth limit, so such a part is
/// decoded and skipped like any span that is not the answer, and the
/// reply's one object is read. utils.parse_ai_json does the same since the
/// review of r4mut3 (2026-12-13; tests/test_bot.py builds the same replies).
/// Built here, not a shared vector: each reply is 200 KB.
library;

import 'package:calorie_tracker/core/coerce.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final deep = '[' * 100000 + ']' * 100000;

  test('a deep closed span next to the answer is skipped and the answer read',
      () {
    for (final reply in [
      'Note {x} $deep {"is_food": true}',
      'Note: $deep {"is_food": true}',
      '$deep {"is_food": true}',
    ]) {
      expect(parseAiJson(reply), {'is_food': true});
    }
  });
}

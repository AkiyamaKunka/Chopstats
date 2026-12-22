// The card's macro grams (format.dart displayMacro): a number prints as
// formatGrams rounds it (display_grams_test), so a stored whole double has
// no ".0". Use, a re-log and an applied lookup round the totals to 0.1 g,
// and a model reply can say 12.0 too; the card showed "12.0g" beside "9g"
// (seen in the simulator, 2026-11-09).
import 'package:calorie_tracker/core/contracts.dart' show Meal;
import 'package:calorie_tracker/ui/format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String grams(Object? v) =>
      displayMacro({'total_protein_g': v}, 'total_protein_g');

  test('a whole macro prints without ".0"; a fraction keeps its digit only '
      'under 10 g', () {
    expect(grams(12), '12');
    expect(grams(12.0), '12');
    expect(grams(12.5), '13');
    expect(grams(0.3), '0.3');
  });

  test('what is no finite number still renders raw', () {
    expect(grams('48.1'), '48.1');
    expect(grams('about 20'), 'about 20');
    expect(grams(double.nan), 'NaN');
    expect(grams(double.infinity), 'Infinity');
  });

  test('nothing, zero and a missing key still print 0', () {
    expect(grams(null), '0');
    expect(grams(0), '0');
    expect(grams(0.0), '0');
    expect(displayMacro(const {}, 'total_protein_g'), '0');
  });

  // formatOneDecimal: the usual offer card, the restaurant card, Edit
  // meal's note card and the Body screen (fmtBodyValue) share it.
  test('formatOneDecimal: whole numbers bare, anything else to 0.1', () {
    expect(formatOneDecimal(0), '0');
    expect(formatOneDecimal(12), '12');
    expect(formatOneDecimal(12.0), '12');
    expect(formatOneDecimal(12.5), '12.5');
    expect(formatOneDecimal(12.34), '12.3');
    expect(formatOneDecimal(179.8933), '179.9');
    expect(formatOneDecimal(-3.5), '-3.5');
    expect(formatOneDecimal(1e6), '1000000');
  });

  // A whole number that arithmetic left a binary hair off is whole: 150 lb
  // stored as kg reads back as 149.99999999999997 lb, 13 in as
  // 13.000000000000002 in, and three cards' 23.7 + 69.4 + 14.9 g add up to
  // 108.00000000000001 g. Each printed 'N.0' (150.0 lb on the Body tab)
  // beside a bare '151' (h1213 r4math-1). Only that noise counts: a value
  // genuinely off a whole number is the open decision pinned below.
  test('formatOneDecimal: binary noise around a whole number prints bare',
      () {
    expect(formatOneDecimal(149.99999999999997), '150');
    expect(formatOneDecimal(13.000000000000002), '13');
    expect(formatOneDecimal(108.00000000000001), '108');
    expect(formatOneDecimal(-1e-12), '0');
    expect(formatOneDecimal(-2.9999999999999996), '-3');
  });

  test('formatOneDecimal: a day\'s summed one-decimal grams print bare', () {
    Meal m(int id, num protein) => Meal(
        id: id,
        date: '2026-12-13',
        time: '12:00 PM',
        timestamp: '',
        source: 'test',
        analysis: {
          'is_food': true,
          'total_calories': 500,
          'total_protein_g': protein,
        });
    final totals = todayTotals([m(1, 23.7), m(2, 69.4), m(3, 14.9)]);
    expect(formatOneDecimal(totals.protein), '108');
    // Day detail's total card legend: '${formatGrams(grams)} g'.
    expect(formatGrams(totals.protein), '108');
  });

  // OPEN OWNER DECISION (review 171, 2026-11-13). Wholeness is checked on
  // the RAW value, as in the five copies formatOneDecimal replaced, so a
  // value just off a whole number keeps its '.0' (the '12.0g beside 9g'
  // look displayMacro fixed on 2026-11-09). Checking after rounding to 0.1
  // would print '12' and '80' on the usual offer card, the restaurant card,
  // Edit meal's note card and Body values: change these pins only with the
  // owner's choice.
  test('formatOneDecimal: a value just off a whole number keeps its ".0"',
      () {
    expect(formatOneDecimal(12.04), '12.0');
    expect(formatOneDecimal(79.99999), '80.0');
  });
}

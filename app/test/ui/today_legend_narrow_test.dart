// The rows beside Today's ring (Protein / Carbs / Fat, 蛋白质 / 碳水 / 脂肪;
// until 1.11 Typical / Burn / Eaten, the numbers in the story below) on a
// narrow phone at the standard text sizes (bug hunt 2026-12-12, ui-1).
// On a 320-pt screen (an iPhone SE 2/3 or 12/13 mini with Display Zoom,
// an SE 1st gen on iOS 15) the rows beside the 144-pt ring got 96 pt and
// every label was cut beside its number, at every standard size: 'Ty…
// ~2,380', '日… ~2,380', only '…' at xxxL. The number never gave way: a
// Row lays a non-flex child out at its natural width, so the value's
// FittedBox never shrank it. Android at 150% (not yet "large text") cut
// them on a 375-pt phone too.
//
// The hero now stacks (the ring above, the rows the card's full width
// under it) whenever a row does not fit beside the ring, as it already did
// at the accessibility sizes; a row that still lacks the room puts its
// number under its label. Wide enough phones keep the ring beside the
// rows.
//
// Room alone decides at the accessibility sizes too. There every row used
// to take two lines, also the ones that fit on one, and the card filled the
// first screen with no meal in view. A number ends at its row's right edge
// on either line: at the largest size only some rows fit on one line, and
// the numbers still make one column.
//
// The glyph-exact cases measure with the iPhone's own fonts (macOS only,
// skipped elsewhere); the structural checks hold for any font, CI's test
// font included.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/garmin_client.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart' show AppSpace;
import 'package:calorie_tracker/ui/widgets/calorie_ring.dart'
    show ArithmeticRow, CalorieRing;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

final _now = DateTime(2026, 12, 12, 19, 30);

/// Protein, carbs and fat.
typedef _Grams = (num, num, num);

Meal _meal(int id, int daysAgo, num kcal, [_Grams grams = (30, 60, 20)]) {
  final d = isoDate(DateTime(_now.year, _now.month, _now.day - daysAgo));
  return Meal(
    id: id,
    date: d,
    time: '12:00 PM',
    timestamp: '${d}T12:00:00',
    source: 'app_photo',
    imageHash: 'n$id',
    analysis: {
      'is_food': true,
      'meal_description': 'Lunch',
      'total_calories': kcal,
      'total_protein_g': grams.$1,
      'total_carbs_g': grams.$2,
      'total_fat_g': grams.$3,
    },
  );
}

/// (name, today's kcal, its grams, the prior days' kcal, Garmin active burn)
typedef _Day = (String, num, _Grams, List<num>, double);

/// An ordinary day.
const _Day _threeDigit =
    ('3-digit', 2150, (142, 288, 76), [2380, 2410, 2290], 1180);

/// The widest numbers: grams of four digits.
const _Day _fourDigit =
    ('4-digit', 12345, (1042, 2388, 976), [10400, 10600, 10500], 1180);

Widget _today(_Day day) {
  final (_, todayKcal, grams, prior, burn) = day;
  final dao = FakeDao()..seed(_meal(1, 0, todayKcal, grams));
  for (var i = 0; i < prior.length; i++) {
    dao.seed(_meal(10 + i, i + 1, prior[i]));
  }
  return Scaffold(
    body: TodayScreen(
      dao: dao,
      now: () => _now,
      garminDaily: (date) async => GarminDaily(
          activeCalories: burn,
          steps: 8000,
          distanceM: 6200,
          activityCount: 1),
    ),
  );
}

/// [text] as drawn inside [row].
Finder _in(ArithmeticRow row, String text) => find.descendant(
    of: find.byWidget(row),
    matching: find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText() == text));

RenderParagraph _para(WidgetTester tester, Finder f) =>
    tester.renderObject<RenderParagraph>(f);

/// The width [p]'s text takes on one line.
double _natural(RenderParagraph p) => p.getMaxIntrinsicWidth(double.infinity);

/// What [row] needs to keep its label and number on one line: the dot
/// (8), the gap after it (8), the label, at least 8 between the label
/// and the number, and the number.
double _oneLine(WidgetTester tester, ArithmeticRow row) =>
    8 +
    8 +
    _natural(_para(tester, _in(row, row.label))) +
    8 +
    _natural(_para(tester, _in(row, row.value)));

List<ArithmeticRow> _rows(WidgetTester tester) =>
    tester.widgetList<ArithmeticRow>(find.byType(ArithmeticRow)).toList();

/// The ring sits above the meal count, the first line of the rows' column.
bool _stacked(WidgetTester tester) {
  final ring = tester.getRect(find.byType(CalorieRing));
  final count = tester.getRect(find.byKey(const Key('todayMealCount')));
  if (count.top >= ring.bottom) return true;
  expect(count.left, greaterThanOrEqualTo(ring.right),
      reason: 'the rows are either beside the ring or under it');
  return false;
}

/// The label and the number of [row] share a line, the number after the
/// label.
bool _onOneLine(WidgetTester tester, ArithmeticRow row) {
  final label = tester.getRect(_in(row, row.label));
  final value = tester.getRect(_in(row, row.value));
  return value.left >= label.right - 0.01 && value.top < label.bottom;
}

/// Every legend row reads whole: no label cut to an ellipsis, every number
/// drawn at its full size.
void _expectWhole(WidgetTester tester, String tag) {
  final rows = _rows(tester);
  expect(rows, hasLength(3), reason: '$tag: protein, carbs and fat');
  for (final row in rows) {
    final label = _para(tester, _in(row, row.label));
    expect(label.didExceedMaxLines, isFalse,
        reason: '$tag: "${row.label}" is cut beside "${row.value}" '
            '(${label.size.width.toStringAsFixed(1)} of '
            '${_natural(label).toStringAsFixed(1)} pt)');
    final value = _in(row, row.value);
    expect(tester.getRect(value).width,
        closeTo(_natural(_para(tester, value)), 0.01),
        reason: '$tag: "${row.value}" is drawn smaller than its size');
  }
}

/// Every number ends at its row's right edge, beside its label or under it.
void _expectOneColumn(WidgetTester tester, String tag) {
  for (final row in _rows(tester)) {
    expect(tester.getRect(_in(row, row.value)).right,
        closeTo(tester.getRect(find.byWidget(row)).right, 0.01),
        reason: '$tag: "${row.value}" ends at the right edge');
  }
}

void main() {
  setUpAll(loadIphoneFonts);

  Future<void> pumpToday(WidgetTester tester, _Day day,
      {required String lang, required double width, double scale = 1.0}) =>
      pumpApp(tester, _today(day),
          // Tall, so the whole hero lays out on screen.
          size: Size(width, 1400),
          locale: Locale(lang),
          scale: scale);

  group('iPhone fonts', () {
    // 320 pt at every standard iOS size (xS to xxxL), a 360-pt Android
    // phone at 130% and a 375-pt one at 150%: the last two are still
    // standard sizes here (large text starts above 1.5x).
    const cases = [
      (320.0, 0.824),
      (320.0, 0.941),
      (320.0, 1.0),
      (320.0, 1.118),
      (320.0, 1.235),
      (320.0, 1.353),
      (360.0, 1.3),
      (375.0, 1.5),
    ];
    for (final lang in const ['en', 'zh']) {
      for (final (width, scale) in cases) {
        for (final day in const [_threeDigit, _fourDigit]) {
          final tag = '$lang ${width.toInt()} pt ${scale}x ${day.$1}';
          testWidgets('$tag: every legend row reads whole on one line',
              (tester) async {
            await pumpToday(tester, day,
                lang: lang, width: width, scale: scale);
            expect(tester.takeException(), isNull);
            _expectWhole(tester, tag);
            for (final row in _rows(tester)) {
              expect(_onOneLine(tester, row), isTrue,
                  reason: '$tag: "${row.label}" and "${row.value}" share '
                      'a line under the ring');
            }
            // At the smallest size of all the rows can fit in the 96 pt.
            if (width == 320 && scale > 0.9) {
              expect(_stacked(tester), isTrue,
                  reason: '$tag: the ring moves above the rows');
            }
          }, skip: !haveIphoneFonts);
        }
      }

      // Controls: phones wide enough keep the ring beside the rows, each
      // label and its number on one line.
      for (final width in const [375.0, 390.0]) {
        final tag = '$lang ${width.toInt()} pt 1.0x';
        testWidgets('$tag: the ring stays beside the rows', (tester) async {
          await pumpToday(tester, _threeDigit, lang: lang, width: width);
          expect(tester.takeException(), isNull);
          expect(_stacked(tester), isFalse, reason: tag);
          _expectWhole(tester, tag);
          final ring = tester.getRect(find.byType(CalorieRing));
          for (final row in _rows(tester)) {
            expect(tester.getRect(find.byWidget(row)).left,
                greaterThanOrEqualTo(ring.right));
            expect(_onOneLine(tester, row), isTrue,
                reason: '$tag: "${row.label}" keeps its number beside it');
          }
        }, skip: !haveIphoneFonts);
      }

      // The accessibility sizes, on a 390-pt phone and on the narrowest.
      for (final (width, scale) in const [
        (390.0, 1.65),
        (390.0, 2.0),
        (390.0, 2.35),
        (320.0, 1.65),
        (320.0, 2.0),
      ]) {
        for (final day in const [_threeDigit, _fourDigit]) {
          final tag = '$lang ${width.toInt()} pt ${scale}x ${day.$1}';
          testWidgets('$tag: every legend row reads whole on one line',
              (tester) async {
            await pumpToday(tester, day,
                lang: lang, width: width, scale: scale);
            expect(tester.takeException(), isNull);
            expect(_stacked(tester), isTrue,
                reason: '$tag: the ring stays above the rows');
            _expectWhole(tester, tag);
            for (final row in _rows(tester)) {
              expect(_onOneLine(tester, row), isTrue,
                  reason: '$tag: "${row.label}" and "${row.value}" both fit');
            }
          }, skip: !haveIphoneFonts);
        }
      }
    }

    // The largest size (AX5) on a 390-pt phone: 'Protein' and its number
    // need more than the card has, 蛋白质 and its number do not.
    for (final (lang, under) in const [
      ('en', ['Protein']),
      ('zh', <String>[]),
    ]) {
      testWidgets('$lang 390 pt 3.12x: only a row without the room takes two '
          'lines, and the numbers make one column', (tester) async {
        await pumpToday(tester, _threeDigit,
            lang: lang, width: 390, scale: 3.12);
        expect(tester.takeException(), isNull);
        _expectWhole(tester, lang);
        final rows = _rows(tester);
        expect([
          for (final row in rows)
            if (!_onOneLine(tester, row)) row.label
        ], under);
        _expectOneColumn(tester, lang);
      }, skip: !haveIphoneFonts);
    }
  });

  // These hold for whatever font draws the text (the iPhone's here, the
  // test font on CI): the decision is measured, so the test measures too.
  group('any font', () {
    for (final lang in const ['en', 'zh']) {
      for (final width in const [320.0, 390.0, 800.0]) {
        final tag = '$lang ${width.toInt()} pt';
        testWidgets('$tag: the ring stays beside the rows exactly when '
            'every row fits there on one line', (tester) async {
          await pumpToday(tester, _threeDigit, lang: lang, width: width);
          expect(tester.takeException(), isNull);
          final rows = _rows(tester);
          expect(rows, hasLength(3));
          var need = 0.0;
          for (final row in rows) {
            final w = _oneLine(tester, row);
            if (w > need) need = w;
          }
          // The line of the typical day starts at the card's padding.
          final card = tester.getRect(find.byKey(const Key('todayHero')));
          final line =
              tester.getRect(find.byKey(const Key('todayTypicalLine')));
          final inner = card.width - 2 * (line.left - card.left);
          final ring = tester.getRect(find.byType(CalorieRing)).width;
          final beside = inner - ring - AppSpace.s16;
          expect(_stacked(tester), beside < need,
              reason: '$tag: ${beside.toStringAsFixed(1)} pt beside the '
                  'ring, the widest row needs ${need.toStringAsFixed(1)}');
          if (width == 320) {
            expect(_stacked(tester), isTrue,
                reason: '$tag: 96 pt beside the ring is never enough');
          }
          if (width == 800) {
            expect(_stacked(tester), isFalse, reason: tag);
          }
          for (final row in rows) {
            final label = _para(tester, _in(row, row.label));
            expect(label.didExceedMaxLines, isFalse,
                reason: '$tag: "${row.label}" is cut');
            final rowWidth = tester.getRect(find.byWidget(row)).width;
            expect(_onOneLine(tester, row),
                _oneLine(tester, row) <= rowWidth + 0.01,
                reason: '$tag: "${row.label}" keeps its number beside it '
                    'exactly when both fit');
          }
        });
      }
    }

    // 800 pt: every row has the room, whatever the font.
    for (final lang in const ['en', 'zh']) {
      for (final width in const [320.0, 390.0, 800.0]) {
        for (final scale in const [2.0, 3.12]) {
          final tag = '$lang ${width.toInt()} pt ${scale}x';
          testWidgets('$tag: a row keeps its number beside its label exactly '
              'when both fit, and the numbers make one column',
              (tester) async {
            await pumpToday(tester, _threeDigit,
                lang: lang, width: width, scale: scale);
            expect(tester.takeException(), isNull);
            final rows = _rows(tester);
            expect(rows, hasLength(3));
            for (final row in rows) {
              expect(_para(tester, _in(row, row.label)).didExceedMaxLines,
                  isFalse,
                  reason: '$tag: "${row.label}" is cut');
              final rowWidth = tester.getRect(find.byWidget(row)).width;
              final fits = _oneLine(tester, row) <= rowWidth + 0.01;
              if (width == 800) expect(fits, isTrue, reason: tag);
              expect(_onOneLine(tester, row), fits,
                  reason: '$tag: "${row.label}"');
            }
            _expectOneColumn(tester, tag);
          });
        }
      }
    }

    // One row on its own, at the width it needs and 1 pt less.
    for (final (emphasized, scale) in const [
      (false, 1.0),
      (true, 1.0),
      (false, 2.0),
      (true, 2.0),
    ]) {
      testWidgets('a row ${emphasized ? '(emphasized) ' : ''}without room '
          'for one line puts its number under its whole label, ${scale}x',
          (tester) async {
        Future<ArithmeticRow> pumpRow(double width) async {
          await pumpApp(
              tester,
              Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: ArithmeticRow(
                        label: 'Typical',
                        value: '~2,380',
                        dot: Colors.grey,
                        emphasized: emphasized),
                  ),
                ),
              ),
              // Wider than any font needs at this size.
              size: const Size(800, 844),
              scale: scale);
          expect(tester.takeException(), isNull, reason: 'at $width pt');
          return tester.widget<ArithmeticRow>(find.byType(ArithmeticRow));
        }

        final need = _oneLine(tester, await pumpRow(600));
        var row = await pumpRow(need);
        expect(_onOneLine(tester, row), isTrue,
            reason: 'at ${need.toStringAsFixed(1)} pt it fits');
        _expectOneColumn(tester, 'beside its label');
        row = await pumpRow(need - 1);
        expect(_onOneLine(tester, row), isFalse,
            reason: '1 pt short, the number goes under the label');
        final label = _para(tester, _in(row, row.label));
        expect(label.didExceedMaxLines, isFalse);
        expect(label.size.width, greaterThanOrEqualTo(_natural(label) - 0.01),
            reason: 'the label reads whole on its line');
        final value = _in(row, row.value);
        expect(tester.getRect(value).top,
            greaterThanOrEqualTo(tester.getRect(_in(row, row.label)).bottom -
                0.5));
        expect(tester.getRect(value).width,
            closeTo(_natural(_para(tester, value)), 0.01),
            reason: 'the number keeps its size under the label');
        _expectOneColumn(tester, 'under its label');
        // Far too narrow for anything: still no overflow.
        await pumpRow(40);
      });
    }
  });
}

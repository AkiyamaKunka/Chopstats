// Edit meal's linked numbers (owner request 2026-12-04): editing calories
// scales protein, carbs and fat; editing one of them moves the calories by
// 4 / 4 / 9 kcal per gram; a total edit over items rewrites the items so
// their sums equal what was typed; a number typed into a field that was
// empty is the user's (the empty-field rule), in a group and in the totals
// of a meal with items alike. Pure rules, no widgets: every case here is a
// baseline (the texts and flags when the edit began), the field typed and
// its text now.
import 'dart:math' show Random;

import 'package:calorie_tracker/ui/meal_edit_logic.dart';
import 'package:calorie_tracker/ui/meal_link_logic.dart';
import 'package:calorie_tracker/ui/widgets/macro_chart.dart'
    show MacroPalette, macroSlices;
import 'package:flutter_test/flutter_test.dart';

const kcal = LinkField.calories;
const protein = LinkField.protein;
const carbs = LinkField.carbs;
const fat = LinkField.fat;
const macros = [protein, carbs, fat];

/// A group's four texts: calories, protein, carbs, fat.
GroupTexts g(String calories, String protein, String carbs, String fat) =>
    (calories: calories, protein: protein, carbs: carbs, fat: fat);

/// An item row: name, calories, protein, carbs, fat.
RowTexts r(String name, String calories, String protein, String carbs,
        String fat) =>
    (name: name, calories: calories, protein: protein, carbs: carbs, fat: fat);

/// One keystroke in a group that links fully (an existing meal).
GroupTexts type(GroupTexts base, LinkField field, String typed,
        {LinkFlags flags = LinkFlags.linked}) =>
    linkGroup(base: base, flags: flags, field: field, typed: typed).texts;

/// What every row of [rows] records as a start.
List<LinkFlags> startOf(List<RowTexts> rows) =>
    [for (final row in rows) LinkFlags.fromTexts(row.numbers)];

/// One keystroke in a total of a meal with [rows]. The totals link fully
/// (an existing meal) and the rows' flags are their start, unless given.
TotalsLink typeTotal(GroupTexts totals, List<RowTexts> rows, LinkField field,
        String typed,
        {LinkFlags flags = LinkFlags.linked, List<LinkFlags>? rowFlags}) =>
    linkTotals(
        totals: totals,
        rows: rows,
        flags: flags,
        rowFlags: rowFlags ?? startOf(rows),
        field: field,
        typed: typed);

/// One group across a visit to the editor, as the screen drives the rules:
/// every [type] is one focus on a field (a new baseline and its flags), and
/// each text in it is one keystroke worked out from that baseline.
class Visit {
  Visit(this.texts) : flags = LinkFlags.fromTexts(texts);

  GroupTexts texts;
  LinkFlags flags;

  void type(LinkField field, List<String> keystrokes) {
    final base = texts;
    final baseFlags = flags;
    for (final typed in keystrokes) {
      final out = linkGroup(
          base: base, flags: baseFlags, field: field, typed: typed);
      texts = out.texts;
      flags = out.flags;
    }
  }
}

/// The text the editor shows for the items' sum of [field] today
/// (_recomputeTotalsFromItems: MealDraft.itemTotals, clamped, plain).
String editorSum(List<RowTexts> rows, LinkField field) {
  final t = MealDraft(
    description: '',
    dateIso: '2026-12-04',
    time: '12:00 PM',
    calories: '',
    protein: '',
    carbs: '',
    fat: '',
    items: [
      for (final row in rows)
        MealItemDraft(
          name: row.name,
          calories: row.calories,
          protein: row.protein,
          carbs: row.carbs,
          fat: row.fat,
        ),
    ],
  ).itemTotals();
  final v = switch (field) {
    LinkField.calories => t.calories.clamp(0, maxMealCalories),
    LinkField.protein => t.protein.clamp(0, maxMacroGrams),
    LinkField.carbs => t.carbs.clamp(0, maxMacroGrams),
    LinkField.fat => t.fat.clamp(0, maxMacroGrams),
  };
  return v == v.roundToDouble() ? v.round().toString() : v.toString();
}

/// A meal with item rows across a visit to the editor, as the screen drives
/// the rules: every call is one focus on a field (a new baseline and its
/// flags), and each text in it is one keystroke worked out from that
/// baseline. After a keystroke in a row the totals show the rows' sums, as
/// the editor's own recompute writes them; the totals keep their flags.
class MealVisit {
  MealVisit(this.totals, List<RowTexts> rows, {LinkFlags? flags})
      : rows = List.of(rows),
        flags = flags ?? LinkFlags.fromTexts(totals),
        rowFlags = startOf(rows);

  GroupTexts totals;
  List<RowTexts> rows;
  LinkFlags flags;
  List<LinkFlags> rowFlags;

  void typeTotal(LinkField field, List<String> keystrokes) {
    final baseTotals = totals;
    final baseRows = rows;
    final baseFlags = flags;
    final baseRowFlags = rowFlags;
    for (final typed in keystrokes) {
      final out = linkTotals(
          totals: baseTotals,
          rows: baseRows,
          flags: baseFlags,
          rowFlags: baseRowFlags,
          field: field,
          typed: typed);
      totals = out.totals;
      rows = out.rows;
      flags = out.flags;
      rowFlags = out.rowFlags;
    }
  }

  void typeRow(int i, LinkField field, List<String> keystrokes) {
    final base = rows[i].numbers;
    final baseFlags = rowFlags[i];
    for (final typed in keystrokes) {
      final out = linkGroup(
          base: base, flags: baseFlags, field: field, typed: typed);
      final t = out.texts;
      rows = List.of(rows)
        ..[i] = r(rows[i].name, t.calories, t.protein, t.carbs, t.fat);
      rowFlags = List.of(rowFlags)..[i] = out.flags;
      totals = g(editorSum(rows, kcal), editorSum(rows, protein),
          editorSum(rows, carbs), editorSum(rows, fat));
    }
  }
}

num? read(String text, LinkField field) => parseNumberField(text,
        label: 'x', max: field == kcal ? maxMealCalories : maxMacroGrams)
    .value;

bool isNumber(String text, LinkField field) =>
    text.trim().isNotEmpty &&
    parseNumberField(text,
            label: 'x', max: field == kcal ? maxMealCalories : maxMacroGrams)
        .ok;

bool isInvalid(String text, LinkField field) => !parseNumberField(text,
        label: 'x', max: field == kcal ? maxMealCalories : maxMacroGrams)
    .ok;

/// A count of tenths as the form writes it: "57.3", and "57" for 57.0.
String tenths(int t) => t % 10 == 0 ? '${t ~/ 10}' : '${t ~/ 10}.${t % 10}';

/// [text] in tenths (0 when blank or not a number).
int tenthsOf(String text, LinkField field) =>
    ((read(text, field) ?? 0) * 10).round();

/// [n] ÷ [d] as a whole number, a half going up ([n] at least 0).
int half(int n, int d) => (2 * n + d) ~/ (2 * d);

/// The totals of [totals] that the items of [rows] lack: a number over 0
/// where every item holds blank or 0 (or a text that is not a number).
Set<LinkField> lackingOf(GroupTexts totals, List<RowTexts> rows) => {
      for (final f in LinkField.values)
        if ((read(totals[f], f) ?? 0) > 0 &&
            rows
                .where((row) => !row.isBlank)
                .every((row) => (read(row[f], f) ?? 0) == 0))
          f,
    };

/// What a link writes: whole kcal; grams to 0.1 with ".0" dropped; "." for
/// the decimal point; no separators.
final wholeKcal = RegExp(r'^(0|[1-9]\d*)$');
final tenthGrams = RegExp(r'^(0|[1-9]\d*)(\.[1-9])?$');

/// The sample meal of the design: a stored total of 482 kcal over two
/// items.
final mealTotals = g('482', '50', '51', '5');
final mealRows = [
  r('Grilled chicken (~150 g)', '248', '46', '0', '5'),
  r('Steamed rice (~180 g)', '234', '4', '51', '0'),
];

/// A new meal or a new row: nothing in any field.
const allEmpty = LinkFlags(
  calories: LinkFlag.empty,
  protein: LinkFlag.empty,
  carbs: LinkFlag.empty,
  fat: LinkFlag.empty,
);

/// Every number typed by hand into an empty field.
const allTyped = LinkFlags(
  calories: LinkFlag.typed,
  protein: LinkFlag.typed,
  carbs: LinkFlag.typed,
  fat: LinkFlag.typed,
);

/// Stored with calories only: no breakdown yet.
const caloriesOnly = LinkFlags(
  protein: LinkFlag.empty,
  carbs: LinkFlag.empty,
  fat: LinkFlag.empty,
);

/// Protein, carbs and fat typed by hand first: the links filled the
/// calories, and the user has not typed them.
const macrosFirst = LinkFlags(
  calories: LinkFlag.empty,
  protein: LinkFlag.typed,
  carbs: LinkFlag.typed,
  fat: LinkFlag.typed,
);

void main() {
  test('4 / 4 / 9 kcal per gram, and the macro bar still uses them', () {
    expect(kcalPerGramProtein, 4);
    expect(kcalPerGramCarbs, 4);
    expect(kcalPerGramFat, 9);
    final slices = macroSlices(
        proteinG: 10, carbsG: 10, fatG: 10, palette: MacroPalette.light);
    expect([for (final s in slices) s.kcal], [40, 40, 90]);
  });

  test('a field is read by its name', () {
    final texts = g('500', '40', '50', '15.5');
    expect([for (final f in LinkField.values) texts[f]],
        ['500', '40', '50', '15.5']);
    final row = r('Rice', '234', '4', '51', '0');
    expect([for (final f in LinkField.values) row[f]], ['234', '4', '51', '0']);
    expect(row.numbers, g('234', '4', '51', '0'));
    // A row with nothing in any of its five fields is not an item.
    expect(row.isBlank, isFalse);
    expect(r('', '', '', '', '').isBlank, isTrue);
    expect(r('  ', ' ', '', '', ' ').isBlank, isTrue);
    expect(r('Toast', '', '', '', '').isBlank, isFalse);
    expect(r('', '', '', '0', '').isBlank, isFalse);
  });

  group('calories typed in a group (R1a)', () {
    final base = g('500', '40', '50', '15.5');

    test('"6", "60", "600" typed over 500: each from the baseline, never '
        'from the keystroke before', () {
      expect(type(base, kcal, '6'), g('6', '0.5', '0.6', '0.2'));
      expect(type(base, kcal, '60'), g('60', '4.8', '6', '1.9'));
      // Exactly baseline × 600 / 500.
      expect(type(base, kcal, '600'), g('600', '48', '60', '18.6'));
    });

    test('scales down too; grams go to 0.1 and a half goes up', () {
      expect(type(base, kcal, '250'), g('250', '20', '25', '7.8'));
      // 33.3 × 1.5 = 49.95, 12.25 × 1.5 = 18.375, 0.3 × 1.5 = 0.45.
      expect(type(g('500', '33.3', '12.25', '0.3'), kcal, '750'),
          g('750', '50', '18.4', '0.5'));
    });

    test('a blank, invalid, negative or over-bound typed value puts the '
        'others back at their baseline texts', () {
      for (final typed in [
        '',
        '   ',
        'abc',
        '-600',
        '20001',
        '1,200',
        '1.2.3',
        '6 00',
        'NaN',
        'Infinity',
        '1e9',
        '600千卡',
      ]) {
        expect(type(base, kcal, typed), g(typed, '40', '50', '15.5'),
            reason: 'typed "$typed"');
      }
    });

    test('a decimal, a comma decimal and native digits are read as the form '
        'reads them', () {
      // × 1.201: 48.04, 60.05, 18.6155.
      expect(type(base, kcal, '600.5'), g('600.5', '48', '60.1', '18.6'));
      expect(type(base, kcal, '600,5'), g('600,5', '48', '60.1', '18.6'));
      expect(type(base, kcal, '٦٠٠'), g('٦٠٠', '48', '60', '18.6'));
      expect(type(base, kcal, ' 600 '), g(' 600 ', '48', '60', '18.6'));
    });

    test('baseline calories blank, 0 or invalid: nothing to scale from', () {
      for (final was in ['', ' ', '0', '0.0', '0,0', 'abc', '-500', '25000']) {
        expect(type(g(was, '40', '50', '15.5'), kcal, '600'),
            g('600', '40', '50', '15.5'),
            reason: 'baseline calories "$was"');
      }
    });

    test('new calories 0: every non-empty macro becomes 0, a blank one stays '
        'blank', () {
      expect(type(g('500', '40', '', '15.5'), kcal, '0'), g('0', '0', '', '0'));
      expect(type(g('500', '40', '0', '0.0'), kcal, '0.0'),
          g('0.0', '0', '0', '0.0'));
    });

    test('a blank macro stays blank, a 0 stays as written, and one whose own '
        'text is invalid stays as typed', () {
      expect(type(g('500', '', '0', '0.0'), kcal, '600'),
          g('600', '', '0', '0.0'));
      expect(type(g('500', 'abc', '50', '-3'), kcal, '600'),
          g('600', 'abc', '60', '-3'));
      expect(type(g('500', '2500', '50', '1,200'), kcal, '600'),
          g('600', '2500', '60', '1,200'));
    });

    test('a scaled macro is clamped at 2000 g; 20000 kcal can be typed', () {
      expect(type(g('100', '300', '1500', '0.1'), kcal, '20000'),
          g('20000', '2000', '2000', '20'));
      // At the bound already: the same value keeps its text.
      expect(type(g('100', '2000', '10', '0'), kcal, '200'),
          g('200', '2000', '20', '0'));
    });

    test('the baseline typed back restores every text exactly', () {
      final odd = g('500', '12.345', '50.0', '7,5');
      // While it differs: 12.36969 → 12.4, 50.1; 7.515 → 7.5 is the
      // baseline value, so its text stays.
      expect(type(odd, kcal, '501'), g('501', '12.4', '50.1', '7,5'));
      expect(type(odd, kcal, '500'), odd);
      for (final same in ['500.0', '0500', '500,0', ' 500 ', '5e2', '٥٠٠']) {
        expect(type(odd, kcal, same), g(same, '12.345', '50.0', '7,5'),
            reason: 'typed "$same"');
      }
    });

    test('a value equal to its baseline value keeps the baseline text', () {
      // 12.30 × 1.001 = 12.3123 → 12.3: the same number as "12.30".
      expect(type(g('1000', '12.30', '0,5', '100'), kcal, '1001'),
          g('1001', '12.30', '0,5', '100.1'));
    });

    test('a comma-decimal baseline is scaled and written with a point', () {
      expect(type(g('500', '12,5', '0,25', '1.50'), kcal, '1000'),
          g('1000', '25', '0.5', '3'));
    });

    test('baseline calories with decimals scale exactly', () {
      expect(type(g('482.5', '50', '51', '5'), kcal, '965'),
          g('965', '100', '102', '10'));
    });
  });

  group('protein, carbs or fat typed in a group (R1b)', () {
    final base = g('500', '40', '50', '10');

    test('each gram of protein or carbs moves the calories by 4, of fat by 9',
        () {
      expect(type(base, protein, '50'), g('540', '50', '50', '10'));
      expect(type(base, protein, '30'), g('460', '30', '50', '10'));
      expect(type(base, carbs, '60'), g('540', '40', '60', '10'));
      expect(type(base, carbs, '40'), g('460', '40', '40', '10'));
      expect(type(base, fat, '20'), g('590', '40', '50', '20'));
      expect(type(base, fat, '0'), g('410', '40', '50', '0'));
    });

    test('the calories keep what the baseline had beyond 4 / 4 / 9', () {
      // 4×40 + 4×50 + 9×10 is 450, the meal says 500: +10 g protein is
      // 540, not 490.
      expect(type(base, protein, '50').calories, '540');
    });

    test('keystrokes are worked out from the baseline', () {
      final b = g('500', '50', '45', '10');
      expect(type(b, protein, '5').calories, '320');
      expect(type(b, protein, '55').calories, '520');
      expect(type(b, protein, '').calories, '500');
    });

    test('the calories are whole; a half goes up', () {
      expect(type(base, protein, '40.1').calories, '500'); // +0.4
      expect(type(base, protein, '40.2').calories, '501'); // +0.8
      expect(type(base, protein, '40.125').calories, '501'); // +0.5
      expect(type(base, fat, '10.5').calories, '505'); // +4.5
      expect(type(base, fat, '9.5').calories, '496'); // −4.5 → 495.5
    });

    test('a blank typed value puts the calories back at their baseline text; '
        'one the form cannot read (not a number, negative, over the bound) '
        'holds 0 g, as 0 typed does; the other two never change', () {
      for (final typed in ['', '  ']) {
        expect(type(base, protein, typed), g('500', typed, '50', '10'),
            reason: 'typed "$typed"');
        expect(type(base, fat, typed), g('500', '40', '50', typed),
            reason: 'typed "$typed"');
      }
      for (final typed in [
        'abc',
        '-',
        '-5',
        '2001',
        '1,200',
        '..',
        '5..5',
        'NaN',
      ]) {
        // 40 g of protein gone is 160 kcal; 10 g of fat, 90.
        expect(type(base, protein, typed), g('340', typed, '50', '10'),
            reason: 'typed "$typed"');
        expect(type(base, fat, typed), g('410', '40', '50', typed),
            reason: 'typed "$typed"');
        for (final m in macros) {
          expect(type(base, m, typed).calories, type(base, m, '0').calories,
              reason: '${m.name} "$typed" as 0');
        }
      }
    });

    test('a macro the form cannot read holds 0 g at every moment: the '
        'calories show it while it stands, and the number typed over it in '
        'a later edit is counted once', () {
      // Stored 500 / 20 / 50 / 10: carbs "5..5" read 300 kcal while they
      // stand; 55 typed then is 520 (it was 720: 500 kept, plus 55 g).
      final stored = Visit(g('500', '20', '50', '10'));
      stored.type(carbs, ['5', '5.', '5..', '5..5']);
      expect(stored.texts, g('300', '20', '5..5', '10'));
      stored.type(carbs, ['5', '55']);
      expect(stored.texts, g('520', '20', '55', '10'));
      // An item's row, Chicken 300 / 25 / 40 / 5: protein "-25", then 25
      // typed is the item as stored.
      final chicken = Visit(g('300', '25', '40', '5'));
      chicken.type(protein, ['-', '-2', '-25']);
      expect(chicken.texts, g('200', '-25', '40', '5'));
      chicken.type(protein, ['2', '25']);
      expect(chicken.texts, g('300', '25', '40', '5'));
      // Hand entry: protein 10 (40 kcal), then "1..", then 12: 48, not 88.
      final hand = Visit(g('', '', '', ''));
      hand.type(protein, ['1', '10']);
      expect(hand.texts, g('40', '10', '', ''));
      hand.type(protein, ['1', '1.', '1..']);
      expect(hand.texts, g('0', '1..', '', ''));
      hand.type(protein, ['1', '12']);
      expect(hand.texts, g('48', '12', '', ''));
      expect(hand.flags.calories, LinkFlag.empty);
      // Macros typed first, 10 / 60 / 3 (307 kcal): carbs "6..0", then 60
      // again is 307.
      final first = Visit(g('', '', '', ''));
      first.type(protein, ['10']);
      first.type(carbs, ['60']);
      first.type(fat, ['3']);
      expect(first.texts, g('307', '10', '60', '3'));
      first.type(carbs, ['6', '6.', '6..', '6..0']);
      expect(first.texts, g('67', '10', '6..0', '3'));
      first.type(carbs, ['6', '60']);
      expect(first.texts, g('307', '10', '60', '3'));
      // Rice 300 / 5 / 60 / 1: carbs "6..0" read 60 kcal; 65 then is 320.
      final rice = Visit(g('300', '5', '60', '1'));
      rice.type(carbs, ['6..0']);
      expect(rice.texts, g('60', '5', '6..0', '1'));
      rice.type(carbs, ['65']);
      expect(rice.texts, g('320', '5', '65', '1'));
      // Over the bound: stored 500 / 25 / 50 / 10, protein "2500" reads
      // 400 kcal; 25 then is the meal as stored, every text as it was.
      final over = Visit(g('500', '25', '50', '10'));
      over.type(protein, ['2', '25', '250', '2500']);
      expect(over.texts, g('400', '2500', '50', '10'));
      over.type(protein, ['2', '25']);
      expect(over.texts, g('500', '25', '50', '10'));
      // The calories typed by hand stay the user's: a typo moves nothing.
      final label = Visit(g('', '', '', ''));
      label.type(kcal, ['320']);
      label.type(protein, ['10']);
      label.type(protein, ['1..']);
      expect(label.texts, g('320', '1..', '', ''));
      label.type(protein, ['10']);
      expect(label.texts, g('320', '10', '', ''));
    });

    test('a decimal, a comma decimal and native digits', () {
      expect(type(base, protein, '45.5'), g('522', '45.5', '50', '10'));
      expect(type(base, protein, '45,5'), g('522', '45,5', '50', '10'));
      expect(type(base, carbs, '٦٠'), g('540', '40', '٦٠', '10'));
      expect(type(base, fat, '2000'), g('18410', '40', '50', '2000'));
    });

    test('the calories are clamped at 0 and at 20000', () {
      expect(type(g('19990', '0', '0', '10'), fat, '20').calories, '20000');
      expect(type(g('100', '50', '0', '0'), protein, '0').calories, '0');
      // Already at the bound: the same value keeps its text.
      expect(type(g('20000', '0', '0', '10'), fat, '30').calories, '20000');
    });

    test('blank baseline calories count as 0; a blank baseline macro counts '
        'as 0', () {
      expect(type(g('', '10', '0', '0'), protein, '30'),
          g('80', '30', '0', '0'));
      expect(type(g('500', '', '50', '10'), protein, '10'),
          g('540', '10', '50', '10'));
      // No change from blank: the blank calories stay blank.
      expect(type(g('', '', '50', '10'), protein, '0'),
          g('', '0', '50', '10'));
    });

    test('calories whose own text is invalid stay as typed', () {
      expect(type(g('abc', '40', '50', '10'), protein, '50'),
          g('abc', '50', '50', '10'));
      expect(type(g('25000', '40', '50', '10'), fat, '20'),
          g('25000', '40', '50', '20'));
    });

    test('a typed field whose baseline text is invalid counts as 0 g, as it '
        'does in the sums: what is typed over it is all change', () {
      expect(type(g('500', '5o', '50', '10'), protein, '50'),
          g('700', '50', '50', '10'));
      expect(type(g('500', '40', '50', '3000'), fat, '30'),
          g('770', '40', '50', '30'));
      // Typed back, or typed as 0: nothing moves.
      expect(type(g('500', '5o', '50', '10'), protein, '5o'),
          g('500', '5o', '50', '10'));
      expect(type(g('500', '5o', '50', '10'), protein, '0'),
          g('500', '0', '50', '10'));
    });

    test('protein 10 typed by hand (40 kcal), carbs not a number, then 20 g '
        'of carbs typed over it: 120 kcal, as from blank carbs', () {
      final v = Visit(g('', '', '', ''));
      v.type(protein, ['1', '10']);
      v.type(carbs, ['x']);
      expect(v.texts, g('40', '10', 'x', ''));
      v.type(carbs, ['2', '20']);
      expect(v.texts, g('120', '10', '20', ''));
      // The same from blank carbs.
      final blank = Visit(g('', '', '', ''));
      blank.type(protein, ['10']);
      blank.type(carbs, ['20']);
      expect(blank.texts, v.texts);
    });

    test('the baseline typed back restores the calories text exactly', () {
      final odd = g('482.5', '40', '50', '10');
      expect(type(odd, protein, '41').calories, '487'); // 486.5
      expect(type(odd, protein, '40').calories, '482.5');
      for (final same in ['40.0', '040', '40,0', ' 40 ', '４０']) {
        expect(type(odd, protein, same), g('482.5', same, '50', '10'),
            reason: 'typed "$same"');
      }
    });

    test('a change too small to move a whole kcal keeps the baseline text',
        () {
      expect(type(g('0500', '40', '50', '10'), protein, '40.1').calories,
          '0500');
    });
  });

  group('the empty-field rule (R1c)', () {
    test('what a field records as its start', () {
      // An existing meal: every field links.
      expect(LinkFlags.fromTexts(g('500', '40', '50', '10')), LinkFlags.linked);
      expect(LinkFlags.fromTexts(g('500', '40', '0', '0')), LinkFlags.linked);
      // A new meal, a new row.
      expect(LinkFlags.fromTexts(g('', '', '', '')), allEmpty);
      expect(LinkFlags.fromTexts(g(' ', '0', '0.0', ' ')), allEmpty);
      expect(LinkFlags.fromTexts(g('0', '0', '0', '0')), allEmpty);
      // Stored with calories only: no breakdown yet.
      expect(LinkFlags.fromTexts(g('350', '0', '0', '0')), caloriesOnly);
      expect(LinkFlags.fromTexts(g('350', '', '', '')), caloriesOnly);
      expect(LinkFlags.fromTexts(g('350', '', '0', '0,0')), caloriesOnly);
      // A breakdown with one field blank: only that one started empty.
      expect(LinkFlags.fromTexts(g('350', '30', '', '0')),
          const LinkFlags(carbs: LinkFlag.empty));
      // Calories 0 over a breakdown.
      expect(LinkFlags.fromTexts(g('0', '30', '40', '10')),
          const LinkFlags(calories: LinkFlag.empty));
      // A text that is not a number is not empty.
      expect(LinkFlags.fromTexts(g('abc', 'x', '', '0')),
          const LinkFlags(carbs: LinkFlag.empty));
    });

    test('an existing meal links fully both ways', () {
      final v = Visit(g('500', '40', '50', '10'));
      expect(v.flags, LinkFlags.linked);
      v.type(kcal, ['6', '60', '600']);
      expect(v.texts, g('600', '48', '60', '12'));
      v.type(protein, ['5', '58']);
      expect(v.texts, g('640', '58', '60', '12'));
      v.type(fat, ['2']);
      expect(v.texts, g('550', '58', '60', '2'));
      expect(v.flags, LinkFlags.linked);
    });

    test('a label typed by hand, calories first, keeps every number', () {
      final v = Visit(g('', '', '', ''));
      v.type(kcal, ['3', '32', '320']);
      expect(v.texts, g('320', '', '', ''));
      v.type(protein, ['1', '10']);
      v.type(carbs, ['6', '60']);
      v.type(fat, ['3']);
      // 4×10 + 4×60 + 9×3 is 307; the label says 320.
      expect(v.texts, g('320', '10', '60', '3'));
      expect(v.flags, allTyped);
      // Still the user's numbers when a field is typed again.
      v.type(kcal, ['300']);
      expect(v.texts, g('300', '10', '60', '3'));
      v.type(carbs, ['65']);
      expect(v.texts, g('300', '10', '65', '3'));
    });

    test('macros typed first fill the calories with 4 / 4 / 9; calories typed '
        'afterwards keep every number', () {
      final v = Visit(g('', '', '', ''));
      v.type(protein, ['3']);
      expect(v.texts, g('12', '3', '', ''));
      v.type(protein, ['3', '30']);
      expect(v.texts, g('120', '30', '', ''));
      v.type(carbs, ['1', '10']);
      expect(v.texts, g('160', '30', '10', ''));
      v.type(fat, ['5']);
      expect(v.texts, g('205', '30', '10', '5'));
      // The links filled the calories: the user has not typed them.
      expect(v.flags.calories, LinkFlag.empty);
      // A macro typed again still moves them.
      v.type(protein, ['40']);
      expect(v.texts, g('245', '40', '10', '5'));
      // The label's own calories: every macro stays.
      v.type(kcal, ['2', '22', '220']);
      expect(v.texts, g('220', '40', '10', '5'));
      expect(v.flags, allTyped);
      v.type(fat, ['6']);
      expect(v.texts, g('220', '40', '10', '6'));
    });

    test('a macro cleared while typing takes its calories back', () {
      final v = Visit(g('', '', '', ''));
      v.type(protein, ['3', '30', '3', '']);
      expect(v.texts, g('', '', '', ''));
      expect(v.flags, allEmpty);
    });

    test('a macro typed by hand and deleted in a later edit takes its '
        'calories back too: the links wrote them', () {
      // Protein 30 and carbs 10 typed first: the links filled 160 kcal.
      const filled = LinkFlags(
        calories: LinkFlag.empty,
        protein: LinkFlag.typed,
        carbs: LinkFlag.typed,
        fat: LinkFlag.empty,
      );
      final base = g('160', '30', '10', '');
      // Deleted, the protein counts as 0 g: 10 g of carbs is 40 kcal.
      final gone =
          linkGroup(base: base, flags: filled, field: protein, typed: '');
      expect(gone.texts, g('40', '', '10', ''));
      expect(
          gone.flags,
          const LinkFlags(
            calories: LinkFlag.empty,
            protein: LinkFlag.empty,
            carbs: LinkFlag.typed,
            fat: LinkFlag.empty,
          ));
      // Typed again in a later edit, it is counted once: 25 g and 10 g.
      expect(type(gone.texts, protein, '25', flags: gone.flags),
          g('140', '25', '10', ''));
      // Spaces are a blank too.
      expect(type(base, protein, '  ', flags: filled).calories, '40');
      // In the edit that deletes it, every keystroke is still worked out
      // from the baseline, and the old number typed back restores it.
      expect(type(base, protein, '3', flags: filled).calories, '52');
      expect(type(base, protein, '30', flags: filled), base);
      // A text that is not a number holds 0 g, as the deleted one does.
      expect(type(base, protein, 'abc', flags: filled).calories, '40');
      // Fat gives back 9 kcal a gram.
      expect(type(g('205', '30', '10', '5'), fat, '', flags: macrosFirst),
          g('160', '30', '10', ''));
    });

    test('the same across a visit: a number typed into the wrong field, '
        'then deleted; the last macro deleted leaves 0 kcal', () {
      // The carbs typed into Protein by mistake, typed where they belong,
      // and the mistake deleted on a later visit to its field.
      final v = Visit(g('', '', '', ''));
      v.type(protein, ['6', '60']);
      v.type(carbs, ['6', '60']);
      expect(v.texts, g('480', '60', '60', ''));
      v.type(protein, ['6', '']);
      // 60 g of carbs is 240 kcal, not 480.
      expect(v.texts, g('240', '', '60', ''));
      // The carbs go too: nothing is left of what the links wrote. They
      // read 0, as they would had the carbs been typed as 0.
      v.type(carbs, ['']);
      expect(v.texts, g('0', '', '', ''));
      expect(v.flags, allEmpty);
    });

    test('a blank macro leaves calories the links did not fill from it: the '
        'user\'s own, a stored meal\'s, and a macro the meal already had', () {
      final base = g('160', '30', '10', '');
      // The label's own calories, typed by hand.
      expect(type(base, protein, '', flags: allTyped), g('160', '', '10', ''));
      // A stored meal's calories (R1b): back at their baseline text.
      expect(type(base, protein, ''), g('160', '', '10', ''));
      // A macro the meal already had was never counted into calories the
      // links filled: 40 g of carbs typed is the whole 160.
      final v = Visit(g('', '30', '', ''));
      v.type(carbs, ['40']);
      expect(v.texts, g('160', '30', '40', ''));
      v.type(protein, ['']);
      expect(v.texts, g('160', '', '40', ''));
      // Calories the user cleared hold nothing to give back.
      final cleared = Visit(g('', '', '', ''));
      cleared.type(kcal, ['320']);
      cleared.type(protein, ['10']);
      cleared.type(kcal, ['']);
      cleared.type(protein, ['']);
      expect(cleared.texts, g('', '', '', ''));
    });

    test('a stored meal with calories only: filling in the breakdown does not '
        'count those calories twice', () {
      for (final stored in [
        g('350', '0', '0', '0'),
        g('350', '', '', ''),
      ]) {
        final v = Visit(stored);
        v.type(protein, ['3', '30']);
        v.type(carbs, ['40']);
        v.type(fat, ['8']);
        expect(v.texts, g('350', '30', '40', '8'));
        // Typed into empty fields: they are the user's for this visit.
        v.type(kcal, ['400']);
        expect(v.texts, g('400', '30', '40', '8'));
      }
      // Calories typed first on such a meal: nothing to scale.
      final v = Visit(g('350', '0', '', '0'));
      v.type(kcal, ['700']);
      expect(v.texts, g('700', '0', '', '0'));
    });

    test('a field the user clears counts as empty again', () {
      final v = Visit(g('', '', '', ''));
      v.type(kcal, ['320']);
      expect(v.flags.calories, LinkFlag.typed);
      v.type(kcal, ['']);
      expect(v.flags.calories, LinkFlag.empty);
      // So the next macro fills the calories.
      v.type(protein, ['30']);
      expect(v.texts, g('120', '30', '', ''));
    });

    test('clearing and retyping in one edit is still an edit of the loaded '
        'number', () {
      final v = Visit(g('500', '50', '45', '10'));
      v.type(protein, ['', '6', '60']);
      expect(v.texts, g('540', '60', '45', '10'));
      expect(v.flags, LinkFlags.linked);
      v.type(kcal, ['', '2', '27', '270']);
      expect(v.texts, g('270', '30', '22.5', '5'));
      expect(v.flags, LinkFlags.linked);
    });

    test('a loaded field left blank is empty from then on', () {
      final v = Visit(g('500', '50', '45', '10'));
      v.type(protein, ['']);
      expect(v.texts, g('500', '', '45', '10'));
      expect(v.flags, const LinkFlags(protein: LinkFlag.empty));
      // The 500 still holds the old protein: typing it again adds nothing.
      v.type(protein, ['60']);
      expect(v.texts, g('500', '60', '45', '10'));
      expect(v.flags, const LinkFlags(protein: LinkFlag.typed));
      // And calories typed now leave the user's protein alone.
      v.type(kcal, ['1000']);
      expect(v.texts, g('1000', '60', '90', '20'));
    });

    test('calories the user typed are never rewritten by a macro', () {
      // Calories 0 over a breakdown, then typed.
      final v = Visit(g('0', '30', '40', '10'));
      v.type(kcal, ['300']);
      expect(v.texts, g('300', '30', '40', '10'));
      v.type(protein, ['40']);
      expect(v.texts, g('300', '40', '40', '10'));
      // Typed again, they scale the loaded macros.
      v.type(kcal, ['600']);
      expect(v.texts, g('600', '80', '80', '20'));
    });

    test('grams with no calories: a changed macro has no calories to move',
        () {
      // Not "20 kcal" for 35 g of protein.
      for (final none in ['', '0', ' ', '0.0']) {
        final v = Visit(g(none, '30', '40', '10'));
        v.type(protein, ['35']);
        expect(v.texts, g(none, '35', '40', '10'), reason: 'calories "$none"');
        v.type(fat, ['0']);
        expect(v.texts, g(none, '35', '40', '0'), reason: 'calories "$none"');
      }
      // The same once the user has cleared the calories of an existing
      // meal: the next macro leaves them empty, and calories typed after
      // that have nothing to scale from.
      final v = Visit(g('500', '50', '45', '10'));
      v.type(kcal, ['']);
      v.type(protein, ['60']);
      expect(v.texts, g('', '60', '45', '10'));
      v.type(kcal, ['6', '60', '600']);
      expect(v.texts, g('600', '60', '45', '10'));
    });

    test('calories that started empty and hold a number now (macros typed '
        'first filled them) move with every macro', () {
      const kcalEmpty = LinkFlags(calories: LinkFlag.empty);
      expect(type(g('200', '20', '5', '3'), protein, '25', flags: kcalEmpty),
          g('220', '25', '5', '3'));
      // Macros first, one field loaded: the loaded one moves them too.
      final v = Visit(g('', '30', '', ''));
      v.type(carbs, ['40']);
      expect(v.texts, g('160', '30', '40', ''));
      v.type(protein, ['35']);
      expect(v.texts, g('180', '35', '40', ''));
    });

    test('blank calories the links fill take 4 / 4 / 9 of the macros as they '
        'stand: a label whose calories were cleared gets them back', () {
      final v = Visit(g('', '', '', ''));
      v.type(kcal, ['3', '32', '320']);
      v.type(protein, ['10']);
      v.type(carbs, ['60']);
      v.type(fat, ['3']);
      expect(v.texts, g('320', '10', '60', '3'));
      v.type(kcal, ['']);
      expect(v.texts, g('', '10', '60', '3'));
      expect(v.flags, macrosFirst);
      final base = v.texts;
      // 12 × 4 + 60 × 4 + 3 × 9 is 315: not 0 + 2 × 4.
      v.type(protein, ['1', '12']);
      expect(v.texts, g('315', '12', '60', '3'));
      // Every keystroke from the baseline: the old text typed back leaves
      // the calories blank, exactly.
      expect(type(base, protein, '12', flags: macrosFirst),
          g('315', '12', '60', '3'));
      expect(type(base, protein, '10', flags: macrosFirst), base);
      expect(type(base, protein, '10.0', flags: macrosFirst),
          g('', '10.0', '60', '3'));
      // Deleted, the protein is 0 g: what the carbs and fat are worth.
      expect(type(base, protein, '', flags: macrosFirst),
          g('267', '', '60', '3'));
      // Fat: 4 × 10 + 4 × 60 + 9 × 5.
      expect(type(base, fat, '5', flags: macrosFirst),
          g('325', '10', '60', '5'));
      // A macro the meal already had is left out of the fill, as it is out
      // of calories macros typed first filled: 40 g of carbs typed is 160.
      const ownProtein = LinkFlags(
        calories: LinkFlag.empty,
        carbs: LinkFlag.empty,
        fat: LinkFlag.empty,
      );
      expect(type(g('', '30', '', ''), carbs, '40', flags: ownProtein),
          g('160', '30', '40', ''));
      // Macros typed first fill what they always did: the first one typed
      // over nothing is all there is.
      final first = Visit(g('', '', '', ''));
      first.type(protein, ['30']);
      first.type(carbs, ['10']);
      expect(first.texts, g('160', '30', '10', ''));
      // Only calories empty to the rule are filled: with flags that say the
      // calories are the meal's, a blank moves by the change alone.
      expect(type(g('', '10', '60', '3'), protein, '12'),
          g('8', '12', '60', '3'));
    });

    test('the first row Add item seeds from hand-typed totals takes their '
        'flags: its numbers stay the user\'s', () {
      // The totals typed by hand, then copied into the row with the flags.
      final totals = Visit(g('', '', '', ''));
      totals.type(kcal, ['450']);
      totals.type(protein, ['50']);
      totals.type(carbs, ['12']);
      totals.type(fat, ['22']);
      final row = linkGroup(
          base: totals.texts,
          flags: totals.flags,
          field: kcal,
          typed: '300');
      expect(row.texts, g('300', '50', '12', '22'));
      // The same row with a loaded meal's flags scales.
      expect(type(totals.texts, kcal, '300'), g('300', '33.3', '8', '14.7'));
    });

    test('each keystroke answers with the flags to keep', () {
      LinkFlags after(LinkFlags flags, LinkField field, String typed) =>
          linkGroup(
                  base: g('', '', '', ''),
                  flags: flags,
                  field: field,
                  typed: typed)
              .flags;
      expect(after(allEmpty, protein, '3'),
          const LinkFlags(
            calories: LinkFlag.empty,
            protein: LinkFlag.typed,
            carbs: LinkFlag.empty,
            fat: LinkFlag.empty,
          ));
      // Not a number is still typing.
      expect(after(allEmpty, kcal, 'abc').calories, LinkFlag.typed);
      expect(after(allEmpty, kcal, '  '), allEmpty);
      expect(after(allTyped, fat, '').fat, LinkFlag.empty);
      expect(after(allTyped, fat, '7'), allTyped);
      expect(after(LinkFlags.linked, carbs, '7'), LinkFlags.linked);
      expect(after(LinkFlags.linked, carbs, ''),
          const LinkFlags(carbs: LinkFlag.empty));
    });
  });

  group('a total typed over items (R3)', () {
    test('calories: every item scales, and the item kcal add up to exactly '
        'what was typed', () {
      final out = typeTotal(mealTotals, mealRows, kcal, '600');
      // 248 × 600/482 = 308.71, 234 × 600/482 = 291.29: 308 + 291 is 599,
      // and the kcal left over goes to the larger remainder.
      expect(out.rows, [
        r('Grilled chicken (~150 g)', '309', '57.3', '0', '6.2'),
        r('Steamed rice (~180 g)', '291', '5', '63.5', '0'),
      ]);
      // The other totals show the items' sums.
      expect(out.totals, g('600', '62.3', '63.5', '6.2'));
    });

    test('"6", "60", "600": each from the baseline', () {
      final six = typeTotal(mealTotals, mealRows, kcal, '6');
      expect(six.rows, [
        r('Grilled chicken (~150 g)', '3', '0.6', '0', '0.1'),
        r('Steamed rice (~180 g)', '3', '0', '0.6', '0'),
      ]);
      expect(six.totals, g('6', '0.6', '0.6', '0.1'));
      final sixty = typeTotal(mealTotals, mealRows, kcal, '60');
      expect(sixty.rows, [
        r('Grilled chicken (~150 g)', '31', '5.7', '0', '0.6'),
        r('Steamed rice (~180 g)', '29', '0.5', '6.3', '0'),
      ]);
      expect(sixty.totals, g('60', '6.2', '6.3', '0.6'));
      expect(typeTotal(mealTotals, mealRows, kcal, '600').totals,
          g('600', '62.3', '63.5', '6.2'));
    });

    test('one item takes the whole change', () {
      final out = typeTotal(g('300', '20', '30', '10'),
          [r('Sandwich', '300', '20', '30', '10')], kcal, '450');
      expect(out.rows, [r('Sandwich', '450', '30', '45', '15')]);
      expect(out.totals, g('450', '30', '45', '15'));
    });

    test('three items: the kcal left over by rounding goes to the largest '
        'remainder', () {
      final out = typeTotal(
          g('600', '35', '60', '23'),
          [
            r('Egg', '100', '10', '10', '2'),
            r('Toast', '200', '5', '30', '6'),
            r('Bacon', '300', '20', '20', '15'),
          ],
          kcal,
          '700');
      // 116.67, 233.33, 350.
      expect(out.rows, [
        r('Egg', '117', '11.7', '11.7', '2.3'),
        r('Toast', '233', '5.8', '35', '7'),
        r('Bacon', '350', '23.3', '23.3', '17.5'),
      ]);
      expect(out.totals, g('700', '40.8', '70', '26.8'));
    });

    test('equal remainders: the earlier row gets the kcal left over', () {
      final rows = [
        for (final name in ['A', 'B', 'C']) r(name, '100', '0', '0', '0'),
      ];
      final out = typeTotal(g('300', '0', '0', '0'), rows, kcal, '301');
      expect([for (final row in out.rows) row.calories], ['101', '100', '100']);
      final two = typeTotal(g('300', '0', '0', '0'), rows, kcal, '302');
      expect([for (final row in two.rows) row.calories], ['101', '101', '100']);
    });

    test('40 items: whole kcal that add up to exactly what was typed', () {
      final rows = [
        for (var i = 0; i < 40; i++)
          r('Item $i', '${50 + 7 * i}', '${(i * 3 + 5) / 10}', '${i % 9}',
              '${i.isEven ? 0 : i / 2}'),
      ];
      final baseSum = [for (var i = 0; i < 40; i++) 50 + 7 * i]
          .reduce((a, b) => a + b);
      expect(baseSum, 7460);
      final totals = g('7460', editorSum(rows, protein),
          editorSum(rows, carbs), editorSum(rows, fat));
      for (final typed in [8000, 7461, 7459, 1, 39, 41, 20000]) {
        final out = typeTotal(totals, rows, kcal, '$typed');
        var sum = 0;
        for (var i = 0; i < 40; i++) {
          final item = out.rows[i].calories;
          expect(item, matches(wholeKcal));
          final exact = (50 + 7 * i) * typed / baseSum;
          expect(int.parse(item), inInclusiveRange(exact.floor(), exact.ceil()),
              reason: 'item $i of $typed');
          sum += int.parse(item);
        }
        expect(sum, typed, reason: 'typed $typed');
        for (final m in macros) {
          expect(out.totals[m], editorSum(out.rows, m));
        }
      }
    });

    test('an item with 0 stays 0, a blank row stays blank', () {
      final rows = [
        r('Chicken', '248', '46', '0', '5'),
        r('Water', '0', '0', '0', '0'),
        r('', '', '', '', ''),
        r('   ', ' ', '', '', ''),
        r('Rice', '234', '4', '51', ''),
      ];
      final out = typeTotal(g('482', '50', '51', '5'), rows, kcal, '964');
      expect(out.rows, [
        r('Chicken', '496', '92', '0', '10'),
        r('Water', '0', '0', '0', '0'),
        r('', '', '', '', ''),
        r('   ', ' ', '', '', ''),
        r('Rice', '468', '8', '102', ''),
      ]);
      expect(out.totals, g('964', '100', '102', '10'));
    });

    test('a field whose text is invalid is left as typed and counts as 0',
        () {
      final out = typeTotal(
          g('200', '15', '25', '10'),
          [
            r('Soup', '200', '10', '20', '5'),
            r('Bread', 'abc', '5', 'x', '5'),
          ],
          kcal,
          '300');
      expect(out.rows, [
        // The only item with kcal takes all 300.
        r('Soup', '300', '15', '30', '7.5'),
        // Its own kcal and carbs stay as typed; its other numbers scale.
        r('Bread', 'abc', '7.5', 'x', '7.5'),
      ]);
      expect(out.totals, g('300', '22.5', '30', '15'));
    });

    test('a total whose own text is invalid is left as typed', () {
      final out =
          typeTotal(g('482', 'abc', '51', '-5'), mealRows, kcal, '600');
      expect(out.totals, g('600', 'abc', '63.5', '-5'));
      expect(out.rows[0].calories, '309');
    });

    test('a stored total that differs from the items\' sum', () {
      // The AI said 500 kcal and 52 g protein; the items add up to 482 and
      // 50.
      final stored = g('500', '52', '51', '5');
      // The stored total typed back: everything at its baseline text.
      for (final same in ['500', '500.0', ' 500']) {
        final out = typeTotal(stored, mealRows, kcal, same);
        expect(out.totals, g(same, '52', '51', '5'));
        expect(out.rows, mealRows);
      }
      // The items' own sum typed: the items stay, the totals show their
      // sums.
      final sum = typeTotal(stored, mealRows, kcal, '482');
      expect(sum.rows, mealRows);
      expect(sum.totals, g('482', '50', '51', '5'));
      // Anything else scales from the items' sum, not the stored total.
      final out = typeTotal(stored, mealRows, kcal, '600');
      expect(out.rows[0], r('Grilled chicken (~150 g)', '309', '57.3', '0',
          '6.2'));
      expect(out.totals, g('600', '62.3', '63.5', '6.2'));
    });

    test('typed blank or invalid: every item and the other totals go back to '
        'their baseline texts', () {
      final stored = g('500', '52', '51.0', '5');
      for (final field in LinkField.values) {
        for (final typed in ['', ' ', 'abc', '-1', '20001', '1,200', '2e9']) {
          final out = typeTotal(stored, mealRows, field, typed);
          expect(out.rows, mealRows, reason: '${field.name} "$typed"');
          for (final f in LinkField.values) {
            expect(out.totals[f], f == field ? typed : stored[f],
                reason: '${field.name} "$typed"');
          }
        }
      }
    });

    test('calories with decimals: the items add up to the rounded total', () {
      final out = typeTotal(mealTotals, mealRows, kcal, '600.5');
      // 601 kcal over the items; the grams scale by 600.5 / 482.
      expect(out.rows, [
        r('Grilled chicken (~150 g)', '309', '57.3', '0', '6.2'),
        r('Steamed rice (~180 g)', '292', '5', '63.5', '0'),
      ]);
      expect(out.totals, g('600.5', '62.3', '63.5', '6.2'));
      // The editor's own sum of these items is what the total shows once
      // the edit ends.
      expect(editorSum(out.rows, kcal), '601');
      expect(typeTotal(mealTotals, mealRows, kcal, '600,4').rows[1].calories,
          '291');
    });

    test('calories 0: every item is 0 and every non-empty macro 0', () {
      final out = typeTotal(
          mealTotals,
          [...mealRows, r('Oil', '10', '', '', '1.5')],
          kcal,
          '0');
      expect(out.rows, [
        r('Grilled chicken (~150 g)', '0', '0', '0', '0'),
        r('Steamed rice (~180 g)', '0', '0', '0', '0'),
        r('Oil', '0', '', '', '0'),
      ]);
      expect(out.totals, g('0', '0', '0', '0'));
    });

    test('nothing to scale from (R3c): typed kcal is shared by what each '
        'item\'s breakdown is worth, equally when none has one, and the '
        'grams stay', () {
      final rows = [
        r('Soup', '0', '10', '20', '5'),
        r('Tea', '', '0', '0', '0'),
        r('', '', '', '', ''),
        r('Bread', '0.0', '', '', ''),
      ];
      // Only the soup has a breakdown (165 kcal of it): it takes them all,
      // and a share of 0 leaves the others' texts as they were.
      final out = typeTotal(g('0', '10', '20', '5'), rows, kcal, '100');
      expect(out.rows, [
        r('Soup', '100', '10', '20', '5'),
        r('Tea', '', '0', '0', '0'),
        r('', '', '', '', ''),
        r('Bread', '0.0', '', '', ''),
      ]);
      expect(out.totals, g('100', '10', '20', '5'));
      // 46 g protein and 5 g fat (229 kcal) against 4 g protein and 51 g
      // carbs (220): 245.8 and 236.2.
      final bowl = typeTotal(
          g('0', '50', '51', '5'),
          [r('Chicken', '0', '46', '0', '5'), r('Rice', '', '4', '51', '0')],
          kcal,
          '482');
      expect(bowl.rows, [
        r('Chicken', '246', '46', '0', '5'),
        r('Rice', '236', '4', '51', '0'),
      ]);
      expect(bowl.totals, g('482', '50', '51', '5'));
      // No item has a breakdown: equal parts.
      final plain = typeTotal(
          g('0', '', '', ''),
          [r('Tea', '0', '', '', ''), r('Toast', '', '0', '0', '0')],
          kcal,
          '101');
      expect(plain.rows,
          [r('Tea', '51', '', '', ''), r('Toast', '50', '0', '0', '0')]);
      // A share of a total the items lacked counts: the 10 g of fat goes
      // 5 g to each (no kcal to go by), so 165 kcal against 45.
      final lacked = typeTotal(g('0', '30', '0', '10'),
          [r('A', '0', '30', '', ''), r('B', '0', '', '', '')], kcal, '100');
      expect(lacked.rows,
          [r('A', '79', '30', '', '5'), r('B', '21', '', '', '5')]);
      expect(lacked.totals, g('100', '30', '0', '10'));
      // A row whose kcal is not a number counts as 0 in the sum, and takes
      // its share like the others: its text is replaced (R3c).
      final odd = typeTotal(
          g('0', '', '', ''),
          [r('Soup', '', '', '', ''), r('Bread', 'abc', '', '', '')],
          kcal,
          '100');
      expect(odd.rows,
          [r('Soup', '50', '', '', ''), r('Bread', '50', '', '', '')]);
      expect(odd.totals, g('100', '', '', ''));
      // The only row, not a number: it takes all of it.
      final none = typeTotal(
          g('', '', '', ''), [r('Bread', 'abc', '', '', '')], kcal, '100');
      expect(none.rows, [r('Bread', '100', '', '', '')]);
      expect(none.totals, g('100', '', '', ''));
      // A share of 0 leaves such a text as it was: here the soup's
      // breakdown takes every kcal.
      final zero = typeTotal(
          g('0', '10', '', ''),
          [r('Soup', '', '10', '', ''), r('Bread', 'abc', '', '', '')],
          kcal,
          '100');
      expect(zero.rows,
          [r('Soup', '100', '10', '', ''), r('Bread', 'abc', '', '', '')]);
      // With kcal to scale from, a text that is not a number stays, and
      // the items whose kcal are numbers take the whole change.
      final scaled = typeTotal(
          g('50', '', '', ''),
          [r('Soup', '50', '', '', ''), r('Bread', 'abc', '', '', '')],
          kcal,
          '100');
      expect(scaled.rows,
          [r('Soup', '100', '', '', ''), r('Bread', 'abc', '', '', '')]);
    });

    test('nothing to scale from (R3e): typed grams replace a text that is not '
        'a number, so the items add up to them', () {
      // A label's "3x" fat that went into the row, then 3 g typed into the
      // total: the row holds 3, and so does the total once the edit is
      // over (the items' sum).
      final out = typeTotal(g('320', '10', '60', '0'),
          [r('Bar', '320', '10', '60', '3x')], fat, '3',
          flags: allTyped, rowFlags: [allTyped]);
      expect(out.rows, [r('Bar', '320', '10', '60', '3')]);
      expect(out.totals, g('320', '10', '60', '3'));
      expect(editorSum(out.rows, fat), '3');
      // Shared in proportion to the kcal, the unreadable one included; the
      // kcal move by each one's change.
      final two = typeTotal(
          g('300', '', '', ''),
          [r('A', '200', 'x', '', ''), r('B', '100', '', '', '')],
          protein,
          '30');
      expect(two.rows,
          [r('A', '280', '20', '', ''), r('B', '140', '10', '', '')]);
      expect(two.totals, g('420', '30', '', ''));
      // With grams to scale from, the unreadable text stays and the others
      // take the whole total (as pinned above: 'an item whose kcal is
      // invalid keeps it; one whose macro is invalid takes no share').
      final kept = typeTotal(
          g('300', '10', '', ''),
          [r('A', '200', 'x', '', ''), r('B', '100', '10', '', '')],
          protein,
          '30');
      expect(kept.rows,
          [r('A', '200', 'x', '', ''), r('B', '180', '30', '', '')]);
    });

    test('nothing to scale from (R3e) over an item macro the form cannot '
        'read: it holds 0 g, and so do its kcal since the typo, so the share '
        'moves them from there, as with 0 typed', () {
      // Stored 400 / 10 / 40 / 3: A 100 / 0 / 0 / 3, B 300 / 10 / 40 / 0.
      MealVisit stored() => MealVisit(g('400', '10', '40', '3'), [
            r('A', '100', '0', '0', '3'),
            r('B', '300', '10', '40', '0'),
          ]);
      final typo = stored()..typeRow(0, fat, ['3', '3.', '3..']);
      // A's 3 g of fat go, and their 27 kcal with them.
      expect(typo.rows[0], r('A', '73', '0', '0', '3..'));
      expect(typo.totals, g('373', '10', '40', '0'));
      typo.typeTotal(fat, ['8']);
      // 8 g in proportion to the kcal, 73 : 300: 1.6 and 6.4 g, so 14.4
      // and 57.6 kcal more. (It was 472: A kept its 100 kcal over the typo,
      // then took 2 g more, 118.)
      expect(typo.rows, [
        r('A', '87', '0', '0', '1.6'),
        r('B', '358', '10', '40', '6.4'),
      ]);
      expect(typo.totals, g('445', '10', '40', '8'));
      // The same as with A's fat typed as 0.
      final zero = stored()..typeRow(0, fat, ['0']);
      expect(zero.rows[0], r('A', '73', '0', '0', '0'));
      zero.typeTotal(fat, ['8']);
      expect(zero.rows, typo.rows);
      expect(zero.totals, typo.totals);
    });

    test('nothing to scale from over an item macro the form cannot read '
        'whose kcal the typo could not move (typed by hand, or not a number): '
        'they may still hold its old grams, so it takes no share of a total '
        'that moves kcal, and the other items take it all', () {
      // A's 100 kcal typed by hand into its empty field, then 3 g of fat,
      // then "3..": macros typed never move such kcal, so they stayed 100.
      const handKcal = LinkFlags(
        calories: LinkFlag.typed,
        protein: LinkFlag.empty,
        carbs: LinkFlag.empty,
        fat: LinkFlag.typed,
      );
      final rows = [
        r('A', '100', '', '', '3..'),
        r('B', '300', '10', '40', '0'),
      ];
      final hand = typeTotal(g('400', '10', '40', '0'), rows, fat, '8',
          rowFlags: [handKcal, LinkFlags.linked]);
      // Not A 118 / 2 g (100 + 2 × 9) and B 354 / 6 g.
      expect(hand.rows, [
        r('A', '100', '', '', '3..'),
        r('B', '372', '10', '40', '8'),
      ]);
      expect(hand.totals, g('472', '10', '40', '8'));
      // Kcal the form cannot read: with no kcal anywhere the shares were
      // equal, half of them A's.
      final odd = typeTotal(
          g('0', '10', '40', '0'),
          [r('A', 'abc', '0', '0', '3..'), r('B', '', '10', '40', '0')],
          fat,
          '8');
      expect(odd.rows, [
        r('A', 'abc', '0', '0', '3..'),
        r('B', '72', '10', '40', '8'),
      ]);
      // Kcal that hold nothing hold no old grams: equal shares, A's too.
      final none = typeTotal(
          g('0', '10', '40', '0'),
          [r('A', '0', '', '', '3..'), r('B', '0', '10', '40', '0')],
          fat,
          '8',
          rowFlags: [handKcal, LinkFlags.linked]);
      expect(none.rows, [
        r('A', '36', '', '', '4'),
        r('B', '36', '10', '40', '4'),
      ]);
      // A total that moves no kcal (the meal's calories typed by hand):
      // every item takes its share, the typo's too, and no kcal move.
      final label = typeTotal(g('400', '10', '40', '0'), rows, fat, '8',
          flags: allTyped, rowFlags: [handKcal, LinkFlags.linked]);
      expect(label.rows, [
        r('A', '100', '', '', '2'),
        r('B', '300', '10', '40', '6'),
      ]);
    });

    test('nothing to scale from over an item macro typed by hand into its '
        'empty field under kcal that came with the meal, then left as a '
        'typo: a breakdown typed over calories never moves them, nor did the '
        'typo, so they may still hold its grams, and the item takes no share',
        () {
      // Stored 400 / 10 / 40 / 0 over A, 100 kcal with no breakdown, and B
      // 300 / 10 / 40 / 0.
      MealVisit stored() => MealVisit(g('400', '10', '40', '0'), [
            r('A', '100', '', '', ''),
            r('B', '300', '10', '40', '0'),
          ]);
      for (final (way, typo) in [
        ('in one edit', stored()..typeRow(0, fat, ['3', '3.', '3..'])),
        (
          '3 left, then "3.." in a later edit',
          stored()
            ..typeRow(0, fat, ['3'])
            ..typeRow(0, fat, ['3.', '3..'])
        ),
      ]) {
        // The typo moved nothing: A's kcal stay 100.
        expect(typo.rows[0], r('A', '100', '', '', '3..'), reason: way);
        expect(typo.totals, g('400', '10', '40', '0'), reason: way);
        typo.typeTotal(fat, ['8']);
        // B takes all 8 g: not A 118 / 2 g (100 + 2 × 9) and B 354 / 6 g.
        expect(
            typo.rows,
            [
              r('A', '100', '', '', '3..'),
              r('B', '372', '10', '40', '8'),
            ],
            reason: way);
        expect(typo.totals, g('472', '10', '40', '8'), reason: way);
      }
      // 0 typed there is a number the user gave: A takes its share, 100 :
      // 300, and its kcal move by it (a total edit is about the whole meal).
      final zero = stored()..typeRow(0, fat, ['0']);
      expect(zero.rows[0], r('A', '100', '', '', '0'));
      zero.typeTotal(fat, ['8']);
      expect(zero.rows, [
        r('A', '118', '', '', '2'),
        r('B', '354', '10', '40', '6'),
      ]);
      // Kcal the links filled from macros typed by hand into a row Add item
      // made moved with the typo, as 0 typed: they hold none of its grams,
      // so that item takes its share. Protein 10 (40 kcal), carbs 20 (120),
      // then protein "1..": 80. B holds no protein: nothing to scale from.
      final filled = MealVisit(g('300', '0', '40', '0'), [
        r('A', '', '', '', ''),
        r('B', '300', '0', '40', '0'),
      ])
        ..typeRow(0, protein, ['1', '10'])
        ..typeRow(0, carbs, ['2', '20'])
        ..typeRow(0, protein, ['1.', '1..']);
      expect(filled.rows[0], r('A', '80', '1..', '20', ''));
      expect(filled.totals, g('380', '0', '60', '0'));
      filled.typeTotal(protein, ['19']);
      // 19 g by kcal, 80 : 300: 4 and 15 g, 16 and 60 kcal more.
      expect(filled.rows, [
        r('A', '96', '4', '20', ''),
        r('B', '360', '15', '40', '0'),
      ]);
      expect(filled.totals, g('456', '19', '60', '0'));
    });

    test('a scaled item macro is clamped at 2000 g, and the totals show what '
        'the items hold, inside the form\'s bounds', () {
      final one = typeTotal(g('100', '300', '0', '0'),
          [r('Shake', '100', '300', '0', '0')], kcal, '2000');
      expect(one.rows, [r('Shake', '2000', '2000', '0', '0')]);
      expect(one.totals, g('2000', '2000', '0', '0'));
      final two = typeTotal(
          g('200', '600', '0', '0'),
          [
            r('Shake', '100', '300', '0', '0'),
            r('Shake', '100', '300', '0', '0'),
          ],
          kcal,
          '4000');
      expect([for (final row in two.rows) row.protein], ['2000', '2000']);
      expect(two.totals, g('4000', '2000', '0', '0'));
    });

    test('protein: each item\'s protein scales, the items add up to exactly '
        'what was typed, and each item\'s kcal moves by its own change × 4',
        () {
      final out = typeTotal(mealTotals, mealRows, protein, '60');
      // 46 → 55.2 and 4 → 4.8; 248 + 36.8 = 284.8 and 234 + 3.2 = 237.2,
      // whole and adding up to 482 + 10 × 4.
      expect(out.rows, [
        r('Grilled chicken (~150 g)', '285', '55.2', '0', '5'),
        r('Steamed rice (~180 g)', '237', '4.8', '51', '0'),
      ]);
      expect(out.totals, g('522', '60', '51', '5'));
    });

    test('carbs move the kcal by 4 a gram, fat by 9', () {
      final lessCarbs = typeTotal(mealTotals, mealRows, carbs, '40');
      expect(lessCarbs.rows, [
        r('Grilled chicken (~150 g)', '248', '46', '0', '5'),
        r('Steamed rice (~180 g)', '190', '4', '40', '0'),
      ]);
      expect(lessCarbs.totals, g('438', '50', '40', '5'));
      final moreFat = typeTotal(mealTotals, mealRows, fat, '10');
      expect(moreFat.rows, [
        r('Grilled chicken (~150 g)', '293', '46', '0', '10'),
        r('Steamed rice (~180 g)', '234', '4', '51', '0'),
      ]);
      expect(moreFat.totals, g('527', '50', '51', '10'));
    });

    test('a total macro keystroke by keystroke: each from the baseline', () {
      expect(typeTotal(mealTotals, mealRows, protein, '6').totals,
          g('306', '6', '51', '5'));
      expect(typeTotal(mealTotals, mealRows, protein, '60').totals,
          g('522', '60', '51', '5'));
      expect(typeTotal(mealTotals, mealRows, protein, '').totals,
          g('482', '', '51', '5'));
      expect(typeTotal(mealTotals, mealRows, protein, '50').totals,
          mealTotals);
    });

    test('grams left over by rounding go to the largest remainder, the '
        'earlier row first', () {
      final rows = [
        for (final name in ['A', 'B', 'C']) r(name, '100', '10', '0', '0'),
      ];
      final out = typeTotal(g('300', '30', '0', '0'), rows, protein, '31');
      // 10.33 each: 10.4 + 10.3 + 10.3 is 31. The kcal: 101.6, 101.2,
      // 101.2 are whole and add up to 304.
      expect(out.rows, [
        r('A', '102', '10.4', '0', '0'),
        r('B', '101', '10.3', '0', '0'),
        r('C', '101', '10.3', '0', '0'),
      ]);
      expect(out.totals, g('304', '31', '0', '0'));
    });

    test('a typed macro with more than one decimal: the items add up to it '
        'at 0.1 g', () {
      final out = typeTotal(mealTotals, mealRows, protein, '60.26');
      // 603 tenths: 55.476 → 55.5 (the larger remainder), 4.824 → 4.8.
      expect([for (final row in out.rows) row.protein], ['55.5', '4.8']);
      expect(out.totals.protein, '60.26');
      expect(editorSum(out.rows, protein), '60.3');
    });

    test('nothing to scale from (R3c): typed grams are shared in proportion '
        'to the items\' kcal, and each item\'s kcal moves by its own change',
        () {
      final out = typeTotal(
          g('400', '0', '50', '15'),
          [
            r('Chicken', '300', '0', '40', '10'),
            r('Rice', '100', '', '10', '5'),
            r('Water', '0', '0', '0', '0'),
          ],
          protein,
          '20');
      expect(out.rows, [
        r('Chicken', '360', '15', '40', '10'),
        r('Rice', '120', '5', '10', '5'),
        r('Water', '0', '0', '0', '0'),
      ]);
      expect(out.totals, g('480', '20', '50', '15'));
    });

    test('nothing to scale from and no item has kcal: equal shares', () {
      final out = typeTotal(
          g('', '', '', ''),
          [
            r('Egg', '', '', '', ''),
            r('', '', '', '', ''),
            r('Toast', '0', '', '', ''),
          ],
          fat,
          '15');
      expect(out.rows, [
        r('Egg', '68', '', '', '7.5'),
        r('', '', '', '', ''),
        r('Toast', '67', '', '', '7.5'),
      ]);
      // 7.5 g × 9 is 67.5 each: whole and adding up to 135.
      expect(out.totals, g('135', '', '', '15'));
    });

    test('an item whose kcal is invalid keeps it; one whose macro is invalid '
        'takes no share', () {
      final badKcal = typeTotal(
          g('100', '20', '0', '0'),
          [r('A', 'abc', '10', '0', '0'), r('B', '100', '10', '0', '0')],
          protein,
          '40');
      expect(badKcal.rows,
          [r('A', 'abc', '20', '0', '0'), r('B', '140', '20', '0', '0')]);
      expect(badKcal.totals, g('140', '40', '0', '0'));
      final badMacro = typeTotal(
          g('200', '10', '0', '0'),
          [r('A', '100', 'x', '0', '0'), r('B', '100', '10', '0', '0')],
          protein,
          '20');
      expect(badMacro.rows,
          [r('A', '100', 'x', '0', '0'), r('B', '140', '20', '0', '0')]);
      expect(badMacro.totals, g('240', '20', '0', '0'));
    });

    test('an item\'s kcal is clamped at 0 and at 20000', () {
      final high = typeTotal(g('19990', '0', '0', '10'),
          [r('Oil', '19990', '0', '0', '10')], fat, '20');
      expect(high.rows, [r('Oil', '20000', '0', '0', '20')]);
      expect(high.totals, g('20000', '0', '0', '20'));
      final low = typeTotal(g('10', '50', '0', '0'),
          [r('Odd', '10', '50', '0', '0')], protein, '0');
      expect(low.rows, [r('Odd', '0', '0', '0', '0')]);
      expect(low.totals, g('0', '0', '0', '0'));
    });

    test('a macro total typed equal to the items\' sum leaves the items; a '
        'stored total typed back restores everything', () {
      final stored = g('500', '52', '51', '5');
      final sum = typeTotal(stored, mealRows, protein, '50');
      expect(sum.rows, mealRows);
      expect(sum.totals, g('482', '50', '51', '5'));
      final back = typeTotal(stored, mealRows, protein, '52.0');
      expect(back.rows, mealRows);
      expect(back.totals, g('500', '52.0', '51', '5'));
    });

    test('a total typed equal to the items\' sum rewrites no item, even one '
        'with more decimals than a link writes', () {
      final rows = [
        r('Chicken', '123.5', '12.345', '0', '5.25'),
        r('Rice', '356.5', '7.655', '51', '0'),
      ];
      // The stored totals differ from the sums: 480 kcal, 20 g protein.
      final stored = g('500', '21', '51', '6');
      final kcalOut = typeTotal(stored, rows, kcal, '480');
      expect(kcalOut.rows, rows);
      expect(kcalOut.totals, g('480', '20', '51', '5.25'));
      final proteinOut = typeTotal(stored, rows, protein, '20.0');
      expect(proteinOut.rows, rows);
      expect(proteinOut.totals, g('480', '20.0', '51', '5.25'));
      // One kcal more, and the items become whole numbers that add up.
      final more = typeTotal(stored, rows, kcal, '481');
      expect([for (final row in more.rows) row.calories], ['124', '357']);
      expect([for (final row in more.rows) row.protein], ['12.4', '7.7']);
    });

    test('an item whose values do not change keeps its texts, byte for byte',
        () {
      final rows = [
        r('Chicken', '248.0', '46,0', '0.0', '5'),
        r('Rice', '234', '4', '51', '0'),
      ];
      // Only the rice has carbs: the chicken row is untouched.
      final out = typeTotal(g('482', '50', '51', '5'), rows, carbs, '61');
      expect(out.rows[0], rows[0]);
      expect(out.rows[1], r('Rice', '274', '4', '61', '0'));
      expect(out.totals, g('522', '50', '61', '5'));
    });

    // An item whose share of the typed grams is the grams it holds does not
    // change either: its kcal are not rounded with the others', and blank
    // kcal the links fill stay blank (bug hunt 2026-12-12, mut-4).
    test('an item whose share is the grams it holds keeps its texts, kcal '
        'with decimals and blank kcal included', () {
      final rows = [
        r('Butter', '250.5', '0.1', '0', '27'),
        r('Chicken', '300', '50', '0', '5'),
      ];
      // 50.3 g over 0.1 and 50: shares of 0.1 (the butter's own) and 50.2.
      final out =
          typeTotal(g('550.5', '50.1', '0', '32'), rows, protein, '50.3');
      expect(out.rows[0], rows[0]);
      expect(out.rows[1], r('Chicken', '301', '50.2', '0', '5'));
      // A new meal's totals: blank kcal are the links' to fill.
      final typed = [
        r('Egg', '', '0.3', '', ''),
        r('Chicken', '', '100', '', ''),
      ];
      final fill = typeTotal(g('', '100.3', '', ''), typed, protein, '100.5',
          flags: LinkFlags.fromTexts(g('', '', '', '')));
      expect(fill.rows[0], typed[0]);
      expect(fill.rows[1], r('Chicken', '401', '100.2', '', ''));
    });

    test('the totals show sums as the editor writes them', () {
      final rows = [
        r('A', '100', '12.345', '0.005', '1'),
        r('B', '50', '0.1', '0.2', '2'),
      ];
      final out = typeTotal(g('0', '0', '0', '0'), rows, fat, '6');
      expect(out.rows, [
        r('A', '109', '12.345', '0.005', '2'),
        r('B', '68', '0.1', '0.2', '4'),
      ]);
      for (final f in [kcal, protein, carbs]) {
        expect(out.totals[f], editorSum(out.rows, f), reason: f.name);
      }
      expect(out.totals.calories, '177');
    });

    test('with no item the totals are a plain group, flags and all', () {
      final blankRows = [r('', '', '', '', ''), r('  ', ' ', '', '', '')];
      for (final rows in [<RowTexts>[], blankRows]) {
        final out = typeTotal(g('500', '40', '50', '10'), rows, kcal, '600');
        expect(out.totals, g('600', '48', '60', '12'));
        expect(out.rows, rows);
        // Hand entry over a blank row: the typed numbers stay.
        final hand = Visit(g('', '', '', ''));
        hand.type(kcal, ['320']);
        final macro = typeTotal(hand.texts, rows, protein, '10',
            flags: hand.flags);
        expect(macro.totals, g('320', '10', '', ''));
        expect(macro.flags.protein, LinkFlag.typed);
      }
      // A row with only a name is an item.
      final named = typeTotal(
          g('', '', '', ''), [r('Toast', '', '', '', '')], kcal, '120');
      expect(named.rows, [r('Toast', '120', '', '', '')]);
    });

    test('the rows given are never changed in place', () {
      final rows = List<RowTexts>.of(mealRows);
      final out = typeTotal(mealTotals, rows, kcal, '600');
      expect(rows, mealRows);
      expect(identical(out.rows, rows), isFalse);
      // The answer is the caller's own list.
      out.rows.add(r('More', '', '', '', ''));
      expect(typeTotal(mealTotals, const [], kcal, '600').rows, isEmpty);
    });
  });

  group('the empty-field rule in a total typed over items (R1c with R3)', () {
    final noNumbers = [
      r('Chicken', '', '', '', ''),
      r('Rice', '', '', '', ''),
    ];

    test('an existing meal links fully through its totals and its rows, '
        'edit after edit', () {
      final v = MealVisit(mealTotals, mealRows);
      expect(v.flags, LinkFlags.linked);
      v.typeTotal(kcal, ['6', '60', '600']);
      expect(v.totals, g('600', '62.3', '63.5', '6.2'));
      // 62.3 g → 70 g: 64.4 and 5.6; the kcal 337.4 and 293.4, whole and
      // adding up to round(600 + 7.7 × 4).
      v.typeTotal(protein, ['7', '70']);
      expect(v.rows, [
        r('Grilled chicken (~150 g)', '338', '64.4', '0', '6.2'),
        r('Steamed rice (~180 g)', '293', '5.6', '63.5', '0'),
      ]);
      expect(v.totals, g('631', '70', '63.5', '6.2'));
      // A row: 2 g of fat is 18 kcal, and the totals follow.
      v.typeRow(1, fat, ['2']);
      expect(v.rows[1], r('Steamed rice (~180 g)', '311', '5.6', '63.5', '2'));
      expect(v.totals, g('649', '70', '63.5', '8.2'));
      v.typeRow(1, kcal, ['622']);
      expect(v.rows[1], r('Steamed rice (~180 g)', '622', '11.2', '127', '4'));
      expect(v.flags, LinkFlags.linked);
      expect(v.rowFlags, [LinkFlags.linked, LinkFlags.linked]);
    });

    test('a stored meal with calories only and one item: a breakdown typed '
        'into the totals goes to the item and counts no calories twice', () {
      final v = MealVisit(
          g('600', '', '', ''), [r('Beef noodles', '600', '', '', '')]);
      expect(v.flags, caloriesOnly);
      v.typeTotal(protein, ['4', '40']);
      expect(v.rows, [r('Beef noodles', '600', '40', '', '')]);
      expect(v.totals, g('600', '40', '', ''));
      v.typeTotal(carbs, ['70']);
      v.typeTotal(fat, ['15']);
      expect(v.rows, [r('Beef noodles', '600', '40', '70', '15')]);
      expect(v.totals, g('600', '40', '70', '15'));
      // The label's calories typed afterwards: the breakdown just typed
      // stays.
      v.typeTotal(kcal, ['6', '65', '650']);
      expect(v.rows, [r('Beef noodles', '650', '40', '70', '15')]);
      expect(v.totals, g('650', '40', '70', '15'));

      // The same breakdown typed inside the row leaves the calories too.
      final inRow = MealVisit(
          g('600', '', '', ''), [r('Beef noodles', '600', '', '', '')]);
      inRow.typeRow(0, protein, ['4', '40']);
      expect(inRow.rows, [r('Beef noodles', '600', '40', '', '')]);
      expect(inRow.totals.calories, '600');
    });

    test('calories only over two items: the grams are shared in proportion '
        'to the items\' kcal, and no kcal moves', () {
      for (final none in ['', '0']) {
        final v = MealVisit(g('484', none, none, none), [
          r('Chicken', '250', none, none, none),
          r('Rice', '234', none, none, none),
        ]);
        v.typeTotal(protein, ['50']);
        // 50 × 250/484 = 25.83 and 50 × 234/484 = 24.17, adding up to 50.
        expect(v.rows, [
          r('Chicken', '250', '25.8', none, none),
          r('Rice', '234', '24.2', none, none),
        ]);
        expect(v.totals, g('484', '50', none, none));
      }
      // With totals that link fully the same keystroke moves the kcal by
      // 4 a gram (the rule for a meal that has a breakdown).
      final full = typeTotal(
          g('484', '', '', ''),
          [r('Chicken', '250', '', '', ''), r('Rice', '234', '', '', '')],
          protein,
          '50');
      expect([for (final row in full.rows) row.calories], ['353', '331']);
      expect(full.totals, g('684', '50', '', ''));
    });

    test('totals typed by hand keep every number over the first row Add '
        'item seeded from them', () {
      // The row holds the totals' texts and their flags.
      final v = MealVisit(
          g('450', '50', '12', '22'), [r('', '450', '50', '12', '22')],
          flags: allTyped)
        ..rowFlags = [allTyped];
      v.typeTotal(kcal, ['3', '30', '300']);
      expect(v.rows, [r('', '300', '50', '12', '22')]);
      expect(v.totals, g('300', '50', '12', '22'));
      v.typeTotal(protein, ['55']);
      expect(v.rows, [r('', '300', '55', '12', '22')]);
      expect(v.totals, g('300', '55', '12', '22'));
      expect(v.flags, allTyped);
      expect(v.rowFlags, [allTyped]);
      // The row's own fields say the same.
      v.typeRow(0, kcal, ['250']);
      expect(v.rows, [r('', '250', '55', '12', '22')]);
      // An existing meal's totals scale the row instead.
      final stored = typeTotal(g('450', '50', '12', '22'),
          [r('', '450', '50', '12', '22')], kcal, '300');
      expect(stored.rows, [r('', '300', '33.3', '8', '14.7')]);
    });

    test('macros typed first into the totals over rows with no numbers fill '
        'the calories; calories typed afterwards keep every number', () {
      final v = MealVisit(g('0', '0', '0', '0'), noNumbers);
      expect(v.flags, allEmpty);
      v.typeTotal(protein, ['3', '30']);
      // 15 g each, and 4 kcal a gram.
      expect(v.rows, [
        r('Chicken', '60', '15', '', ''),
        r('Rice', '60', '15', '', ''),
      ]);
      expect(v.totals, g('120', '30', '0', '0'));
      v.typeTotal(carbs, ['1', '10']);
      expect(v.rows, [
        r('Chicken', '80', '15', '5', ''),
        r('Rice', '80', '15', '5', ''),
      ]);
      expect(v.totals, g('160', '30', '10', '0'));
      // The links filled the calories: the user has not typed them.
      expect(v.flags.calories, LinkFlag.empty);
      // The label's own calories: every macro stays.
      v.typeTotal(kcal, ['2', '20', '200']);
      expect(v.rows, [
        r('Chicken', '100', '15', '5', ''),
        r('Rice', '100', '15', '5', ''),
      ]);
      expect(v.totals, g('200', '30', '10', '0'));
      expect(v.flags.calories, LinkFlag.typed);
      // And a macro typed now, in the totals or in a row, adds nothing.
      v.typeTotal(fat, ['6']);
      expect([for (final row in v.rows) row.calories], ['100', '100']);
      expect([for (final row in v.rows) row.fat], ['3', '3']);
      v.typeRow(0, fat, ['5']);
      expect(v.rows[0], r('Chicken', '100', '15', '5', '5'));
    });

    test('calories typed into the totals over rows with no numbers are the '
        'user\'s in each row: a macro typed into a row adds nothing', () {
      final v = MealVisit(g('0', '0', '0', '0'), noNumbers);
      v.typeTotal(kcal, ['5', '50', '500']);
      expect(v.rows, [
        r('Chicken', '250', '', '', ''),
        r('Rice', '250', '', '', ''),
      ]);
      const given = LinkFlags(
        calories: LinkFlag.typed,
        protein: LinkFlag.empty,
        carbs: LinkFlag.empty,
        fat: LinkFlag.empty,
      );
      expect(v.flags, given);
      expect(v.rowFlags, [given, given]);
      v.typeRow(0, protein, ['4', '46']);
      expect(v.rows[0], r('Chicken', '250', '46', '', ''));
      expect(v.totals, g('500', '46', '0', '0'));
      // (With the flags the row started with, the same keystroke would
      // have added 46 × 4 on top of the 250.)
      expect(type(g('250', '', '', ''), protein, '46', flags: allEmpty),
          g('434', '46', '', ''));
      // A total macro leaves the typed calories as well.
      v.typeTotal(protein, ['50']);
      expect(v.rows[0], r('Chicken', '250', '50', '', ''));
      expect(v.totals, g('500', '50', '0', '0'));
    });

    test('calories that macros are still filling stay empty in the rows: a '
        'macro typed into a row goes on filling them', () {
      final v = MealVisit(g('0', '0', '0', '0'), noNumbers);
      v.typeTotal(protein, ['30']);
      const filling = LinkFlags(
        calories: LinkFlag.empty,
        protein: LinkFlag.typed,
        carbs: LinkFlag.empty,
        fat: LinkFlag.empty,
      );
      expect(v.flags, filling);
      expect(v.rowFlags, [filling, filling]);
      v.typeRow(1, carbs, ['2', '20']);
      expect(v.rows[1], r('Rice', '140', '15', '20', ''));
      expect(v.totals, g('200', '30', '20', '0'));
    });

    test('blank item kcal the links fill take 4 / 4 / 9 of the item\'s own '
        'macros as they stand, as a group\'s calories do', () {
      // A label typed into the totals, its calories cleared, over the row
      // that took it: 12 g of protein typed into the total.
      final one = typeTotal(g('', '10', '60', '3'),
          [r('Bar', '', '10', '60', '3')], protein, '12',
          flags: macrosFirst, rowFlags: [macrosFirst]);
      expect(one.rows, [r('Bar', '315', '12', '60', '3')]);
      expect(one.totals, g('315', '12', '60', '3'));
      expect(type(g('', '10', '60', '3'), protein, '12', flags: macrosFirst),
          one.totals);
      // Two items: each one's protein share and its own carbs.
      final two = typeTotal(
          g('', '20', '40', ''),
          [r('A', '', '10', '40', ''), r('B', '', '10', '', '')],
          protein,
          '30',
          flags: macrosFirst,
          rowFlags: [macrosFirst, macrosFirst]);
      expect(two.rows,
          [r('A', '220', '15', '40', ''), r('B', '60', '15', '', '')]);
      expect(two.totals, g('280', '30', '40', ''));
    });

    test('a breakdown with no calories anywhere: a total macro has no '
        'calories to move, and calories typed afterwards are the user\'s',
        () {
      final v = MealVisit(g('0', '50', '51', '5'), [
        r('Chicken', '0', '46', '0', '5'),
        r('Rice', '0', '4', '51', '0'),
      ]);
      expect(v.flags, const LinkFlags(calories: LinkFlag.empty));
      v.typeTotal(protein, ['6', '60']);
      expect(v.rows, [
        r('Chicken', '0', '55.2', '0', '5'),
        r('Rice', '0', '4.8', '51', '0'),
      ]);
      expect(v.totals, g('0', '60', '51', '5'));
      // Nothing to scale from: shared by what each breakdown is worth
      // (265.8 kcal and 223.2), and the grams stay.
      v.typeTotal(kcal, ['482']);
      expect(v.rows, [
        r('Chicken', '262', '55.2', '0', '5'),
        r('Rice', '220', '4.8', '51', '0'),
      ]);
      expect(v.flags.calories, LinkFlag.typed);
      expect([for (final f in v.rowFlags) f.calories],
          [LinkFlag.typed, LinkFlag.typed]);
      v.typeTotal(protein, ['70']);
      expect(v.rows, [
        r('Chicken', '262', '64.4', '0', '5'),
        r('Rice', '220', '5.6', '51', '0'),
      ]);
      expect(v.totals, g('482', '70', '51', '5'));
    });

    test('a total cleared over items keeps its flag; a total that started '
        'empty and is typed into is the user\'s', () {
      for (final flags in [LinkFlags.linked, allTyped, allEmpty]) {
        for (final field in LinkField.values) {
          for (final blank in ['', '  ']) {
            expect(
                typeTotal(mealTotals, mealRows, field, blank, flags: flags)
                    .flags,
                flags,
                reason: '$flags ${field.name}');
          }
        }
      }
      expect(typeTotal(mealTotals, mealRows, kcal, '5', flags: allEmpty).flags,
          const LinkFlags(
            calories: LinkFlag.typed,
            protein: LinkFlag.empty,
            carbs: LinkFlag.empty,
            fat: LinkFlag.empty,
          ));
      // Not a number is still typing.
      expect(
          typeTotal(mealTotals, mealRows, fat, 'abc', flags: allEmpty)
              .flags
              .fat,
          LinkFlag.typed);
      expect(typeTotal(mealTotals, mealRows, fat, '7').flags, LinkFlags.linked);
      // With no item the totals are a group: cleared counts as empty again.
      expect(
          typeTotal(mealTotals, const [], protein, '', flags: allTyped)
              .flags
              .protein,
          LinkFlag.empty);
    });

    test('the rows\' flags come back as given unless a number is written '
        'into a field that was empty', () {
      // An existing meal.
      expect(typeTotal(mealTotals, mealRows, kcal, '600').rowFlags,
          [LinkFlags.linked, LinkFlags.linked]);
      // Rows typed by hand stay the user's, even rescaled.
      final hand = typeTotal(mealTotals, mealRows, kcal, '600',
          rowFlags: [allTyped, allTyped]);
      expect(hand.rows[0].calories, '309');
      expect(hand.rowFlags, [allTyped, allTyped]);
      // Nothing written: typed back, blank, not a number.
      for (final typed in ['482', '', 'abc']) {
        expect(
            typeTotal(g('482', '', '', ''), noNumbers, kcal, typed,
                    flags: allEmpty)
                .rowFlags,
            [allEmpty, allEmpty],
            reason: 'typed "$typed"');
      }
      // A blank row keeps its flags, whatever they are.
      final withBlank = typeTotal(
          mealTotals, [...mealRows, r('', '', '', '', '')], kcal, '600',
          rowFlags: [LinkFlags.linked, LinkFlags.linked, allTyped]);
      expect(withBlank.rowFlags[2], allTyped);
    });

    test('a number written into an empty field of a row takes the total\'s '
        'flag: a share of a macro the meal already had links from then on',
        () {
      // Only the rice has a breakdown; no item has protein.
      final v = MealVisit(g('205', '0', '45', '0.4'), [
        r('Rice', '200', '0', '45', '0.4'),
        r('Coffee', '5', '0', '0', '0'),
      ]);
      expect(v.flags, LinkFlags.linked);
      expect(v.rowFlags, [LinkFlags.linked, caloriesOnly]);
      v.typeTotal(protein, ['10']);
      // In proportion to the kcal: 9.76 and 0.24 g, adding up to 10; the
      // kcal 239.2 and 5.8, whole and adding up to 245.
      expect(v.rows, [
        r('Rice', '239', '9.8', '45', '0.4'),
        r('Coffee', '6', '0.2', '0', '0'),
      ]);
      expect(v.totals, g('245', '10', '45', '0.4'));
      expect(v.rowFlags, [
        LinkFlags.linked,
        const LinkFlags(carbs: LinkFlag.empty, fat: LinkFlag.empty),
      ]);
      // The coffee's protein now moves its kcal: 6 + 0.8 × 4.
      v.typeRow(1, protein, ['1']);
      expect(v.rows[1], r('Coffee', '9', '1', '0', '0'));
    });

    test('a list of row flags that is too short or too long', () {
      final short =
          typeTotal(mealTotals, mealRows, kcal, '600', rowFlags: const []);
      expect(short.rowFlags, startOf(mealRows));
      expect(short.rows[0].calories, '309');
      final long = typeTotal(mealTotals, mealRows, kcal, '600',
          rowFlags: [allTyped, LinkFlags.linked, caloriesOnly, allEmpty]);
      expect(long.rowFlags, [allTyped, LinkFlags.linked]);
      // With no item too.
      expect(
          typeTotal(mealTotals, [r('', '', '', '', '')], kcal, '600',
                  rowFlags: const [])
              .rowFlags,
          [allEmpty]);
    });
  });

  // Meals stored with totals over items that hold none of a number: hand
  // entry in the App Store version, or a provider that gives each item's
  // calories only. A total edit makes the totals the items' sums, so the
  // totals the items lack are shared between them first (design P1).
  group('a total the items lack is shared between them first', () {
    /// Stored with 320 / 10 / 60 / 3 over one item of 0 / 0 / 0 / 0.
    final label = g('320', '10', '60', '3');
    final bar = [r('Protein bar', '0', '0', '0', '0')];

    /// Stored with 600 kcal and 40 / 70 / 20 g over two items that have
    /// their calories only.
    final plate = g('600', '40', '70', '20');
    final plateRows = [
      r('Chicken', '350', '', '', ''),
      r('Rice', '250', '', '', ''),
    ];

    test('protein, carbs and fat in proportion to the items\' calories, '
        'adding up to each total at 0.1 g', () {
      expect(shareLackingTotals(totals: label, rows: bar),
          [r('Protein bar', '320', '10', '60', '3')]);
      // 40 × 350 / 600 is 23.33 and 40 × 250 / 600 is 16.67: 23.3 and
      // 16.7 add up to 40; the tenth left over goes to the larger
      // remainder.
      expect(shareLackingTotals(totals: plate, rows: plateRows), [
        r('Chicken', '350', '23.3', '40.8', '11.7'),
        r('Rice', '250', '16.7', '29.2', '8.3'),
      ]);
    });

    test('the calories in proportion to what each item\'s protein, carbs and '
        'fat are worth (4 / 4 / 9), in equal parts only when none has any', () {
      // The same breakdown: equal parts.
      expect(
          shareLackingTotals(totals: g('500', '40', '50', '10'), rows: [
            r('A', '0', '20', '25', '5'),
            r('B', '', '20', '25', '5'),
          ]),
          [r('A', '250', '20', '25', '5'), r('B', '250', '20', '25', '5')]);
      // Chicken: 46 × 4 + 5 × 9 is 229 kcal of its own; rice: 4 × 4 +
      // 51 × 4 is 220. 482 × 229 / 449 is 245.8, 482 × 220 / 449 is 236.2.
      expect(
          shareLackingTotals(totals: g('482', '50', '51', '5'), rows: [
            r('Chicken', '', '46', '0', '5'),
            r('Rice', '', '4', '51', '0'),
          ]),
          [
            r('Chicken', '246', '46', '0', '5'),
            r('Rice', '236', '4', '51', '0'),
          ]);
      // An item with no breakdown takes none of them; fat counts 9 a gram:
      // 10 g of fat is worth 90 kcal, 10 g of carbs 40. 260 × 90 / 130 is
      // 180, 260 × 40 / 130 is 80.
      expect(
          shareLackingTotals(totals: g('260', '', '10', '10'), rows: [
            r('Butter', '', '', '0', '10'),
            r('Water', '', '', '', ''),
            r('Bread', '0', '', '10', '0'),
          ]),
          [
            r('Butter', '180', '', '0', '10'),
            r('Water', '', '', '', ''),
            r('Bread', '80', '', '10', '0'),
          ]);
      // A breakdown that is not a number counts as 0.
      expect(
          shareLackingTotals(totals: g('100', '', '', ''), rows: [
            r('A', '', 'abc', '', ''),
            r('B', '', '5', '', ''),
          ]),
          [r('A', '', 'abc', '', ''), r('B', '100', '5', '', '')]);
    });

    test('equal parts when no item has calories, the earlier row first; a '
        'share of 0 leaves the text; a total of 0 or blank is no total',
        () {
      // 100 / 3 kcal each, and the protein in proportion to them: equal.
      expect(
          shareLackingTotals(totals: g('100', '10', '', '0'), rows: [
            r('A', '', '', '', ''),
            r('B', '0', '0', '0', '0'),
            r('C', '', '', '', ''),
          ]),
          [
            r('A', '34', '3.4', '', ''),
            r('B', '33', '3.3', '0', '0'),
            r('C', '33', '3.3', '', ''),
          ]);
      // An item with 0 kcal takes no protein, and keeps its blank.
      expect(
          shareLackingTotals(totals: g('300', '20', '', ''), rows: [
            r('Soup', '200', '', '', ''),
            r('Water', '0', '', '', ''),
            r('Bread', '100', '', '', ''),
          ]),
          [
            r('Soup', '200', '13.3', '', ''),
            r('Water', '0', '', '', ''),
            r('Bread', '100', '6.7', '', ''),
          ]);
      // No calories anywhere: the one item takes the macros whole.
      expect(
          shareLackingTotals(
              totals: g('0', '10', '20', '5'),
              rows: [r('Soup', '0', '', '', '')]),
          [r('Soup', '0', '10', '20', '5')]);
      // Totals of 0 or blank, or that the items hold: nothing to share.
      for (final totals in [
        g('0', '0', '0', '0'),
        g('', '', '', ''),
        mealTotals,
        g('500', '52', '51', '5'),
      ]) {
        expect(shareLackingTotals(totals: totals, rows: mealRows), mealRows,
            reason: '$totals');
      }
    });

    test('an item whose text is not a number takes no share; blank rows, '
        'names and the rows given stay as they were', () {
      final rows = [
        r('A', '200', 'abc', '', ''),
        r('', '', '', '', ''),
        r('B', '100', '', '', ''),
      ];
      final given = List<RowTexts>.of(rows);
      expect(shareLackingTotals(totals: g('300', '20', '', ''), rows: rows), [
        r('A', '200', 'abc', '', ''),
        r('', '', '', '', ''),
        r('B', '100', '20', '', ''),
      ]);
      expect(rows, given);
      // No item can take it: nothing changes.
      expect(
          shareLackingTotals(
              totals: g('300', '20', '', ''),
              rows: [r('A', '300', 'x', '', '')]),
          [r('A', '300', 'x', '', '')]);
      // No item at all.
      expect(shareLackingTotals(totals: label, rows: const []), isEmpty);
      expect(
          shareLackingTotals(totals: label, rows: [r(' ', '', '', '', '')]),
          [r(' ', '', '', '', '')]);
      // A row with a name only is an item.
      expect(
          shareLackingTotals(
              totals: g('120', '', '', ''), rows: [r('Toast', '', '', '', '')]),
          [r('Toast', '120', '', '', '')]);
    });

    test('a total with more decimals than a link writes: the shares add up '
        'to it rounded', () {
      expect(
          shareLackingTotals(totals: g('100.5', '10.25', '', ''), rows: [
            r('A', '', '', '', ''),
            r('B', '', '', '', ''),
          ]),
          [r('A', '51', '5.2', '', ''), r('B', '50', '5.1', '', '')]);
    });

    test('calories typed: the item that lacked everything takes the stored '
        'totals, then scales with them, nothing lost', () {
      final out = typeTotal(label, bar, kcal, '330');
      // 10 × 330 / 320 is 10.31, 60 × 330 / 320 is 61.88, 3 × 330 / 320
      // is 3.09.
      expect(out.rows, [r('Protein bar', '330', '10.3', '61.9', '3.1')]);
      expect(out.totals, g('330', '10.3', '61.9', '3.1'));
      // Keystroke by keystroke, each from the stored totals.
      expect(typeTotal(label, bar, kcal, '33').rows,
          [r('Protein bar', '33', '1', '6.2', '0.3')]);
      // The stored total typed back: everything as it was.
      final back = typeTotal(label, bar, kcal, '320');
      expect(back.rows, bar);
      expect(back.totals, label);
      // The rows' flags: what the edit wrote into the row's empty fields
      // takes the totals' flags; a stored meal links fully from then on.
      expect(LinkFlags.fromTexts(bar.single.numbers), allEmpty);
      expect(out.rowFlags, [LinkFlags.linked]);
    });

    test('calories typed over items with calories but no breakdown: each '
        'macro total scales and is shared in proportion to the calories, '
        'adding up to it exactly', () {
      final out = typeTotal(plate, plateRows, kcal, '660');
      // 44 g of protein over 385 and 275 kcal: 25.67 and 18.33.
      expect(out.rows, [
        r('Chicken', '385', '25.7', '44.9', '12.8'),
        r('Rice', '275', '18.3', '32.1', '9.2'),
      ]);
      expect(out.totals, g('660', '44', '77', '22'));
      // Three items of equal calories: 11 g, not 3.7 × 3.
      final three = typeTotal(
          g('300', '10', '', ''),
          [
            for (final name in ['A', 'B', 'C']) r(name, '100', '', '', ''),
          ],
          kcal,
          '330');
      expect([for (final row in three.rows) row.protein],
          ['3.7', '3.7', '3.6']);
      expect(three.totals, g('330', '11', '', ''));
    });

    test('a macro typed that the items lack: the change from the shares '
        'moves the kcal, not the whole number typed', () {
      final out = typeTotal(plate, plateRows, protein, '44');
      // 25.7 and 18.3 g, 2.37 and 1.63 g more than the shares: 9.47 and
      // 6.53 kcal more, whole and adding up to 600 + 4 × 4.
      expect(out.rows, [
        r('Chicken', '359', '25.7', '40.8', '11.7'),
        r('Rice', '257', '18.3', '29.2', '8.3'),
      ]);
      expect(out.totals, g('616', '44', '70', '20'));
      // With calories the item lacks too: 2 g more protein is 8 kcal more
      // than the stored 320.
      final bar12 = typeTotal(label, bar, protein, '12');
      expect(bar12.rows, [r('Protein bar', '328', '12', '60', '3')]);
      expect(bar12.totals, g('328', '12', '60', '3'));
    });

    test('calories the items lack, with a breakdown they have: the breakdown '
        'scales with the calories typed', () {
      final out = typeTotal(g('500', '40', '50', '10'),
          [r('A', '0', '20', '25', '5'), r('B', '', '20', '25', '5')], kcal,
          '600');
      expect(out.rows,
          [r('A', '300', '24', '30', '6'), r('B', '300', '24', '30', '6')]);
      expect(out.totals, g('600', '48', '60', '12'));
      // Breakdowns worth 229 and 220 kcal: the calories typed go to the
      // items in that proportion, 306.01 and 293.99, whole and adding up
      // to 600, as if the items had held their shares of 482 all along.
      final bowl = typeTotal(
          g('482', '50', '51', '5'),
          [
            r('Chicken', '', '46', '0', '5'),
            r('Rice', '', '4', '51', '0'),
          ],
          kcal,
          '600');
      expect(bowl.rows, [
        r('Chicken', '306', '57.3', '0', '6.2'),
        r('Rice', '294', '5', '63.5', '0'),
      ]);
      expect(bowl.totals, g('600', '62.3', '63.5', '6.2'));
    });

    test('the items\' own sum typed: the items keep their numbers and take '
        'the totals they lack', () {
      // The stored total says 340; the items add up to 330, and hold no
      // protein.
      final out = typeTotal(
          g('340', '20', '', ''),
          [r('A', '200', '', '', ''), r('B', '130', '', '', '')],
          kcal,
          '330');
      expect(out.rows,
          [r('A', '200', '12.1', '', ''), r('B', '130', '7.9', '', '')]);
      expect(out.totals, g('330', '20', '', ''));
    });

    test('a total the user typed by hand is shared but not rescaled: the '
        'label\'s numbers stay', () {
      // Totals typed over a row that was blank, the row named afterwards.
      final out = typeTotal(label, [r('Protein bar', '', '', '', '')], kcal,
          '330',
          flags: allTyped, rowFlags: [allEmpty]);
      expect(out.rows, [r('Protein bar', '330', '10', '60', '3')]);
      expect(out.totals, g('330', '10', '60', '3'));
      expect(out.rowFlags, [allTyped]);
    });

    test('typed blank, not a number, or a total\'s own value: nothing is '
        'shared', () {
      for (final field in LinkField.values) {
        for (final typed in ['', 'abc', label[field]]) {
          final out = typeTotal(label, bar, field, typed);
          expect(out.rows, bar, reason: '${field.name} "$typed"');
          expect(out.rowFlags, [allEmpty], reason: '${field.name} "$typed"');
        }
      }
    });
  });

  // An item edit, Add item and Remove make the totals the items' sums too
  // (the editor's "totals follow the items"), so they share the totals the
  // items lack first, as a total edit does.
  group('an item edit, Add item and Remove keep the totals the items lack',
      () {
    /// Stored with 600 kcal and 40 / 70 / 20 g over two items that have
    /// their calories only.
    final plate = g('600', '40', '70', '20');
    final plateRows = [
      r('Chicken', '350', '', '', ''),
      r('Rice', '250', '', '', ''),
    ];
    final plateShares = [
      r('Chicken', '350', '23.3', '40.8', '11.7'),
      r('Rice', '250', '16.7', '29.2', '8.3'),
    ];

    /// One keystroke in row [row]'s [field] of [rows] under [totals]; the
    /// totals' flags those of a stored meal unless given, the rows' their
    /// start.
    RowsLink typeItem(GroupTexts totals, List<RowTexts> rows, int row,
            LinkField field, String typed,
            {LinkFlags flags = LinkFlags.linked}) =>
        linkItem(
            totals: totals,
            flags: flags,
            rows: rows,
            rowFlags: startOf(rows),
            row: row,
            field: field,
            typed: typed);

    test('Add item and Remove: the shares, and in each empty field one went '
        'into, the totals\' flag', () {
      final out = shareLacking(
          totals: plate,
          flags: LinkFlags.linked,
          rows: plateRows,
          rowFlags: startOf(plateRows));
      expect(out.rows, plateShares);
      // A stored meal's numbers: the links rewrite them.
      expect(out.rowFlags, [LinkFlags.linked, LinkFlags.linked]);
      expect(startOf(plateRows), [caloriesOnly, caloriesOnly]);
      // Totals typed by hand: their shares are the user's.
      final typed = shareLacking(
          totals: plate,
          flags: allTyped,
          rows: plateRows,
          rowFlags: startOf(plateRows));
      expect(typed.rows, plateShares);
      expect(typed.rowFlags, [
        for (var i = 0; i < 2; i++)
          const LinkFlags(
              protein: LinkFlag.typed,
              carbs: LinkFlag.typed,
              fat: LinkFlag.typed),
      ]);
      // Nothing lacking: the rows and flags as given. A flag list too short
      // is filled from the rows' start.
      final none = shareLacking(
          totals: mealTotals,
          flags: allEmpty,
          rows: mealRows,
          rowFlags: const [allTyped]);
      expect(none.rows, mealRows);
      expect(none.rowFlags, [allTyped, LinkFlags.linked]);
    });

    test('an item\'s calories typed: every item takes its share first, then '
        'the row scales from its share', () {
      final out = typeItem(plate, plateRows, 1, kcal, '300');
      // Rice: 16.7, 29.2 and 8.3 g × 300 / 250.
      expect(out.rows, [
        plateShares[0],
        r('Rice', '300', '20', '35', '10'),
      ]);
      expect(out.rowFlags, [LinkFlags.linked, LinkFlags.linked]);
      // Keystroke by keystroke, each from the baseline: the same.
      for (final typed in ['3', '30']) {
        expect(typeItem(plate, plateRows, 1, kcal, typed).rows[0],
            plateShares[0]);
      }
      expect(typeItem(plate, plateRows, 1, kcal, '30').rows[1],
          r('Rice', '30', '2', '3.5', '1'));
    });

    test('the field\'s old text typed back: nothing is shared, every row as '
        'given', () {
      final back = typeItem(plate, plateRows, 1, kcal, '250');
      expect(back.rows, plateRows);
      expect(back.rowFlags, startOf(plateRows));
      // A text of the same value is a change of the form: shared.
      expect(typeItem(plate, plateRows, 1, kcal, '250.0').rows,
          [plateShares[0], r('Rice', '250.0', '16.7', '29.2', '8.3')]);
      // Blank, or not a number: shared, and the row's other fields hold
      // their shares.
      for (final typed in ['', 'abc']) {
        expect(typeItem(plate, plateRows, 1, kcal, typed).rows,
            [plateShares[0], r('Rice', typed, '16.7', '29.2', '8.3')],
            reason: '"$typed"');
      }
    });

    test('a macro typed into an item field that showed nothing: the user\'s, '
        'as in hand entry; the other fields hold their shares', () {
      final out = typeItem(plate, plateRows, 0, protein, '30');
      // The kcal stay: filling in a breakdown counts no calories twice.
      expect(out.rows, [
        r('Chicken', '350', '30', '40.8', '11.7'),
        plateShares[1],
      ]);
      expect(out.rowFlags[0],
          const LinkFlags(protein: LinkFlag.typed));
      expect(out.rowFlags[1], LinkFlags.linked);
    });

    test('calories the items lack: shared by what the items\' breakdowns are '
        'worth; a macro typed moves its item\'s share', () {
      final totals = g('482', '50', '51', '5');
      final rows = [
        r('Chicken', '', '46', '0', '5'),
        r('Rice', '', '4', '51', '0'),
      ];
      // 4 g more protein is 16 kcal more than the chicken's 246.
      final out = typeItem(totals, rows, 0, protein, '50');
      expect(out.rows, [
        r('Chicken', '262', '50', '0', '5'),
        r('Rice', '236', '4', '51', '0'),
      ]);
      // Calories typed into an item that showed none: the user's, and
      // nothing to scale from.
      final typed = typeItem(totals, rows, 0, kcal, '300');
      expect(typed.rows, [
        r('Chicken', '300', '46', '0', '5'),
        r('Rice', '236', '4', '51', '0'),
      ]);
      expect(typed.rowFlags[0].calories, LinkFlag.typed);
      expect(typed.rowFlags[1].calories, LinkFlag.loaded);
    });

    test('nothing lacking: the row links as a group, and no other row '
        'changes', () {
      for (final (row, field, typed) in [
        (0, kcal, '310'),
        (1, carbs, '60'),
        (0, fat, ''),
        (1, protein, 'abc'),
        (0, kcal, '248'),
      ]) {
        final out = typeItem(mealTotals, mealRows, row, field, typed);
        final group = linkGroup(
            base: mealRows[row].numbers,
            flags: LinkFlags.linked,
            field: field,
            typed: typed);
        expect(out.rows[row].numbers, group.texts, reason: '$field $typed');
        expect(out.rows[row].name, mealRows[row].name);
        expect(out.rows[1 - row], mealRows[1 - row]);
        expect(out.rowFlags[row], group.flags);
      }
    });

    test('a blank row typed into: the items take their shares, the row its '
        'own numbers', () {
      final rows = [...plateRows, r('', '', '', '', '')];
      final out = typeItem(plate, rows, 2, kcal, '80');
      expect(out.rows, [...plateShares, r('', '80', '', '', '')]);
    });

    test('no item yet, totals typed by hand: the row typed into takes all '
        'four first, its own field\'s included, and keeps every number (P3)',
        () {
      final label = g('320', '10', '60', '3');
      final blank = [r('', '', '', '', '')];
      // The label's calories typed into the row before it was named.
      final out = typeItem(label, blank, 0, kcal, '320', flags: allTyped);
      expect(out.rows, [r('', '320', '10', '60', '3')]);
      expect(out.rowFlags, [allTyped]);
      // Each keystroke from the baseline; the macros are the user's, so
      // calories typed do not rescale them.
      expect(typeItem(label, blank, 0, kcal, '3', flags: allTyped).rows,
          [r('', '3', '10', '60', '3')]);
      // A macro typed first: the calories typed by hand do not move.
      final macro = typeItem(label, blank, 0, protein, '12', flags: allTyped);
      expect(macro.rows, [r('', '320', '12', '60', '3')]);
      expect(macro.rowFlags, [allTyped]);
      // Typed back to blank: nothing taken, the row blank again.
      final back = typeItem(label, blank, 0, kcal, '', flags: allTyped);
      expect(back.rows, blank);
      expect(back.rowFlags, [allEmpty]);
      // Some totals typed, some not: each field takes its total's flag.
      const half = LinkFlags(
          calories: LinkFlag.typed,
          protein: LinkFlag.empty,
          carbs: LinkFlag.empty,
          fat: LinkFlag.empty);
      final some = typeItem(g('450', '', '', ''), [...blank, ...blank], 1,
          fat, '5',
          flags: half);
      expect(some.rows, [r('', '', '', '', ''), r('', '450', '', '', '5')]);
      expect(some.rowFlags[1],
          const LinkFlags(calories: LinkFlag.typed, fat: LinkFlag.typed,
              protein: LinkFlag.empty, carbs: LinkFlag.empty));
    });

    test('no item yet: a macro typed into the row over calories the links '
        'filled from the totals counts once, as typed into the total', () {
      final blank = [r('', '', '', '', '')];
      // Protein 10 typed by hand filled the calories with 40.
      const proteinTyped = LinkFlags(
          calories: LinkFlag.empty,
          protein: LinkFlag.typed,
          carbs: LinkFlag.empty,
          fat: LinkFlag.empty);
      final shake = g('40', '10', '', '');
      for (final (typed, row) in [
        // 2 g more than the 10 it took: 48 kcal, not 40 + 12 × 4.
        ('12', r('', '48', '12', '', '')),
        ('1', r('', '4', '1', '', '')),
        ('10', r('', '40', '10', '', '')),
        // Deleted: the 10 g the calories hold for it go.
        (' ', r('', '0', ' ', '', '')),
      ]) {
        final out = typeItem(shake, blank, 0, protein, typed,
            flags: proteinTyped);
        expect(out.rows, [row], reason: typed);
        final total = linkGroup(
            base: shake, flags: proteinTyped, field: protein, typed: typed);
        expect(out.rows.single.numbers, total.texts, reason: typed);
        expect(out.rowFlags.single, total.flags, reason: typed);
      }
      // Carbs typed after it: 120. 25 g typed into the row is 5 g more than
      // the 20 it took, 140 kcal.
      const twoTyped = LinkFlags(
          calories: LinkFlag.empty,
          protein: LinkFlag.typed,
          carbs: LinkFlag.typed,
          fat: LinkFlag.empty);
      expect(
          typeItem(g('120', '10', '20', ''), blank, 0, carbs, '25',
                  flags: twoTyped)
              .rows,
          [r('', '140', '10', '25', '')]);
      // A stored meal's breakdown under fat typed by hand: calories typed
      // into the row rescale the meal's protein and carbs from 500, as
      // typed into the total they would. The fat is the user's.
      const fatTyped = LinkFlags(
          calories: LinkFlag.loaded,
          protein: LinkFlag.loaded,
          carbs: LinkFlag.loaded,
          fat: LinkFlag.typed);
      final soup = typeItem(g('500', '20', '30', '10'), blank, 0, kcal, '450',
          flags: fatTyped);
      expect(soup.rows, [r('', '450', '18', '27', '10')]);
      expect(soup.rowFlags, [fatTyped]);
    });

    test('a row typed into takes nothing from totals that are not typed by '
        'hand in this visit or that hold no number but 0, nor when the meal '
        'has an item', () {
      final blank = [r('', '', '', '', '')];
      final label = g('320', '10', '60', '3');
      for (final (totals, flags, rows, byHand) in [
        // A stored meal's totals, or a describe preview's.
        (label, LinkFlags.linked, blank, false),
        (label, caloriesOnly, blank, false),
        // Nothing but 0, or nothing else the form can read.
        (g('0', '0', '', '0'), allTyped, blank, false),
        (g('abc', '0', '', '3x'), allTyped, blank, false),
        // An item already: the totals are its sums.
        (label, allTyped, [r('Toast', '', '', '', ''), ...blank], true),
      ]) {
        final row = rows.length - 1;
        final out = typeItem(totals, rows, row, kcal, '80', flags: flags);
        expect(out.rows[row], r('', '80', '', '', ''),
            reason: '$totals $flags $rows');
        expect(totalsTypedByHand(totals, flags), byHand,
            reason: '$totals $flags');
      }
    });

    test('no item yet: a total the form cannot read goes into the row typed '
        'into as it is, with the readable ones, so none is lost', () {
      final blank = [r('', '', '', '', '')];
      final label = g('320', '10', '60', '3x');
      expect(totalsTypedByHand(label, allTyped), isTrue);
      final out = typeItem(label, blank, 0, kcal, '320', flags: allTyped);
      expect(out.rows, [r('', '320', '10', '60', '3x')]);
      expect(out.rowFlags, [allTyped]);
      // Each keystroke from what the field took.
      expect(typeItem(label, blank, 0, kcal, '3', flags: allTyped).rows,
          [r('', '3', '10', '60', '3x')]);
      // The unreadable field typed into: it is corrected in the row.
      expect(typeItem(label, blank, 0, fat, '3', flags: allTyped).rows,
          [r('', '320', '10', '60', '3')]);
      // Typed back to blank: the row blank again, the totals as typed.
      expect(typeItem(label, blank, 0, kcal, '', flags: allTyped).rows, blank);
      // The row named first holds the same four texts: the same row.
      final named = linkItem(
          totals: label,
          flags: allTyped,
          rows: [r('Bar', '320', '10', '60', '3x')],
          rowFlags: [allTyped],
          row: 0,
          field: kcal,
          typed: '3');
      expect(named.rows, [r('Bar', '3', '10', '60', '3x')]);
    });
  });

  // A row that came with the meal (a stored meal's, a describe preview's, a
  // note's answer's) is an item while it is in the form, even blank: a
  // stored item that has its name only, its name cleared, is still that
  // item. Only a row Add item made is no item while it is blank.
  group('a row that came with the meal is an item, blank or not', () {
    /// A stored meal of 500 / 20 / 30 / 10 over one item that has its name
    /// only: the name cleared, and kept.
    final soup = g('500', '20', '30', '10');
    final cleared = [r('', '', '', '', '')];
    final kept = [r('Soup', '', '', '', '')];

    RowsLink typeItem(GroupTexts totals, List<RowTexts> rows, int row,
            LinkField field, String typed,
            {Set<int> loaded = const {}}) =>
        linkItem(
            totals: totals,
            flags: LinkFlags.fromTexts(totals),
            rows: rows,
            rowFlags: startOf(rows),
            row: row,
            field: field,
            typed: typed,
            loaded: loaded);

    test('its calories typed: it takes its share of the meal first, as with '
        'its name kept (was 450 / 0 / 0 / 0)', () {
      final out = typeItem(soup, cleared, 0, kcal, '450', loaded: {0});
      expect(out.rows, [r('', '450', '20', '30', '10')]);
      final named = typeItem(soup, kept, 0, kcal, '450');
      expect(named.rows, [r('Soup', '450', '20', '30', '10')]);
      expect(out.rowFlags, named.rowFlags);
      // A blank row Add item made is no item: it links alone.
      expect(typeItem(soup, cleared, 0, kcal, '450').rows,
          [r('', '450', '', '', '')]);
    });

    test('two items, one name cleared, its calories typed: both take their '
        'shares, as with the name kept (was 800 kcal over 500 + 300)', () {
      final totals = g('500', '20', '30', '');
      final rows = [r('', '', '', '', ''), r('Bread', '', '', '', '')];
      final out = typeItem(totals, rows, 0, kcal, '300', loaded: {0, 1});
      expect(out.rows, [
        r('', '300', '10', '15', ''),
        r('Bread', '250', '10', '15', ''),
      ]);
      final named = typeItem(
          totals, [r('Soup', '', '', '', ''), rows[1]], 0, kcal, '300');
      expect([for (final row in named.rows) row.numbers],
          [for (final row in out.rows) row.numbers]);
      // The totals then follow the items: 550.
      expect(editorSum(out.rows, kcal), '550');
    });

    test('a describe preview\'s item, its name cleared, its protein typed: '
        'its share first, the protein the user\'s (was 120 / 30 / 0 / 0)', () {
      final preview = g('600', '25', '70', '20');
      final out = typeItem(preview, cleared, 0, protein, '30', loaded: {0});
      expect(out.rows, [r('', '600', '30', '70', '20')]);
      expect(typeItem(preview, [r('Pizza', '', '', '', '')], 0, protein, '30')
          .rows
          .single
          .numbers, out.rows.single.numbers);
    });

    test('a total typed over it rewrites it, as with its name kept; with no '
        'item the totals are a plain group', () {
      final out = linkTotals(
          totals: soup,
          rows: cleared,
          flags: LinkFlags.linked,
          rowFlags: startOf(cleared),
          field: kcal,
          typed: '600',
          loaded: {0});
      expect(out.rows, [r('', '600', '24', '36', '12')]);
      expect(out.totals, g('600', '24', '36', '12'));
      final named = typeTotal(soup, kept, kcal, '600');
      expect(named.rows, [r('Soup', '600', '24', '36', '12')]);
      // A blank row Add item made: the totals scale alone.
      final alone = typeTotal(soup, cleared, kcal, '600');
      expect(alone.rows, cleared);
      expect(alone.totals, g('600', '24', '36', '12'));
    });

    test('Add item and Remove share the totals it lacks with it too', () {
      final out = shareLacking(
          totals: soup,
          flags: LinkFlags.linked,
          rows: [...cleared, r('Bread', '100', '', '', '')],
          rowFlags: startOf([...cleared, r('Bread', '100', '', '', '')]),
          loaded: {0});
      // The calories are the items' (100): nothing lacking there. The
      // grams go by the kcal: all to the bread.
      expect(out.rows,
          [r('', '', '', '', ''), r('Bread', '100', '20', '30', '10')]);
      expect(
          shareLackingTotals(totals: soup, rows: cleared, loaded: {0}),
          [r('', '500', '20', '30', '10')]);
      expect(shareLackingTotals(totals: soup, rows: cleared), cleared);
    });

    test('a meal whose only rows came with it has items: a row typed into '
        'takes no totals typed by hand as its own four numbers', () {
      // Totals typed by hand over a blank row Add item made: that row is
      // the meal's first item, and takes them (pinned above). Over a blank
      // row that came with the meal, the totals are already the items':
      // the row takes its share, and the field typed starts from its own
      // text.
      final label = g('320', '10', '60', '3');
      final out = linkItem(
          totals: label,
          flags: allTyped,
          rows: cleared,
          rowFlags: startOf(cleared),
          row: 0,
          field: protein,
          typed: '12',
          loaded: {0});
      expect(out.rows, [r('', '320', '12', '60', '3')]);
      expect(out.rowFlags, [allTyped]);
    });
  });

  group('a row whose portion changes (scaleGroup)', () {
    test('its four numbers scale by the new amount over the old one', () {
      final rice = g('200', '4', '44', '0.5');
      expect(scaleGroup(rice, from: 150, to: 300), g('400', '8', '88', '1'));
      expect(scaleGroup(rice, from: 150, to: 75), g('100', '2', '22', '0.3'));
      expect(scaleGroup(rice, from: 1, to: 0.5), g('100', '2', '22', '0.3'));
      // kcal whole, grams to 0.1: 200 x 100 / 150 is 133.33, 44 x that is
      // 29.33 and 0.5 x that is 0.33.
      expect(
          scaleGroup(rice, from: 150, to: 100), g('133', '2.7', '29.3', '0.3'));
    });

    test('exact arithmetic: a half goes up, as in every link', () {
      // 33.3 x 1.5 is 49.95, and 0.15 of a gram is 0.2.
      expect(scaleGroup(g('333', '33.3', '0.1', '1'), from: 2, to: 3),
          g('500', '50', '0.2', '1.5'));
      // A third of a cup, as the reader hands it over.
      expect(scaleGroup(g('100', '3', '20', '1'), from: 1 / 3, to: 2 / 3),
          g('200', '6', '40', '2'));
    });

    test('the same amount leaves every text as it is', () {
      final odd = g('250.4', '12.45', '007', '1,5');
      expect(scaleGroup(odd, from: 140, to: 140), odd);
      expect(scaleGroup(odd, from: 0.5, to: 0.5), odd);
    });

    test('a blank stays blank, a row of zeros stays zeros, and a text the '
        'form cannot read stays as typed', () {
      expect(scaleGroup(g('100', '', ' ', '0'), from: 1, to: 2),
          g('200', '', ' ', '0'));
      expect(scaleGroup(g('0', '0', '0.0', ''), from: 1, to: 2),
          g('0', '0', '0.0', ''));
      expect(scaleGroup(g('', '', '', ''), from: 1, to: 2), g('', '', '', ''));
      expect(scaleGroup(g('100', '5..5', '-3', '2001'), from: 1, to: 2),
          g('200', '5..5', '-3', '2001'));
    });

    test('never over the form\'s bounds, and typed back it is the row again',
        () {
      final big = g('15000', '1500', '1999.9', '10');
      final up = scaleGroup(big, from: 1, to: 1000);
      expect(up, g('20000', '2000', '2000', '2000'));
      // Every keystroke is worked out from the row as it was.
      expect(scaleGroup(big, from: 1, to: 1), big);
    });

    test('no amount to scale from, or to: the row as it is', () {
      final rice = g('200', '4', '44', '0.5');
      for (final (from, to) in <(num, num)>[
        (0, 5),
        (-1, 5),
        (double.nan, 5),
        (double.infinity, 5),
        (1, -1),
        (1, double.nan),
        (1, double.infinity),
      ]) {
        expect(scaleGroup(rice, from: from, to: to), rice,
            reason: '$from to $to');
      }
    });
  });

  group('whatever the input', () {
    // Field texts of every kind the form can hold.
    const messy = [
      '',
      ' ',
      '0',
      '0.0',
      '00',
      '-0',
      '5',
      '12.5',
      '12,5',
      '12.345',
      '0.05',
      '.5',
      '5.',
      '007',
      '1e3',
      '1E2',
      '1e-7',
      '5e-324',
      '0x1F',
      '+7',
      '2000',
      '2000.1',
      '20000',
      '20001',
      '99999',
      '1e400',
      '123456789012345678901234567890',
      '-5',
      '-0.0',
      'abc',
      '5o',
      '1,200',
      '1,2,3',
      '1.2.3',
      '..',
      ',',
      '3 4',
      'NaN',
      'Infinity',
      '-Infinity',
      '٣٥٠',
      '١٢٫٥',
      '１２',
      '−5',
      '300千卡',
      '💥',
      '\u0000',
      '\n',
    ];

    String pick(Random rnd) {
      final roll = rnd.nextInt(10);
      if (roll < 4) return messy[rnd.nextInt(messy.length)];
      if (roll < 7) return '${rnd.nextInt(3000)}';
      if (roll < 9) return '${rnd.nextInt(30000) / 10}';
      return '${rnd.nextInt(2000000) / 1000}';
    }

    LinkFlags flagsOf(Random rnd) {
      LinkFlag one() => LinkFlag.values[rnd.nextInt(LinkFlag.values.length)];
      return LinkFlags(
          calories: one(), protein: one(), carbs: one(), fat: one());
    }

    LinkFlag flagAfter(LinkFlag was, String typed) => typed.trim().isEmpty
        ? LinkFlag.empty
        : (was == LinkFlag.empty ? LinkFlag.typed : was);

    void expectWritten(String text, LinkField field, String reason) {
      expect(text, matches(field == kcal ? wholeKcal : tenthGrams),
          reason: reason);
      expect(isNumber(text, field), isTrue, reason: reason);
    }

    test('one group: never throws; only what a rule allows changes; what a '
        'link writes is a number inside the bounds; the baseline typed back '
        'restores every text', () {
      final rnd = Random(20261204);
      var scaled = 0; // calories typed moved a macro
      var moved = 0; // a macro typed moved the calories
      var gaveBack = 0; // of those: a hand-typed macro deleted
      var filled = 0; // of those: blank calories the links filled
      var typoMoved = 0; // a macro the form cannot read moved the calories
      for (var n = 0; n < 6000; n++) {
        final base = g(pick(rnd), pick(rnd), pick(rnd), pick(rnd));
        final flags = n.isEven ? LinkFlags.fromTexts(base) : flagsOf(rnd);
        final field = LinkField.values[rnd.nextInt(4)];
        final typed = pick(rnd);
        final why = '#$n $base $flags ${field.name} "$typed"';

        final out =
            linkGroup(base: base, flags: flags, field: field, typed: typed);
        // The same answer every time.
        expect(
            linkGroup(base: base, flags: flags, field: field, typed: typed),
            out,
            reason: why);
        // The field being typed is never rewritten.
        expect(out.texts[field], typed, reason: why);
        for (final f in LinkField.values) {
          expect(out.flags[f],
              f == field ? flagAfter(flags[f], typed) : flags[f],
              reason: why);
          if (f == field || out.texts[f] == base[f]) continue;
          // A link wrote this field.
          field == kcal ? scaled++ : moved++;
          expectWritten(out.texts[f], f, why);
          // Only a number typed links, and a macro text that holds 0 g:
          // one the form cannot read (below: as 0 typed), and one blank: a
          // macro the user typed by hand, deleted over calories the links
          // filled, so the calories give back what it added.
          final deleted = typed.trim().isEmpty &&
              field != kcal &&
              flags.calories == LinkFlag.empty &&
              flags[field] != LinkFlag.loaded;
          final unreadable = field != kcal && isInvalid(typed, field);
          expect(isNumber(typed, field) || deleted || unreadable, isTrue,
              reason: why);
          // Blank calories the links fill: 4 / 4 / 9 of the macros as they
          // stand after the keystroke (a deleted one at 0 g), the meal's
          // own macros left out, rounded once.
          final fills = field != kcal &&
              base.calories.trim().isEmpty &&
              flags.calories == LinkFlag.empty;
          if (fills) {
            filled++;
            var exact = 0.0;
            for (final m in macros) {
              if (flags[m] == LinkFlag.loaded) continue;
              final grams = m == field
                  ? (read(typed, m) ?? 0)
                  : (isInvalid(base[m], m) ? 0 : read(base[m], m) ?? 0);
              exact += grams * (m == fat ? 9 : 4);
            }
            expect(
                (read(out.texts[f], f)! - exact.clamp(0, 20000)).abs(),
                lessThanOrEqualTo(0.5 + 1e-6),
                reason: why);
          } else if (deleted) {
            gaveBack++;
            expect(read(out.texts[f], f), lessThan(read(base[f], f) ?? 0),
                reason: why);
          }
          expect(isInvalid(base[f], f), isFalse, reason: why);
          expect(read(out.texts[f], f), isNot(read(base[f], f) ?? 0),
              reason: why);
          if (field == kcal) {
            expect(flags[f], isNot(LinkFlag.typed), reason: why);
            expect(base[f].trim(), isNotEmpty, reason: why);
            expect(read(base.calories, kcal) ?? 0, greaterThan(0),
                reason: why);
          } else {
            // Protein, carbs and fat never move each other.
            expect(f, kcal, reason: why);
            expect(flags.calories, isNot(LinkFlag.typed), reason: why);
            if (flags[field] != LinkFlag.loaded) {
              // Hand entry fills only empty calories.
              expect(flags.calories, LinkFlag.empty, reason: why);
            } else if (flags.calories == LinkFlag.empty) {
              // A loaded macro moves only calories that hold a number.
              expect(read(base.calories, kcal) ?? 0, greaterThan(0),
                  reason: why);
            }
            // (A typed field whose baseline text is not a number counts as
            // 0 g: what is typed over it moves the calories.)
          }
        }
        // A macro text the form cannot read links as 0 typed does: every
        // other field and every flag the same.
        if (field != kcal && isInvalid(typed, field)) {
          final zero =
              linkGroup(base: base, flags: flags, field: field, typed: '0');
          for (final f in LinkField.values) {
            if (f != field) {
              expect(out.texts[f], zero.texts[f], reason: '$why, as "0"');
            }
          }
          expect(out.flags, zero.flags, reason: '$why, as "0"');
          if (out.texts.calories != base.calories) typoMoved++;
        }
        // The baseline typed back.
        expect(
            linkGroup(
                    base: base, flags: flags, field: field, typed: base[field])
                .texts,
            base,
            reason: why);
        // Reading a start never throws either.
        LinkFlags.fromTexts(out.texts);
      }
      // The links did fire, many times.
      printOnFailure('scaled $scaled, moved $moved, gave back $gaveBack, '
          'filled $filled, typo moved $typoMoved');
      expect(scaled, greaterThan(800));
      expect(moved, greaterThan(600));
      // And a deleted macro gave its calories back, blank calories were
      // filled, and a macro typo moved the calories, at least once.
      expect(gaveBack, greaterThan(0));
      expect(filled, greaterThan(0));
      expect(typoMoved, greaterThan(0));
    });

    test('one group, plain numbers: the links are the rules\' arithmetic', () {
      final rnd = Random(4);
      for (var n = 0; n < 4000; n++) {
        final was = [
          rnd.nextInt(30000), // kcal, in tenths: up to 3000.0
          rnd.nextInt(3000),
          rnd.nextInt(3000),
          rnd.nextInt(1500),
        ];
        final base = g(tenths(was[0]), tenths(was[1]), tenths(was[2]),
            tenths(was[3]));
        final i = rnd.nextInt(4);
        final field = LinkField.values[i];
        final now = rnd.nextInt(i == 0 ? 60000 : 4000);
        final out = type(base, field, tenths(now));
        final why = '#$n $base ${field.name} ${tenths(now)}';
        if (i == 0) {
          for (var m = 1; m < 4; m++) {
            final expected = was[0] == 0 || now == was[0]
                ? was[m]
                : half(was[m] * now, was[0]).clamp(0, 20000);
            expect(out[LinkField.values[m]], tenths(expected), reason: why);
          }
        } else {
          final perGram = i == 3 ? 9 : 4;
          // Whole kcal: (kcal tenths + change tenths × per gram) ÷ 10.
          final moved = was[0] + (now - was[i]) * perGram;
          final expected = now == was[i]
              ? tenths(was[0])
              : '${moved <= 0 ? 0 : half(moved, 10).clamp(0, 20000)}';
          expect(read(out.calories, kcal), read(expected, kcal), reason: why);
          for (var m = 1; m < 4; m++) {
            if (m != i) {
              expect(out[LinkField.values[m]], tenths(was[m]), reason: why);
            }
          }
          // The same macro, typed by hand, deleted over calories the links
          // filled: 0 g, so all it added goes, down to 0 kcal at most.
          final gone = type(base, field, '', flags: macrosFirst);
          final left = was[0] - was[i] * perGram;
          final expectedGone = was[i] == 0
              ? tenths(was[0])
              : '${left <= 0 ? 0 : half(left, 10).clamp(0, 20000)}';
          expect(read(gone.calories, kcal), read(expectedGone, kcal),
              reason: '$why, then deleted');
          for (var m = 1; m < 4; m++) {
            expect(gone[LinkField.values[m]], m == i ? '' : tenths(was[m]),
                reason: '$why, then deleted');
          }
        }
      }
    });

    test('a total over items: never throws; names and blank rows stay; what '
        'a link writes is a number inside the bounds; the totals show the '
        'items\' sums; a flag changes only as the rules say; the baseline '
        'typed back restores every text', () {
      final rnd = Random(1204);
      final rndRowFlags = Random(77);
      var rewrote = 0; // a total edit changed an item
      var plain = 0; // no item: the totals as a plain group
      var taken = 0; // a row's empty field took the total's flag
      var replaced = 0; // a share replaced a text that is not a number
      for (var n = 0; n < 3000; n++) {
        final count = n % 97 == 0 ? 40 + rnd.nextInt(30) : rnd.nextInt(6);
        final rows = [
          for (var i = 0; i < count; i++)
            rnd.nextInt(8) == 0
                ? r(rnd.nextBool() ? '' : '  ', '', '', '', '')
                : r(rnd.nextInt(5) == 0 ? '' : 'Food $i', pick(rnd),
                    pick(rnd), pick(rnd), pick(rnd)),
        ];
        final before = List<RowTexts>.of(rows);
        final totals = g(pick(rnd), pick(rnd), pick(rnd), pick(rnd));
        final flags = flagsOf(rnd);
        final field = LinkField.values[rnd.nextInt(4)];
        final typed = pick(rnd);
        final rowFlags = [for (final _ in rows) flagsOf(rndRowFlags)];
        final givenFlags = List<LinkFlags>.of(rowFlags);
        final why = '#$n $totals $rows $flags $rowFlags ${field.name} "$typed"';

        final out = typeTotal(totals, rows, field, typed,
            flags: flags, rowFlags: rowFlags);
        expect(rows, before, reason: why);
        expect(rowFlags, givenFlags, reason: why);
        // The same answer every time.
        final again = typeTotal(totals, rows, field, typed,
            flags: flags, rowFlags: rowFlags);
        expect(again.totals, out.totals, reason: why);
        expect(again.rows, out.rows, reason: why);
        expect(again.flags, out.flags, reason: why);
        expect(again.rowFlags, out.rowFlags, reason: why);
        expect(out.totals[field], typed, reason: why);
        expect(out.rows, hasLength(rows.length), reason: why);
        expect(out.rowFlags, hasLength(rows.length), reason: why);

        bool blank(RowTexts row) =>
            row.name.trim().isEmpty &&
            LinkField.values.every((f) => row[f].trim().isEmpty);
        final hasItems = rows.any((row) => !blank(row));
        // The items with their shares of the totals they lack: what the
        // edit reads.
        final shared = shareLackingTotals(totals: totals, rows: rows);
        final nothingToScale = shared
            .where((row) => !blank(row))
            .every((row) => (read(row[field], field) ?? 0) == 0);
        // The totals' flags: only the typed field's can change. Over items
        // a cleared total keeps its flag.
        for (final f in LinkField.values) {
          expect(
              out.flags[f],
              f != field || (hasItems && typed.trim().isEmpty)
                  ? flags[f]
                  : flagAfter(flags[f], typed),
              reason: why);
        }
        var changed = false;
        for (var i = 0; i < rows.length; i++) {
          expect(out.rows[i].name, rows[i].name, reason: why);
          if (blank(rows[i])) expect(out.rows[i], rows[i], reason: why);
          for (final f in LinkField.values) {
            // A row's flag: as given, unless a number was written into a
            // field that was empty; then it is the total's.
            final wrote = out.rows[i][f] != rows[i][f];
            if (wrote && rowFlags[i][f] == LinkFlag.empty) {
              expect(out.rowFlags[i][f], out.flags[f], reason: why);
              if (out.flags[f] != LinkFlag.empty) taken++;
            } else {
              expect(out.rowFlags[i][f], rowFlags[i][f], reason: why);
            }
            if (!wrote) continue;
            changed = true;
            expectWritten(out.rows[i][f], f, why);
            if (isInvalid(rows[i][f], f)) {
              // Only the typed field, with nothing to scale from: every
              // item takes its share there, this one too (R3c, R3e).
              replaced++;
              expect(f, field, reason: why);
              expect(nothingToScale, isTrue, reason: why);
            }
            expect(read(out.rows[i][f], f), isNot(read(rows[i][f], f) ?? 0),
                reason: why);
          }
        }
        final active = hasItems &&
            isNumber(typed, field) &&
            read(typed, field) != read(totals[field], field);
        if (!active) expect(changed, isFalse, reason: why);
        if (changed) rewrote++;
        if (!hasItems) {
          // A plain group.
          plain++;
          expect(
              out.totals,
              linkGroup(
                      base: totals, flags: flags, field: field, typed: typed)
                  .texts,
              reason: why);
        } else {
          for (final f in LinkField.values) {
            if (f == field) continue;
            if (!active || isInvalid(totals[f], f)) {
              expect(out.totals[f], totals[f], reason: why);
              continue;
            }
            // The items' sum, as the editor writes it; or the baseline
            // text when the value is the same.
            final sum = editorSum(out.rows, f);
            if (out.totals[f] != sum) {
              expect(out.totals[f], totals[f], reason: why);
              expect(read(sum, f), read(totals[f], f) ?? 0, reason: why);
            }
          }
        }
        // The baseline typed back.
        final back = typeTotal(totals, rows, field, totals[field],
            flags: flags, rowFlags: rowFlags);
        expect(back.totals, totals, reason: why);
        expect(back.rows, rows, reason: why);
        expect(back.rowFlags, rowFlags, reason: why);
      }
      // Every path was taken, many times.
      printOnFailure(
          'rewrote $rewrote, plain $plain, taken $taken, replaced $replaced');
      expect(rewrote, greaterThan(900));
      expect(plain, greaterThan(300));
      expect(taken, greaterThan(300));
      expect(replaced, greaterThan(20));
    });

    test('a total over items: the totals\' flags only ever hold a link back; '
        'what they let through is what totals that link fully give', () {
      final rnd = Random(600);
      var kept = 0; // the flags kept a number as it was
      for (var n = 0; n < 4000; n++) {
        String some(int max) => rnd.nextInt(4) == 0
            ? (rnd.nextBool() ? '' : '0')
            : tenths(rnd.nextInt(max));
        final rows = [
          for (var i = 0; i <= rnd.nextInt(4); i++)
            r('Food $i', rnd.nextInt(4) == 0 ? '0' : '${rnd.nextInt(900)}',
                some(800), some(1200), some(500)),
        ];
        final totals = rnd.nextInt(4) == 0
            ? g('${rnd.nextInt(3000)}', tenths(rnd.nextInt(2000)),
                tenths(rnd.nextInt(2000)), tenths(rnd.nextInt(2000)))
            : g(editorSum(rows, kcal), editorSum(rows, protein),
                editorSum(rows, carbs), editorSum(rows, fat));
        final flags = flagsOf(rnd);
        final i = rnd.nextInt(4);
        final field = LinkField.values[i];
        final typed = tenths(rnd.nextInt(i == 0 ? 30000 : 3000));
        final why = '#$n $totals $rows $flags ${field.name} $typed';

        final out = typeTotal(totals, rows, field, typed, flags: flags);
        final full = typeTotal(totals, rows, field, typed);
        // A total the items lack goes to them first, whatever the flags:
        // the edit starts from the rows with those shares.
        final shared = shareLackingTotals(totals: totals, rows: rows);
        // A macro typed moves the items' kcal as it would move a group's
        // calories, the meal's calories being the items' kcal.
        final noCalories =
            shared.every((row) => tenthsOf(row.calories, kcal) == 0);
        final moves = flags.calories != LinkFlag.typed &&
            (flags[field] == LinkFlag.loaded
                ? !(flags.calories == LinkFlag.empty && noCalories)
                : flags.calories == LinkFlag.empty);
        var rewrote = false;
        for (var k = 0; k < rows.length; k++) {
          if (out.rows[k] != rows[k]) rewrote = true;
          if (field == kcal) {
            // The typed calories are always shared; a macro whose total
            // the user typed is not rescaled.
            expect(out.rows[k].calories, full.rows[k].calories, reason: why);
            for (final m in macros) {
              expect(
                  out.rows[k][m],
                  flags[m] == LinkFlag.typed ? shared[k][m] : full.rows[k][m],
                  reason: why);
            }
          } else {
            // The typed grams are always shared.
            for (final m in macros) {
              expect(out.rows[k][m], full.rows[k][m], reason: why);
            }
            expect(out.rows[k].calories,
                moves ? full.rows[k].calories : shared[k].calories,
                reason: why);
          }
          if (out.rows[k] != full.rows[k]) kept++;
        }
        // Either way, once an item is rewritten the other totals show the
        // items' sums.
        for (final f in LinkField.values) {
          if (f == field || !rewrote) continue;
          expect(read(out.totals[f], f), read(editorSum(out.rows, f), f),
              reason: why);
        }
      }
      printOnFailure('kept $kept');
      expect(kept, greaterThan(1000));
    });

    test('one item: a total edit gives the item what the same edit inside '
        'the row gives, whatever the flags', () {
      final rnd = Random(11);
      var linked = 0; // the edit changed another field
      for (var n = 0; n < 4000; n++) {
        String some(int max) => rnd.nextInt(4) == 0
            ? (rnd.nextBool() ? '' : '0')
            : tenths(rnd.nextInt(max));
        final numbers = g(
            rnd.nextInt(5) == 0
                ? (rnd.nextBool() ? '' : '0')
                : '${rnd.nextInt(3000)}',
            some(800),
            some(1200),
            some(500));
        final row = r('Food', numbers.calories, numbers.protein,
            numbers.carbs, numbers.fat);
        // The totals show the item, and hold the same flags.
        final flags = flagsOf(rnd);
        final i = rnd.nextInt(4);
        final field = LinkField.values[i];
        final typed =
            i == 0 ? '${rnd.nextInt(6000)}' : tenths(rnd.nextInt(3000));
        final why = '#$n $numbers $flags ${field.name} $typed';

        final inRow = linkGroup(
            base: numbers, flags: flags, field: field, typed: typed);
        final overItem = typeTotal(numbers, [row], field, typed,
            flags: flags, rowFlags: [flags]);
        for (final f in LinkField.values) {
          // The same numbers (a blank and a 0 are the same number).
          expect(read(overItem.rows.single[f], f) ?? 0,
              read(inRow.texts[f], f) ?? 0,
              reason: '$why: the item\'s ${f.name}');
          expect(read(overItem.totals[f], f) ?? 0,
              read(inRow.texts[f], f) ?? 0,
              reason: '$why: the total ${f.name}');
          if (f != field && inRow.texts[f] != numbers[f]) linked++;
        }
        expect(overItem.flags, inRow.flags, reason: why);
      }
      printOnFailure('linked $linked');
      expect(linked, greaterThan(1500));
    });

    test('a total over items, plain numbers: the sums equal what was typed '
        'when nothing clamps', () {
      final rnd = Random(482);
      var kcalCases = 0;
      var macroCases = 0;
      for (var n = 0; n < 4000; n++) {
        final count = n % 53 == 0 ? 40 : 1 + rnd.nextInt(5);
        // Whole kcal and grams to 0.1; some zeros; now and then a blank row
        // or a meal with nothing to scale from.
        final flat = rnd.nextInt(12) == 0;
        final rows = [
          for (var i = 0; i < count; i++)
            if (rnd.nextInt(10) == 0)
              r('', '', '', '', '')
            else
              r(
                'Food $i',
                '${flat || rnd.nextInt(6) == 0 ? 0 : rnd.nextInt(900)}',
                tenths(flat || rnd.nextInt(4) == 0 ? 0 : rnd.nextInt(800)),
                tenths(rnd.nextInt(4) == 0 ? 0 : rnd.nextInt(1200)),
                tenths(rnd.nextInt(4) == 0 ? 0 : rnd.nextInt(500)),
              ),
        ];
        final items = [
          for (final row in rows)
            if (row.name.isNotEmpty) row
        ];
        if (items.isEmpty) continue;
        int sumOf(List<RowTexts> of, LinkField f) => [
              for (final row in of) tenthsOf(row[f], f)
            ].fold(0, (a, b) => a + b);
        // Stored totals: the items' sums, or something else.
        final totals = rnd.nextInt(4) == 0
            ? g('${rnd.nextInt(3000)}', tenths(rnd.nextInt(2000)),
                tenths(rnd.nextInt(2000)), tenths(rnd.nextInt(2000)))
            : g(editorSum(rows, kcal), editorSum(rows, protein),
                editorSum(rows, carbs), editorSum(rows, fat));
        final i = rnd.nextInt(4);
        final field = LinkField.values[i];
        // Calories: mostly whole, now and then with a decimal.
        final now = i != 0
            ? rnd.nextInt(20000)
            : (rnd.nextInt(5) == 0
                ? rnd.nextInt(200000)
                : rnd.nextInt(2000) * 10);
        final typed = tenths(now);
        final why = '#$n $totals $rows ${field.name} $typed';
        // A total the items lack is shared between them first: pinned by
        // its own tests ('a total the items lack').
        if (lackingOf(totals, rows).isNotEmpty) continue;
        final out = typeTotal(totals, rows, field, typed);
        final after = [
          for (final row in out.rows)
            if (row.name.isNotEmpty) row
        ];
        if (now == tenthsOf(totals[field], field)) {
          expect(out.rows, rows, reason: why);
          expect(out.totals, totals, reason: why);
          continue;
        }
        final was = sumOf(items, field);
        if (i == 0) {
          kcalCases++;
          // The items add up to the typed total (rounded when it has
          // decimals); they stay when they already add up to it.
          expect(sumOf(after, kcal), now == was ? was : half(now, 10) * 10,
              reason: why);
          if (now == was) expect(out.rows, rows, reason: why);
          for (var k = 0; k < items.length; k++) {
            final item = tenthsOf(items[k].calories, kcal);
            if (was > 0 && now != was) {
              // Whole, and next to its exact share.
              final exact = item * half(now, 10) / was;
              expect(tenthsOf(after[k].calories, kcal) / 10,
                  inInclusiveRange(exact.floor(), exact.ceil()),
                  reason: why);
              for (final m in macros) {
                expect(
                    after[k][m],
                    tenths(half(tenthsOf(items[k][m], m) * now, was)
                        .clamp(0, 20000)),
                    reason: why);
              }
            } else {
              for (final m in macros) {
                expect(after[k][m], items[k][m], reason: why);
              }
            }
          }
        } else {
          macroCases++;
          final perGram = i == 3 ? 9 : 4;
          // The items add up to exactly the typed grams.
          expect(sumOf(after, field), now, reason: why);
          var clamped = false;
          var exactKcal = 0; // tenths
          for (var k = 0; k < items.length; k++) {
            final change = tenthsOf(after[k][field], field) -
                tenthsOf(items[k][field], field);
            final exact = tenthsOf(items[k].calories, kcal) + change * perGram;
            if (exact < 0 || exact > 200000) clamped = true;
            exactKcal += exact;
            final written = tenthsOf(after[k].calories, kcal);
            if (change == 0) {
              expect(after[k], items[k], reason: why);
            } else {
              // Whole, and next to what its own change gives.
              final bounded = exact.clamp(0, 200000);
              expect(written % 10, 0, reason: why);
              final below = bounded ~/ 10 * 10;
              final above = (bounded + 9) ~/ 10 * 10;
              expect(written, inInclusiveRange(below, above), reason: why);
            }
            for (final m in macros) {
              if (m != field) expect(after[k][m], items[k][m], reason: why);
            }
          }
          if (!clamped) {
            // Whole kcal that add up to the rounded sum.
            expect(sumOf(after, kcal), half(exactKcal, 10) * 10, reason: why);
          }
        }
        // The other totals are the items' sums (or their own text when
        // the value is the same).
        for (final f in LinkField.values) {
          if (f == field) continue;
          expect(read(out.totals[f], f), read(editorSum(out.rows, f), f),
              reason: why);
        }
      }
      // Both kinds of edit were tried many times.
      expect(kcalCases, greaterThan(500));
      expect(macroCases, greaterThan(1500));
    });

    test('a total the items lack: the shares add up to it, in proportion to '
        'the calories; a total edit then loses none of it', () {
      final rnd = Random(1205);
      var lackingCases = 0;
      var kcalLacking = 0;
      for (var n = 0; n < 3000; n++) {
        final count = 1 + rnd.nextInt(4);
        // For each field the items hold none (blank or 0), or some.
        final none = [for (final _ in LinkField.values) rnd.nextBool()];
        String held(int f) {
          if (none[f]) return rnd.nextBool() ? '' : '0';
          final some = rnd.nextInt(4) == 0 ? 0 : 1 + rnd.nextInt(800);
          return f == 0 ? '$some' : tenths(some);
        }

        final rows = [
          for (var i = 0; i < count; i++)
            r('Food $i', held(0), held(1), held(2), held(3)),
        ];
        // Over 0 where the items hold none, now and then 0 or blank; the
        // items' sum elsewhere.
        String total(int f) {
          final field = LinkField.values[f];
          if (!none[f]) return editorSum(rows, field);
          if (rnd.nextInt(5) == 0) return rnd.nextBool() ? '' : '0';
          final some = 1 + rnd.nextInt(1500);
          return f == 0 ? '$some' : tenths(some);
        }

        final totals = g(total(0), total(1), total(2), total(3));
        final i = rnd.nextInt(4);
        final field = LinkField.values[i];
        final typed =
            i == 0 ? '${rnd.nextInt(3000)}' : tenths(rnd.nextInt(3000));
        final why = '#$n $totals $rows ${field.name} "$typed"';
        final lacking = lackingOf(totals, rows);
        if (lacking.isNotEmpty) lackingCases++;
        if (lacking.contains(kcal)) kcalLacking++;

        // The shares alone.
        final shared = shareLackingTotals(totals: totals, rows: rows);
        // The calories the items lack go by what each item's protein,
        // carbs and fat are worth (tenths of a kcal), in equal parts when
        // none has any.
        final energy = [
          for (final row in rows)
            4 * tenthsOf(row.protein, protein) +
                4 * tenthsOf(row.carbs, carbs) +
                9 * tenthsOf(row.fat, fat)
        ];
        final energySum = energy.fold<int>(0, (a, b) => a + b);
        // What each item's calories weigh in a macro's shares: its own, or
        // its share of the calories the items lacked.
        final weights = [
          for (var k = 0; k < count; k++)
            lacking.contains(kcal)
                ? (energySum == 0 ? 1 : energy[k])
                : tenthsOf(shared[k].calories, kcal)
        ];
        final weightSum = weights.fold<int>(0, (a, b) => a + b);
        for (final f in LinkField.values) {
          if (!lacking.contains(f)) {
            expect(shared.map((row) => row[f]), rows.map((row) => row[f]),
                reason: why);
            continue;
          }
          final want = tenthsOf(totals[f], f);
          expect(shared.fold<int>(0, (a, row) => a + tenthsOf(row[f], f)),
              want,
              reason: '$why: ${f.name} adds up to its total');
          for (var k = 0; k < count; k++) {
            final exact = f == kcal
                ? (energySum == 0 ? want / count : want * energy[k] / energySum)
                : (weightSum == 0
                    ? want / count
                    : want * weights[k] / weightSum);
            final unit = f == kcal ? 10 : 1;
            final got = tenthsOf(shared[k][f], f);
            expect(
                got,
                inInclusiveRange((exact / unit).floor() * unit,
                    (exact / unit).ceil() * unit),
                reason: '$why: ${f.name} of item $k');
            if (got != tenthsOf(rows[k][f], f)) {
              expectWritten(shared[k][f], f, why);
            } else {
              expect(shared[k][f], rows[k][f], reason: why);
            }
          }
        }

        // A total edit from there.
        final out = typeTotal(totals, rows, field, typed);
        final now = tenthsOf(typed, field);
        if (isNumber(totals[field], field) &&
            now == tenthsOf(totals[field], field)) {
          // The total's own value typed back: everything as it was.
          expect(out.rows, rows, reason: why);
          expect(out.totals, totals, reason: why);
          continue;
        }
        int sum(LinkField f) =>
            out.rows.fold<int>(0, (a, row) => a + tenthsOf(row[f], f));
        int sharedSum(LinkField f) =>
            shared.fold<int>(0, (a, row) => a + tenthsOf(row[f], f));
        // What was typed is what the items add up to.
        expect(sum(field), field == kcal ? half(now, 10) * 10 : now,
            reason: '$why: the typed total');
        for (final f in lacking) {
          if (f == field) continue;
          final want = tenthsOf(totals[f], f);
          if (field == kcal) {
            // Scaled with the calories, and still adding up to it.
            final base = sharedSum(kcal);
            final expected = base == 0 ? want : half(want * now, base);
            if (out.rows.any((row) => tenthsOf(row[f], f) >= 20000)) continue;
            expect(sum(f), expected, reason: '$why: ${f.name} scaled');
          } else if (f != kcal) {
            // Another macro's edit leaves its shares as they are.
            expect(sum(f), want, reason: '$why: ${f.name} kept');
          } else {
            // The calories shared, moved by the typed macro's change.
            final change = now - sharedSum(field);
            if (change < 0) continue;
            final perGram = field == fat ? 9 : 4;
            expect(sum(kcal), half(want + change * perGram, 10) * 10,
                reason: '$why: the calories moved');
          }
        }
        // The other totals show the items' sums.
        for (final f in LinkField.values) {
          if (f == field) continue;
          expect(read(out.totals[f], f) ?? 0, read(editorSum(out.rows, f), f),
              reason: '$why: the total ${f.name}');
        }
      }
      printOnFailure('lacking $lackingCases, calories lacking $kcalLacking');
      expect(lackingCases, greaterThan(1500));
      expect(kcalLacking, greaterThan(500));
    });

    test('an item\'s keystroke over a meal: never throws; the other rows '
        'take their shares; the row links from its share; its old text typed '
        'back gives every row as given; a total the items lacked is still '
        'their sum', () {
      final rnd = Random(1206);
      LinkFlags withFlag(LinkFlags f, LinkField field, LinkFlag flag) =>
          LinkFlags(
            calories: field == kcal ? flag : f.calories,
            protein: field == protein ? flag : f.protein,
            carbs: field == carbs ? flag : f.carbs,
            fat: field == fat ? flag : f.fat,
          );
      var lackingCases = 0;
      var keptChecks = 0;
      var takenCases = 0;
      for (var n = 0; n < 3000; n++) {
        final count = 1 + rnd.nextInt(4);
        // For each field the items hold none (blank or 0), or some; now
        // and then a messy text.
        final none = [for (final _ in LinkField.values) rnd.nextBool()];
        String held(int f) {
          if (rnd.nextInt(12) == 0) return messy[rnd.nextInt(messy.length)];
          if (none[f]) return rnd.nextBool() ? '' : '0';
          final some = rnd.nextInt(4) == 0 ? 0 : 1 + rnd.nextInt(800);
          return f == 0 ? '$some' : tenths(some);
        }

        final rows = [
          for (var i = 0; i < count; i++)
            rnd.nextInt(8) == 0
                ? r('', '', '', '', '')
                : r('Food $i', held(0), held(1), held(2), held(3)),
        ];
        String total(int f) {
          final field = LinkField.values[f];
          if (rnd.nextInt(10) == 0) return pick(rnd);
          if (!none[f]) return editorSum(rows, field);
          final some = 1 + rnd.nextInt(1500);
          return f == 0 ? '$some' : tenths(some);
        }

        final totals = g(total(0), total(1), total(2), total(3));
        final flags = flagsOf(rnd);
        final rowFlags = [for (final _ in rows) flagsOf(rnd)];
        final row = rnd.nextInt(count);
        final field = LinkField.values[rnd.nextInt(4)];
        final typed = rnd.nextInt(5) == 0 ? rows[row][field] : pick(rnd);
        final why = '#$n $totals $rows row $row ${field.name} "$typed"';
        final out = linkItem(
            totals: totals,
            flags: flags,
            rows: rows,
            rowFlags: rowFlags,
            row: row,
            field: field,
            typed: typed);
        expect(out.rows.length, count, reason: why);
        expect(out.rowFlags.length, count, reason: why);
        expect(out.rows[row][field], typed, reason: why);
        expect(out.rows[row].name, rows[row].name, reason: why);
        final lacking = lackingOf(totals, rows);
        if (lacking.isNotEmpty) lackingCases++;

        if (typed == rows[row][field]) {
          // Typed back: every row as given; the row's flags as a group's.
          expect(out.rows, rows, reason: why);
          for (var i = 0; i < count; i++) {
            if (i == row) continue;
            expect(out.rowFlags[i], rowFlags[i], reason: why);
          }
          expect(
              out.rowFlags[row],
              linkGroup(
                      base: rows[row].numbers,
                      flags: rowFlags[row],
                      field: field,
                      typed: typed)
                  .flags,
              reason: why);
          continue;
        }
        // No item yet, under totals typed by hand, one a number other than
        // 0: the row typed into takes them first, all four texts (one the
        // form cannot read as it is) and flags, its own field's included.
        final byHand =
            LinkField.values.any((f) => flags[f] == LinkFlag.typed) &&
                LinkField.values.any((f) => (read(totals[f], f) ?? 0) != 0);
        expect(totalsTypedByHand(totals, flags), byHand, reason: why);
        final takes = rows.every((row) => row.isBlank) && byHand;
        if (takes) takenCases++;
        final given = takes
            ? (List.of(rows)
              ..[row] = r(rows[row].name, totals.calories, totals.protein,
                  totals.carbs, totals.fat))
            : rows;
        final givenFlags = takes ? (List.of(rowFlags)..[row] = flags) : rowFlags;
        final shared = shareLacking(
            totals: totals, flags: flags, rows: given, rowFlags: givenFlags);
        expect(shared.rows, shareLackingTotals(totals: totals, rows: given),
            reason: why);
        for (var i = 0; i < count; i++) {
          if (i == row) continue;
          expect(out.rows[i], shared.rows[i], reason: why);
          expect(out.rowFlags[i], shared.rowFlags[i], reason: why);
        }
        // The row links from its share, the field being typed from what it
        // held: its own text and flag, or the total's it took.
        final from = shared.rows[row].numbers;
        final ownText = takes ? totals[field] : rows[row][field];
        final ownFlag = takes ? flags[field] : rowFlags[row][field];
        final group = linkGroup(
            base: (
              calories: field == kcal ? ownText : from.calories,
              protein: field == protein ? ownText : from.protein,
              carbs: field == carbs ? ownText : from.carbs,
              fat: field == fat ? ownText : from.fat,
            ),
            flags: withFlag(shared.rowFlags[row], field, ownFlag),
            field: field,
            typed: typed);
        expect(out.rows[row].numbers, group.texts, reason: why);
        expect(out.rowFlags[row], group.flags, reason: why);
        // A total the items lacked, in a field the row did not move: still
        // the items' sum (one written as a link writes, whole kcal or
        // tenths; with more decimals it is rounded once). With no item
        // there is nothing to share it into: totals typed over blank rows
        // are hand entry, and a row typed into becomes the meal's numbers.
        if (rows.every((row) => row.isBlank)) continue;
        for (final f in lacking) {
          if (f == field || out.rows[row][f] != shared.rows[row][f]) continue;
          if (rows.any((row) => isInvalid(row[f], f))) continue;
          final scale = f == kcal ? 1 : 10;
          final units = read(totals[f], f)! * scale;
          if ((units - units.round()).abs() > 1e-6) continue;
          keptChecks++;
          expect(read(editorSum(out.rows, f), f), units.round() / scale,
              reason: '$why: ${f.name} kept');
        }
      }
      printOnFailure(
          'lacking $lackingCases, kept $keptChecks, taken $takenCases');
      expect(lackingCases, greaterThan(1000));
      expect(keptChecks, greaterThan(1000));
      expect(takenCases, greaterThan(5));
    });

    test('no item yet, totals typed by hand: a number typed into a blank row '
        'before its name, into the row named first, or into the matching '
        'total gives the same four numbers and flags', () {
      final rnd = Random(1208);
      var checked = 0;
      var unreadable = 0;
      for (var n = 0; n < 4000; n++) {
        String total(int f) => switch (rnd.nextInt(6)) {
              0 => '',
              1 => pick(rnd),
              _ => f == 0 ? '${rnd.nextInt(3000)}' : tenths(rnd.nextInt(3000)),
            };
        final totals = g(total(0), total(1), total(2), total(3));
        final flags = flagsOf(rnd);
        // Only totals typed by hand go into a row: the rest is pinned above.
        if (!totalsTypedByHand(totals, flags)) continue;
        final count = 1 + rnd.nextInt(3);
        final blank = [for (var i = 0; i < count; i++) r('', '', '', '', '')];
        final row = rnd.nextInt(count);
        final field = LinkField.values[rnd.nextInt(4)];
        final typed = pick(rnd);
        // The blank field's own text: typed back, the row blank again.
        if (typed.isEmpty) continue;
        final why = '#$n $totals $flags row $row ${field.name} "$typed"';
        final first = linkItem(
            totals: totals,
            flags: flags,
            rows: blank,
            rowFlags: startOf(blank),
            row: row,
            field: field,
            typed: typed);
        // Named first, the row holds the four totals and their flags (the
        // editor's name rule).
        final named = List.of(blank)
          ..[row] = r('Bar', totals.calories, totals.protein, totals.carbs,
              totals.fat);
        final namedFirst = linkItem(
            totals: totals,
            flags: flags,
            rows: named,
            rowFlags: [
              for (var i = 0; i < count; i++) i == row ? flags : allEmpty
            ],
            row: row,
            field: field,
            typed: typed);
        // Typed into the total, over rows that are all blank.
        final viaTotal = linkTotals(
            totals: totals,
            rows: blank,
            flags: flags,
            rowFlags: startOf(blank),
            field: field,
            typed: typed);
        expect(viaTotal.rows, blank, reason: why);
        expect(first.rows[row].numbers, viaTotal.totals, reason: why);
        expect(namedFirst.rows[row].numbers, viaTotal.totals, reason: why);
        expect(first.rowFlags[row], viaTotal.flags, reason: why);
        expect(namedFirst.rowFlags[row], viaTotal.flags, reason: why);
        expect(first.rows[row].name, '', reason: why);
        for (var i = 0; i < count; i++) {
          if (i == row) continue;
          expect(first.rows[i], blank[i], reason: why);
          expect(namedFirst.rows[i], blank[i], reason: why);
          expect(first.rowFlags[i], allEmpty, reason: why);
        }
        checked++;
        if (LinkField.values.any((f) => isInvalid(totals[f], f))) unreadable++;
      }
      printOnFailure('checked $checked, a total unreadable $unreadable');
      expect(checked, greaterThan(1500));
      expect(unreadable, greaterThan(100));
    });

    test('a row that came with the meal is an item, blank or not: every rule '
        'gives what it gives with a name in that row', () {
      final rnd = Random(1209);
      var blankLoaded = 0; // a blank row that came with the meal
      List<GroupTexts> numbers(List<RowTexts> rows) =>
          [for (final row in rows) row.numbers];
      List<String> names(List<RowTexts> rows) =>
          [for (final row in rows) row.name];
      for (var n = 0; n < 3000; n++) {
        final count = 1 + rnd.nextInt(4);
        final rows = [
          for (var i = 0; i < count; i++)
            rnd.nextInt(3) == 0
                ? r(rnd.nextBool() ? '' : ' ', '', '', '', '')
                : r(rnd.nextBool() ? 'Food $i' : '', pick(rnd), pick(rnd),
                    pick(rnd), pick(rnd)),
        ];
        final loaded = {
          for (var i = 0; i < count; i++)
            if (rnd.nextBool()) i
        };
        // The same rows, each blank one that came with the meal named.
        final named = [
          for (var i = 0; i < count; i++)
            loaded.contains(i) && rows[i].isBlank
                ? r('Named', '', '', '', '')
                : rows[i],
        ];
        blankLoaded += [
          for (var i = 0; i < count; i++)
            if (loaded.contains(i) && rows[i].isBlank) i
        ].length;
        final totals = g(pick(rnd), pick(rnd), pick(rnd), pick(rnd));
        final flags = flagsOf(rnd);
        final rowFlags = [for (final _ in rows) flagsOf(rnd)];
        final field = LinkField.values[rnd.nextInt(4)];
        final typed = rnd.nextInt(6) == 0 ? '' : pick(rnd);
        final row = rnd.nextInt(count);
        final why = '#$n $totals $rows $loaded $flags $rowFlags '
            'row $row ${field.name} "$typed"';

        final total = linkTotals(
            totals: totals,
            rows: rows,
            flags: flags,
            rowFlags: rowFlags,
            field: field,
            typed: typed,
            loaded: loaded);
        final totalNamed = linkTotals(
            totals: totals,
            rows: named,
            flags: flags,
            rowFlags: rowFlags,
            field: field,
            typed: typed);
        expect(total.totals, totalNamed.totals, reason: why);
        expect(numbers(total.rows), numbers(totalNamed.rows), reason: why);
        expect(names(total.rows), names(rows), reason: why);
        expect(total.flags, totalNamed.flags, reason: why);
        expect(total.rowFlags, totalNamed.rowFlags, reason: why);

        final item = linkItem(
            totals: totals,
            flags: flags,
            rows: rows,
            rowFlags: rowFlags,
            row: row,
            field: field,
            typed: typed,
            loaded: loaded);
        final itemNamed = linkItem(
            totals: totals,
            flags: flags,
            rows: named,
            rowFlags: rowFlags,
            row: row,
            field: field,
            typed: typed);
        expect(numbers(item.rows), numbers(itemNamed.rows), reason: why);
        expect(names(item.rows), names(rows), reason: why);
        expect(item.rowFlags, itemNamed.rowFlags, reason: why);

        final share = shareLacking(
            totals: totals,
            flags: flags,
            rows: rows,
            rowFlags: rowFlags,
            loaded: loaded);
        final shareNamed = shareLacking(
            totals: totals, flags: flags, rows: named, rowFlags: rowFlags);
        expect(numbers(share.rows), numbers(shareNamed.rows), reason: why);
        expect(names(share.rows), names(rows), reason: why);
        expect(share.rowFlags, shareNamed.rowFlags, reason: why);
        expect(
            numbers(shareLackingTotals(
                totals: totals, rows: rows, loaded: loaded)),
            numbers(share.rows),
            reason: why);
      }
      printOnFailure('blank rows that came with the meal: $blankLoaded');
      expect(blankLoaded, greaterThan(1000));
    });

    test('very long texts and very many rows', () {
      final long = '9' * 5000;
      final tiny = '0.${'0' * 300}1';
      for (final text in [long, tiny, '1e-300', '${'1' * 400}.5', '0' * 4000]) {
        for (final field in LinkField.values) {
          type(g(text, text, text, text), field, '50');
          type(g('500', '40', '50', '10'), field, text);
          typeTotal(g(text, '1', '2', '3'), [r('A', text, text, text, text)],
              field, '50');
          typeTotal(mealTotals, mealRows, field, text);
        }
        LinkFlags.fromTexts(g(text, text, text, text));
      }
      // A number too small to matter still shares exactly.
      final dust = typeTotal(g('0', '0', '0', '0'),
          [r('A', '1e-300', '0', '0', '0'), r('B', '3e-300', '0', '0', '0')],
          kcal, '100');
      expect([for (final row in dust.rows) row.calories], ['25', '75']);
      final many = [
        for (var i = 0; i < 1000; i++)
          r('Item $i', '${i % 50}', '1.5', '2', '0.3'),
      ];
      final out = typeTotal(g('1', '2', '3', '4'), many, kcal, '19999');
      expect(
          [for (final row in out.rows) int.parse(row.calories)]
              .reduce((a, b) => a + b),
          19999);
    });
  });
}

// Edit meal's linked numbers (owner request 2026-12-04): editing calories
// scales protein, carbs and fat; editing one of them moves the calories by
// 4 / 4 / 9 kcal per gram; a total edit over items rewrites the items so
// their sums equal what was typed. Pure rules, no widgets: every case here
// is a baseline (the texts when the edit began), the field typed and its
// text now.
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

/// One keystroke in a total of a meal with [rows].
TotalsLink typeTotal(GroupTexts totals, List<RowTexts> rows, LinkField field,
        String typed,
        {LinkFlags flags = LinkFlags.linked}) =>
    linkTotals(
        totals: totals, rows: rows, flags: flags, field: field, typed: typed);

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

    test('a blank, invalid, negative or over-bound typed value puts the '
        'calories back at their baseline text; the other two never change',
        () {
      for (final typed in [
        '',
        '  ',
        'abc',
        '-5',
        '2001',
        '1,200',
        '..',
        'NaN',
      ]) {
        expect(type(base, protein, typed), g('500', typed, '50', '10'),
            reason: 'typed "$typed"');
        expect(type(base, fat, typed), g('500', '40', '50', typed),
            reason: 'typed "$typed"');
      }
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

    test('a typed field whose baseline text is invalid moves nothing: there '
        'is no number to measure the change from', () {
      expect(type(g('500', '5o', '50', '10'), protein, '50'),
          g('500', '50', '50', '10'));
      expect(type(g('500', '40', '50', '3000'), fat, '30'),
          g('500', '40', '50', '30'));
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
    const allEmpty = LinkFlags(
      calories: LinkFlag.empty,
      protein: LinkFlag.empty,
      carbs: LinkFlag.empty,
      fat: LinkFlag.empty,
    );
    const allTyped = LinkFlags(
      calories: LinkFlag.typed,
      protein: LinkFlag.typed,
      carbs: LinkFlag.typed,
      fat: LinkFlag.typed,
    );
    const caloriesOnly = LinkFlags(
      protein: LinkFlag.empty,
      carbs: LinkFlag.empty,
      fat: LinkFlag.empty,
    );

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

    test('calories that started empty and hold a number now (a total edit '
        'shared it out, or macros typed first filled it) move with every '
        'macro', () {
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

    test('nothing to scale from (R3c): typed kcal is shared equally and the '
        'grams stay', () {
      final rows = [
        r('Soup', '0', '10', '20', '5'),
        r('Tea', '', '0', '0', '0'),
        r('', '', '', '', ''),
        r('Bread', '0.0', '', '', ''),
      ];
      final out = typeTotal(g('0', '10', '20', '5'), rows, kcal, '100');
      expect(out.rows, [
        r('Soup', '34', '10', '20', '5'),
        r('Tea', '33', '0', '0', '0'),
        r('', '', '', '', ''),
        r('Bread', '33', '', '', ''),
      ]);
      expect(out.totals, g('100', '10', '20', '5'));
      // A row whose kcal is not a number takes no share.
      final odd = typeTotal(
          g('0', '', '', ''),
          [r('Soup', '', '', '', ''), r('Bread', 'abc', '', '', '')],
          kcal,
          '100');
      expect(odd.rows,
          [r('Soup', '100', '', '', ''), r('Bread', 'abc', '', '', '')]);
      // No row can take it: nothing changes.
      final none = typeTotal(
          g('', '', '', ''), [r('Bread', 'abc', '', '', '')], kcal, '100');
      expect(none.rows, [r('Bread', 'abc', '', '', '')]);
      expect(none.totals, g('100', '', '', ''));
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

    test('a total edit ignores the empty-field flags, the totals\' too', () {
      const typedByHand = LinkFlags(
        calories: LinkFlag.typed,
        protein: LinkFlag.typed,
        carbs: LinkFlag.typed,
        fat: LinkFlag.typed,
      );
      final out = typeTotal(mealTotals, mealRows, protein, '60',
          flags: typedByHand);
      expect(out.totals, g('522', '60', '51', '5'));
      expect(out.flags, typedByHand);
      final cleared =
          typeTotal(mealTotals, mealRows, protein, '', flags: typedByHand);
      expect(cleared.flags.protein, LinkFlag.empty);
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
          expect(isNumber(typed, field), isTrue, reason: why);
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
            expect(isInvalid(base[field], field), isFalse, reason: why);
          }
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
      printOnFailure('scaled $scaled, moved $moved');
      expect(scaled, greaterThan(800));
      expect(moved, greaterThan(600));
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
        }
      }
    });

    test('a total over items: never throws; names and blank rows stay; what '
        'a link writes is a number inside the bounds; the totals show the '
        'items\' sums; the baseline typed back restores every text', () {
      final rnd = Random(1204);
      var rewrote = 0; // a total edit changed an item
      var plain = 0; // no item: the totals as a plain group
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
        final why = '#$n $totals $rows ${field.name} "$typed"';

        final out = typeTotal(totals, rows, field, typed, flags: flags);
        expect(rows, before, reason: why);
        // The same answer every time.
        final again = typeTotal(totals, rows, field, typed, flags: flags);
        expect(again.totals, out.totals, reason: why);
        expect(again.rows, out.rows, reason: why);
        expect(again.flags, out.flags, reason: why);
        expect(out.totals[field], typed, reason: why);
        expect(out.rows, hasLength(rows.length), reason: why);
        expect(out.flags[field], flagAfter(flags[field], typed), reason: why);

        bool blank(RowTexts row) =>
            row.name.trim().isEmpty &&
            LinkField.values.every((f) => row[f].trim().isEmpty);
        final hasItems = rows.any((row) => !blank(row));
        var changed = false;
        for (var i = 0; i < rows.length; i++) {
          expect(out.rows[i].name, rows[i].name, reason: why);
          if (blank(rows[i])) expect(out.rows[i], rows[i], reason: why);
          for (final f in LinkField.values) {
            if (out.rows[i][f] == rows[i][f]) continue;
            changed = true;
            expectWritten(out.rows[i][f], f, why);
            expect(isInvalid(rows[i][f], f), isFalse, reason: why);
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
        final back =
            typeTotal(totals, rows, field, totals[field], flags: flags);
        expect(back.totals, totals, reason: why);
        expect(back.rows, rows, reason: why);
      }
      // Both paths were taken, many times.
      printOnFailure('rewrote $rewrote, plain $plain');
      expect(rewrote, greaterThan(900));
      expect(plain, greaterThan(300));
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

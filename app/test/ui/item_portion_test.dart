// The rules of Edit meal's Portion field (ui/item_portion.dart): the amount
// typed goes into the food's name and scales its four numbers, every
// keystroke worked out from what the form held before the first one; the
// old amount typed back gives the form back exactly; and nothing the user
// typed since is ever replaced. The field itself is tested in
// meal_editor_portion_test.dart.
import 'package:calorie_tracker/ui/item_portion.dart';
import 'package:calorie_tracker/ui/meal_edit_logic.dart';
import 'package:calorie_tracker/ui/meal_link_logic.dart';
import 'package:flutter_test/flutter_test.dart';

GroupTexts g(String calories, String protein, String carbs, String fat) =>
    (calories: calories, protein: protein, carbs: carbs, fat: fat);

/// A row that came with the meal, or that Add item made ([added]): its name,
/// then kcal, protein, carbs, fat.
FormRow row(String name, String kcal, String p, String c, String f,
    {bool added = false}) {
  final item = MealItemDraft(
      name: name,
      calories: kcal,
      protein: p,
      carbs: c,
      fat: f,
      fromAddItem: added);
  final texts = (name: name, calories: kcal, protein: p, carbs: c, fat: f);
  return (
    item: item,
    texts: texts,
    flags: LinkFlags.fromTexts(texts.numbers),
    shared: null,
  );
}

/// The form as the editor keeps it, driven one keystroke at a time.
class Form {
  Form(this.totals, this.rows);

  GroupTexts totals;
  List<FormRow> rows;
  final Map<MealItemDraft, PortionEdit> _edits = {};

  FormNumbers get now =>
      (totals: totals, flags: LinkFlags.linked, rows: List.of(rows));

  /// Each of [texts] typed into the Portion field of row [at].
  void portion(int at, List<String> texts) {
    for (final text in texts) {
      final item = rows[at].item;
      final edit =
          _edits[item] = PortionEdit.of(now, at, last: _edits[item]);
      final out = edit.typed(text);
      rows = out.rows;
      totals = out.totals ?? sums();
      edit.left = now;
    }
  }

  /// [text] typed into the kcal of row [at]; its other numbers stay.
  void kcal(int at, String text) {
    final r = rows[at];
    rows = List.of(rows)
      ..[at] = (
        item: r.item,
        texts: (
          name: r.texts.name,
          calories: text,
          protein: r.texts.protein,
          carbs: r.texts.carbs,
          fat: r.texts.fat,
        ),
        flags: r.flags,
        shared: null,
      );
    totals = sums();
  }

  /// The items' sums, as the editor's totals follow them.
  GroupTexts sums() {
    String sum(LinkField f) {
      num all = 0;
      for (final r in rows) {
        all += num.tryParse(r.texts[f]) ?? 0;
      }
      all = num.parse(all.toStringAsFixed(2));
      return all == all.roundToDouble() ? '${all.round()}' : '$all';
    }

    return g(sum(LinkField.calories), sum(LinkField.protein),
        sum(LinkField.carbs), sum(LinkField.fat));
  }

  String name(int i) => rows[i].texts.name;
  GroupTexts numbers(int i) => rows[i].texts.numbers;
}

void main() {
  // 13 kcal and 0.7 g do not come back from a rounded number; the stored
  // totals are not the items' sums.
  Form lunch() => Form(g('500', '46.5', '52', '7'), [
        row('Grilled chicken breast (~140 g)', '225', '42.3', '0', '5'),
        row('Tomato (~20 g)', '13', '0.7', '2.9', '0.1'),
        row('Steamed rice (~180 g)', '234', '4', '51', '0.5'),
      ]);

  group('the largest amount', () {
    num most(FormRow r) => largestPortion(r.item, r.texts.name,
        (r.texts.calories, r.texts.protein, r.texts.carbs, r.texts.fat));

    test('is the one no number of the food goes over its limit with', () {
      // 330 kcal a serving: 60 of them are 19,800.
      expect(most(row('Side salad', '330', '4', '12', '30')), 60);
      expect(most(row('Rice (~1 kg)', '1300', '27', '280', '3')), 7.14,
          reason: 'its carbs come to 2,000 g first');
      expect(most(row('Tea (~250 ml)', '0', '', '0', '')), maxPortion);
      expect(most(row('Feast (1 table)', '20000', '9', '9', '9')), 1,
          reason: 'never less than the food has');
    });

    test('typed over it, the row stays as it was, and goes on from there', () {
      final form = Form(g('330', '4', '12', '30'),
          [row('Side salad', '330', '4', '12', '30')]);
      form.portion(0, ['3', '35', '350']);
      expect(form.name(0), 'Side salad');
      expect(form.numbers(0), g('330', '4', '12', '30'));
      expect(form.totals.calories, '330');
      form.portion(0, ['60']);
      expect(form.numbers(0).calories, '19800');
    });
  });

  group('typing an amount', () {
    test('writes it into the name and scales the row; the totals follow; the '
        'other rows stay', () {
      final form = lunch();
      final before = List.of(form.rows);
      form.portion(0, ['2', '20', '200']);
      expect(form.name(0), 'Grilled chicken breast (~200 g)');
      expect(form.numbers(0), g('321', '60.4', '0', '7.1'));
      expect(form.rows.sublist(1), before.sublist(1));
      expect(form.totals, g('568', '65.1', '53.9', '7.7'));
      // The numbers are the user's now.
      expect(form.rows[0].shared, isNull);
    });

    test('each keystroke is worked out from the start: a half-typed amount '
        'leaves nothing behind', () {
      final form = lunch();
      form.portion(1, ['', '2', '', '4', '40']);
      expect(form.name(1), 'Tomato (~40 g)');
      expect(form.numbers(1), g('26', '1.4', '5.8', '0.2'));
    });

    test('the old amount typed back gives the form back, every text and the '
        'stored totals', () {
      final form = lunch();
      final before = form.now;
      form.portion(1, ['', '1', '10', '1', '', '2', '20']);
      expect(form.rows, before.rows);
      expect(form.totals, before.totals);
      // Written another way it is the same amount.
      form.portion(1, ['3', '20.0']);
      expect(form.rows, before.rows);
      form.portion(1, ['3', '020']);
      expect(form.rows, before.rows);
    });

    test('blank, 0 and what is no amount: the form as it was', () {
      for (final text in [
        '', ' ', '0', '0.0', '.', '0.004', '5..5', '-3', '1,200', 'abc', //
        '7059', '10001', '99999', '1e9',
      ]) {
        final form = lunch();
        final before = form.now;
        form.portion(2, ['200', text]);
        expect(form.rows, before.rows, reason: '"$text"');
        expect(form.totals, before.totals, reason: '"$text"');
      }
      // The largest one taken: 2,000 g of carbs.
      final form = lunch()..portion(2, ['7058']);
      expect(form.name(2), 'Steamed rice (~7058 g)');
      expect(form.numbers(2).calories, '9175');
    });

    test('a decimal comma is a decimal', () {
      final form = lunch()..portion(1, ['2,5']);
      expect(form.name(1), 'Tomato (~2.5 g)');
      expect(form.numbers(1).calories, '2');
    });

    // Where a point groups thousands, 1.200 g is 1,200 g. Read as 1.2 g, it
    // left the food next to no calories, and Save took it.
    test('1.200 is no amount of grams or millilitres, as 1,200 is none; what '
        'is counted in cups, kilos or pieces keeps its thousandths', () {
      for (final (name, amounts) in [
        ('Hot pot (~1000 g)', ['1.200', '12.000', '1,200']),
        ('Hot pot, 1000 grams', ['1.200']),
        ('Cola (~330 ml)', ['1.200']),
        ('火锅（约1000克）', ['1.200']),
        ('可乐（约330毫升）', ['1.200']),
      ]) {
        for (final text in amounts) {
          final form = Form(g('900', '40', '30', '60'),
              [row(name, '900', '40', '30', '60')]);
          final before = form.now;
          form.portion(0, ['1', text]);
          expect(form.rows, before.rows, reason: '$name: $text');
          expect(form.totals, before.totals, reason: '$name: $text');
        }
      }
      for (final (name, text, now, kcal) in [
        ('Hot pot (~1000 g)', '1200', 'Hot pot (~1200 g)', '1080'),
        ('Hot pot (~1000 g)', '0.500', 'Hot pot (~0.5 g)', '0'),
        ('Milk (2 cups)', '1.125', 'Milk (1.125 cups)', '506'),
        ('Turkey (1 kg)', '1.200', 'Turkey (1.2 kg)', '1080'),
        ('Fries (large)', '1.200', 'Fries (large) (1.2 servings)', '1080'),
      ]) {
        final form = Form(g('900', '40', '30', '60'),
            [row(name, '900', '40', '30', '60')])
          ..portion(0, [text]);
        expect((form.name(0), form.numbers(0).calories), (now, kcal));
      }
    });

    test('a name with no amount is one serving', () {
      final form = Form(g('300', '4', '40', '15'), [
        row('Fries (large)', '300', '4', '40', '15'),
      ]);
      final before = form.now;
      form.portion(0, ['0', '0.', '0.5']);
      expect(form.name(0), 'Fries (large) (0.5 serving)');
      expect(form.numbers(0), g('150', '2', '20', '7.5'));
      form.portion(0, ['1']);
      expect(form.rows, before.rows);
    });

    test('a row with no numbers: only the name changes, and stored totals '
        'that are not the sums stay', () {
      final form = Form(g('500', '20', '30', '10'), [
        row('Soup (1 bowl)', '', '', '', ''),
        row('Bread', '480', '18', '30', '10'),
      ]);
      form.portion(0, ['2']);
      expect(form.name(0), 'Soup (2 bowls)');
      expect(form.numbers(0), g('', '', '', ''));
      expect(form.totals, g('500', '20', '30', '10'));
    });
  });

  group('totals the items lack', () {
    // Calories only in the items; protein, carbs and fat in the totals.
    Form stored() => Form(g('400', '30', '40', '8'), [
          row('Chicken (~100 g)', '300', '', '', ''),
          row('Rice (~100 g)', '100', '', '', ''),
        ]);

    test('are shared between the items first, so none is lost', () {
      final form = stored();
      form.portion(0, ['200']);
      // The chicken's three quarters of each, twice.
      expect(form.numbers(0), g('600', '45', '60', '12'));
      expect(form.numbers(1), g('100', '7.5', '10', '2'));
      expect(form.totals, g('700', '52.5', '70', '14'));
      // The rice changed by its share alone: the editor's number, not the
      // user's.
      expect(form.rows[1].shared, ('100', '7.5', '10', '2'));
      expect(form.rows[0].shared, isNull);
    });

    test('go to no row Add item made that is still blank', () {
      final form = Form(g('400', '30', '40', '8'), [
        row('Chicken (~100 g)', '', '', '', ''),
        row('', '', '', '', '', added: true),
      ]);
      form.portion(0, ['200']);
      expect(form.numbers(0), g('800', '60', '80', '16'));
      expect(form.numbers(1), g('', '', '', ''));
    });

    test('a share makes no number of the user\'s the editor\'s', () {
      final form = stored()..kcal(1, '150');
      form.totals = g('450', '30', '40', '8');
      form.portion(0, ['200']);
      expect(form.numbers(1), g('150', '10', '13.3', '2.7'));
      expect(form.rows[1].shared, isNull);
    });

    test('are the meal\'s again with the old amount typed back', () {
      final form = stored();
      final before = form.now;
      form.portion(0, ['200', '100']);
      expect(form.rows, before.rows);
      expect(form.totals, before.totals);
    });

    test('stay as they are when only the name changes', () {
      final form = Form(g('400', '30', '40', '8'), [
        row('Tea (1 cup)', '0', '', '', ''),
        row('Rice (~100 g)', '400', '', '', ''),
      ]);
      form.portion(0, ['2']);
      expect(form.name(0), 'Tea (2 cups)');
      expect(form.numbers(1), g('400', '', '', ''));
      expect(form.totals, g('400', '30', '40', '8'));
    });
  });

  group('a later edit of the same field', () {
    test('goes on from the start while nothing else changed: a mistyped '
        'amount put right gives the first numbers', () {
      final form = lunch();
      final before = form.now;
      form.portion(0, ['1']); // left there: 2 kcal
      expect(form.numbers(0).calories, '2');
      form.portion(0, ['14', '140']);
      expect(form.rows, before.rows);
      expect(form.totals, before.totals);
    });

    test('starts the row where it started, though another row changed', () {
      final form = lunch();
      final chicken = form.rows[0];
      form
        ..portion(0, ['1'])
        ..portion(2, ['360'])
        ..portion(0, ['140']);
      expect(form.rows[0], chicken);
      expect(form.numbers(2), g('468', '8', '102', '1'));
      expect(form.totals, form.sums());
      // And the other row in its turn.
      form.portion(2, ['180']);
      expect(form.numbers(2), g('234', '4', '51', '0.5'));
      expect(form.totals, form.sums());
    });

    test('starts from its share of the totals the items lacked', () {
      final form = Form(g('400', '30', '40', '8'), [
        row('Chicken (~100 g)', '300', '', '', ''),
        row('Rice (~100 g)', '100', '', '', ''),
      ]);
      form
        ..portion(0, ['200'])
        ..kcal(1, '90')
        ..portion(0, ['100']);
      // The share stays: the rice holds the rest of the meal's protein.
      expect(form.numbers(0), g('300', '22.5', '30', '6'));
      expect(form.totals, form.sums());
      expect(form.rows[0].shared, ('300', '22.5', '30', '6'));
    });

    test('never brings back a number the user typed over', () {
      final form = lunch();
      form
        ..portion(0, ['70'])
        ..kcal(0, '300')
        ..portion(0, ['140']);
      expect(form.name(0), 'Grilled chicken breast (~140 g)');
      expect(form.numbers(0).calories, '600');
    });

    test('goes on when a row was added or removed', () {
      final form = lunch();
      final chicken = form.rows[0];
      form.portion(0, ['1']);
      form.rows = [...form.rows, row('', '', '', '', '')];
      form.portion(0, ['14']);
      form.rows = [form.rows[0], form.rows[2], form.rows[3]];
      form.totals = form.sums();
      form.portion(0, ['140']);
      expect(form.rows[0], chicken);
      expect(form.totals, form.sums());
      // And when it moved up a place.
      final rice = form.rows[1];
      form.portion(1, ['18']);
      form.rows = form.rows.sublist(1);
      form.totals = form.sums();
      form.portion(0, ['180']);
      expect(form.rows[0], rice);
    });
  });

  test('what the field shows: the amount the name states, nothing with no '
      'name', () {
    expect(portionText('Grilled chicken breast (~140 g)'), '140');
    expect(portionText('Oatmeal (1,200 g)'), '1200');
    expect(portionText('Milk (1/3 cup)'), '0.33');
    expect(portionText('Fries (large)'), '1');
    expect(portionText('白米饭（一碗）'), '1');
    expect(portionText(''), '');
    expect(portionText('  '), '');
  });
}

// A food of Edit meal given another name (ui/item_rename.dart): whose
// numbers its row still shows, what Estimate again sends for it, and what
// the answer changes. The row itself is tested in
// meal_editor_rename_test.dart.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/ui/item_rename.dart';
import 'package:calorie_tracker/ui/meal_edit_logic.dart';
import 'package:calorie_tracker/ui/meal_link_logic.dart' show RowTexts;
import 'package:flutter_test/flutter_test.dart';

const _chicken = 'Grilled chicken breast (~140 g)';

/// A row that came with the meal.
MealItemDraft _stored(String name,
        [num? kcal = 230, num? p = 43, num? c = 0, num? f = 5]) =>
    MealItemDraft.fromMap({
      'name': name,
      'estimated_calories': kcal,
      'protein_g': p,
      'carbs_g': c,
      'fat_g': f,
    });

/// [item] as its row reads with [name] typed over its name.
RowTexts _reads(MealItemDraft item, String name) => (
      name: name,
      calories: item.calories,
      protein: item.protein,
      carbs: item.carbs,
      fat: item.fat,
    );

/// Whose numbers a row stored as [was] shows, once it reads [typed].
String? _old(String was, String typed) {
  final item = _stored(was);
  return oldFoodOf(item, _reads(item, typed));
}

/// A stored meal of [names], each food with 230 kcal, 43 / 0 / 5 g.
MealDraft _meal(List<String> names) => MealDraft.fromMeal(Meal(
      id: 1,
      date: '2026-12-04',
      time: '10:04 AM',
      timestamp: '2026-12-04T10:04:00.000',
      source: MealSource.appPhoto,
      analysis: {
        'is_food': true,
        'meal_description': 'Lunch',
        'total_calories': 230 * names.length,
        'total_protein_g': 43 * names.length,
        'total_carbs_g': 0,
        'total_fat_g': 5 * names.length,
        'food_items': [
          for (final name in names)
            {
              'name': name,
              'estimated_calories': 230,
              'protein_g': 43,
              'carbs_g': 0,
              'fat_g': 5,
            },
        ],
      },
    ));

/// [_meal] once the user said they ate half of it.
MealDraft _halfEaten(List<String> names) => MealDraft.fromMeal(Meal(
      id: 1,
      date: '2026-12-04',
      time: '10:04 AM',
      timestamp: '2026-12-04T10:04:00.000',
      source: MealSource.appPhoto,
      analysis:
          withEatenShare(_meal(names).base, 0.5, atIso: '2026-12-04T11:00:00Z'),
    ));

/// The first food of [_meal] renamed to [typed].
RenamedFood _renamed(String typed, {String was = _chicken}) =>
    RenamedFood.of(_meal([was, 'Steamed rice (~180 g)'])..items[0].name = typed,
        0)!;

MealCorrectionItem _food(String name,
        [num kcal = 470, num p = 26, num c = 0, num f = 40]) =>
    MealCorrectionItem(
        name: name, calories: kcal, protein: p, carbs: c, fat: f);

MealCorrectionProposal _changed(MealCorrectionItem food) =>
    MealCorrectionProposal(changed: {0: food}, reason: 'It was duck.');

void main() {
  group('another food\'s name: the numbers are still the old food\'s', () {
    for (final (was, typed) in const [
      (_chicken, 'Roast duck (~140 g)'),
      (_chicken, 'Roast duck'),
      (_chicken, 'Grilled chicken thigh (~140 g)'),
      (_chicken, 'Grilled chicken breast with skin (~140 g)'),
      ('Steamed rice (~180 g)', 'Fried rice (~180 g)'),
      ('Coke 330ml', 'Pepsi 330ml'),
      // One letter off, in a word too short to call it a typo.
      ('Beef (~100 g)', 'Beet (~100 g)'),
      ('Oat milk (~240 ml)', 'Goat milk (~240 ml)'),
      ('Ham sandwich (~180 g)', 'Jam sandwich (~180 g)'),
      // Two letters off.
      ('Lemon (~60 g)', 'Melon (~60 g)'),
      // A digit is no letter.
      ('Yogurt, 2% (~150 g)', 'Yogurt, 5% (~150 g)'),
      ('Борщ (~300 g)', 'Плов (~300 g)'),
      ('米饭（约200克）', '炒饭（约200克）'),
      // One character is another food, however long the name.
      ('鸡胸肉（约140克）', '鸭胸肉（约140克）'),
      ('香煎去皮鸡胸肉（约140克）', '香煎去皮鸭胸肉（约140克）'),
      ('烤鸡胸肉（约140克）', '烤鸭'),
      // The same words in another order, or without the small word between.
      ('Milk chocolate (~40 g)', 'Chocolate milk (~240 ml)'),
      ('Egg noodles (~200 g)', 'Noodles with egg (~200 g)'),
      ('Rice with milk (~200 g)', 'Rice milk (~200 ml)'),
      ('Fish in sauce (~150 g)', 'Fish sauce (~15 ml)'),
      ('粉蒸肉（约150克）', '蒸肉粉（约150克）'),
      ('牛肉汤面（约400克）', '牛肉面汤（约400克）'),
      // What the bracket says beside the amount.
      ('Bubble tea (500 ml, full sugar)', 'Bubble tea (500 ml, no sugar)'),
      ('Bubble tea (500 ml)', 'Bubble tea (500 ml, no sugar)'),
      ('Latte (16 oz, whole milk)', 'Latte (16 oz, skim milk)'),
      ('Yogurt (0% fat)', 'Yogurt (10% fat)'),
      ('奶茶（约500毫升，全糖）', '奶茶（约500毫升，无糖）'),
      ('牛奶（全脂，250毫升）', '牛奶（脱脂，250毫升）'),
    ]) {
      test('"$was" to "$typed"', () => expect(_old(was, typed), was));
    }
  });

  group('the same food: nothing to say', () {
    for (final (was, typed) in const [
      (_chicken, _chicken),
      (_chicken, 'grilled Chicken-breast  (~140 g)'),
      // The portion alone, typed in the name.
      (_chicken, 'Grilled chicken breast (~200 g)'),
      (_chicken, 'Grilled chicken breast'),
      ('Coke 330ml', 'Coke 500 ml'),
      ('Dumplings (10)', 'Dumplings (12)'),
      ('Dumplings (10)', 'Dumplings'),
      ('米饭（约200克）', '米饭(约150克)'),
      ('米饭', '米饭（2份）'),
      // A typo put right: a letter wrong, missing, too many, two swapped.
      ('Grilled chickan breast (~140 g)', _chicken),
      ('Grilled chiken breast (~140 g)', _chicken),
      ('Grilled chickeen breast (~140 g)', _chicken),
      ('Girlled chicken breast (~140 g)', _chicken),
      ('Bagle (~90 g)', 'Bagel (~90 g)'),
      ('Cheeseburger (~220 g)', 'Cheese burger (~220 g)'),
      // A plural and an accent.
      ('Tacos (2)', 'Taco (1)'),
      ('Egg (1 large, ~50 g)', 'Eggs (2 large, ~100 g)'),
      ('Crème brûlée (~120 g)', 'Creme brulee (~120 g)'),
      // What a comma or a bracket sets apart, read in front or as written.
      (_chicken, 'Chicken breast, grilled (~140 g)'),
      (_chicken, 'Chicken breast (grilled) (~140 g)'),
      ('去皮鸡胸肉（约140克）', '鸡胸肉（去皮）（约140克）'),
      ('Toast with butter (~60 g)', 'Toast, with butter (~60 g)'),
      // What the bracket says beside the amount, said again or left out.
      ('Bubble tea (500 ml, full sugar)', 'Bubble tea (Full sugar, 700 ml)'),
      ('Bubble tea (500 ml, full sugar)', 'Bubble tea (700 ml)'),
      ('Bubble tea (500 ml, full sugar)', 'Bubble tea'),
      ('奶茶（约500毫升，全糖）', '奶茶（约700毫升，全糖）'),
      // No food named, now or before.
      (_chicken, ''),
      (_chicken, '   '),
      (_chicken, '(~140 g)'),
      ('', 'Roast duck'),
      ('(~140 g)', 'Roast duck (~140 g)'),
    ]) {
      test('"$was" to "$typed"', () => expect(_old(was, typed), isNull));
    }
  });

  group('the numbers', () {
    const duck = 'Roast duck (~140 g)';

    test('one of them typed: they are the user\'s; typed back, the old '
        'food\'s again', () {
      final item = _stored(_chicken);
      final RowTexts typed = (
        name: duck,
        calories: '470',
        protein: '43',
        carbs: '0',
        fat: '5'
      );
      expect(oldFoodOf(item, typed), isNull);
      expect(oldFoodOf(item, _reads(item, duck)), _chicken);
    });

    test('0 is a number; with none in the row there is nothing to say', () {
      final water = _stored('Water (~250 ml)', 0, 0, 0, 0);
      expect(oldFoodOf(water, _reads(water, 'Coke (~250 ml)')),
          'Water (~250 ml)');
      final bare = _stored(_chicken, null, null, null, null);
      expect(oldFoodOf(bare, _reads(bare, duck)), isNull);
      final kcalOnly = _stored(_chicken, 230, null, null, null);
      expect(oldFoodOf(kcalOnly, _reads(kcalOnly, duck)), _chicken);
    });

    test('a row Add item made holds the user\'s, whatever it is called', () {
      final item = MealItemDraft(
          name: 'Tea', calories: '20', protein: '0', fromAddItem: true);
      expect(oldFoodOf(item, _reads(item, 'Coffee')), isNull);
    });

    test('a row a note set holds the note\'s food\'s', () {
      final item = MealItemDraft.fromNote(_food(duck));
      expect(oldFoodOf(item, _reads(item, duck)), isNull);
      expect(oldFoodOf(item, _reads(item, 'Beef stew')), duck);
    });

    test('the editor\'s share of totals the items lacked is not typed', () {
      final item = _stored(_chicken, 230, null, null, null)
        ..protein = '43'
        ..shared = ('230', '43', '', '');
      expect(oldFoodOf(item, _reads(item, duck)), _chicken);
    });

    test('scaled by the Portion field, they are the old food\'s at that '
        'portion, in a copy of the row too', () {
      final item = _stored(_chicken)
        ..calories = '329'
        ..protein = '61.4'
        ..fat = '7.1'
        ..scaled = (numbers: ('329', '61.4', '0', '7.1'), by: 200 / 140);
      for (final row in [item, item.copy()]) {
        expect(oldFoodOf(row, _reads(row, 'Roast duck (~200 g)')),
            'Grilled chicken breast (~200 g)');
      }
      // Of a name that states none, one serving is scaled.
      final soup = _stored('Soup')
        ..calories = '115'
        ..scaled = (numbers: ('115', '43', '0', '5'), by: 0.5);
      expect(oldFoodOf(soup, _reads(soup, 'Stew (0.5 serving)')),
          'Soup (0.5 serving)');
    });
  });

  group('what Estimate again sends', () {
    test('the meal as the form shows it, with the old name back over its '
        'numbers; the form keeps the name typed', () {
      final form = _meal([_chicken, 'Steamed rice (~180 g)'])
        ..items[0].name = 'Roast duck (~140 g)';
      final input = RenamedFood.of(form, 0)!.input(earlierNotes: ['no sauce']);
      expect([for (final i in input.items) i.name],
          [_chicken, 'Steamed rice (~180 g)']);
      expect(input.items[0].numbers, [230, 43, 0, 5]);
      expect(input.totals.numbers, [460, 86, 0, 10]);
      expect(input.description, 'Lunch');
      expect(input.earlierNotes, ['no sauce']);
      expect(form.items[0].name, 'Roast duck (~140 g)');
    });

    test('its two names: the old one without its portion, the new one as '
        'typed', () {
      final food = _renamed(' Roast duck (~200 g) ');
      expect((food.before, food.after),
          ('Grilled chicken breast', 'Roast duck (~200 g)'));
      final zh = _renamed('烤鸭', was: '烤鸡胸肉（约140克）');
      expect((zh.before, zh.after), ('烤鸡胸肉', '烤鸭'));
    });

    test('with its portion where another food of the meal is called the '
        'same', () {
      final form = _meal([_chicken, 'Grilled chicken breast (~60 g)'])
        ..items[1].name = 'Roast duck (~60 g)';
      expect(RenamedFood.of(form, 1)!.before, 'Grilled chicken breast (~60 g)');
    });

    test('the old one whole, where only its bracket tells it from the new',
        () {
      final tea = _renamed('Bubble tea (500 ml, no sugar)',
          was: 'Bubble tea (500 ml, full sugar)');
      expect((tea.before, tea.after),
          ('Bubble tea (500 ml, full sugar)', 'Bubble tea (500 ml, no sugar)'));
    });

    test('both names, however long they are', () {
      final long = 'Grilled chicken breast ${'with sauce ' * 60}';
      final food = _renamed('Roast duck ${'with plums ' * 60}', was: long);
      expect(food.before, startsWith('Grilled chicken breast with sauce'));
      expect(food.after, startsWith('Roast duck with plums'));
      expect([food.before.length, food.after.length],
          everyElement(lessThanOrEqualTo(kMealNoteNameMax)));
    });

    test('the amounts that were eaten, where the names say what was served',
        () {
      final form = _halfEaten([_chicken, 'Fries (large)'])
        ..items[0].name = 'Roast duck (~200 g)'
        ..items[1].name = 'Onion rings';
      final duck = RenamedFood.of(form, 0)!;
      expect((duck.before, duck.after),
          ('Grilled chicken breast', 'Roast duck (~100 g)'));
      expect(duck.input().items[0].name, 'Grilled chicken breast (~70 g)');
      // A new name without an amount is at the old food's.
      final rings = RenamedFood.of(form, 1)!;
      expect((rings.before, rings.after), ('Fries (large)', 'Onion rings'));
      expect(rings.input().items[1].name, 'Fries (large) (0.5 serving)');
      expect(
          [for (final i in form.items) i.name],
          ['Roast duck (~200 g)', 'Onion rings'],
          reason: 'the form keeps what was typed');
    });

    test('the old name as the meal was sent, where it needs its portion', () {
      final form = _halfEaten([_chicken, 'Grilled chicken breast (~60 g)'])
        ..items[1].name = 'Roast duck (~60 g)';
      final duck = RenamedFood.of(form, 1)!;
      expect(duck.before, 'Grilled chicken breast (~30 g)');
      expect(duck.input().items[1].name, duck.before);
    });

    test('nothing for a food that kept its name, or for none', () {
      final form = _meal([_chicken]);
      expect(RenamedFood.of(form, 0), isNull);
      expect(RenamedFood.of(form, 1), isNull);
      expect(RenamedFood.of(form, -1), isNull);
    });
  });

  group('the answer', () {
    /// The food as [answer] leaves it: its name, kcal, protein, carbs, fat.
    List<Object> read(RenamedFood food, MealCorrectionItem answer) {
      final item = food.answer(_changed(answer))!.changed[0]!;
      return [item.name, ...item.numbers];
    }

    test('gives its numbers to the food as the user named it', () {
      expect(read(_renamed('Roast duck (~140 g)'), _food('Duck, roasted (~140 g)')),
          ['Roast duck (~140 g)', 470, 26, 0, 40]);
      // The parser's own name for an answer that gave none: the old food's.
      expect(read(_renamed('Roast duck (~140 g)'), _food(_chicken)),
          ['Roast duck (~140 g)', 470, 26, 0, 40]);
    });

    test('for another portion than the one typed: the portion stays, and '
        'the numbers go to it', () {
      expect(read(_renamed('Roast duck (~210 g)'), _food('Roast duck (~140 g)')),
          ['Roast duck (~210 g)', 705, 39, 0, 60]);
      expect(
          read(_renamed('烤鸭（约70克）', was: '烤鸡胸肉（约140克）'),
              _food('烤鸭（约140克）')),
          ['烤鸭（约70克）', 235, 13, 0, 20]);
      expect(
          read(_renamed('Rye toast (1 slice)', was: 'Toast (2 slices)'),
              _food('Rye toast (2 Slices)', 166, 6, 31, 2)),
          ['Rye toast (1 slice)', 83, 3, 15.5, 1]);
      expect(read(_renamed('Roast duck (~50 g)'), _food('Roast duck (~150 g)')),
          ['Roast duck (~50 g)', 157, 8.7, 0, 13.3]);
      // Without a name of its own: as answered.
      expect(read(_renamed('Roast duck (~210 g)'), _food(_chicken)),
          ['Roast duck (~210 g)', 470, 26, 0, 40]);
      // With no amount in its name, it is for the one it was asked about.
      expect(read(_renamed('Roast duck (0.5 serving)'), _food('Roast duck')),
          ['Roast duck (0.5 serving)', 470, 26, 0, 40]);
    });

    test('for a portion in another unit: grams, ounces and millilitres are '
        'converted, a count and a weight are not compared', () {
      for (final (typed, answered, kcal) in const [
        ('Roast duck (70 grams)', 'Roast duck (~140 g)', 235),
        ('烤鸭（约70克）', 'Roast duck (~140 g)', 235),
        ('Roast duck (~210 g)', 'Roast duck (~5 oz)', 696),
        ('Roast duck (0.28 kg)', 'Roast duck (~140 g)', 940),
        ('Duck soup (~0.5 l)', 'Duck soup (~250 ml)', 940),
        ('Roast duck (1 leg)', 'Roast duck (~140 g)', 470),
        ('Roast duck (2 slices)', 'Roast duck (4 pieces)', 470),
        ('Duck soup (~250 ml)', 'Duck soup (~500 g)', 470),
      ]) {
        expect(read(_renamed(typed), _food(answered)).take(2), [typed, kcal],
            reason: '$typed, answered for $answered');
      }
    });

    test('says the portion a name typed without one is for', () {
      expect(read(_renamed('Roast duck'), _food('Duck, roasted (~140 g)')),
          ['Roast duck (~140 g)', 470, 26, 0, 40]);
      expect(read(_renamed('Roast duck'), _food(_chicken)).first,
          'Roast duck (~140 g)');
      expect(read(_renamed('Roast duck'), _food('Duck')).first, 'Roast duck');
      expect(read(_renamed('Roast duck'), _food('Roast duck (2 servings)')),
          ['Roast duck (2 servings)', 470, 26, 0, 40]);
      expect(
          read(_renamed('Potstickers', was: 'Dumplings (10)'),
              _food('Potstickers (10)')).first,
          'Potstickers (10)');
      expect(
          read(_renamed('烤鸭', was: '烤鸡胸肉（约140克）'), _food('烤鸭（约140克）'))
              .first,
          '烤鸭（约140克）');
    });

    test('changes this food and nothing else of the meal', () {
      final food = _renamed('Roast duck (~140 g)');
      final read = food.answer(MealCorrectionProposal(
        description: 'Duck with rice',
        changed: {
          0: _food('Roast duck (~140 g)'),
          1: _food('Steamed rice (~90 g)', 117, 2, 26, 0.3),
        },
        added: [_food('Plum sauce (~20 g)', 40, 0, 10, 0)],
        reason: 'It was duck.',
      ))!;
      expect(read.changed.keys, [0]);
      expect([...read.added, ...read.removed], isEmpty);
      expect((read.description, read.reason),
          ('Duck with rice', 'It was duck.'));
    });

    test('may take the old food out and put the new one in', () {
      final read = _renamed('Roast duck (~140 g)').answer(
          MealCorrectionProposal(
              removed: {0}, added: [_food('Roasted duck (~140 g)')]))!;
      expect(read.changed[0]!.name, 'Roast duck (~140 g)');
      expect(read.changed[0]!.calories, 470);
      expect([...read.added, ...read.removed], isEmpty);
    });

    test('is none when it says nothing of this food', () {
      final food = _renamed('Roast duck (~140 g)');
      for (final p in [
        const MealCorrectionProposal(description: 'Duck with rice'),
        MealCorrectionProposal(changed: {1: _food('Fried rice (~180 g)')}),
        const MealCorrectionProposal(removed: {0}),
        MealCorrectionProposal(added: [_food('Roast duck (~140 g)')]),
      ]) {
        expect(food.answer(p), isNull);
      }
    });

    test('is none when it leaves a number out: that one is still the old '
        'food\'s', () {
      final food = _renamed('Roast duck (~140 g)');
      const whole = {
        'id': 0,
        'name': 'Roast duck (~140 g)',
        'estimated_calories': 470,
        'protein_g': 26,
        'carbs_g': 0,
        'fat_g': 40,
      };
      MealCorrectionProposal? answered(Map<String, Object?> given) =>
          switch (parseMealCorrectionReply({
            'status': 'corrected',
            'changed': [given]
          }, food.input())) {
            MealCorrected(:final proposal) => food.answer(proposal),
            _ => null,
          };
      expect(answered(whole)!.changed[0]!.numbers, [470, 26, 0, 40]);
      for (final key in whole.keys.skip(2)) {
        expect(answered({...whole}..remove(key)), isNull, reason: key);
        expect(answered({...whole, key: null}), isNull, reason: key);
      }
      expect(answered({'id': 0, 'name': 'Roast duck (~140 g)'}), isNull);
    });

    test('in several foods is their sum, unless one of them is the food '
        'itself', () {
      final burger = _food('Burger (~220 g)', 540, 25, 45, 28.5);
      final fries = _food('French fries (~130 g)', 400, 4, 50, 20);
      final sauce = _food('Plum sauce (~20 g)', 40, 0, 10, 0);
      List<Object> all(String typed, List<MealCorrectionItem> added,
          {MealCorrectionItem? changed}) {
        final item = _renamed(typed)
            .answer(MealCorrectionProposal(
              changed: {0: ?changed},
              removed: {if (changed == null) 0},
              added: added,
            ))!
            .changed[0]!;
        return [item.name, ...item.numbers];
      }

      const meal = 'Burger with fries (~350 g)';
      expect(all(meal, [fries], changed: burger), [meal, 940, 29, 95, 48.5]);
      expect(all(meal, [burger, fries]), [meal, 940, 29, 95, 48.5]);
      // No one portion to say.
      expect(all('Burger with fries', [fries], changed: burger),
          ['Burger with fries', 940, 29, 95, 48.5]);
      // The duck, and a sauce nobody named; the duck said twice.
      const duck = 'Roast duck (~140 g)';
      expect(all(duck, [sauce], changed: _food(duck)), [duck, 470, 26, 0, 40]);
      expect(all(duck, [sauce, _food(duck)]), [duck, 470, 26, 0, 40]);
      expect(
          all(duck, [_food(duck)], changed: _food('Duck, roasted (~140 g)')),
          [duck, 470, 26, 0, 40]);
    });

    test('is for what was eaten: the name takes that amount with it', () {
      final form = _halfEaten([_chicken, 'Steamed rice (~180 g)'])
        ..items[0].name = 'Roast duck (~200 g)';
      // 235 kcal for the 70 g the note asked about, for 100 g.
      expect(
          read(RenamedFood.of(form, 0)!,
              _food('Roast duck (~70 g)', 235, 13, 0, 20)),
          ['Roast duck (~100 g)', 336, 18.6, 0, 28.6]);
      // Without an amount in the new name, the one that was asked about.
      form.items[0].name = 'Roast duck';
      expect(
          read(RenamedFood.of(form, 0)!,
              _food('Grilled chicken breast (~70 g)', 235, 13, 0, 20)),
          ['Roast duck (~70 g)', 235, 13, 0, 20]);
    });

    test('finds the food behind a blank row, which is not sent', () {
      final form = _meal(['Steamed rice (~180 g)', _chicken])
        ..items.insert(0, MealItemDraft(fromAddItem: true))
        ..items[2].name = 'Roast duck (~140 g)';
      final food = RenamedFood.of(form, 2)!;
      expect(food.input().items, hasLength(2));
      final duck = _food('Roast duck (~140 g)');
      expect(food.answer(MealCorrectionProposal(changed: {0: duck})), isNull);
      expect(
          food.answer(MealCorrectionProposal(changed: {1: duck}))!.changed.keys,
          [1]);
    });

    test('is this food\'s when it is given to another of the very same name',
        () {
      final form = _meal([_chicken, _chicken])
        ..items[1].name = 'Roast duck (~140 g)';
      final read = RenamedFood.of(form, 1)!
          .answer(_changed(_food('Roast duck (~140 g)')))!;
      expect(read.changed.keys, [1]);
      expect(read.changed[1]!.calories, 470);
    });
  });
}

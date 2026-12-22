// The portion in a food's name (core/name_portion.dart): Edit meal's
// Portion field shows the amount this reads, and writes the one typed there
// back with it. The names are the shapes the AI and people write:
// "(~140 g)", "（约200克）", "(2 slices)", "Coke 330ml".
import 'dart:math';

import 'package:calorie_tracker/core/name_portion.dart';
import 'package:calorie_tracker/core/usual_foods_logic.dart';
import 'package:flutter_test/flutter_test.dart';

const _mass = PortionKind.mass;
const _volume = PortionKind.volume;
const _count = PortionKind.count;

/// A name with an amount: what is read, and the name at another amount.
typedef _Row = (
  String name,
  double value,
  PortionKind kind,
  String unit,
  num to,
  String at,
);

const List<_Row> _english = [
  ('Steamed rice (~200 g cooked)', 200, _mass, 'g', 150,
      'Steamed rice (~150 g cooked)'),
  ('Chicken wings (~200 g with bone)', 200, _mass, 'g', 300,
      'Chicken wings (~300 g with bone)'),
  ('Soy milk (~250 mL)', 250, _volume, 'mL', 330, 'Soy milk (~330 mL)'),
  ('Apple (1 medium)', 1, _count, 'medium', 0.5, 'Apple (0.5 medium)'),
  ('Toast (2 slices)', 2, _count, 'slices', 3, 'Toast (3 slices)'),
  ('Dumplings (10)', 10, _count, '', 6, 'Dumplings (6)'),
  ('Milk (1 glass, ~250 ml)', 250, _volume, 'ml', 125,
      'Milk (0.5 glass, ~125 ml)'),
  ('Egg (1 large, ~50 g)', 50, _mass, 'g', 25, 'Egg (0.5 large, ~25 g)'),
  ('Steak (8 oz)', 8, _mass, 'oz', 6.5, 'Steak (6.5 oz)'),
  ('Cola (13.7 fl oz)', 13.7, _volume, 'fl oz', 20, 'Cola (20 fl oz)'),
  ('Fries (450g)', 450, _mass, 'g', 300, 'Fries (300g)'),
  ('Nuggets [6 pc]', 6, _count, 'pc', 4, 'Nuggets [4 pc]'),
  ('Fried rice (1,200 g)', 1200, _mass, 'g', 600, 'Fried rice (600 g)'),
  ('Rice (~12,5 g)', 12.5, _mass, 'g', 25, 'Rice (~25 g)'),
  ('Blueberries (1/2 cup)', 0.5, _count, 'cup', 0.75,
      'Blueberries (0.75 cup)'),
  ('Granola (1 1/2 cups)', 1.5, _count, 'cups', 3, 'Granola (3 cups)'),
  ('Oats (½ cup)', 0.5, _count, 'cup', 1, 'Oats (1 cup)'),
  ('Oats (1½ cups)', 1.5, _count, 'cups', 2, 'Oats (2 cups)'),
  ('Meatball sub (6-inch, ~230 g)', 230, _mass, 'g', 115,
      'Meatball sub (6-inch, ~115 g)'),
  ('Cheeseburger (1 burger, 590 kcal)', 1, _count, 'burger', 0.5,
      'Cheeseburger (0.5 burger, 590 kcal)'),
  ('Dark chocolate, 70% (~20 g)', 20, _mass, 'g', 40,
      'Dark chocolate, 70% (~40 g)'),
  ('Iced latte, 2% milk (~350 mL)', 350, _volume, 'mL', 175,
      'Iced latte, 2% milk (~175 mL)'),
  ('Coke 330ml', 330, _volume, 'ml', 500, 'Coke 500ml'),
  ('Coke 12 fl oz ', 12, _volume, 'fl oz', 16, 'Coke 16 fl oz '),
  // Every amount of the bracket moves; the last bracket with one counts.
  ('Nigiri (8 pieces: 4 salmon, 4 tuna)', 8, _count, 'pieces', 4,
      'Nigiri (4 pieces: 2 salmon, 2 tuna)'),
  ('Salad (200 g + 50 g dressing)', 200, _mass, 'g', 100,
      'Salad (100 g + 25 g dressing)'),
  ('Burger (~220 g) (no bun)', 220, _mass, 'g', 110,
      'Burger (~110 g) (no bun)'),
  ('Burger (2 patties) (~220 g)', 220, _mass, 'g', 110,
      'Burger (2 patties) (~110 g)'),
  ('Sushi (8 pieces (~160 g))', 160, _mass, 'g', 80,
      'Sushi (4 pieces (~80 g))'),
  ('Nuggets (6-piece)', 6, _count, 'piece', 10, 'Nuggets (10-piece)'),
  ('Eggs (x2)', 2, _count, '', 3, 'Eggs (x3)'),
  ('Eggs (2x)', 2, _count, 'x', 3, 'Eggs (3x)'),
  // The size of one does not move with their number.
  ('Bacon (2 slices, ~15 g each)', 2, _count, 'slices', 4,
      'Bacon (4 slices, ~15 g each)'),
  ('Bacon (2 slices, 15 g per slice)', 2, _count, 'slices', 4,
      'Bacon (4 slices, 15 g per slice)'),
  ('Yogurt (2 × 100 g)', 2, _count, '× 100 g', 3, 'Yogurt (3 × 100 g)'),
  ('Yogurt (2x100g)', 2, _count, 'x100g', 1, 'Yogurt (1x100g)'),
  ('Yogurt (100 g x 2)', 2, _count, '', 3, 'Yogurt (100 g x 3)'),
  ('Ham (~15 g each)', 15, _mass, 'g', 20, 'Ham (~20 g each)'),
  ('Yogurt (4/pack, 100 g each)', 4, _count, '', 2,
      'Yogurt (2/pack, 100 g each)'),
  // A name cut short in its bracket still ends with its amount.
  ('Steamed rice (~200 g', 200, _mass, 'g', 100, 'Steamed rice (~100 g'),
  ('Chicken breast, 200g', 200, _mass, 'g', 100, 'Chicken breast, 100g'),
  // One amount said twice, with a slash between: both move.
  ('Chicken breast (4 oz/113 g)', 4, _mass, 'oz', 6,
      'Chicken breast (6 oz/170 g)'),
  ('Latte (16 fl oz / 473 ml)', 16, _volume, 'fl oz', 12,
      'Latte (12 fl oz / 355 ml)'),
  ('Steamed rice (1 cup / ~200 g)', 200, _mass, 'g', 100,
      'Steamed rice (0.5 cup / ~100 g)'),
  // A slash between two foods makes nothing the size of one.
  ('Sandwich (1 roll, ~220 g turkey/cheese)', 220, _mass, 'g', 110,
      'Sandwich (0.5 roll, ~110 g turkey/cheese)'),
  ('Sandwich (1 roll, ~220 g ham/egg)', 220, _mass, 'g', 110,
      'Sandwich (0.5 roll, ~110 g ham/egg)'),
  ('Iced coffee (~300 mL plus ice, ~80 mL milk/cream)', 300, _volume, 'mL',
      600, 'Iced coffee (~600 mL plus ice, ~160 mL milk/cream)'),
  ('Bacon (2 slices, 15 g/slice)', 2, _count, 'slices', 4,
      'Bacon (4 slices, 15 g/slice)'),
  ('Eggs (2 large, 50 g / egg)', 2, _count, 'large', 3,
      'Eggs (3 large, 50 g / egg)'),
  // A ratio, a size grade, a temperature and a time stay as they are.
  ('Ground beef (80/20, ~113 g)', 113, _mass, 'g', 226,
      'Ground beef (80/20, ~226 g)'),
  ('Ground turkey (93/7, 4 oz)', 4, _mass, 'oz', 6,
      'Ground turkey (93/7, 6 oz)'),
  ('Shrimp (21/25, ~100 g)', 100, _mass, 'g', 50, 'Shrimp (21/25, ~50 g)'),
  ('Steak (30 day aged, 135°F, 8 oz)', 8, _mass, 'oz', 4,
      'Steak (30 day aged, 135°F, 4 oz)'),
  ('Egg (6 min boil, ~50 g)', 50, _mass, 'g', 100, 'Egg (6 min boil, ~100 g)'),
  // 100 g is what 60 kcal are counted for, not how much there is.
  ('Yogurt (60 kcal/100 g, 1 cup)', 1, _count, 'cup', 2,
      'Yogurt (60 kcal/100 g, 2 cups)'),
  // One and a half, in words.
  ('Rice (1 and a half cups)', 1.5, _count, 'cups', 1, 'Rice (1 cup)'),
  ('Rice (1 and half cups)', 1.5, _count, 'cups', 3, 'Rice (3 cups)'),
  ('Egg (2 and half-boiled)', 2, _count, '', 3, 'Egg (3 and half-boiled)'),
  ('Rice (1 and 1/2 cups, ~300 g)', 300, _mass, 'g', 200,
      'Rice (1 cup, ~200 g)'),
  ('Rice (2 and ½ cups)', 2.5, _count, 'cups', 5, 'Rice (5 cups)'),
];

const List<_Row> _chinese = [
  ('米饭（约200克）', 200, _mass, '克', 150, '米饭（约150克）'),
  ('豆浆（约300毫升）', 300, _volume, '毫升', 150, '豆浆（约150毫升）'),
  ('苹果（1个）', 1, _count, '个', 0.5, '苹果（0.5个）'),
  ('炒蛋（2个鸡蛋）', 2, _count, '个鸡蛋', 3, '炒蛋（3个鸡蛋）'),
  ('鸡腿（约200克，带骨）', 200, _mass, '克', 100, '鸡腿（约100克，带骨）'),
  ('70%黑巧克力（约20克）', 20, _mass, '克', 10, '70%黑巧克力（约10克）'),
  ('豆浆（无糖）（约300毫升）', 300, _volume, '毫升', 200, '豆浆（无糖）（约200毫升）'),
  ('米饭（~200 克）', 200, _mass, '克', 250, '米饭（~250 克）'),
  ('米饭（约200克)', 200, _mass, '克', 250, '米饭（约250克)'),
  ('米饭（约２００克）', 200, _mass, '克', 100, '米饭（约100克）'),
  ('水饺（10个，每个约20克）', 10, _count, '个', 5, '水饺（5个，每个约20克）'),
  ('酸奶（2盒，每盒100克）', 2, _count, '盒', 1, '酸奶（1盒，每盒100克）'),
  ('牛奶（250毫升/盒）', 250, _volume, '毫升', 125, '牛奶（125毫升/盒）'),
  ('牛奶（2盒，250毫升/盒）', 2, _count, '盒', 1, '牛奶（1盒，250毫升/盒）'),
  ('月饼（每盒4个，每个50克）', 4, _count, '个', 2, '月饼（每盒2个，每个50克）'),
  ('米饭（1碗约300克）', 300, _mass, '克', 150, '米饭（0.5碗约150克）'),
  ('米饭【2份】', 2, _count, '份', 1, '米饭【1份】'),
  ('米饭200克', 200, _mass, '克', 100, '米饭100克'),
  // Chinese writes no space after its comma.
  ('拿铁（大杯，480毫升）', 480, _volume, '毫升', 240, '拿铁（大杯，240毫升）'),
  ('白米饭（熟，150克）', 150, _mass, '克', 200, '白米饭（熟，200克）'),
  ('白米饭（熟,150克）', 150, _mass, '克', 200, '白米饭（熟,200克）'),
  ('可乐（1罐，330毫升）', 330, _volume, '毫升', 165, '可乐（0.5罐，165毫升）'),
  ('鸡蛋（2个，100克）', 100, _mass, '克', 150, '鸡蛋（3个，150克）'),
  ('米饭（约200克，1碗）', 200, _mass, '克', 100, '米饭（约100克，0.5碗）'),
  ('水饺（猪肉白菜，10个）', 10, _count, '个', 5, '水饺（猪肉白菜，5个）'),
  ('火锅（约1，200克）', 1200, _mass, '克', 600, '火锅（约600克）'),
  ('鸡胸肉，200克', 200, _mass, '克', 100, '鸡胸肉，100克'),
  ('豆浆，300ml', 300, _volume, 'ml', 150, '豆浆，150ml'),
  ('米饭（1碗/约200克）', 200, _mass, '克', 100, '米饭（0.5碗/约100克）'),
  ('可乐（330毫升/罐，2罐）', 2, _count, '罐', 1, '可乐（330毫升/罐，1罐）'),
  // How sweet, how done and how hot it is, and a time, stay as they are.
  ('珍珠奶茶（5分糖，500毫升）', 500, _volume, '毫升', 700, '珍珠奶茶（5分糖，700毫升）'),
  ('珍珠奶茶（5分糖/500毫升）', 500, _volume, '毫升', 700, '珍珠奶茶（5分糖/700毫升）'),
  ('牛排（7分熟，约200克）', 200, _mass, '克', 300, '牛排（7分熟，约300克）'),
  ('牛排（8成熟，约200克）', 200, _mass, '克', 300, '牛排（8成熟，约300克）'),
  ('麻辣烫（3级辣，约500克）', 500, _mass, '克', 250, '麻辣烫（3级辣，约250克）'),
  ('水煮蛋（8分钟，1个）', 1, _count, '个', 2, '水煮蛋（8分钟，2个）'),
  ('火腿（36个月，约30克）', 30, _mass, '克', 60, '火腿（36个月，约60克）'),
  // One and a half, but not half as sweet, half done, or half a bowl.
  ('馒头（1个半）', 1.5, _count, '个', 2, '馒头（2个）'),
  ('米饭（1碗半，约300克）', 300, _mass, '克', 200, '米饭（1碗，约200克）'),
  ('米饭（2小碗半）', 2.5, _count, '小碗', 1, '米饭（1小碗）'),
  ('牛肉（1斤半）', 1.5, _mass, '斤', 2, '牛肉（2斤）'),
  ('奶茶（1杯半糖）', 1, _count, '杯半糖', 2, '奶茶（2杯半糖）'),
  ('鸡蛋（1个半熟）', 1, _count, '个半熟', 2, '鸡蛋（2个半熟）'),
  ('米饭（1碗的一半）', 1, _count, '碗的一半', 2, '米饭（2碗的一半）'),
];

/// Names that say no amount of the food.
const List<String> _none = [
  'Fries (large)',
  'Fries (100-150 g)',
  'Fries (100 g - 150 g)',
  'Fries (2 to 3 pieces)',
  'Cola 100-150 ml',
  'Water (0 ml)',
  '7-Eleven onigiri',
  '2 eggs',
  'Greek yogurt, 2%',
  'Greek yogurt (2% milk)',
  'Pizza (12")',
  'Pizza (12-inch)',
  'Burger (590 kcal)',
  'Fried squid (590 calories)',
  'Protein bar (20 g protein)',
  'Combo (#5)',
  r'Lunch set ($12)',
  'Vitamins (B12)',
  'Fish oil (Omega-3)',
  'Soda (7up)',
  'Chicken (5-spice)',
  'Tea (60°C)',
  'Coffee (1:1)',
  'Rice (1 200 g)',
  'Rice (1/0 cup)',
  'Rice (-5 g)',
  'Rice (200 g of',
  'Ground beef (80/20)',
  'Shrimp (21/25)',
  'Whisky (12 years)',
  'Yogurt (60 kcal/100 g)',
  'Whey (24 g protein/30 g)',
  'Pie (½ and ½)',
  'Pie (½ and half)',
  '白米饭（一碗）',
  '披萨（9寸）',
  '可乐（100到150毫升）',
  '汉堡（590千卡）',
  '酸奶（含20克蛋白质）',
  '套餐（3号）',
  '套餐（第2份半价）',
  '啤酒（5%）',
  '牛排（7分熟）',
  '奶茶（5分糖）',
  '泡面（3分钟）',
  '酸奶（72千卡/100克）',
  '牛肉（45元/500克）',
  '米饭（½碗半）',
];

/// The characters of [text] in order of their code, but its spaces, the
/// brackets a portion may stand in and the comma that may stand before it.
List<int> _said(String text) => text
    .replaceAll(RegExp(r'[\s()\[\]【】（）,，、;；:：]'), '')
    .codeUnits
    .toList()
  ..sort();

void main() {
  for (final (language, rows) in [
    ('English', _english),
    ('Chinese', _chinese),
  ]) {
    group('$language names:', () {
      for (final (name, value, kind, unit, to, at) in rows) {
        test('"$name" is $value $unit, and "$at" at $to', () {
          final p = readNamePortion(name);
          expect((p.value, p.kind, p.unit, p.implied),
              (value, kind, unit, false));
          expect(rewriteNamePortion(name, to), at);
        });
      }
    });
  }

  group('no amount in the name', () {
    for (final name in _none) {
      test('"$name" is one serving', () {
        final p = readNamePortion(name);
        final han = RegExp('[\u4e00-\u9fff]').hasMatch(name);
        expect((p.value, p.text, p.implied), (1, '1', true));
        expect((p.kind, p.unit), (_count, han ? '份' : 'serving'));
        // Another number of servings is written after the name, in the
        // name's own language; one serving is the name as it is.
        expect(rewriteNamePortion(name, 0.5),
            han ? '$name（0.5份）' : '$name (0.5 serving)');
        expect(rewriteNamePortion(name, 2),
            han ? '$name（2份）' : '$name (2 servings)');
        expect(rewriteNamePortion(name, 1), same(name));
      });
    }

    test('a blank name has nowhere to write an amount', () {
      for (final name in ['', '   ']) {
        expect(readNamePortion(name).implied, isTrue);
        expect(rewriteNamePortion(name, 2), name);
      }
    });

    test('300 digits are no amount', () {
      final name = '9' * 300;
      expect(readNamePortion(name).implied, isTrue);
      expect(rewriteNamePortion(name, 2), '$name (2 servings)');
    });
  });

  test('the number as a field shows it', () {
    for (final (name, text) in [
      ('Rice (~140 g)', '140'),
      ('Rice (1,200 g)', '1200'),
      ('Rice (13.7 oz)', '13.7'),
      ('Rice (2.50 cups)', '2.5'),
      ('Rice (1/2 cup)', '0.5'),
      ('Rice (1/3 cup)', '0.33'),
      ('Rice (1⅔ cups)', '1.67'),
      ('Rice (0.125 cup)', '0.125'),
    ]) {
      expect(readNamePortion(name).text, text, reason: name);
    }
  });

  group('the amounts written along', () {
    // The number typed is written as typed. The others: whole grams and
    // millilitres from 10 up, 0.1 below, anything else to 0.01, never 0.
    for (final (name, to, at) in [
      ('Egg (1 large, ~50 g)', 33.35, 'Egg (0.67 large, ~33.35 g)'),
      ('Milk (~52 g, 50 ml)', 26.5, 'Milk (~26.5 g, 25 ml)'),
      ('Milk (~100 g, 50 ml)', 13, 'Milk (~13 g, 6.5 ml)'),
      ('Milk (~100 g, 5 ml)', 1, 'Milk (~1 g, 0.1 ml)'),
      ('Milk (~100 g, 2 cups)', 0.1, 'Milk (~0.1 g, 0.01 cup)'),
      ('Milk (0.2 kg, 0.2 L)', 0.15, 'Milk (0.15 kg, 0.15 L)'),
    ]) {
      test('"$name" at $to', () => expect(rewriteNamePortion(name, to), at));
    }
  });

  group('an English plural changes only when the count crosses 1', () {
    for (final (name, to, at) in [
      ('Toast (2 slices)', 1, 'Toast (1 slice)'),
      ('Toast (2 slices)', 0.5, 'Toast (0.5 slice)'),
      ('Toast (1 slice)', 1.5, 'Toast (1.5 slices)'),
      ('Toast (1 slice)', 0.5, 'Toast (0.5 slice)'),
      ('Toast (2 slices of bread)', 1, 'Toast (1 slice of bread)'),
      ('Milk (1 glass, ~250 ml)', 500, 'Milk (2 glasses, ~500 ml)'),
      ('Milk (2 glasses)', 1, 'Milk (1 glass)'),
      ('Nuggets [6 pc]', 1, 'Nuggets [1 pc]'),
      ('Nuggets [1 pc]', 6, 'Nuggets [6 pcs]'),
      ('Nuggets (6pcs)', 1, 'Nuggets (1pc)'),
      ('Omelette (1 large egg)', 2, 'Omelette (2 large eggs)'),
      // Not the word counted, and words of no known plural.
      ('Starter (1 egg roll)', 2, 'Starter (2 egg roll)'),
      ('Apple (1 medium)', 2, 'Apple (2 medium)'),
      ('Fries (0.5 serving)', 2, 'Fries (2 servings)'),
      ('Fries (2 servings)', 1, 'Fries (1 serving)'),
    ]) {
      test('"$name" at $to', () => expect(rewriteNamePortion(name, to), at));
    }
  });

  test('the same amount leaves the name as it is written', () {
    for (final (name, value, _, _, _, _) in [..._english, ..._chinese]) {
      expect(rewriteNamePortion(name, value), same(name));
      final shown = num.parse(readNamePortion(name).text);
      expect(rewriteNamePortion(name, shown), same(name));
    }
    // A third reads 0.33, and 0.33 typed back is that third.
    expect(rewriteNamePortion('Rice (1/3 cup)', 0.33), 'Rice (1/3 cup)');
  });

  test('what is written is read back', () {
    for (final name in [
      for (final (name, _, _, _, _, _) in [..._english, ..._chinese]) name,
      ..._none,
    ]) {
      for (final to in [0.01, 0.5, 1, 1.25, 2, 3, 37, 150, 1234.5, 10000]) {
        final at = rewriteNamePortion(name, to);
        final p = readNamePortion(at);
        expect((p.value, p.kind), (to, readNamePortion(name).kind),
            reason: '"$name" at $to is "$at"');
      }
    }
  });

  test('nothing is written for an amount that cannot be one', () {
    const name = 'Rice (~140 g)';
    for (final to in [0, -1, 0.001, 1e9, double.nan, double.infinity]) {
      expect(rewriteNamePortion(name, to), name, reason: '$to');
      expect(rewriteNamePortion('Rice', to), 'Rice', reason: '$to');
    }
  });

  // Usual foods knows a food by its name without the bracketed amount: a
  // new amount must not make it another food.
  test('a new amount keeps the food the same usual food', () {
    final bracketed = [
      for (final (name, _, _, _, _, _) in [..._english, ..._chinese])
        // Not the names whose amount is outside a closed bracket (the key
        // holds those), nor a ½, which the key does not cut.
        if (RegExp(r'[)\]】）]\s*$').hasMatch(name) &&
            !name.contains('½') &&
            !name.startsWith('Sushi'))
          name,
      ..._none.where((n) => usualNameKey(n) != null),
    ];
    expect(bracketed.length, greaterThan(60));
    for (final name in bracketed) {
      for (final to in [0.5, 2, 37]) {
        expect(usualNameKey(rewriteNamePortion(name, to)), usualNameKey(name),
            reason: '"$name" at $to');
      }
    }
  });

  group('the food and its portion apart', () {
    for (final (name, food, portion) in const [
      ('Grilled chicken breast (~140 g)', 'Grilled chicken breast', '~140 g'),
      ('Steamed rice (~200 g cooked)', 'Steamed rice', '~200 g cooked'),
      ('Egg (1 large, ~50 g)', 'Egg', '1 large, ~50 g'),
      ('Burger (~220 g) (no bun)', 'Burger (no bun)', '~220 g'),
      ('Rice (200 g), steamed', 'Rice, steamed', '200 g'),
      ('Sushi (8 pieces (~160 g))', 'Sushi', '8 pieces (~160 g)'),
      ('(~200 g) Rice', 'Rice', '~200 g'),
      ('Nuggets [6 pc]', 'Nuggets', '6 pc'),
      ('Eggs (x2)', 'Eggs', 'x2'),
      ('Coke 330ml', 'Coke', '330ml'),
      ('Coke ~12 fl oz ', 'Coke', '~12 fl oz'),
      ('Steamed rice (~200 g', 'Steamed rice', '~200 g'),
      ('米饭（约200克）', '米饭', '约200克'),
      ('米饭（约２００克）', '米饭', '约２００克'),
      ('豆浆（无糖）（约300毫升）', '豆浆（无糖）', '约300毫升'),
      ('豆浆（约300毫升）无糖', '豆浆无糖', '约300毫升'),
      ('米饭【2份】', '米饭', '2份'),
      ('米饭大约200克', '米饭', '大约200克'),
      ('Chicken breast, 200g', 'Chicken breast', '200g'),
      ('Rice, steamed, ~200 g', 'Rice, steamed', '~200 g'),
      ('鸡胸肉，200克', '鸡胸肉', '200克'),
      ('鸡胸肉：约200克', '鸡胸肉', '约200克'),
    ]) {
      test('"$name" is "$food" and "$portion"', () {
        expect(splitNamePortion(name), (food: food, portion: portion));
      });
    }

    // No amount, a bare number that says nothing on a line of its own, and
    // an amount with no food left beside it.
    for (final name in [
      ..._none,
      '',
      '  ',
      'Dumplings (10)',
      '水饺（１０）',
      '330ml',
      '(~140 g)',
      '（约200克）',
    ]) {
      test('"$name" stays whole', () {
        expect(splitNamePortion(name), (food: name, portion: ''));
      });
    }
  });

  test('any text at all is read, rewritten and read back', () {
    const pieces = [
      '(', ')', '[', ']', '【', '】', '（', '）', '1', '0', '7', '12', '１',
      '½', '⅓', '1/2', '1,200', '.', ',', '，', '/', ' ', '\u00a0', '-', '~',
      '×', 'x', 'g', ' g', 'ml', '克', '毫升', '个', '每', '/', ' each', ' per ',
      ' to ', '到', '%', 'kcal', ' cups', ' slice', '约', '#', 'a', '饭',
      '半', '碗', '/罐', '分糖', '80/20', ' and ', 'cheese',
      '\u{1F35A}', '\uD83D', '\u0000', '\n',
    ];
    for (var seed = 0; seed < 20000; seed++) {
      final r = Random(20261221 + seed);
      final name = [
        for (var i = r.nextInt(14); i > 0; i--)
          pieces[r.nextInt(pieces.length)],
      ].join();
      final p = readNamePortion(name);
      expect(p.value.isFinite && p.value > 0, isTrue, reason: 'seed $seed');
      expect(rewriteNamePortion(name, p.value), name, reason: 'seed $seed');
      if (name.trim().isEmpty) continue;
      // Apart, the food and its portion say all the name says.
      final (:food, :portion) = splitNamePortion(name);
      expect(food.trim(), isNotEmpty, reason: 'seed $seed: "$name"');
      expect(_said('$food$portion'), _said(name),
          reason: 'seed $seed: "$name" is "$food" and "$portion"');
      for (final to in [0.5, 3, 1234.5]) {
        final at = rewriteNamePortion(name, to);
        expect(readNamePortion(at).value, to,
            reason: 'seed $seed: "$name" at $to is "$at"');
      }
    }
  });

  // A name is read in one pass however it is built, so a 48 KB one takes
  // some milliseconds. Read once per digit or per bracket, it would take
  // half a minute. The bound leaves a slow machine a wide margin.
  test('a hostile name is read, rewritten and split at once', () {
    void atOnce(String name) {
      final watch = Stopwatch()..start();
      rewriteNamePortion(name, 2);
      splitNamePortion(name);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)),
          reason: '"${name.substring(0, 12)}…"');
    }

    for (final piece in [
      '1', '½', '1 ', '1,', '1/', '1-', '1 a', '1個', '每1', 'x1', '1 × ',
      '1 1/2 ', '(', '(1', '1)', '[(', 'a', ' ',
    ]) {
      for (final after in ['', ')']) {
        atOnce('(${piece * (48000 ~/ piece.length)}$after');
      }
    }
    // Brackets in brackets are one bracket.
    atOnce('${'(' * 24000}${')' * 24000}');
  });
}

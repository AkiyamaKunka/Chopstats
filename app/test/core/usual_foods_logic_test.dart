// Usual foods, the pure half (usual-foods spec §3-§4): name keys,
// portions, the self-validating mark, the index, offers, Use and its
// undo, the My usual foods list and the re-log whitelist.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/restaurant_assist_logic.dart'
    show applyAssist, assistStampValid, kAssistVersion;
import 'package:calorie_tracker/core/usual_foods_logic.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/assist_fixtures.dart'
    show bigMacAnalysis, bigMacFound, decideFixture;

// ─── Fixtures ──────────────────────────────────────────────────────────

/// Local noon on the fixtures' "today".
final DateTime now = DateTime(2026, 11, 7, 12, 30);
const String today = '2026-11-07';

Map<String, dynamic> item(String name, num kcal,
        {num p = 10,
        num c = 54,
        num f = 6,
        Map<String, dynamic>? user,
        Object? qty,
        Map<String, dynamic> extra = const {}}) =>
    {
      'name': name,
      'estimated_calories': kcal,
      'protein_g': p,
      'carbs_g': c,
      'fat_g': f,
      'qty': ?qty,
      'user': ?user,
      ...extra,
    };

/// A mark that vouches for [n].
Map<String, dynamic> mark(List<num> n,
        {String at = '2026-11-03T08:00:00.000Z',
        num qty = 1,
        String? aiName}) =>
    {
      'set': true,
      'at': at,
      'n': n,
      'qty': qty,
      'ai_name': ?aiName,
    };

/// An item the user set to [n], with the mark.
Map<String, dynamic> mine(String name, List<num> n,
        {String at = '2026-11-03T08:00:00.000Z',
        num qty = 1,
        String? aiName}) =>
    item(name, n[0],
        p: n[1],
        c: n[2],
        f: n[3],
        user: mark(n, at: at, qty: qty, aiName: aiName));

Meal meal(int id, List<Map<String, dynamic>> items,
    {String date = today,
    String time = '07:40 AM',
    String source = MealSource.appWatch,
    bool corrected = false,
    num? total,
    String? description,
    Map<String, dynamic> extra = const {}}) {
  num sum = 0;
  for (final i in items) {
    sum += i['estimated_calories'] as num;
  }
  return Meal(
    id: id,
    date: date,
    time: time,
    timestamp: '${date}T08:00:00.000',
    source: source,
    corrected: corrected,
    analysis: {
      'is_food': true,
      'meal_description': description ?? 'Breakfast',
      'total_calories': total ?? sum,
      'total_protein_g': 10,
      'total_carbs_g': 54,
      'total_fat_g': 6,
      'estimate_confidence': 'medium',
      'restaurant_context': 'home',
      'portion_state': 'whole',
      'food_items': items,
      ...extra,
    },
  );
}

/// The user fixed the AI's oatmeal to 350 on Nov 3 (a corrected photo
/// meal).
Meal learned({int id = 1, Map<String, dynamic>? it}) => meal(
    id, [it ?? mine('Oatmeal (~250 g)', [350, 12, 50, 14])],
    date: '2026-11-03', source: MealSource.appPhoto, corrected: true);

/// Today's watcher photo of the same food, AI 300.
Meal photo({int id = 2, Map<String, dynamic>? it, Map<String, dynamic>? extra}) =>
    meal(id, [it ?? item('Oatmeal (~260 g)', 300)], extra: extra ?? const {});

UsualOffer? offer(List<Meal> meals, Meal m,
        {bool lookupTakesIt = false,
        UsualChoicesView choices = UsualChoicesView.empty,
        DateTime? at}) =>
    usualOfferFor(m, buildUsualIndex(meals, now: at ?? now),
        now: at ?? now, lookupTakesIt: lookupTakesIt, choices: choices);

void main() {
  group('usualNameKey (spec §3.2 key table)', () {
    // Each row of the table; the comment names the mutation it catches.
    test('a weight in brackets goes; the words match as a set', () {
      expect(usualNameKey('Oatmeal with blueberries (~300 g)'),
          'blueberry oatmeal');
      expect(usualNameKey('Blueberry oatmeal (~250 g)'), 'blueberry oatmeal');
    });

    test('matching is set equality, never a subset', () {
      expect(usualNameKey('Oatmeal (~300 g)'), 'oatmeal');
      expect(
          usualNameKey('Oatmeal (~300 g)') ==
              usualNameKey('Blueberry oatmeal (~250 g)'),
          isFalse);
    });

    test('a bracket with no digit stays: "(with milk)" is a different food',
        () {
      // Mutation: deleting every bracket would make this "oatmeal".
      expect(usualNameKey('Oatmeal (with milk)'), 'milk oatmeal');
      expect(usualNameKey('Oatmeal (with milk)'), isNot(usualNameKey('Oatmeal')));
    });

    test('numbers stay: "2 eggs" is not "Eggs"', () {
      // Mutation: dropping numbers.
      expect(usualNameKey('2 eggs'), '2 egg');
      expect(usualNameKey('Eggs'), 'egg');
    });

    test('"side" stays: a side salad is not a salad', () {
      expect(usualNameKey('Side salad'), 'salad side');
      expect(usualNameKey('Salad'), 'salad');
    });

    test('size words stay', () {
      expect(usualNameKey('Large latte'), 'large latte');
      expect(usualNameKey('Latte'), 'latte');
    });

    test('CJK: one token per character, 配 dropped, fullwidth brackets cut',
        () {
      // Mutation: keeping CJK runs whole (蓝莓燕麦粥 would not equal
      // 燕麦粥 + 蓝莓).
      final a = usualNameKey('燕麦粥配蓝莓（约300克）');
      final b = usualNameKey('蓝莓燕麦粥（约250克）');
      expect(a, isNotNull);
      expect(a, b);
      expect(a!.split(' ').toSet(), {'燕', '麦', '粥', '蓝', '莓'});
    });

    test('和 stays: 和牛汉堡 is not 牛肉汉堡', () {
      // Mutation: dropping 和 as a connector.
      expect(usualNameKey('和牛汉堡')!.split(' '), contains('和'));
      expect(usualNameKey('和牛汉堡'), isNot(usualNameKey('牛肉汉堡')));
      expect(usualNameKey('加州卷')!.split(' '), contains('加'));
    });

    test('one CJK character is a key (M12)', () {
      // Mutation: requiring 2 CJK tokens.
      expect(usualNameKey('粥'), '粥');
      expect(usualNameKey('茶'), '茶');
      expect(usualNameKey('粥'), isNot(usualNameKey('茶')));
    });

    test('牛奶 and 奶牛 collide (a known, harmless collision)', () {
      expect(usualNameKey('牛奶'), usualNameKey('奶牛'));
    });

    test('generic or too-short names have no key', () {
      // Mutation: no generic list ("Snack" would key as "snack").
      expect(usualNameKey('Snack'), isNull);
      expect(usualNameKey('Snacks'), isNull);
      expect(usualNameKey('零食'), isNull);
      expect(usualNameKey('餐'), isNull);
      expect(usualNameKey('Food'), isNull);
      expect(usualNameKey('Pb'), isNull);
      expect(usualNameKey('2'), isNull);
      expect(usualNameKey(''), isNull);
      expect(usualNameKey('(300 g)'), isNull);
      expect(usualNameKey(null), isNull);
      expect(usualNameKey(42), isNull);
    });

    test('stop words go, plurals fold, order does not matter', () {
      expect(usualNameKey('The toast with jam'), usualNameKey('Jam toast'));
      expect(usualNameKey('Fries'), usualNameKey('fry'));
      expect(usualNameKey('ＫＦＣ chicken'), 'chicken kfc');
    });

    // Found by the 2026-12-12 hunt (r2usual-4): "-ies" read as "-y" though
    // these singulars end in "-ie", and "-oes" kept its "e", so each
    // plural was another food than its singular.
    test('-ie and -o nouns fold with their plurals; shoe, roe and aloe '
        'keep their keys', () {
      for (final (one, many) in const [
        ('Chocolate chip cookie', 'Chocolate chip cookies'),
        ('Apple pie', 'Apple pies'),
        ('Strawberry smoothie', 'Strawberry smoothies'),
        ('Fudge brownie', 'Fudge brownies'),
        ('Roasted veggie', 'Roasted veggies'),
        ('Mashed potato', 'Mashed potatoes'),
        ('Cherry tomato', 'Cherry tomatoes'),
        ('Mango', 'Mangoes'),
        ('Brie', 'Bries'),
        ('Salmon roe', 'Salmon roes'),
      ]) {
        expect(usualNameKey(one), isNotNull, reason: one);
        expect(usualNameKey(many), usualNameKey(one), reason: '$one / $many');
      }
      expect(usualNameKey('Pie'), 'pie');
      expect(usualNameKey('Pies'), 'pie', reason: 'it had no key ("py")');
      expect(usualNameKey('Roe'), 'roe');
      expect(usualNameKey('Aloe vera'), 'aloe vera');
      expect(usualNameKey('Shoes'), 'shoe');
      expect(usualNameKey('Berries'), 'berry');
      expect(usualNameKey('Cherries'), 'cherry');
    });
  });

  group('usualDisplayName', () {
    test('cuts measures, collapses spaces, caps at 40', () {
      expect(usualDisplayName('Oatmeal  (~250 g)'), 'Oatmeal');
      expect(usualDisplayName('燕麦粥（约300克）'), '燕麦粥');
      expect(usualDisplayName('Oatmeal (with milk)'), 'Oatmeal (with milk)');
      expect(usualDisplayName('x' * 60).length, 40);
      expect(usualDisplayName(null), '');
      expect(usualDisplayName('(300 g)'), '(300 g)');
    });

    // Found by the 2026-12-12 hunt (r2usual-5): the name was folded to
    // ASCII, so the chip read "豆浆(无糖)" under a meal card that shows
    // "豆浆（无糖）". Shown, never compared: it keeps its width (as
    // descriptions do since b721f2f6); the key still folds.
    test('keeps the name\'s width as written; only the measure is cut', () {
      expect(usualDisplayName('豆浆（无糖）'), '豆浆（无糖）');
      expect(usualDisplayName('冰拿铁，低脂牛奶（约350毫升）'), '冰拿铁，低脂牛奶');
      expect(usualDisplayName('鸡蛋（水煮），两个'), '鸡蛋（水煮），两个');
      expect(usualDisplayName('ＫＦＣ chicken (2 pcs)'), 'ＫＦＣ chicken');
      expect(usualDisplayName('牛肉面【2份】加蛋'), '牛肉面 加蛋');
      // The measure is still found in any width.
      expect(usualDisplayName('米饭（约２００克）'), '米饭');
      expect(usualDisplayName('米饭（约200克)'), '米饭');
      expect(usualDisplayName('米饭［2份］'), '米饭');
      expect(usualDisplayName('Ｏａｔｍｅａｌ（～２５０ｇ）'), 'Ｏａｔｍｅａｌ');
      // Characters that fold to more or fewer code units around a cut.
      expect(usualDisplayName('𠮷野家牛丼（约400克）'), '𠮷野家牛丼');
      expect(usualDisplayName('ﬁsh ﬁllet (~120 g) with ﬁg'),
          'ﬁsh ﬁllet with ﬁg');
      expect(usualDisplayName('Tea™ (12 fl oz)…'), 'Tea™ …');
      // All measure: the name as written.
      expect(usualDisplayName('（300克）'), '（300克）');
      expect(usualNameKey('豆浆（无糖）'), usualNameKey('豆浆(无糖)'));
    });
  });

  group('usualMealTitle', () {
    Map<String, dynamic> a(List<String> names, {String desc = 'Meal'}) => {
          'meal_description': desc,
          'food_items': [
            for (final n in names) {'name': n, 'estimated_calories': 100},
          ],
        };

    // Found by the 2026-12-12 hunt (r2usual-5): "燕麦粥, 豆浆(无糖)".
    test('items with Chinese names join with 、 and keep their width', () {
      expect(usualMealTitle(a(['燕麦粥（约250克）', '豆浆（无糖）'])),
          '燕麦粥、豆浆（无糖）');
      expect(usualMealTitle(a(['Oreo', '牛奶'])), 'Oreo、牛奶');
      expect(usualMealTitle(a(['Oatmeal (~250 g)', 'Banana'])),
          'Oatmeal, Banana');
      expect(usualMealTitle(a(['Bibimbap', '김치'])), 'Bibimbap, 김치');
      expect(usualMealTitle(a(['燕麦粥'], desc: '早餐（在家）')), '早餐（在家）');
      expect(usualMealTitle(a([])), 'Meal');
    });
  });

  group('usualPortion (T24b)', () {
    test('weights, volumes and counts are read and normalized', () {
      expect(usualPortion('Oatmeal (~250 g)'),
          const UsualPortion(UsualPortionKind.mass, 250));
      expect(usualPortion('燕麦粥（约300克）'),
          const UsualPortion(UsualPortionKind.mass, 300));
      expect(usualPortion('Steak (8 oz)')!.value, closeTo(226.8, 0.01));
      expect(usualPortion('Rice 1.5 kg')!.value, 1500);
      expect(usualPortion('Latte (12 fl oz)'),
          const UsualPortion(UsualPortionKind.volume, 12 * 29.57));
      expect(usualPortion('Milk 500 ml'),
          const UsualPortion(UsualPortionKind.volume, 500));
      expect(usualPortion('Juice (about 1 l)'),
          const UsualPortion(UsualPortionKind.volume, 1000));
      expect(usualPortion('Dumplings (6 pcs)'),
          const UsualPortion(UsualPortionKind.count, 6));
      expect(usualPortion('Pizza 2 slices'),
          const UsualPortion(UsualPortionKind.count, 2));
      expect(usualPortion('饺子（约10个）'),
          const UsualPortion(UsualPortionKind.count, 10));
    });

    test('no portion: no unit, a word that only starts like one, zero', () {
      expect(usualPortion('2 eggs'), isNull);
      expect(usualPortion('300 grapes'), isNull);
      expect(usualPortion('Oatmeal'), isNull);
      expect(usualPortion('Water (0 ml)'), isNull);
      expect(usualPortion(null), isNull);
    });

    test('compatibility', () {
      bool ok(String a, String b) =>
          usualPortionsCompatible(usualPortion(a), usualPortion(b));
      expect(ok('Oatmeal (~250 g)', 'Oatmeal (~500 g)'), isFalse);
      expect(ok('燕麦粥（约300克）', 'Oatmeal (~250 g)'), isTrue);
      expect(ok('Dumplings (6 pcs)', 'Dumplings (10 pcs)'), isFalse);
      expect(ok('Dumplings (300 g)', 'Dumplings (10 pcs)'), isTrue,
          reason: 'mass vs count says nothing');
      expect(ok('Oatmeal (~250 g)', 'Oatmeal'), isTrue,
          reason: 'one side missing');
      expect(ok('Oatmeal (~250 g)', 'Oatmeal (~325 g)'), isTrue,
          reason: '1.3x is the edge, still compatible');
    });
  });

  group('marks', () {
    final now = DateTime.utc(2026, 11, 6, 13, 40, 12, 345);
    Map<String, dynamic> marked(
            {num kcal = 350,
            num p = 12,
            num c = 50,
            num f = 14,
            Object? n,
            Object? at,
            Object? set = true}) =>
        {
          'name': 'Overnight oats',
          'estimated_calories': kcal,
          'protein_g': p,
          'carbs_g': c,
          'fat_g': f,
          'user': {
            'set': set,
            'at': at ?? '2026-11-06T13:40:12.345Z',
            'n': n ?? [350, 12, 50, 14],
            'qty': 1,
          },
        };

    test('usualStamp is UTC ISO with milliseconds', () {
      expect(usualStamp(now), '2026-11-06T13:40:12.345Z');
      expect(usualStamp(DateTime.utc(2026, 1, 2, 3, 4, 5, 6, 7)),
          '2026-01-02T03:04:05.006Z');
    });

    test('valid only while the numbers equal n', () {
      expect(usualMarkValid(marked(), now), isTrue);
      expect(usualMarkValid(marked(kcal: 350.4), now), isTrue);
      expect(usualMarkValid(marked(kcal: 351), now), isFalse);
      expect(usualMarkValid(marked(p: 12.04), now), isTrue);
      expect(usualMarkValid(marked(p: 12.1), now), isFalse);
      expect(usualMarkValid(marked(f: 0), now), isFalse);
    });

    test('a malformed mark is void', () {
      expect(usualMarkValid(marked(set: 'true'), now), isFalse);
      expect(usualMarkValid(marked(n: [350, 12, 50]), now), isFalse);
      expect(usualMarkValid(marked(n: [350, 12, 50, '14']), now), isFalse);
      expect(usualMarkValid(marked(n: 'x'), now), isFalse);
      expect(usualMarkValid(marked(at: 'yesterday'), now), isFalse);
      expect(usualMarkValid(marked(at: '2026-11-08T13:40:12.345Z'), now),
          isFalse,
          reason: 'more than a day in the future');
      expect(usualMarkValid(marked(at: '2026-11-07T13:00:00.000Z'), now),
          isTrue);
      // Without a clock, only whether the numbers are the ones the user set.
      final later = marked(at: '2026-11-08T13:40:12.345Z');
      expect(usualMarkValid(later, null), isTrue);
      expect(usualMarkValid({...later, 'fat_g': 0}, null), isFalse);
      expect(usualMarkValid(marked(at: 'yesterday'), null), isFalse);
      expect(usualMarkValid({'name': 'x', 'user': 'set'}, now), isFalse);
      expect(usualMarkValid(null, now), isFalse);
    });

    test('usualItemQty reads the mark, then the item', () {
      expect(usualItemQty({'qty': 2}), 2);
      expect(
          usualItemQty({
            'qty': 1,
            'user': {'qty': 2}
          }),
          2);
      expect(
          usualItemQty({
            'qty': 3,
            'user': {'qty': 25}
          }),
          3);
      expect(usualItemQty({'qty': '2'}), 1);
      expect(usualItemQty({}), 1);
    });

    test('usualMarksTrusted: corrected meals and the hand-typed sources', () {
      Meal m(String source, {bool corrected = false}) => Meal(
          id: 1,
          date: '2026-11-06',
          time: '07:40 AM',
          timestamp: '2026-11-06T07:40:00.000',
          source: source,
          analysis: const {},
          corrected: corrected);
      expect(usualMarksTrusted(m(MealSource.appPhoto)), isFalse);
      expect(usualMarksTrusted(m(MealSource.appWatch)), isFalse);
      expect(usualMarksTrusted(m(MealSource.appWatch, corrected: true)),
          isTrue);
      for (final s in [
        MealSource.appManual,
        MealSource.appManualPhoto,
        MealSource.manualText,
        MealSource.appRepeat,
      ]) {
        expect(usualMarksTrusted(m(s)), isTrue, reason: s);
      }
    });
  });
  group('buildUsualIndex (T28)', () {
    UsualRecord? rec(List<Meal> meals, String name, {DateTime? at}) =>
        buildUsualIndex(meals, now: at ?? now).records[usualNameKey(name)];

    test('the latest by user.at wins, not the latest meal', () {
      final older = meal(1, [
        mine('Oatmeal', [380, 12, 50, 14], at: '2026-11-05T08:00:00.000Z')
      ], date: '2026-11-02', corrected: true);
      final newer = meal(2, [
        mine('Oatmeal', [340, 12, 50, 14], at: '2026-11-01T08:00:00.000Z')
      ], date: '2026-11-06', corrected: true);
      final r = rec([newer, older], 'Oatmeal')!;
      expect(r.mealId, 1);
      expect(r.numbers.kcal, 380);
      expect(r.at, DateTime.utc(2026, 11, 5, 8));
    });

    test('day 90 is in and day 91 is out (calendar days, DST-safe)', () {
      // 23:30 on Nov 2 2026, the day after US DST ended: under
      // TZ=America/Chicago, Duration(days: 89) lands on Aug 6 and drops
      // day 90 (Aug 5). The window is counted in calendar days.
      final late = DateTime(2026, 11, 2, 23, 30);
      expect(usualWindowStart(late), '2026-08-05');
      Meal on(int id, String date, String name) => meal(
          id, [mine(name, [350, 12, 50, 14], at: '${date}T08:00:00.000Z')],
          date: date, corrected: true);
      final index = buildUsualIndex(
          [on(1, '2026-08-05', 'Oatmeal'), on(2, '2026-08-04', 'Granola')],
          now: late);
      expect(index.records.containsKey('oatmeal'), isTrue);
      expect(index.records.containsKey('granola'), isFalse);
      expect(usualWindowStart(now), '2026-08-10');
    });

    test('not sources: published items, leftover meals, untrusted marks, '
        'void marks, qty-2 rows', () {
      final published = meal(1, [
        {...mine('Burrito bowl', [1050, 50, 110, 40]), 'published': true}
      ], date: '2026-11-03', corrected: true);
      final leftover = meal(2, [mine('Fried rice', [600, 12, 80, 20])],
          date: '2026-11-03', corrected: true,
          extra: {'leftover': {'original': {}}});
      // P9: a valid mark on an uncorrected photo meal is a model's claim.
      final untrusted = meal(3, [mine('Latte', [190, 8, 18, 9])],
          date: '2026-11-03', source: MealSource.appWatch);
      // P7: the numbers moved under the mark (a lookup, a deduction).
      final voided = meal(4, [
        item('Bagel', 290, p: 11, c: 56, f: 2, user: mark([250, 9, 48, 1]))
      ], date: '2026-11-03', corrected: true);
      // P1: a qty-2 correction says nothing about one.
      final twice = meal(5, [mine('Taco', [340, 14, 30, 18], qty: 2)],
          date: '2026-11-03', corrected: true);
      final index = buildUsualIndex(
          [published, leftover, untrusted, voided, twice],
          now: now);
      expect(index.records, isEmpty);
    });

    test('sources: hand-typed unmarked items, and describe-preview marks', () {
      final manual = meal(1, [item('Toast with jam', 210, p: 5, c: 38, f: 4)],
          date: '2026-11-04', source: MealSource.appManual);
      final manualPhoto = meal(2, [item('Dal', 320, p: 16, c: 40, f: 9)],
          date: '2026-11-04', source: MealSource.appManualPhoto);
      final described = meal(3, [mine('Green tea latte', [180, 6, 26, 5])],
          date: '2026-11-04', source: MealSource.manualText);
      // An unmarked item of a model's meal is not the user's.
      final model = meal(4, [item('Pho', 450)],
          date: '2026-11-04', source: MealSource.manualText);
      final index = buildUsualIndex(
          [manual, manualPhoto, described, model],
          now: now);
      expect(index.records.keys.toSet(),
          {'jam toast', 'dal', 'green latte tea'});
      final t = index.records['jam toast']!;
      expect(t.numbers, (kcal: 210, p: 5, c: 38, f: 4));
      expect(t.at, DateTime.parse('2026-11-04T08:00:00.000'),
          reason: 'an unmarked hand-typed row dates from the meal');
    });

    // Found by test/fuzz/usual_logic_fuzz_test.dart (seed 20291129): the
    // timestamp of a hand-typed meal is its numbers' `at`. Stamped ahead
    // of the clock it outranked every number the user set since, and a
    // re-log copied it into a mark that was void.
    test('a hand-typed meal stamped more than a day ahead teaches nothing '
        'until the clock catches up', () {
      Meal typed(String timestamp) => Meal(
            id: 1,
            date: '2026-11-05',
            time: '08:00 AM',
            timestamp: timestamp,
            source: MealSource.appManual,
            analysis: {
              'is_food': true,
              'meal_description': 'Toast',
              'total_calories': 210,
              'food_items': [item('Toast with jam', 210, p: 5, c: 38, f: 4)],
            },
          );
      // The phone's clock was a week ahead when it was typed.
      final ahead = typed('2026-11-14T08:00:00.000');
      expect(buildUsualIndex([ahead], now: now).records, isEmpty);
      // Within a day (a flight west): it teaches, like a mark that far
      // ahead.
      expect(
          buildUsualIndex([typed('2026-11-08T08:00:00.000')], now: now)
              .records
              .keys,
          ['jam toast']);
      // And the week-ahead one does once the clock is there.
      expect(
          buildUsualIndex([ahead], now: DateTime(2026, 11, 13, 12))
              .records
              .keys,
          ['jam toast']);
    });

    test('a hand-typed meal fixed by chat teaches only its marked rows', () {
      // A chat fix keeps the source and drops every mark, and the text
      // model re-estimated every item: its unmarked rows are not yours.
      final chatFixed = meal(1, [
        item('Oatmeal', 520, p: 18, c: 80, f: 16),
        item('Banana', 105, p: 1, c: 27, f: 0),
      ], date: '2026-11-04', source: MealSource.appManual, corrected: true);
      final chatFixedPhoto = meal(2, [item('Dal', 320, p: 16, c: 40, f: 9)],
          date: '2026-11-04',
          source: MealSource.appManualPhoto,
          corrected: true);
      // An editor save of such a meal marks the rows the user set.
      final edited = meal(3, [mine('Toast with jam', [210, 5, 38, 4])],
          date: '2026-11-04', source: MealSource.appManual, corrected: true);
      final index =
          buildUsualIndex([chatFixed, chatFixedPhoto, edited], now: now);
      expect(index.records.keys.toSet(), {'jam toast'});
    });

    test('a row under 10 kcal is no record, so it never shadows or re-logs',
        () {
      // A blank row on a new hand-typed meal is stored unmarked as 0/0/0/0;
      // a marked 5 kcal row is under the offer minimum too.
      final blank = meal(1, [item('Toast', 0, p: 0, c: 0, f: 0)],
          date: '2026-11-04', source: MealSource.appManual);
      final tiny = meal(2, [mine('Black coffee', [5, 0, 1, 0])],
          date: '2026-11-04', corrected: true);
      expect(buildUsualIndex([blank, tiny], now: now).records, isEmpty);
      // The user's real toast from earlier still stands behind the blank.
      final real = meal(3, [mine('Toast', [120, 4, 20, 2])],
          date: '2026-11-02', corrected: true);
      final r = buildUsualIndex([real, blank], now: now).records['toast']!;
      expect((r.mealId, r.numbers.kcal), (3, 120));
    });

    test('kcal-only at kcal >= 50 with zero macros (P8)', () {
      final index = buildUsualIndex([
        meal(1, [item('Cola', 140, p: 0, c: 0, f: 0)],
            date: '2026-11-04', source: MealSource.appManual),
        meal(2, [item('Gum', 49, p: 0, c: 0, f: 0)],
            date: '2026-11-04', source: MealSource.appManual),
        meal(3, [item('Juice', 120, p: 0, c: 28, f: 0)],
            date: '2026-11-04', source: MealSource.appManual),
      ], now: now);
      expect(index.records['cola']!.kcalOnly, isTrue);
      expect(index.records['gum']!.kcalOnly, isFalse);
      expect(index.records['juice']!.kcalOnly, isFalse);
    });

    test('the record portion is the AI name\'s guess', () {
      final r = rec([
        learned(
            it: mine('Overnight oats', [350, 12, 50, 14],
                aiName: 'Oatmeal (~250 g)'))
      ], 'Overnight oats')!;
      expect(r.portion, const UsualPortion(UsualPortionKind.mass, 250));
      expect(r.aiName, 'Oatmeal (~250 g)');
    });
  });

  group('aliases (T28b)', () {
    Map<String, dynamic> renamed() => mine('Overnight oats', [350, 12, 50, 14],
        aiName: 'Oatmeal (~250 g)');

    test('one rename gives no match through ai_name', () {
      expect(offer([learned(it: renamed()), photo()], photo()), isNull);
    });

    test('the same rename on 2 meals gives a match flagged viaAlias', () {
      final a = learned(id: 1, it: renamed());
      final b = meal(3, [renamed()],
          date: '2026-11-04', source: MealSource.appPhoto, corrected: true);
      final o = offer([a, b, photo()], photo())!;
      expect(o.items.single.viaAlias, isTrue);
      expect(o.items.single.learnedName, 'Overnight oats');
      expect(o.items.single.name, 'Oatmeal');
      expect(o.items.single.mine, (kcal: 350, p: 12, c: 50, f: 14));
      expect(buildUsualIndex([a, b], now: now).aliases,
          {'oatmeal': 'oat overnight'});
    });

    test('the newer of the direct record and the alias target wins', () {
      final a = learned(id: 1, it: renamed());
      final b = meal(3, [renamed()],
          date: '2026-11-04', source: MealSource.appPhoto, corrected: true);
      // This morning's Use through the alias wrote the user's 350 on an
      // AI-named row: a direct record under "oatmeal".
      final used = meal(4, [
        mine('Oatmeal (~260 g)', [350, 12, 50, 14],
            at: '2026-11-07T13:00:00.000Z')
      ], time: '07:00 AM', source: MealSource.appWatch, corrected: true);
      // Later today the user sets new numbers for their overnight oats.
      final newer = meal(5, [
        mine('Overnight oats', [420, 14, 60, 16],
            at: '2026-11-07T19:30:00.000Z', aiName: 'Oatmeal (~250 g)')
      ], time: '01:30 PM', source: MealSource.appPhoto, corrected: true);
      final p = photo(id: 6);
      final o = offer([a, b, used, newer, p], p)!;
      expect(
          (
            mine: o.items.single.mine.kcal,
            learned: o.items.single.learnedName,
            viaAlias: o.items.single.viaAlias,
          ),
          (mine: 420, learned: 'Overnight oats', viaAlias: true));
      // And a direct record newer than the alias target still wins.
      final usedLater = meal(4, [
        mine('Oatmeal (~260 g)', [380, 12, 50, 14],
            at: '2026-11-07T20:00:00.000Z')
      ], time: '07:00 AM', source: MealSource.appWatch, corrected: true);
      final o2 = offer([a, b, usedLater, newer, p], p)!;
      expect((o2.items.single.mine.kcal, o2.items.single.viaAlias),
          (380, false));
    });

    test('one rename plus its re-log confirms no alias', () {
      // P4/D24: a re-log copies the rename it was logged from; it is not a
      // second rename.
      final typed = meal(1, [item('Overnight oats', 350, p: 12, c: 50, f: 14)],
          date: '2026-11-02', source: MealSource.appManual);
      final renamedOnce = meal(2, [renamed()],
          date: '2026-11-03', source: MealSource.appPhoto, corrected: true);
      final index = buildUsualIndex([typed, renamedOnce], now: now);
      final row = usualMealList(index,
              now: now, choices: UsualChoicesView.empty)
          .more
          .single;
      expect(row.template.id, 2);
      final relog = Meal(
          id: 3,
          date: today,
          time: '12:30 PM',
          timestamp: '${today}T12:30:00.000',
          source: MealSource.appRepeat,
          analysis: usualLogAnalysis(row, index, now: now));
      expect(
          ((relog.analysis['food_items'] as List).single as Map)['user']
              ['ai_name'],
          'Oatmeal (~250 g)',
          reason: 'the re-log carries the rename');
      expect(buildUsualIndex([typed, renamedOnce, relog], now: now).aliases,
          isEmpty);
      expect(offer([typed, renamedOnce, relog, photo()], photo()), isNull,
          reason: 'no alias, so the AI-named photo gets nothing');
    });

    test('an AI name renamed to two foods twice each gives no alias', () {
      Meal m(int id, String name, String date) => meal(
          id,
          [mine(name, [350, 12, 50, 14], aiName: 'Oatmeal (~250 g)')],
          date: date,
          source: MealSource.appPhoto,
          corrected: true);
      final meals = [
        m(1, 'Overnight oats', '2026-11-01'),
        m(3, 'Overnight oats', '2026-11-02'),
        m(4, 'Porridge', '2026-11-03'),
        m(5, 'Porridge', '2026-11-04'),
      ];
      expect(buildUsualIndex(meals, now: now).aliases, isEmpty);
      expect(offer([...meals, photo()], photo()), isNull);
    });
  });

  group('usualOfferFor (T29)', () {
    test('the base fixture gets an offer', () {
      final o = offer([learned(), photo()], photo())!;
      expect(o.mealId, 2);
      final it = o.items.single;
      expect(it.index, 0);
      expect(it.key, 'oatmeal');
      expect(it.ai, (kcal: 300, p: 10, c: 54, f: 6));
      expect(it.mine, (kcal: 350, p: 12, c: 50, f: 14));
      expect(it.kcalOnly, isFalse);
      expect(it.viaAlias, isFalse);
      expect(it.fromMealId, 1);
      expect(it.fromDate, '2026-11-03');
      expect(it.mineAt, DateTime.utc(2026, 11, 3, 8));
      expect(o.beforeKcal, 300);
      expect(o.afterKcal, 350);
    });

    group('meal gates', () {
      UsualOffer? flipped(Meal m,
              {bool lookupTakesIt = false,
              UsualChoicesView choices = UsualChoicesView.empty}) =>
          offer([learned(), m], m,
              lookupTakesIt: lookupTakesIt, choices: choices);
      Meal with_(Map<String, dynamic> a, {String? source, String? date,
              bool corrected = false}) =>
          Meal(
              id: 2,
              date: date ?? today,
              time: '07:40 AM',
              timestamp: '${today}T07:40:00.000',
              source: source ?? MealSource.appWatch,
              corrected: corrected,
              analysis: {...photo().analysis, ...a});

      test('1. a photo source (app_photo or app_watch)', () {
        expect(flipped(with_({}, source: MealSource.appPhoto)), isNotNull);
        for (final s in [
          MealSource.appManual,
          MealSource.appManualPhoto,
          MealSource.manualText,
          MealSource.appRepeat,
        ]) {
          expect(flipped(with_({}, source: s)), isNull, reason: s);
        }
      });
      test('2. dated today', () {
        expect(flipped(with_({}, date: '2026-11-06')), isNull);
      });
      test('3. not corrected', () {
        expect(flipped(with_({}, corrected: true)), isNull);
      });
      test('4. a food meal', () {
        expect(flipped(with_({'is_food': false})), isNull);
      });
      test('5. no leftover block', () {
        expect(flipped(with_({'leftover': {'original': {}}})), isNull);
      });
      test('6. a whole plate (or no portion state)', () {
        expect(flipped(with_({'portion_state': 'partial'})), isNull);
        expect(flipped(with_({'portion_state': 'shared'})), isNull);
        expect(flipped(with_({'portion_state': null})), isNotNull);
      });
      test('7. not a high-confidence estimate', () {
        expect(flipped(with_({'estimate_confidence': 'high'})), isNull);
        expect(flipped(with_({'estimate_confidence': 'low'})), isNotNull);
      });
      test('8. not a meal the restaurant lookup takes', () {
        expect(flipped(photo(), lookupTakesIt: true), isNull);
      });
      test('9. no live applied or suggested assist block', () {
        final block = {
          'v': kAssistVersion,
          'status': 'suggested',
          'matches': [
            {
              'item_index': 0,
              'before': {
                'estimated_calories': 300,
                'protein_g': 10,
                'carbs_g': 54,
                'fat_g': 6,
              },
            }
          ],
        };
        final live = with_({'assist': block});
        expect(assistStampValid(live.analysis), isTrue);
        expect(flipped(live), isNull);
        // A stale block (the numbers moved since) does not hold the meal.
        final stale = with_({
          'assist': {
            ...block,
            'matches': [
              {
                'item_index': 0,
                'before': {'estimated_calories': 280},
              }
            ],
          }
        });
        expect(assistStampValid(stale.analysis), isFalse);
        expect(flipped(stale), isNotNull);
      });
      test('10. no chain merchant', () {
        expect(flipped(with_({'order_merchant': 'Chipotle'})), isNull);
        expect(flipped(with_({'order_merchant': 'Joe\'s Diner'})), isNotNull);
      });
      test('11. not declined', () {
        final declined = UsualChoicesView(declined: [
          UsualDecline(
              mealId: 2, hideId: usualHideId('oatmeal'), at: now),
        ]);
        expect(flipped(photo(), choices: declined), isNull);
        final other = UsualChoicesView(declined: [
          UsualDecline(
              mealId: 9, hideId: usualHideId('oatmeal'), at: now),
        ]);
        expect(flipped(photo(), choices: other), isNotNull);
      });
    });

    group('item gates', () {
      test('1. a key with a record from another meal', () {
        expect(offer([learned(), photo(it: item('Snack', 300))],
            photo(it: item('Snack', 300))), isNull);
        expect(offer([learned(), photo(it: item('Granola', 300))],
            photo(it: item('Granola', 300))), isNull);
        // Numbers learned only from this same meal are never offered back.
        final self = learned(id: 2);
        expect(
            usualOfferFor(photo(), buildUsualIndex([self], now: now),
                now: now,
                lookupTakesIt: false,
                choices: UsualChoicesView.empty),
            isNull);
      });
      test('2. not muted', () {
        UsualDecline d(int m, DateTime at) =>
            UsualDecline(mealId: m, hideId: usualHideId('oatmeal'), at: at);
        final after = DateTime.utc(2026, 11, 4);
        expect(
            offer([learned(), photo()], photo(),
                choices: UsualChoicesView(declined: [d(5, after), d(6, after)])),
            isNull);
        expect(
            offer([learned(), photo()], photo(),
                choices: UsualChoicesView(declined: [d(5, after)])),
            isNotNull,
            reason: 'one decline does not mute');
      });
      test('3. no chain brand on the item', () {
        final branded =
            photo(it: item('Oatmeal (~260 g)', 300, extra: {'brand': 'Starbucks'}));
        expect(offer([learned(), branded], branded), isNull);
        final local = photo(
            it: item('Oatmeal (~260 g)', 300, extra: {'brand': 'Mom\'s'}));
        expect(offer([learned(), local], local), isNotNull);
      });
      test('4. not published', () {
        final p = photo(
            it: item('Oatmeal (~260 g)', 300, extra: {'published': true}));
        expect(offer([learned(), p], p), isNull);
      });
      test('5. qty 1', () {
        final two = photo(it: item('Oatmeal (~260 g)', 300, qty: 2));
        expect(offer([learned(), two], two), isNull);
      });
      test('6. compatible portions: a 250 g record, a 500 g photo', () {
        final big = photo(it: item('Oatmeal (~500 g)', 300));
        expect(offer([learned(), big], big), isNull);
      });
      test('7. both kcal at least 10', () {
        // Isolated from the other gates: a 6 g protein difference.
        Meal rec(List<num> n) => learned(it: mine('Black coffee', n));
        final cup = photo(it: item('Black coffee', 9, p: 0, c: 0, f: 0));
        expect(offer([rec([9, 6, 0, 0]), cup], cup), isNull);
        final cup12 = photo(it: item('Black coffee', 12, p: 0, c: 0, f: 0));
        expect(offer([rec([8, 6, 0, 0]), cup12], cup12), isNull);
        expect(offer([rec([12, 6, 0, 0]), cup12], cup12), isNotNull);
      });
      test('8. the ratio within 0.4-2.5', () {
        Meal rec(num k) => learned(it: mine('Oatmeal (~250 g)', [k, 12, 50, 14]));
        expect(offer([rec(760), photo()], photo()), isNull);
        expect(offer([rec(740), photo()], photo()), isNotNull);
        expect(offer([rec(110), photo()], photo()), isNull);
        expect(offer([rec(130), photo()], photo()), isNotNull);
      });
      test('9. a difference worth a tap', () {
        Meal rec(List<num> n) => learned(it: mine('Oatmeal (~250 g)', n));
        // max(20, 10% of 300) = 30 kcal.
        expect(offer([rec([329, 10, 54, 6]), photo()], photo()), isNull);
        expect(offer([rec([330, 10, 54, 6]), photo()], photo()), isNotNull);
        // Or a 5 g macro.
        expect(offer([rec([300, 14.9, 54, 6]), photo()], photo()), isNull);
        expect(offer([rec([300, 15, 54, 6]), photo()], photo()), isNotNull);
      });
    });

    test('a qty-2 corrected row gives no offer on a qty-1 photo (P1)', () {
      final two = learned(it: mine('Oatmeal (~250 g)', [700, 24, 100, 28], qty: 2));
      expect(offer([two, photo()], photo()), isNull);
    });

    test('a kcal-only record keeps the AI macros and ignores a 25 g carb '
        'difference (P8)', () {
      final cola = learned(it: mine('Oatmeal (~250 g)', [350, 0, 0, 0]));
      final o = offer([cola, photo()], photo())!;
      expect(o.items.single.kcalOnly, isTrue);
      expect(o.items.single.mine, (kcal: 350, p: 10, c: 54, f: 6));
      final close = learned(it: mine('Oatmeal (~250 g)', [310, 0, 0, 0]));
      final carbs = photo(it: item('Oatmeal (~260 g)', 300, c: 25));
      expect(offer([close, carbs], carbs), isNull,
          reason: 'a 10 kcal difference, and the macro trigger is off');
    });

    test('macroOnly: offered on a macro difference alone, kcal under the '
        'threshold', () {
      // 305 vs 300 kcal is under max(20, 10 %); protein 25 vs 10 g is not.
      final macro = offer([
        learned(it: mine('Oatmeal (~250 g)', [305, 25, 30, 6])),
        photo(),
      ], photo())!;
      expect(macro.items.single.macroOnly, isTrue);
      expect(offer([learned(), photo()], photo())!.items.single.macroOnly,
          isFalse);
      // The kcal threshold is the gate's own: 30 kcal on a 300 kcal item.
      final edge = offer([
        learned(it: mine('Oatmeal (~250 g)', [330, 25, 30, 6])),
        photo(),
      ], photo())!;
      expect(edge.items.single.macroOnly, isFalse);
      final under = offer([
        learned(it: mine('Oatmeal (~250 g)', [329, 25, 30, 6])),
        photo(),
      ], photo())!;
      expect(under.items.single.macroOnly, isTrue);
    });

    test('several items are offered together, indices from safeFoodItems', () {
      final both = meal(1, [
        mine('Oatmeal (~250 g)', [350, 12, 50, 14]),
        mine('Latte', [190, 8, 18, 9]),
      ], date: '2026-11-03', source: MealSource.appPhoto, corrected: true);
      final p = Meal(
          id: 2,
          date: today,
          time: '07:40 AM',
          timestamp: '${today}T07:40:00.000',
          source: MealSource.appWatch,
          analysis: {
            ...photo().analysis,
            'total_calories': 450,
            'food_items': [
              'not a map',
              item('Latte', 150, p: 8, c: 18, f: 9),
              item('Toast', 100),
              item('Oatmeal (~260 g)', 300),
            ],
          });
      final o = offer([both, p], p)!;
      expect([for (final i in o.items) i.index], [0, 2]);
      expect(o.afterKcal, 450 + 40 + 50);
    });
  });

  group('applyUsualOffer and revertUsualOffer (T30)', () {
    final at = DateTime.utc(2026, 11, 7, 18, 30, 1, 250);
    Meal mismatched() => Meal(
        id: 2,
        date: today,
        time: '07:40 AM',
        timestamp: '${today}T07:40:00.000',
        source: MealSource.appWatch,
        analysis: {
          ...photo().analysis,
          'total_calories': 420, // the items sum to 400
          'total_protein_g': 15.04,
          'food_items': [
            item('Oatmeal (~260 g)', 300,
                user: {'ai_name': 'Porridge', 'qty': 1}),
            item('Banana', 100, p: 1, c: 27, f: 0, extra: {'brand': ''}),
          ],
          'notes': 'kept',
        });

    test('afterKcal is the stored total plus the deltas', () {
      final o = offer([learned(), mismatched()], mismatched())!;
      expect(o.beforeKcal, 420);
      expect(o.afterKcal, 470);
    });

    test('Use writes the numbers, the mark and the moved totals', () {
      final m = mismatched();
      final o = offer([learned(), m], m)!;
      final out = applyUsualOffer(m.analysis, o, now: at)!;
      final items = out['food_items'] as List;
      expect(items[0], {
        'name': 'Oatmeal (~260 g)',
        'estimated_calories': 350,
        'protein_g': 12,
        'carbs_g': 50,
        'fat_g': 14,
        'user': {
          'set': true,
          'at': '2026-11-07T18:30:01.250Z',
          'n': [350, 12, 50, 14],
          'qty': 1,
          'ai_name': 'Porridge',
        },
      });
      expect(items[1], (m.analysis['food_items'] as List)[1]);
      expect(out['total_calories'], o.afterKcal);
      expect(out['total_protein_g'], 17);
      expect(out['total_carbs_g'], 50);
      expect(out['total_fat_g'], 14);
      expect(out['notes'], 'kept');
      expect(out['meal_description'], 'Breakfast');
      expect(usualMarkValid(items[0], at), isTrue);
      expect((m.analysis['food_items'] as List)[0]['estimated_calories'], 300,
          reason: 'the input is never edited in place');
    });

    test('a kcal-only record changes only kcal, and writes no set mark', () {
      // Updated on purpose (fix D2): a set mark here vouched for the AI's
      // macros as the user's, so the next record was no longer kcal-only
      // and those macros were offered later. Like the kcal-only re-log,
      // Use keeps only what vouches for no number.
      final m = photo();
      final o = offer([learned(it: mine('Oatmeal (~250 g)', [350, 0, 0, 0])), m],
          m)!;
      final out = applyUsualOffer(m.analysis, o, now: at)!;
      final it = (out['food_items'] as List).single as Map;
      expect(it['estimated_calories'], 350);
      expect([it['protein_g'], it['carbs_g'], it['fat_g']], [10, 54, 6]);
      expect(it.containsKey('user'), isFalse);
      expect(out['total_protein_g'], 10);
      final undo = UsualUndo(before: m.analysis, after: out, indices: [0]);
      expect(revertUsualOffer(out, undo), m.analysis);
    });

    test('a kcal-only Use keeps the AI\'s old name, with no set', () {
      final m = mismatched();
      final o = offer([learned(it: mine('Oatmeal (~250 g)', [350, 0, 0, 0])), m],
          m)!;
      expect(o.items.single.kcalOnly, isTrue);
      final out = applyUsualOffer(m.analysis, o, now: at)!;
      final it = (out['food_items'] as List)[0] as Map;
      expect(it['estimated_calories'], 350);
      expect(it['user'], {'qty': 1, 'ai_name': 'Porridge'});
      expect(usualMarkValid(it, at), isFalse);
    });

    test('null on a leftover meal, or once the shown AI numbers moved', () {
      final m = photo();
      final o = offer([learned(), m], m)!;
      expect(
          applyUsualOffer({...m.analysis, 'leftover': {'original': {}}}, o,
              now: at),
          isNull);
      final moved = {
        ...m.analysis,
        'food_items': [item('Oatmeal (~260 g)', 310)],
      };
      expect(applyUsualOffer(moved, o, now: at), isNull);
    });

    test('revert restores exactly, and is null once an item changed', () {
      final m = mismatched();
      final o = offer([learned(), m], m)!;
      final after = applyUsualOffer(m.analysis, o, now: at)!;
      final undo = UsualUndo(
          before: m.analysis, after: after, indices: [0]);
      final back = revertUsualOffer(after, undo)!;
      expect(back, m.analysis);

      final edited = {
        ...after,
        'food_items': [
          {...(after['food_items'] as List)[0] as Map, 'estimated_calories': 360},
          (after['food_items'] as List)[1],
        ],
      };
      expect(revertUsualOffer(edited, undo), isNull);
      final remarked = {
        ...after,
        'food_items': [
          {
            ...(after['food_items'] as List)[0] as Map,
            'user': mark([350, 12, 50, 14], at: '2026-11-07T19:00:00.000Z'),
          },
          (after['food_items'] as List)[1],
        ],
      };
      expect(revertUsualOffer(remarked, undo), isNull,
          reason: 'a newer mark is a newer edit');
    });

    test('revert moves the totals back by the delta once they changed', () {
      final m = mismatched();
      final o = offer([learned(), m], m)!;
      final after = applyUsualOffer(m.analysis, o, now: at)!;
      final undo = UsualUndo(before: m.analysis, after: after, indices: [0]);
      final back = revertUsualOffer({...after, 'total_calories': 500}, undo)!;
      expect(back['total_calories'], 450);
      expect((back['food_items'] as List)[0],
          (m.analysis['food_items'] as List)[0]);
    });

    // r171 C41: Use moved a total the reply left out from 0, and a total
    // far below its items past 0: the meal read −250 kcal under a 450 kcal
    // item, and Today took 250 off the day.
    group('a total that is missing or far below its items', () {
      Meal friedRice({Map<String, Object?> totals = const {}}) => Meal(
          id: 2,
          date: today,
          time: '07:40 AM',
          timestamp: '${today}T07:40:00.000',
          source: MealSource.appPhoto,
          analysis: {
            ...photo().analysis,
            'food_items': [item('Fried rice', 700, p: 14, c: 90, f: 28)],
          }
            ..removeWhere((k, _) => k.startsWith('total_'))
            ..addAll(totals));
      Meal learnedRice() =>
          learned(it: mine('Fried rice', [450, 12, 60, 16]));

      test('a missing total is its items\' sum: Use writes the sums after '
          'the change, and the undo takes them away again', () {
        for (final missing in const <Map<String, Object?>>[
          {},
          {'total_calories': 'about 700', 'total_protein_g': null},
        ]) {
          final m = friedRice(totals: missing);
          final o = offer([learnedRice(), m], m)!;
          expect((o.beforeKcal, o.afterKcal), (700, 450), reason: '$missing');
          final out = applyUsualOffer(m.analysis, o, now: at)!;
          expect(
              [
                out['total_calories'],
                out['total_protein_g'],
                out['total_carbs_g'],
                out['total_fat_g'],
              ],
              [450, 12, 60, 16],
              reason: '$missing');
          final undo = UsualUndo(before: m.analysis, after: out, indices: [0]);
          expect(revertUsualOffer(out, undo), m.analysis, reason: '$missing');
        }
      });

      test('a missing macro total a kcal-only Use does not move stays '
          'missing', () {
        final m = friedRice();
        final o = offer(
            [learned(it: mine('Fried rice', [450, 0, 0, 0])), m], m)!;
        expect(o.items.single.kcalOnly, isTrue);
        final out = applyUsualOffer(m.analysis, o, now: at)!;
        expect(out['total_calories'], 450);
        for (final k in ['total_protein_g', 'total_carbs_g', 'total_fat_g']) {
          expect(out.containsKey(k), isFalse, reason: k);
        }
      });

      test('a total far below its items never goes below 0', () {
        final m = friedRice(totals: {
          'total_calories': 135,
          'total_protein_g': 10,
          'total_carbs_g': 54,
          'total_fat_g': 6,
        });
        final o = offer([learnedRice(), m], m)!;
        expect((o.beforeKcal, o.afterKcal), (135, 0));
        final out = applyUsualOffer(m.analysis, o, now: at)!;
        expect(
            [
              out['total_calories'],
              out['total_protein_g'],
              out['total_carbs_g'],
              out['total_fat_g'],
            ],
            [0, 8, 24, 0]);
        final undo = UsualUndo(before: m.analysis, after: out, indices: [0]);
        expect(revertUsualOffer(out, undo), m.analysis);
        // An offer is never told to write less than 0, whoever builds it
        // (UsualFoods checks the shown offer against a new one).
        expect(
            UsualOffer(
                    mealId: 2, items: o.items, beforeKcal: 135, afterKcal: -115)
                .afterKcal,
            0);
      });
    });

    // Found in review of r2usual-1 (P1, option c: the Use write path). A
    // reply that quoted an item's macros ("12") counts them in its numeric
    // totals; offers and sums read them as 0. Use moved the totals by the
    // whole numbers it wrote, so the macro totals doubled.
    group('an item whose numbers the reply quoted', () {
      const quoted = {'protein_g': '12', 'carbs_g': '50', 'fat_g': '14'};
      Meal shot(num kcal) => meal(
          2, [item('Oatmeal (~260 g)', kcal, extra: quoted)],
          extra: const {
            'total_protein_g': 12,
            'total_carbs_g': 50,
            'total_fat_g': 14,
          });
      List<Object?> totalsOf(Map<String, dynamic> a) => [
            a['total_calories'],
            a['total_protein_g'],
            a['total_carbs_g'],
            a['total_fat_g'],
          ];

      test('Use moves the totals by what the numbers moved, read as stored, '
          'and so does its undo', () {
        final m = shot(300);
        final o = offer([learned(), m], m)!;
        final out = applyUsualOffer(m.analysis, o, now: at)!;
        expect(totalsOf(out), [350, 12, 50, 14],
            reason: 'the totals counted the quoted macros already');
        final it = (out['food_items'] as List).single as Map;
        expect([
          it['estimated_calories'],
          it['protein_g'],
          it['carbs_g'],
          it['fat_g'],
        ], [350, 12, 50, 14]);
        expect(usualMarkValid(it, at), isTrue);
        final undo = UsualUndo(before: m.analysis, after: out, indices: [0]);
        expect(revertUsualOffer(out, undo), m.analysis);
        // The totals moved since: the undo moves them back by the same
        // reading, so the macro totals stay.
        final back = revertUsualOffer({...out, 'total_calories': 400}, undo)!;
        expect(totalsOf(back), [350, 12, 50, 14]);
        expect((back['food_items'] as List).single,
            (m.analysis['food_items'] as List).single);
      });

      test('a kcal-only Use leaves the quoted macros and their totals', () {
        final m = shot(300);
        final o = offer(
            [learned(it: mine('Oatmeal (~250 g)', [350, 0, 0, 0])), m], m)!;
        expect(o.items.single.kcalOnly, isTrue);
        final out = applyUsualOffer(m.analysis, o, now: at)!;
        expect(totalsOf(out), [350, 12, 50, 14]);
        final it = (out['food_items'] as List).single as Map;
        expect([it['protein_g'], it['carbs_g'], it['fat_g']],
            ['12', '50', '14']);
        final undo = UsualUndo(before: m.analysis, after: out, indices: [0]);
        expect(totalsOf(revertUsualOffer({...out, 'total_calories': 400}, undo)!),
            [350, 12, 50, 14]);
      });

      test('a total the reply left out moves from its items\' sum, a quoted '
          'number read as stored', () {
        // No totals at all. The fried rice's macros are quoted, and so is
        // the iced tea's kcal (offered nothing). Use: fried rice 700 → 450.
        final m = Meal(
            id: 2,
            date: today,
            time: '07:40 AM',
            timestamp: '${today}T07:40:00.000',
            source: MealSource.appPhoto,
            analysis: {
              ...photo().analysis,
              'food_items': [
                item('Fried rice', 700,
                    extra: const {
                      'protein_g': '14',
                      'carbs_g': '90',
                      'fat_g': '28',
                    }),
                item('Iced tea', 0,
                    p: 0, c: 0, f: 0, extra: const {'estimated_calories': '90'}),
              ],
            }..removeWhere((k, _) => k.startsWith('total_')));
        final o = offer(
            [learned(it: mine('Fried rice', [450, 12, 60, 16])), m], m)!;
        expect([for (final i in o.items) i.index], [0]);
        expect((o.beforeKcal, o.afterKcal), (790, 540));
        final out = applyUsualOffer(m.analysis, o, now: at)!;
        expect(totalsOf(out), [540, 12, 60, 16]);
        final undo = UsualUndo(before: m.analysis, after: out, indices: [0]);
        expect(revertUsualOffer(out, undo), m.analysis);
      });

      test('a macro-only offer the quoted numbers made still leaves the '
          'totals as they were', () {
        final m = shot(350);
        final o = offer([learned(), m], m)!;
        expect(o.items.single.macroOnly, isTrue,
            reason: 'offers read "12" as 0 until the owner decides P1');
        final out = applyUsualOffer(m.analysis, o, now: at)!;
        expect(totalsOf(out), [350, 12, 50, 14]);
      });
    });

    // RC 1.6.0 (gate): Use on the oatmeal, then a lookup applied to the
    // Big Mac of the same meal, then the Use's Undo. Moving the totals
    // under the lookup's stamp took away its Undo and "Use AI estimate"
    // and left the Big Mac published for good.
    test('revert is null when it would break a lookup applied since', () {
      final bigMac = bigMacAnalysis();
      final mac = (bigMac['food_items'] as List).single as Map<String, dynamic>;
      Map<String, dynamic> withOatmeal(Map<String, dynamic> oatmeal) => {
            ...bigMac,
            'food_items': [mac, oatmeal],
            'total_calories': 540 + (oatmeal['estimated_calories'] as num),
            'total_protein_g': 24 + (oatmeal['protein_g'] as num),
            'total_carbs_g': 44 + (oatmeal['carbs_g'] as num),
            'total_fat_g': 30 + (oatmeal['fat_g'] as num),
          };
      final before = withOatmeal(item('Oatmeal', 300));
      final afterUse = withOatmeal(item('Oatmeal', 350,
          p: 12, c: 55, f: 8, user: mark([350, 12, 55, 8])));
      final undo = UsualUndo(before: before, after: afterUse, indices: [1]);
      expect(revertUsualOffer(afterUse, undo), before,
          reason: 'control: with no lookup the Use is undone');

      final applied =
          applyAssist(afterUse, decideFixture(afterUse, bigMacFound()))!;
      expect(assistStampValid(applied), isTrue);
      expect(revertUsualOffer(applied, undo), isNull);
    });
  });
  group('My usual foods: keys and ranking (T37)', () {
    Meal logged(int id, String title, String food, String date, String time,
            {String source = MealSource.appWatch}) =>
        meal(id, [item(food, 300)],
            date: date, time: time, description: title, source: source);

    test('usualMealKey: the sorted multiset of item keys', () {
      final index = buildUsualIndex(const [], now: now);
      Map<String, dynamic> a(List<Map<String, dynamic>> items,
              {String desc = 'Breakfast'}) =>
          {'is_food': true, 'meal_description': desc, 'food_items': items};
      expect(usualMealKey(a([item('Latte', 1), item('Toast', 1)]), index),
          usualMealKey(a([item('Toast', 1), item('Latte', 1)]), index));
      expect(usualMealKey(a([item('Egg', 1), item('Egg', 1)]), index),
          'egg + egg');
      expect(usualMealKey(a([item('Egg', 1)]), index), 'egg');
      expect(usualMealKey(a([], desc: 'Green smoothie'), index),
          'd:green smoothy');
      expect(usualMealKey(a([], desc: 'Green smoothies'), index),
          'd:green smoothy');
      expect(usualMealKey(a([item('Latte', 1), item('Snack', 1)]), index),
          isNull,
          reason: 'any item without a key: never listed');
      expect(usualMealKey(a([], desc: 'Meal'), index), isNull);
    });

    test('listed on 2 distinct days, not 2 meals; [燕麦粥, 茶] is listed', () {
      final meals = [
        logged(1, 'Pancakes', 'Pancakes', '2026-11-06', '08:00 AM'),
        logged(2, 'Pancakes', 'Pancakes', '2026-11-06', '10:00 AM'),
        meal(3, [item('燕麦粥', 200), item('茶', 5)],
            date: '2026-11-01', description: '早餐'),
        meal(4, [item('茶', 5), item('燕麦粥（约300克）', 200)],
            date: '2026-11-02', description: '早餐'),
      ];
      final list = usualMealList(buildUsualIndex(meals, now: now),
          now: now, choices: UsualChoicesView.empty);
      final rows = [...list.around, ...list.more];
      expect([for (final r in rows) r.title], ['早餐']);
      expect(rows.single.days90, 2);
      expect(rows.single.template.id, 4, reason: 'the most recent');
    });

    test('Around this time first (circular clock), then More by days in 30, '
        'days in 90, recency and title', () {
      final at = DateTime(2026, 11, 7, 0, 15);
      var id = 0;
      List<Meal> on(String title, String food, List<String> dates,
              String time) =>
          [for (final d in dates) logged(++id, title, food, d, time)];
      final meals = [
        ...on('Midnight noodles', 'Instant noodles',
            ['2026-11-06', '2026-11-05', '2026-11-04'], '12:00 AM'),
        // 23:30 is 45 minutes from 00:15 across midnight (M13).
        ...on('Snack mix', 'Trail mix', ['2026-11-05', '2026-11-03'],
            '11:30 PM'),
        ...on('Late tea', 'Chamomile tea', ['2026-11-01', '2026-10-30'],
            '01:00 AM'),
        logged(++id, 'Hot cocoa', 'Hot cocoa', '2026-11-06', '11:45 PM'),
        logged(++id, 'Hot cocoa', 'Hot cocoa', '2026-11-02', '08:00 AM'),
        ...on('Oatmeal', 'Oatmeal', ['2026-11-06', '2026-11-05', '2026-11-04'],
            '07:40 AM'),
        ...on('Bagel', 'Bagel', ['2026-10-20', '2026-10-21'], '08:00 AM'),
        ...on('Latte', 'Latte', ['2026-10-20', '2026-09-01', '2026-08-20'],
            '03:10 PM'),
        ...on('Rice', 'Rice', ['2026-11-06', '2026-09-30'], '12:00 PM'),
        ...on('Soup', 'Soup', ['2026-10-30', '2026-09-29'], '12:00 PM'),
        ...on('Banana', 'Banana', ['2026-10-25', '2026-08-15'], '10:00 AM'),
        ...on('Apple', 'Apple', ['2026-10-25', '2026-08-15'], '10:00 AM'),
        // Aug 9 is day 91: one day in the window, not listed.
        ...on('Kale', 'Kale', ['2026-08-09', '2026-11-01'], '06:00 PM'),
      ];
      final list = usualMealList(buildUsualIndex(meals, now: at),
          now: at, choices: UsualChoicesView.empty);
      expect([for (final r in list.around) r.title],
          ['Midnight noodles', 'Snack mix', 'Late tea']);
      expect([for (final r in list.more) r.title], [
        'Oatmeal',
        'Hot cocoa',
        'Bagel',
        'Latte',
        'Rice',
        'Soup',
        'Apple',
        'Banana',
      ]);
      final cocoa = list.more[1];
      expect((cocoa.days30, cocoa.days90, cocoa.aroundDays), (2, 2, 1));
      expect((cocoa.lastDate, cocoa.lastTime), ('2026-11-06', '11:45 PM'));
      expect(cocoa.loggedTodayTime, isNull);
    });

    test('for another day: one list in More\'s order, whatever the clock '
        'says now', () {
      var id = 0;
      List<Meal> on(String title, List<String> dates, String time) =>
          [for (final d in dates) logged(++id, title, title, d, time)];
      final index = buildUsualIndex([
        ...on('Soup', ['2026-11-05', '2026-11-03'], '12:20 PM'),
        ...on('Rice', ['2026-11-06', '2026-11-05', '2026-11-04'], '07:00 PM'),
        ...on('Latte', ['2026-11-06', '2026-11-01'], '03:10 PM'),
        ...on('Hidden stew', ['2026-11-06', '2026-11-05'], '12:00 PM'),
      ], now: now);
      List<String> titles(List<UsualMeal> rows) =>
          [for (final r in rows) r.title];
      final stew = usualMealList(index,
              now: now, choices: UsualChoicesView.empty)
          .around
          .singleWhere((m) => m.title == 'Hidden stew');
      final choices = UsualChoicesView(hidden: {stew.hideId});
      final atNoon = usualMealList(index, now: now, choices: choices);
      expect(titles(atNoon.around), ['Soup']);
      expect(titles(atNoon.more), ['Rice', 'Latte']);
      final otherDay =
          usualMealList(index, now: now, choices: choices, aroundNow: false);
      expect(otherDay.around, isEmpty);
      expect(titles(otherDay.more), ['Rice', 'Latte', 'Soup']);
      expect(otherDay.hiddenCount, 1);
    });

    test('at most 20 rows; hidden keys are left out and counted', () {
      final meals = [
        for (var i = 0; i < 25; i++) ...[
          logged(2 * i + 1, 'Granola $i', 'Granola $i', '2026-11-05',
              '09:00 AM'),
          logged(2 * i + 2, 'Granola $i', 'Granola $i', '2026-11-06',
              '09:00 AM'),
        ],
      ];
      final index = buildUsualIndex(meals, now: now);
      final all = usualMealList(index,
          now: now, choices: UsualChoicesView.empty);
      expect(all.around.length + all.more.length, kUsualListMax);
      expect(all.hiddenCount, 0);
      final hide = all.more.first;
      final choices = UsualChoicesView(hidden: {hide.hideId});
      final some = usualMealList(index, now: now, choices: choices);
      final titles = [for (final r in [...some.around, ...some.more]) r.title];
      expect(titles, isNot(contains(hide.title)));
      expect(titles, hasLength(kUsualListMax));
      expect(some.hiddenCount, 1);
      expect([for (final m in usualHiddenMeals(index, now: now, choices: choices))
        m.title], [hide.title]);
      expect(hide.hideId, matches(RegExp(r'^[0-9a-f]{16}$')));
    });

    group('Since yesterday', () {
      UsualList listOf(List<Meal> meals, {DateTime? at, Set<String>? hidden}) =>
          usualMealList(buildUsualIndex(meals, now: at ?? now),
              now: at ?? now,
              choices: UsualChoicesView(hidden: hidden ?? const {}));
      List<String> titles(List<UsualMeal> rows) =>
          [for (final r in rows) r.title];

      test('the meals eaten on one day only, today or yesterday, the newest '
          'first; an older one is in no list', () {
        final list = listOf([
          logged(1, 'Lamb stew', 'Lamb stew', '2026-11-06', '07:10 PM'),
          logged(2, 'Pancakes', 'Pancakes', today, '08:00 AM'),
          logged(3, 'Ramen', 'Ramen', '2026-11-06', '12:20 PM'),
          logged(4, 'Pizza', 'Pizza', '2026-11-05', '07:00 PM'),
        ]);
        expect(titles(list.recent), ['Pancakes', 'Lamb stew', 'Ramen']);
        expect([...list.around, ...list.more], isEmpty);
        expect(list.isEmpty, isFalse);
        final stew = list.recent[1];
        expect((stew.lastDate, stew.lastTime, stew.days90),
            ('2026-11-06', '07:10 PM', 1));
        expect(stew.numbers.kcal, 300);
        expect(stew.loggedTodayTime, isNull);
        expect(list.recent.first.loggedTodayTime, '08:00 AM');
      });

      test('yesterday is a calendar day: over a month and a summer-time '
          'change', () {
        final stew = logged(1, 'Stew', 'Stew', '2026-10-31', '11:50 PM');
        // The clocks went back on Nov 1 in the US.
        expect(titles(listOf([stew], at: DateTime(2026, 11, 1, 23, 40)).recent),
            ['Stew']);
        expect(
            listOf([stew], at: DateTime(2026, 11, 2, 0, 10)).isEmpty, isTrue);
      });

      test('a second day makes it a usual food, in the other lists', () {
        final meals = [
          logged(1, 'Stew', 'Stew', '2026-11-06', '07:10 PM'),
          logged(2, 'Stew', 'Stew', today, '08:30 AM'),
          logged(3, 'Salad', 'Salad', '2026-11-06', '12:10 PM'),
          logged(4, 'Salad', 'Salad', today, '12:15 PM'),
        ];
        final list = listOf(meals);
        expect(titles(list.around), ['Salad']);
        expect(titles(list.more), ['Stew']);
        expect(list.recent, isEmpty);
      });

      test('a meal with leftovers deducted stays out', () {
        final eaten = meal(1, [item('Stew', 300)],
            date: '2026-11-06',
            description: 'Stew',
            extra: const {
              'leftover': {'original': <String, dynamic>{}},
            });
        expect(listOf([eaten]).isEmpty, isTrue);
      });

      test('a hidden one stays out, and Hidden foods can show it again', () {
        final meals = [logged(1, 'Stew', 'Stew', '2026-11-06', '07:10 PM')];
        final hidden = {listOf(meals).recent.single.hideId};
        final list = listOf(meals, hidden: hidden);
        expect((list.isEmpty, list.hiddenCount), (true, 1));
        expect(
            titles(usualHiddenMeals(buildUsualIndex(meals, now: now),
                now: now, choices: UsualChoicesView(hidden: hidden))),
            ['Stew']);
      });

      test('at most 5 rows, and what the 20 rows have no room for is there '
          'too', () {
        // 21 foods on three days each fill the list; the stew of last
        // night has two days, the second long ago.
        var id = 0;
        final meals = [
          for (var i = 0; i < 21; i++)
            for (final date in ['2026-10-20', '2026-10-21', '2026-10-22'])
              logged(++id, 'Granola $i', 'Granola $i', date, '09:00 AM'),
          logged(++id, 'Stew', 'Stew', '2026-08-20', '07:00 PM'),
          logged(++id, 'Stew', 'Stew', '2026-11-06', '07:10 PM'),
        ];
        final list = listOf(meals);
        expect(list.around.length + list.more.length, kUsualListMax);
        expect(titles(list.recent), ['Stew'],
            reason: 'the 21st granola is older');
        final many = listOf([
          for (var i = 1; i <= 7; i++)
            logged(i, 'Snack $i', 'Snack $i', '2026-11-06', '0$i:00 PM'),
        ]);
        expect(titles(many.recent),
            [for (var i = 7; i > 7 - kUsualRecentMax; i--) 'Snack $i']);
        expect(kUsualRecentMax, 5);
      });
    });

    test('a hidden meal stays hidden when an alias is confirmed later', () {
      Meal oats(int id, String date) => meal(
          id, [item('Oatmeal (~260 g)', 300)],
          date: date, description: 'Oatmeal');
      Meal renamed(int id, String date) => meal(
          id,
          [
            mine('Overnight oats', [350, 12, 50, 14],
                at: '${date}T14:00:00.000Z', aiName: 'Oatmeal (~250 g)')
          ],
          date: date,
          time: '08:00 AM',
          source: MealSource.appPhoto,
          corrected: true,
          description: 'Overnight oats');
      final before = [oats(1, '2026-11-01'), oats(2, '2026-11-05')];
      final i1 = buildUsualIndex(before, now: now);
      final row = usualMealList(i1, now: now, choices: UsualChoicesView.empty)
          .more
          .single;
      final hidden = UsualChoicesView(hidden: {row.hideId});
      expect(usualMealList(i1, now: now, choices: hidden).isEmpty, isTrue);
      // Later the same rename on two meals confirms oatmeal -> overnight
      // oats, and the hidden group merges into a new meal key.
      final after = [
        ...before,
        renamed(3, '2026-11-02'),
        renamed(4, '2026-11-03'),
      ];
      final i2 = buildUsualIndex(after, now: now);
      expect(i2.aliases, {'oatmeal': 'oat overnight'});
      final list = usualMealList(i2, now: now, choices: hidden);
      final sheet = usualHiddenMeals(i2, now: now, choices: hidden);
      expect([for (final m in [...list.around, ...list.more]) m.title],
          isEmpty,
          reason: 'the hidden Oatmeal row came back under a new key');
      expect((hiddenCount: list.hiddenCount, sheet: sheet.length),
          (hiddenCount: 1, sheet: 1),
          reason: 'the count and the Hidden foods sheet agree');
      expect(sheet.single.mergedHideIds, {row.hideId});
      // With no alias a row merges nothing.
      expect(row.mergedHideIds, isEmpty);
      expect(row.hideIds, {row.hideId});
    });

    // Found by the 2026-12-12 hunt (r2usual-3): the other direction.
    test('a meal hidden while an alias merged it stays hidden once the '
        'alias lapses', () {
      Meal renamed(int id, String date) => meal(
          id,
          [
            mine('Overnight oats', [350, 12, 50, 14],
                at: '${date}T14:00:00.000Z', aiName: 'Oatmeal')
          ],
          date: date,
          source: MealSource.appPhoto,
          corrected: true,
          description: 'Overnight oats');
      Meal oats(int id, String date) => meal(id, [item('Oatmeal', 300)],
          date: date, description: 'Oatmeal with berries');
      final meals = [
        renamed(1, '2026-08-20'),
        renamed(2, '2026-08-21'),
        oats(3, '2026-10-20'),
        oats(4, '2026-10-21'),
      ];
      final i1 = buildUsualIndex(meals, now: now);
      expect(i1.aliases, {'oatmeal': 'oat overnight'});
      final row = usualMealList(i1, now: now, choices: UsualChoicesView.empty)
          .more
          .single;
      expect(row.title, 'Oatmeal with berries');
      // What Hide stores: the row's id and the ids of the keys it merged.
      expect(row.hideIds, {row.hideId, usualHideId('oatmeal')});
      final hidden = UsualChoicesView(hidden: row.hideIds);
      // Nov 20: the August renames are past the 90 days, the alias is
      // gone, and the October meals are a row of their own key.
      final later = DateTime(2026, 11, 20, 12, 30);
      final i2 = buildUsualIndex(meals, now: later);
      expect(i2.aliases, isEmpty);
      final list = usualMealList(i2, now: later, choices: hidden);
      expect(list.isEmpty, isTrue);
      expect(list.hiddenCount, 1);
      expect([
        for (final m in usualHiddenMeals(i2, now: later, choices: hidden))
          m.title
      ], ['Oatmeal with berries']);
    });

    test('"Logged today at" comes from today\'s latest log', () {
      final meals = [
        logged(1, 'Latte', 'Latte', '2026-11-05', '08:00 AM'),
        logged(2, 'Latte', 'Latte', today, '07:15 AM'),
        logged(3, 'Latte', 'Latte', today, '09:05 AM'),
      ];
      final row = usualMealList(buildUsualIndex(meals, now: now),
              now: now, choices: UsualChoicesView.empty)
          .more
          .single;
      expect(row.loggedTodayTime, '09:05 AM');
      expect(row.days90, 2);
    });

    test('logged at this hour already: today, within 2 hours of now, not '
        'earlier in the day', () {
      final at = DateTime(2026, 11, 7, 15, 0);
      bool had(List<String> times) => usualMealList(
              buildUsualIndex([
                logged(1, 'Coffee', 'Coffee', '2026-11-05', '03:10 PM'),
                logged(2, 'Coffee', 'Coffee', '2026-11-06', '02:50 PM'),
                for (final (i, time) in times.indexed)
                  logged(3 + i, 'Coffee', 'Coffee', '2026-11-07', time),
              ], now: at),
              now: at,
              choices: UsualChoicesView.empty)
          .around
          .single
          .aroundToday;
      expect(had([]), isFalse);
      expect(had(['08:00 AM']), isFalse);
      expect(had(['08:00 AM', '01:30 PM']), isTrue);
    });

    test('realistic AI name drift across 10 days (a measurement)', () {
      // Ten watcher photos of the same breakfast, named as models do.
      // Listing rate on this fixture: 5 of the 10 breakfasts share the
      // one listed row ("blueberry oatmeal"); the other five each name a
      // set of their own (fresh / bowl / topped / honey / oats) and are
      // logged once, so they are not listed. A miss is safe: the row is
      // still offered, on 5 days instead of 10.
      const names = [
        'Oatmeal with blueberries (~300 g)',
        'Blueberry oatmeal (~250 g)',
        'Oatmeal with fresh blueberries',
        'Bowl of oatmeal with blueberries',
        'Oatmeal with blueberries',
        'Blueberry oatmeal',
        'Oatmeal topped with blueberries (~280 g)',
        'Oatmeal with blueberries and honey',
        'Blueberry oatmeal (~300 g)',
        'Oats with blueberries',
      ];
      final meals = [
        for (var i = 0; i < names.length; i++)
          meal(i + 1, [item(names[i], 320)],
              date: '2026-10-${(20 + i).toString().padLeft(2, '0')}',
              description: names[i]),
      ];
      final list = usualMealList(buildUsualIndex(meals, now: now),
          now: now, choices: UsualChoicesView.empty);
      final rows = [...list.around, ...list.more];
      expect(rows, hasLength(1));
      expect(rows.single.key, 'blueberry oatmeal');
      expect(rows.single.days90, 5);
    });
  });

  group('usualLogAnalysis: numbers and marks (T38)', () {
    UsualMeal rowOf(List<Meal> meals, {DateTime? at}) {
      final list = usualMealList(buildUsualIndex(meals, now: at ?? now),
          now: at ?? now, choices: UsualChoicesView.empty);
      return [...list.around, ...list.more].single;
    }

    Map<String, dynamic> logOf(List<Meal> meals, {DateTime? at}) =>
        usualLogAnalysis(rowOf(meals, at: at),
            buildUsualIndex(meals, now: at ?? now), now: at ?? now);

    test('the template is the most recent meal without a leftover block', () {
      final meals = [
        meal(1, [item('Fried rice', 600)], date: '2026-11-04'),
        meal(2, [item('Fried rice', 650)],
            date: '2026-11-05',
            extra: {'leftover': {'original': {}}}),
      ];
      final row = rowOf(meals);
      expect(row.template.id, 1);
      expect(row.days90, 2, reason: 'a deducted meal still counts');
      expect(row.lastDate, '2026-11-05');
      expect(row.numbers.kcal, 600);
    });

    test('learned numbers and the mark (original at) replace a qty-1 item '
        'with compatible portions', () {
      final meals = [
        learned(),
        meal(5, [item('Oatmeal (~260 g)', 300)], date: '2026-11-04'),
        meal(6, [item('Oatmeal (~260 g)', 300)], date: '2026-11-05'),
      ];
      final out = logOf(meals);
      expect((out['food_items'] as List).single, {
        'name': 'Oatmeal (~260 g)',
        'estimated_calories': 350,
        'protein_g': 12,
        'carbs_g': 50,
        'fat_g': 14,
        'user': {
          'set': true,
          'at': '2026-11-03T08:00:00.000Z',
          'n': [350, 12, 50, 14],
          'qty': 1,
        },
      });
      expect(out['total_calories'], 350);
      final row = rowOf(meals);
      expect(row.numbers, (kcal: 350, p: 12, c: 50, f: 14),
          reason: 'the row shows what a log writes');
    });

    test('no replacement for a qty-2 item or an incompatible portion', () {
      final two = logOf([
        learned(),
        meal(5, [item('Oatmeal', 600, qty: 2)], date: '2026-11-04'),
        meal(6, [item('Oatmeal', 600, qty: 2)], date: '2026-11-05'),
      ]);
      final it = (two['food_items'] as List).single as Map;
      expect(it['estimated_calories'], 600);
      expect(it['qty'], 2);
      final big = logOf([
        learned(),
        meal(5, [item('Oatmeal (~500 g)', 520)], date: '2026-11-04'),
        meal(6, [item('Oatmeal (~500 g)', 520)], date: '2026-11-05'),
      ]);
      expect((big['food_items'] as List).single['estimated_calories'], 520);
    });

    test('a qty-2 item round-trips through two re-logs unchanged', () {
      // The user set a count-2 row by hand (its qty lives in the mark).
      final set2 = {
        'name': 'Tacos',
        'estimated_calories': 680,
        'protein_g': 28,
        'carbs_g': 60,
        'fat_g': 36,
        'unit': 'piece',
        'user': mark([680, 28, 60, 36], qty: 2),
      };
      var meals = <Meal>[
        meal(1, [set2], date: '2026-11-04', corrected: true),
        meal(2, [set2], date: '2026-11-05', corrected: true),
      ];
      Map<String, dynamic>? first;
      for (var round = 0; round < 2; round++) {
        final at = DateTime(2026, 11, 7, 12, round);
        final out = logOf(meals, at: at);
        first ??= out;
        final it = (out['food_items'] as List).single as Map;
        expect(it['estimated_calories'], 680);
        expect(it['qty'], 2);
        expect(it['unit'], 'piece');
        expect(usualItemQty(it), 2);
        expect((it['user'] as Map)['at'], '2026-11-03T08:00:00.000Z',
            reason: 'the original at');
        meals = [
          ...meals,
          Meal(
              id: 10 + round,
              date: today,
              time: '12:0$round PM',
              timestamp: at.toIso8601String(),
              source: MealSource.appRepeat,
              analysis: out),
        ];
      }
      expect(usualMealKey(first!, buildUsualIndex(meals, now: now)), 'taco');
    });

    test('a mark from an untrusted template is not copied', () {
      final forged = item('Latte', 190, p: 8, c: 18, f: 9,
          user: mark([190, 8, 18, 9], aiName: 'Coffee'));
      final out = logOf([
        meal(1, [forged], date: '2026-11-04'),
        meal(2, [forged], date: '2026-11-05'),
      ]);
      final it = (out['food_items'] as List).single as Map;
      expect(it['user'], {'ai_name': 'Coffee'},
          reason: 'a photo meal never edited: only the no-number parts');
      expect(it['estimated_calories'], 190);
    });

    // Found by test/fuzz/usual_logic_fuzz_test.dart (seed 20281134): a
    // `user` map without `set` was copied whole, and a valid one with
    // every extra key, so a re-log could carry a published flag, an
    // assist block or any text a model or an import had put there.
    test('only a mark\'s own parts are copied out of a row\'s user map', () {
      const junk = {
        'fetched_on': '2026-01-01',
        'assist': {'status': 'applied'},
        'published': true,
      };
      // A map that sets nothing, on a photo meal nobody edited: its
      // count and the AI's old name.
      final loose = item('Latte', 190,
          p: 8,
          c: 18,
          f: 9,
          user: {'set': false, 'qty': 2, 'ai_name': 'Coffee', ...junk});
      final plain = logOf([
        meal(1, [loose], date: '2026-11-04'),
        meal(2, [loose], date: '2026-11-05'),
      ]);
      expect(((plain['food_items'] as List).single as Map)['user'],
          {'qty': 2, 'ai_name': 'Coffee'});
      // The user's own valid mark (a count of 2, so no record replaces
      // it): its five keys.
      final set2 = item('Tacos', 680,
          p: 28,
          c: 60,
          f: 36,
          user: {...mark([680, 28, 60, 36], qty: 2, aiName: 'Wraps'), ...junk});
      final vouched = logOf([
        meal(1, [set2], date: '2026-11-04', corrected: true),
        meal(2, [set2], date: '2026-11-05', corrected: true),
      ]);
      expect(((vouched['food_items'] as List).single as Map)['user'],
          mark([680, 28, 60, 36], qty: 2, aiName: 'Wraps'));
    });

    // Found by test/fuzz/usual_logic_fuzz_test.dart (seed 20281138): the
    // re-log clamps numbers to the editor's bounds, and the row's mark
    // was copied over the clamped numbers, void from the start.
    test('a mark is not copied over numbers the editor\'s bounds moved', () {
      // 25000 kcal with a valid mark and a count of 2: written as 20000.
      final big = item('Party platter', 25000,
          p: 300,
          c: 900,
          f: 800,
          user: mark([25000, 300, 900, 800], qty: 2, aiName: 'Platter'));
      final out = logOf([
        meal(1, [big], date: '2026-11-04', corrected: true),
        meal(2, [big], date: '2026-11-05', corrected: true),
      ]);
      final it = (out['food_items'] as List).single as Map;
      expect(it['estimated_calories'], 20000);
      expect(it['user'], {'qty': 2, 'ai_name': 'Platter'},
          reason: 'no set over numbers the mark does not vouch for');
      // Inside the bounds the same mark is copied as it is.
      final fits = item('Party platter', 5000,
          p: 300,
          c: 900,
          f: 800,
          user: mark([5000, 300, 900, 800], qty: 2, aiName: 'Platter'));
      final kept = logOf([
        meal(1, [fits], date: '2026-11-04', corrected: true),
        meal(2, [fits], date: '2026-11-05', corrected: true),
      ]);
      final same = (kept['food_items'] as List).single as Map;
      expect(same['user'], fits['user']);
      expect(usualMarkValid(same, now), isTrue);
    });

    test('a record from a hand-typed meal (no zone in its timestamp) is '
        'copied into the mark as an instant, in UTC', () {
      final out = logOf([
        meal(1, [item('Oatmeal', 350, p: 12, c: 55, f: 8)],
            date: '2026-11-03', source: MealSource.appManual),
        meal(5, [item('Oatmeal', 300, p: 10, c: 50, f: 6)], date: '2026-11-04'),
        meal(6, [item('Oatmeal', 300, p: 10, c: 50, f: 6)], date: '2026-11-05'),
      ]);
      final it = (out['food_items'] as List).single as Map;
      expect(it['estimated_calories'], 350);
      final at = (it['user'] as Map)['at'] as String;
      expect(at, usualStamp(DateTime.parse('2026-11-03T08:00:00.000')));
      expect(at, endsWith('Z'),
          reason: 'zone-less text would be read in a later zone as a '
              'different moment');
    });

    test('a kcal-only substitution writes no set', () {
      final out = logOf([
        meal(1, [mine('Cola', [140, 0, 0, 0])],
            date: '2026-11-03', corrected: true),
        meal(5, [item('Cola', 150, p: 0, c: 39, f: 0)], date: '2026-11-04'),
        meal(6, [item('Cola', 150, p: 0, c: 39, f: 0)], date: '2026-11-05'),
      ]);
      final it = (out['food_items'] as List).single as Map;
      expect(it['estimated_calories'], 140);
      expect(it['carbs_g'], 39, reason: "the template's macros");
      expect(it.containsKey('user'), isFalse);
    });

    test('an AI-named row matched through an alias keeps its group key', () {
      Meal renamed(int id, String date) => meal(id, [
            mine('Overnight oats', [350, 12, 50, 14],
                aiName: 'Oatmeal (~250 g)')
          ], date: date, source: MealSource.appPhoto, corrected: true);
      final meals = [
        renamed(1, '2026-11-01'),
        renamed(2, '2026-11-02'),
        meal(5, [item('Oatmeal (~260 g)', 300)], date: '2026-11-05'),
      ];
      final index = buildUsualIndex(meals, now: now);
      final row = usualMealList(index,
              now: now, choices: UsualChoicesView.empty)
          .more
          .single;
      expect(row.key, 'oat overnight');
      expect(row.days90, 3);
      final out = usualLogAnalysis(row, index, now: now);
      expect(usualMealKey(out, index), row.key);
    });

    // Found by the 2026-12-12 hunt (r2usual-2): a row the AI named read
    // its numbers through the alias only, so the owner's newer numbers for
    // that very name lost to the renamed food's older ones. Today's offer
    // took the newer (the latest record wins, recordFor), and My usual
    // foods showed and logged the older.
    group('an AI-named row whose name has a confirmed alias', () {
      Meal renamed(int id, String date, {String aiName = 'Oatmeal'}) => meal(
          id,
          [
            mine('Overnight oats', [350, 12, 50, 14],
                at: '${date}T13:00:00.000Z', aiName: aiName)
          ],
          date: date,
          source: MealSource.appPhoto,
          corrected: true);
      // The owner's numbers set on the AI's own row, with no rename.
      Meal edited(int id, String date, {String? aiName}) => meal(
          id,
          [
            mine('Oatmeal', [320, 11, 48, 12],
                at: '${date}T13:00:00.000Z', aiName: aiName)
          ],
          date: date,
          source: MealSource.appPhoto,
          corrected: true);
      Meal ai(int id, String date) =>
          meal(id, [item('Oatmeal', 260)], date: date);

      test('is logged again with the newer of its own record and the alias '
          'target\'s, as Today offers it', () {
        final meals = [
          renamed(1, '2026-10-01'),
          renamed(2, '2026-10-02'),
          edited(3, '2026-11-04'),
          ai(4, '2026-11-05'),
        ];
        final index = buildUsualIndex(meals, now: now);
        expect(index.aliases, {'oatmeal': 'oat overnight'});
        final offered = usualOfferFor(ai(9, today), index,
                now: now,
                lookupTakesIt: false,
                choices: UsualChoicesView.empty)!
            .items
            .single
            .mine;
        expect(offered.kcal, 320);
        final row = usualMealList(index,
                now: now, choices: UsualChoicesView.empty)
            .more
            .single;
        expect(row.key, 'oat overnight');
        expect(row.template.id, 4);
        expect(row.numbers.kcal, 320, reason: 'the row shows what Today offers');
        final out = usualLogAnalysis(row, index, now: now);
        final it = (out['food_items'] as List).single as Map;
        expect((it['estimated_calories'], it['protein_g']), (320, 11));
        expect((it['user'] as Map).containsKey('ai_name'), isFalse);
        expect(usualMealKey(out, index), row.key, reason: 'it stays in its row');
      });

      test('the alias target still wins when it is the newer', () {
        final meals = [
          edited(3, '2026-09-20'),
          renamed(1, '2026-10-01'),
          renamed(2, '2026-10-02'),
          ai(4, '2026-11-05'),
        ];
        final index = buildUsualIndex(meals, now: now);
        final row = usualMealList(index,
                now: now, choices: UsualChoicesView.empty)
            .more
            .single;
        final out = usualLogAnalysis(row, index, now: now);
        expect(((out['food_items'] as List).single as Map)['estimated_calories'],
            350);
        expect(row.numbers.kcal, 350);
      });

      test('a re-log takes no other food\'s AI name, so it stays in its row',
          () {
        // The newest "oatmeal" numbers come from a rename Porridge ->
        // Oatmeal: copying that old name onto the row would make it a row
        // the user renamed, read without the alias, in another group.
        final meals = [
          renamed(1, '2026-10-01'),
          renamed(2, '2026-10-02'),
          edited(3, '2026-11-01', aiName: 'Porridge'),
          ai(4, '2026-11-04'),
          ai(5, '2026-11-05'),
        ];
        final index = buildUsualIndex(meals, now: now);
        expect(index.aliases, {'oatmeal': 'oat overnight'});
        final row = [
          ...usualMealList(index, now: now, choices: UsualChoicesView.empty)
              .more
        ].firstWhere((m) => m.key == 'oat overnight');
        final out = usualLogAnalysis(row, index, now: now);
        final it = (out['food_items'] as List).single as Map;
        expect(it['estimated_calories'], 320);
        expect((it['user'] as Map).containsKey('ai_name'), isFalse);
        expect(usualMealKey(out, index), 'oat overnight');
      });
    });

    // Found by the 2026-12-12 hunt (r2usual-1): the analyzers store a
    // model's reply as it came, so an item can hold "350". The meal card
    // shows it and Edit meal loads it, but a re-log read it as 0 and
    // saved a 0 kcal, 0 g meal (the editor had the same bug, fd31f3d0).
    group('a template whose numbers are stored as numeric strings', () {
      Map<String, dynamic> quoted(Object? kcal, Object? p, Object? c,
              Object? f, {Map<String, dynamic>? user}) =>
          {
            'name': 'Oatmeal with berries',
            'estimated_calories': kcal,
            'protein_g': p,
            'carbs_g': c,
            'fat_g': f,
            'user': ?user,
          };
      Meal stored(int id, String date, List<Map<String, dynamic>> items,
              {bool corrected = false,
              Map<String, dynamic> totals = const {
                'total_calories': 350,
                'total_protein_g': 12,
                'total_carbs_g': 50,
                'total_fat_g': 14,
              }}) =>
          Meal(
            id: id,
            date: date,
            time: '07:40 AM',
            timestamp: '${date}T07:40:00.000',
            source: MealSource.appWatch,
            corrected: corrected,
            analysis: {
              'is_food': true,
              'meal_description': 'Oatmeal with berries',
              ...totals,
              'food_items': items,
            },
          );
      List<Meal> twice(Map<String, dynamic> it, {bool corrected = false}) => [
            stored(5, '2026-11-04', [it], corrected: corrected),
            stored(6, '2026-11-05', [it], corrected: corrected),
          ];
      List<Object?> numbersOf(Map<String, dynamic> out) {
        final it = (out['food_items'] as List).single as Map;
        return [
          it['estimated_calories'],
          it['protein_g'],
          it['carbs_g'],
          it['fat_g'],
        ];
      }

      List<Object?> totalsOf(Map<String, dynamic> out) => [
            out['total_calories'],
            out['total_protein_g'],
            out['total_carbs_g'],
            out['total_fat_g'],
          ];

      test('are logged again as those numbers, and the row shows them', () {
        final meals = twice(quoted('350', '12', '50', '14'));
        expect(rowOf(meals).numbers, (kcal: 350, p: 12, c: 50, f: 14));
        final out = logOf(meals);
        expect(numbersOf(out), [350, 12, 50, 14]);
        expect(numbersOf(out), everyElement(isA<num>()),
            reason: 'written as numbers, as the editor saves them');
        expect(totalsOf(out), [350, 12, 50, 14]);
        // Numeric kcal beside quoted macros keeps the macros.
        expect(numbersOf(logOf(twice(quoted(350, '12', '50', ' 14 ')))),
            [350, 12, 50, 14]);
      });

      test('only a string that is wholly a finite number is read, inside '
          'the editor\'s bounds', () {
        num kcal(Object? v) => numbersOf(logOf(twice(quoted(v, 1, 1, 1))))[0]
            as num;
        expect(kcal(' 350 '), 350);
        expect(kcal('12.5'), 12.5);
        expect(kcal('25000'), kUsualMaxKcal, reason: 'clamped like a number');
        expect(kcal('-40'), 0, reason: 'never below 0');
        for (final junk in <Object?>[
          'abc',
          '350 kcal',
          '',
          'NaN',
          'Infinity',
          '1e12',
          true,
          null,
        ]) {
          expect(kcal(junk), 0, reason: '$junk');
        }
      });

      test('a kcal-only record keeps the template\'s quoted macros', () {
        final out = logOf([
          meal(1, [mine('Oatmeal with berries', [300, 0, 0, 0])],
              date: '2026-11-03', corrected: true),
          ...twice(quoted('350', '12', '50', '14')),
        ]);
        expect(numbersOf(out), [300, 12, 50, 14]);
        expect(((out['food_items'] as List).single as Map).containsKey('user'),
            isFalse);
      });

      test('a template with no items and quoted totals is logged again at '
          'those totals', () {
        final meals = [
          for (final (id, date) in [(5, '2026-11-04'), (6, '2026-11-05')])
            stored(id, date, const [], totals: {
              'total_calories': '650',
              'total_protein_g': '21.26',
              'total_carbs_g': ' 80 ',
              'total_fat_g': 'lots',
            }),
        ];
        expect(totalsOf(logOf(meals)), [650, 21.3, 80, 0]);
        expect(rowOf(meals).numbers, (kcal: 650, p: 21.3, c: 80, f: 0));
      });

      test('a mark over quoted numbers is not brought back to life', () {
        // The index reads the row strictly (usualItemNumbers), so for it
        // this mark vouches for nothing; the re-log must not write it
        // over the numbers it now reads.
        final row = quoted('350', '12', '50', '14',
            user: mark([350, 12, 50, 14], aiName: 'Oatmeal'));
        expect(usualMarkValid(row, now), isFalse);
        final out = logOf(twice(row, corrected: true));
        expect(numbersOf(out), [350, 12, 50, 14]);
        expect(((out['food_items'] as List).single as Map)['user'],
            {'ai_name': 'Oatmeal'});
        // A string the index reads as the same number ("0") leaves the
        // mark as valid as it was, and it is copied.
        final zero = quoted(350, '0', 50, 14,
            user: mark([350, 0, 50, 14], aiName: 'Oatmeal'));
        expect(usualMarkValid(zero, now), isTrue);
        final kept =
            (logOf(twice(zero, corrected: true))['food_items'] as List).single
                as Map;
        expect(kept['user'], mark([350, 0, 50, 14], aiName: 'Oatmeal'));
        expect(usualMarkValid(kept, now), isTrue);
      });
    });
  });

  group('usualLogAnalysis: the whitelist (T39)', () {
    UsualMeal rowFor(Meal template) => UsualMeal(
        key: 'k',
        title: 't',
        template: template,
        days90: 2,
        days30: 2,
        aroundDays: 0,
        lastDate: template.date,
        lastTime: template.time,
        loggedTodayTime: null,
        numbers: (kcal: 0, p: 0, c: 0, f: 0));
    final empty = buildUsualIndex(const [], now: now);

    test('exactly the listed keys; everything else is left behind', () {
      final template = Meal(
          id: 1,
          date: '2026-11-05',
          time: '12:00 PM',
          timestamp: '2026-11-05T12:00:00.000',
          source: MealSource.appPhoto,
          imageHash: 'a' * 32,
          fileId: 'asset-1',
          analysis: {
            'is_food': 'yes',
            'meal_description': 'Burrito bowl',
            'total_calories': 9999,
            'capture': {'shutter_key': 'b' * 16},
            'assist': {'v': kAssistVersion, 'status': 'applied'},
            'leftover': {'original': {}},
            'image_hash': 'c' * 32,
            'restaurant_context': 'restaurant',
            'estimate_confidence': 'low',
            'portion_state': 'whole',
            'order_merchant': 'Chipotle',
            'confidence_note': 'n',
            'food_items': [
              {
                'name': 'Burrito bowl',
                'estimated_calories': 25000,
                'protein_g': 2500,
                'carbs_g': -5,
                'fat_g': '40',
                'qty': 2,
                'unit': ' bowl ',
                'brand': 'Chipotle',
                'published': true,
                'leftover_left_fraction': 0.5,
                'is_drink': false,
              },
              {'name': 'Chips', 'estimated_calories': 100.4, 'unit': ''},
            ],
          });
      final out = usualLogAnalysis(rowFor(template), empty,
          now: DateTime.utc(2026, 11, 7, 18, 0, 1, 5));
      expect(out.keys.toSet(), {
        'is_food',
        'meal_description',
        'food_items',
        'total_calories',
        'total_protein_g',
        'total_carbs_g',
        'total_fat_g',
        'logged_again',
      });
      expect(out['is_food'], isTrue);
      expect(out['logged_again'], '2026-11-07T18:00:01.005Z');
      final items = out['food_items'] as List;
      expect(items[0], {
        'name': 'Burrito bowl',
        'estimated_calories': 20000,
        'protein_g': 2000,
        'carbs_g': 0,
        // A quoted number is read as the editor reads it (r2usual-1).
        'fat_g': 40,
        'qty': 2,
        'unit': 'bowl',
      });
      expect(items[1], {
        'name': 'Chips',
        'estimated_calories': 100.4,
        'protein_g': 0,
        'carbs_g': 0,
        'fat_g': 0,
      });
      expect(out['total_calories'], 20100, reason: 'the item sums, whole');
      expect(out['total_protein_g'], 2000);
      final text = out.toString();
      for (final gone in ['capture', 'assist', 'published', 'leftover',
          'brand', 'image_hash', 'Chipotle', 'restaurant_context']) {
        expect(text.contains(gone), isFalse, reason: gone);
      }
    });

    test('at most 40 items; no items keeps the template totals', () {
      Meal t(List<Map<String, dynamic>> items, {num total = 500}) => Meal(
          id: 1,
          date: '2026-11-05',
          time: '12:00 PM',
          timestamp: '2026-11-05T12:00:00.000',
          source: MealSource.appManual,
          analysis: {
            'is_food': true,
            'meal_description': 'Tapas',
            'total_calories': total,
            'total_protein_g': 21.26,
            'food_items': items,
          });
      final many = usualLogAnalysis(
          rowFor(t([for (var i = 0; i < 45; i++) item('Olive $i', 10)])),
          empty,
          now: now);
      expect(many['food_items'], hasLength(40));
      expect(many['total_calories'], 400);
      final none = usualLogAnalysis(rowFor(t(const [])), empty, now: now);
      expect(none['food_items'], isEmpty);
      expect(none['total_calories'], 500);
      expect(none['total_protein_g'], 21.3);
      expect(none['total_carbs_g'], 0);
    });
  });

  // Found by the 2026-12-12 hunt (r2usual-4): the singular and the plural
  // of an -ie or -o noun now share a key, and what the user chose under
  // the key 1.9.0 gave a name still holds.
  group('-ie and -o plurals are one food (r2usual-4)', () {
    Meal on(int id, String date, Map<String, dynamic> it,
            {String source = MealSource.appWatch, bool corrected = false}) =>
        meal(id, [it],
            date: date,
            source: source,
            corrected: corrected,
            description: it['name'] as String);

    test('a hand-typed "Mashed potato" is offered on the AI\'s "Mashed '
        'potatoes", and the other way round', () {
      final typed = on(1, '2026-11-03', item('Mashed potato', 210),
          source: MealSource.appManual);
      final photo = on(2, today, item('Mashed potatoes', 300));
      expect(offer([typed, photo], photo)?.items.single.mine.kcal, 210);
      final set = on(3, '2026-11-03',
          mine('Cherry tomatoes', [120, 2, 20, 1]),
          source: MealSource.appPhoto, corrected: true);
      final one = on(4, today, item('Cherry tomato', 80, p: 2, c: 16, f: 0));
      expect(offer([set, one], one)?.items.single.mine.kcal, 120);
    });

    test('"cookie" one day and "cookies" the next are one row on 2 days', () {
      final list = usualMealList(
          buildUsualIndex([
            on(1, '2026-11-05', item('Chocolate chip cookie', 220)),
            on(2, '2026-11-06', item('Chocolate chip cookies', 440)),
          ], now: now),
          now: now,
          choices: UsualChoicesView.empty);
      final rows = [...list.around, ...list.more];
      expect(rows, hasLength(1));
      expect(rows.single.days90, 2);
    });

    test('a row hidden under the key 1.9.0 gave it stays hidden, and Show '
        'again clears that id too', () {
      final meals = [
        on(1, '2026-11-05', item('Chocolate chip cookie', 220)),
        on(2, '2026-11-06', item('Chocolate chip cookie', 220)),
      ];
      final index = buildUsualIndex(meals, now: now);
      final old = usualHideId('chip chocolate cookie');
      final row =
          usualMealList(index, now: now, choices: UsualChoicesView.empty)
              .more
              .single;
      expect(row.key, 'chip chocolate cooky');
      expect(row.hideIds, {row.hideId, old});
      final hidden = UsualChoicesView(hidden: {old});
      final list = usualMealList(index, now: now, choices: hidden);
      expect((list.isEmpty, list.hiddenCount), (true, 1));
      expect(usualHiddenMeals(index, now: now, choices: hidden).single.key,
          row.key);
      // A row of one spelling only, hidden under its own 1.9.0 key, and
      // the other spelling logged since: the merged row stays hidden.
      final merged = buildUsualIndex(
          [...meals, on(3, today, item('Chocolate chip cookies', 440))],
          now: now);
      expect(usualMealList(merged, now: now, choices: hidden).hiddenCount, 1);
    });

    test('a food muted by declines stored under the key 1.9.0 gave it '
        'stays muted', () {
      final set = on(1, '2026-11-03',
          mine('Mashed potatoes', [210, 4, 30, 9],
              at: '2026-11-03T08:00:00.000Z'),
          source: MealSource.appPhoto, corrected: true);
      final photo = on(2, today, item('Mashed potatoes', 300));
      UsualDecline d(int m, String key) => UsualDecline(
          mealId: m,
          hideId: usualHideId(key),
          at: DateTime.utc(2026, 11, 4));
      expect(offer([set, photo], photo), isNotNull);
      expect(
          offer([set, photo], photo,
              choices: UsualChoicesView(declined: [
                d(5, 'mashed potatoe'),
                d(6, 'mashed potatoe'),
              ])),
          isNull,
          reason: 'two declines of 1.9.0\'s "mashed potatoe"');
      expect(
          offer([set, photo], photo,
              choices: UsualChoicesView(declined: [
                d(5, 'mashed potato'),
                d(6, 'mashed potato'),
              ])),
          isNull,
          reason: 'two declines under the key it has now');
    });

    // Found in review of r2usual-4: 1.9.0's Hide stored the key it listed
    // the row under, its items read through 1.9.0's confirmed aliases. A
    // row whose key read an item through an alias and held an -ie word
    // came back after the update.
    group('a row hidden in 1.9.0 under a key an alias read', () {
      Meal renamed(int id, String date, String name, String aiName,
              {List<Map<String, dynamic>> extra = const []}) =>
          meal(
              id,
              [
                mine(name, [350, 12, 50, 14],
                    at: '${date}T13:00:00.000Z', aiName: aiName),
                ...extra,
              ],
              date: date,
              source: MealSource.appPhoto,
              corrected: true,
              description: name);

      void staysHidden(List<Meal> meals,
          {required String was, required String key, required String other}) {
        final index = buildUsualIndex(meals, now: now);
        final hidden = UsualChoicesView(hidden: {usualHideId(was)});
        final list = usualMealList(index, now: now, choices: hidden);
        expect([for (final r in [...list.around, ...list.more]) r.key],
            [other],
            reason: 'hidden in 1.9.0 as "$was"');
        expect(list.hiddenCount, 1);
        final row = usualHiddenMeals(index, now: now, choices: hidden).single;
        expect((row.key, row.title), (key, 'Oatmeal and brownie'));
        expect(row.hideIds, contains(usualHideId(was)),
            reason: 'Show again clears it');
      }

      test('the AI\'s "Oatmeal", renamed "Overnight oats" twice: 1.9.0 '
          'listed "brownie + oat overnight"', () {
        staysHidden([
          renamed(1, '2026-10-01', 'Overnight oats', 'Oatmeal'),
          renamed(2, '2026-10-02', 'Overnight oats', 'Oatmeal'),
          for (final (id, date) in const [(3, '2026-11-05'), (4, '2026-11-06')])
            meal(id, [item('Oatmeal', 300), item('Brownie', 200)],
                date: date, description: 'Oatmeal and brownie'),
        ],
            was: 'brownie + oat overnight',
            key: 'browny + oat overnight',
            other: 'oat overnight');
      });

      test('the alias target holds the -ie word: the AI\'s "Cake", renamed '
          '"Brownie" twice, 1.9.0 listed "brownie + oatmeal"', () {
        staysHidden([
          renamed(1, '2026-10-01', 'Brownie', 'Cake', extra: [item('Tea', 30)]),
          renamed(2, '2026-10-02', 'Brownie', 'Cake', extra: [item('Tea', 30)]),
          for (final (id, date) in const [(3, '2026-11-05'), (4, '2026-11-06')])
            meal(id, [item('Cake', 300), item('Oatmeal', 200)],
                date: date, description: 'Oatmeal and brownie'),
        ],
            was: 'brownie + oatmeal',
            key: 'browny + oatmeal',
            other: 'browny + tea');
      });
    });
  });

  // Found by the 2026-12-12 hunt (r2usual-5): the chip, the card and its
  // "From your …" line read "豆浆(无糖)".
  test('an offer names the food and the numbers it learned from as written',
      () {
    final set = meal(1, [mine('豆浆（无糖）', [80, 6, 4, 3])],
        date: '2026-11-03', source: MealSource.appPhoto, corrected: true);
    final shot = meal(2, [item('豆浆（无糖）', 120, p: 8, c: 6, f: 4)]);
    final o = offer([set, shot], shot)!.items.single;
    expect((o.name, o.learnedName), ('豆浆（无糖）', '豆浆（无糖）'));
    final measured = meal(3, [item('豆浆（无糖）（约300毫升）', 120)]);
    final m = offer([set, measured], measured)!.items.single;
    expect((m.name, m.learnedName), ('豆浆（无糖）', '豆浆（无糖）'));
  });

  group('usualLooselyShares (P12)', () {
    Map<String, dynamic> a(List<String> names, {String desc = 'x'}) => {
          'meal_description': desc,
          'food_items': [for (final n in names) item(n, 100)],
        };
    test('reworded pairs meet', () {
      expect(
          usualLooselyShares(a(['Steel-cut oats with berries (~250 g)']),
              a(['Blueberry oatmeal'])),
          isTrue);
      expect(usualLooselyShares(a(['2 eggs']), a(['Eggs'])), isTrue);
      expect(usualLooselyShares(a(['燕麦粥']), a(['蓝莓燕麦片'])), isTrue);
      expect(usualLooselyShares(a(['粥']), a(['皮蛋瘦肉粥'])), isTrue,
          reason: 'one token set inside the other');
      expect(usualLooselyShares(a(['Pb']), a(['Pb and j'])), isTrue);
      expect(usualLooselyShares(a([], desc: 'Green smoothie'),
          a(['Smoothie bowl'])), isTrue);
    });
    test('different foods do not', () {
      expect(usualLooselyShares(a(['Steak']), a(['Iced tea'])), isFalse);
      expect(usualLooselyShares(a(['牛肉面']), a(['鸡蛋'])), isFalse);
      expect(usualLooselyShares(a(['Ham']), a(['Banana'])), isFalse);
      expect(usualLooselyShares(a(['燕麦粥']), a(['白粥'])), isFalse,
          reason: 'one shared CJK character is not enough');
    });
    for (final (one, other) in const [
      // A word that says how it is made or served, or how much there is.
      ('Greek yogurt', 'Greek salad'),
      ('Black coffee', 'Black bean burrito'),
      ('Iced coffee', 'Iced tea'),
      ('Fried egg', 'Fried chicken'),
      ('Hot chocolate', 'Hot dog'),
      ('Large latte', 'Large fries'),
      ('1 cup coffee', '1 cup rice'),
      ('2 slices of pizza', '2 slices of toast'),
      ('红烧茄子', '红烧牛肉面'),
      ('清炒西兰花', '清炒土豆丝'),
      ('水煮蛋', '水煮鱼'),
      ('凉拌黄瓜', '凉拌黄豆芽'),
      ('豆浆（无糖）', '无糖可乐'),
      ('一杯咖啡', '一杯奶茶'),
      ('一碗米饭', '一碗面'),
      ('大杯拿铁', '大杯可乐'),
      // One word begins the other, or ends it by chance.
      ('Ham sandwich', 'Hamburger'),
      ('Egg', 'Eggplant parmesan'),
      ('Pear', 'Peas'),
      ('Corn', 'Cornflakes'),
      ('Ice cream', 'Rice'),
      // Two characters, but not side by side.
      ('牛奶面包', '牛肉包子'),
    ]) {
      test('nor do "$one" and "$other"', () {
        expect(usualLooselyShares(a([one]), a([other])), isFalse);
        expect(usualLooselyShares(a([other]), a([one])), isFalse);
      });
    }
    for (final (one, other) in const [
      ('Iced latte', 'Latte'),
      ('Greek yogurt with honey', 'Yogurt'),
      ('Cheeseburger', 'Burger'),
      ('Fried rice', 'Egg fried rice with shrimp'),
      ('番茄炒蛋', '西红柿炒鸡蛋'),
      ('红烧牛肉面', '牛肉面'),
      ('一碗牛肉面', '红烧牛肉面（大碗）'),
      ('瘦肉皮蛋粥', '皮蛋瘦肉粥'),
      ('土豆丝', '炒马铃薯丝'),
    ]) {
      test('"$one" and "$other" still do', () {
        expect(usualLooselyShares(a([one]), a([other])), isTrue);
        expect(usualLooselyShares(a([other]), a([one])), isTrue);
      });
    }

    test('of several foods: all of one meal, or half of each', () {
      Map<String, dynamic> of(Map<String, num?> foods) => {
            'meal_description': 'x',
            'food_items': [
              for (final MapEntry(:key, :value) in foods.entries)
                {'name': key, 'estimated_calories': ?value},
            ],
          };
      void check(Map<String, num?> one, Map<String, num?> other, bool same) {
        expect(usualLooselyShares(of(one), of(other)), same,
            reason: '$one, $other');
        expect(usualLooselyShares(of(other), of(one)), same,
            reason: '$other, $one');
      }

      const pork = {'红烧肉': 500, '米饭': 230};
      check(pork, {'番茄炒蛋': 200, '米饭': 230}, false);
      check(pork, {'红烧肉': 480, '白米饭': 200, '青菜': 60}, true);
      check(pork, {'米饭': 230}, true); // the rice would be there twice
      check({'Coffee': 5}, {'Bagel': 300, 'Coffee': 5}, true);
      check({'Scrambled eggs': 180, 'Toast': 120, 'Coffee': 5},
          {'Eggs': 150, 'Bacon': 90, 'Toast': 100}, true);
      check({'Steak': 600, 'Fries': 350, 'Ketchup': 20},
          {'Chicken nuggets': 400, 'Fries': 350, 'Ketchup': 20}, false);
      // No calories known: by the number of foods.
      check({'Rice': null, 'Beef': null}, {'Rice': null, 'Tofu': null}, true);
      check({'Rice': 0, 'Beef': 0, 'Kale': 0},
          {'Rice': 0, 'Tofu': 0, 'Corn': 0}, false);
    });
  });
}

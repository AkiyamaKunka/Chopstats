// Search meals: which logged meals hold what is typed, and which of a meal's
// other names it shows as the reason. A name is written by a model, a person
// or an import, in any language; what is typed comes from a phone's keyboard.
import 'package:calorie_tracker/core/meal_search.dart';
import 'package:flutter_test/flutter_test.dart';

MealName _meal(String title, [List<String> otherNames = const []]) => MealName(
    id: 1,
    date: '2026-12-03',
    time: '07:10 PM',
    title: title,
    otherNames: otherNames);

bool _finds(String typed, String title, [List<String> otherNames = const []]) =>
    MealQuery(typed).matches(_meal(title, otherNames));

void main() {
  group('a meal is found', () {
    test('by part of its name, whatever the case', () {
      expect(_finds('ramen', 'Tonkotsu ramen'), isTrue);
      expect(_finds('RAM', 'Tonkotsu ramen'), isTrue);
      expect(_finds('kot', 'Tonkotsu ramen'), isTrue);
      expect(_finds('udon', 'Tonkotsu ramen'), isFalse);
      expect(_finds('rice', 'Burger, iceberg lettuce'), isFalse,
          reason: 'one word is never found across two');
    });

    test('by every word typed, in any order', () {
      expect(_finds('soup beef', 'Beef noodle soup'), isTrue);
      expect(_finds('soup beef egg', 'Beef noodle soup'), isFalse);
      expect(_finds('  beef   soup ', 'Beef noodle soup'), isTrue);
    });

    test('by an English plural or its singular', () {
      for (final (typed, name) in const [
        ('eggs', 'Fried egg'),
        ('eggs', 'Fried eggs'),
        ('Eggs', 'Egg & cheese'),
        ('noodles', 'Beef noodle soup'),
        ('dumplings', 'Pork dumpling'),
        ('potatoes', 'Baked potato'),
        ('sandwiches', 'Ham sandwich'),
        ('strawberries', 'Strawberry yogurt'),
        ('strawberry', 'Strawberries and cream'),
        ('cherry', 'Cherries'),
        ('fried eggs', 'Rice, egg, fried'),
        ('burgers', 'Cheeseburger'),
        ('berries', 'Strawberry yogurt'),
        ('apples', 'Green apple'),
        ('nuts', 'Mixed nut bar'),
        ('leaves', 'Leaf salad'),
        ('loaves', 'Meatloaf'),
        ('half', 'Two halves of a bagel'),
        // Joined words that are the same food.
        ('cakes', 'Cheesecake'),
        ('cakes', 'Pancake with syrup'),
        ('melons', 'Watermelon'),
        ('peas', 'Chickpea curry'),
        ('steaks', 'Cheesesteak'),
        ('sticks', 'Breadstick'),
      ]) {
        expect(_finds(typed, name), isTrue, reason: '$typed in $name');
      }
      for (final (typed, name) in const [
        ('eggs', 'Eggplant parmesan'),
        ('peas', 'Peanut butter'),
        ('fries', 'Chicken stir-fry'),
        ('swiss', 'Swi'),
        ('pies', 'Pickles'),
        ('gas', 'Gazpacho'),
        ('eggs', '炒蛋'),
        // A short singular at the end of another word is not that food.
        ('apples', 'Pineapple juice'),
        ('nuts', 'Glazed donut'),
        ('nuts', 'Coconut milk'),
        ('oats', 'Goat cheese salad'),
      ]) {
        expect(_finds(typed, name), isFalse, reason: '$typed in $name');
      }
    });

    test('in one word or in two', () {
      for (final (typed, name) in const [
        ('hotdog', 'Hot dog with mustard'),
        ('hot dog', 'Hotdog'),
        ('hotdogs', 'Hot dog'),
        ('icecream', 'Vanilla ice cream'),
        ('meatballs', 'Meat ball sub'),
        ('cocacola', 'Coca-Cola'),
        ('7up', '7-Up'),
        ('7 up', '7UP'),
      ]) {
        expect(_finds(typed, name), isTrue, reason: '$typed in $name');
      }
      for (final (typed, name) in const [
        ('hotdog', 'Hot, dog'),
        ('eggrolls', 'Fried egg, roll'),
        ('scone', 'Ice cones'),
      ]) {
        expect(_finds(typed, name), isFalse, reason: '$typed in $name');
      }
    });

    test('without the "and" or "with" between its foods', () {
      expect(_finds('chicken with rice', 'Chicken rice'), isTrue);
      expect(_finds('chicken and rice', 'Rice, chicken'), isTrue);
      expect(_finds('chicken with rice', 'Chicken noodles'), isFalse);
      expect(_finds('and', 'Andouille'), isTrue);
      expect(_finds('and', 'Rice'), isFalse, reason: 'alone it is a word');
    });

    test('by its foods and its restaurant, the words shared among them', () {
      const names = ['Shoyu ramen, small', 'Boiled egg', "McDonald's", '麦当劳'];
      expect(_finds('egg', 'Lunch set', names), isTrue);
      expect(_finds('lunch ramen', 'Lunch set', names), isTrue);
      expect(_finds('麦当劳', 'Lunch set', names), isTrue);
      expect(_finds('ramen tea', 'Lunch set', names), isFalse);
      expect(_finds('small-boiled', 'Lunch set', names), isFalse,
          reason: 'one word is never found across two names');
    });

    test('with or without accents, typed or stored', () {
      for (final (typed, name) in const [
        ('creme', 'Crème brûlée'),
        ('CRÈME', 'Creme caramel'),
        ('smorrebrod', 'Smørrebrød'),
        ('pho bo', 'Phở bò tái'),
        ('phở', 'Pho with beef'),
        ('banh mi dac biet', 'Bánh mì đặc biệt'),
        ('niurou', 'Hóngshāo niúròu miàn'),
        ('gyudon', 'Gyūdon'),
        ('paczki', 'Pączki'),
        ('sis', 'Şiş kebap'),
        // The accent as a character of its own.
        ('creme', 'Cre\u0300me bru\u0302le\u0301e'),
        ('cre\u0300me', 'Crème brûlée'),
      ]) {
        expect(_finds(typed, name), isTrue, reason: '$typed in $name');
      }
      expect(_finds('phở', 'Phad thai'), isFalse);
    });

    test('whatever the width of its letters and digits', () {
      expect(_finds('kfc', 'ＫＦＣ 炸鸡'), isTrue);
      expect(_finds('ＫＦＣ', 'KFC bucket'), isTrue);
      expect(_finds('７up', '7Up'), isTrue);
      expect(_finds('牛奶 ２５０', '牛奶（250 毫升）'), isTrue);
    });

    test('by Chinese as it is typed, inside a longer name too', () {
      expect(_finds('牛肉面', '红烧牛肉面'), isTrue);
      expect(_finds('肉面', '红烧牛肉面'), isTrue);
      expect(_finds('面牛肉', '红烧牛肉面'), isFalse);
      expect(_finds('牛面', '红烧牛肉面'), isFalse);
      expect(_finds('大碗 牛肉', '红烧牛肉面（大碗）'), isTrue);
      expect(_finds('kfc炸鸡', 'KFC 炸鸡'), isTrue);
      expect(_finds('炸鸡kfc', '炸鸡 KFC'), isTrue);
    });

    test('by a word in one food of a list, not by the end of one and the start '
        'of the next', () {
      for (final (typed, list) in const [
        ('鸡蛋', '炸鸡、蛋挞和可乐'),
        ('面包', '日式拉面、包子'),
        ('牛奶', '肥牛，奶茶'),
        ('牛奶', '肥牛；奶茶'),
        ('米粉', '玉米, 粉丝'),
        ('米粉', '玉米; 粉丝'),
        ('鸡蛋', '炸鸡+蛋挞'),
        ('鸡蛋', '炸鸡 ＋ 蛋挞'),
        ('鸡蛋', '炸鸡\n蛋挞'),
        ('egg-roll', 'Fried egg, roll'),
      ]) {
        expect(_finds(typed, list), isFalse, reason: '$typed in $list');
        expect(_finds(typed, '套餐', [list]), isFalse, reason: 'a food: $list');
      }
      expect(_finds('鸡蛋', '炸鸡、番茄炒鸡蛋、可乐'), isTrue);
      expect(_finds('蛋挞 炸鸡', '炸鸡、蛋挞和可乐'), isTrue);
      expect(_finds('炸鸡、蛋挞', '炸鸡、蛋挞和可乐'), isTrue);
      expect(_finds('1,000', '1,000-calorie salad'), isTrue);
    });

    test('with a comma between the words, as with a space', () {
      expect(_finds('Shoyu ramen, small', 'Small bowl of shoyu ramen'), isTrue);
      expect(_finds('米饭、鸡蛋', '早餐', ['煎鸡蛋', '白米饭']), isTrue);
      expect(_finds('米饭，鸡蛋', '早餐', ['煎鸡蛋', '白米饭']), isTrue);
      expect(_finds('米饭、豆浆', '早餐', ['煎鸡蛋', '白米饭']), isFalse);
    });

    test('with "&" for "and", and without its apostrophe', () {
      expect(_finds('mac & cheese', 'Mac and cheese'), isTrue);
      expect(_finds('mac&cheese', 'Mac and cheese'), isTrue);
      expect(_finds('mac and cheese', 'Mac & cheese'), isTrue);
      expect(_finds('chicken and rice', 'Chicken + rice'), isTrue);
      expect(_finds('mcdonalds', 'McDonald’s fries'), isTrue);
      expect(_finds('mcdonald’s', "McDonald's fries"), isTrue);
      expect(_finds('7 eleven', '7-Eleven hot dog'), isTrue);
    });

    test('in a script that is not folded, and by an emoji', () {
      expect(_finds('БОРЩ', 'Борщ со сметаной'), isTrue);
      expect(_finds('сметаной борщ', 'Борщ со сметаной'), isTrue);
      expect(_finds('щи', 'Борщ со сметаной'), isFalse);
      expect(_finds('ไทย', 'ผัดไทย'), isTrue);
      expect(_finds('🍜', 'Lunch 🍜'), isTrue);
      expect(_finds('🍜', 'Lunch 🍕'), isFalse);
    });

    test('by the whole of a word in such a script, not by what folding leaves',
        () {
      expect(_finds('борщ2', '2 eggs'), isFalse);
      expect(_finds('ไทย7', '7Up'), isFalse);
      expect(_finds('𰻝𰻝面', '牛肉面'), isFalse);
      expect(_finds('𰻝𰻝面', '油泼𰻝𰻝面'), isTrue);
    });

    test('whatever marks stand on their own between the words', () {
      expect(_finds('beef - noodles', 'Beef noodle soup, noodles'), isTrue);
      expect(_finds('mac & cheese', 'Mac cheese'), isTrue);
      expect(_finds('burger + fries', 'Burger, fries'), isTrue);
      expect(_finds('牛肉面 （', '红烧牛肉面'), isTrue);
    });

    test('with or without the ® and ™ of a brand', () {
      expect(_finds('Big Mac® meal', 'Big Mac meal'), isTrue);
      expect(_finds('Whopper™', 'Whopper'), isTrue);
      expect(_finds('麦当劳巨无霸', '麦当劳®巨无霸'), isTrue);
    });
  });

  test('a word is told from its letters inside another', () {
    bool names(String typed, String title,
            [List<String> others = const []]) =>
        MealQuery(typed).names(_meal(title, others));
    for (final (typed, name) in const [
      ('egg', 'Fried eggs'),
      ('eggs', 'Fried egg'),
      ('burger', 'Hamburger'),
      ('cake', 'Cheesecake'),
      ('berry', 'Strawberries'),
      ('tomato', 'Tomatoes'),
      ('noodle soup', 'Soup with noodles'),
      ('hot dog', 'Hotdogs'),
      ('ice cream', 'Icecream'),
      ('KFC', 'kfc bucket'),
      ('牛肉', '红烧牛肉面'),
      ('🍜', 'Lunch 🍜'),
      ('щ', 'Борщ'),
    ]) {
      expect(names(typed, name), isTrue, reason: '$typed in $name');
    }
    for (final (typed, name) in const [
      ('egg', 'Eggplant parmesan'),
      ('egg', 'Veggie burger'),
      ('ice', 'Fried rice'),
      ('tea', 'Steamed bun'),
      ('apple', 'Pineapple'),
      ('ham', 'Graham cracker'),
      ('pie', 'Piece of toast'),
      ('ram', 'Ramen'), // on its way
      ('egg ramen', 'Eggplant ramen'),
      ('2', '250 ml milk'),
    ]) {
      expect(names(typed, name), isFalse, reason: '$typed in $name');
      expect(_finds(typed, name), isTrue, reason: '$typed in $name');
    }
    expect(names('egg', 'Lunch set', ['Eggplant', 'Boiled egg']), isTrue);
    expect(names('', 'Lunch set'), isTrue);
  });

  test('nothing typed asks for nothing, and every meal is listed', () {
    for (final typed in const ['', '   ', '\u3000', ' , ', '（', '&', '®']) {
      final query = MealQuery(typed);
      expect(query.isEmpty, isTrue, reason: '"$typed"');
      expect(query.matches(_meal('')), isTrue);
      expect(query.why(_meal('Lunch', ['Rice'])), isEmpty);
    }
    expect(MealQuery('rice').isEmpty, isFalse);
  });

  group('the reason', () {
    List<String> why(String typed, String title,
            [List<String> otherNames = const []]) =>
        MealQuery(typed).why(_meal(title, otherNames));

    test('is not said when the name has the word in its other number', () {
      expect(MealQuery('eggs').why(_meal('Fried egg', ['Boiled eggs'])), isEmpty);
      expect(MealQuery('eggs').why(_meal('Lunch', ['Rice', 'Fried egg'])),
          ['Fried egg']);
    });

    test('is not said when the name says it', () {
      expect(why('ramen', 'Tonkotsu ramen', ['Ramen egg', 'Pork']), isEmpty);
      expect(why('ramen tonkotsu', 'Tonkotsu ramen', ['Ramen']), isEmpty);
    });

    test('is the first other name that holds a word the title lacks', () {
      const foods = ['Rice', 'Shoyu ramen, small', 'Ramen egg'];
      expect(why('ramen', 'Lunch set', foods), ['Shoyu ramen, small']);
      expect(why('lunch egg', 'Lunch set', foods), ['Ramen egg']);
      expect(why('mcdonald', 'Big Mac', ['Bun', "McDonald's", '麦当劳']),
          ["McDonald's"]);
      expect(why('牛肉', '午餐', ['米饭', '红烧牛肉']), ['红烧牛肉']);
    });

    test('is as many names as the words need, in the meal\'s order', () {
      const foods = ['White rice', 'Fried egg', 'Miso soup'];
      expect(why('miso rice', 'Breakfast', foods), ['White rice', 'Miso soup']);
      expect(why('fried egg', 'Breakfast', foods), ['Fried egg'],
          reason: 'one name holds both');
    });

    test('is said when the name only has the end of one food and the start of '
        'the next', () {
      expect(why('鸡蛋', '炸鸡、蛋挞', ['炸鸡', '蛋挞', '煎鸡蛋']), ['煎鸡蛋']);
    });

    test('is said when the word is in the part of the name that is not seen',
        () {
      const name = 'Beef noodle soup, bok choy and smashed cucumber';
      final meal = _meal(name, ['Beef noodle soup', 'Smashed cucumber']);
      List<String> seen(String typed, String shown) =>
          MealQuery(typed).why(meal, shown: shown);
      expect(seen('cucumber', name), isEmpty);
      expect(seen('cucumber', 'Beef noodle soup, bok'), ['Smashed cucumber']);
      expect(seen('cucumber', 'Beef noodle soup, bok choy and smashed cucu'),
          ['Smashed cucumber'],
          reason: 'half a word says nothing');
      expect(seen('beef cucumber', 'Beef noodle soup, bok'),
          ['Smashed cucumber']);
      expect(seen('beef', 'Beef noodle soup, bok'), isEmpty);
    });

    test('can be asked of what a row shows, each word in any of its lines', () {
      final query = MealQuery('beef cucumber');
      expect(query.isIn(['Beef noodle soup, bok', 'Smashed cucumber']), isTrue);
      expect(query.isIn(['Beef noodle soup, bok', 'Smashed']), isFalse);
      expect(query.isIn(const []), isFalse);
      expect(MealQuery('').isIn(const ['']), isTrue);
    });

    test('is its food for a meal without a name', () {
      expect(why('rice', '', ['Fried rice']), ['Fried rice']);
    });
  });
}

// The day and the time of day that words name (lib/core/meal_when.dart),
// sentence by sentence, as people type them in Describe a meal. A meal that
// is moved without need is worse than one that stays on the page's own day:
// the second half is what must NOT move one, and the days of the middle part
// are only offered.
import 'package:calorie_tracker/core/meal_when.dart';
import 'package:flutter_test/flutter_test.dart';

/// Wednesday 23 December 2026, 3:04 PM.
final _now = DateTime(2026, 12, 23, 15, 4);

const _tue = '2026-12-22';
const _mon = '2026-12-21';
const _sun = '2026-12-20';
const _sat = '2026-12-19';
const _fri = '2026-12-18';

/// '07:00 PM' as minutes.
int _at(int hour, [int minute = 0]) => hour * 60 + minute;

/// "Yesterday", not "Monday".
bool _counted(String words) =>
    RegExp('yesterday|last night|昨').hasMatch(words.toLowerCase());

void main() {
  String? dayOf(String words, {DateTime? now}) => mealWhen(words, now ?? _now).day;
  int? timeOf(String words, {DateTime? now}) =>
      mealWhen(words, now ?? _now).minute;

  group('words that name the day', () {
    for (final (words, day, minute) in <(String, String, int?)>[
      // Counted from today.
      ('yesterday I had ramen for dinner', _tue, _at(19)),
      ('Yesterday, two eggs and toast', _tue, null),
      ('ramen yesterday', _tue, null),
      ('What I ate yesterday: a tuna sandwich', _tue, null),
      ('Had a burger and fries for lunch yesterday.', _tue, _at(12, 30)),
      ('for yesterday: a tuna sandwich', _tue, null),
      ('yesterday morning I had porridge', _tue, _at(8)),
      ('YESTERDAY AFTERNOON a slice of cheesecake', _tue, _at(15)),
      ("Yesterday’s dinner: steak and chips", _tue, _at(19)),
      ("yesterday's lunch was a chicken salad", _tue, _at(12, 30)),
      ('yesterdays breakfast, two pancakes', _tue, _at(8)),
      ('Yesterdays lunch chicken salad', _tue, _at(12, 30)),
      ('yday lunch: subway sandwich', _tue, _at(12, 30)),
      ('ystd dinner sushi', _tue, _at(19)),
      ('last night at midnight, a bowl of cereal', _tue, _at(22, 30)),
      ('last night: dumplings and a beer', _tue, _at(19)),
      ("Last night's dinner: roast chicken", _tue, _at(19)),
      ('I ate half a pizza last night', _tue, _at(19)),
      ('I had pizza again last night', _tue, _at(19)),
      ('late last night I had a bowl of cereal', _tue, _at(22, 30)),
      ('late-night snack yesterday: crisps', _tue, _at(22, 30)),
      ('We ordered Thai last night, I had pad thai', _tue, _at(19)),
      ('I made pasta last night', _tue, _at(19)),
      ('Yesterday I made pasta with tomato sauce', _tue, null),
      ('Yesterday I ate the soup I made', _tue, null),
      ('grilled salmon with rice last night', _tue, _at(19)),
      ("Burger yesterday, didn't finish the fries", _tue, null),
      ('Burger yesterday, skipped the bun', _tue, null),
      ('an everything bagel yesterday', _tue, null),
      ('overnight oats yesterday morning', _tue, _at(8)),
      ('mac and cheese yesterday', _tue, null),
      ('yesterday: eggs for breakfast, salad for lunch, steak for dinner',
          _tue, null),
      ('the day before yesterday I had sushi', _mon, null),
      ('two days ago, pancakes for breakfast', _mon, _at(8)),
      ('3 days ago I had a kebab', _sun, null),
      // Weekdays: the last one before today.
      ('on Monday I had a salad for lunch', _mon, _at(12, 30)),
      ('a salad on Monday', _mon, null),
      ('last Friday we had tacos', _fri, null),
      ('last Sunday: roast beef', _sun, null),
      ('this past Friday, sushi', _fri, null),
      ('Friday night: pizza', _fri, _at(19)),
      ('Friday: pizza', _fri, null),
      ('Saturday, fish and chips', _sat, null),
      ('Sunday dinner: roast chicken', _sun, _at(19)),
      ('For Sunday lunch I had a roast', _sun, _at(12, 30)),
      ('ramen for dinner Friday', _fri, _at(19)),
      ('Mon lunch: soup', _mon, _at(12, 30)),
      ('burger on Sat', _sat, null),
      ('Monday around 1pm I had a wrap', _mon, _at(13)),
      ('Monday 8pm: ramen', _mon, _at(20)),
      ('Mon 1pm wrap', _mon, _at(13)),
      ('Friday 19:30 pizza', _fri, _at(19, 30)),
      // Dates.
      ('Dec 21 lunch: ramen', _mon, _at(12, 30)),
      ('December 21st, a burrito', _mon, null),
      ('Dec. 18: pizza', _fri, null),
      ('on the 21st I had a curry', _mon, null),
      ('21 Dec, fish pie', _mon, null),
      ('the 21st of December: curry', _mon, null),
      ('ramen on 12/21', _mon, null),
      ('12/21 lunch: ramen', _mon, _at(12, 30)),
      ('21/12: ramen', _mon, null),
      ('12/21/2026 ramen', _mon, null),
      ('2026-12-21 ramen', _mon, null),
      ('Nov 8: birthday cake', '2026-11-08', null), // 45 days
      ('yesterday, Dec 22, a pie', _tue, null),
      // Chinese, counted from today.
      ('昨天中午吃了一碗牛肉面', _tue, _at(12, 30)),
      ('昨天吃了一碗牛肉面，加了一个鸡蛋', _tue, null),
      ('昨晚吃了一盘饺子', _tue, _at(19)),
      ('昨晚吃的火锅', _tue, _at(19)),
      ('昨天晚上和朋友吃了烤肉', _tue, _at(19)),
      ('昨天早上两个包子一杯豆浆', _tue, _at(8)),
      ('昨天早饭：两个包子', _tue, _at(8)),
      ('昨天的午饭：黄焖鸡米饭', _tue, _at(12, 30)),
      ('昨天的晚饭是番茄炒蛋和米饭', _tue, _at(19)),
      ('昨天的晚饭番茄炒蛋', _tue, _at(19)),
      ('补一下昨晚的：炸鸡半只', _tue, _at(19)),
      ('昨晚半夜吃了泡面', _tue, _at(22, 30)),
      ('补记昨天的晚饭，一碗炒饭', _tue, _at(19)),
      ('昨日午餐 沙拉', _tue, _at(12, 30)),
      ('昨天下午茶一块蛋糕', _tue, _at(15)),
      ('昨晚夜宵吃了烧烤', _tue, _at(22, 30)),
      ('昨晚点的外卖，一份黄焖鸡米饭', _tue, _at(19)),
      ('昨晚吃了半碗面没吃完', _tue, _at(19)),
      ('昨天早饭包子，午饭面条，晚饭火锅', _tue, null),
      ('昨天太热了，吃了一碗凉面', _tue, null),
      ('昨天吃了一点米饭', _tue, null),
      ('前天吃了麻辣烫', _mon, null),
      ('前天晚上吃了麻辣烫', _mon, _at(19)),
      ('前晚一碗馄饨', _mon, _at(19)),
      ('大前天中午吃了披萨', _sun, _at(12, 30)),
      ('两天前吃了一个汉堡', _mon, null),
      ('三天前的晚饭：火锅', _sun, _at(19)),
      ('昨晚没忍住，吃了一包薯片', _tue, _at(19)),
      ('昨天吃了一碗面，还有一个鸡蛋', _tue, null),
      ('昨天晚饭没吃多少，半碗粥', _tue, _at(19)),
      ('昨晚睡前喝了牛奶', _tue, _at(19)),
      // Chinese weekdays and dates. A week begins on Monday.
      ('周一中午吃了沙拉', _mon, _at(12, 30)),
      ('星期一吃了沙拉', _mon, null),
      ('礼拜天晚上吃了火锅', _sun, _at(19)),
      ('周五晚饭：披萨', _fri, _at(19)),
      ('上周五吃了火锅', _fri, null),
      ('上个星期五晚上吃了火锅', _fri, _at(19)),
      ('上周一吃了火锅', '2026-12-14', null),
      ('上周日吃了火锅', _sun, null),
      ('上上周五吃了火锅', '2026-12-11', null),
      ('这周一吃了火锅', _mon, null),
      ('本周二吃了火锅', _tue, null),
      ('12月21日吃了火锅', _mon, null),
      ('12月21号晚上吃了火锅', _mon, _at(19)),
      ('１２月２１日，火锅', _mon, null),
      ('十二月二十一日吃了火锅', _mon, null),
      ('2026年12月21日，火锅', _mon, null),
      ('21号吃了火锅', _mon, null),
      ('二十一号中午吃了火锅', _mon, _at(12, 30)),
      ('12/21 火锅', _mon, null),
      ('21号7点吃了火锅', _mon, null),
      ('21号晚7点吃了火锅', _mon, _at(19)),
      ('周一八点半吃了包子', _mon, null),
      ('周一早上八点半吃了包子', _mon, _at(8, 30)),
      ('周日三点吃了蛋糕', _sun, _at(15)),
      ('周五点了火锅', _fri, null),
      ('周一点了一份炒面', _mon, null),
      // A clock wins over the meal and the part of the day.
      ('dinner yesterday at 8: ramen', _tue, _at(20)),
      ('yesterday at 8pm I had ramen', _tue, _at(20)),
      ('yesterday at 8:30 p.m., ramen', _tue, _at(20, 30)),
      ('yesterday 19:45 ramen', _tue, _at(19, 45)),
      ('yesterday breakfast at 9 with eggs', _tue, _at(9)),
      ('lunch at 1 yesterday', _tue, _at(13)),
      ('last night at 11pm, noodles', _tue, _at(23)),
      ('last night at 11 ramen', _tue, _at(23)),
      ('yesterday dinner at 9 sushi', _tue, _at(21)),
      ('last night around 9 I had popcorn', _tue, _at(21)),
      ('yesterday around 1 I had a wrap', _tue, _at(13)),
      ('昨天早8点两个包子', _tue, _at(8)),
      ('昨天晚7点吃了面', _tue, _at(19)),
      ('昨天晚7:30吃了面', _tue, _at(19, 30)),
      ('yesterday at 1am a sandwich', _tue, _at(1)),
      ('昨天晚上八点吃了拉面', _tue, _at(20)),
      ('昨晚8点半吃了拉面', _tue, _at(20, 30)),
      ('昨晚十点吃了泡面', _tue, _at(22)),
      ('昨天早上七点半喝了一杯豆浆', _tue, _at(7, 30)),
      ('昨天中午一点吃了盖饭', _tue, _at(13)),
      ('昨天中午十二点吃了盖饭', _tue, _at(12)),
      ('昨天下午三点一刻喝了奶茶', _tue, _at(15, 15)),
      ('昨天20:15吃了面', _tue, _at(20, 15)),
      ('昨天晚上8:15吃了面', _tue, _at(20, 15)),
      ('昨天凌晨一点吃了泡面', _tue, _at(1)),
      ('昨天三点吃了个苹果', _tue, _at(15)),
      // One that says nothing of morning or evening gives no time.
      ('yesterday at 8 I had ramen', _tue, null),
      ('昨天八点吃了面', _tue, null),
      ('yesterday at 8am toast, at 1pm soup', _tue, null),
      // A number that is no clock.
      ('yesterday at 7-Eleven, a hot dog', _tue, null),
      ('yesterday at 5 Guys, a burger', _tue, null),
      ('dinner yesterday at 5 Guys', _tue, _at(19)),
      ('yesterday at 8 ramen', _tue, null), // morning or evening?
      ('yesterday around 8 dumplings', _tue, null),
      ('昨晚我们三人点了一桌菜', _tue, _at(19)),
      ('last night I had a kebab, forgot to log it today', _tue, _at(19)),
      ('昨晚吃了烤肉，今天补记', _tue, _at(19)),
    ]) {
      test(words, () {
        expect(dayOf(words), day);
        expect(mealWhen(words, _now).sure, isTrue);
        expect(timeOf(words), minute);
      });
    }
  });

  // The page offers the day these name, and stays on its own.
  group('words that name a day in doubt', () {
    for (final (words, day, minute) in <(String, String, int?)>[
      ('yesterday I had a burrito, same place', _tue, null),
      ("Yesterday lunch: chili, didn't eat the bread", _tue, _at(12, 30)),
      ('For dinner yesterday I bought a burrito', _tue, _at(19)),
      ('昨天中午在便利店买了两个饭团吃', _tue, _at(12, 30)),
      ('昨晚打包了一份炒饭，回家吃了', _tue, _at(19)),
      ('昨天没吃早饭，中午吃了一碗面', _tue, _at(8)),
      // Which one? The latest.
      ('last Monday I had a salad', _mon, null), // two days ago, or nine
      ('last Mon: a salad', _mon, null),
      // A day with its food right after it.
      ('周一烤鱼', _mon, null),
      ('周一一碗面', _mon, null),
      ('上周五烤鱼', _fri, null),
      ('21号火鸡', _mon, null),
      // Told with what was eaten since.
      ('only coffee, I ate too much yesterday', _tue, null),
      ('I was sick yesterday, toast and tea', _tue, null),
      ('Was up late last night, a coffee', _tue, _at(22, 30)),
      ('worked out last night, protein shake', _tue, _at(19)),
      ('overnight oats I put in the fridge last night', _tue, _at(19)),
      ('昨天熬夜，喝了一杯咖啡', _tue, null),
      ('昨晚点的披萨还有两块，吃了一块', _tue, _at(19)),
      ('昨天做多了，中午接着吃红烧肉', _tue, _at(12, 30)),
      ('昨天朋友送了一盒巧克力，吃了三颗', _tue, null),
      ('昨晚睡得晚，一杯咖啡', _tue, _at(19)),
      // A weekday in the middle of the sentence.
      ('had sushi Friday night with friends', _fri, _at(19)),
      ('pancakes Saturday morning', _sat, _at(8)),
      ('burger Saturday lunch', _sat, _at(12, 30)),
      ('last night I had leftover pizza', _tue, _at(19)),
      ('yesterday lunch: a sandwich I bought at the station', _tue,
          _at(12, 30)),
      ('昨晚打包的炒饭吃了一半', _tue, _at(19)),
      ('昨晚买了一份炒饭吃了', _tue, _at(19)),
    ]) {
      test(words, () {
        expect(mealWhen(words, _now),
            MealWhen(day: day, sure: false, counted: _counted(words), minute: minute));
      });
    }
    for (final words in [
      // Food of that day, eaten now.
      'the pizza I bought yesterday',
      "yesterday's leftovers",
      "yesterday's pizza",
      "last night's pizza",
      "I had last night's dinner for lunch",
      'the soup I made yesterday',
      'chicken my wife cooked last night',
      'bread baked yesterday',
      'the steak I defrosted yesterday',
      'the cake I got on Sunday',
      '昨天买的面包',
      '昨天买了一袋面包',
      '昨天剩的披萨',
      '昨天没吃完的蛋糕',
      "yesterday's dinner again",
      '昨晚剩下的菜',
      '昨天的面包',
      '昨晚的披萨',
      '昨天晚上的披萨',
      '昨天做的红烧肉配米饭',
      '昨晚我妈包的饺子',
      '吃了昨晚点的披萨',
      '吃了昨天的晚饭当午饭',
      '把昨天的晚饭热了吃',
      '三天前的面包',
      '隔夜饭，昨天的',
      '12月21日的蛋糕',
      // Told about for another reason.
      "didn't eat yesterday, so a big breakfast",
      'I had what I had yesterday',
      'slept badly last night, porridge for breakfast',
      '昨晚没吃饭，早上吃了两个包子',
      '昨晚没睡好，早饭喝了粥',
      '昨晚喝多了，喝了碗粥',
    ]) {
      test(words, () {
        final said = mealWhen(words, _now);
        expect(said.day, isNotNull);
        expect(said.sure, isFalse);
      });
    }
  });

  group('words that move no meal', () {
    for (final words in [
      '',
      '  \n ',
      'two eggs and toast with butter',
      '一碗牛肉面加一个鸡蛋',
      'half a roast duck, rice',
      // Today, or now.
      'today I had ramen',
      'ramen tonight',
      'this morning: porridge',
      '今天中午吃了面',
      '今早两个包子',
      '刚才吃了一个苹果',
      // Two days.
      'pasta yesterday and today',
      'yesterday I had pizza, today a salad',
      'pizza on Monday and sushi on Tuesday',
      '昨天吃了面，今天吃了饭',
      '昨天前天都吃了面',
      'eggs for breakfast, yesterday ramen for dinner',
      'a salad, and yesterday a burger',
      'yesterday, Dec 21, a pie',
      '早饭吃了包子，昨天晚饭吃了面',
      '周一到周五每天一个苹果',
      // Compared with another day, or counted from it.
      'leftover pizza from last night',
      'cold pizza from yesterday',
      "I haven't eaten since yesterday, so a big burger",
      'the same lunch as yesterday',
      'same as yesterday',
      'porridge like yesterday',
      'more rice than yesterday',
      "the rest of Monday's cake",
      'skipped dinner yesterday, big breakfast',
      '和昨天一样的早餐',
      '跟昨天同样的面',
      '比昨天多半碗饭',
      // Which one?
      'on Wednesday I had a salad', // it is Wednesday
      '周三吃了沙拉',
      '12/11 ramen',
      'ramen on 11/12',
      'last week I had sushi',
      'last weekend: barbecue',
      'the other day I had sushi',
      '上周吃了火锅',
      '周末吃了火锅',
      '前几天吃了火锅',
      'every Friday I have pizza',
      'on Mondays I have oats',
      '每周五吃披萨',
      '以前天天吃面',
      'last night at 1am, noodles', // that was today
      '昨晚十二点吃了泡面',
      '昨晚凌晨两点吃了泡面',
      '昨天晚上两点吃了泡面',
      '昨晚凌晨吃了泡面',
      '昨晚半夜1点吃了泡面',
      // To come, or too long ago.
      'next Friday: pizza',
      'on Friday 25 December',
      'pizza for tomorrow',
      '下周五吃火锅',
      '这周五吃火锅',
      '明天的早饭',
      'Dec 24: turkey',
      '12月24日吃了火锅',
      '24号吃了火锅', // a slip, not 24 November
      '29号晚饭火锅',
      'on the 24th I had turkey',
      'Nov 7: birthday cake', // 46 days
      'Jul 4: hot dogs',
      '46 days ago I had a pie',
      '12/21/2025 ramen',
      'Feb 30: cake',
      // Names and numbers that are no day.
      'Sunday roast with gravy',
      'a TGI Friday’s burger',
      'Ruby Tuesday salad bar',
      'Good Friday fish',
      'Good Friday lunch, fish',
      'every Saturday morning pancakes',
      'Sun Chips and a coke',
      'pasta with sun-dried tomatoes',
      'sat down for a plate of pasta',
      '3/4 cup of rice',
      '1/2 pizza',
      '24/7 diner burger',
      '16/8 fast, then two eggs',
      '80/20 beef patty',
      '10/10 pizza',
      '7/11 hot dog',
      '3号桌的套餐',
      '5号套餐',
      '一周一次的火锅',
      '一周三个苹果',
      '每周五烤鱼',
      '周一到周三烤鱼',
      '周一三五烤鱼',
      '7号店的汉堡',
      '星期五餐厅的牛排',
      '一日三餐',
      '目前天气冷，喝了羊汤',
      '睡前晚上喝了牛奶',
      'Mars bar, 2 of them',
      'Dec 21-22, pizza',
    ]) {
      test(words.trim().isEmpty ? 'nothing (${words.length})' : words,
          () => expect(dayOf(words), isNull));
    }
  });

  test('a day counted from today says so; one with a name of its own does not',
      () {
    expect(mealWhen('yesterday: ramen', _now).counted, isTrue);
    expect(mealWhen('前天吃了面', _now).counted, isTrue);
    expect(mealWhen('last night: ramen', _now).counted, isTrue);
    for (final words in ['on Tuesday: ramen', '12月22日吃了面', '12/22 ramen',
      'yesterday, Dec 22: ramen']) {
      expect(mealWhen(words, _now).day, _tue, reason: words);
      expect(mealWhen(words, _now).counted, isFalse, reason: words);
    }
  });

  test('the time of day, whatever the day', () {
    expect(mealWhen('breakfast: two eggs', _now),
        const MealWhen(minute: 8 * 60, earlier: 8 * 60));
    expect(mealWhen('晚饭一碗面', _now),
        const MealWhen(minute: 19 * 60, earlier: 19 * 60));
    expect(mealWhen('leftover pizza for lunch', _now),
        const MealWhen(minute: 12 * 60 + 30, earlier: 12 * 60 + 30));
    expect(mealWhen('a bagel', _now), const MealWhen());
  });

  group('a time earlier on the day', () {
    for (final (words, minute) in <(String, int)>[
      ('An apple at 3 pm', _at(15)),
      ('I had a bagel for breakfast at 8 am', _at(8)),
      ('Dumplings for lunch', _at(12, 30)),
      ('15:00 an apple', _at(15)),
      ('a wrap for lunch at 1', _at(13)),
      ("soup at 1 o'clock", _at(13)),
      ('this morning: porridge', _at(8)),
      ("Burger for lunch, didn't finish the fries", _at(12, 30)),
      ('下午三点吃了一个苹果', _at(15)),
      ('下午三点半两个包子', _at(15, 30)),
      ('早上七点半喝了一碗皮蛋瘦肉粥', _at(7, 30)),
      ('早饭两个包子', _at(8)),
      ('今天中午吃了面', _at(12, 30)),
      ('中午吃了一碗拉面', _at(12, 30)),
      ('今早两个包子', _at(8)),
      ('三点吃了个苹果', _at(15)),
      ('午饭没吃完，半碗面', _at(12, 30)),
    ]) {
      test(words, () {
        final said = mealWhen(words, _now);
        expect(said.earlier, minute);
        expect(said.earlierSure, isTrue);
        expect(said.day, isNull);
        // A usual time is a guess, a clock is none.
        final clock = RegExp(r'[0-9]|点').hasMatch(words);
        expect(said.earlierClock, clock);
      });
    }

    for (final (words, minute) in <(String, int)>[
      ('skipped breakfast, a big burger', _at(8)),
      ('an apple after lunch', _at(12, 30)),
      ('post-lunch espresso', _at(12, 30)),
      ('fasted until 2 pm, then two eggs', _at(14)),
      ('a breakfast burrito', _at(8)),
      ('没吃早饭，吃了一个汉堡', _at(8)),
      ('午饭后吃了一个苹果', _at(12, 30)),
      ('早上跑步，一根香蕉', _at(8)),
    ]) {
      test('may not be that of the meal: $words', () {
        final said = mealWhen(words, _now);
        expect(said.earlier, minute);
        expect(said.earlierSure, isFalse);
      });
    }

    for (final words in [
      'a bagel',
      'two burritos at 3',
      '2 slices at 3, a coke',
      'coffee 1:15 ratio',
      'soup at 8', // morning or evening?
      'eggs for breakfast, a burger for lunch',
      'dinner rolls with butter',
      'lunch meat and cheese',
      '午餐肉炒饭',
      '蛋白质三点五克',
      '水果三点二元',
      '吃了一点米饭',
      'ramen tonight',
      '今晚吃了火锅',
      // Of another day, or of many.
      'the same lunch as yesterday',
      'leftovers of last night at 3 pm, and yesterday',
      'every day a banana for breakfast',
      'pasta yesterday, today soup for lunch',
      'yesterday an apple at 3 pm',
      '昨天午饭吃了面',
    ]) {
      test('none: $words', () => expect(mealWhen(words, _now).earlier, isNull));
    }
  });

  test('the times of several meals', () {
    const usual = [8 * 60, 12 * 60 + 30, 19 * 60];
    for (final words in [
      'Yesterday: eggs for breakfast, a burger for lunch, pizza for dinner',
      '昨天早饭豆浆油条，午饭牛肉面，晚饭火锅',
    ]) {
      expect(mealTimes(words), usual, reason: words);
    }
    for (final words in ['ramen for dinner', 'a bagel', '',
      'yesterday: eggs for breakfast at 9 am, soup for lunch',
      'yesterday: skipped breakfast, soup for lunch, pizza for dinner',
      'yesterday I had breakfast for dinner', '昨天把早饭当午饭吃了',
      "yesterday: last night's dinner for lunch"]) {
      expect(mealTimes(words), isEmpty, reason: words);
    }
  });

  test('after midnight, tonight is the evening before', () {
    final late = DateTime(2026, 12, 23, 0, 20);
    for (final (words, minute) in [
      ('hot pot tonight', _at(19)),
      ('Tonight we had hot pot', _at(19)),
      ('this evening: hot pot', _at(19)),
      ('tonight at 9 pm, hot pot', _at(21)),
      ('今晚吃了火锅', _at(19)),
      ('今天晚上八点吃了火锅', _at(20)),
      ('今晚夜宵吃了烧烤', _at(22, 30)),
    ]) {
      expect(mealWhen(words, late),
          MealWhen(day: _tue, counted: true, minute: minute), reason: words);
    }
    for (final words in ['tonight at 0:10, noodles', '今晚十二点吃了泡面', //
      '今天凌晨吃了泡面', 'today I had toast, tonight hot pot', 'hot pot']) {
      expect(dayOf(words, now: late), isNull, reason: words);
    }
    expect(dayOf('hot pot tonight', now: DateTime(2026, 12, 23, 4)), isNull);
  });

  test('over the turn of a month and of a year, and when the clock changes',
      () {
    final newYear = DateTime(2027, 1, 1, 9);
    expect(dayOf('last night: dumplings', now: newYear), '2026-12-31');
    expect(dayOf('Dec 30 lunch: soup', now: newYear), '2026-12-30');
    expect(dayOf('30号吃了面', now: newYear), '2026-12-30');
    expect(dayOf('on the 15th I had soup', now: newYear), '2026-12-15');
    expect(dayOf('12/30 ramen', now: newYear), '2026-12-30');
    // There was no 31 November, and 31 October is over 45 days ago.
    expect(dayOf('31号吃了面', now: DateTime(2026, 12, 20)), isNull);
    expect(dayOf('29号吃了面', now: DateTime(2027, 3, 5)), isNull);
    // The clock went back in the US on 1 November 2026: a day of 25 hours.
    expect(dayOf('yesterday: soup', now: DateTime(2026, 11, 1, 23, 30)),
        '2026-10-31');
    expect(dayOf('yesterday: soup', now: DateTime(2026, 11, 2, 0, 30)),
        '2026-11-01');
  });

  test('every weekday, said on every day of a week', () {
    const en = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', //
      'Saturday', 'Sunday'];
    const zh = ['一', '二', '三', '四', '五', '六', '日'];
    for (var today = 0; today < 7; today++) {
      final now = DateTime(2026, 12, 21 + today, 12);
      String on(int day) => '2026-12-${day.toString().padLeft(2, '0')}';
      for (var weekday = 0; weekday < 7; weekday++) {
        final past = weekday < today ? 21 + weekday : 14 + weekday;
        final reason = '${en[weekday]} on ${en[today]}';
        expect(dayOf('on ${en[weekday]} I had soup', now: now),
            weekday == today ? isNull : on(past), reason: reason);
        expect(dayOf('周${zh[weekday]}喝了汤', now: now),
            weekday == today ? isNull : on(past), reason: reason);
        expect(dayOf('last ${en[weekday]} I had soup', now: now),
            on(weekday < today ? 21 + weekday : 14 + weekday), reason: reason);
        expect(mealWhen('last ${en[weekday]} I had soup', now).sure,
            weekday >= today, reason: reason);
        expect(dayOf('上周${zh[weekday]}喝了汤', now: now), on(14 + weekday),
            reason: reason);
        expect(dayOf('这周${zh[weekday]}喝了汤', now: now),
            weekday < today ? on(21 + weekday) : isNull, reason: reason);
        expect(dayOf('下周${zh[weekday]}喝汤', now: now), isNull,
            reason: reason);
      }
    }
  });

  test('a pasted page is read as fast as it is typed', () {
    final long = 'the soup we had, 吃了一点 12 3/4 at 8 ' * 5000;
    final watch = Stopwatch()..start();
    mealWhen(long, _now);
    mealWhen('昨' * 100000, _now);
    mealWhen('1' * 100000, _now);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });
}

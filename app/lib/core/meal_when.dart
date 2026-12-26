/// When a meal was eaten, as far as the words that describe it say so:
/// "yesterday I had ramen for dinner" is a meal of yesterday, at dinner time.
///
/// English and Chinese, on the phone, with no AI. The Describe page shows
/// what [mealWhen] finds while the user types, with a way back to its own day
/// (ui/screens/add_flow.dart). It cannot read every sentence right. A day in
/// doubt is not [MealWhen.sure]: the page offers it, and stays on its own.
///
///  * The day may be that of something else: the pizza bought yesterday, last
///    night's leftovers, 昨天剩的, "I was up late last night".
///  * It could be another one: "last Monday" on a Thursday, 24号火鸡.
///
/// Before 4 AM "tonight" (今晚) is the evening that has just ended.
///
/// A meal of the day the words were typed on has a time of its own as well,
/// [MealWhen.earlier]: "an apple at 3 pm", 午饭吃了面, typed in the evening.
///
/// No day at all is named by words
///
///  * with two days, or a day and today;
///  * that compare with a day ("the same as yesterday"), or tell of every one;
///  * with a day that nothing tells: "Friday" on a Friday, "12/11", a time
///    after midnight of "last night";
///  * with a day to come, or one more than [maxDaysBack] days ago.
///
/// Pinned sentence by sentence in test/core/meal_when_test.dart.
library;

import 'coerce.dart' show addCalendarDays, calendarDaysBetween, isoDate;

/// The oldest day that words can name.
const int maxDaysBack = 45;

class MealWhen {
  const MealWhen(
      {this.day,
      this.sure = true,
      this.counted = false,
      this.minute,
      this.earlier,
      this.earlierSure = true,
      this.earlierClock = false});

  /// The day ('YYYY-MM-DD') the words name; always before the day they were
  /// typed on. Null when they name none.
  final String? day;

  /// False when the words name [day], and the meal may be of another one.
  final bool sure;

  /// [day] is only counted from the day the words were typed on ("yesterday",
  /// 前天), and has no weekday or date.
  final bool counted;

  /// The time of day the words name, in minutes after midnight: a clock ("at
  /// 8 pm", 晚上八点), or the usual time of a meal or a part of the day. Null
  /// when they name none, or more than one.
  final int? minute;

  /// [minute] for a meal of the day the words were typed on, only where they
  /// name no other day and it is a plain clock ("at 3 pm", 15:00, 下午三点) or
  /// the time of one meal or part of the day. A number that may be a price or
  /// an amount ("2 at 3") is none.
  final int? earlier;

  /// False when the words name [earlier], and it may not be when the meal was
  /// eaten ("skipped breakfast", 午饭后).
  final bool earlierSure;

  /// [earlier] is a clock in the words, and not the usual time of a meal or a
  /// part of the day.
  final bool earlierClock;

  @override
  bool operator ==(Object other) =>
      other is MealWhen &&
      other.day == day &&
      other.sure == sure &&
      other.counted == counted &&
      other.minute == minute &&
      other.earlier == earlier &&
      other.earlierSure == earlierSure &&
      other.earlierClock == earlierClock;

  @override
  int get hashCode => Object.hash(
      day, sure, counted, minute, earlier, earlierSure, earlierClock);

  @override
  String toString() => 'MealWhen($day${sure ? '' : ', not sure'}'
      '${counted ? ', counted' : ''}, $minute'
      '${earlier == null ? '' : ', earlier'}${earlierSure ? '' : '?'}'
      '${earlierClock ? ', a clock' : ''})';
}

/// What [words], typed at [now], say about when the meal was eaten.
MealWhen mealWhen(String words, DateTime now) {
  var text = _plain(words);
  if (text.trim().isEmpty) return const MealWhen();
  if (now.hour < _nightEnds) text = _eveningBefore(text);
  final time = _timeIn(text);
  final (:day, :sure, :counted) = _dayIn(text, now);
  if (time.pastMidnight) return const MealWhen();
  if (day == null) {
    final earlier = _namesAnotherDay(text, now) ? null : time.today;
    return MealWhen(
        minute: time.minute,
        earlier: earlier,
        earlierSure:
            earlier == null || time.todaySure && !_notThen.hasMatch(text),
        earlierClock: earlier != null && time.clock);
  }
  return MealWhen(
      day: isoDate(day), sure: sure, counted: counted, minute: time.minute);
}

/// The usual times of the meals in [words] that name two or more, in the order
/// of the day: "eggs for breakfast, a burger for lunch". Empty where a clock is
/// named as well, or when they may tell of something else.
List<int> mealTimes(String words) {
  final text = _plain(words);
  final times = _timeIn(text).meals;
  if (times.length < 2 ||
      _notThen.hasMatch(text) ||
      _mealForMeal.hasMatch(text)) {
    return const [];
  }
  for (var i = 1; i < times.length; i++) {
    if (times[i] <= times[i - 1]) return const [];
  }
  return times;
}

/// Until then the night still belongs to the day before.
const _nightEnds = 4;

final _tonight = _re(r'\b(?:tonight|this (?:evening|night))\b');
final _zhTonight = _re('今(?=[天日儿]?(?:晚|夜|半夜|深夜))');

/// "Hot pot tonight", typed after midnight: last night.
String _eveningBefore(String text) => text
    .replaceAll(_tonight, 'last night')
    .replaceAll(_zhTonight, '昨');

/// Lower case, with the digits, the marks and the spaces of a Chinese
/// keyboard as those of an English one. Every character stays one character.
String _plain(String words) {
  final out = StringBuffer();
  // A description is short; the start of a pasted page says as much.
  for (final c in words.codeUnits.take(2000)) {
    out.writeCharCode(switch (c) {
      0x3000 || 0x00a0 || 0x202f => 0x20,
      0x2018 || 0x2019 => 0x27,
      >= 0xff01 && <= 0xff5e => c - 0xfee0,
      0x3002 => 0x2e, // 。
      0x3001 => 0x2c, // 、
      0x2013 || 0x2014 => 0x2d,
      _ => c,
    });
  }
  return out.toString().toLowerCase();
}

RegExp _re(String pattern) => RegExp(pattern);

// ─── The day ────────────────────────────────────────────────────────────

const _weekdays = {
  'mon': 1, 'tue': 2, 'wed': 3, 'thu': 4, 'fri': 5, 'sat': 6, 'sun': 7, //
  '一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '日': 7, '天': 7,
};

const _months = [
  'jan', 'feb', 'mar', 'apr', 'may', 'jun', //
  'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
];

const _monthName = r'(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may'
    r'|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?'
    r'|dec(?:ember)?)';

/// A meal or a part of the day after the name of a day.
const _mealAfter = r'(?:night|evening|morning|afternoon|noon|breakfast|brunch'
    r'|lunch|dinner|supper)\b';

const _zhNumber = '[0-9]{1,2}|[一二两三四五六七八九十]{1,3}';
const _zhMeal = '早午餐|早餐|早饭|午餐|午饭|中饭|下午茶|晚餐|晚饭|夜宵|宵夜';
const _zhPart = '早上|早晨|清晨|上午|中午|下午|傍晚|晚上|夜里|半夜|深夜|凌晨';

/// A clock after the name of a day: Monday around 1pm.
const _clockAfter = r'(?:(?:at |around )?\d{1,2}(?::[0-5]\d)? ?[ap]\.?m\b'
    r'|(?:at |around )?\d{1,2}:[0-5]\d(?!\d))';

/// What follows 周五 or 23号 when it is a day, not a part of a name or a
/// number of something (一周一次, 3号桌, 星期五餐厅).
const _zhDayEnds = r'(?=$|[\s.,:;!?(~-]|那天|当天|的|' '$_zhPart|$_zhMeal|'
    '(?:$_zhNumber)?点|[0-9]{1,2}:[0-5][0-9]|'
    '[早晚夜吃喝我在去和跟又也只就])';

/// Any day, a stretch of days, or a day to come: no day is named.
final _anyDay = _re(
    r'\b(?:every|usually|always|tomorrow)\b'
    r'|\blast (?:week|weekend|month)\b|\bweeks? ago\b|\bmonths? ago\b'
    r'|\bother day\b|\bnext (?:week|day)\b|\bbefore last\b'
    '|每天|天天|每周|每个?星期|每晚|每早|经常|平时|明天|明早|明晚|后天'
    '|上个?月|前几天|前两天|前些天|这几天|这两天|最近|周末|几天前'
    '|(?<![早晚])[上下](?:个?星期|个?礼拜|周)(?![一二三四五六日天])');

/// Words after which the day may not be the one of the meal.
final _doubt = _re(
    // Food of another day, eaten now.
    r'\b(?:left\s?-?overs?|bought|purchased|reheat\w*|rest of|day-old)\b'
    '|剩|没有?[吃喝]完的|隔夜|买的|买了|买来|买回|打包|带回|加热'
    r'|\b(?:fridge|freezer)\b'
    '|(?<!太|天|好|很)热了|热一下|冰箱|送了|送的|给的|还剩|接着吃|继续吃'
    // "Two slices are left", but not 还有一个鸡蛋, "and an egg".
    '|还有(?:[0-9]+|[一二两三四五六七八九十半几]+)[块片个份盒碗袋包只串](?=\$|[\\s,.;!])'
    // Compared with a meal of another day.
    r'|\bsame\b|一样|同样|照旧'
    // How that day or night was, told with what was eaten since.
    r'|\b(?:hung\s?-?over|hangover|ate too much|overate|fasted|sick|ill'
    r'|up late|slept|worked out|ran)\b'
    '|吃多(?!少)|吃撑|做多(?!少)|熬夜|睡(?!觉?前)|失眠|运动|健身|生病'
    // No meal that day, or one that is told about for another reason.
    r"|\b(?:didn'?t|did not|hadn'?t|haven'?t|never) (?:really |even )?"
    r'(?:eat|have|had|eaten|sleep)\b'
    r'|\b(?:skipped|missed) (?:my )?(?:breakfast|brunch|lunch|dinner|supper'
    r'|eating|meals?)\b'
    '|没(?:有|怎么)?吃(?!完|饱|太|多)|喝多|喝醉|宿醉');

/// Right before the name of a day: it is not when the meal was eaten.
final _notBefore = _re(
    r'(?:\b(?:from|since|than|like|as|until|till|by|before|after|and|also|plus'
    r'|not|expired|expires) (?:on )?|[和跟与同比像从除自]|还有|另外|以及)$');

/// Before the name of a day, in its sentence: something made or got that day.
/// "The soup I made", but not "I made soup".
const _makes = 'made|cooked|baked|prepared|prepped|ordered|grilled|roasted'
    '|brewed|saved|froze|opened|packed|got|brought';
final _madeBefore = _re('[a-z0-9] (?<!\\b(?:and|then|so|because|when'
    '|breakfast|brunch|lunch|dinner|supper) )'
    '(?:i|we|he|she|they|you|mom|mum|dad|my \\w+) (?:had )?(?:$_makes)\\b'
    r'[^.;!?\n]*$'
    r'|[a-z] what (?:i|we) (?:had|ate|made) $'
    '|\\b(?:$_makes|defrosted|thawed|marinated|soaked|delivered|picked up)'
    r' (?:it |them |this |that )?$');

/// Right after the name of a day: 's, for a thing of that day unless its meal
/// is named ("yesterday's dinner: ramen", 昨天的午饭, 补一下昨晚的：炸鸡).
final _of = _re("^(?:'s|s)\\b|^(?:$_zhPart)?的");
final _ofMeal = _re("^(?:'s|s|(?:$_zhPart)?的) ?:"
    "|^(?:'s|s) (?:breakfast|brunch|lunch|dinner|supper)\\b"
    r' ?(?:$|[,:.;(\n-]|(?:was|is|i|we)\b)'
    '|^(?:$_zhPart)?的(?:$_zhMeal)' r' ?(?:$|[,:.;(\n-]|[是有吃我就只])');

/// The words begin with that meal: "Yesterday's lunch chicken salad".
final _ofMealFirst = _re("^(?:'s|s) (?:breakfast|brunch|lunch|dinner|supper)\\b"
    '(?!.*\\bagain\\b)|^(?:$_zhPart)?的(?:$_zhMeal)(?!.*[又再])');

/// 昨天做的: made that day. Ordered (点的外卖) is eaten that day, unless the
/// words say before that something was eaten.
final _madeAfter = _re(r'^[^吃喝.,:;!?\n]{0,8}'
    '[做煮炖炒烤蒸包卤腌泡冻存留带拿送熬拌炸煎焖切开]的');
final _orderedAfter = _re(r'^[^吃喝.,:;!?\n]{0,8}[点叫订]的');
final _eatenBefore = _re(r'(?:[吃喝]了?|把|了)$');

/// The name of a day in the text.
class _Named {
  const _Named(this.start, this.end, this.day,
      {this.sure = true, this.counted = false, this.night = false});
  final int start, end;

  /// Null: some day, and nothing tells which.
  final DateTime? day;

  /// False: it could be another day, or no day at all.
  final bool sure;
  final bool counted;

  /// Its evening: "last night", 昨晚.
  final bool night;
}

({DateTime? day, bool sure, bool counted}) _dayIn(String text, DateTime now) {
  const none = (day: null, sure: true, counted: false);
  final today = DateTime(now.year, now.month, now.day);
  final named = _daysNamed(text, today);
  if (named.isEmpty || _anyDay.hasMatch(text)) return none;

  final day = named.first.day;
  if (day == null || named.any((n) => n.day != day)) return none;
  final back = calendarDaysBetween(day, today);
  if (back < 1 || back > maxDaysBack) return none;

  var sure = named.any((n) => n.sure) && !_doubt.hasMatch(text);

  // Where each kind of meal is named first.
  final meals = <int, int>{};
  for (final m in _mealWord.allMatches(text)) {
    meals.putIfAbsent(_minuteOf[m[0]]!, () => m.start);
  }
  for (final n in named) {
    final before = text.substring(0, n.start), after = text.substring(n.end);
    if (_notBefore.hasMatch(before)) return none;
    if (_madeBefore.hasMatch(before)) sure = false;
    if (_of.hasMatch(after) &&
        (meals.length > 1 ||
            !_ofMeal.hasMatch(after) &&
                !(before.trim().isEmpty && _ofMealFirst.hasMatch(after)))) {
      sure = false;
    }
    if (_madeAfter.hasMatch(after) ||
        (_orderedAfter.hasMatch(after) && _eatenBefore.hasMatch(before))) {
      sure = false;
    }
    // "Eggs for breakfast, yesterday ramen for dinner" is two days.
    if (meals.length > 1 && meals.values.any((at) => at < n.start)) {
      return none;
    }
    // "Slept badly last night, porridge for breakfast": this morning's.
    if (n.night && _partsIn(text).any((minute) => minute < _afternoon)) {
      sure = false;
    }
  }
  return (day: day, sure: sure, counted: named.every((n) => n.counted));
}

/// Whether [text] names a day that is not today, or any day.
bool _namesAnotherDay(String text, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  return _anyDay.hasMatch(text) ||
      _daysNamed(text, today).any((named) => named.day != today);
}

final _yesterday =
    _re(r"(?<!day before )\b(?:yesterday|yday|ystd)(?=s?\b)( evening| night)?");
final _lastNight = _re(r'\blast (?:night|evening)\b');
final _dayBefore = _re(r'\bday before yesterday\b');
final _daysAgo = _re(r'\b(\d{1,2}|one|two|three|four|five|six|seven|eight|nine'
    r'|ten) (?:days?|nights?) ago\b');
/// Not "forgot to log it today", 今天补记.
final _todayEn = _re(r'(?<!\b(?:log|logged|logging|add|adding|enter|write)'
    r' (?:it |this |that |them )?)\b(?:today|tonight|this (?:morning|afternoon|evening)'
    r'|now)\b');
/// Not 以前天天, 目前天气, 睡前晚上.
final _zhCounted = _re('大前[天晚]|(?<![大以之目])前天(?![天气])'
    '|(?<![大以之目饭睡餐午会课班赛天年月周日期提从])前晚(?!点)|昨');
const _zhNightly = '昨晚|大?前晚|昨夜|(?:昨|大?前)[天日儿](?:晚|夜里|半夜|深夜)';
final _zhNight = _re('^(?:$_zhNightly)');
final _zhDaysAgo = _re('($_zhNumber)天(?:以|之)?前');
final _todayZh = _re('今[天日儿早晨晚午夜](?!才?来?(?:补|记|想起))|刚才|刚刚|现在');

final _weekday = _re(r'\b(?:(last|this past|past|this coming|coming|this|next'
    r'|on) )?(mon|tues|wednes|thurs|fri|satur|sun)day\b');
final _weekdayShort = _re(r'\b(?:(last|this past|on) )?'
    r'(mon|tues?|wed|thu(?:rs?)?|fri|sat|sun)\b\.?'
    '(?= ?(?:\$|[,:;!)\\n]|- |$_mealAfter|$_clockAfter|(?:i|we)\\b))');
final _clauseStart = _re(r'(?:^|[.,:;!?(\n])\s*$');
final _mealOf = _re(r'\b(?:for|my|our) $');
final _mealNext = _re("^(?:'s)? $_mealAfter");
final _dayTitle =
    _re("^(?:'s)? ?(?:\$|[,:;)\\n]|- |(?:at )?$_mealAfter|$_clockAfter"
        '|(?:i|we)\\b)');
final _afterMeal =
    _re(r'\b(?:breakfast|brunch|lunch|dinner|supper|night) $');

/// "Sushi Friday night with friends": in the middle of a sentence it may be
/// the name of something else.
final _partNext = _re('^ $_mealAfter');
final _clauseEnds = _re(r'^(?:$|[.,:;!?)\n])');
final _zhWeekday =
    _re('((?<![早晚])上上?个?|这个?|本|下下?个?|每个?)?(?:周|星期|礼拜)'
        '([一二三四五六日天])$_zhDayEnds');

/// 周四烤鱼, 24号火鸡: a day with its food right after it, or a name or a
/// number of something (一周三次, 星期五餐厅, 5号套餐).
final _zhWeekdayBare =
    _re('(?<![0-9一二两三四五六七八九十几每上下这本个早晚到至~-])'
        '(上上?个?|这个?|本)?(?:周|星期|礼拜)([一二三四五六日])'
        '(?!次|顿|回|个|到|至|[-~]|餐厅|明治|[一二三四五六日天](?![碗个份盘盒杯块片只串条根]))');

/// The oldest day of last month that is named without its month: 29号.
const _bareDateBack = 20;

/// Not a number of something: "Dec 23 oz" is none.
const _noUnit = r'(?![\d/%]|[:.~-]\d| ?(?:oz|g|kg|lbs?|ml|cups?|pieces?|slices?'
    r'|k?cal|inch|fast|fasting)\b)';
final _monthDay = _re('\\b$_monthName\\.? (\\d{1,2})(?:st|nd|rd|th)?'
    '(?:,? (20\\d\\d))?$_noUnit');
final _dayMonth = _re('\\b(\\d{1,2})(?:st|nd|rd|th)? (?:of )?$_monthName\\b'
    '(?:,? (20\\d\\d))?$_noUnit');
final _onThe = _re(r'\bon the (\d{1,2})(?:st|nd|rd|th)\b'
    r'(?= ?(?:$|[.,:;!?)\n]|(?:i|we|for|at)\b))');
final _slashed =
    _re('(?<![\\d/.:-])(\\d{1,2})/(\\d{1,2})(?:/(20\\d\\d|\\d\\d))?$_noUnit');
final _iso = _re(r'(?<!\d)(20\d\d)[-/](\d{1,2})[-/](\d{1,2})(?!\d)');
final _zhMonthDay = _re('(?:(20\\d\\d)年)?(?<![0-9一二三四五六七八九十])'
    '($_zhNumber)月($_zhNumber)(?:[日号]|(?![0-9个份~-]))');
final _zhDate = _re('(?<![0-9月一二三四五六七八九十])($_zhNumber)[号日]'
    '$_zhDayEnds');
final _zhDateBare = _re('(?<![0-9月一二三四五六七八九十])($_zhNumber)号'
    '(?![桌楼线店门餐套房机厅箱柜窗仓院库馆档铺摊台位球菜汤面粉店链到至~-])');

List<_Named> _daysNamed(String text, DateTime today) {
  final all = <_Named>[];
  void add(Match m, DateTime? day,
          {bool sure = true, bool counted = false, bool night = false}) =>
      all.add(_Named(m.start, m.end, day,
          sure: sure, counted: counted, night: night));
  DateTime back(int days) => addCalendarDays(today, -days);

  for (final m in _yesterday.allMatches(text)) {
    add(m, back(1), counted: true, night: m[1] != null);
  }
  for (final m in _lastNight.allMatches(text)) {
    add(m, back(1), counted: true, night: true);
  }
  for (final m in _dayBefore.allMatches(text)) {
    add(m, back(2), counted: true);
  }
  for (final m in _daysAgo.allMatches(text)) {
    add(m, back(_number(m[1]!)), counted: true);
  }
  for (final m in _zhDaysAgo.allMatches(text)) {
    add(m, back(_number(m[1]!)), counted: true);
  }
  for (final m in _zhCounted.allMatches(text)) {
    final from = text.substring(m.start);
    all.add(_Named(
        m.start,
        // The whole word: 昨天, 昨晚.
        m.start + (m[0] == '昨' && from.length > 1 ? 2 : m[0]!.length),
        back(m[0]!.startsWith('大') ? 3 : m[0] == '昨' ? 1 : 2),
        counted: true,
        night: _zhNight.hasMatch(from)));
  }
  for (final m in _todayEn.allMatches(text).followedBy(
      _todayZh.allMatches(text))) {
    add(m, today, counted: true);
  }

  // The last one before today. On that very weekday it may be today.
  DateTime? past(int weekday) {
    final days = (today.weekday - weekday) % 7;
    return days == 0 ? null : back(days);
  }

  final doubtful = <Match>[];
  for (final m in _weekday.allMatches(text)) {
    final cue = m[1];
    final before = text.substring(0, m.start), after = text.substring(m.end);
    if (cue == null &&
        !(_clauseStart.hasMatch(before) && _dayTitle.hasMatch(after)) &&
        !(_mealOf.hasMatch(before) && _mealNext.hasMatch(after)) &&
        !(_afterMeal.hasMatch(before) && _clauseEnds.hasMatch(after))) {
      // A Sunday roast, TGI Friday's.
      if (!_partNext.hasMatch(after) || before.endsWith('good ')) continue;
      doubtful.add(m);
      continue;
    }
    final weekday = _weekdays[m[2]!.substring(0, 3)]!;
    add(m, _weekdayOf(cue, weekday, today, past),
        sure: _oneDay(cue, weekday, today));
  }
  for (final m in _weekdayShort.allMatches(text)) {
    final before = text.substring(0, m.start);
    if (m[1] == null && !_clauseStart.hasMatch(before)) continue;
    final weekday = _weekdays[m[2]!.substring(0, 3)]!;
    add(m, _weekdayOf(m[1], weekday, today, past),
        sure: _oneDay(m[1], weekday, today));
  }
  void zhWeekday(Match m, {bool sure = true}) {
    final weekday = _weekdays[m[2]]!;
    // Weeks begin on Monday: 上周日 is the end of the week before.
    DateTime of(int weeks) =>
        back(today.weekday - weekday + 7 * weeks);
    final cue = m[1] ?? '';
    add(m, switch (cue) {
      '' => past(weekday),
      _ when cue.startsWith('上上') => of(2),
      _ when cue.startsWith('上') => of(1),
      _ when cue.startsWith('这') || cue == '本' => of(0),
      _ => null,
    }, sure: sure);
  }

  _zhWeekday.allMatches(text).forEach(zhWeekday);

  for (final m in _monthDay.allMatches(text)) {
    add(m, _date(_months.indexOf(m[1]!.substring(0, 3)) + 1, int.parse(m[2]!),
        today, year: m[3]));
  }
  for (final m in _dayMonth.allMatches(text)) {
    add(m, _date(_months.indexOf(m[2]!.substring(0, 3)) + 1, int.parse(m[1]!),
        today, year: m[3]));
  }
  for (final m in _zhMonthDay.allMatches(text)) {
    add(m, _date(_number(m[2]!), _number(m[3]!), today, year: m[1]));
  }
  for (final m in _iso.allMatches(text)) {
    add(m, _date(int.parse(m[2]!), int.parse(m[3]!), today, year: m[1]));
  }
  for (final m in _slashed.allMatches(text)) {
    final a = int.parse(m[1]!), b = int.parse(m[2]!);
    // 12/23 is 23/12 for some. Not a day: 3/4 of a cup, 24/7, 80/20 beef, a
    // fast of 16/8. And which one is 12/11?
    if (a <= 12 == b <= 12 || a > 31 || b > 31 || a == 0 || b == 0) continue;
    if (a > 12 && (a + b == 24 || a == 24 && b == 7)) continue;
    add(m, a > 12 ? _date(b, a, today, year: m[3])
        : _date(a, b, today, year: m[3]));
  }
  // The day of this month, or of the last one when that is still to come and
  // not long ago: 26号 on the 25th is a slip.
  void dateOnly(Match m, {bool sure = true}) {
    final date = _number(m[1]!);
    final here = DateTime(today.year, today.month, date);
    final before = DateTime(today.year, today.month - 1, date);
    add(m, date < 1 || date > 31 ? null
        : here.day == date && !here.isAfter(today) ? here
        : before.day == date &&
                calendarDaysBetween(before, today) <= _bareDateBack
            ? before
            : null,
        sure: sure);
  }

  _onThe.allMatches(text).followedBy(_zhDate.allMatches(text)).forEach(dateOnly);

  // Only where nothing else names a day.
  if (all.isEmpty) {
    for (final m in doubtful) {
      add(m, past(_weekdays[m[2]!.substring(0, 3)]!), sure: false);
    }
    for (final m in _zhWeekdayBare.allMatches(text)) {
      zhWeekday(m, sure: false);
    }
    for (final m in _zhDateBare.allMatches(text)) {
      dateOnly(m, sure: false);
    }
  }
  return all;
}

/// Whether everybody means the same day by "[cue] Friday". "Last Monday", on a
/// Thursday, is three days ago or ten.
bool _oneDay(String? cue, int weekday, DateTime today) =>
    cue != 'last' || weekday >= today.weekday;

/// The [weekday] that "[cue] Friday" is on: the latest one, where people mean
/// different ones ([_oneDay]). Null for a day to come.
DateTime? _weekdayOf(String? cue, int weekday, DateTime today,
    DateTime? Function(int weekday) past) {
  final days = (today.weekday - weekday) % 7;
  // It has been in this week already, from Monday on.
  final here = days < today.weekday;
  return switch (cue) {
    'last' when days == 0 => addCalendarDays(today, -7),
    'last' => past(weekday),
    'past' || 'this past' => addCalendarDays(today, days == 0 ? -7 : -days),
    'this' => here ? addCalendarDays(today, -days) : null,
    'next' || 'coming' || 'this coming' => null,
    _ => past(weekday),
  };
}

/// [day] of [month], of [year] or the last one that is not to come; null when
/// there is no such day.
DateTime? _date(int month, int day, DateTime today, {String? year}) {
  DateTime? of(int year) {
    final d = DateTime(year, month, day);
    return d.month == month && d.day == day ? d : null;
  }

  if (year != null) {
    final y = int.parse(year);
    return of(y < 100 ? 2000 + y : y);
  }
  final here = of(today.year);
  return here == null || here.isAfter(today) ? of(today.year - 1) : here;
}

/// 23, 二十三, 'two'; 0 for what is no number.
int _number(String s) {
  final digits = int.tryParse(s);
  if (digits != null) return digits;
  const words = ['one', 'two', 'three', 'four', 'five', 'six', 'seven', //
    'eight', 'nine', 'ten'];
  if (words.contains(s)) return words.indexOf(s) + 1;
  int one(String c) => c == '两' ? 2 : '一二三四五六七八九'.indexOf(c) + 1;
  final ten = s.indexOf('十');
  if (ten < 0) return s.length == 1 ? one(s) : 0;
  final tens = s.substring(0, ten), ones = s.substring(ten + 1);
  if (tens.length > 1 || ones.length > 1) return 0;
  return (tens.isEmpty ? 1 : one(tens)) * 10 + (ones.isEmpty ? 0 : one(ones));
}

// ─── The time ───────────────────────────────────────────────────────────

const _afternoon = 15 * 60;
const _smallHours = 60;
const _evening = 19 * 60;
const _lateNight = 22 * 60 + 30;

/// The usual time of a meal, or of a part of the day.
const _minuteOf = {
  'breakfast': 8 * 60, '早餐': 8 * 60, '早饭': 8 * 60, //
  'brunch': 10 * 60 + 30, '早午餐': 10 * 60 + 30,
  'lunch': 12 * 60 + 30, '午餐': 12 * 60 + 30, '午饭': 12 * 60 + 30,
  '中饭': 12 * 60 + 30,
  '下午茶': _afternoon,
  'dinner': 19 * 60, 'supper': 19 * 60, '晚餐': 19 * 60, '晚饭': 19 * 60,
  '夜宵': 22 * 60 + 30, '宵夜': 22 * 60 + 30,
  // Parts of the day.
  'morning': 8 * 60, '早上': 8 * 60, '早晨': 8 * 60, '清晨': 8 * 60,
  '昨早': 8 * 60, '今早': 8 * 60, '今晨': 8 * 60, '上午': 10 * 60,
  'noon': 12 * 60, '中午': 12 * 60 + 30, '昨午': 12 * 60 + 30,
  'afternoon': _afternoon, '下午': _afternoon, '傍晚': 18 * 60,
  'evening': 19 * 60, 'night': 19 * 60, '晚上': 19 * 60, '昨晚': 19 * 60,
  '前晚': 19 * 60, '昨夜': 19 * 60,
  'late night': 22 * 60 + 30, 'late-night': 22 * 60 + 30,
  'late last night': 22 * 60 + 30,
  'midnight': 22 * 60 + 30, '夜里': 22 * 60 + 30, '半夜': 22 * 60 + 30,
  '深夜': 22 * 60 + 30,
  '凌晨': _smallHours,
  // Before a clock only: 早8点, 晚7点.
  '早': 8 * 60, '晚': 19 * 60,
};

final _mealWord =
    _re('\\b(?:breakfast|brunch|lunch(?! ?meat)|dinner(?! rolls?\\b)|supper)\\b'
        '|(?!午餐肉)(?:$_zhMeal)');
final _partWord = _re(r'\b(?:late last night|late[- ]night|midnight|morning|noon'
    r'|afternoon|evening|night)\b|昨早|今早|今晨|昨午|昨晚|前晚|昨夜|' '$_zhPart');

/// The usual times of every meal and part of the day in [text].
Set<int> _partsIn(String text) => {
      for (final m in _mealWord.allMatches(text)) _minuteOf[m[0]]!,
      for (final m in _partWord.allMatches(text)) _minuteOf[m[0]]!,
    };

final _clock12 =
    _re(r'(?<![\d:/.])(\d{1,2})(?:[:.]([0-5]\d))? ?([ap])\.?m\b');
final _clock24 = _re(r'(?<![\d:/.])(\d{1,2}):([0-5]\d)(?![\d:]| ?[ap]\.?m\b)');
final _atHour = _re(r"\b(?:at|around|at about|at around) (\d{1,2})(?= ?(?:$|[,.:;!?)\n](?!\d)|o'?clock\b"
    r'|(?:i|we|for|in|on|last|yesterday|with|and)\b))'
    r"|\b(\d{1,2}) o'?clock\b");

/// "At 11 ramen": a clock with the food right after it, or a name or a number
/// of something (at 5 Guys, at 3 places).
final _atHourFood = _re(r'\bat (\d{1,2}) (?!(?:guys|eleven|rivers|leaves|seasons'
    r'|napkins?|clubs?|stars?|oz|g|kg|ml|lbs?|pieces?|slices?|cups?|bowls?'
    r'|different|places?|restaurants?|bars?|people|friends|of|min\w*|k?cal\w*'
    r'|degrees|percent|[ap]\.? ?m)\b)[a-z]');
final _zhClock = _re('(昨晚|前晚|昨夜|今晚|$_zhPart|[早晚])? ?'
    // 周一八点 is 8 o'clock, 周三点了火锅 is none.
    '(?:(?<![0-9.一二三四五六七八九十周期拜])|(?<=(?:周|星期|礼拜)[一二三四五六]))'
    '($_zhNumber)点'
    '(半|一刻|三刻|钟|[0-5]?[0-9]分?|[二三四五]?十[一二三四五六七八九]?分?)?'
    '(?![心菜单餐])');

/// "三点5克", "三点二元": an amount or a price.
final _zhAmount = _re('^ ?(?:kg|g|ml|克|斤|元|块|毛|倍|升|毫升|杯|个|份|分)');
final _ratio = _re(r'^ ?ratio\b');

/// "This morning I had", 中午吃了: the part of the day is when it was eaten.
final _atePart = _re(r'\bthis (?:morning|afternoon)\b|\bat noon\b|今早|今晨'
    '|(?:$_zhPart)[^.,:;!?\\n]{0,6}[吃喝]');

/// Breakfast for dinner, 早饭当午饭.
final _mealForMeal = _re(r'\b(?:breakfast|brunch|lunch|dinner)(?: food)?'
    r' for (?:brunch|lunch|dinner|supper)\b'
    '|[当作](?:$_zhMeal)');

/// Words that name a time, and may not be about when the meal was eaten.
final _notThen = _re(r"\b(?:skip\w*|missed|no|before|after|until|till?|since"
    r'|from|than|like|instead of|post|pre)'
    r'[ -](?:my |the |a )?(?:breakfast|brunch|lunch|dinner|supper|noon|\d)'
    r"|\b(?:didn'?t|did not|haven'?t|hadn'?t|never) (?:really |even )?"
    r'(?:eat|have|had|eaten)\b'
    r'|\bbreakfast (?:burritos?|sandwich(?:es)?|wraps?|tacos?|muffins?|cereals?'
    r'|sausages?|bars?|rolls?|biscuits?|tea|potatoes|pizza)\b'
    '|没(?:有|怎么)?吃(?!完|饱|太|多)|早餐(?:饼|奶|包|麦片|店|机)'
    '|(?:$_zhMeal|中午|点|点半)(?:之|以)?[前后]');

/// The time of the meal in [text]. [pastMidnight]: a clock of the small hours
/// after "last night", which are already another day. [today]: [minute] where
/// it can be the one of a meal of today ([MealWhen.earlier]).
/// [meals]: the usual times of the meals, in the order they are named; empty
/// with a clock.
({
  int? minute,
  bool pastMidnight,
  int? today,
  bool todaySure,
  bool clock,
  List<int> meals
}) _timeIn(String text) {
  final night = _lastNight.hasMatch(text) || text.contains(_re(_zhNightly));
  final meals = {
    for (final m in _mealWord.allMatches(text)) _minuteOf[m[0]]!,
  };
  final parts = {
    for (final m in _partWord.allMatches(text)) _minuteOf[m[0]]!,
  };
  // 昨晚半夜, "last night at midnight": late that night.
  if (parts.contains(_lateNight)) parts.remove(_evening);
  // The meal says more than the part of the day; two of them, nothing.
  final usual = (meals.isEmpty ? parts : meals).toSet();

  final clocks = <int?>{};
  var pastMidnight = false;
  // Each of them can be nothing else than a clock.
  var plain = true;
  void add(int hour, int minute, {int? near, bool? pm}) {
    if (hour > 23) return;
    var h = hour;
    if (pm != null) {
      if (hour < 1 || hour > 12) return;
      h = hour % 12 + (pm ? 12 : 0);
    } else if (hour >= 1 && hour <= 12) {
      final about = near ?? (usual.length == 1 ? usual.single : null);
      final half = _halfOf(hour, about);
      if (half == null) {
        clocks.add(null);
        return;
      }
      h = half;
    }
    if (h >= 24 || night && h < 5) pastMidnight = true;
    clocks.add(h * 60 + minute);
  }

  for (final m in _clock12.allMatches(text)) {
    add(int.parse(m[1]!), int.parse(m[2] ?? '0'), pm: m[3] == 'p');
  }
  for (final m in _clock24.allMatches(text)) {
    final hour = int.parse(m[1]!);
    if (_ratio.hasMatch(text.substring(m.end))) plain = false;
    if (m[1]!.startsWith('0') && hour > 0) {
      add(hour, int.parse(m[2]!), pm: false); // 08:30
    } else {
      add(hour, int.parse(m[2]!), near: _partBefore(text, m.start));
    }
  }
  for (final m in _atHour.allMatches(text)) {
    add(int.parse((m[1] ?? m[2])!), 0);
    if (usual.isEmpty &&
        m[2] == null &&
        !text.substring(m.end).trimLeft().startsWith('o')) {
      plain = false; // two burritos at 3
    }
  }
  for (final m in _zhClock.allMatches(text)) {
    final part = m[1], number = m[2]!, more = m[3];
    // 吃了一点米饭: a little rice.
    if (part == null && more == null && (number == '一' || number == '1')) {
      continue;
    }
    add(_number(number), _zhMinutes(more),
        near: part == null ? null : _minuteOf[part] ?? _minuteOf['晚上']);
    final after = text.substring(m.end);
    if (part == null &&
        (_zhAmount.hasMatch(after) ||
            more == null && !_zhEating.hasMatch(after))) {
      plain = false;
    }
  }
  if (clocks.isEmpty && usual.length == 1) {
    for (final m in _atHourFood.allMatches(text)) {
      final hour = int.parse(m[1]!);
      if (hour >= 1 && hour <= 12) add(hour, 0);
    }
  }
  if (clocks.isNotEmpty) {
    final minute = clocks.length == 1 && !pastMidnight ? clocks.single : null;
    return (
      minute: minute,
      pastMidnight: pastMidnight,
      today: plain ? minute : null,
      todaySure: true,
      clock: true,
      meals: const [],
    );
  }
  final minute = usual.length == 1 ? usual.single : null;
  return (
    minute: minute,
    // "Tonight", said in the evening, is now.
    today: meals.isEmpty && (minute ?? 0) >= _evening ? null : minute,
    todaySure: meals.isNotEmpty || _atePart.hasMatch(text),
    clock: false,
    meals: [...meals],
    pastMidnight: night && parts.contains(_smallHours), // 昨晚凌晨
  );
}

final _zhEating = _re('^(?:多|左右)? ?(?:我|才|就|又|还)?[吃喝]');

/// The part of the day right before a clock: 晚上8:30.
int? _partBefore(String text, int at) {
  final m = _re('(?:昨晚|前晚|昨夜|$_zhPart|[早晚]) ?\$')
      .firstMatch(text.substring(0, at));
  return m == null ? null : _minuteOf[m[0]!.trim()];
}

/// The hour of the day that [hour], 1 to 12, is near [about], the usual time
/// of a meal or a part of the day; 24 and more is after midnight. Null when
/// nothing tells the morning from the evening.
int? _halfOf(int hour, int? about) {
  if (about == null) {
    // Nobody says at 3 for a meal in the small hours without saying so.
    return hour == 12 ? 12 : hour <= 5 ? hour + 12 : null;
  }
  if (about < 5 * 60) return hour % 12; // 凌晨
  if (about < 12 * 60) return hour; // the morning
  if (about < _afternoon) return hour >= 10 ? hour : hour + 12; // noon
  if (about < 19 * 60) return hour == 12 ? 12 : hour + 12; // the afternoon
  return hour == 12 || hour < 4 ? hour % 12 + 24 : hour + 12; // the evening
}

int _zhMinutes(String? more) => switch (more) {
      null || '钟' => 0,
      '半' => 30,
      '一刻' => 15,
      '三刻' => 45,
      _ => _number(more.replaceAll('分', '')),
    };

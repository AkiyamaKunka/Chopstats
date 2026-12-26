/// The day an entry of Fix a meal goes to where its words name one:
/// "yesterday I weighed 72 kg", 昨天跑了5公里. Null: the day it was sent.
///
/// [mealWhen] reads the day, and only one it is [MealWhen.sure] of counts:
/// no page shows it before it is logged, as Describe a meal does. It is made
/// for meals, so a weight and a workout have rules of their own here.
library;

import 'meal_when.dart';

/// The day of the weight in [words]. One weight a day is kept, so a wrong day
/// writes over another weigh-in: the words may hold nothing but the day and
/// one weight. "I weigh 72 kg, yesterday it was 72.8" and "72.3 kg after a
/// big dinner last night" are weights of the day they were sent.
String? weighInDay(String words, DateTime sentAt) {
  if (!_onlyWeighIn(words)) return null;
  // "Yesterday's pizza" may be eaten today; yesterday's weight, 昨天的体重, is
  // of yesterday.
  final when = mealWhen(words.replaceAll(_possessive, ''), sentAt);
  return when.sure ? when.day : null;
}

final _possessive = RegExp("['’]s\\b|的", caseSensitive: false);

/// The day of the workout in [words]. "I ran" and 运动 put the day of a meal
/// in doubt ("I ran yesterday, had pasta"); here they are what was done.
String? workoutDay(String words, DateTime sentAt) {
  final when = mealWhen(
      words.replaceAll(_ran, 'did').replaceAll(_zhWorkedOut, '锻炼'), sentAt);
  return when.sure ? when.day : null;
}

final _ran = RegExp(r'\b(?:ran|worked out)\b', caseSensitive: false);
final _zhWorkedOut = RegExp('运动|健身');

bool _onlyWeighIn(String words) {
  final weights = _number
      .allMatches(words)
      .map((m) => double.parse(m[0]!))
      .where((n) => n >= 30 && (n < 1900 || n > 2100));
  return weights.length == 1 &&
      !_letter.hasMatch(words.replaceAll(_weighInWords, ' '));
}

final _number = RegExp(r'\d+(?:\.\d+)?');
final _letter = RegExp(r'\p{L}', unicode: true);

/// What a weigh-in is told with. No "is", "weigh" or "now": they tell of the
/// day the words were sent.
final _weighInWords = RegExp(
    r'(?<![a-z])(?:i|my|me|it|s|was|weighed|(?:body ?)?weight|weigh-?in|in|at|on|of|the|a|for'
    r'|scales?|said|showed|log|add|record|please|about|around'
    r'|kgs?|kilos?|kilograms?|lbs?|pounds?'
    r'|yesterday|yday|before|after|last|this|days?|ago|one|two|three|four|five|six|seven'
    r'|morning|noon|afternoon|evening|night|breakfast|waking up|am|pm'
    r'|(?:mon|tues|wednes|thurs|fri|satur|sun)day|mon|tues?|wed|thu(?:rs?)?|fri|sat|sun'
    r'|jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?'
    r'|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?|st|nd|rd|th)(?![a-z])'
    '|我|的|体重|称重|称|量|测|了|是|有|到|公斤|千克|斤|磅|补|记|录|一下|空腹|起床|睡前|时候|时|后'
    '|早上|早晨|清晨|上午|中午|下午|傍晚|晚上|夜里|早|晚'
    '|大?前天|昨天|昨日|昨|天前|周|星期|礼拜|月|号|日|[一二两三四五六天]',
    caseSensitive: false);

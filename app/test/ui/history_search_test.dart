// History's Search meals: the page its title bar opens. Which meals match
// what is typed is pure and tested in test/core/meal_search_test.dart, and
// what is read in test/data/meal_names_test.dart; here is what the page
// shows, when it reads, and the way to a meal's day and back.
import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_search.dart' show MealName;
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/history_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_search_page.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart';
import 'package:calorie_tracker/ui/widgets/reveal_highlight.dart';
import 'package:calorie_tracker/ui/widgets/states.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/assist_fixtures.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

/// A Monday, past midday.
final _now = DateTime(2026, 12, 21, 15);

Meal _meal(int id, String date, String time, String? name,
        {num? kcal = 500, List<String> foods = const []}) =>
    Meal(
      id: id,
      date: date,
      time: time,
      timestamp: '${date}T12:00:00',
      source: 'app_manual',
      analysis: {
        'is_food': true,
        'meal_description': ?name,
        'total_calories': ?kcal,
        'food_items': [
          for (final food in foods) {'name': food, 'estimated_calories': 100},
        ],
      },
    );

/// Counts the reads of the names, and holds one back or fails it when asked.
class _Dao extends FakeDao {
  _Dao([Iterable<Meal> meals = const []]) {
    meals.forEach(put);
  }

  int reads = 0;
  Completer<void>? held;
  bool fail = false;

  @override
  Future<List<MealName>> mealNames() async {
    reads++;
    await held?.future;
    if (fail) throw StateError('disk I/O error');
    return super.mealNames();
  }
}

/// Three ramens among other meals, one of them only by a food of its.
List<Meal> _ramens() => [
      _meal(1, '2026-10-29', '01:05 PM', 'Shoyu ramen', kcal: 640),
      _meal(2, '2026-11-18', '12:42 PM', 'Lunch set',
          kcal: 910, foods: ['Shoyu ramen, small', 'Boiled egg']),
      _meal(3, '2026-12-03', '07:10 PM', 'Tonkotsu ramen', kcal: 780),
      _meal(4, '2026-12-20', '08:15 AM', 'Oatmeal', kcal: 1250),
      _meal(5, '2025-10-29', '08:15 AM', null, foods: ['Fried rice']),
    ];

/// More meals than a screen holds, every other one an udon.
List<Meal> _noodles() => [
      for (var i = 1; i <= 40; i++)
        _meal(i, '2026-11-${(i % 28 + 1).toString().padLeft(2, '0')}',
            '12:00 PM', i.isEven ? 'Ramen' : 'Udon'),
    ];

final _icon = find.byKey(const Key('historySearchButton'));
final _field = find.byKey(const Key('mealSearchField'));
final _clear = find.byKey(const Key('mealSearchClear'));
Finder _row(int id) => find.byKey(Key('mealFound$id'));

/// The meals listed, from the top.
List<int> _listed(WidgetTester tester) {
  final ids = [
    for (var id = 0; id <= 60; id++)
      if (_row(id).evaluate().isNotEmpty) id,
  ];
  return ids
    ..sort((a, b) =>
        tester.getTopLeft(_row(a)).dy.compareTo(tester.getTopLeft(_row(b)).dy));
}

/// What a row says, line by line, its calories last.
List<String> _lines(WidgetTester tester, int id) => [
      for (final e in find
          .descendant(of: _row(id), matching: find.byType(RichText))
          .evaluate())
        if ((e.widget as RichText).text.toPlainText() case final line
            when !line.runes.every((r) => r >= 0xE000 && r <= 0xF8FF))
          line,
    ];

/// Whether the field has the focus, and so the keyboard.
bool _typing(WidgetTester tester) =>
    tester.widget<TextField>(_field).focusNode!.hasFocus;

String _typed(WidgetTester tester) =>
    tester.widget<TextField>(_field).controller!.text;

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_field, text);
  await tester.pumpAndSettle();
}

/// What an iPhone's keyboard puts in the field: [text], with the letters from
/// [markedFrom] on still being spelled into a word.
void _spell(WidgetTester tester, String text, {int? markedFrom}) =>
    tester.testTextInput.updateEditingValue(TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
        composing: markedFrom == null
            ? TextRange.empty
            : TextRange(start: markedFrom, end: text.length)));

final _list = find
    .descendant(
        of: find.byType(CustomScrollView), matching: find.byType(Scrollable))
    .first;

ScrollPosition _scroll(WidgetTester tester) =>
    tester.state<ScrollableState>(_list).position;

Future<void> _scrollDown(WidgetTester tester) async {
  await tester.drag(_list, const Offset(0, -500));
  await tester.pumpAndSettle();
  expect(_scroll(tester).pixels, greaterThan(0));
}

/// History over [dao], then its Search page.
Future<void> _pumpSearch(
  WidgetTester tester,
  _Dao dao, {
  Size size = const Size(390, 844),
  Locale locale = const Locale('en'),
  double scale = 1,
  Brightness brightness = Brightness.light,
  EdgeInsets padding = EdgeInsets.zero,
  bool settle = true,
}) async {
  await pumpApp(
    tester,
    Scaffold(body: HistoryScreen(dao: dao, clock: () => _now)),
    size: size,
    locale: locale,
    scale: scale,
    brightness: brightness,
    padding: padding,
  );
  await tester.tap(_icon);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }
  expect(find.byType(MealSearchPage), findsOneWidget);
}

/// Frames enough for a day to open, scroll to a meal and light its ring,
/// short of the ring's own time (pumpAndSettle would run it to its end).
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

bool _ringed(WidgetTester tester, int id) => tester
    .state<RevealHighlightState>(find.ancestor(
        of: find.byKey(ValueKey('meal$id')),
        matching: find.byType(RevealHighlight)))
    .lit;

void main() {
  setUpAll(loadIphoneFonts);

  group('the way in', () {
    testWidgets('an icon in History\'s title bar, once there is a meal',
        (tester) async {
      await pumpApp(tester,
          Scaffold(body: HistoryScreen(dao: _Dao(), clock: () => _now)));
      expect(_icon, findsNothing, reason: 'there is nothing to search');

      // An older meal is enough: no range on screen has it.
      await pumpApp(
          tester,
          Scaffold(
              body: HistoryScreen(
                  key: UniqueKey(),
                  dao: _Dao([_meal(1, '2024-05-01', '12:00 PM', 'Ramen')]),
                  clock: () => _now)));
      expect(_icon, findsOneWidget);
      expect(tester.widget<IconButton>(_icon).tooltip, 'Search meals');
    });

    testWidgets('the field is ready to type in, over every meal, newest first',
        (tester) async {
      final dao = _Dao(_ramens());
      await _pumpSearch(tester, dao);
      expect(_typing(tester), isTrue);
      expect(find.text('5 meals'), findsOneWidget);
      expect(_listed(tester), [4, 3, 2, 1, 5]);
      expect(_clear, findsNothing);
      expect(dao.reads, 1);
    });

    for (final (locale, count) in const [
      (Locale('en'), '1,234 meals'),
      (Locale('zh'), '1,234 餐'),
    ]) {
      testWidgets('a long log counts as "$count"', (tester) async {
        await _pumpSearch(
            tester,
            _Dao([
              for (var i = 1; i <= 1234; i++)
                _meal(i, '2026-11-01', '12:00 PM', 'Ramen'),
            ]),
            locale: locale);
        expect(find.text(count), findsOneWidget);
      });
    }
  });

  group('typing', () {
    testWidgets('narrows the list and its count, and reads nothing',
        (tester) async {
      final dao = _Dao(_ramens());
      await _pumpSearch(tester, dao);
      await _type(tester, 'ramen');
      expect(_listed(tester), [3, 2, 1]);
      expect(find.text('3 meals, the last one 18 days ago'), findsOneWidget);
      await _type(tester, 'ramen shoyu');
      expect(_listed(tester), [2, 1]);
      await _type(tester, 'ramen shoyu egg');
      expect(_listed(tester), [2]);
      expect(find.text('1 meal, 33 days ago'), findsOneWidget);
      expect(dao.reads, 1);
    });

    testWidgets('meals with the word come before those with its letters inside '
        'another, and are the ones counted', (tester) async {
      final dao = _Dao([
        _meal(1, '2026-12-01', '08:00 AM', 'Fried egg'),
        _meal(2, '2026-12-05', '08:00 AM', 'Lunch', foods: ['Boiled eggs']),
        _meal(3, '2026-12-19', '07:00 PM', 'Eggplant parmesan'),
        _meal(4, '2026-12-20', '12:00 PM', 'Veggie burger'),
      ]);
      final apart = find.text('Inside another word');
      await _pumpSearch(tester, dao);
      expect(apart, findsNothing);
      // While it is typed, the letters are all there is.
      await _type(tester, 'eg');
      expect(_listed(tester), [4, 3, 2, 1]);
      expect(apart, findsNothing);
      await _type(tester, 'egg');
      expect(_listed(tester), [2, 1, 4, 3]);
      expect(find.text('2 meals, the last one 16 days ago'), findsOneWidget);
      expect(tester.getTopLeft(apart).dy,
          inExclusiveRange(tester.getBottomLeft(_row(1)).dy - 1,
              tester.getTopLeft(_row(4)).dy));
      await _type(tester, 'eggp');
      expect(_listed(tester), [3]);
      expect(find.text('1 meal, 2 days ago'), findsOneWidget);
      expect(apart, findsNothing);
    });

    testWidgets('the count says how long ago the newest was, once words are '
        'typed', (tester) async {
      for (final (lang, date, one, two) in const [
        ('en', '2026-12-21', '1 meal, today', '2 meals, the last one today'),
        ('en', '2026-12-20', '1 meal, yesterday',
            '2 meals, the last one yesterday'),
        ('zh', '2026-12-21', '1 餐，今天', '2 餐，最近一次是今天'),
        ('zh', '2026-12-20', '1 餐，昨天', '2 餐，最近一次是昨天'),
        ('zh', '2026-12-16', '1 餐，5 天前', '2 餐，最近一次是 5 天前'),
        // Dated ahead, and a stored date that is no date: the count alone.
        ('en', '2026-12-22', '1 meal', '2 meals'),
        ('en', '2026-13-40', '1 meal', '2 meals'),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await _pumpSearch(
            tester,
            _Dao([
              _meal(1, date, '12:00 PM', 'Ramen egg'),
              _meal(2, '2020-01-01', '12:00 PM', 'Ramen'),
            ]),
            locale: Locale(lang));
        final header = find.descendant(
            of: find.byType(SliverGroupedSection),
            matching: find.byWidgetPredicate((w) =>
                w is Text && w.textSpan == null && w.data == two));
        await _type(tester, 'ramen');
        expect(header, findsOneWidget, reason: two);
        await _type(tester, 'egg');
        expect(find.text(one), findsOneWidget);
      }
    });

    testWidgets('the (x) empties the field, which stays ready to type in',
        (tester) async {
      await _pumpSearch(tester, _Dao(_ramens()));
      await _type(tester, 'ramen');
      await tester.tap(_clear);
      await tester.pumpAndSettle();
      expect(_typed(tester), '');
      expect(_typing(tester), isTrue);
      expect(_listed(tester), [4, 3, 2, 1, 5]);
      expect(_clear, findsNothing);
    });

    testWidgets('another word, or none, starts the list from its top',
        (tester) async {
      await _pumpSearch(tester, _Dao(_noodles()));
      await _scrollDown(tester);
      await _type(tester, 'udon');
      expect(_scroll(tester).pixels, 0);
      expect(find.text('20 meals, the last one 23 days ago'), findsOneWidget);
      await _scrollDown(tester);
      await tester.tap(_clear);
      await tester.pump();
      expect(_scroll(tester).pixels, 0);
      expect(_typing(tester), isTrue, reason: 'for another word');
      await tester.pumpAndSettle();
      expect(find.text('40 meals'), findsOneWidget);
    });

    testWidgets('far down a long list, another word builds the rows of one '
        'screen, not every row back to the top', (tester) async {
      var built = 0;
      final dao = _Dao([
        for (var i = 1; i <= 600; i++)
          _meal(i, '2026-11-01', '12:00 PM', i.isEven ? 'Ramen' : 'Udon'),
      ]);
      // A row asks which year is this one, once each time it is built.
      await pumpApp(
          tester,
          MealSearchPage(
              mealNames: dao.mealNames,
              openDay: (_, {revealMealId}) async {},
              now: () {
                built++;
                return _now;
              }));
      for (final change in [
        () => tester.enterText(_field, 'ramen'),
        () => tester.tap(_clear),
      ]) {
        _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent / 2);
        await tester.pumpAndSettle();
        built = 0;
        await change();
        await tester.pump();
        expect(_scroll(tester).pixels, 0);
        expect(built, inInclusiveRange(5, 40));
      }
    });

    testWidgets('the list scrolls under the field: a drag puts the keyboard '
        'away, and a tap on the field keeps the place', (tester) async {
      await _pumpSearch(tester, _Dao(_noodles()));
      final field = tester.getTopLeft(_field);
      expect(_typing(tester), isTrue);
      await _scrollDown(tester);
      expect(tester.getTopLeft(_field), field);
      expect(_typing(tester), isFalse);
      final place = _scroll(tester).pixels;
      await tester.tap(_field);
      await tester.pumpAndSettle();
      expect(_typing(tester), isTrue);
      expect(_scroll(tester).pixels, place);
    });

    testWidgets('on iPhone, a tap on the status bar goes back to the top',
        (tester) async {
      await _pumpSearch(tester, _Dao(_noodles()),
          padding: const EdgeInsets.only(top: 47));
      await _scrollDown(tester);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.statusBar.name,
          SystemChannels.statusBar.codec
              .encodeMethodCall(const MethodCall('handleScrollToTop')),
          null);
      await tester.pumpAndSettle();
      expect(_scroll(tester).pixels, 0);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('before the read lands: it counts once it does',
        (tester) async {
      final dao = _Dao(_ramens())..held = Completer();
      await _pumpSearch(tester, dao, settle: false);
      expect(find.byType(LoadingState), findsOneWidget);
      expect(_typing(tester), isTrue);
      await tester.enterText(_field, 'ramen');
      await tester.pump();
      expect(find.byType(LoadingState), findsOneWidget);
      expect(find.textContaining('No meals'), findsNothing);

      dao.held!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(LoadingState), findsNothing);
      expect(_typed(tester), 'ramen');
      expect(_listed(tester), [3, 2, 1]);
      expect(dao.reads, 1);
    });

    testWidgets('on iPhone, letters still being spelled into a Chinese word '
        'are not looked for', (tester) async {
      final dao = _Dao([
        _meal(1, '2026-12-01', '12:00 PM', '红烧牛肉面'),
        _meal(2, '2026-12-02', '12:00 PM', '红烧肉'),
      ]);
      await _pumpSearch(tester, dao, locale: const Locale('zh'));
      _spell(tester, 'niu rou', markedFrom: 0);
      await tester.pumpAndSettle();
      expect(_listed(tester), [2, 1]);
      _spell(tester, '红烧');
      await tester.pumpAndSettle();
      _spell(tester, '红烧niu rou', markedFrom: 2);
      await tester.pumpAndSettle();
      expect(_listed(tester), [2, 1], reason: 'what stands is 红烧');
      _spell(tester, '红烧牛肉');
      await tester.pumpAndSettle();
      expect(_listed(tester), [1]);
      // Kept as letters: the mark goes, the text stays.
      _spell(tester, 'kfc', markedFrom: 0);
      await tester.pumpAndSettle();
      expect(_listed(tester), [2, 1]);
      _spell(tester, 'kfc');
      await tester.pumpAndSettle();
      expect(_listed(tester), isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('on Android, where every word being typed is marked, it is '
        'looked for at once', (tester) async {
      await _pumpSearch(tester, _Dao(_ramens()));
      tester.testTextInput.updateEditingValue(const TextEditingValue(
          text: 'tonk',
          selection: TextSelection.collapsed(offset: 4),
          composing: TextRange(start: 0, end: 4)));
      await tester.pumpAndSettle();
      expect(_listed(tester), [3]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group('a row', () {
    testWidgets('says the meal, when, and how much; and why, when its name '
        'does not', (tester) async {
      await _pumpSearch(tester, _Dao(_ramens()));
      await _type(tester, 'ramen');
      expect(_lines(tester, 3),
          ['Tonkotsu ramen', 'Thu, Dec 3 · 7:10 PM', '~780 kcal']);
      expect(_lines(tester, 2), [
        'Lunch set',
        'Wed, Nov 18 · 12:42 PM',
        'Shoyu ramen, small',
        '~910 kcal',
      ]);
      await _type(tester, '');
      expect(_lines(tester, 2),
          ['Lunch set', 'Wed, Nov 18 · 12:42 PM', '~910 kcal']);
      expect(_lines(tester, 4),
          ['Oatmeal', 'Sun, Dec 20 · 8:15 AM', '~1,250 kcal']);
    });

    testWidgets('of a long name says the food with the word when the name is '
        'cut before it', (tester) async {
      const name = 'Braised beef noodle soup with bok choy, pickled mustard '
          'greens and smashed cucumber';
      final meals = [
        _meal(1, '2026-12-03', '07:10 PM', name,
            foods: ['Braised beef noodle soup', 'Smashed cucumber']),
      ];
      await _pumpSearch(tester, _Dao(meals));
      await _type(tester, 'cucumber');
      expect(_lines(tester, 1),
          [name, 'Thu, Dec 3 · 7:10 PM', 'Smashed cucumber', '~500 kcal']);
      await _type(tester, 'beef cucumber');
      expect(_lines(tester, 1)[2], 'Smashed cucumber');
      await _type(tester, 'beef');
      expect(_lines(tester, 1), [name, 'Thu, Dec 3 · 7:10 PM', '~500 kcal']);
    });

    testWidgets('of a long name shows more of it when the word comes late and '
        'no food has it', (tester) async {
      const name = 'Braised beef noodle soup with bok choy, pickled mustard '
          'greens and smashed cucumber';
      final page = '${List.filled(200, 'ramen').join(' ')} cucumber';
      await _pumpSearch(
          tester,
          _Dao([
            _meal(1, '2026-12-03', '07:10 PM', name, foods: ['Noodles']),
            _meal(2, '2026-12-02', '07:10 PM', page),
          ]));
      RenderParagraph drawn(String text) =>
          tester.renderObject<RenderParagraph>(find.descendant(
              of: find.text(text), matching: find.byType(RichText)));
      expect(drawn(name).didExceedMaxLines, isTrue);
      final twoLines = drawn(name).size.height;

      await _type(tester, 'mustard');
      expect(drawn(name).didExceedMaxLines, isFalse);
      expect(_lines(tester, 1), hasLength(3), reason: 'its name says it');
      await _type(tester, 'noodle');
      expect(drawn(name).didExceedMaxLines, isTrue);

      // As much as a screen has room for, of a name as long as a page.
      await _type(tester, 'cucumber');
      expect(drawn(name).didExceedMaxLines, isFalse);
      expect(drawn(page).size.height, lessThanOrEqualTo(twoLines * 4));
    }, skip: !haveIphoneFonts);

    testWidgets('of a long name says it once at large text, where names are '
        'not cut', (tester) async {
      const name = 'Braised beef noodle soup with bok choy, pickled mustard '
          'greens and smashed cucumber';
      await _pumpSearch(
          tester,
          _Dao([
            _meal(1, '2026-12-03', '07:10 PM', name,
                foods: ['Smashed cucumber']),
          ]),
          scale: 2);
      await _type(tester, 'cucumber');
      expect(find.text(name), findsOneWidget);
      expect(find.text('Smashed cucumber'), findsNothing);
    });

    testWidgets('has the calories its day\'s card has, a total stored as text '
        'too', (tester) async {
      Meal stored(int id, Object? total) => Meal(
          id: id,
          date: '2026-12-03',
          time: '12:0$id PM',
          timestamp: '',
          source: 'app_photo',
          analysis: {
            'is_food': true,
            'meal_description': 'Ramen',
            'total_calories': total,
          });
      final dao = _Dao();
      const totals = [649.6, '650', '约650', 0, '', null, 1234567];
      for (final (i, total) in totals.indexed) {
        dao.seed(stored(i + 1, total));
      }
      await _pumpSearch(tester, dao, size: const Size(390, 2400));
      final said = {
        for (var id = 1; id <= totals.length; id++) id: _lines(tester, id).last,
      };
      expect(said.values, [
        '~650 kcal',
        '~650 kcal',
        '~约650 kcal',
        '~0 kcal',
        '~? kcal',
        '~? kcal',
        '~1,234,567 kcal',
      ]);
      await tester.tap(_row(1));
      await tester.pumpAndSettle();
      for (final MapEntry(key: id, value: kcal) in said.entries) {
        final card = find.byKey(Key('mealRow$id'), skipOffstage: false);
        expect(
            find.descendant(
                of: card,
                matching: find.text(kcal, skipOffstage: false),
                skipOffstage: false),
            findsOneWidget,
            reason: 'the card of ${totals[id - 1]}');
      }
    });

    testWidgets('has "?" for a total as long as a page', (tester) async {
      final dao = _Dao()
        ..seed(Meal(
            id: 1,
            date: '2026-12-03',
            time: '12:00 PM',
            timestamp: '',
            source: 'app_photo',
            analysis: {
              'is_food': true,
              'meal_description': 'Ramen',
              'total_calories': List.filled(80, 'about 650').join(' '),
            }));
      for (final scale in [1.0, 3.1]) {
        await _pumpSearch(tester, dao, scale: scale);
        expect(tester.takeException(), isNull);
        expect(_lines(tester, 1).join(' '), 'Ramen Thu, Dec 3 · 12:00 PM ~? kcal');
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('of another year says the year; a meal without a name says '
        'so', (tester) async {
      await _pumpSearch(tester, _Dao(_ramens()));
      await _type(tester, 'rice');
      expect(_lines(tester, 5), [
        'Unnamed meal',
        'Wed, Oct 29, 2025 · 8:15 AM',
        'Fried rice',
        '~500 kcal',
      ]);
    });

    testWidgets('in Chinese', (tester) async {
      await _pumpSearch(
          tester,
          _Dao([
            _meal(1, '2026-12-03', '07:10 PM', '晚餐',
                kcal: 1250, foods: ['红烧牛肉面', '卤蛋', '凉拌黄瓜']),
            _meal(2, '2025-10-29', '08:15 AM', null, foods: ['卤蛋']),
          ]),
          locale: const Locale('zh'));
      expect(find.text('2 餐'), findsOneWidget);
      await _type(tester, '牛肉 黄瓜');
      expect(_lines(tester, 1),
          ['晚餐', '12月3日周四 · 19:10', '红烧牛肉面 · 凉拌黄瓜', '~1,250 千卡']);
      await _type(tester, '卤蛋');
      expect(_lines(tester, 2).take(2), ['未命名的一餐', '2025年10月29日周三 · 08:15']);
    });

    testWidgets('says its restaurant by the name that was typed',
        (tester) async {
      final dao = _Dao()
        ..seed(Meal(
            id: 1,
            date: '2026-12-03',
            time: '07:10 PM',
            timestamp: '',
            source: 'app_photo',
            analysis: appliedBigMac()));
      await _pumpSearch(tester, dao);
      await _type(tester, 'mcdonalds');
      expect(_lines(tester, 1)[2], "McDonald's");
      await _type(tester, '麦当劳');
      expect(_lines(tester, 1)[2], '麦当劳');
      await _type(tester, 'big mac');
      expect(_lines(tester, 1), hasLength(3), reason: 'its name says it');
    });

    testWidgets('of names as long as a page takes two lines of each',
        (tester) async {
      final long = List.filled(80, 'ramen').join(' ');
      final food = 'egg $long';
      await _pumpSearch(tester,
          _Dao([_meal(1, '2026-12-03', '07:10 PM', long, foods: [food])]));
      await _type(tester, 'egg');
      for (final text in [long, food]) {
        final drawn = tester.renderObject<RenderParagraph>(find.descendant(
            of: find.text(text), matching: find.byType(RichText)));
        final lines = {
          for (final box in drawn.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: text.length)))
            box.top.round(),
        };
        expect(lines, hasLength(2));
      }
    });

    testWidgets('without a clock says its day; without calories, "?"',
        (tester) async {
      await _pumpSearch(tester,
          _Dao([_meal(1, '2026-12-03', '', 'Ramen', kcal: null)]));
      expect(_lines(tester, 1), ['Ramen', 'Thu, Dec 3', '~? kcal']);
    });
  });

  group('to a meal\'s day and back', () {
    testWidgets('a row opens its day with the meal ringed; Back comes back to '
        'the same words and place, without the keyboard', (tester) async {
      final dao = _Dao([
        for (var i = 1; i <= 40; i++)
          _meal(i, '2026-11-${(i % 28 + 1).toString().padLeft(2, '0')}',
              '12:00 PM', 'Ramen no. $i'),
      ]);
      await _pumpSearch(tester, dao);
      await _type(tester, 'ramen');
      await _scrollDown(tester);
      final listed = _listed(tester);
      final id = listed[listed.length ~/ 2];
      final at = tester.getTopLeft(_row(id));

      await tester.tap(_row(id));
      await _frames(tester);
      expect(tester.widget<DayDetailScreen>(find.byType(DayDetailScreen)).date,
          dao.byId(id).date);
      expect(_ringed(tester, id), isTrue);
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(DayDetailScreen), findsNothing);
      expect(_typed(tester), 'ramen');
      expect(tester.getTopLeft(_row(id)), at);
      expect(_typing(tester), isFalse);
      expect(dao.reads, 2, reason: 'read again: the day may have changed');
    });

    testWidgets('the keyboard, up when a row is tapped, stays away on the way '
        'back', (tester) async {
      await _pumpSearch(tester, _Dao(_ramens()));
      await _type(tester, 'ramen');
      expect(_typing(tester), isTrue);
      await tester.tap(_row(3));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(_listed(tester), [3, 2, 1]);
    });

    testWidgets('on iPhone, letters still being spelled when a row is tapped '
        'are gone on the way back, to the same list', (tester) async {
      await _pumpSearch(
          tester,
          _Dao([
            _meal(1, '2026-12-01', '12:00 PM', '红烧牛肉面'),
            _meal(2, '2026-12-02', '12:00 PM', '红烧肉'),
            _meal(3, '2026-12-03', '12:00 PM', '米饭'),
          ]));
      _spell(tester, '红烧');
      await tester.pumpAndSettle();
      _spell(tester, '红烧niu', markedFrom: 2);
      await tester.pumpAndSettle();
      expect(_listed(tester), [2, 1]);
      await tester.tap(_row(1));
      await tester.pumpAndSettle();
      expect(find.byType(DayDetailScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_typed(tester), '红烧');
      expect(_listed(tester), [2, 1]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a meal deleted, renamed or logged there shows on the way back',
        (tester) async {
      final dao = _Dao(_ramens());
      await _pumpSearch(tester, dao);
      await _type(tester, 'ramen');
      await tester.tap(_row(3));
      await tester.pumpAndSettle();
      await dao.deleteMeal(3);
      await dao.updateMealFields(1, analysis: {
        ...dao.byId(1).analysis,
        'meal_description': 'Miso soup',
      });
      dao.put(_meal(6, '2026-12-03', '09:00 PM', 'Cup ramen'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_listed(tester), [6, 2]);
      expect(find.text('2 meals, the last one 18 days ago'), findsOneWidget);
    });

    testWidgets('a meal logged while Search is open joins the list',
        (tester) async {
      final dao = _Dao(_ramens());
      await _pumpSearch(tester, dao);
      await _type(tester, 'ramen');
      dao.put(_meal(6, '2026-12-21', '02:55 PM', 'Miso ramen'));
      signalMealsChanged();
      await tester.pumpAndSettle();
      expect(_listed(tester), [6, 3, 2, 1]);
      expect(_typing(tester), isTrue);
    });

    testWidgets('the last read wins, whichever lands first', (tester) async {
      final dao = _Dao(_ramens());
      await _pumpSearch(tester, dao);
      final slow = dao.held = Completer();
      signalMealsChanged();
      dao.held = null;
      dao.meals.clear();
      signalMealsChanged();
      await tester.pumpAndSettle();
      expect(find.text('No meals logged.'), findsOneWidget);
      dao.put(_meal(9, '2026-12-21', '02:55 PM', 'Late'));
      slow.complete();
      await tester.pumpAndSettle();
      expect(_row(9), findsNothing);
    });

    testWidgets('left while it reads, it lets go', (tester) async {
      final dao = _Dao(_ramens())..held = Completer();
      await _pumpSearch(tester, dao, settle: false);
      await tester.pageBack();
      await tester.pumpAndSettle();
      dao.held!.complete();
      signalMealsChanged();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(dao.reads, 1);
    });

    testWidgets('in the app: a tap on a meal\'s notification leaves Search '
        'for the meal, the field still focused or not', (tester) async {
      final today = DateTime.now();
      String iso(DateTime d) => d.toIso8601String().substring(0, 10);
      final dao = FakeDao()
        ..seed(_meal(1, iso(today), '12:00 PM', 'Ramen'))
        ..seed(_meal(2, iso(DateTime(today.year, today.month, today.day - 3)),
            '12:00 PM', 'Udon'));
      final reveals = MealReveals();
      await tester.pumpWidget(CalorieTrackerApp(
          services: UiServices(
        dao: dao,
        analyzer: FakeAnalyzer(),
        executor: FakeExecutor(),
        settings: FakeSettings(apiKey: 'k')..mealLogged = true,
        picker: FakePicker(),
        requestPhotoPermission: () async => true,
        mealReveals: reveals,
      )));
      await tester.pumpAndSettle();
      Future<void> openSearch() async {
        await tester.tap(find.descendant(
            of: find.byType(NavigationBar), matching: find.text('History')));
        await tester.pumpAndSettle();
        await tester.tap(_icon);
        await tester.pumpAndSettle();
        expect(_typing(tester), isTrue);
      }

      Future<void> showsTheMeal(String reason) async {
        reveals.request(const MealReveal(1));
        await _frames(tester);
        expect(find.byType(MealSearchPage), findsNothing, reason: reason);
        expect(_ringed(tester, 1), isTrue, reason: reason);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse, reason: reason);
      }

      await openSearch();
      await _type(tester, 'udon');
      await showsTheMeal('a word typed is nothing to lose');

      await openSearch();
      for (final state in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      await showsTheMeal('the app was left with Search open');

      // And with a meal's day open above Search.
      await openSearch();
      await tester.tap(_row(2));
      await tester.pumpAndSettle();
      expect(find.byType(DayDetailScreen), findsOneWidget);
      await showsTheMeal('from a day opened in Search');
      expect(find.byType(DayDetailScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('nothing to list', () {
    testWidgets('no match says what was typed', (tester) async {
      await _pumpSearch(tester, _Dao(_ramens()));
      await _type(tester, ' poke bowl ');
      expect(find.text('No meals match “poke bowl”.'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d+ meals?$')), findsNothing);
      await _type(tester, 'ramen');
      expect(_listed(tester), [3, 2, 1]);
    });

    testWidgets('no match, in Chinese', (tester) async {
      await _pumpSearch(tester, _Dao(_ramens()), locale: const Locale('zh'));
      expect(find.text('搜索餐食'), findsWidgets);
      await _type(tester, '拉面');
      expect(find.text('没有找到含「拉面」的记录。'), findsOneWidget);
    });

    testWidgets('a log whose photos were all no food says there is no meal',
        (tester) async {
      final dao = _Dao()
        ..seed(Meal(
            id: 1,
            date: '2026-12-20',
            time: '07:10 PM',
            timestamp: '',
            source: 'app_photo',
            analysis: const {'is_food': false}));
      await _pumpSearch(tester, dao);
      expect(find.text('No meals logged.'), findsOneWidget);
    });

    testWidgets('a read that fails: a sentence and Retry under the field, '
        'which keeps its words; the log never has them', (tester) async {
      final log = <String>[];
      final print = debugPrint;
      debugPrint = (message, {wrapWidth}) => log.add('$message');
      addTearDown(() => debugPrint = print);
      final dao = _Dao(_ramens())
        ..fail = true
        ..held = Completer();
      await _pumpSearch(tester, dao, settle: false);
      await tester.enterText(_field, 'ramen');
      dao.held!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(InlineError), findsOneWidget);
      expect(find.text('Couldn\'t load your history.'), findsOneWidget);
      expect(_typed(tester), 'ramen');
      expect(log.where((s) => s.contains('disk I/O error')), hasLength(1));
      expect(log.where((s) => s.contains('ramen')), isEmpty);

      dao.fail = false;
      await tester.tap(find.byKey(const Key('mealSearchRetry')));
      await tester.pumpAndSettle();
      expect(find.byType(InlineError), findsNothing);
      expect(_listed(tester), [3, 2, 1]);
      debugPrint = print;
    });
  });

  group('for a screen reader', () {
    testWidgets('the count is a heading that is said again when it changes; '
        'each meal is one button', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpSearch(tester, _Dao(_ramens()));
      await _type(tester, 'ramen');
      SemanticsNode said(String label) => spokenNodes(tester)
          .singleWhere((n) => n.getSemanticsData().label == label);
      final count = said('3 meals, the last one 18 days ago').getSemanticsData().flagsCollection;
      expect(count.isLiveRegion, isTrue);
      expect(count.isHeader, isTrue);
      final node = said('3 meals, the last one 18 days ago').id;
      await _type(tester, 'ramen,');
      expect(said('3 meals, the last one 18 days ago').id, node,
          reason: 'a count that stays is not said again');
      final row =
          said('Lunch set\nWed, Nov 18 · 12:42 PM\nShoyu ramen, small\n~910 kcal');
      expect(row.getSemanticsData().flagsCollection.isButton, isTrue);
      expect(row.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

      await _type(tester, 'poke');
      final none =
          said('No meals match “poke”.').getSemanticsData().flagsCollection;
      expect(none.isLiveRegion, isTrue);
      expect(none.isHeader, isTrue);
      handle.dispose();
    });

    for (final (platform, height) in [
      (TargetPlatform.iOS, 44.0),
      (TargetPlatform.android, 48.0),
    ]) {
      testWidgets('everything to tap is tall enough on ${platform.name}',
          (tester) async {
        final dao = _Dao(_ramens());
        await pumpApp(
            tester, Scaffold(body: HistoryScreen(dao: dao, clock: () => _now)));
        void tall(Finder f) {
          expect(tester.getSize(f).height, greaterThanOrEqualTo(height));
          expect(tester.getSize(f).width, greaterThanOrEqualTo(44));
        }

        tall(_icon);
        await tester.tap(_icon);
        await tester.pumpAndSettle();
        await _type(tester, 'ramen');
        tall(_field);
        tall(_clear);
        tall(_row(3));
      }, variant: TargetPlatformVariant.only(platform));
    }
  });

  group('large text', () {
    for (final locale in const [Locale('en'), Locale('zh')]) {
      for (final brightness in Brightness.values) {
        testWidgets('$locale at 3.1x on 320 pt, ${brightness.name}: nothing '
            'cut, the calories under the name', (tester) async {
          final zh = locale.languageCode == 'zh';
          final dao = _Dao([
            _meal(1, '2025-10-29', '12:42 PM',
                zh ? '公司楼下的红烧牛肉面套餐' : 'Lunch set from the noodle bar',
                kcal: 1250,
                foods: [zh ? '红烧牛肉面（大碗）' : 'Tonkotsu ramen with egg']),
          ]);
          await _pumpSearch(tester, dao,
              size: const Size(320, 3000),
              locale: locale,
              scale: 3.1,
              brightness: brightness);
          Future<void> fits(String typed) async {
            await _type(tester, typed);
            expect(tester.takeException(), isNull, reason: typed);
            for (final e in find.byType(RichText).evaluate()) {
              final p = e.renderObject! as RenderParagraph;
              if (e.findAncestorWidgetOfExactType<AppBar>() != null ||
                  e.findAncestorWidgetOfExactType<TextField>() != null) {
                continue; // one line, as every title and field
              }
              expect(p.didExceedMaxLines, isFalse,
                  reason: p.text.toPlainText());
              final box = p.localToGlobal(Offset.zero) & p.size;
              expect(box.left, greaterThanOrEqualTo(0));
              expect(box.right, lessThanOrEqualTo(320));
            }
          }

          await fits('');
          await fits(zh ? '牛肉 大碗' : 'egg');
          final title = tester.getRect(find.text(
              zh ? '公司楼下的红烧牛肉面套餐' : 'Lunch set from the noodle bar'));
          final number = tester.getRect(find.text('~1,250'));
          expect(number.top, greaterThan(title.bottom));
          expect(number.left, title.left);
          await fits(zh ? '没有这样的一餐' : 'nothing like this');
        });
      }
    }

    testWidgets('with the keyboard up on a small phone the field stays, and '
        'the meals can be read under it', (tester) async {
      await _pumpSearch(tester, _Dao(_ramens()),
          size: const Size(320, 568), scale: 3.1);
      tester.view.viewInsets = const FakeViewPadding(bottom: 253);
      await _type(tester, 'ramen');
      expect(tester.takeException(), isNull);
      const keyboardTop = 568.0 - 253;
      expect(tester.getRect(_field).bottom, lessThan(keyboardTop));
      // The list scrolls under the field, as far as its last meal.
      await tester.scrollUntilVisible(_row(1), 60, scrollable: _list);
      await tester.pumpAndSettle();
      expect(keyboardTop - tester.getRect(_field).bottom, greaterThan(120),
          reason: 'room for a name and its day');
    });
  });
}

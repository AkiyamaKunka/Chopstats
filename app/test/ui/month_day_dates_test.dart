// The screens write a date as the language's own month and day, 'Dec 4' and
// '12月4日'. Body did; History's rows, a day's title and My usual foods said
// 'Friday, Dec 04', Settings said '12-04 8:05 AM', and Edit meal's cards
// printed the stored '2026-12-04'. Storage keeps its ISO days.
import 'package:calorie_tracker/core/contracts.dart' show MealSource;
import 'package:calorie_tracker/core/restaurant_assist_logic.dart'
    show AssistReason, recordAssistDecision;
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/assist/meal_assist.dart'
    show AssistRun;
import 'package:calorie_tracker/services/usual/usual_foods.dart';
import 'package:calorie_tracker/ui/app_formats.dart';
import 'package:calorie_tracker/ui/l10n.dart' show L10nX;
import 'package:calorie_tracker/ui/outcome_text.dart' show dayTimeLabel;
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/history_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/widgets/usual_offer_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../support/assist_fixtures.dart';
import 'fakes.dart';

final _now = DateTime(2026, 12, 21, 9);

Widget _app(String lang, Widget home) => MaterialApp(
      key: UniqueKey(),
      locale: Locale(lang),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

/// What [finder]'s one Text reads, drawn plain or through a span.
String _read(WidgetTester tester, Finder finder) {
  final text = tester.widget<Text>(finder);
  return text.data ?? text.textSpan!.toPlainText();
}

void main() {
  // First in the file: the widget tests below load every language's date
  // symbols, and the isolate of the background scan never does. Its notice
  // says when a pause ends (autoScanPausedLine).
  test('a label with a time, where no date symbols are loaded', () {
    expect(() => DateFormat.MMMd('zh'), throwsA(anything),
        reason: 'the state this test is about');
    String label(AppLocalizations l, DateTime when) =>
        dayTimeLabel(l, when, now: _now, use24h: false);
    final en = AppLocalizationsEn(), zh = AppLocalizationsZh();
    final when = DateTime(2026, 12, 4, 8, 5);
    expect(label(en, when), 'Dec 4 8:05 AM');
    expect(label(zh, when), '12月4日 08:05');
    expect(label(en, DateTime(2027, 1, 15, 21, 30)), 'Jan 15 9:30 PM');
    expect(label(zh, DateTime(2027, 1, 15, 21, 30)), '1月15日 21:30');
    // Today, tomorrow and yesterday keep their words.
    expect(label(en, _now), 'Today 9:00 AM');
    expect(label(zh, DateTime(2026, 12, 20, 9)), '昨天 09:00');
  });

  for (final (lang, short, day, photo) in const [
    ('en', 'Dec 4', 'Friday, Dec 4', 'Friday, Dec 4 8:05 AM'),
    ('zh', '12月4日', '12月4日 星期五', '12月4日 星期五 08:05'),
  ]) {
    testWidgets('$lang: Body, History, My usual foods and a photo name one '
        'day alike', (tester) async {
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
      addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
      late BuildContext c;
      await tester.pumpWidget(_app(lang, Builder(builder: (context) {
        c = context;
        return const SizedBox();
      })));
      expect(AppFormats.shortDate(c, '2026-12-04', now: _now), short);
      expect(c.friendlyDay('2026-12-04', now: _now), day);
      expect(c.photoTakenAt(DateTime(2026, 12, 4, 8, 5), now: _now), photo);
      expect(c.friendlyDay('2026-12-20', now: _now), contains('20'),
          reason: 'a two-digit day is whole');
      expect(
          dayTimeLabel(c.l10n, DateTime(2026, 12, 4, 8, 5),
              now: _now, use24h: false),
          lang == 'en' ? 'Dec 4 8:05 AM' : '12月4日 08:05',
          reason: 'as where no symbols are loaded');
    });

    testWidgets('$lang: a History row and the day it opens', (tester) async {
      // Tall enough for every row: they are built as they near the screen.
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dao = FakeDao()
        ..seed(foodMeal(
            id: 1,
            date: '2026-12-04',
            items: [foodItem('Oatmeal', 350, p: 12, c: 50, f: 14)]));
      await tester.pumpWidget(_app(
          lang, Scaffold(body: HistoryScreen(dao: dao, clock: () => _now))));
      await tester.pumpAndSettle();
      expect(find.textContaining('04'), findsNothing);
      expect(find.textContaining(short), findsWidgets);

      await tester.pumpWidget(_app(
          lang,
          DayDetailScreen(dao: dao, date: '2026-12-04', now: () => _now)));
      await tester.pumpAndSettle();
      expect(find.text(day), findsOneWidget);
      expect(dao.meals.single.date, '2026-12-04',
          reason: 'the stored day is what it was');
    });

    testWidgets('$lang: the usual-numbers card says where they came from',
        (tester) async {
      final offer = UsualOffer(
        mealId: 1,
        items: [
          UsualOfferItem(
            index: 0,
            name: lang == 'en' ? 'Oatmeal' : '红烧牛肉',
            key: 'oatmeal',
            learnedName: lang == 'en' ? 'Oatmeal' : '红烧 牛肉',
            viaAlias: false,
            ai: (kcal: 300, p: 10, c: 45, f: 8),
            mine: (kcal: 350, p: 12, c: 50, f: 14),
            kcalOnly: false,
            mineAt: DateTime(2026, 12, 4),
            fromMealId: 2,
            fromDate: '2026-12-04',
          ),
        ],
        beforeKcal: 300,
        afterKcal: 350,
      );
      Future<String> from(DateTime now) async {
        await tester.pumpWidget(_app(
            lang, Scaffold(body: UsualOfferCard(offer: offer, now: now))));
        await tester.pumpAndSettle();
        return _read(
            tester, find.textContaining(lang == 'en' ? 'From your' : '来自你'));
      }

      // No space between 日 and 记; the food keeps the one it was typed with.
      expect(
          await from(_now),
          lang == 'en'
              ? 'From your Oatmeal on Dec 4.'
              : '来自你 12月4日记录的「红烧 牛肉」。');
      // Last year's day carries its year.
      expect(
          await from(DateTime(2027, 1, 5)),
          lang == 'en'
              ? 'From your Oatmeal on Dec 4, 2026.'
              : '来自你 2026年12月4日记录的「红烧 牛肉」。');
    });
  }

  // Which year is "this" one is the editor's clock's to say, as every other
  // date in it. The days are from 2024: read by the device's clock, each
  // would carry its year.
  group("Edit meal's dates go by the editor's own clock", () {
    DateTime clock() => DateTime(2024, 7, 24, 19, 5);

    testWidgets('your usual numbers', (tester) async {
      final dao = FakeDao()
        ..seed(foodMeal(
            id: 2,
            date: '2024-07-22',
            source: MealSource.appManual,
            items: [foodItem('Oatmeal', 350, p: 12, c: 50, f: 14)]))
        ..seed(foodMeal(
            id: 1,
            date: '2024-07-24',
            items: [foodItem('Oatmeal', 300, p: 10, c: 45, f: 8)]));
      await tester.pumpWidget(_app(
          'en',
          MealEditorScreen(
              dao: dao,
              meal: dao.byId(1),
              now: clock,
              usual: await makeUsualFoods(dao, clock: clock))));
      await tester.pumpAndSettle();
      expect(find.text('From your Oatmeal on Jul 22.'), findsOneWidget);
    });

    testWidgets("a restaurant's saved answer, and the line that says it was "
        'found', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final dao = FakeDao()..seed(assistMeal(bigMacAnalysis()));
      final assist = FakeAssist(dao)
        ..onLookup = (id, _, _) async {
          final saved = decideFixture(bigMacAnalysis(), bigMacFound(),
                  verbatim: false, provider: 'claude_plan')
              .withFetchedOn('2024-03-02');
          final meal = dao.byId(id);
          await dao.updateMealAnalysisIfUnchanged(id,
              expectedRaw: dao.rawOf(meal),
              analysis: recordAssistDecision(meal.analysis, saved)!);
          return AssistRun(AssistReason.notGrounded,
              decision: saved, wrote: true, fromCache: true);
        };
      await tester.pumpWidget(_app(
          'en',
          MealEditorScreen(
              dao: dao,
              meal: dao.byId(1),
              now: clock,
              assist: assist.controls(),
              settings: FakeSettings()
                ..restaurantAssist = 'auto'
                ..restaurantAssistConsentAt = DateTime(2024, 7, 1)
                ..restaurantAssistConsentRecipient = 'anthropic')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('assistLookUp')));
      await tester.pumpAndSettle();
      expect(find.text('via Claude (server) · saved answer from Mar 2'),
          findsOneWidget);
      expect(find.textContaining('Found a saved answer from Mar 2. '),
          findsOneWidget);
    });
  });
}

// SPIKE BUILD ONLY (2026-11-29): the spike's screens. Settings' "Mealtime
// reminders (test)" group (screens/settings/mealtime_reminders_section.dart)
// and the diagnostics page's Spike log, food-score survey, and the run
// records' lock and photo-read lines (screens/diagnostics_screen.dart).
import 'dart:convert';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/food_prefilter.dart';
import 'package:calorie_tracker/services/photo/food_score_survey.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/spike_log.dart';
import 'package:calorie_tracker/services/report/mealtime_reminders.dart';
import 'package:calorie_tracker/ui/diagnostics.dart';
import 'package:calorie_tracker/ui/screens/diagnostics_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/mealtime_reminders_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

Widget _app(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: ListView(children: [child])),
    );

ProviderDiagnostics _diag() => ProviderDiagnostics(
      settings: FakeSettings(),
      analyzer: FakeAnalyzer(),
      l10n: AppLocalizationsEn(),
      client: MockClient((_) async => http.Response('ok', 404)),
    );

class _NoLibrary implements PhotoLibrary {
  @override
  Future<List<LibraryAsset>> imagesCreatedAfter(DateTime cutoff,
          {int limit = 500}) async =>
      const [];
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  group('Settings › Mealtime reminders (test)', () {
    late List<(int, DateTime)> scheduled;

    MealtimeReminders reminders() => MealtimeReminders(
          body: () => 'Took a photo of your meal? Tap Check photos to log it.',
          clock: () => DateTime(2026, 11, 29, 9),
          scheduler: (id, when, body, payload) async =>
              scheduled.add((id, when)),
          pendingIds: () async => const [],
          canceller: (_) async {},
          ensureCategory: (_) async {},
        );

    setUp(() => scheduled = []);

    for (final (locale, l) in [
      (const Locale('en'), AppLocalizationsEn() as AppLocalizations),
      (const Locale('zh'), AppLocalizationsZh() as AppLocalizations),
    ]) {
      testWidgets('off by default with 13:30 and 20:00 '
          '(${locale.languageCode})', (tester) async {
        SharedPreferences.setMockInitialValues({});
        await tester.pumpWidget(_app(
            MealtimeRemindersSection(reminders: reminders()),
            locale: locale));
        await tester.pumpAndSettle();
        expect(find.text(l.reminderSectionTitle), findsOneWidget);
        expect(find.text(l.reminderToggle), findsOneWidget);
        expect(find.text(l.reminderSendTest), findsOneWidget);
        expect(find.text(l.reminderSectionFooter), findsOneWidget);
        final toggle =
            tester.widget<Switch>(find.byKey(const Key('mealtimeToggle')));
        expect(toggle.value, isFalse);
        // English follows the phone's 12-hour clock; Chinese is 24-hour.
        final (first, second) = locale.languageCode == 'zh'
            ? ('13:30', '20:00')
            : ('1:30 PM', '8:00 PM');
        expect(find.text(first), findsOneWidget);
        expect(find.text(second), findsOneWidget);
      });
    }

    testWidgets('switching it on arms the week; the test row arms one card '
        'a minute ahead and says when', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final r = reminders();
      await tester.pumpWidget(_app(MealtimeRemindersSection(reminders: r)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('mealtimeToggle')));
      await tester.pumpAndSettle();
      expect(scheduled.length, 14);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(mealtimeOnPrefsKey), isTrue);
      scheduled.clear();
      await tester.tap(find.byKey(const Key('mealtimeTestRow')));
      await tester.pumpAndSettle();
      expect(scheduled.single.$2, DateTime(2026, 11, 29, 9, 1));
      expect(find.byKey(const Key('mealtimeTestSent')), findsOneWidget);
    });
  });

  group('Diagnostics (spike)', () {
    Future<void> open(WidgetTester tester,
        {List<SpikeEntry>? spike,
        List<BackgroundRunRecord> runs = const [],
        FoodScoreSurvey? survey}) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DiagnosticsScreen(
              diagnostics: _diag(),
              loadBackgroundRuns: () async => runs,
              loadBackgroundSchedule: () async => null,
              loadLateImports: () async => null,
              loadGlassesChecks: () async => const [],
              loadSpikeLog: spike == null ? null : () async => spike,
              survey: survey)));
      await tester.pumpAndSettle();
    }

    testWidgets('the Spike log lists each tap; none without a loader',
        (tester) async {
      final e = decodeSpikeLog(jsonEncode([
        {
          'tap': DateTime.utc(2026, 11, 29, 19, 30, 5).toIso8601String(),
          'card': 'reminder',
          'state': 'background',
          'locked': true,
          'bg_task': true,
          'run': 'answered',
          'line': 'Lunch logged: 650 kcal',
        }
      ]));
      await open(tester, spike: e);
      expect(find.byKey(const Key('diagSpikeLog')), findsOneWidget);
      expect(find.text('Spike log'), findsOneWidget);
      expect(find.textContaining('“Lunch logged: 650 kcal”'), findsOneWidget);
      // A new page each time (the page reads its loaders once).
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      expect(find.byKey(const Key('diagSpikeLog')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await open(tester, spike: const []);
      expect(find.text('No taps yet.'), findsOneWidget);
    });

    testWidgets("a run's card says what started it, the lock, and the read",
        (tester) async {
      await open(tester, runs: [
        BackgroundRunRecord(
            start: DateTime.utc(2026, 11, 29, 19, 30),
            end: DateTime.utc(2026, 11, 29, 19, 30, 14),
            platform: 'ios',
            trigger: BackgroundTrigger.reminder,
            lockedAtStart: true,
            photoRead: 'ok@143',
            stopReason: BackgroundStop.done),
      ]);
      expect(find.text('Started by a mealtime reminder'), findsOneWidget);
      expect(find.text('Phone locked at start'), findsOneWidget);
      expect(find.text('Newest photo read: ok, 143 ms'), findsOneWidget);
    });

    testWidgets('the survey runs on a tap and shows its summary',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final survey = FoodScoreSurvey(
          dao: BaseFakeDao(),
          library: _NoLibrary(),
          access: () async => true,
          check: (_) async => const FoodCheck(FoodCheckStatus.ok, score: 0.5),
          clock: () => DateTime(2026, 11, 29, 12));
      await open(tester, survey: survey);
      expect(find.byKey(const Key('diagSurvey')), findsOneWidget);
      await tester.tap(find.byKey(const Key('diagSurveyRun')));
      await tester.pumpAndSettle();
      expect(
          find.text(AppLocalizationsEn().diagSurveyCounts(0, 0, 0, 0)),
          findsOneWidget);
      expect(find.text(AppLocalizationsEn().diagSurveyNoMeal), findsOneWidget);
    });
  });

  test('the summary lines, in both languages', () {
    final r = SurveyResult(
        at: DateTime(2026, 11, 29),
        screenshots: 4,
        photos: [
          SurveyPhoto(
              taken: DateTime(2026, 11, 28, 12),
              score: 0.4,
              ms: 120,
              label: SurveyLabel.meal,
              hash: 'a'),
          SurveyPhoto(
              taken: DateTime(2026, 11, 28, 13),
              score: 0.01,
              ms: 80,
              label: SurveyLabel.notFood,
              hash: 'b'),
        ]);
    final en = surveySummaryLines(AppLocalizationsEn(), r);
    expect(en[0], '2 camera photos scored: 1 meals, 1 not food, 0 not known');
    expect(en[1], 'Left out: 4 screenshots, 0 glasses photos, 0 that could not be scored');
    expect(en[2],
        'Lowest meal score 0.400: skipping photos below it would skip 1 of 1 not-food photos and no meal.');
    expect(en[3], 'Food check: 100 ms on average, 120 ms at most');
    final zh = surveySummaryLines(AppLocalizationsZh(), r);
    expect(zh[2], '餐食照片的最低分是 0.400：跳过低于这个分数的照片，会跳过 1 张非食物照片中的 1 张，不会跳过任何一餐。');
    expect(
        surveySummaryLines(AppLocalizationsEn(),
            SurveyResult(at: DateTime(2026), photos: const [], noAccess: true)),
        ['Chopstats may not read your photos, so nothing was scored.']);
    // The dao is never needed for the lines.
    expect(IngestionStatus.values, isNotEmpty);
  });
}

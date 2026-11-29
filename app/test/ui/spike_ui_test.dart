// SPIKE BUILD ONLY (2026-11-29): the spike's screens. Settings' "Mealtime
// reminders (test)" group (screens/settings/mealtime_reminders_section.dart)
// and the diagnostics page's Spike log, food-score survey, and the run
// records' lock and photo-read lines (screens/diagnostics_screen.dart).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
import 'package:share_plus/share_plus.dart' show ShareParams;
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

class _Library implements PhotoLibrary {
  _Library(this.assets);
  final List<LibraryAsset> assets;
  @override
  Future<List<LibraryAsset>> imagesCreatedAfter(DateTime cutoff,
          {int limit = 500}) async =>
      assets;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Asset implements LibraryAsset {
  _Asset(this.id, this.createDateTime, {required this.onRead});
  @override
  final String id;
  @override
  final DateTime createDateTime;
  final void Function() onRead;
  @override
  Future<String> fileName() async => 'IMG_0001.HEIC';
  @override
  Future<Uint8List?> originBytes() async {
    onRead();
    return Uint8List.fromList([1, 2, 3]);
  }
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
      // Two days, today's two times included (data review, 2026-11-29).
      expect(scheduled.length, 4);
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
        FoodScoreSurvey? survey,
        Future<void> Function()? removeSharedSurvey}) async {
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
              survey: survey,
              removeSharedSurvey: removeSharedSurvey ?? () async {})));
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
      expect(find.text('Phone locked at start (protected data off)'),
          findsOneWidget);
      expect(find.text('Newest photo read: ok, 143 ms'), findsOneWidget);
    });

    testWidgets('the survey runs on a tap and shows its summary',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final survey = FoodScoreSurvey(
          dao: BaseFakeDao(),
          lookbackDays: () => 2,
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

    // Data review, 2026-11-29: the page's stop (the app no longer on
    // screen) was untested.
    testWidgets('the survey stops once Chopstats leaves the screen',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() => tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      var reads = 0;
      // Taken today: inside the automatic window, so nothing is deleted.
      final survey = FoodScoreSurvey(
          dao: BaseFakeDao(),
          lookbackDays: () => 2,
          library: _Library([
            for (var i = 0; i < 3; i++)
              _Asset('P-$i/L0/001', DateTime(2026, 11, 29, 8 + i), onRead: () {
                reads++;
                // The owner switches apps while this photo is read.
                tester.binding
                    .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
              }),
          ]),
          access: () async => true,
          hasher: (_) async => 'h',
          check: (_) async => const FoodCheck(FoodCheckStatus.ok, score: 0.5),
          clock: () => DateTime(2026, 11, 29, 12));
      await open(tester, survey: survey);
      await tester.tap(find.byKey(const Key('diagSurveyRun')));
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(find.text(AppLocalizationsEn().diagSurveyCounts(1, 0, 0, 1)),
          findsOneWidget);
    });

    // Data review, 2026-11-29: the shared CSV stayed in the temporary
    // folder. iOS shares the file itself, so it goes when the card next
    // opens, not at once.
    testWidgets('opening the survey removes the CSV an earlier share left',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      var removed = 0;
      await open(tester,
          survey: FoodScoreSurvey(
              dao: BaseFakeDao(),
              lookbackDays: () => 2,
              library: _NoLibrary(),
              access: () async => true),
          removeSharedSurvey: () async => removed++);
      expect(removed, 1);
    });
  });

  test('the shared CSV is a file in the temporary folder until it is '
      'removed', () async {
    final tmp = Directory.systemTemp.createTempSync('csv');
    addTearDown(() => tmp.deleteSync(recursive: true));
    ShareParams? shared;
    await shareSurveyCsv('taken_local,photo_hash', 'Chopstats food scores',
        tempDir: () async => tmp, share: (p) async => shared = p);
    final file = File('${tmp.path}/$surveyCsvFileName');
    expect(file.readAsStringSync(), 'taken_local,photo_hash');
    expect(shared?.files?.single.path, file.path);
    expect(shared?.subject, 'Chopstats food scores');
    await removeSharedSurveyCsv(tempDir: () async => tmp);
    expect(file.existsSync(), isFalse);
    await removeSharedSurveyCsv(tempDir: () async => tmp); // none: no throw
  });

  // Data review, 2026-11-29: the footer said the Spike log is at the end of
  // the page, and other sections follow it.
  test("the reminders' footer names the page's own sections, and says to "
      'switch them off before another build', () {
    for (final l in [AppLocalizationsEn(), AppLocalizationsZh()]) {
      final f = l.reminderSectionFooter;
      for (final name in [
        l.diagSpikeLogTitle,
        l.diagBgRunsTitle,
        l.settingsRowAiProvider,
        l.testProvider,
        l.reminderToggle,
      ]) {
        expect(f, contains(name), reason: '${l.localeName}: $name');
      }
    }
    expect(AppLocalizationsEn().reminderSectionFooter,
        isNot(contains('at the end')));
    expect(AppLocalizationsZh().reminderSectionFooter, isNot(contains('末尾')));
    expect(AppLocalizationsZh().reminderSectionFooter,
        contains('安装其他版本之前，请先关闭「饭点提醒」。'));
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
    // "photos": saved and downloaded images are among them (data review,
    // 2026-11-29).
    expect(en[0], '2 photos scored: 1 meals, 1 not food, 0 not known');
    expect(AppLocalizationsEn().diagSurveyButton, isNot(contains('camera')));
    expect(AppLocalizationsEn().diagSurveyIntro, isNot(contains('camera')));
    for (final zhLine in [
      AppLocalizationsZh().diagSurveyButton,
      AppLocalizationsZh().diagSurveyIntro,
      AppLocalizationsZh().diagSurveyCounts(2, 1, 1, 0),
    ]) {
      expect(zhLine, isNot(contains('相机')));
    }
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

// Flutter's accessibility guidelines over the main screens, en and zh:
// every tap target carries a name a screen reader can say (a nameless
// IconButton reads as just 'button'), and is at least 48x48 (Android) and
// 44x44 (iOS). Each screen is pumped the way its own tests pump it, on a
// 4000-pt-tall view: the guidelines judge only what is on screen, so every
// row is. 2026-12-13 (H5-A11Y): every target was named; only the Android
// size failed, on the GroupedRow screens. Run 4 decision 1 (2026-12-13):
// rows and the nav bar are 48 dp on Android, 44 pt on iOS, so they pass.
// The two size guidelines skip a target flagged as a link (WCAG exempts a
// link inside a sentence) and one touching the edge of the view or of a
// scrollable (it might be half scrolled off): a nav-bar action or a link
// on its own line is never judged by them, so expectTapSize measures it.
// Both targets that used to miss are sized now (2026-12-13): the nav
// bar's share-day button is 48 dp on Android, like GroupedRow (run 4
// decision 1), and the restaurant source link, 28 pt until then, is 44 pt
// tall on iOS and 48 on Android (run 4 decision 2).
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/diagnostics.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart' show AddPhotoScreen;
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/screens/coverage_screen.dart';
import 'package:calorie_tracker/ui/screens/diagnostics_screen.dart';
import 'package:calorie_tracker/ui/screens/history_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/profile_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart';
import 'package:calorie_tracker/ui/screens/settings/subscription_page.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/screens/usual_foods_screen.dart';
import 'package:calorie_tracker/ui/theme/app_theme.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart' show GroupedRow;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary, bytesOf;
import '../support/assist_fixtures.dart';
import 'fakes.dart';

/// A food meal [daysAgo] calendar days before today (computed, not pinned).
Meal dayMeal(int id, int daysAgo, num kcal) {
  final now = DateTime.now();
  final date = isoDate(DateTime(now.year, now.month, now.day - daysAgo));
  return Meal(
    id: id,
    date: date,
    time: '12:00 PM',
    timestamp: '${date}T12:00:00',
    source: 'app_photo',
    imageHash: 'h$id',
    analysis: {
      'is_food': true,
      'meal_description': 'Lunch',
      'total_calories': kcal,
      'total_protein_g': 20,
      'total_carbs_g': 50,
      'total_fat_g': 10,
      'food_items': [
        {
          'name': 'Rice',
          'estimated_calories': kcal,
          'protein_g': 20,
          'carbs_g': 50,
          'fat_g': 10,
        },
      ],
    },
  );
}

void main() {
  Future<void> pumpScreen(
    WidgetTester tester,
    String lang,
    Widget home,
  ) async {
    tester.view.physicalSize = const Size(390, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale(lang),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Names, and both platforms' sizes (the tests run on flutter_test's
  /// default platform, Android, where GroupedRows are 48 dp tall).
  Future<void> expectGuidelines(WidgetTester tester) async {
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  }

  /// Measures a target the size guidelines skip (see the header): at
  /// least 48 wide, and at least 44 (iOS) and 48 (Android) tall. A KNOWN
  /// SHORTFALL, handed off on 2026-12-13 (H5-A11Y), is pinned instead:
  /// with [androidShort] the height stays under 48, with [iosShort] under
  /// 44 as well. A fix makes the pin fail; then drop the flag.
  void expectTapSize(
    WidgetTester tester,
    Key key, {
    bool androidShort = false,
    bool iosShort = false,
  }) {
    final size = tester.getSize(find.byKey(key));
    expect(size.width, greaterThanOrEqualTo(48), reason: '$key width');
    expect(
      size.height,
      iosShort ? lessThan(44) : greaterThanOrEqualTo(44),
      reason: iosShort ? '$key: known iOS shortfall, handed off' : '$key',
    );
    expect(
      size.height,
      androidShort || iosShort ? lessThan(48) : greaterThanOrEqualTo(48),
      reason: androidShort || iosShort
          ? '$key: known Android shortfall, handed off'
          : '$key',
    );
  }

  FakeDao mealsDao() => FakeDao()
    ..seed(dayMeal(1, 0, 640))
    ..seed(dayMeal(2, 0, 380))
    ..seed(dayMeal(3, 1, 1850))
    ..seed(dayMeal(4, 2, 2010));

  for (final lang in const ['en', 'zh']) {
    testWidgets('$lang: the app shell (tab bar, + Log) on Today', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final settings = FakeSettings(apiKey: 'k')
        ..mealLogged = true
        ..appLanguage = lang;
      await tester.pumpWidget(
        CalorieTrackerApp(
          services: makeServices(settings: settings, dao: mealsDao()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addMealFab')), findsOneWidget);
      await expectGuidelines(tester);
      // 48x48 in the nav bar's 48-dp toolbar on Android (AppSpace).
      expectTapSize(tester, const Key('shareDayButton'));
      handle.dispose();
    });

    testWidgets('$lang: Today with meals', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(
        tester,
        lang,
        Scaffold(body: TodayScreen(dao: mealsDao())),
      );
      expect(find.text('Lunch'), findsWidgets, reason: 'meal cards drawn');
      await expectGuidelines(tester);
      expectTapSize(tester, const Key('shareDayButton'));
      handle.dispose();
    });

    // One food has Use, several have Review.
    for (final button in const ['usualChipUse', 'usualChipReview']) {
      testWidgets('$lang: Today with an offer of the usual numbers, $button',
          (tester) async {
        final handle = tester.ensureSemantics();
        final now = DateTime.now();
        String day(int ago) =>
            isoDate(DateTime(now.year, now.month, now.day - ago));
        final dao = FakeDao()
          ..seed(foodMeal(
            id: 2,
            date: day(2),
            source: MealSource.appManual,
            items: [
              foodItem('Oatmeal', 350, p: 12, c: 50, f: 14),
              foodItem('Latte', 190, p: 4, c: 24, f: 8),
            ],
          ))
          ..seed(foodMeal(id: 1, date: day(0), source: MealSource.appWatch, items: [
            foodItem('Oatmeal', 300, p: 10, c: 45, f: 8),
            if (button == 'usualChipReview')
              foodItem('Latte', 150, p: 3, c: 18, f: 6),
          ]));
        final usual = await makeUsualFoods(dao, clock: DateTime.now);
        await pumpScreen(tester, lang,
            Scaffold(body: TodayScreen(dao: dao, usual: usual)));
        expect(find.byKey(Key(button)), findsOneWidget);
        await expectGuidelines(tester);
        handle.dispose();
      });
    }

    testWidgets('$lang: the photo grid, with access to selected photos only',
        (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(
        tester,
        lang,
        AddPhotoScreen(
          services: makeServices(
            picker: FakePicker()
              ..photos = [
                IntakePhoto(bytesOf(1), 'a0', 'a0.jpg',
                    capturedAt: DateTime.now()),
              ],
            photoLibrary: FakePhotoLibrary()..fullAccess = false,
            openSystemSettings: () async {},
          ),
        ),
      );
      expect(find.byKey(const Key('addPhotosLimitedSettings')), findsOneWidget);
      await expectGuidelines(tester);
      handle.dispose();
    });

    testWidgets('$lang: History', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(
        tester,
        lang,
        Scaffold(body: HistoryScreen(dao: mealsDao(), days: 30)),
      );
      await expectGuidelines(tester);
      expectTapSize(tester, const Key('historySearchButton'));
      handle.dispose();
    });

    testWidgets('$lang: Search meals, with a word typed', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(
        tester,
        lang,
        Scaffold(body: HistoryScreen(dao: mealsDao())),
      );
      await tester.tap(find.byKey(const Key('historySearchButton')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('mealSearchField')), 'rice');
      await tester.pumpAndSettle();
      expect(find.text('Rice'), findsNWidgets(4), reason: 'meals listed');
      await expectGuidelines(tester);
      expectTapSize(tester, const Key('mealSearchClear'));
      handle.dispose();
    });

    testWidgets('$lang: Body', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(
        tester,
        lang,
        BodyScreen(dao: FakeDao(), clock: () => DateTime(2026, 8, 2)),
      );
      await expectGuidelines(tester);
      handle.dispose();
    });

    testWidgets('$lang: Body with weights and measurements', (tester) async {
      final handle = tester.ensureSemantics();
      final dao = FakeDao();
      for (final (date, kg) in const [
        // Older than 30 days: the chart has its range control.
        ('2026-05-04', 72.9),
        ('2026-07-26', 71.4),
        ('2026-07-29', 71.0),
        ('2026-08-01', 70.6),
      ]) {
        dao.weightsByDate[date] = WeightEntry(date, kg, source: 'manual');
      }
      dao.measurementsByDate['2026-08-01'] = const BodyMeasurements(
        '2026-08-01',
        waistCm: 82,
      );
      await pumpScreen(
        tester,
        lang,
        BodyScreen(dao: dao, clock: () => DateTime(2026, 8, 2)),
      );
      expect(find.byKey(const Key('bodyEmpty')), findsNothing);
      await expectGuidelines(tester);
      handle.dispose();
    });

    testWidgets('$lang: Recent background scans', (tester) async {
      final handle = tester.ensureSemantics();
      final t0 = DateTime.utc(2026, 10, 18, 3, 0);
      final runs = [
        BackgroundRunRecord(
          start: t0,
          platform: 'ios',
          stage: BackgroundRunStage.photo,
          enumerated: 3,
          offered: 2,
          analyzed: 1,
          saved: 1,
          stopReason: BackgroundStop.stoppedBySystem,
        ),
        BackgroundRunRecord(
          start: t0.subtract(const Duration(minutes: 30)),
          end: t0.subtract(const Duration(minutes: 29, seconds: 46)),
          platform: 'ios',
          stage: BackgroundRunStage.done,
          stopReason: BackgroundStop.budget,
          released: 2,
        ),
      ];
      await pumpScreen(
        tester,
        lang,
        DiagnosticsScreen(
          diagnostics: ProviderDiagnostics(
            settings: FakeSettings(),
            analyzer: FakeAnalyzer(),
            l10n: AppLocalizationsEn(),
            client: MockClient((_) async => http.Response('ok', 404)),
          ),
          loadBackgroundRuns: () async => runs,
        ),
      );
      expect(
        find.text(lookupAppLocalizations(Locale(lang)).diagBgRunsTitle),
        findsOneWidget,
      );
      await expectGuidelines(tester);
      handle.dispose();
    });

    testWidgets('$lang: Settings top level', (tester) async {
      final handle = tester.ensureSemantics();
      final now = DateTime.now();
      await pumpScreen(
        tester,
        lang,
        SettingsScreen(
          settings: FakeSettings(apiKey: 'k', watcherEnabled: true)
            ..provider = 'server'
            ..serverBackend = 'claude'
            ..calorieGoal = 1800,
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          lastBackgroundScan: () async =>
              now.subtract(const Duration(hours: 1)),
          backgroundRefreshEnabled: () async => true,
          openSystemSettings: () async {},
          nextSummaryAt: () async => now.add(const Duration(hours: 2)),
        ),
      );
      await expectGuidelines(tester);
      handle.dispose();
    });

    testWidgets('$lang: meal editor of a logged meal', (tester) async {
      final handle = tester.ensureSemantics();
      final dao = mealsDao();
      await pumpScreen(
        tester,
        lang,
        MealEditorScreen(
          dao: dao,
          meal: dao.meals.first,
          now: () => DateTime.now(),
        ),
      );
      await expectGuidelines(tester);
      handle.dispose();
    });

    for (final (name, analysis) in [
      ('applied', appliedBigMac()),
      ('suggested', suggestedBigMac()),
    ]) {
      testWidgets('$lang: restaurant source card, $name', (tester) async {
        final handle = tester.ensureSemantics();
        final dao = FakeDao()..seed(assistMeal(analysis));
        await pumpScreen(
          tester,
          lang,
          MealEditorScreen(
            dao: dao,
            meal: dao.meals.first,
            now: () => DateTime(2026, 7, 24, 19, 5),
            assist: FakeAssist(dao).controls(),
            settings: FakeSettings()
              ..restaurantAssist = 'auto'
              ..restaurantAssistConsentAt = DateTime(2026, 10, 24)
              ..restaurantAssistConsentRecipient = 'anthropic',
          ),
        );
        expect(find.byKey(const Key('assistSourceCard')), findsOneWidget);
        await expectGuidelines(tester);
        // A link on its own line, not in a sentence: the platform's
        // minimum tall (48 here, Android; 44 on iOS: assist_source_card_test).
        expectTapSize(tester, const Key('assistSourceLink'));
        handle.dispose();
      });
    }

    testWidgets('$lang: My usual foods, one row hidden', (tester) async {
      final handle = tester.ensureSemantics();
      DateTime now() => DateTime(2026, 11, 7, 12, 30);
      final dao = FakeDao();
      for (final (id, date) in [(10, '2026-11-03'), (11, '2026-11-05')]) {
        dao.seed(foodMeal(
          id: id,
          date: date,
          items: [foodItem('Oatmeal', 320, p: 10, c: 55, f: 6)],
        ));
      }
      for (final (id, date) in [(12, '2026-11-04'), (13, '2026-11-06')]) {
        dao.seed(foodMeal(
          id: id,
          date: date,
          items: [foodItem('Latte', 190)],
        ));
      }
      final usual = await makeUsualFoods(dao, clock: now);
      final listed = (await usual.frequentMeals()).more;
      await usual.hide(listed.firstWhere((m) => m.title.contains('Latte')));
      await pumpScreen(tester, lang, UsualFoodsScreen(usual: usual, now: now));
      expect(find.textContaining('Oatmeal'), findsWidgets);
      await expectGuidelines(tester);
      handle.dispose();
    });

    testWidgets('$lang: Settings > Profile', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(
        tester,
        lang,
        ProfileSettingsPage(settings: FakeSettings()..calorieGoal = 1800),
      );
      await expectGuidelines(tester);
      handle.dispose();
    });

    testWidgets('$lang: AI Provider', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(
        tester,
        lang,
        ProviderSettingsPage(
          settings: FakeSettings(apiKey: 'k')..provider = 'gemini',
          analyzer: FakeAnalyzer(),
        ),
      );
      await expectGuidelines(tester);
      handle.dispose();
    });

    testWidgets('$lang: AI Provider > API key', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(
        tester,
        lang,
        ApiKeyProviderPage(
          settings: FakeSettings(apiKey: 'k')..provider = 'gemini',
        ),
      );
      await expectGuidelines(tester);
      handle.dispose();
    });

    testWidgets('$lang: AI Provider > Your own server', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(
        tester,
        lang,
        SubscriptionProviderPage(
          settings: FakeSettings()
            ..provider = 'server'
            ..serverBackend = 'claude',
        ),
      );
      await expectGuidelines(tester);
      handle.dispose();
    });

    testWidgets('$lang: Photo coverage after a check', (tester) async {
      final handle = tester.ensureSemantics();
      final library = FakePhotoLibrary()
        ..assets = [
          FakeAsset('a1', 'IMG_1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
          FakeAsset('a2', 'IMG_2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
        ];
      final auditor = CoverageAuditor(
        library: library,
        dao: FakeDao(),
        hasher: (bytes) async => 'h${bytes.first}',
        clock: () => DateTime(2026, 7, 26, 12, 0),
      );
      await pumpScreen(
        tester,
        lang,
        CoverageScreen(
          auditor: auditor,
          processPhoto: (photo) async =>
              const PhotoOutcome(PhotoOutcomeKind.saved, 'ok'),
          requestPhotoPermission: () async => true,
          initialLookbackDays: 2,
          ensureConsent: (_) async => true,
          library: library,
          logManually: (photo) async => false,
        ),
      );
      await expectGuidelines(tester);
      await tester.tap(find.byKey(const Key('runCoverageCheck')));
      await tester.pumpAndSettle();
      expect(find.text('IMG_1.jpg'), findsOneWidget, reason: 'a photo row');
      await expectGuidelines(tester);
      handle.dispose();
    });
  }

  // Run 4 decision 1 (2026-12-13): Settings rows (GroupedRow) and the
  // large-title bar's toolbar, with its buttons, are Material's 48 dp tall
  // on Android and stay Apple's 44 pt on iOS. In the app's own theme a
  // one-line row is exactly that minimum.
  final platforms = TargetPlatformVariant(
    const {TargetPlatform.android, TargetPlatform.iOS},
  );
  testWidgets('Settings rows and the nav bar: 48 on Android, 44 on iOS', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final android = defaultTargetPlatform == TargetPlatform.android;
    final height = android ? 48.0 : 44.0;
    tester.view.physicalSize = const Size(390, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Future<void> pump(Widget home) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      );
      await tester.pumpAndSettle();
    }

    final now = DateTime.now();
    await pump(
      SettingsScreen(
        settings: FakeSettings(apiKey: 'k', watcherEnabled: true)
          ..provider = 'server'
          ..serverBackend = 'claude'
          ..calorieGoal = 1800,
        analyzer: FakeAnalyzer(),
        dao: FakeDao(),
        requestPhotoPermission: () async => true,
        lastBackgroundScan: () async => now.subtract(const Duration(hours: 1)),
        backgroundRefreshEnabled: () async => true,
        openSystemSettings: () async {},
        nextSummaryAt: () async => now.add(const Duration(hours: 2)),
      ),
    );
    final rows = [
      for (final row in find.byType(GroupedRow).evaluate())
        (row.renderObject! as RenderBox).size.height,
    ];
    expect(rows, isNotEmpty);
    expect(rows.reduce((a, b) => a < b ? a : b), height,
        reason: 'the shortest Settings row');
    expect(tester.getSize(find.byType(NavigationToolbar)).height, height);
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    if (android) {
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    }

    await pump(Scaffold(body: TodayScreen(dao: mealsDao())));
    final share = tester.getSize(find.byKey(const Key('shareDayButton')));
    expect(share.width, greaterThanOrEqualTo(48));
    expect(share.height, height, reason: 'the nav bar button');

    // Small bars (day detail, meal editor, leftover, coverage, ...) take
    // their height from the theme's AppBar toolbarHeight.
    await pump(Scaffold(
      appBar: AppBar(
        title: const Text('Small bar'),
        actions: [
          IconButton(
            key: const Key('smallBarAction'),
            icon: const Icon(Icons.delete_outline),
            onPressed: () {},
          ),
        ],
      ),
    ));
    expect(tester.getSize(find.byType(NavigationToolbar)).height, height,
        reason: 'a small bar');
    final action = tester.getSize(find.byKey(const Key('smallBarAction')));
    expect(action.height, height, reason: 'a small bar action');
    expect(action.width, greaterThanOrEqualTo(48));
    handle.dispose();
  }, variant: platforms);
}

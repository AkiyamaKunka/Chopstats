// The leftover deduction FLOW (user feature 2026-08-04): pick the meal,
// pick the photo, confirm — and the exact incident that motivated the
// feature (the watcher already logged the leftover photo as a new meal)
// must repair itself in the same confirmation.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/app_channel.dart';
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analysis_keep_alive.dart';
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart'
    show OpenAiAnalyzer;
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/services/photo/system_photo_picker.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/meal_edit_logic.dart' show MealDraft;
import 'package:calorie_tracker/ui/meal_in_use.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart' show openAddFlow;
import 'package:calorie_tracker/ui/screens/leftover_flow.dart';
import 'package:calorie_tracker/ui/services.dart'
    show RecentAsset, UiServices;
import 'package:calorie_tracker/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph, SemanticsAction;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_theme_harness.dart';
import 'add_flow_system_picker_test.dart' show FakeSystemPicker;
import 'fakes.dart';

final _photoBytes = Uint8List.fromList([9, 9, 9, 9]);
final _photoMd5 = originalBytesMd5(_photoBytes);

/// Gemini's answer once the free tier's daily requests are used up.
const _dailyQuotaBody =
    '{"error": {"code": 429, "status": "RESOURCE_EXHAUSTED", "message": '
    '"Quota exceeded for quota metric generate_content_free_tier_requests '
    'limit GenerateRequestsPerDayPerProjectPerModel-FreeTier"}}';

class _MemoryKeys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// The screen's settings, with the quota pause read from [store]: the
/// AppSettings the analyzer arms it on, as the app's own adapter does.
class _PauseFromStore extends FakeSettings {
  _PauseFromStore(this.store);
  final AppSettings store;

  @override
  bool get isQuotaPaused => store.isQuotaPaused;
}

/// A photo the library cannot hand over (too large, or removed meanwhile).
class _UnreadablePicker extends FakePicker {
  @override
  Future<IntakePhoto?> loadOriginal(RecentAsset asset) async {
    loadedOriginals.add(asset.id);
    return null;
  }
}

/// A photo whose original is in iCloud, and does not arrive.
class _StalledPicker extends FakePicker {
  @override
  Future<IntakePhoto?> loadOriginal(RecentAsset asset) {
    loadedOriginals.add(asset.id);
    return Completer<IntakePhoto?>().future;
  }
}

/// A grid source that counts listings: in production the listing itself
/// asks for library access (di.dart _ShareIntakePicker.recentAssets).
class _ListingPicker extends FakePicker {
  int listings = 0;
  bool breaks = false;
  @override
  Future<List<RecentAsset>> recentAssets({int limit = 30}) async {
    listings++;
    if (breaks) throw StateError('PHPhotosErrorDomain');
    return super.recentAssets(limit: limit);
  }
}

/// A database whose reads or writes throw (a row an old import stored
/// untyped makes every read of its range throw; disk errors do the same).
class _FailingDao extends FakeDao {
  /// How many meal reads throw before reads work again.
  int failReads = 0;
  int reads = 0;
  bool failDelete = false;

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) async {
    reads++;
    if (failReads > 0) {
      failReads--;
      throw StateError('database is locked');
    }
    return super.mealsBetween(startDate, endDate);
  }

  @override
  Future<void> deleteMeal(int mealId) async {
    if (failDelete) throw StateError('disk I/O error');
    return super.deleteMeal(mealId);
  }
}

/// A near-copy store whose link cannot be read (a database error).
class _NearLinkFailsDao extends FakeDao {
  int linkReads = 0;

  @override
  Future<String?> nearCopyOriginalOf(String imageHash) async {
    linkReads++;
    throw StateError('database is locked');
  }
}

/// A photo another run takes straight back each time the flow lets it go:
/// its 'processing' row is still there after every unstamped release.
class _RetakenDao extends FakeDao {
  int releases = 0;

  @override
  Future<void> releasePhotoHash(String imageHash, {String? ownerStamp}) async {
    if (ownerStamp != null) {
      return super.releasePhotoHash(imageHash, ownerStamp: ownerStamp);
    }
    releases++;
  }
}

/// The model call held open until [gate] completes: the estimate in
/// flight, the analyzing overlay up.
class _HeldAnalyzer extends FakeAnalyzer {
  final gate = Completer<Map<String, dynamic>?>();
  int calls = 0;

  @override
  Future<Map<String, dynamic>?> leftoverIntent(
      Uint8List originalBytes, String originalCompact) {
    calls++;
    lastLeftoverCompact = originalCompact;
    return gate.future;
  }
}

String _today() {
  final n = DateTime.now();
  return '${n.year.toString().padLeft(4, '0')}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
}

Meal _meal(int id, String time, num kcal,
        {String hash = '', String desc = 'Cafeteria tray'}) =>
    Meal(
      id: id,
      date: _today(),
      time: time,
      timestamp: '${_today()}T$time:00',
      source: 'app_watch',
      imageHash: hash,
      analysis: {
        'is_food': true,
        'meal_description': desc,
        'total_calories': kcal,
        'total_protein_g': 40,
        'total_carbs_g': 90,
        'total_fat_g': 40,
        'food_items': [
          {'name': 'Rice (~200 g)', 'estimated_calories': 300},
          {'name': 'Pork (~150 g)', 'estimated_calories': kcal - 300},
        ],
      },
    );

void main() {
  setUpAll(loadIphoneFonts);

  late FakeDao dao;
  late FakeAnalyzer analyzer;
  late FakePicker picker;

  setUp(() {
    dao = FakeDao();
    analyzer = FakeAnalyzer()
      ..nextLeftover = {
        'same_meal': true,
        'confidence': 0.9,
        'leftover_fraction': 0.4,
        'items': [
          {'name': 'Rice (~200 g)', 'left_fraction': 1.0},
          {'name': 'Pork (~150 g)', 'left_fraction': 0.0},
        ],
        'note': 'rice untouched',
      };
    picker = FakePicker()
      ..photos = [IntakePhoto(_photoBytes, 'lp1', 'IMG_L.jpg')];
  });

  Future<void> pump(WidgetTester tester,
      {UiServices? services, Locale? locale}) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates:
            locale == null ? null : AppLocalizations.localizationsDelegates,
        supportedLocales: locale == null
            ? const [Locale('en', 'US')]
            : AppLocalizations.supportedLocales,
        home: LeftoverScreen(
            services: services ??
                makeServices(dao: dao, analyzer: analyzer, picker: picker))));
    await tester.pumpAndSettle();
  }

  Future<void> runToConfirm(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('leftoverMeal-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
    await tester.pumpAndSettle();
  }

  // Review 1.7.0 (high): the photo step was a fixed Column (the chosen
  // meal, the heading, then an Expanded grid). At accessibility text sizes
  // the first two took all the height, the grid got none and no photo cell
  // was built, so the flow could not be finished.
  for (final (size, scale) in const [
    (Size(320, 568), 53 / 17), // AX5 on an SE (1st gen)
    (Size(375, 667), 2.35), // AX3 on an SE
  ]) {
    testWidgets(
        'at ${scale.toStringAsFixed(2)}x on ${size.width.toInt()} pt the '
        'photo step scrolls to its photos and one can be picked',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      dao.put(_meal(1, '12:30', 900));
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: LeftoverScreen(
            services:
                makeServices(dao: dao, analyzer: analyzer, picker: picker)),
      ));
      await tester.pumpAndSettle();
      final meal = find.byKey(const Key('leftoverMeal-1'));
      await tester.scrollUntilVisible(meal, 120,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(); // the row is where the scroll put it
      await tester.tap(meal);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final photo = find.byKey(const Key('leftoverPhoto-lp1'));
      await tester.scrollUntilVisible(photo, 120,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(photo);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(analyzer.lastLeftoverCompact, isNotNull,
          reason: 'the picked photo went on to the leftover check');
    });
  }

  // The chosen meal's row says the meal's own description, of any length,
  // beside its calories and Change. With no limit it grew to 17 lines on an
  // SE at iOS's largest standard text size: the grid below got no height, no
  // photo was built and the flow could not be finished.
  group('a long meal name leaves the photos their room', () {
    const names = {
      'en': 'Takeout order (Meituan): braised chicken rice with potatoes and '
          'green peppers, a fried egg, soy milk without sugar, a cold '
          'cucumber salad and half a bowl of seaweed soup',
      'zh': '外卖（美团）：黄焖鸡米饭配土豆和青椒，加一个煎蛋，一杯无糖豆浆，一份凉拌黄瓜，'
          '还有半碗紫菜蛋花汤，另外和同事分着吃了一份炸鸡块，配了一小碟番茄酱',
    };
    for (final lang in names.keys) {
      for (final (size, scale) in const [
        (Size(375, 667), 1.0),
        (Size(375, 667), 23 / 17), // an SE, iOS's largest standard size
        (Size(360, 800), 1.5), // the largest before the step scrolls
        (Size(320, 568), 1.5),
      ]) {
        testWidgets('$lang, ${size.width.toInt()} x ${size.height.toInt()} at '
            '${scale.toStringAsFixed(2)}x', (tester) async {
          dao.put(_meal(1, '12:30', 900, desc: names[lang]!));
          await pumpApp(
              tester,
              LeftoverScreen(
                  services: makeServices(
                      dao: dao, analyzer: analyzer, picker: picker)),
              size: size,
              locale: Locale(lang),
              scale: scale);
          final meal = find.byKey(const Key('leftoverMeal-1'));
          await tester.scrollUntilVisible(meal, 120,
              scrollable: find.byType(Scrollable).first);
          await tester.pump(); // the row is where the scroll put it
          await tester.tap(meal);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final photo = find.byKey(const Key('leftoverPhoto-lp1'));
          expect(tester.getRect(photo).bottom, lessThanOrEqualTo(size.height),
              reason: 'the first photo shows whole, without scrolling');
          await tester.tap(photo);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(analyzer.lastLeftoverCompact, isNotNull,
              reason: 'the picked photo went on to the leftover check');
          // The test font is wider than a phone's: on 320 pt the words
          // above the photos alone take more lines than the screen has.
        }, skip: !haveIphoneFonts && size.width < 360);
      }
    }
  });

  for (final width in const [320.0, 390.0]) {
    for (final lang in const ['en', 'zh']) {
      testWidgets(
          '$lang: at the largest text size on ${width.toInt()} pt the meals to '
          'choose from are named in full, with their calories',
          (tester) async {
        final desc = lang == 'zh'
            ? '食堂午餐：红烧肉、清炒时蔬、米饭和一碗紫菜蛋花汤'
            : 'Cafeteria tray with braised pork, stir-fried greens and rice';
        dao
          ..put(_meal(1, '12:42 PM', 1420, desc: desc))
          ..put(_meal(2, '06:10 PM', 420, desc: 'Ramen'));
        // Tall enough to lay every row out.
        await pumpApp(
            tester,
            LeftoverScreen(
                services: makeServices(
                    dao: dao, analyzer: analyzer, picker: picker)),
            size: Size(width, 6000),
            locale: Locale(lang),
            scale: 53 / 17);
        expect(tester.takeException(), isNull);
        for (final id in const [1, 2]) {
          final row = find.byKey(Key('leftoverMeal-$id'));
          final texts = tester.renderObjectList<RenderParagraph>(
              find.descendant(of: row, matching: find.byType(RichText)));
          expect(texts, hasLength(2));
          for (final p in texts) {
            expect(p.didExceedMaxLines, isFalse,
                reason: '"${p.text.toPlainText()}" is cut');
          }
        }
      });
    }
  }

  testWidgets('deducts the uneaten rice and marks the photo ledger',
      (tester) async {
    dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
    await pump(tester);
    await runToConfirm(tester);
    // eaten = pork 665 only → total 665 of 965.
    expect(find.byKey(const Key('leftoverResultLine')), findsOneWidget);
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pumpAndSettle();
    final updated = dao.meals.singleWhere((m) => m.id == 1);
    expect(updated.analysis['total_calories'], 665);
    expect(updated.analysis['leftover']['original']['total_calories'], 965);
    expect(dao.ledger[_photoMd5], IngestionStatus.skipped,
        reason: 'the watcher must never log the leftover photo as food');
  });

  testWidgets('onDeducted: told the meal once it is cut, and nothing when '
      'the user answers Cancel', (tester) async {
    dao.put(_meal(1, '13:34', 965));
    dao.put(_meal(7, '12:00', 700, desc: 'Noodles'));
    final told = <(int, num)>[];
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator, home: const Scaffold(body: Text('Today'))));
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => LeftoverScreen(
            services:
                makeServices(dao: dao, analyzer: analyzer, picker: picker),
            onDeducted: (id) =>
                told.add((id, dao.byId(id).analysis['total_calories'] as num)))));
    await tester.pumpAndSettle();
    await runToConfirm(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(told, isEmpty);
    expect(find.byType(LeftoverScreen), findsOneWidget);

    await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pumpAndSettle();
    expect(told, [(1, 665)]);
    expect(find.text('Today'), findsOneWidget, reason: 'the screen is closed');
  });

  // An unsure automatic leftover verdict leaves the photo 'failed' and
  // tells the user to use Leftovers (B4). Doing so must settle the row,
  // or Photo Coverage keeps listing it as failed and Retry all sends it
  // to the AI again (run-7 review ai-2).
  testWidgets('a photo left failed by an unsure leftover verdict is '
      'settled by the deduction', (tester) async {
    dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
    dao.ledger[_photoMd5] = IngestionStatus.failed;
    await pump(tester);
    await runToConfirm(tester);
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pumpAndSettle();
    expect(dao.meals.single.analysis['total_calories'], 665);
    expect(dao.ledger[_photoMd5], IngestionStatus.skipped);
  });

  // Another run (the scan, a background run, or one iOS ended mid-
  // analysis) holds the photo 'processing' at Save. Left alone, a meal that
  // run then logged from the photo was counted beside the deduction (h1212
  // race-1), and an orphaned row held Leftovers back until it went stale.
  // The deduction takes the photo: the cut and its 'skipped' row land in
  // one write, and that run's own settling write no longer holds.
  testWidgets('a photo another run is analyzing is taken by the deduction: '
      'deducted and settled in one write', (tester) async {
    dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
    dao.ledger[_photoMd5] = IngestionStatus.processing;
    dao.stamps[_photoMd5] = 'the-scan';
    await pump(tester);
    await runToConfirm(tester);
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pumpAndSettle();
    expect(dao.byId(1).analysis['total_calories'], 665);
    expect(dao.updates, hasLength(1));
    expect(dao.ledger[_photoMd5], IngestionStatus.skipped);
    expect(dao.stamps, isEmpty, reason: 'no reservation is left held');
    await expectLater(
        dao.saveMeal(_meal(0, '13:44', 300, hash: _photoMd5, desc: 'Rice'),
            markStatus: IngestionStatus.saved, ownerStamp: 'the-scan'),
        throwsA(isA<ReservationLost>()),
        reason: "the other run's meal can no longer land");
    expect(dao.meals, hasLength(1));
  });

  // The photo is let go and another run takes it straight back, every
  // time: nothing is deducted under a row the flow does not hold, and the
  // user is told to try again, in the app language.
  for (final (locale, l) in [
    (null, AppLocalizationsEn() as AppLocalizations),
    (const Locale('zh'), AppLocalizationsZh() as AppLocalizations),
  ]) {
    testWidgets(
        'a photo another run takes back each time: nothing deducted, and '
        'said (${locale?.languageCode ?? 'en'})', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final retaken = _RetakenDao()
        ..put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      retaken.ledger[_photoMd5] = IngestionStatus.processing;
      retaken.stamps[_photoMd5] = 'the-scan';
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates:
              locale == null ? null : AppLocalizations.localizationsDelegates,
          supportedLocales: locale == null
              ? const [Locale('en', 'US')]
              : AppLocalizations.supportedLocales,
          home: LeftoverScreen(
              services: makeServices(
                  dao: retaken, analyzer: analyzer, picker: picker))));
      await tester.pumpAndSettle();
      await runToConfirm(tester);
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(retaken.releases, 2, reason: 'let go twice, then given up');
      expect(retaken.byId(1).analysis['total_calories'], 965);
      expect(retaken.updates, isEmpty);
      expect(retaken.ledger[_photoMd5], IngestionStatus.processing);
      expect(retaken.stamps[_photoMd5], 'the-scan');
      expect(find.text(l.leftoverSaveFailed), findsOneWidget);
      expect(find.text(l.leftoverApplied), findsNothing);
    });
  }

  // The L3 rule (format.dart displayTotalCalories): the confirm's numbers
  // print as every other total does, '1,300' (h1212 notif-5's twin).
  for (final (locale, line) in [
    (null, 'deducting 1,200 kcal, this meal is now 1,300 kcal.'),
    (const Locale('zh'), '扣除 1,200 千卡，这餐现在 1,300 千卡。'),
  ]) {
    testWidgets(
        'the confirm says a deduction over a thousand kcal with separators '
        '(${locale?.languageCode ?? 'en'})', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      dao.put(Meal(
        id: 1,
        date: _today(),
        time: '13:34',
        timestamp: '${_today()}T13:34:00',
        source: 'app_watch',
        imageHash: 'orig-hash',
        analysis: {
          'is_food': true,
          'meal_description': 'Party platter',
          'total_calories': 2500,
          'total_protein_g': 90,
          'total_carbs_g': 250,
          'total_fat_g': 110,
          'food_items': [
            {'name': 'Rice (~200 g)', 'estimated_calories': 1200},
            {'name': 'Pork (~150 g)', 'estimated_calories': 1300},
          ],
        },
      ));
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates:
              locale == null ? null : AppLocalizations.localizationsDelegates,
          supportedLocales: locale == null
              ? const [Locale('en', 'US')]
              : AppLocalizations.supportedLocales,
          home: LeftoverScreen(
              services:
                  makeServices(dao: dao, analyzer: analyzer, picker: picker))));
      await tester.pumpAndSettle();
      await runToConfirm(tester);
      expect(find.textContaining(line), findsOneWidget);
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(dao.byId(1).analysis['total_calories'], 1300);
    });
  }

  // Back stays live under the analyzing overlay. An estimate that lands
  // while the screen is still mounted for its exit transition used to put
  // its confirm over Today, where Save did nothing once the screen was
  // gone (h1212 race-2's twin): the popped screen is left, as a disposed
  // one is.
  for (final sameMeal in [true, false]) {
    testWidgets(
        'an estimate landing during the exit transition opens no dialog '
        'over Today (${sameMeal ? 'the same meal' : 'not the same meal'})',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final held = _HeldAnalyzer();
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('Today'))));
      navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => LeftoverScreen(
              services:
                  makeServices(dao: dao, analyzer: held, picker: picker))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
      await tester.pump();
      expect(held.calls, 1);
      await tester.tap(find.byType(BackButton));
      await tester.pump(); // the exit transition starts
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(LeftoverScreen), findsOneWidget,
          reason: 'premise: still mounted for the transition');

      held.gate.complete({...analyzer.nextLeftover!, 'same_meal': sameMeal});
      await tester.pumpAndSettle();

      expect(find.text('Today'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(dao.updates, isEmpty);
      expect(dao.byId(1).analysis['total_calories'], 965);
    });
  }

  // A busy service is asked again after a wait. Back leaves the screen, and
  // Today shows no sign of an estimate that goes on: the photo went out
  // twice more, for no one.
  testWidgets('Back while it waits for a busy service: the photo is not sent '
      'again', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = await AppSettings.load(
        prefs: await SharedPreferences.getInstance(), keyStore: _MemoryKeys());
    await store.setGeminiApiKey('test-key');
    var sent = 0;
    final waits = <Completer<void>>[];
    final gemini = GeminiAnalyzer(store,
        client: MockClient((_) async {
          sent++;
          return http.Response(
              '{"error":{"code":503,"message":"The model is overloaded.",'
              '"status":"UNAVAILABLE"}}',
              503);
        }),
        sleep: (_) {
          waits.add(Completer<void>());
          return waits.last.future;
        },
        normalizer: (b) async => b);
    dao.put(_meal(1, '13:34', 965));
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('Today'))));
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => LeftoverScreen(
            services: UiServices(
                dao: dao,
                analyzer: gemini,
                executor: FakeExecutor(),
                settings: _PauseFromStore(store),
                picker: picker,
                requestPhotoPermission: () async => true))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leftoverMeal-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(sent, 1);
    expect(waits, hasLength(1), reason: 'premise: it waits to ask again');

    // Still on the screen: asked again, and it waits once more.
    waits.last.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(sent, 2);
    expect(waits, hasLength(2));

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    waits.last.complete();
    await tester.pumpAndSettle();
    expect(find.text('Today'), findsOneWidget);
    expect(sent, 2, reason: 'nothing for a screen the user has left');
    expect(find.byType(SnackBar), findsNothing);
  });

  // The photo is hashed once the answer is here: md5 of up to 25 MB, which
  // held the UI isolate for several frames.
  group('the photo is hashed off the UI isolate', () {
    test('on a worker isolate, unless a test passes its own', () async {
      final services = UiServices(
          dao: dao,
          analyzer: analyzer,
          executor: FakeExecutor(),
          settings: FakeSettings(),
          picker: picker,
          requestPhotoPermission: () async => true);
      final photo = Uint8List(1 << 20);
      var turned = false;
      Timer.run(() => turned = true);
      expect(await services.hashPhoto(photo), originalBytesMd5(photo));
      expect(turned, isTrue,
          reason: 'the event loop runs while the photo is hashed');
    });

    /// Leftovers over Today, up to the photo's hash, which waits for
    /// [hash]; the estimate has answered.
    Future<void> toHash(WidgetTester tester, Completer<String> hash) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('Today'))));
      navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => LeftoverScreen(
              services: makeServices(
                  dao: dao,
                  analyzer: analyzer,
                  picker: picker,
                  hashPhoto: (_) => hash.future))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(analyzer.lastLeftoverCompact, isNotNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget,
          reason: 'still at work');
    }

    testWidgets('the confirm opens once the hash is here, and the photo is '
        'ledgered under it', (tester) async {
      final hash = Completer<String>();
      await toHash(tester, hash);
      hash.complete(_photoMd5);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(dao.byId(1).analysis['total_calories'], 665);
      expect(dao.ledger[_photoMd5], IngestionStatus.skipped);
    });

    // A phone low on memory: the answer is in by then, and trying again
    // would send the photo to the AI a second time.
    testWidgets('no worker isolate can start: the estimate is kept, and the '
        'photo ledgered as ever', (tester) async {
      final hash = Completer<String>();
      await toHash(tester, hash);
      hash.completeError(StateError('Unable to spawn isolate'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(dao.byId(1).analysis['total_calories'], 665);
      expect(dao.ledger[_photoMd5], IngestionStatus.skipped);
    });

    for (final sameMeal in [true, false]) {
      testWidgets(
          'Back meanwhile: no dialog opens over Today '
          '(${sameMeal ? 'the same meal' : 'not the same meal'})',
          (tester) async {
        analyzer.nextLeftover = {
          ...analyzer.nextLeftover!,
          'same_meal': sameMeal,
        };
        final hash = Completer<String>();
        await toHash(tester, hash);
        await tester.tap(find.byType(BackButton));
        await tester.pump(); // the exit transition starts
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.byType(LeftoverScreen), findsOneWidget,
            reason: 'premise: still mounted for the transition');

        hash.complete(_photoMd5);
        await tester.pumpAndSettle();

        expect(find.text('Today'), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(dao.updates, isEmpty);
        expect(dao.ledger, isNot(contains(_photoMd5)));
      });
    }
  });

  // The same exit, later: Back while the confirmed deduction is written.
  // The write's own pop(true) ran on the popped screen and took the route
  // below it, Today: an empty navigator, a black screen (h1213 r3life-1).
  // The deduction lands; the popped screen says and pops nothing, as a
  // disposed one does.
  testWidgets('Back while the deduction is written: Today stays, the '
      'deduction lands', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator, home: const Scaffold(body: Text('Today'))));
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => LeftoverScreen(
            services:
                makeServices(dao: dao, analyzer: analyzer, picker: picker))));
    await tester.pumpAndSettle();
    await runToConfirm(tester);
    final gate = Completer<void>();
    dao.beforeCompareAndSet = (_) => gate.future;
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300)); // dialog gone
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(LeftoverScreen), findsOneWidget,
        reason: 'premise: still mounted for its exit transition');

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.byType(LeftoverScreen), findsNothing);
    expect(find.text('Today'), findsOneWidget,
        reason: 'the flow popped only itself');
    expect(dao.byId(1).analysis['total_calories'], 665);
    expect(dao.ledger[_photoMd5], IngestionStatus.skipped);
  });

  // h4-flows2: that Back completes the push at once, so openAddFlow's
  // onChanged reloaded Today then, before the deduction landed, and nothing
  // reloaded it after: Today showed the meal uncut until its next reload.
  // The deduction that lands after the flow was left now calls onChanged
  // once more; still nothing is shown over Today.
  testWidgets('Back while the deduction is written: Today reloads once it '
      'lands', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
    final reloads = <Object?>[];
    final services =
        makeServices(dao: dao, analyzer: analyzer, picker: picker);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const Key('openAdd'),
              onPressed: () => openAddFlow(context, services,
                  onChanged: () async =>
                      reloads.add(dao.byId(1).analysis['total_calories'])),
              child: const Text('Today'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('openAdd')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addLeftover')));
    await tester.pumpAndSettle();
    await runToConfirm(tester);
    final gate = Completer<void>();
    dao.beforeCompareAndSet = (_) => gate.future;
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300)); // dialog gone
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(reloads, [965],
        reason: 'premise: Today reloaded at Back, before the deduction');

    gate.complete();
    await tester.pumpAndSettle();
    expect(dao.byId(1).analysis['total_calories'], 665);
    expect(reloads, [965, 665],
        reason: 'Today reloads once the deduction has landed');
    expect(find.byType(LeftoverScreen), findsNothing);
    expect(find.byType(SnackBar), findsNothing,
        reason: 'nothing is said over Today');
    expect(find.text('Today'), findsOneWidget);
  });

  // h4-tail: the same Back, with a deduction that then does NOT land (the
  // meal was deleted meanwhile, or kept changing). The popped screen still
  // said leftoverFailed / leftoverConflict over Today: _snack checked only
  // mounted. Nothing is shown over the screen the user went back to.
  for (final conflict in [false, true]) {
    testWidgets(
        'Back while a deduction that then '
        '${conflict ? 'conflicts' : 'fails'} is written: nothing is said '
        'over Today', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('Today'))));
      navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => LeftoverScreen(
              services: makeServices(
                  dao: dao, analyzer: analyzer, picker: picker))));
      await tester.pumpAndSettle();
      await runToConfirm(tester);
      final gate = Completer<void>();
      dao.beforeCompareAndSet = (id) async {
        await gate.future;
        if (!conflict) return dao.deleteMeal(id);
        final snap = (await dao.mealSnapshot(id))!;
        await dao.applyAssist(id,
            expectedRaw: snap.rawAnalysis,
            analysis: {...snap.meal.analysis, 'rewrites': dao.compareMisses});
      };
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // dialog gone
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(LeftoverScreen), findsOneWidget,
          reason: 'premise: still mounted for its exit transition');

      gate.complete();
      await tester.pumpAndSettle();

      final l = AppLocalizationsEn();
      expect(dao.compareMisses, conflict ? 2 : 1,
          reason: 'premise: the deduction did not land');
      expect(find.byType(LeftoverScreen), findsNothing);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text(conflict ? l.leftoverConflict : l.leftoverFailed),
          findsNothing);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'nothing is said over Today');
    });
  }

  // The deduction and the photo's 'skipped' row are one write, under the
  // flow's own reservation: a deduction that cannot land (the meal kept
  // changing) puts the photo's row back as it was. An unsure automatic
  // verdict's 'failed' row stays 'failed', so Photo Coverage still offers
  // it; a photo the ledger never saw is free again.
  testWidgets("a deduction that cannot land gives the photo's row back as it "
      'was', (tester) async {
    dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
    dao.ledger[_photoMd5] = IngestionStatus.failed;
    await pump(tester);
    await runToConfirm(tester);
    dao.beforeCompareAndSet = (id) async {
      final snap = (await dao.mealSnapshot(id))!;
      await dao.applyAssist(id,
          expectedRaw: snap.rawAnalysis,
          analysis: {...snap.meal.analysis, 'rewrites': dao.compareMisses});
    };
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pumpAndSettle();
    expect(dao.compareMisses, 2);
    expect(dao.byId(1).analysis['total_calories'], 965);
    expect(dao.ledger[_photoMd5], IngestionStatus.failed);
    expect(dao.stamps, isEmpty, reason: 'no reservation is left held');
  });

  // A meal of its own logged from the photo while the confirm was open
  // (the scan's answer landing): Save shows the confirm again, now naming
  // that meal, instead of deducting beside it or rewriting its row.
  testWidgets('a meal logged from the photo while the confirm is open is '
      'named in a second confirm, then removed with the deduction',
      (tester) async {
    dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
    await pump(tester);
    await runToConfirm(tester);
    expect(find.byKey(const Key('leftoverDupLine')), findsNothing);
    dao.put(_meal(2, '13:44', 300, hash: _photoMd5, desc: 'Rice'));
    dao.ledger[_photoMd5] = IngestionStatus.saved;
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('leftoverDupLine')), findsOneWidget);
    expect(dao.updates, isEmpty, reason: 'nothing written before it');
    expect(dao.ledger[_photoMd5], IngestionStatus.saved);
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pumpAndSettle();
    expect(dao.meals.where((m) => m.id == 2), isEmpty);
    expect(dao.byId(1).analysis['total_calories'], 665);
  });

  // The photo picker was a grid of unlabeled 'image's to VoiceOver/
  // TalkBack — the leftover flow could not be finished without sight
  // (a11y find 2026-10-08).
  testWidgets('screen reader: each photo cell names its position and shot '
      'time, and that node is the one a double-tap picks', (tester) async {
    final handle = tester.ensureSemantics();
    dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
    await pump(tester);
    await tester.tap(find.byKey(const Key('leftoverMeal-1')));
    await tester.pumpAndSettle();

    // FakePicker dates an undated photo 2026-07-31 00:00.
    final cell = find.semantics.byLabel('Photo 1 of 1, Friday, Jul 31 12:00 AM');
    expect(cell, findsOne);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

    tester.semantics.tap(cell);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('leftoverResultLine')), findsOneWidget,
        reason: 'the labeled node carries the tap');
    handle.dispose();
  });

  // The meal-picker rows were bare InkWells: VoiceOver read each as text
  // with a tap action, never as a button (the A11 class), and with a single
  // meal the section header was read as part of the row (review 1.7.1).
  // h1212 r2reports-1: a meal already cut is re-based on its original,
  // and the line said "deducting 150 kcal, this meal is now 815 kcal"
  // under the chosen row's ~665 kcal: the meal went UP by 150. It now
  // says the change to the meal as that row showed it.
  group('a meal already cut once: the line agrees with its row', () {
    /// Meal 1 as the first leftovers photo left it: [first] applied to
    /// the 965 kcal tray.
    Meal cutMeal(Map<String, dynamic> first) => Meal(
          id: 1,
          date: _today(),
          time: '12:30',
          timestamp: '${_today()}T12:30:00',
          source: 'app_watch',
          imageHash: 'orig-hash',
          analysis: applyLeftover(_meal(1, '12:30', 965).analysis, first,
                  leftoverPhotoMd5: 'first-photo', appliedAtIso: 't1')!
              .adjusted,
        );

    Map<String, dynamic> reply(double riceLeft, double porkLeft) => {
          'same_meal': true,
          'confidence': 0.9,
          'items': [
            {'name': 'Rice (~200 g)', 'left_fraction': riceLeft},
            {'name': 'Pork (~150 g)', 'left_fraction': porkLeft},
          ],
        };

    String text(WidgetTester tester, Finder f) {
      final w = tester.widget<Text>(f);
      return w.data ?? w.textSpan!.toPlainText();
    }

    Future<(String row, String line)> confirmFor(WidgetTester tester,
        {required Map<String, dynamic> first,
        required Map<String, dynamic> second,
        Locale? locale}) async {
      dao.put(cutMeal(first));
      analyzer.nextLeftover = second;
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: LeftoverScreen(
              services: makeServices(
                  dao: dao, analyzer: analyzer, picker: picker))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
      final row = text(
          tester,
          find
              .descendant(
                  of: find.byKey(const Key('leftoverChosenMeal')),
                  matching: find.textContaining(RegExp(r'kcal|千卡')))
              .first);
      await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
      await tester.pumpAndSettle();
      return (row, text(tester, find.byKey(const Key('leftoverResultLine'))));
    }

    Future<num> save(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      return dao.byId(1).analysis['total_calories'] as num;
    }

    testWidgets('more eaten since: the meal goes from the row\'s total up',
        (tester) async {
      final (row, line) = await confirmFor(tester,
          first: reply(1.0, 0.0), second: reply(0.5, 0.0));
      expect(row, contains('665'));
      expect(line, 'Eaten ~84% — this meal goes from 665 to 815 kcal.');
      expect(await save(tester), 815);
    });

    testWidgets('the same remains again: no change', (tester) async {
      final (row, line) = await confirmFor(tester,
          first: {'leftover_fraction': 0.5},
          second: {'leftover_fraction': 0.5, 'same_meal': true});
      expect(row, contains('483'));
      expect(line, 'Eaten ~50% — no change, this meal stays at 483 kcal.');
      expect(await save(tester), 483);
    });

    testWidgets('less left than the first photo said: the further cut '
        'from the row\'s total', (tester) async {
      final (row, line) = await confirmFor(tester,
          first: {'leftover_fraction': 0.1},
          second: {'leftover_fraction': 0.5, 'same_meal': true});
      expect(row, contains('869'));
      expect(line, 'Eaten ~50% — deducting 386 kcal, this meal is now 483 '
          'kcal.');
      expect(await save(tester), 483);
    });

    // h1212 r2leftovers-5: a rename in Edit meal kept the total, so the
    // screen re-based on the snapshot from before it: the prompt named
    // the old food and Save put the old name back.
    testWidgets('a row renamed in Edit meal since: the prompt and Save keep '
        "the user's name, with the original's numbers", (tester) async {
      final cut = cutMeal(reply(1.0, 0.0));
      final draft = MealDraft.fromMeal(cut)
        ..items[1].name = 'Braised pork (~150 g)';
      dao.put(Meal(
          id: 1,
          date: cut.date,
          time: cut.time,
          timestamp: cut.timestamp,
          source: cut.source,
          imageHash: cut.imageHash,
          analysis: draft.toAnalysis()));
      analyzer.nextLeftover = {
        'same_meal': true,
        'confidence': 0.9,
        'items': [
          {'name': 'Rice (~200 g)', 'left_fraction': 0.5},
          {'name': 'Braised pork (~150 g)', 'left_fraction': 0.0},
        ],
      };
      await pump(tester);
      await runToConfirm(tester);
      final told = jsonDecode(analyzer.lastLeftoverCompact!) as Map;
      expect(told['total_calories'], 965);
      expect((told['food_items'] as List).map((r) => r['name']),
          ['Rice (~200 g)', 'Braised pork (~150 g)']);
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      final after = dao.byId(1).analysis;
      expect(after['total_calories'], 815);
      expect((after['food_items'] as List).map((r) => r['name']),
          ['Rice (~200 g)', 'Braised pork (~150 g)']);
    });

    testWidgets('zh: the same lines in Chinese', (tester) async {
      final (_, up) = await confirmFor(tester,
          first: reply(1.0, 0.0),
          second: reply(0.5, 0.0),
          locale: const Locale('zh'));
      expect(up, '吃了约 84% — 这餐从 665 千卡改为 815 千卡。');
      expect(AppLocalizationsZh().leftoverResultLineSame('50', '483'),
          '吃了约 50% — 没有变化，这餐仍是 483 千卡。');
    });

    // h1212 r2reports-1 review: the line said "goes from 665 to 815"
    // under "Deduct leftovers?", and Save said "Leftovers deducted.".
    // The screen pushed over a page of its own, as Today pushes it, so
    // the snackbar after Save shows on the page it goes back to.
    Future<void> confirmPushed(WidgetTester tester,
        {required Meal meal,
        required Map<String, dynamic> second,
        Locale? locale}) async {
      dao.put(meal);
      analyzer.nextLeftover = second;
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
              builder: (ctx) => Scaffold(
                  body: TextButton(
                      key: const Key('openLeftovers'),
                      onPressed: () => Navigator.of(ctx).push(
                          MaterialPageRoute<bool>(
                              builder: (_) => LeftoverScreen(
                                  services: makeServices(
                                      dao: dao,
                                      analyzer: analyzer,
                                      picker: picker)))),
                      child: const Text('open'))))));
      await tester.tap(find.byKey(const Key('openLeftovers')));
      await tester.pumpAndSettle();
      await runToConfirm(tester);
    }

    for (final (what, first, second, title, said, total) in [
      (
        'more eaten since',
        reply(1.0, 0.0),
        reply(0.5, 0.0),
        'Update leftovers?',
        'Leftovers updated.',
        815,
      ),
      (
        'the same remains again',
        <String, dynamic>{'leftover_fraction': 0.5},
        <String, dynamic>{'leftover_fraction': 0.5, 'same_meal': true},
        'Update leftovers?',
        'Leftovers updated.',
        483,
      ),
      (
        'less left than the first photo said',
        <String, dynamic>{'leftover_fraction': 0.1},
        <String, dynamic>{'leftover_fraction': 0.5, 'same_meal': true},
        'Deduct leftovers?',
        'Leftovers deducted.',
        483,
      ),
    ]) {
      testWidgets('$what: the dialog asks "$title" and Save says "$said"',
          (tester) async {
        await confirmPushed(tester, meal: cutMeal(first), second: second);
        expect(find.text(title), findsOneWidget);
        await tester.tap(find.byKey(const Key('leftoverConfirm')));
        await tester.pumpAndSettle();
        expect(dao.byId(1).analysis['total_calories'], total);
        expect(find.byType(LeftoverScreen), findsNothing);
        expect(find.text(said), findsOneWidget);
        expect(
            find.text(said == 'Leftovers updated.'
                ? 'Leftovers deducted.'
                : 'Leftovers updated.'),
            findsNothing);
      });
    }

    testWidgets('zh: asked and said as an update', (tester) async {
      await confirmPushed(tester,
          meal: cutMeal(reply(1.0, 0.0)),
          second: reply(0.5, 0.0),
          locale: const Locale('zh'));
      expect(find.text('确认更新剩菜扣除？'), findsOneWidget);
      expect(find.text('确认扣除剩菜？'), findsNothing);
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(find.text('剩菜扣除已更新。'), findsOneWidget);
      expect(find.text('已扣除剩菜。'), findsNothing);
    });

    // Save re-reads the meal and writes the reply re-based on it: the
    // snackbar says what that write did, not what the dialog showed.
    testWidgets('the snackbar goes by the change Save wrote: a meal cut '
        'further meanwhile goes back up', (tester) async {
      await confirmPushed(tester,
          meal: _meal(1, '12:30', 965, hash: 'orig-hash'),
          second: {'leftover_fraction': 0.5, 'same_meal': true});
      expect(find.text('Deduct leftovers?'), findsOneWidget);
      expect(
          text(tester, find.byKey(const Key('leftoverResultLine'))),
          'Eaten ~50% — deducting 482 kcal, this meal is now 483 kcal.');
      // Another photo of the tray cuts it to 96 while the dialog is up.
      await dao.updateMealAnalysis(
          1, cutMeal({'leftover_fraction': 0.9}).analysis);
      expect(dao.byId(1).analysis['total_calories'], 96);
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(dao.byId(1).analysis['total_calories'], 483);
      expect(find.text('Leftovers updated.'), findsOneWidget);
      expect(find.text('Leftovers deducted.'), findsNothing);
    });
  });

  group('screen reader: the meal-picker rows', () {
    testWidgets('each row is a button of its own that picks its meal',
        (tester) async {
      final handle = tester.ensureSemantics();
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      dao.put(_meal(2, '08:10', 420, hash: 'h2', desc: 'Breakfast bowl'));
      await pump(tester);
      for (final (id, name, other) in const [
        (1, 'Cafeteria tray', 'Breakfast bowl'),
        (2, 'Breakfast bowl', 'Cafeteria tray'),
      ]) {
        final row = tester
            .getSemantics(find.byKey(Key('leftoverMeal-$id')))
            .getSemanticsData();
        expect(row.flagsCollection.isButton, isTrue, reason: name);
        expect(row.hasAction(SemanticsAction.tap), isTrue, reason: name);
        expect(row.label, contains(name));
        expect(row.label, contains('kcal'), reason: 'the detail line too');
        expect(row.label, isNot(contains(other)));
      }
      tester.semantics.tap(find.semantics.byLabel(RegExp('^Breakfast bowl')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('leftoverChosenMeal')), findsOneWidget);
      expect(find.text('Breakfast bowl'), findsOneWidget,
          reason: 'the double-tapped row is the meal picked');
      handle.dispose();
    });

    testWidgets('with one meal, the header is not read as part of the row',
        (tester) async {
      final handle = tester.ensureSemantics();
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      await pump(tester);
      final row = tester
          .getSemantics(find.byKey(const Key('leftoverMeal-1')))
          .getSemanticsData();
      expect(row.flagsCollection.isButton, isTrue);
      expect(row.label, contains('Cafeteria tray'));
      expect(row.label, isNot(contains('Which meal are the leftovers from?')));
      final header = tester
          .getSemantics(find.text('Which meal are the leftovers from?'))
          .getSemanticsData();
      expect(header.flagsCollection.isHeader, isTrue);
      expect(header.flagsCollection.isButton, isFalse);
      handle.dispose();
    });
  });

  testWidgets("yesterday's incident: the watcher-logged duplicate is "
      'removed in the same confirmation', (tester) async {
    dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
    dao.put(_meal(2, '13:44', 690,
        hash: _photoMd5, desc: 'Chinese cafeteria meal (mostly eaten)'));
    dao.ledger[_photoMd5] = IngestionStatus.saved;
    await pump(tester);
    await runToConfirm(tester);
    expect(find.byKey(const Key('leftoverDupLine')), findsOneWidget,
        reason: 'the user is told the duplicate goes away too');
    await tester.tap(find.byKey(const Key('leftoverConfirm')));
    await tester.pumpAndSettle();
    expect(dao.meals.where((m) => m.id == 2), isEmpty,
        reason: 'the 690 kcal double-count is gone');
    expect(dao.meals.singleWhere((m) => m.id == 1).analysis['total_calories'],
        665);
  });

  // h1212 r2leftovers-2: the leftovers shot twice; the scan logged shot 1
  // as a meal of its own and recorded the picked photo (shot 2) as its
  // near-copy, 'skipped' with no meal. The flow read only the picked
  // photo's own row, so the meal stayed counted beside the deduction.
  // test/ui/leftover_near_copy_test.dart runs it on the real stack.
  group('a recorded near-copy stands for the photo it copies', () {
    const shot1 = '0123456789abcdef0123456789abcdef';

    /// The picked photo recorded as [original]'s near-copy, as the scan's
    /// near-copy rule leaves it (core/near_copy.dart).
    void nearCopyOf(String original) {
      final at = DateTime.now().subtract(const Duration(minutes: 40));
      dao.nearRows[original] =
          (assetId: 'lp0', takenAt: at, claimedAt: at, copyOf: null);
      dao.ledger[_photoMd5] = IngestionStatus.skipped;
      dao.nearRows[_photoMd5] = (
        assetId: 'lp1',
        takenAt: at.add(const Duration(seconds: 6)),
        claimedAt: at,
        copyOf: original,
      );
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
    }

    testWidgets('the meal the scan logged from the photo it copies is named '
        'and removed with the deduction', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      dao.put(_meal(2, '13:44', 690,
          hash: shot1, desc: 'Chinese cafeteria meal (mostly eaten)'));
      dao.ledger[shot1] = IngestionStatus.saved;
      nearCopyOf(shot1);
      await pump(tester);
      await runToConfirm(tester);
      expect(find.text('This photo was also logged as its own 690 kcal meal '
          '— that duplicate will be removed.'), findsOneWidget);
      await save(tester);
      expect(dao.meals.where((m) => m.id == 2), isEmpty);
      expect(dao.byId(1).analysis['total_calories'], 665);
      expect(dao.ledger[_photoMd5], IngestionStatus.skipped,
          reason: 'the picked photo stays the near-copy it was');
      expect(dao.byId(1).analysis['leftover']['leftover_photo_md5'],
          _photoMd5);
    });

    testWidgets('Cancel writes nothing', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      dao.put(_meal(2, '13:44', 690, hash: shot1));
      dao.ledger[shot1] = IngestionStatus.saved;
      nearCopyOf(shot1);
      await pump(tester);
      await runToConfirm(tester);
      expect(find.byKey(const Key('leftoverDupLine')), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(dao.meals, hasLength(2));
      expect(dao.updates, isEmpty);
      expect(dao.deletedIds, isEmpty);
      expect(dao.ledger[_photoMd5], IngestionStatus.skipped);
    });

    testWidgets("a near-copy of the chosen meal's own photo is no duplicate",
        (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: shot1));
      dao.ledger[shot1] = IngestionStatus.saved;
      nearCopyOf(shot1);
      await pump(tester);
      await runToConfirm(tester);
      expect(find.byKey(const Key('leftoverDupLine')), findsNothing);
      await save(tester);
      expect(dao.deletedIds, isEmpty);
      expect(dao.byId(1).analysis['total_calories'], 665);
    });

    for (final status in [IngestionStatus.skipped, IngestionStatus.deleted]) {
      testWidgets('a copied photo with no meal (${status.name}) is no '
          'duplicate', (tester) async {
        dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
        dao.ledger[shot1] = status;
        nearCopyOf(shot1);
        await pump(tester);
        await runToConfirm(tester);
        expect(find.byKey(const Key('leftoverDupLine')), findsNothing);
        await save(tester);
        expect(dao.deletedIds, isEmpty);
        expect(dao.byId(1).analysis['total_calories'], 665);
      });
    }

    testWidgets('a copy logged as a separate meal since is no near-copy: '
        'only its own row counts', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      dao.put(_meal(2, '13:44', 690, hash: shot1));
      dao.ledger[shot1] = IngestionStatus.saved;
      nearCopyOf(shot1);
      dao.put(_meal(3, '13:45', 300, hash: _photoMd5, desc: 'Rice'));
      dao.ledger[_photoMd5] = IngestionStatus.saved;
      await pump(tester);
      await runToConfirm(tester);
      expect(find.text('This photo was also logged as its own 300 kcal meal '
          '— that duplicate will be removed.'), findsOneWidget);
      await save(tester);
      expect(dao.deletedIds, [3], reason: 'its own meal, not the copied one');
      expect(dao.meals.map((m) => m.id), containsAll([1, 2]));
    });

    testWidgets('a link that cannot be read is no link: the deduction still '
        'lands', (tester) async {
      final failing = _NearLinkFailsDao();
      failing.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      failing.put(_meal(2, '13:44', 690, hash: shot1));
      failing.ledger[shot1] = IngestionStatus.saved;
      failing.ledger[_photoMd5] = IngestionStatus.skipped;
      await pump(tester,
          services:
              makeServices(dao: failing, analyzer: analyzer, picker: picker));
      await runToConfirm(tester);
      expect(failing.linkReads, greaterThan(0));
      expect(find.byKey(const Key('leftoverDupLine')), findsNothing);
      await save(tester);
      expect(failing.deletedIds, isEmpty);
      expect(failing.byId(1).analysis['total_calories'], 665);
    });
  });

  // The duplicate line was drawn in the info indigo, which is 4.05:1 on
  // the dark dialog (#2C2C2E), short of the 4.5:1 body text needs; the
  // tokens keep that indigo off raised surfaces (review 1.7.1).
  group('the duplicate line is readable on the dialog', () {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      return ((la > lb ? la : lb) + 0.05) / ((la > lb ? lb : la) + 0.05);
    }

    for (final (name, brightness, highContrast) in const [
      ('light', Brightness.light, false),
      ('dark', Brightness.dark, false),
      ('light Increase Contrast', Brightness.light, true),
      ('dark Increase Contrast', Brightness.dark, true),
    ]) {
      testWidgets('$name: 4.5:1 or better', (tester) async {
        dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
        dao.put(_meal(2, '13:44', 690,
            hash: _photoMd5, desc: 'Chinese cafeteria meal (mostly eaten)'));
        dao.ledger[_photoMd5] = IngestionStatus.saved;
        tester.view.physicalSize = const Size(800, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
            theme: AppTheme.build(brightness, highContrast: highContrast),
            home: LeftoverScreen(
                services: makeServices(
                    dao: dao, analyzer: analyzer, picker: picker))));
        await tester.pumpAndSettle();
        await runToConfirm(tester);

        final line = find.byKey(const Key('leftoverDupLine'));
        final fg = tester
            .widget<RichText>(
                find.descendant(of: line, matching: find.byType(RichText)))
            .text
            .style!
            .color!;
        final bg = tester
            .widget<Material>(find
                .descendant(
                    of: find.byType(AlertDialog),
                    matching: find.byType(Material))
                .first)
            .color!;
        expect(bg, AppColors.forBrightness(brightness,
                highContrast: highContrast)
            .elevated, reason: 'measured on the dialog surface');
        expect(contrast(fg, bg), greaterThanOrEqualTo(4.5),
            reason: 'fg $fg on $bg');
      });
    }
  });

  // Write safety (design R6a): the deduction is re-based on the meal as
  // stored when the user confirms, and written compare-and-set.
  group('a meal that changed before the confirm', () {
    /// A restaurant lookup that lands meanwhile: published numbers for the
    /// pork, totals moved by the same delta (no corrected flag).
    Future<void> landLookup(int id) async {
      final snap = (await dao.mealSnapshot(id))!;
      final a = snap.meal.analysis;
      final items = [
        for (final it in a['food_items'] as List) Map<String, dynamic>.from(it),
      ];
      items[1]['estimated_calories'] = 865;
      items[1]['published'] = true;
      expect(
          await dao.applyAssist(id, expectedRaw: snap.rawAnalysis, analysis: {
            ...a,
            'food_items': items,
            'total_calories': 1165,
            'assist': {'v': 2, 'status': 'applied', 'chain_key': 'chipotle'},
          }),
          isTrue);
    }

    testWidgets('deducts from the post-lookup total, with the same fractions',
        (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      await pump(tester);
      await runToConfirm(tester);
      await landLookup(1); // while the confirm dialog is up
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();

      final m = dao.byId(1);
      expect(m.analysis['total_calories'], 865,
          reason: 'rice left (1.0), the published pork eaten (0.0 left)');
      expect(m.analysis['leftover']['original']['total_calories'], 1165,
          reason: 'the base is the meal as it was when confirmed');
      expect(m.corrected, isTrue);
      expect(dao.ledger[_photoMd5], IngestionStatus.skipped);
    });

    testWidgets('a write between the re-read and the write gets one '
        're-based retry', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      await pump(tester);
      await runToConfirm(tester);
      var landed = false;
      dao.beforeCompareAndSet = (id) async {
        if (landed) return;
        landed = true;
        await landLookup(id);
      };
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(dao.compareMisses, 1);
      expect(dao.byId(1).analysis['total_calories'], 865);
      expect(dao.ledger[_photoMd5], IngestionStatus.skipped);
    });

    testWidgets('a second miss deducts nothing and says why', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      await pump(tester);
      await runToConfirm(tester);
      var bump = 0;
      dao.beforeCompareAndSet = (id) async {
        // Something keeps rewriting the meal.
        final snap = (await dao.mealSnapshot(id))!;
        await dao.applyAssist(id,
            expectedRaw: snap.rawAnalysis,
            analysis: {...snap.meal.analysis, 'rewrites': ++bump});
      };
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(dao.compareMisses, 2);
      expect(
          find.text('That meal changed while the leftovers were being '
              'estimated, so nothing was deducted. Try again.'),
          findsOneWidget);
      expect(dao.byId(1).analysis['total_calories'], 965);
      expect(dao.byId(1).analysis.containsKey('leftover'), isFalse);
      expect(dao.ledger.containsKey(_photoMd5), isFalse,
          reason: 'the photo is not settled for a deduction that never landed');
    });

    testWidgets('a meal deleted before the confirm: the old error, nothing '
        'written', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      await pump(tester);
      await runToConfirm(tester);
      await dao.deleteMeal(1);
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't estimate the leftovers from that photo."),
          findsOneWidget);
      expect(dao.updates, isEmpty);
      expect(dao.ledger.containsKey(_photoMd5), isFalse);
    });
  });

  testWidgets('a different-meal verdict warns and cancel changes nothing',
      (tester) async {
    analyzer.nextLeftover = {
      'same_meal': false,
      'leftover_fraction': 0.5,
      'note': 'this looks like a different dish',
    };
    dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
    await pump(tester);
    await runToConfirm(tester);
    expect(find.byKey(const Key('leftoverUseAnyway')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(dao.meals.single.analysis['total_calories'], 965);
    expect(dao.updates, isEmpty);
  });

  testWidgets('no usable model reply is an error, not a mutation',
      (tester) async {
    analyzer.nextLeftover = null;
    dao.put(_meal(1, '13:34', 965));
    await pump(tester);
    await runToConfirm(tester);
    expect(find.text("Couldn't estimate the leftovers from that photo."),
        findsOneWidget);
    expect(dao.updates, isEmpty);
  });

  // Photo access declined (or iOS no longer re-prompting): the picker said
  // 'No recent photos found.' with nothing to tap — indistinguishable from
  // an empty camera roll and a dead end. It must name the real problem
  // and offer the system-settings way back, like AddPhotoScreen does
  // (loop find 2026-10-07).
  Future<void> pumpDenied(WidgetTester tester,
      {Locale? locale, Future<void> Function()? openSystemSettings}) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates:
            locale == null ? null : AppLocalizations.localizationsDelegates,
        supportedLocales: locale == null
            ? const [Locale('en', 'US')]
            : AppLocalizations.supportedLocales,
        home: LeftoverScreen(
            services: makeServices(
                dao: dao,
                analyzer: analyzer,
                picker: picker,
                grantPhotoPermission: false,
                openSystemSettings: openSystemSettings))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leftoverMeal-1')));
    await tester.pumpAndSettle();
  }

  testWidgets('denied photo access says so and opens system settings',
      (tester) async {
    var opened = 0;
    dao.put(_meal(1, '13:34', 965));
    await pumpDenied(tester, openSystemSettings: () async => opened++);
    expect(find.byKey(const Key('leftoverPhotoPermissionDenied')),
        findsOneWidget);
    expect(find.text("Chopstats isn't allowed to see your photos."),
        findsOneWidget);
    expect(find.text('No recent photos found.'), findsNothing,
        reason: 'a denial is not an empty camera roll');
    await tester.tap(find.byKey(const Key('leftoverOpenSystemSettings')));
    await tester.pump();
    expect(opened, 1);
    expect(dao.updates, isEmpty);
  });

  testWidgets('denied photo access without a settings hook shows no button',
      (tester) async {
    dao.put(_meal(1, '13:34', 965));
    await pumpDenied(tester);
    expect(find.byKey(const Key('leftoverPhotoPermissionDenied')),
        findsOneWidget);
    expect(find.byKey(const Key('leftoverOpenSystemSettings')), findsNothing);
  });

  testWidgets('zh: the denial and its settings button are Chinese',
      (tester) async {
    final zh = AppLocalizationsZh();
    dao.put(_meal(1, '13:34', 965));
    await pumpDenied(tester,
        locale: const Locale('zh'), openSystemSettings: () async {});
    expect(find.text(zh.photoPermissionDenied), findsOneWidget);
    expect(find.text(zh.openSystemSettings), findsOneWidget);
    expect(find.text(zh.addNoPhotos), findsNothing);
  });

  // With no key (or during the quota pause) every estimate fails, and the
  // screen said "Couldn't estimate the leftovers from that photo." — the
  // user went on trying other photos (run 7, B7). It now names the cause
  // before any photo is read.
  group('nothing can be analyzed right now', () {
    Future<void> tapPhoto(WidgetTester tester, FakeSettings settings,
        {Locale? locale}) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      dao.put(_meal(1, '13:34', 965));
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates:
              locale == null ? null : AppLocalizations.localizationsDelegates,
          supportedLocales: locale == null
              ? const [Locale('en', 'US')]
              : AppLocalizations.supportedLocales,
          home: LeftoverScreen(
              services: makeServices(
                  dao: dao,
                  analyzer: analyzer,
                  picker: picker,
                  settings: settings))));
      await tester.pumpAndSettle();
      await runToConfirm(tester);
    }

    void expectNothingSent() {
      expect(picker.loadedOriginals, isEmpty, reason: 'no photo is read');
      expect(analyzer.lastLeftoverCompact, isNull, reason: 'no AI call');
      expect(dao.updates, isEmpty);
      expect(find.byKey(const Key('leftoverResultLine')), findsNothing);
    }

    // Before any photo, and before the library is asked for: the way to set
    // it up, and the share, which needs no AI.
    for (final (what, provider) in [
      ('no key', 'gemini'),
      ('own server without address or key', 'server'),
    ]) {
      testWidgets('$what: the photo step says so with Set up AI, and asks for '
          'no photo; the share still works', (tester) async {
        final settings = FakeSettings(apiKey: '')..provider = provider;
        tester.view.physicalSize = const Size(800, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        dao.put(_meal(1, '13:34', 965));
        await tester.pumpWidget(MaterialApp(
            home: LeftoverScreen(
                services: makeServices(
                    dao: dao,
                    analyzer: analyzer,
                    picker: picker,
                    settings: settings))));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('leftoverMeal-1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('leftoverNoAi')), findsOneWidget);
        expect(find.byKey(const Key('leftoverPhoto-lp1')), findsNothing);
        expectNothingSent();

        await tester.tap(find.byKey(const Key('leftoverSetUpAi')));
        await tester.pumpAndSettle();
        expect(find.byType(LeftoverScreen), findsNothing);
        settings.keysByProvider[provider] = 'k';
        settings.serverBaseUrl = 'https://chopstats.example';
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('leftoverNoAi')), findsNothing);
        expect(find.byKey(const Key('leftoverPhoto-lp1')), findsOneWidget,
            reason: 'the meal is still chosen, and its photos are here');
      });
    }

    // Review of the privacy lane, finding 2: an own server address the app
    // sends nothing to (not https://) said "couldn't estimate" — before the
    // consent question and the photo read, it now says why.
    for (final (locale, l) in [
      (const Locale('en'), AppLocalizationsEn() as AppLocalizations),
      (const Locale('zh'), AppLocalizationsZh() as AppLocalizations),
    ]) {
      testWidgets('own server not at https:// (${locale.languageCode}): '
          'names it, asks nothing, reads nothing', (tester) async {
        debugRequireHttpsServerOverride = true;
        addTearDown(() => debugRequireHttpsServerOverride = null);
        final settings = FakeSettings(keys: {'server': 'up'})
          ..provider = 'server'
          ..serverBaseUrl = 'http://10.0.0.5'
          ..aiConsent = {};
        await tapPhoto(tester, settings, locale: locale);
        expect(find.text(l.errServerNeedsHttps), findsOneWidget);
        expect(find.text(l.leftoverFailed), findsNothing);
        expect(find.byKey(const Key('aiConsentDialog')), findsNothing);
        expectNothingSent();
      });
    }

    // Nothing is sent with a key that has a character no request can carry,
    // whichever photo is picked. The screen asked for the consent, read the
    // photo and then blamed it.
    for (final (locale, l) in [
      (const Locale('en'), AppLocalizationsEn() as AppLocalizations),
      (const Locale('zh'), AppLocalizationsZh() as AppLocalizations),
    ]) {
      for (final (what, provider, key, said) in [
        ('a zero-width space', 'openai', 'sk-test-\u200Babc',
            l.errKeyUnsendable),
        ('a space', 'openai', 'sk-test abc', l.errKeyUnsendable),
        ('a zero-width space', 'server', 'up\u200Bload',
            l.errServerKeyUnsendable),
      ]) {
        testWidgets('$provider key with $what in it (${locale.languageCode}): '
            'names it, asks nothing, reads nothing', (tester) async {
          final settings = FakeSettings(keys: {provider: key})
            ..provider = provider
            ..serverBaseUrl = 'https://chopstats.example'
            ..aiConsent = {};
          await tapPhoto(tester, settings, locale: locale);
          expect(find.text(said), findsOneWidget);
          expect(find.text(l.leftoverFailed), findsNothing);
          expect(find.byKey(const Key('aiConsentDialog')), findsNothing);
          expectNothingSent();
        });
      }
    }

    testWidgets("the own server's key with a space in it goes through: a "
        'header can carry one', (tester) async {
      await tapPhoto(
          tester,
          FakeSettings(keys: {'server': 'up load'})
            ..provider = 'server'
            ..serverBaseUrl = 'https://chopstats.example');
      expect(picker.loadedOriginals, ['lp1']);
      expect(find.byKey(const Key('leftoverResultLine')), findsOneWidget);
    });

    testWidgets('the quota pause: its own line, no "kept and retried"',
        (tester) async {
      final en = AppLocalizationsEn();
      await tapPhoto(tester, FakeSettings()..isQuotaPaused = true);
      expect(find.text(en.leftoverQuotaPaused), findsOneWidget);
      expect(en.leftoverQuotaPaused, isNot(contains('retried')));
      expectNothingSent();
    });

    testWidgets('zh: in Chinese', (tester) async {
      final zh = AppLocalizationsZh();
      await tapPhoto(tester, FakeSettings()..isQuotaPaused = true,
          locale: const Locale('zh'));
      expect(find.text(zh.leftoverQuotaPaused), findsOneWidget);
      expectNothingSent();
      expect(zh.leftoverQuotaPaused, isNot(contains('自动重试')));
    });

    testWidgets('a working key still goes through', (tester) async {
      await tapPhoto(tester, FakeSettings());
      expect(picker.loadedOriginals, ['lp1']);
      expect(find.byKey(const Key('leftoverResultLine')), findsOneWidget);
    });
  });

  // Every failure said "Couldn't estimate the leftovers from that photo.",
  // and the user went on trying other photos (review 171, C23).
  group('a failed estimate names the cause', () {
    // The real analyzer's reasons, for a service that answers as it does.
    for (final (name, answer, requests, line) in <(
      String,
      http.Response?,
      int,
      String Function(AppLocalizations)
    )>[
      (
        'no network',
        null,
        3,
        (l) => l.outcomePickRetryMsg(l.reasonNetwork)
      ),
      (
        'a busy service',
        http.Response('{"error":{"message":"Overloaded"}}', 503),
        3,
        (l) => l.outcomePickRetryMsg(l.reasonNetwork)
      ),
      (
        'a rejected key',
        http.Response('{"error":{"code":"invalid_api_key"}}', 401),
        1,
        (l) => l.errRejectedKey
      ),
      (
        'an empty balance',
        http.Response('{"error":{"code":"insufficient_quota"}}', 429),
        1,
        (l) => l.outcomePickRetryMsg(l.reasonBilling)
      ),
      (
        'an answer that cannot be used',
        http.Response(
            '{"choices":[{"message":{"content":"An empty plate."}}]}', 200),
        1,
        (l) => l.leftoverFailed
      ),
    ]) {
      for (final (locale, l) in [
        (const Locale('en'), AppLocalizationsEn() as AppLocalizations),
        (const Locale('zh'), AppLocalizationsZh() as AppLocalizations),
      ]) {
        testWidgets('$name, in ${l.localeName}', (tester) async {
          SharedPreferences.setMockInitialValues({});
          final store = await AppSettings.load(
              prefs: await SharedPreferences.getInstance(),
              keyStore: _MemoryKeys());
          await store.setProvider(AiProvider.openai);
          await store.setOpenaiApiKey('test-key');
          var calls = 0;
          final openai = OpenAiAnalyzer(store,
              client: MockClient((_) async {
                calls++;
                return answer ?? (throw http.ClientException('no route'));
              }),
              sleep: (_) async {},
              normalizer: (b) async => b);
          dao.put(_meal(1, '13:34', 965));
          await pump(tester,
              locale: locale,
              services: UiServices(
                  dao: dao,
                  analyzer: openai,
                  executor: FakeExecutor(),
                  settings: _PauseFromStore(store),
                  picker: picker,
                  requestPhotoPermission: () async => true));
          await runToConfirm(tester);

          expect(find.text(line(l)), findsOneWidget);
          expect(calls, requests, reason: 'as often as a meal photo is sent');
          expect(dao.updates, isEmpty);
        });
      }
    }

    testWidgets("Gemini's daily quota, hit by this very call: the pause on "
        'the first tap', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: _MemoryKeys());
      await store.setGeminiApiKey('test-key');
      var calls = 0;
      final gemini = GeminiAnalyzer(store,
          client: MockClient((_) async {
            calls++;
            return http.Response(_dailyQuotaBody, 429);
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);
      dao.put(_meal(1, '13:34', 965));
      await pump(tester,
          services: UiServices(
              dao: dao,
              analyzer: gemini,
              executor: FakeExecutor(),
              settings: _PauseFromStore(store),
              picker: picker,
              requestPhotoPermission: () async => true));
      await runToConfirm(tester);

      final en = AppLocalizationsEn();
      expect(calls, 1);
      expect(store.isQuotaPaused, isTrue, reason: 'the call armed the pause');
      expect(find.text(en.leftoverQuotaPaused), findsOneWidget);
      expect(find.text(en.leftoverFailed), findsNothing);
      expect(dao.updates, isEmpty);
    });

    testWidgets('a photo that cannot be read says so, as the add flow does',
        (tester) async {
      picker = _UnreadablePicker()
        ..photos = [IntakePhoto(_photoBytes, 'lp1', 'IMG_L.jpg')];
      dao.put(_meal(1, '13:34', 965));
      await pump(tester);
      await runToConfirm(tester);

      final en = AppLocalizationsEn();
      expect(picker.loadedOriginals, ['lp1']);
      expect(find.text(en.addPhotoUnreadable), findsOneWidget);
      expect(find.text(en.leftoverFailed), findsNothing);
      expect(analyzer.lastLeftoverCompact, isNull, reason: 'nothing was sent');
      expect(dao.updates, isEmpty);
    });
  });

  group('the photo step', () {
    const newPhoto = Key('leftoverPhoto-new');

    /// To the Camera and back.
    Future<void> away(WidgetTester tester, {void Function()? meanwhile}) async {
      for (final state in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      meanwhile?.call();
      for (final state in const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    late _ListingPicker roll;
    setUp(() {
      picker = roll = _ListingPicker()
        ..photos = [IntakePhoto(_photoBytes, 'lp1', 'IMG_L.jpg')];
      dao.put(_meal(1, '13:34', 965));
      dao.put(_meal(2, '12:01', 500));
    });

    void take() => roll.photos = [
          IntakePhoto(_photoBytes, 'new', 'IMG_N.jpg'),
          ...roll.photos,
        ];

    testWidgets('it asks for a photo that is not taken yet: taken in the '
        'Camera, it is the first one on the way back, and is deducted',
        (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(newPhoto), findsNothing);

      await away(tester, meanwhile: take);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing,
          reason: 'the photos stay while the library is read');
      expect(find.byKey(const Key('leftoverPhoto-lp1')), findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(newPhoto)).dx,
          lessThan(tester
              .getTopLeft(find.byKey(const Key('leftoverPhoto-lp1')))
              .dx));
      await tester.tap(find.byKey(newPhoto));
      await tester.pumpAndSettle();
      expect(roll.loadedOriginals, ['new']);
      expect(find.byKey(const Key('leftoverConfirm')), findsOneWidget);
    });

    testWidgets('taken before the meal is chosen again: there too',
        (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverChangeMeal')));
      await tester.pumpAndSettle();
      take();
      await tester.tap(find.byKey(const Key('leftoverMeal-2')));
      await tester.pumpAndSettle();
      expect(find.byKey(newPhoto), findsOneWidget);
    });

    testWidgets('the photos cannot be listed: it says so, and Retry lists '
        'them', (tester) async {
      roll.breaks = true;
      await pump(tester);
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
      final en = AppLocalizationsEn();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text(en.addPhotosLoadFailed), findsOneWidget);
      roll.breaks = false;
      await tester.tap(find.byKey(const Key('leftoverPhotosRetry')));
      await tester.pumpAndSettle();
      expect(find.text(en.addPhotosLoadFailed), findsNothing);
      expect(find.byKey(const Key('leftoverPhoto-lp1')), findsOneWidget);
    });

    testWidgets('they can on the way back: the error goes by itself, and a '
        'library that fails then takes no photo away', (tester) async {
      roll.breaks = true;
      await pump(tester);
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
      await away(tester, meanwhile: () => roll.breaks = false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('leftoverPhotosError')), findsNothing);
      expect(find.byKey(const Key('leftoverPhoto-lp1')), findsOneWidget);
      await away(tester, meanwhile: () => roll.breaks = true);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('leftoverPhotosError')), findsNothing);
      expect(find.byKey(const Key('leftoverPhoto-lp1')), findsOneWidget);
    });

    testWidgets('a photo that never arrives from iCloud: after two minutes '
        'it cannot be read, and another one can be picked', (tester) async {
      picker = _StalledPicker()
        ..photos = [IntakePhoto(_photoBytes, 'lp1', 'IMG_L.jpg')];
      await pump(tester);
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
      await tester.pump();
      final en = AppLocalizationsEn();
      expect(find.text(en.analyzing), findsOneWidget);
      await tester.pump(const Duration(seconds: 119));
      expect(find.text(en.analyzing), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text(en.analyzing), findsNothing);
      expect(find.text(en.addPhotoUnreadable), findsOneWidget);
      expect(analyzer.lastLeftoverCompact, isNull, reason: 'nothing was sent');
      await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
      await tester.pump();
      expect(picker.loadedOriginals, ['lp1', 'lp1']);
      await tester.pump(const Duration(minutes: 3));
    });
  });

  // A read or a write that threw left the screen with no way on: a failed
  // read of the meals was a spinner for good, and a write that failed
  // after the estimate said nothing, its error uncaught (review 171, C26).
  group('a failing database', () {
    testWidgets('a failed meals read shows the error and Retry, and Retry '
        'loads them', (tester) async {
      final failing = _FailingDao()..failReads = 1;
      failing.put(_meal(1, '13:34', 965));
      dao = failing;
      await pump(tester);

      final en = AppLocalizationsEn();
      expect(find.text(en.leftoverLoadFailed), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byKey(const Key('leftoverMeal-1')), findsNothing);
      await tester.tap(find.byKey(const Key('leftoverRetry')));
      await tester.pumpAndSettle();
      expect(failing.reads, 2);
      expect(find.text(en.leftoverLoadFailed), findsNothing);
      expect(find.byKey(const Key('leftoverMeal-1')), findsOneWidget);
    });

    testWidgets('a write that fails after the deduction says so, and picking '
        'the photo again finishes it without deducting twice',
        (tester) async {
      final failing = _FailingDao()..failDelete = true;
      failing.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      failing.put(_meal(2, '13:44', 690,
          hash: _photoMd5, desc: 'Chinese cafeteria meal (mostly eaten)'));
      failing.ledger[_photoMd5] = IngestionStatus.saved;
      dao = failing;
      await pump(tester);
      await runToConfirm(tester);
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();

      final en = AppLocalizationsEn();
      expect(find.text(en.leftoverSaveFailed), findsOneWidget);
      expect(find.text(en.leftoverApplied), findsNothing);
      expect(failing.byId(1).analysis['total_calories'], 665,
          reason: 'the deduction itself had landed');
      expect(failing.meals.where((m) => m.id == 2), hasLength(1),
          reason: 'the duplicate could not be removed');
      expect(find.byKey(const Key('leftoverPhoto-lp1')), findsOneWidget,
          reason: 'the screen stays for another try');

      failing.failDelete = false;
      await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('leftoverDupLine')), findsOneWidget);
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(failing.byId(1).analysis['total_calories'], 665);
      expect(failing.meals.where((m) => m.id == 2), isEmpty);
    });
  });

  // The analyzing overlay was a plain Text over the photo step: silent to
  // a screen reader, and its scrim stopped a finger but not VoiceOver.
  // 'Change' under it let go of the meal's hold mid-estimate and brought
  // back the meal picker; a meal picked there showed as chosen while the
  // confirm deducted the first one (review 171, C30).
  group('while a photo is analyzed', () {
    late MealInUseRegistry registry;
    late _HeldAnalyzer held;

    /// Meal 2 picked, its leftover photo tapped, the model call in flight.
    Future<void> startEstimate(WidgetTester tester) async {
      registry = MealInUseRegistry();
      held = _HeldAnalyzer();
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      dao.put(_meal(2, '12:30', 965, hash: 'h2', desc: 'Beef noodles'));
      await pump(tester,
          services: makeServices(
              dao: dao, analyzer: held, picker: picker, mealInUse: registry));
      await tester.tap(find.byKey(const Key('leftoverMeal-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(held.calls, 1, reason: 'the model call is in flight');
      expect(registry.isInUse(2), isTrue);
    }

    /// The estimate comes back for meal 2; its confirm, then Cancel.
    Future<void> finishEstimate(WidgetTester tester) async {
      held.gate.complete(analyzer.nextLeftover);
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Beef noodles')),
          findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }

    testWidgets('a screen reader hears it: the label is a live region',
        (tester) async {
      final handle = tester.ensureSemantics();
      final en = AppLocalizationsEn();
      await startEstimate(tester);
      expect(tester.getSemantics(find.text(en.analyzing)),
          isSemantics(label: en.analyzing, isLiveRegion: true));
      await finishEstimate(tester);
      handle.dispose();
    });

    testWidgets('a screen reader cannot reach the step under it, and gets '
        'it back after', (tester) async {
      final handle = tester.ensureSemantics();
      final en = AppLocalizationsEn();
      await startEstimate(tester);
      expect(find.semantics.byLabel(en.leftoverChangeMeal), findsNothing);
      expect(find.semantics.byLabel(RegExp('^Photo 1 of 1')), findsNothing);
      await finishEstimate(tester);
      expect(find.semantics.byLabel(en.leftoverChangeMeal), findsOne);
      expect(find.semantics.byLabel(RegExp('^Photo 1 of 1')), findsOne);
      handle.dispose();
    },
        variant: TargetPlatformVariant(
            {TargetPlatform.iOS, TargetPlatform.android}));

    testWidgets('Change does nothing until the estimate is done, however it '
        'is pressed', (tester) async {
      await startEstimate(tester);
      // A hardware keyboard or Switch Control presses the button itself,
      // with no hit test for the scrim to stop.
      tester
          .widget<TextButton>(find.byKey(const Key('leftoverChangeMeal')))
          .onPressed!();
      await tester.pump();
      expect(find.byKey(const Key('leftoverChosenMeal')), findsOneWidget);
      expect(registry.isInUse(2), isTrue, reason: 'the meal is still held');
      await finishEstimate(tester);

      await tester.tap(find.byKey(const Key('leftoverChangeMeal')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('leftoverMeal-1')), findsOneWidget,
          reason: 'once it is done, Change works again');
      expect(registry.isInUse(2), isFalse);
    });
  });

  // Owner decision 9 (2026-11-20): on Android the leftover estimate keeps
  // the app running and online while it is on its way, should the user
  // leave the app (AnalysisKeepAlive), begun with the call and ended with
  // its answer whatever it is: an end never sent would keep the process up
  // for the full cap.
  group('Android: the estimate is kept alive', () {
    late List<String> native;
    late AnalysisKeepAlive keepAlive;
    const channel = MethodChannel(keepAliveChannelName);

    setUp(() {
      native = [];
      keepAlive = AnalysisKeepAlive();
    });

    Future<void> start(WidgetTester tester, _HeldAnalyzer estimator,
        {FakeSettings? settings}) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        native.add('${call.method}:${(call.arguments as Map)['id']}');
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      await pump(tester,
          services: makeServices(
              dao: dao,
              analyzer: estimator,
              picker: picker,
              settings: settings,
              analysisKeepAlive: keepAlive));
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverPhoto-lp1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('from the call to its answer, then the confirm as before',
        (tester) async {
      final held = _HeldAnalyzer();
      await start(tester, held);
      expect(held.calls, 1);
      expect(native, ['begin:1']);
      expect(keepAlive.inFlight.value, isTrue);
      held.gate.complete(analyzer.nextLeftover);
      await tester.pumpAndSettle();
      expect(native, ['begin:1', 'end:1']);
      expect(keepAlive.inFlight.value, isFalse,
          reason: 'the confirm dialog waits for the user, not the AI');
      expect(find.byKey(const Key('leftoverResultLine')), findsOneWidget);
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(native, ['begin:1', 'end:1'], reason: 'the write sends nothing');
    });

    testWidgets('no usable answer: begun and ended', (tester) async {
      final held = _HeldAnalyzer();
      await start(tester, held);
      held.gate.complete(null);
      await tester.pumpAndSettle();
      expect(find.text(AppLocalizationsEn().leftoverFailed), findsOneWidget);
      expect(native, ['begin:1', 'end:1']);
    });

    testWidgets('a call that throws: begun and ended', (tester) async {
      final held = _HeldAnalyzer();
      await start(tester, held);
      held.gate.completeError(StateError('socket closed'));
      await tester.pumpAndSettle();
      expect(native, ['begin:1', 'end:1']);
      expect(keepAlive.inFlight.value, isFalse);
    });

    testWidgets('the user backs out mid-estimate: still ended when the answer '
        'lands', (tester) async {
      final held = _HeldAnalyzer();
      await start(tester, held);
      await tester.pumpWidget(const MaterialApp(home: Text('Today')));
      await tester.pump();
      expect(native, ['begin:1'], reason: 'the call is still on its way');
      held.gate.complete(analyzer.nextLeftover);
      await tester.pumpAndSettle();
      expect(native, ['begin:1', 'end:1']);
      expect(keepAlive.openCount, 0);
    });

    // The own server's upload key goes only to the host it was saved for
    // (review of PR 74). A key saved for another address is said before
    // the consent question and the photo read, so no estimate starts and
    // nothing is begun; one refused later, in the analyzer or at the send,
    // ends as any failed call does (analysis_keep_alive_test.dart).
    testWidgets('an upload key saved for another address: said first, '
        'nothing begun', (tester) async {
      final held = _HeldAnalyzer();
      await start(tester, held,
          settings: FakeSettings(keys: {'server': 'up'})
            ..provider = 'server'
            ..serverBaseUrl = 'https://b.example'
            ..keySavedFor = 'a.example'
            ..aiConsent = {});
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('aiConsentDialog')), findsNothing,
          reason: 'said before the consent question');
      expect(find.text(AppLocalizationsEn().errServerKeyOtherHost),
          findsOneWidget);
      expect(held.calls, 0);
      expect(picker.loadedOriginals, isEmpty, reason: 'no photo is read');
      expect(native, isEmpty);
      expect(keepAlive.inFlight.value, isFalse);
    });
  });

  // Google Play's photo policy (2026-11): the Play build declares no photo
  // permission at all, so on Android the photo step is the system Photo
  // Picker — after the AI consent, never a library request, never the
  // "isn't allowed" dead end. With full access the grid stays, plus a row
  // that opens the picker.
  group('Android: the system Photo Picker', () {
    late _ListingPicker listing;
    late int permissionRequests;

    setUp(() {
      listing = _ListingPicker()
        ..photos = [IntakePhoto(_photoBytes, 'lp1', 'IMG_L.jpg')];
      permissionRequests = 0;
    });

    SystemPick picked() => SystemPick(SystemPickStatus.ok, photos: [
          IntakePhoto(_photoBytes, '', 'PXL_20261113_124500000.jpg',
              deliberate: true)
        ]);

    Future<void> pumpPicker(WidgetTester tester, FakeSystemPicker system,
        {FakeSettings? settings}) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          home: LeftoverScreen(
              systemPicker: system,
              services: UiServices(
                dao: dao,
                analyzer: analyzer,
                executor: FakeExecutor(),
                settings: settings ?? FakeSettings(),
                picker: listing,
                requestPhotoPermission: () async {
                  permissionRequests++;
                  return false; // the Play build: nothing to grant
                },
                openSystemSettings: () async {},
                hashPhoto: hashPhotoHere,
              ))));
      await tester.pumpAndSettle();
    }

    Future<void> chooseMeal(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
    }

    /// The share stands first, so the picker waits for its button.
    Future<void> choosePhoto(WidgetTester tester) async {
      await chooseMeal(tester);
      final button = find.byKey(const Key('leftoverChooseAllPhotos'));
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    void expectNoLibraryAsked() {
      expect(permissionRequests, 0, reason: 'services.requestPhotoPermission');
      expect(listing.listings, 0,
          reason: 'the grid listing asks for access in production');
      expect(find.byKey(const Key('leftoverPhotoPermissionDenied')),
          findsNothing);
    }

    testWidgets('with no photo permission at all the deduction works end to '
        'end: the button opens the picker, and the picked photo is ledgered',
        (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final system = FakeSystemPicker(replies: [picked()]);
      await pumpPicker(tester, system);
      await chooseMeal(tester);
      expect(system.picks, isEmpty,
          reason: 'not over the buttons for the share');
      expect(find.byKey(const Key('leftoverAte-0.5')), findsOneWidget);
      await tester.tap(find.byKey(const Key('leftoverChooseAllPhotos')));
      await tester.pumpAndSettle();

      expect(system.picks, [1], reason: 'one photo');
      expect(system.forLog, [false],
          reason: 'a photo of leftovers is never logged as a meal, also '
              'when it comes back after Android closed the app');
      expectNoLibraryAsked();
      expect(find.byKey(const Key('leftoverResultLine')), findsOneWidget);
      await tester.tap(find.byKey(const Key('leftoverConfirm')));
      await tester.pumpAndSettle();
      expect(dao.meals.singleWhere((m) => m.id == 1).analysis['total_calories'],
          665);
      expect(dao.ledger[_photoMd5], IngestionStatus.skipped,
          reason: 'the picked photo is known by its md5 like a grid photo: '
              'the watcher must never log it as food');
    });

    testWidgets('a meal whose share cannot be said without a photo opens the '
        'picker at once', (tester) async {
      dao.put(_meal(1, '13:34', 0));
      final system = FakeSystemPicker();
      await pumpPicker(tester, system);
      await chooseMeal(tester);
      expect(find.byKey(const Key('leftoverAte-0.5')), findsNothing);
      expect(system.picks, [1]);
    });

    testWidgets('the AI consent comes before the picker; Not now opens '
        'nothing, and the button asks again', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final settings = FakeSettings()..aiConsent = {};
      final system = FakeSystemPicker(replies: [picked()]);
      await pumpPicker(tester, system, settings: settings);
      await choosePhoto(tester);
      expect(find.byKey(const Key('aiConsentDialog')), findsOneWidget);
      expect(system.picks, isEmpty);
      await tester.tap(find.byKey(const Key('aiConsentNotNow')));
      await tester.pumpAndSettle();
      expect(system.picks, isEmpty);
      expect(analyzer.lastLeftoverCompact, isNull);

      await tester.tap(find.byKey(const Key('leftoverChooseAllPhotos')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('aiConsentAllow')));
      await tester.pumpAndSettle();
      expect(system.picks, [1]);
      expect(analyzer.lastLeftoverCompact, isNotNull);
      expectNoLibraryAsked();
    });

    testWidgets('without a key nothing is picked: it says why', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final system = FakeSystemPicker(replies: [picked()]);
      await pumpPicker(tester, system, settings: FakeSettings(apiKey: ''));
      await chooseMeal(tester);
      expect(system.picks, isEmpty);
      expect(find.byKey(const Key('leftoverSetUpAi')), findsOneWidget);
      expectNoLibraryAsked();
    });

    testWidgets('a cancelled pick keeps the photo step; the button opens '
        'the picker again, for a newly chosen meal too', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final system = FakeSystemPicker(); // every pick cancelled
      await pumpPicker(tester, system);
      await choosePhoto(tester);
      expect(system.picks, [1]);
      expect(find.byKey(const Key('leftoverChosenMeal')), findsOneWidget);
      expect(find.byKey(const Key('leftoverPickerNote')), findsOneWidget);

      await tester.tap(find.byKey(const Key('leftoverChooseAllPhotos')));
      await tester.pumpAndSettle();
      expect(system.picks, [1, 1]);

      await tester.tap(find.byKey(const Key('leftoverChangeMeal')));
      await tester.pumpAndSettle();
      await choosePhoto(tester);
      expect(system.picks, [1, 1, 1]);
      expect(analyzer.lastLeftoverCompact, isNull);
      expectNoLibraryAsked();
    });

    testWidgets('an unreadable pick says so; a picker that cannot open says '
        'that, never "isn\'t allowed"', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final system = FakeSystemPicker(replies: [
        const SystemPick(SystemPickStatus.ok, tooBig: 1),
        const SystemPick(SystemPickStatus.unavailable),
      ]);
      await pumpPicker(tester, system);
      await choosePhoto(tester);
      expect(find.text(AppLocalizationsEn().addPhotoUnreadable),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('leftoverChooseAllPhotos')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('leftoverPickerUnavailable')),
          findsOneWidget);
      expect(analyzer.lastLeftoverCompact, isNull);
      expectNoLibraryAsked();
    });

    testWidgets('with full access: the grid as before, plus the row',
        (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final system = FakeSystemPicker(broad: true, replies: [picked()]);
      await pumpPicker(tester, system);
      await chooseMeal(tester);
      expect(system.picks, isEmpty, reason: 'the grid first');
      expect(permissionRequests, 0, reason: 'full access is read, not asked');
      expect(find.byKey(const Key('leftoverPhoto-lp1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('leftoverChooseAllPhotos')));
      await tester.pumpAndSettle();
      expect(system.picks, [1]);
      expect(listing.loadedOriginals, isEmpty,
          reason: 'the picked photo, not a grid photo');
      expect(find.byKey(const Key('leftoverResultLine')), findsOneWidget);
    });

    // The Google Play build (core/app_channel.dart): the picker is the one
    // way in, broad access is never even read, and a grant left by the
    // GitHub APK does not bring the grid back.
    testWidgets('the Google Play build: the picker, never the grid, with a '
        'full grant left from the GitHub APK', (tester) async {
      debugAppChannelOverride = AppChannel.play;
      addTearDown(() => debugAppChannelOverride = null);
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final system = FakeSystemPicker(broad: true, replies: [picked()]);
      await pumpPicker(tester, system);
      await choosePhoto(tester);
      expect(system.broadAsks, 0, reason: 'not even read in this build');
      expect(system.picks, [1]);
      expect(find.byKey(const Key('leftoverPhoto-lp1')), findsNothing);
      expectNoLibraryAsked();
      expect(find.byKey(const Key('leftoverResultLine')), findsOneWidget);
    });

    testWidgets('at AX5 on a 320 pt phone the picker step fits and its '
        'button is reachable', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final system = FakeSystemPicker();
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(53 / 17)),
          child: child!,
        ),
        home: LeftoverScreen(
            systemPicker: system,
            services: UiServices(
              dao: dao,
              analyzer: analyzer,
              executor: FakeExecutor(),
              settings: FakeSettings(),
              picker: listing,
              requestPhotoPermission: () async => false,
            )),
      ));
      await tester.pumpAndSettle();
      final meal = find.byKey(const Key('leftoverMeal-1'));
      await tester.scrollUntilVisible(meal, 120,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(); // the row is where the scroll put it
      await tester.tap(meal);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final button = find.byKey(const Key('leftoverChooseAllPhotos'));
      await tester.scrollUntilVisible(button, 120,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(system.picks, [1]);
    });

    testWidgets('with full access, a picker that cannot open from the row '
        'says so; the grid stays', (tester) async {
      dao.put(_meal(1, '13:34', 965, hash: 'orig-hash'));
      final system = FakeSystemPicker(
          broad: true,
          replies: [const SystemPick(SystemPickStatus.unavailable)]);
      await pumpPicker(tester, system);
      await chooseMeal(tester);
      await tester.tap(find.byKey(const Key('leftoverChooseAllPhotos')));
      await tester.pumpAndSettle();
      expect(find.text(AppLocalizationsEn().addPickerUnavailable),
          findsOneWidget);
      expect(find.byKey(const Key('leftoverPhoto-lp1')), findsOneWidget);
    });
  });

  // What is left need not be photographed: how much was eaten is one tap,
  // for a typed or repeated meal as well.
  group('How much did you eat', () {
    Finder ate(String share) => find.byKey(Key('leftoverAte-$share'));
    num kcal() => dao.meals.single.analysis['total_calories'] as num;

    Future<void> open(WidgetTester tester, UiServices services,
        {List<int>? told, Locale? locale}) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => LeftoverScreen(
                          services: services, onDeducted: told?.add))),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
    }

    for (final source in [
      MealSource.appPhoto,
      MealSource.manualText,
      MealSource.appRepeat,
    ]) {
      testWidgets('$source: ½ halves the meal with no AI and no photo, closes '
          'the page, and Undo brings it back', (tester) async {
        final whole = _meal(1, '13:34', 900);
        dao.put(Meal(
            id: 1,
            date: whole.date,
            time: whole.time,
            timestamp: whole.timestamp,
            source: source,
            imageHash: '',
            analysis: whole.analysis));
        final told = <int>[];
        // Not even a photo library: the page was a dead end without one.
        await open(
            tester,
            makeServices(
                dao: dao,
                analyzer: analyzer,
                picker: picker,
                settings: FakeSettings()..aiConsent = {},
                grantPhotoPermission: false),
            told: told);
        for (final share in ['0.25', '${1 / 3}', '0.5', '0.75']) {
          expect(ate(share), findsOneWidget);
        }
        expect(ate('1.0'), findsNothing, reason: 'it is all of it now');
        await tester.tap(ate('0.5'));
        await tester.pumpAndSettle();
        expect(kcal(), 450);
        expect(told, [1]);
        expect(find.byType(LeftoverScreen), findsNothing);
        expect(find.byKey(const Key('aiConsentDialog')), findsNothing);
        expect(analyzer.lastLeftoverCompact, isNull);
        expect(find.byKey(const Key('leftoverShareSnack')), findsOneWidget);
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(kcal(), 900);
        expect(dao.meals.single.analysis.containsKey('leftover'), isFalse);
      });
    }

    for (final (locale, first, second) in [
      ('en', 'Leftovers deducted. Total: 900 → 450 kcal',
          'Leftovers updated. Total: 450 → 675 kcal'),
      // No space after a Chinese full stop.
      ('zh', '已扣除剩菜。总计：900 → 450 千卡', '剩菜扣除已更新。总计：450 → 675 千卡'),
    ]) {
      testWidgets('$locale: the message says it and the new total',
          (tester) async {
        dao.put(_meal(1, '13:34', 900));
        await open(tester,
            makeServices(dao: dao, analyzer: analyzer, picker: picker),
            locale: Locale(locale));
        await tester.tap(ate('0.5'));
        await tester.pumpAndSettle();
        expect(find.text(first), findsOneWidget);
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('leftoverMeal-1')));
        await tester.pumpAndSettle();
        await tester.tap(ate('0.75'));
        await tester.pumpAndSettle();
        expect(find.text(second), findsOneWidget);
      });
    }

    testWidgets('a share said before is marked, and All takes it back',
        (tester) async {
      final handle = tester.ensureSemantics();
      dao.put(_meal(1, '13:34', 900));
      final services =
          makeServices(dao: dao, analyzer: analyzer, picker: picker);
      await open(tester, services);
      await tester.tap(ate('0.25'));
      await tester.pumpAndSettle();
      expect(kcal(), 225);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leftoverMeal-1')));
      await tester.pumpAndSettle();
      expect(
          tester.getSemantics(find.ancestor(
              of: ate('0.25'), matching: find.byType(Semantics)).first),
          isSemantics(isButton: true, isSelected: true, hasTapAction: true));
      await tester.tap(ate('1.0'));
      await tester.pumpAndSettle();
      expect(kcal(), 900, reason: 'the first numbers, exactly');
      handle.dispose();
    });

    testWidgets('a meal changed since: Undo leaves it and says so',
        (tester) async {
      dao.put(_meal(1, '13:34', 900));
      await open(tester,
          makeServices(dao: dao, analyzer: analyzer, picker: picker));
      await tester.tap(ate('0.5'));
      await tester.pumpAndSettle();
      final now = dao.meals.single;
      await dao.updateMealAnalysis(
          1, {...now.analysis, 'total_calories': 500});
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(kcal(), 500);
      expect(find.text(AppLocalizationsEn().usualUndoStale), findsOneWidget);
    });

    testWidgets('a meal deleted meanwhile: said, and nothing is written',
        (tester) async {
      dao.put(_meal(1, '13:34', 900));
      await open(tester,
          makeServices(dao: dao, analyzer: analyzer, picker: picker));
      dao.meals.clear();
      await tester.tap(ate('0.5'));
      await tester.pumpAndSettle();
      expect(find.text(AppLocalizationsEn().leftoverSaveFailed),
          findsOneWidget);
      expect(dao.updates, isEmpty);
    });
  });
}

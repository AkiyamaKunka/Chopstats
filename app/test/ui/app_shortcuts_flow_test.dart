/// The app icon's shortcuts in the app shell (services/app_shortcuts.dart,
/// ui/app.dart): each opens the page its row in the Log button's sheet opens,
/// over Today, on a start and while the app runs. A page is never opened
/// twice, nothing typed or unsaved is lost, the app's own questions come
/// first, and nothing is sent by opening one.
library;

import 'dart:async' show unawaited;
import 'dart:io' show Directory;

import 'package:calorie_tracker/core/mainland_edition.dart'
    show debugMainlandEditionOverride;
import 'package:calorie_tracker/services/app_shortcuts.dart';
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:calorie_tracker/services/backup/backup_prefs.dart';
import 'package:calorie_tracker/services/backup/cloud_backup_channel.dart'
    show CloudState;
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/mainland_notice.dart' show mainlandNotice;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/usual_foods_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:calorie_tracker/ui/widgets/reveal_highlight.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_cloud_transport.dart';
import 'fakes.dart';

const _pages = {
  AppShortcut.photos: AddPhotoScreen,
  AppShortcut.text: AddTextScreen,
  AppShortcut.usual: UsualFoodsScreen,
};

String get _today => isoDate(DateTime.now());

FakeDao _dao() {
  final dao = FakeDao();
  for (var i = 1; i <= 3; i++) {
    dao.seed(foodMeal(
        id: i,
        date: _today,
        time: '0${5 + i}:00 AM',
        items: [foodItem('Meal $i', 300 + i)]));
  }
  return dao;
}

class _App {
  _App({FakeSettings? settings, FakeDao? dao, FakeExecutor? executor, this.now, this.backup})
      : settings = settings ?? FakeSettings(),
        dao = dao ?? _dao(),
        executor = executor ?? FakeExecutor();

  final FakeSettings settings;
  final FakeDao dao;
  final FakeExecutor executor;
  final FakeAnalyzer analyzer = FakeAnalyzer();
  final DateTime Function()? now;
  final BackupCoordinator? backup;
  final MealReveals reveals = MealReveals();
  late final AppShortcuts shortcuts = AppShortcuts(clock: now);

  Future<void> pump(WidgetTester tester, {bool settle = true}) async {
    final usual = await makeUsualFoods(dao, clock: DateTime.now);
    await tester.pumpWidget(CalorieTrackerApp(
        services: UiServices(
      dao: dao,
      analyzer: analyzer,
      executor: executor,
      settings: settings,
      settingsChanges: settings,
      picker: FakePicker(),
      requestPhotoPermission: () async => true,
      usualFoods: usual,
      mealReveals: reveals,
      appShortcuts: shortcuts,
      cloudBackup: backup,
    )));
    if (settle) await tester.pumpAndSettle();
  }

  /// The user touches and holds the icon and picks [shortcut]. The pages may
  /// keep a spinner going, so frames, not a settle.
  Future<void> pick(WidgetTester tester, AppShortcut shortcut) async {
    shortcuts.request(shortcut);
    await _frames(tester);
  }
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

int _tab(WidgetTester tester) => tester
    .widget<NavigationBar>(find.byType(NavigationBar, skipOffstage: false))
    .selectedIndex;

Future<void> _openTab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(
      of: find.byType(NavigationBar), matching: find.text(label)));
  await tester.pumpAndSettle();
}

/// [page] is on top, once, and no other page of a shortcut is open.
void _expectOnly(WidgetTester tester, AppShortcut shortcut, {String? reason}) {
  for (final MapEntry(key: other, value: page) in _pages.entries) {
    expect(find.byType(page, skipOffstage: false),
        other == shortcut ? findsOneWidget : findsNothing,
        reason: reason);
  }
  final page = find.byType(_pages[shortcut]!);
  expect(page, findsOneWidget, reason: reason);
  expect(ModalRoute.of(tester.element(page))!.isCurrent, isTrue,
      reason: reason);
}

void _expectNoPage() {
  for (final page in _pages.values) {
    expect(find.byType(page, skipOffstage: false), findsNothing);
  }
}

final _words = find.byKey(const Key('addTextField'));

void main() {
  for (final shortcut in AppShortcut.values) {
    group(shortcut.name, () {
      testWidgets('that started the app: its page over Today, wherever the '
          'app starts, and Back leads to Today', (tester) async {
        final app = _App();
        app.shortcuts.request(shortcut);
        await app.pump(tester, settle: false);
        await _frames(tester);
        _expectOnly(tester, shortcut);
        expect(_tab(tester), 0);
        expect(app.shortcuts.waiting, isNull);
        expect(find.byKey(const Key('addFromPhotos')), findsNothing,
            reason: "no sheet: the row's page itself");

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        _expectNoPage();
        expect(_tab(tester), 0);
        expect(find.byKey(const Key('addMealFab')), findsOneWidget);
      });

      testWidgets('while the app is open on another tab', (tester) async {
        final app = _App();
        await app.pump(tester);
        await _openTab(tester, 'Settings');
        await app.pick(tester, shortcut);
        _expectOnly(tester, shortcut);
        expect(_tab(tester), 0);
      });

      testWidgets('over a page with nothing to lose (a day of History): that '
          'page closes', (tester) async {
        final app = _App();
        await app.pump(tester);
        await _openTab(tester, 'History');
        // Under the calendar, and on some days behind the tab bar.
        final day = find.byKey(Key('historyDay$_today'));
        await tester.ensureVisible(day);
        await tester.pumpAndSettle();
        await tester.tap(day);
        await tester.pumpAndSettle();
        expect(find.byType(DayDetailScreen), findsOneWidget);

        await app.pick(tester, shortcut);
        _expectOnly(tester, shortcut);
        expect(find.byType(DayDetailScreen, skipOffstage: false), findsNothing);
        expect(_tab(tester), 0);
      });

      testWidgets('picked again while its page is open: still one, the same',
          (tester) async {
        final app = _App();
        await app.pump(tester);
        await app.pick(tester, shortcut);
        final page = tester.state(find.byType(_pages[shortcut]!));
        await app.pick(tester, shortcut);
        await app.pick(tester, shortcut);
        _expectOnly(tester, shortcut);
        expect(tester.state(find.byType(_pages[shortcut]!)), same(page));
        expect(app.shortcuts.waiting, isNull);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        _expectNoPage();
      });

      testWidgets('its page under another one: that one closes, and the same '
          'page is on top again', (tester) async {
        final app = _App();
        await app.pump(tester);
        await app.pick(tester, shortcut);
        final page = tester.state(find.byType(_pages[shortcut]!));
        unawaited(Navigator.of(page.context).push(MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('on top')))));
        await _frames(tester);
        expect(find.text('on top'), findsOneWidget);

        await app.pick(tester, shortcut);
        expect(find.text('on top'), findsNothing);
        _expectOnly(tester, shortcut);
        expect(tester.state(find.byType(_pages[shortcut]!)), same(page));
      });

      testWidgets('nothing set up yet (no key): the page opens, and nothing is '
          'sent or saved', (tester) async {
        final app = _App(settings: FakeSettings(apiKey: ''));
        app.shortcuts.request(shortcut);
        final meals = app.dao.meals.length;
        await app.pump(tester, settle: false);
        await _frames(tester);
        _expectOnly(tester, shortcut);
        expect(app.executor.describedTexts, isEmpty);
        expect(app.analyzer.lastRecentMeals, isNull);
        expect(app.dao.meals, hasLength(meals));
      });
    });
  }

  testWidgets('one after the other: the page of the first closes for the '
      'second', (tester) async {
    final app = _App();
    await app.pump(tester);
    for (final shortcut in [
      AppShortcut.usual,
      AppShortcut.text, // its field has the focus, with nothing typed
      AppShortcut.photos,
      AppShortcut.text,
      AppShortcut.usual,
    ]) {
      await app.pick(tester, shortcut);
      _expectOnly(tester, shortcut, reason: shortcut.name);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    _expectNoPage();
  });

  group('words in Describe a meal', () {
    testWidgets('are kept when it is picked again', (tester) async {
      final app = _App();
      await app.pump(tester);
      await app.pick(tester, AppShortcut.text);
      await tester.enterText(_words, 'a bowl of ramen');
      await tester.pump();
      await app.pick(tester, AppShortcut.text);
      _expectOnly(tester, AppShortcut.text);
      expect(tester.widget<TextField>(_words).controller!.text,
          'a bowl of ramen');
    });

    testWidgets('hold another shortcut back, unasked, and it opens once they '
        'are let go', (tester) async {
      final app = _App();
      await app.pump(tester);
      await app.pick(tester, AppShortcut.text);
      await tester.enterText(_words, 'a bowl of ramen');
      await tester.pump();
      await app.pick(tester, AppShortcut.photos);
      _expectOnly(tester, AppShortcut.text);
      expect(find.byKey(const Key('discardChangesDialog')), findsNothing);
      expect(tester.widget<TextField>(_words).controller!.text,
          'a bowl of ramen');
      expect(app.shortcuts.waiting, AppShortcut.photos);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('discardChangesDiscard')));
      await _frames(tester);
      _expectOnly(tester, AppShortcut.photos);
      expect(app.executor.describedTexts, isEmpty);
    });
  });

  group('Edit meal with unsaved changes', () {
    testWidgets('stays, unasked; the shortcut opens once it is closed',
        (tester) async {
      final app = _App();
      await app.pump(tester);
      await tester.tap(find.byKey(const ValueKey('meal1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('editorCalories')), '650');
      await tester.pump();

      await app.pick(tester, AppShortcut.text);
      expect(find.byType(MealEditorScreen), findsOneWidget);
      expect(find.byKey(const Key('discardChangesDialog')), findsNothing);
      expect(
          tester
              .widget<TextField>(find.byKey(const Key('editorCalories')))
              .controller!
              .text,
          '650');
      _expectNoPage();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('discardChangesDiscard')));
      await _frames(tester);
      expect(find.byType(MealEditorScreen, skipOffstage: false), findsNothing);
      _expectOnly(tester, AppShortcut.text);
    });

    testWidgets('closed more than a minute later: nothing comes up',
        (tester) async {
      var now = DateTime(2026, 8, 3, 12);
      final app = _App(now: () => now);
      await app.pump(tester);
      await tester.tap(find.byKey(const ValueKey('meal1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('editorCalories')), '650');
      await tester.pump();
      await app.pick(tester, AppShortcut.photos);
      now = now.add(AppShortcuts.waitLimit + const Duration(seconds: 1));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('discardChangesDiscard')));
      await _frames(tester);
      _expectNoPage();
      expect(app.shortcuts.waiting, isNull);
    });
  });

  group('a question comes first', () {
    testWidgets("a dialog that is open stays, and the shortcut waits for its "
        'answer', (tester) async {
      final app = _App();
      await app.pump(tester);
      unawaited(showDialog<void>(
          context: tester.element(find.byType(HomeShell)),
          builder: (_) => const AlertDialog(content: Text('A question'))));
      await tester.pumpAndSettle();
      await app.pick(tester, AppShortcut.usual);
      expect(find.text('A question'), findsOneWidget);
      _expectNoPage();
      await tester.binding.handlePopRoute();
      await _frames(tester);
      _expectOnly(tester, AppShortcut.usual);
    });

    testWidgets("the Log button's sheet closes for it, whatever it names",
        (tester) async {
      final app = _App();
      await app.pump(tester);
      await tester.tap(find.byKey(const Key('addMealFab')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addFromText')), findsOneWidget);
      await app.pick(tester, AppShortcut.usual);
      expect(find.byKey(const Key('addFromText'), skipOffstage: false),
          findsNothing);
      _expectOnly(tester, AppShortcut.usual);
      expect(app.shortcuts.waiting, isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      _expectNoPage();
      expect(_tab(tester), 0);
    });

    for (final (answer, key) in [
      ('Allow', 'aiConsentUpdateAllow'),
      ('Not now', 'aiConsentUpdateNotNow'),
    ]) {
      testWidgets('the updated consent text, at a start by a shortcut: '
          '$answer', (tester) async {
        final settings = FakeSettings()
          ..aiConsent = {'gemini'}
          ..aiConsentVersions = {};
        final app = _App(settings: settings);
        app.shortcuts.request(AppShortcut.text);
        await app.pump(tester, settle: false);
        await _frames(tester);
        final update = find.byKey(const Key('aiConsentUpdateDialog'));
        expect(update, findsOneWidget);
        _expectNoPage();

        await tester.tap(find.byKey(Key(key)));
        await _frames(tester);
        expect(update, findsNothing);
        _expectOnly(tester, AppShortcut.text);
        expect(app.executor.describedTexts, isEmpty);
      });
    }
  });

  group('a restore offer of iCloud Backup, raised with a shortcut waiting,',
      () {
    late BackupCoordinator backup;
    final offer = RestoreOfferPrompt(
        BackupCandidate(
            kRecordsFileName,
            BackupHeader(
                kind: BackupKind.records,
                installId: 'fedcba9876543210fedcba9876543210',
                seq: 3,
                meals: 412,
                exportedAt: '2026-11-01T08:00:00.000Z')),
        0);
    final notNow = find.byKey(const Key('backupNotNow'));

    setUp(() async {
      SharedPreferences.setMockInitialValues({BackupPrefs.kNoticeSeen: true});
      backup = BackupCoordinator(
          dao: FakeDao(),
          transport: FakeCloudTransport()..state = CloudState.unavailable,
          prefs: await SharedPreferences.getInstance(),
          tempDir: () async => Directory.systemTemp);
    });

    testWidgets('is asked first, and so is the notice after it; then the page '
        'opens',
        (tester) async {
      final app = _App(backup: backup);
      await app.pump(tester);
      // The shortcut's frame callback comes first, and gives way.
      app.shortcuts.request(AppShortcut.photos);
      backup.prompt.value = offer;
      await _frames(tester);
      expect(notNow, findsOneWidget);
      _expectNoPage();
      await tester.tap(notNow);
      await _frames(tester);
      expect(notNow, findsNothing);
      // The answer raises the other question, the notice: first, too.
      expect(find.byKey(const Key('backupNotice')), findsOneWidget);
      _expectNoPage();
      await tester.tap(find.byKey(const Key('backupNoticeKeep')));
      await _frames(tester);
      _expectOnly(tester, AppShortcut.photos);
      await backup.stop();
    });

    testWidgets('and taken back before it was asked: the page opens',
        (tester) async {
      final app = _App(backup: backup);
      await app.pump(tester);
      app.shortcuts.request(AppShortcut.usual);
      backup.prompt.value = offer;
      WidgetsBinding.instance
          .addPostFrameCallback((_) => backup.prompt.value = null);
      await _frames(tester);
      expect(notNow, findsNothing);
      _expectOnly(tester, AppShortcut.usual);
      await backup.stop();
    });
  });

  for (final (moment, running) in [
    ('at a start', false),
    ('due in the same frame while the app runs', true),
  ]) {
    testWidgets("the mainland edition's first notice, $moment, comes before "
        'the page', (tester) async {
      debugMainlandEditionOverride = !running;
      addTearDown(() => debugMainlandEditionOverride = null);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = FakeSettings(keys: {'qwen': ''})..provider = 'qwen';
      final shortcuts = AppShortcuts();
      if (!running) shortcuts.request(AppShortcut.text);
      await tester.pumpWidget(CalorieTrackerApp(
          services: UiServices(
        dao: _dao(),
        analyzer: FakeAnalyzer(),
        executor: FakeExecutor(),
        settings: settings,
        settingsChanges: settings,
        picker: FakePicker(),
        requestPhotoPermission: () async => true,
        mainlandNotice: mainlandNotice(prefs, setUpKept: () => false),
        mealReveals: MealReveals(),
        appShortcuts: shortcuts,
      )));
      await _frames(tester);
      if (running) {
        expect(find.byKey(const Key('mainlandNotice')), findsNothing);
        shortcuts.request(AppShortcut.text);
        debugMainlandEditionOverride = true;
        await settings.update();
        await _frames(tester);
      }
      expect(find.byKey(const Key('mainlandNotice')), findsOneWidget);
      _expectNoPage();
      await tester.tap(find.byKey(const Key('mainlandNoticeOk')));
      await _frames(tester);
      expect(find.byKey(const Key('mainlandNotice')), findsNothing);
      _expectOnly(tester, AppShortcut.text);
    });
  }

  testWidgets("the mainland edition's first notice, held back by an open page, "
      'comes before the next page', (tester) async {
    debugMainlandEditionOverride = false;
    addTearDown(() => debugMainlandEditionOverride = null);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = FakeSettings(keys: {'qwen': ''})..provider = 'qwen';
    final shortcuts = AppShortcuts();
    await tester.pumpWidget(CalorieTrackerApp(
        services: UiServices(
      dao: _dao(),
      analyzer: FakeAnalyzer(),
      executor: FakeExecutor(),
      settings: settings,
      settingsChanges: settings,
      picker: FakePicker(),
      requestPhotoPermission: () async => true,
      mainlandNotice: mainlandNotice(prefs, setUpKept: () => false),
      mealReveals: MealReveals(),
      appShortcuts: shortcuts,
    )));
    await _frames(tester);
    shortcuts.request(AppShortcut.photos);
    await _frames(tester);
    _expectOnly(tester, AppShortcut.photos);
    debugMainlandEditionOverride = true;
    await settings.update();
    await _frames(tester);
    expect(find.byKey(const Key('mainlandNotice')), findsNothing);
    shortcuts.request(AppShortcut.text);
    await _frames(tester);
    expect(find.byKey(const Key('mainlandNotice')), findsOneWidget);
    _expectNoPage();
    await tester.tap(find.byKey(const Key('mainlandNoticeOk')));
    await _frames(tester);
    _expectOnly(tester, AppShortcut.text);
  });

  testWidgets('Describe a meal opened for another day is not the one the '
      'shortcut means: it closes, and today\'s opens', (tester) async {
    final app = _App();
    await app.pump(tester);
    final now = DateTime.now();
    final yesterday = isoDate(DateTime(now.year, now.month, now.day - 1));
    unawaited(openAddFlow(tester.element(find.byType(HomeShell)),
        UiServices(
          dao: app.dao,
          analyzer: app.analyzer,
          executor: app.executor,
          settings: app.settings,
          picker: FakePicker(),
          requestPhotoPermission: () async => true,
        ),
        day: yesterday));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addFromText')));
    await _frames(tester);
    final other = tester.state(find.byType(AddTextScreen));

    await app.pick(tester, AppShortcut.text);
    _expectOnly(tester, AppShortcut.text);
    expect(tester.state(find.byType(AddTextScreen)), isNot(same(other)));
    expect(tester.widget<AddTextScreen>(find.byType(AddTextScreen)).initialDate,
        isNull);
  });

  testWidgets('My usual foods with a meal logged in it, closed for another '
      'shortcut: the app stays on that one, and does not go to the meal',
      (tester) async {
    // Nothing logged today, so that nothing asks "Log it again?".
    final dao = FakeDao();
    final now = DateTime.now();
    for (final ago in [2, 4]) {
      dao.seed(foodMeal(
          id: ago,
          date: isoDate(DateTime(now.year, now.month, now.day - ago)),
          items: [foodItem('Oatmeal', 320)]));
    }
    final app = _App(dao: dao);
    await app.pump(tester);
    await app.pick(tester, AppShortcut.usual);
    final before = dao.meals.length;
    await tester.tap(find.text('Oatmeal'));
    await _frames(tester);
    expect(dao.meals, hasLength(before + 1), reason: 'logged again');

    await app.pick(tester, AppShortcut.photos);
    await _frames(tester);
    _expectOnly(tester, AppShortcut.photos);
    expect(app.reveals.waiting, isNull);
    expect(
        tester
            .stateList<RevealHighlightState>(
                find.byType(RevealHighlight, skipOffstage: false))
            .where((ring) => ring.lit),
        isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    _expectNoPage();
  });

  testWidgets('a tap on a meal\'s notification and a shortcut together: the '
      'meal is shown, then the page over it', (tester) async {
    final app = _App();
    await app.pump(tester);
    await _openTab(tester, 'Settings');
    app.reveals.request(const MealReveal(3));
    await app.pick(tester, AppShortcut.text);
    await _frames(tester);
    _expectOnly(tester, AppShortcut.text);
    expect(app.reveals.waiting, isNull);
    expect(_tab(tester), 0);
  });
}

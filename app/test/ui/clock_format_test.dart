// Android push (ui lane, sweeps C9/C18): times follow the phone's 12/24-
// hour setting everywhere, as Report Time already did.
// - dayTimeLabel built 'HH:mm' by hand, so Settings showed 'Report Time
//   9:30 PM' above 'Next summary Today 21:30' (UX run screenshot 04).
// - displayClock passed the stored '%I:%M %p' through in English, so meal
//   cards said '04:56 AM' even on a 24-hour phone (screenshot 75).
// - The editor's date pill showed the raw ISO date (screenshot 30).
// Display only: meals.time keeps the server-parity '%I:%M %p' string.
// Chinese stays 24-hour, as before.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/settings/app_language_sync.dart'
    show PhoneSettings;
import 'package:calorie_tracker/ui/app_formats.dart';
import 'package:calorie_tracker/ui/format.dart';
import 'package:calorie_tracker/ui/l10n.dart' show L10nX;
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart' show initializeDateFormatting;

import 'fakes.dart';

void main() {
  final en = AppLocalizationsEn();
  final zh = AppLocalizationsZh();
  final now = DateTime(2026, 7, 17, 9);

  group('dayTimeLabel', () {
    test('12-hour English: h:mm AM/PM, no leading zero', () {
      String l12(DateTime when, {DateTime? at}) =>
          dayTimeLabel(en, when, now: at ?? now, use24h: false);
      expect(l12(DateTime(2026, 7, 17, 21, 30)), 'Today 9:30 PM');
      expect(l12(DateTime(2026, 7, 18, 7)), 'Tomorrow 7:00 AM');
      expect(l12(DateTime(2026, 7, 16, 14, 2)), 'Yesterday 2:02 PM');
      expect(l12(DateTime(2026, 7, 15, 14, 2)), 'Jul 15 2:02 PM');
      expect(l12(DateTime(2026, 7, 17, 12)), 'Today 12:00 PM');
      expect(l12(DateTime(2026, 7, 18, 0, 1), at: DateTime(2026, 7, 17, 23, 59)),
          'Tomorrow 12:01 AM');
    });

    test('24-hour English: HH:mm', () {
      expect(dayTimeLabel(en, DateTime(2026, 7, 17, 21, 30), now: now,
              use24h: true),
          'Today 21:30');
      expect(dayTimeLabel(en, DateTime(2026, 7, 18, 7), now: now, use24h: true),
          'Tomorrow 07:00');
    });

    test('Chinese is 24-hour either way', () {
      for (final use24h in const [true, false]) {
        expect(
            dayTimeLabel(zh, DateTime(2026, 7, 17, 21, 30),
                now: now, use24h: use24h),
            '今天 21:30');
      }
    });

    // Review 2026-11-13: the background scan's pause notice is built in
    // the headless engine, which has no view on screen and reads the
    // platform default (12-hour on Android), not the phone's setting. No
    // view: the 24-hour clock it always had.
    testWidgets('with no view on screen (headless) it stays 24-hour',
        (tester) async {
      addTearDown(
          tester.platformDispatcher.clearAlwaysUse24HourTestValue);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
      tester.view.physicalSize = Size.zero;
      expect(phoneUses24HourClock(), isTrue);
      expect(dayTimeLabel(en, DateTime(2026, 7, 17, 21, 30), now: now),
          'Today 21:30');
      expect(
          autoScanPausedLine(en,
              kind: 'rejectedKey',
              until: DateTime(2026, 7, 18, 7),
              provider: 'gemini',
              serverBackend: 'claude',
              now: now),
          contains('Tomorrow 07:00'));
      tester.view.reset();
      expect(phoneUses24HourClock(), isFalse, reason: 'a view: the phone');
    });

    testWidgets('by default it follows the phone', (tester) async {
      addTearDown(
          tester.platformDispatcher.clearAlwaysUse24HourTestValue);
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
      expect(dayTimeLabel(en, DateTime(2026, 7, 17, 21, 30), now: now),
          'Today 21:30');
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
      expect(dayTimeLabel(en, DateTime(2026, 7, 17, 21, 30), now: now),
          'Today 9:30 PM');
      // The pause footer's 'until' goes the same way.
      expect(
          autoScanPausedLine(en,
              kind: 'rejectedKey',
              until: DateTime(2026, 7, 18, 7),
              provider: 'gemini',
              serverBackend: 'claude',
              now: now),
          contains('Tomorrow 7:00 AM'));
    });
  });

  group('displayClock', () {
    test('English 12-hour: h:mm AM/PM from the stored string', () {
      expect(displayClock('04:56 AM', localeName: 'en', use24h: false),
          '4:56 AM');
      expect(displayClock('12:05 PM', localeName: 'en', use24h: false),
          '12:05 PM');
      expect(displayClock('12:30 AM', localeName: 'en', use24h: false),
          '12:30 AM');
      expect(displayClock('09:30 PM', use24h: false), '9:30 PM');
    });

    test('English 24-hour: HH:mm', () {
      expect(displayClock('04:56 AM', localeName: 'en', use24h: true), '04:56');
      expect(displayClock('12:30 AM', localeName: 'en', use24h: true), '00:30');
      expect(displayClock('09:30 PM', localeName: 'en', use24h: true), '21:30');
    });

    test('Chinese: 24-hour either way', () async {
      await initializeDateFormatting('zh'); // what the app's delegates do
      for (final use24h in const [true, false]) {
        expect(displayClock('09:30 PM', localeName: 'zh', use24h: use24h),
            '21:30');
      }
    });

    test('an unreadable stored clock shows as stored', () {
      for (final use24h in const [true, false]) {
        expect(displayClock('lunch', localeName: 'en', use24h: use24h),
            'lunch');
        expect(displayClock('', localeName: 'en', use24h: use24h), '');
      }
    });

    testWidgets('by default it follows the phone', (tester) async {
      addTearDown(
          tester.platformDispatcher.clearAlwaysUse24HourTestValue);
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
      expect(displayClock('04:56 AM', localeName: 'en'), '04:56');
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
      expect(displayClock('04:56 AM', localeName: 'en'), '4:56 AM');
    });
  });

  // Android QA Q7: a meal time read the switch but did not depend on it,
  // so when Android re-sent it nothing redrew until something else did.
  testWidgets('a meal time redraws when Android re-sends the 12/24-hour '
      'switch', (tester) async {
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
    var builds = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        builds++;
        return Text(context.clock('04:56 AM'));
      }),
    ));
    expect(find.text('4:56 AM'), findsOneWidget);
    final before = builds;
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    // What the re-sent settings bring: the metrics callback, after which
    // MediaQuery carries the new switch.
    tester.platformDispatcher.onMetricsChanged!();
    await tester.pump();
    expect(find.text('04:56'), findsOneWidget);
    expect(builds, before + 1);
  });

  group('the meal editor', () {
    Meal meal() => Meal(
          id: 1,
          date: '2026-07-24',
          time: '01:30 PM',
          timestamp: '2026-07-24T13:30:00.000',
          source: 'app_photo',
          imageHash: 'h1',
          analysis: const {
            'is_food': true,
            'meal_description': 'Chicken salad',
            'total_calories': 450,
          },
        );

    Future<void> pump(WidgetTester tester, {Locale? locale}) async {
      final dao = FakeDao()..seed(meal());
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MealEditorScreen(
            dao: dao,
            meal: dao.meals.first,
            now: () => DateTime(2026, 7, 24, 19, 5)),
      ));
      await tester.pumpAndSettle();
    }

    String pill(WidgetTester tester, String key) => tester
        .widget<Text>(find.descendant(
            of: find.byKey(Key(key)), matching: find.byType(Text)))
        .data!;

    testWidgets('the date pill reads as a date, the time pill as the phone '
        'tells time', (tester) async {
      addTearDown(
          tester.platformDispatcher.clearAlwaysUse24HourTestValue);
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
      await pump(tester);
      expect(pill(tester, 'editorDateButton'), 'Jul 24');
      expect(pill(tester, 'editorTimeButton'), '1:30 PM');

      tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
      await tester.pumpWidget(const SizedBox());
      await pump(tester);
      expect(pill(tester, 'editorTimeButton'), '13:30');
    });

    testWidgets('zh: 7月24日 and 13:30', (tester) async {
      await pump(tester, locale: const Locale('zh'));
      expect(pill(tester, 'editorDateButton'), '7月24日');
      expect(pill(tester, 'editorTimeButton'), '13:30');
    });

    testWidgets('a meal from another year names the year', (tester) async {
      final dao = FakeDao()
        ..seed(Meal(
          id: 2,
          date: '2025-12-31',
          time: '11:00 PM',
          timestamp: '2025-12-31T23:00:00.000',
          source: 'app_manual',
          analysis: const {'is_food': true, 'total_calories': 300},
        ));
      await tester.pumpWidget(MaterialApp(
        home: MealEditorScreen(
            dao: dao,
            meal: dao.meals.first,
            now: () => DateTime(2026, 1, 1, 9)),
      ));
      await tester.pumpAndSettle();
      expect(pill(tester, 'editorDateButton'), 'Dec 31, 2025');
    });
  });

  // The screen the bug was seen on (UX run screenshot 04): Report Time and
  // the next summary under it now say the time the same way.
  group('Settings', () {
    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final now = DateTime.now();
      final slot = DateTime(now.year, now.month, now.day, 21, 30);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SettingsScreen(
            key: UniqueKey(),
            settings: FakeSettings(apiKey: 'k', reportTime: '21:30'),
            analyzer: FakeAnalyzer(),
            dao: FakeDao(),
            requestPhotoPermission: () async => true,
            nextSummaryAt: () async => slot,
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    String rowText(WidgetTester tester, String key) => tester
        .widgetList<Text>(find.descendant(
            of: find.byKey(Key(key)), matching: find.byType(Text)))
        .map((t) => t.data ?? '')
        .join(' | ');

    // Review repro 4: the phone switched to 24-hour while Settings is open.
    // Neither row redraws on the switch alone (Flutter sends no event for
    // it, and Report Time's own MediaQuery reading is no different), so
    // the two never disagree; the next build shows both in 24-hour.
    testWidgets('a switch to 24-hour: the rows never disagree',
        (tester) async {
      addTearDown(
          tester.platformDispatcher.clearAlwaysUse24HourTestValue);
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
      await pump(tester);
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
      await tester.pumpAndSettle();
      final report = rowText(tester, 'reportTimeTile');
      final next = rowText(tester, 'nextSummaryRow');
      expect(
          (report.contains('9:30 PM') && next.contains('Today 9:30 PM')) ||
              (report.contains('21:30') && next.contains('Today 21:30')),
          isTrue,
          reason: 'Report Time "$report" vs Next summary "$next"');
      await pump(tester); // the screen built again (a return to it)
      expect(rowText(tester, 'reportTimeTile'), contains('21:30'));
      expect(rowText(tester, 'nextSummaryRow'), contains('Today 21:30'));
    });

    // Android QA Q7: the switch reached the app only at a restart or a
    // configuration change. MainActivity now hands the FlutterView its
    // configuration again when the setting changes, which re-sends the
    // user settings and then the display metrics, as a rotation does
    // (the metrics callback below); both rows redraw at once.
    testWidgets('a switch to 24-hour reaches both rows as soon as Android '
        're-sends the settings', (tester) async {
      addTearDown(
          tester.platformDispatcher.clearAlwaysUse24HourTestValue);
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
      await pump(tester);
      expect(rowText(tester, 'nextSummaryRow'), contains('Today 9:30 PM'));
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
      tester.platformDispatcher.onMetricsChanged!();
      await tester.pumpAndSettle();
      expect(rowText(tester, 'reportTimeTile'), contains('21:30'));
      expect(rowText(tester, 'nextSummaryRow'), contains('Today 21:30'));
    });

    for (final use24h in const [false, true]) {
      testWidgets('Report Time and Next summary agree '
          '(${use24h ? '24' : '12'}-hour phone)', (tester) async {
        addTearDown(
            tester.platformDispatcher.clearAlwaysUse24HourTestValue);
        tester.platformDispatcher.alwaysUse24HourFormatTestValue = use24h;
        await pump(tester);
        final clock = use24h ? '21:30' : '9:30 PM';
        expect(rowText(tester, 'reportTimeTile'), contains(clock));
        expect(rowText(tester, 'nextSummaryRow'), contains('Today $clock'));
      });
    }
  });

  // Review of PR 79 (F1, F3): once the app has a language of its own,
  // Android 13 and later take the FlutterView's 12/24-hour clock from it
  // (DateFormat.is24HourFormat of the activity, its main locale): a bare
  // 'en' read 12-hour on a British or Chinese phone whose status bar is
  // 24-hour. The app's times follow the phone's own clock, as MainActivity
  // reads it (PhoneSettings.use24HourClock). (Last in this file: the test
  // binding keeps the view's MediaQuery from test to test and reads the
  // switch into it only at a metrics change, so a test that re-sent it
  // leaves the next one's re-send of the same value unseen, the Q7 test's
  // included.)
  group("the phone's own clock, where Android reports it apart", () {
    tearDown(PhoneSettings.reset);

    testWidgets('meal times and Next summary follow it', (tester) async {
      addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
      addTearDown(tester.view.reset);
      // The app's bare 'en': Flutter says 12-hour; the phone, 24-hour.
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
      PhoneSettings.use24HourClock.value = true;
      expect(phoneUses24HourClock(), isTrue);
      expect(displayClock('09:30 PM', localeName: 'en'), '21:30');
      expect(dayTimeLabel(en, DateTime(2026, 7, 17, 21, 30), now: now),
          'Today 21:30');
      PhoneSettings.use24HourClock.value = false;
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
      expect(displayClock('09:30 PM', localeName: 'en'), '9:30 PM');
      // No answer (iOS, Android 12 and lower): Flutter's, as before.
      PhoneSettings.use24HourClock.value = null;
      expect(phoneUses24HourClock(), isTrue);
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
      expect(phoneUses24HourClock(), isFalse);
      // The headless engine keeps its 24-hour clock.
      PhoneSettings.use24HourClock.value = false;
      tester.view.physicalSize = Size.zero;
      expect(phoneUses24HourClock(), isTrue);
    });

    testWidgets("Report Time, its picker's dial and meal times under the "
        "app's MaterialApp follow it; nothing below is built anew",
        (tester) async {
      addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
      // Flutter's clock as the app's bare 'en' gives it: 12-hour. The
      // phone's own: 24-hour.
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
      PhoneSettings.use24HourClock.value = true;
      var inits = 0, wrapperInits = 0;
      await tester.pumpWidget(MaterialApp(
        // Under the scope, as the app's _SystemNavBarStyle is: a widget
        // with state of its own and no key to be moved by.
        builder: (context, child) => PhoneClockScope(
            child: _Kept(onInit: () => wrapperInits++, child: child!)),
        home: _ClockProbe(onInit: () => inits++),
      ));
      // The view's MediaQuery takes Flutter's switch (see above).
      tester.platformDispatcher.onMetricsChanged!();
      await tester.pump();
      expect(find.text('21:30 | 21:30 | true'), findsOneWidget);
      await tester.tap(find.text('pick'));
      await tester.pumpAndSettle();
      expect(find.text('PM'), findsNothing, reason: 'a 24-hour dial');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // No answer (iOS, Android 12 and lower): Flutter's own.
      PhoneSettings.use24HourClock.value = null;
      await tester.pump();
      expect(find.text('9:30 PM | 9:30 PM | false'), findsOneWidget);
      await tester.tap(find.text('pick'));
      await tester.pumpAndSettle();
      expect(find.text('PM'), findsOneWidget, reason: 'a 12-hour dial');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      PhoneSettings.use24HourClock.value = true;
      await tester.pump();
      expect(find.text('21:30 | 21:30 | true'), findsOneWidget);
      expect(inits, 1, reason: 'the screens below keep their state');
      expect(wrapperInits, 1, reason: 'so does what sits under the scope');
    });
  });
}

/// [child] under a state of its own; [onInit] counts its creations.
class _Kept extends StatefulWidget {
  const _Kept({required this.onInit, required this.child});
  final VoidCallback onInit;
  final Widget child;

  @override
  State<_Kept> createState() => _KeptState();
}

class _KeptState extends State<_Kept> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Report Time's way (AppFormats.time), a meal time's (context.clock) and
/// what a time picker reads (MediaQuery), with a button that opens one;
/// [onInit] counts its state's creations.
class _ClockProbe extends StatefulWidget {
  const _ClockProbe({required this.onInit});
  final VoidCallback onInit;

  @override
  State<_ClockProbe> createState() => _ClockProbeState();
}

class _ClockProbeState extends State<_ClockProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          Text('${AppFormats.time(context, const TimeOfDay(hour: 21, minute: 30))}'
              ' | ${context.clock('09:30 PM')}'
              ' | ${MediaQuery.alwaysUse24HourFormatOf(context)}'),
          TextButton(
            onPressed: () => showTimePicker(
                context: context,
                initialTime: const TimeOfDay(hour: 21, minute: 30)),
            child: const Text('pick'),
          ),
        ]),
      );
}

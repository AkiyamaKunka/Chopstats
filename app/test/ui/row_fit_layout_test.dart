/// Row text that must FIT (2026-10-07 testing loop, round 3).
///
/// - The 扣除剩菜 meal picker crammed day + clock, calories and a chevron
///   onto the description's line: the description — the thing that names
///   the meal — got 87 px in Chinese, 20–43 px in English, and 0 px plus
///   a RenderFlex overflow at the largest English text size.
/// - The English API-key page ellipsised four of nine provider names and
///   the Gemini note; the English subscription page cut 'Doubao Agent
///   Plan' / 'Volcengine subscription' and 'Thinking effort' / 'High —
///   most thorough' to fragments.
/// - Round 4 (2026-10-08): with GLM or Doubao active, the English AI
///   provider page cut its 'Subscription' title to 'Subscri…' beside 'GLM
///   Coding Plan' / 'Doubao Agent Plan', and 'Off in Settings' cut the
///   'Background scan' title. The row values are now 'GLM Plan' /
///   'Doubao Plan' and 'Off'.
///
/// - A value that does not fit beside its title now goes under it, and a
///   long title takes a second line, so nothing is cut to '…'. At the
///   default size these rows still are ONE line, which is what the checks
///   below ask for; the larger sizes are in grouped_row_text_sizes_test.
///
/// Both locales, at real phone widths. The picker checks are layout
/// invariants that hold under the test font (the description owns the
/// full cell width; nothing is ellipsised or overflows). Whether a STRING
/// fits depends on the glyphs, so the settings checks load the iPhone's
/// own system fonts (SF + Hiragino, macOS only — skipped elsewhere).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/shared_generated.dart'
    show SharedChain, sharedUsChains;
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart'
    show LookupRecipient, LookupSupport;
import 'package:calorie_tracker/services/photo/background_schedule.dart'
    show BackgroundRefusal, BackgroundSchedule;
import 'package:calorie_tracker/ui/restaurant_assist_controls.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/screens/leftover_flow.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart'
    show ProviderSettingsPage, kApiKeyChoices, kPlanChoices;
import 'package:calorie_tracker/ui/screens/settings/subscription_page.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart' show GroupedRow;
import 'package:calorie_tracker/ui/widgets/meal_card.dart';

import '../support/assist_fixtures.dart';
import 'fakes.dart';

Widget _app(Locale locale, Widget home, {ThemeData? theme}) => MaterialApp(
      locale: locale,
      theme: theme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

void _phone(WidgetTester tester, double width, {double scale = 1.0}) {
  tester.view.physicalSize = Size(width, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  if (scale != 1.0) {
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
}

Meal _meal(int id, DateTime day, String time, num kcal, String desc) => Meal(
      id: id,
      date: isoDate(day),
      time: time,
      timestamp: '${isoDate(day)}T12:00:00',
      source: 'app_watch',
      imageHash: '',
      analysis: {
        'is_food': true,
        'meal_description': desc,
        'total_calories': kcal,
        'food_items': const [],
      },
    );

/// Every text painted inside [row] that ran out of lines, by its text.
List<String> _ellipsised(WidgetTester tester, Finder row) => [
      for (final p in tester.renderObjectList<RenderParagraph>(
          find.descendant(of: row, matching: find.byType(RichText))))
        if (p.didExceedMaxLines) p.text.toPlainText(),
    ];

/// Every text of the settings row [row] that is not on the row's one line
/// in full: cut to '…', on more lines, or (a value) under its title. The
/// last is fine with [valueMayGoUnder].
List<String> _offItsLine(WidgetTester tester, Finder row,
    {bool valueMayGoUnder = false}) {
  final middle = tester.getCenter(row).dy;
  return [
    for (final p in tester.renderObjectList<RenderParagraph>(
        find.descendant(of: row, matching: find.byType(RichText))))
      if (p.size.width < p.getMaxIntrinsicWidth(double.infinity) - 0.5 ||
          !valueMayGoUnder &&
              (p.localToGlobal(p.size.center(Offset.zero)).dy - middle)
                      .abs() >
                  1)
        p.text.toPlainText(),
  ];
}

void main() {
  group('leftover meal picker: the description owns the row', () {
    final now = DateTime.now();
    // The calendar day before, through the constructor: `now.subtract(
    // Duration(days: 1))` is 24 ELAPSED hours, which is still TODAY at 23:xx
    // on the 25-hour day DST ends (and two days back at 00:xx on the day
    // after it starts) — the row would then read "Today".
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    const copy = {
      'zh': (today: '番茄炒蛋盖饭和一碗汤', older: '牛肉面配煎蛋',
          kcal: '千卡', todayWord: '今天', olderWord: '昨天'),
      'en': (today: 'Chicken rice bowl', older: 'Beef noodle soup with egg',
          kcal: 'kcal', todayWord: 'Today', olderWord: 'Yesterday'),
    };

    for (final lang in copy.keys) {
      for (final scale in const [1.0, 1.35]) {
        testWidgets('$lang at ${scale}x on a 390 pt phone', (tester) async {
          final c = copy[lang]!;
          _phone(tester, 390, scale: scale);
          final dao = FakeDao()
            ..put(_meal(1, now, '12:30 PM', 1200, c.today))
            ..put(_meal(2, yesterday, '06:15 PM', 980, c.older));
          await tester.pumpWidget(_app(Locale(lang),
              LeftoverScreen(services: makeServices(dao: dao))));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull,
              reason: 'the old one-line row overflowed at 1.35x in en');

          for (final (id, desc, day, kcal) in [
            (1, c.today, c.todayWord, '1,200'),
            (2, c.older, c.olderWord, '980'),
          ]) {
            final row = find.byKey(Key('leftoverMeal-$id'));
            final title = find.descendant(of: row, matching: find.text(desc));
            expect(title, findsOneWidget);
            // GroupedSection's ONE 16 pt gutter + the row's 16 pt padding,
            // each side: nothing else shares the description's line.
            expect(tester.getSize(title).width, 390 - 4 * 16.0,
                reason: '"$desc" must get the full cell width');
            expect(_ellipsised(tester, row), isEmpty,
                reason: 'neither line of meal $id may be cut');
            // Calories still tell two 午餐 apart — on the second line.
            final detail = find.descendant(
                of: row, matching: find.textContaining(c.kcal));
            expect(detail, findsOneWidget);
            // zh draws it through a span (lib/ui/unit_text.dart); this
            // is what it reads.
            final text = tester.widget<Text>(detail);
            final line = text.data ?? text.textSpan!.toPlainText();
            expect(line, contains(day));
            expect(line, contains(kcal));
            expect(tester.getTopLeft(detail).dy,
                greaterThan(tester.getBottomLeft(title).dy - 0.5),
                reason: 'day · calories sit BELOW the description');
          }
          // Still the tap target the flow tests drive.
          await tester.tap(find.byKey(const Key('leftoverMeal-1')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('leftoverChosenMeal')), findsOneWidget);
        });
      }
    }
  });

  // RC 1.6.0 review: a two-line cap cut the long chain names (Red Robin
  // Gourmet Burgers and Brews, Freddy's Frozen Custard & Steakburgers) to
  // an ellipsis on 320–390 pt phones at the standard sizes. The chip takes
  // the lines its words need — a layout invariant under any font.
  group('the meal card\'s restaurant chip is never cut', () {
    for (final lang in const ['en', 'zh']) {
      for (final (width, scale) in const [
        (320.0, 1.0),
        (320.0, 1.35),
        (375.0, 1.0),
        (375.0, 1.35),
        (390.0, 1.35),
      ]) {
        testWidgets('$lang at $width pt, ${scale}x', (tester) async {
          for (final key in _longChainKeys()) {
            for (final analysis in [appliedBigMac(), suggestedBigMac()]) {
              final chip = await _pumpChip(
                  tester, lang, _asChain(analysis, key), width, scale);
              expect(chip, findsOneWidget);
              expect(_ellipsised(tester, chip), isEmpty,
                  reason: '$key: the chip must read in full');
              expect(tester.getRect(chip).right, lessThanOrEqualTo(width));
              expect(tester.takeException(), isNull, reason: key);
            }
          }
        });
      }
    }
  });

  // ── Settings rows, measured with the iPhone's glyphs ──────────────────
  const sfPath = '/System/Library/Fonts/SFNS.ttf';
  const cjkPath = '/System/Library/Fonts/Hiragino Sans GB.ttc';
  final haveIphoneFonts =
      File(sfPath).existsSync() && File(cjkPath).existsSync();
  final iphoneTheme = ThemeData(
      fontFamily: 'SFTest', fontFamilyFallback: const ['HiraginoTest']);

  Future<void> loadFont(String family, String path) async {
    final loader = FontLoader(family)
      ..addFont(Future.value(
          ByteData.sublistView(File(path).readAsBytesSync())));
    await loader.load();
  }

  group('settings rows fit at the default text size (SF + Hiragino)', () {
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await loadFont('SFTest', sfPath);
      await loadFont('HiraginoTest', cjkPath);
    });

    // 375 pt: the narrowest current iPhone; 390 pt: the common one.
    for (final lang in const ['en', 'zh']) {
      for (final width in const [375.0, 390.0]) {
        testWidgets('API key providers, $lang at $width pt', (tester) async {
          _phone(tester, width);
          await tester.pumpWidget(_app(
              Locale(lang), ApiKeyProviderPage(settings: FakeSettings()),
              theme: iphoneTheme));
          await tester.pumpAndSettle();
          for (final (id, _, _) in kApiKeyChoices) {
            expect(_offItsLine(tester, find.byKey(Key('providerChoice-$id'))),
                isEmpty,
                reason: 'provider row $id must read in full on one line');
          }
          expect(tester.takeException(), isNull);
        });

        for (final effort in const ['', 'low', 'medium', 'high']) {
          testWidgets(
              'subscription plans + effort "$effort", $lang at $width pt',
              (tester) async {
            _phone(tester, width);
            final settings = FakeSettings()
              ..provider = 'server'
              ..serverBackend = 'claude'
              ..serverEffort = effort;
            await tester.pumpWidget(_app(
                Locale(lang), SubscriptionProviderPage(settings: settings),
                theme: iphoneTheme));
            await tester.pumpAndSettle();
            for (final key in [
              for (final (backend, _, _) in kPlanChoices)
                'planChoice-$backend',
              'planModelRow',
              'planEffortRow',
            ]) {
              expect(_offItsLine(tester, find.byKey(Key(key))), isEmpty,
                  reason: '$key must read in full on one line');
            }
            expect(tester.takeException(), isNull);
          });
        }

        // A long value takes the title's room: 'Doubao Agent Plan' cut
        // 'Subscription' to 'Subscri…', 'Off in Settings' cut 'Background
        // scan' (loop find 2026-10-08). They would be a second line now.
        for (final backend in [for (final (b, _, _) in kPlanChoices) b]) {
          testWidgets('active plan "$backend" on the AI provider page and '
              'the root row, $lang at $width pt', (tester) async {
            _phone(tester, width);
            final settings = FakeSettings()
              ..provider = 'server'
              ..serverBackend = backend;
            await tester.pumpWidget(_app(
                Locale(lang),
                ProviderSettingsPage(
                    settings: settings, analyzer: FakeAnalyzer()),
                theme: iphoneTheme));
            await tester.pumpAndSettle();
            for (final key in ['subscriptionTypeRow', 'apiKeyTypeRow']) {
              expect(_offItsLine(tester, find.byKey(Key(key))), isEmpty,
                  reason: '$key must read in full on one line');
            }
            await tester.pumpWidget(_app(
                Locale(lang),
                SettingsScreen(
                  settings: settings,
                  analyzer: FakeAnalyzer(),
                  dao: FakeDao(),
                  requestPhotoPermission: () async => true,
                ),
                theme: iphoneTheme));
            await tester.pumpAndSettle();
            expect(_offItsLine(tester, find.byKey(const Key('aiProviderRow'))),
                isEmpty,
                reason: 'the root AI provider row must read in full on one '
                    'line');
            expect(tester.takeException(), isNull);
          });
        }

        // Design G3: the glasses switch shares its line with a Switch;
        // 'Include Meta glasses photos' was cut here in English.
        testWidgets('the Meta glasses switch row, $lang at $width pt',
            (tester) async {
          _phone(tester, width);
          await tester.pumpWidget(_app(
              Locale(lang),
              SettingsScreen(
                settings: FakeSettings(apiKey: 'k'),
                analyzer: FakeAnalyzer(),
                dao: FakeDao(),
                requestPhotoPermission: () async => true,
              ),
              theme: iphoneTheme));
          await tester.pumpAndSettle();
          final row = find.byKey(const Key('watchGlassesRow'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          expect(_offItsLine(tester, row), isEmpty,
              reason: 'the glasses switch title must read in full on one line');
          expect(tester.takeException(), isNull);
        });

        // The near-copy switch (2026-11-30) shares its line with a Switch
        // too: 'Skip near-copies of a photo' was cut here in English.
        testWidgets('the Skip near-copy photos switch row, $lang at $width pt',
            (tester) async {
          _phone(tester, width);
          await tester.pumpWidget(_app(
              Locale(lang),
              SettingsScreen(
                settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
                analyzer: FakeAnalyzer(),
                dao: FakeDao(),
                requestPhotoPermission: () async => true,
              ),
              theme: iphoneTheme));
          await tester.pumpAndSettle();
          final row = find.byKey(const Key('skipNearCopiesRow'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          expect(_offItsLine(tester, row), isEmpty,
              reason: 'the near-copy switch title must read in full on one '
                  'line');
          expect(tester.takeException(), isNull);
        });

        // Design R7a: the Restaurant nutrition rows. The mode row's title
        // sits beside its value (Off / When unsure / Always), so the English
        // title is the short 'Lookups' ('Nutrition lookup' was cut beside
        // 'When unsure' at 375 pt); the group header says 'Restaurant'. The
        // location row shares its line with a Switch; the paused row
        // carries 'Review'.
        for (final mode in const ['off', 'auto', 'always']) {
          testWidgets('the Restaurant nutrition rows (mode $mode), $lang at '
              '$width pt', (tester) async {
            _phone(tester, width);
            final settings = FakeSettings(apiKey: 'k')
              ..provider = 'anthropic'
              ..restaurantAssist = mode
              ..restaurantAssistConsentAt = DateTime(2026, 10, 1)
              // A consent for another recipient: the paused row shows.
              ..restaurantAssistConsentRecipient = 'openrouter';
            await tester.pumpWidget(_app(
                Locale(lang),
                SettingsScreen(
                  settings: settings,
                  analyzer: FakeAnalyzer(),
                  dao: FakeDao(),
                  requestPhotoPermission: () async => true,
                  restaurantAssist: RestaurantAssistControls(
                    lookupSupport: () => const LookupSupport(
                        supported: true,
                        recipient: LookupRecipient.anthropic,
                        locationAllowed: true),
                    clearLearnedPlaces: () async => true,
                    locationSupported: true,
                  ),
                ),
                theme: iphoneTheme));
            await tester.pumpAndSettle();
            final root = find.byKey(const Key('restaurantRow'));
            await tester.ensureVisible(root);
            await tester.pumpAndSettle();
            expect(_offItsLine(tester, root), isEmpty,
                reason: 'the row on Settings must read in full on one line');
            await tester.tap(root);
            await tester.pumpAndSettle();
            for (final key in [
              'restaurantModeRow',
              if (mode != 'off') ...[
                'restaurantLocationRow',
                'restaurantPausedRow',
              ],
              'clearLearnedPlacesRow',
            ]) {
              final row = find.byKey(Key(key));
              await tester.ensureVisible(row);
              await tester.pumpAndSettle();
              expect(_offItsLine(tester, row), isEmpty,
                  reason: '$key must read in full on one line');
            }
            expect(tester.takeException(), isNull);
          });
        }

        testWidgets('the Restaurant nutrition row, on with a service that has '
            'no lookups, $lang at $width pt', (tester) async {
          _phone(tester, width);
          await tester.pumpWidget(_app(
              Locale(lang),
              SettingsScreen(
                settings: FakeSettings(apiKey: 'k')
                  ..provider = 'gemini'
                  ..restaurantAssist = 'always',
                analyzer: FakeAnalyzer(),
                dao: FakeDao(),
                requestPhotoPermission: () async => true,
                restaurantAssist: RestaurantAssistControls(
                  lookupSupport: () =>
                      const LookupSupport.unsupported('needs_l1'),
                  clearLearnedPlaces: () async => true,
                  locationSupported: true,
                ),
              ),
              theme: iphoneTheme));
          await tester.pumpAndSettle();
          final row = find.byKey(const Key('restaurantRow'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          expect(_offItsLine(tester, row, valueMayGoUnder: true), isEmpty,
              reason: 'the row on Settings must read in full');
          expect(tester.takeException(), isNull);
        });

        // Refresh on, no run yet → 'Not run yet' (a run's time has a test
        // of its own below); off → the remedy, worded per platform: 'Off' /
        // '系统已关闭' on iOS (Background App Refresh), 'Restricted' /
        // '电池受限' on Android (App battery usage, 2026-10-10). Each must
        // leave the 'Background scan' title whole.
        for (final (platform, refreshOn) in const [
          (TargetPlatform.iOS, true),
          (TargetPlatform.iOS, false),
          (TargetPlatform.android, false),
        ]) {
          testWidgets(
              'background scan row (refresh ${refreshOn ? 'on' : 'off'}, '
              '${platform.name}), $lang at $width pt', (tester) async {
            _phone(tester, width);
            await tester.pumpWidget(_app(
                Locale(lang),
                SettingsScreen(
                  settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
                  analyzer: FakeAnalyzer(),
                  dao: FakeDao(),
                  requestPhotoPermission: () async => true,
                  lastBackgroundScan: () async => null,
                  backgroundRefreshEnabled: () async => refreshOn,
                  openSystemSettings: () async {},
                ),
                theme: iphoneTheme));
            await tester.pumpAndSettle();
            final row = find.byKey(const Key('backgroundScanRow'));
            await tester.ensureVisible(row);
            await tester.pumpAndSettle();
            if (!refreshOn) {
              final expected = switch ((platform, lang)) {
                (TargetPlatform.android, 'zh') => '电池受限',
                (TargetPlatform.android, _) => 'Restricted',
                (_, 'zh') => '系统已关闭',
                _ => 'Off',
              };
              expect(
                  find.descendant(of: row, matching: find.text(expected)),
                  findsOneWidget);
            }
            expect(_offItsLine(tester, row), isEmpty,
                reason: 'the background scan row must read in full on one '
                    'line');
            expect(tester.takeException(), isNull);
          }, variant: TargetPlatformVariant.only(platform));
        }

        // The last scan and the next summary are a day and a time. The
        // widest do not fit beside the title in English: 'Yesterday 10:45
        // PM' and 'Dec 28 10:45 PM' cut 'Background scan', 'Tomorrow 10:45
        // PM' cut 'Next summary'. The value then goes under the title, and
        // neither is cut.
        for (final scale in const [1.0, 1.35]) {
          testWidgets('a day and a time in a row, $lang at $width pt, '
              '${scale}x', (tester) async {
            _phone(tester, width, scale: scale);
            tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
            addTearDown(
                tester.platformDispatcher.clearAlwaysUse24HourTestValue);
            final now = DateTime.now();
            DateTime at(int days) =>
                DateTime(now.year, now.month, now.day + days, 22, 45);
            for (final (lastScan, scan) in [
              (at(0), lang == 'zh' ? '今天 22:45' : 'Today 10:45 PM'),
              (at(-1), lang == 'zh' ? '昨天 22:45' : 'Yesterday 10:45 PM'),
              // Last year's: days ago whatever day the test runs.
              (
                DateTime(now.year - 1, 12, 28, 22, 45),
                lang == 'zh' ? '12月28日 22:45' : 'Dec 28 10:45 PM'
              ),
            ]) {
              await tester.pumpWidget(_app(
                  Locale(lang),
                  SettingsScreen(
                    key: UniqueKey(),
                    settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
                    analyzer: FakeAnalyzer(),
                    dao: FakeDao(),
                    requestPhotoPermission: () async => true,
                    lastBackgroundScan: () async => lastScan,
                    backgroundRefreshEnabled: () async => true,
                    nextSummaryAt: () async => at(1),
                  ),
                  theme: iphoneTheme));
              await tester.pumpAndSettle();
              for (final (key, value) in [
                ('backgroundScanRow', scan),
                (
                  'nextSummaryRow',
                  lang == 'zh' ? '明天 22:45' : 'Tomorrow 10:45 PM'
                ),
              ]) {
                final row = find.byKey(Key(key));
                await tester.ensureVisible(row);
                await tester.pumpAndSettle();
                expect(tester.widget<GroupedRow>(row).value, value);
                // The scan's row opens a page, so a chevron takes 26 pt
                // of its line too.
                if (key == 'backgroundScanRow') {
                  expect(
                      find.descendant(
                          of: row,
                          matching: find.byIcon(Icons.chevron_right_rounded)),
                      findsOneWidget);
                }
                expect(_ellipsised(tester, row), isEmpty,
                    reason: '"$value" and its title must read in full');
                // One line each, with the 12 pt between them that
                // GroupedRow leaves, or one under the other.
                Rect of(String text) => tester.getRect(
                    find.descendant(of: row, matching: find.text(text)));
                final t = of(tester.widget<GroupedRow>(row).title);
                final v = of(value);
                expect(v.height, moreOrLessEquals(t.height), reason: value);
                expect(v.left >= t.right + 12 || v.top >= t.bottom, isTrue,
                    reason: '$value: title $t, value $v');
                expect(v.right, lessThanOrEqualTo(width - 2 * 16),
                    reason: value);
              }
              expect(tester.takeException(), isNull);
            }
          }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
        }

        // 2026-11-28: iOS holds no request for the next background scan,
        // so the row says 'Not scheduled' / '未安排' where the last run's
        // time was. The title must still read in full beside it.
        testWidgets('background scan row (not scheduled), $lang at $width pt',
            (tester) async {
          _phone(tester, width);
          await tester.pumpWidget(_app(
              Locale(lang),
              SettingsScreen(
                settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
                analyzer: FakeAnalyzer(),
                dao: FakeDao(),
                requestPhotoPermission: () async => true,
                lastBackgroundScan: () async => DateTime.now(),
                backgroundRefreshEnabled: () async => true,
                backgroundSchedule: () async => BackgroundSchedule(
                    at: DateTime.now(),
                    scheduled: false,
                    refusal: BackgroundRefusal.unavailable),
              ),
              theme: iphoneTheme));
          await tester.pumpAndSettle();
          final row = find.byKey(const Key('backgroundScanRow'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          expect(
              find.descendant(
                  of: row,
                  matching: find.text(lang == 'zh' ? '未安排' : 'Not scheduled')),
              findsOneWidget);
          // With the row's chevron, 'Not scheduled' has no room beside the
          // title at 375 and 390 pt.
          expect(_offItsLine(tester, row, valueMayGoUnder: lang == 'en'),
              isEmpty,
              reason: 'the title and its value must each read in full on one '
                  'line');
          expect(tester.takeException(), isNull);
        }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

        // Round 4b (2026-10-08): a NEW meal's empty macro fields show
        // their labels resting inside a third of the row, and
        // '蛋白质（克）' was cut to '蛋白质（…'. A filled meal floats the
        // labels and never showed it.
        testWidgets('new meal macro labels, $lang at $width pt',
            (tester) async {
          _phone(tester, width);
          await tester.pumpWidget(_app(
              Locale(lang), MealEditorScreen(dao: FakeDao()),
              theme: iphoneTheme));
          await tester.pumpAndSettle();
          for (final key in const [
            'editorCalories',
            'editorProtein',
            'editorCarbs',
            'editorFat',
          ]) {
            expect(_ellipsised(tester, find.byKey(Key(key))), isEmpty,
                reason: '$key label must read in full');
          }
          // The unit moved to a suffix: it shows once there is a number.
          final protein = find.byKey(const Key('editorProtein'));
          await tester.enterText(protein, '125.5');
          await tester.pumpAndSettle();
          expect(
              find.descendant(
                  of: protein,
                  matching: find.text(lang == 'zh' ? '克' : 'g')),
              findsOneWidget);
          expect(_ellipsised(tester, protein), isEmpty);
          // Calories too (2026-10-10): 'Calories (kcal)' was cut at AX5.
          final calories = find.byKey(const Key('editorCalories'));
          await tester.enterText(calories, '450');
          await tester.pumpAndSettle();
          expect(
              find.descendant(
                  of: calories,
                  matching: find.text(lang == 'zh' ? '千卡' : 'kcal')),
              findsOneWidget);
          expect(_ellipsised(tester, calories), isEmpty);
          expect(tester.takeException(), isNull);
        });

        // The restaurant assist (design R7b): the meal card's chip reads
        // in full at the standard sizes — long chain names included — and
        // the editor's answers wrap as buttons, never cut.
        for (final scale in const [1.0, 1.35]) {
          testWidgets('restaurant chip and source card, $lang at $width pt, '
              '${scale}x', (tester) async {
            _phone(tester, width, scale: scale);
            for (final analysis in [
              appliedBigMac(),
              suggestedBigMac(),
              _asChain(suggestedBigMac(), 'buffalo_wild_wings'),
            ]) {
              await tester.pumpWidget(_app(
                  Locale(lang),
                  Scaffold(
                    key: UniqueKey(),
                    body: ListView(children: [
                      MealCard(meal: assistMeal(analysis), assistUnseen: true),
                    ]),
                  ),
                  theme: iphoneTheme));
              await tester.pumpAndSettle();
              expect(_ellipsised(tester, find.byKey(const Key('assistChip'))),
                  isEmpty,
                  reason: 'the chip must read in full');
              expect(tester.takeException(), isNull);
            }
            final dao = FakeDao()..seed(assistMeal(appliedBigMac()));
            await tester.pumpWidget(_app(
                Locale(lang),
                MealEditorScreen(
                  key: UniqueKey(),
                  dao: dao,
                  meal: dao.meals.first,
                  assist: FakeAssist(dao).controls(),
                ),
                theme: iphoneTheme));
            await tester.pumpAndSettle();
            final card = find.byKey(const Key('assistSourceCard'));
            expect(_ellipsised(tester, card), isEmpty);
            expect(tester.getRect(card).right, lessThanOrEqualTo(width));
            expect(tester.takeException(), isNull);
          });
        }
      }

      // RC 1.6.0 review: the long chain names read in full on the iPhone's
      // glyphs, and the chip that wraps for them stays short: three lines
      // on the common phones, four on a 320 pt one.
      for (final scale in const [1.0, 1.35]) {
        testWidgets('restaurant chip, long chain names, $lang at 320–390 pt, '
            '${scale}x', (tester) async {
          for (final width in const [320.0, 375.0, 390.0]) {
            for (final key in _longChainKeys()) {
              for (final analysis in [appliedBigMac(), suggestedBigMac()]) {
                final chip = await _pumpChip(tester, lang,
                    _asChain(analysis, key), width, scale,
                    theme: iphoneTheme);
                final where = '$key at $width pt';
                expect(_ellipsised(tester, chip), isEmpty, reason: where);
                expect(tester.takeException(), isNull, reason: where);
                // The words' paragraph (the store icon is one too).
                final text = tester.renderObject<RenderParagraph>(
                    find.descendant(
                        of: find.descendant(
                            of: chip, matching: find.byType(Text)),
                        matching: find.byType(RichText)));
                // The paragraph's own layout, laid out again to count its
                // lines (RenderParagraph does not expose them).
                final lines = (TextPainter(
                  text: text.text,
                  textDirection: text.textDirection,
                  textScaler: text.textScaler,
                  locale: text.locale,
                  strutStyle: text.strutStyle,
                  textWidthBasis: text.textWidthBasis,
                  textHeightBehavior: text.textHeightBehavior,
                )..layout(maxWidth: text.constraints.maxWidth))
                    .computeLineMetrics()
                    .length;
                // Measured 2026-11-10: at most 3 lines at 375/390 pt; 4 at
                // 320 pt ×1.35 (Red Robin's and Fleming's suggestions).
                expect(lines, lessThanOrEqualTo(width < 375 ? 4 : 3),
                    reason: '$where: "${text.text.toPlainText()}"');
              }
            }
          }
        });
      }
    }
  }, skip: haveIphoneFonts ? false : 'needs the macOS system fonts');
}

/// The chains whose names cut the meal card's chip at two lines (RC 1.6.0
/// review), and the longest English and Chinese names in the table.
List<String> _longChainKeys() {
  int byName(SharedChain a, SharedChain b) => b.name.length - a.name.length;
  int byZh(SharedChain a, SharedChain b) =>
      (b.zhName ?? b.name).length - (a.zhName ?? a.name).length;
  return {
    'red_robin',
    'freddys',
    'cheesecake_factory',
    'buffalo_wild_wings',
    for (final c in ([...sharedUsChains]..sort(byName)).take(3)) c.key,
    for (final c in ([...sharedUsChains]..sort(byZh)).take(2)) c.key,
  }.toList();
}

/// The meal card's restaurant chip for [analysis] at [width] pt and
/// [scale], with the unseen dot (the narrowest the words get).
Future<Finder> _pumpChip(WidgetTester tester, String lang,
    Map<String, dynamic> analysis, double width, double scale,
    {ThemeData? theme}) async {
  _phone(tester, width, scale: scale);
  await tester.pumpWidget(_app(
      Locale(lang),
      Scaffold(
        key: UniqueKey(),
        body: ListView(children: [
          MealCard(meal: assistMeal(analysis), assistUnseen: true),
        ]),
      ),
      theme: theme));
  await tester.pumpAndSettle();
  return find.byKey(const Key('assistChip'));
}

/// [analysis] with its block naming another table chain (a longer name).
Map<String, dynamic> _asChain(Map<String, dynamic> analysis, String key) =>
    Map<String, dynamic>.from(analysis)
      ..['assist'] = {
        ...(analysis['assist'] as Map),
        'chain_key': key,
      };

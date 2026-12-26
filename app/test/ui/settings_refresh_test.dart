/// Run 7, Settings lane: the redesigned Settings root, its sub-pages and
/// sheets, measured with the app's REAL theme (AppTheme via the harness)
/// and, where glyphs matter, the iPhone's own fonts (SF + Hiragino).
///
/// - Root row titles read in full at the default text size.
/// - Fields inside grouped cells draw no outline, enabled or focused (the
///   theme outlines every other field).
/// - The first-run card is a button that opens the AI Provider page.
/// - Stop sharing's confirm is the red destructive action.
/// - The AI consent dialog is the neutral elevated surface, keys intact.
/// - The daily-goal dialog validates instead of silently clearing (B19).
/// - The selection sheets reach their last option at AX5 on an SE (A2).
/// - Limited Photos access is said in the Photos footer (U7).
/// - Import leads with the clipboard; the export file says Chopstats (U20).
/// - The own-server page tells people without a server to go back (U3).
library;

import 'dart:async' show Completer;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart' show SemanticsAction, SemanticsNode;
import 'package:flutter_test/flutter_test.dart';

import 'package:calorie_tracker/core/contracts.dart' show PhotoIntake;
import 'package:calorie_tracker/core/outcome_kind.dart' show AnalysisErrorKind;
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart'
    show LookupRecipient, LookupSupport;
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/watcher.dart'
    show LibraryPhotoIntake;
import 'package:calorie_tracker/services/settings/app_settings.dart'
    show maxDailyGoalKcal;
import 'package:calorie_tracker/ui/ai_consent.dart' show ensureAiConsent;
import 'package:calorie_tracker/ui/restaurant_assist_controls.dart'
    show RestaurantAssistControls;
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/data_section.dart';
import 'package:calorie_tracker/ui/screens/settings/profile_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart';
import 'package:calorie_tracker/ui/screens/settings/subscription_page.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary;
import '../support/app_theme_harness.dart';
import 'fakes.dart';

/// Dynamic Type AX5 on iOS: 53 pt body over 17.
const double _ax5 = 53 / 17;

/// Every text painted inside [scope] that ran out of lines.
List<String> _ellipsised(WidgetTester tester, Finder scope) => [
  for (final p in tester.renderObjectList<RenderParagraph>(
    find.descendant(of: scope, matching: find.byType(RichText)),
  ))
    if (p.didExceedMaxLines) p.text.toPlainText(),
];

/// Photos access as a fake: only [hasFullAccess] is answered — anything
/// else the screen might call would be a bug in the probe (it must never
/// read assets), and fails loudly.
class _AccessLibrary implements PhotoLibrary {
  _AccessLibrary({required this.full});
  bool full;
  int calls = 0;

  @override
  Future<bool> hasFullAccess() async {
    calls++;
    return full;
  }

  @override
  Future<bool> requestPermission() async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// The Settings tab as the shell hosts it (inside a Scaffold, for its
/// snackbars).
Widget _settings(
  FakeSettings s, {
  PhotoLibrary? library,
  RestaurantAssistControls? restaurantAssist,
  Future<void> Function()? openSystemSettings,
  PhotoIntake? photoIntake,
}) => Scaffold(
  body: SettingsScreen(
    settings: s,
    analyzer: FakeAnalyzer(),
    dao: FakeDao(),
    photoIntake: photoIntake,
    requestPhotoPermission: () async => true,
    openSystemSettings: openSystemSettings,
    photoLibrary: library,
    lastBackgroundScan: () async => DateTime(2026, 10, 30, 14, 2),
    backgroundRefreshEnabled: () async => true,
    nextSummaryAt: () async => DateTime(2026, 10, 31, 21),
    restaurantAssist: restaurantAssist,
  ),
);

/// Scrolls the page's list until [target] is built and on screen (the
/// Settings list builds its rows lazily). At AX5 without the iPhone fonts
/// (CI) the list is about 13,000 px tall, and Android's clamping physics
/// glide less per drag than the iOS bounce did, so allow more drags.
Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
    maxScrolls: 200,
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadIphoneFonts);

  group('root rows read in full at 1.0x (SF + Hiragino)', () {
    for (final lang in const ['en', 'zh']) {
      for (final width in const [375.0, 390.0]) {
        testWidgets('$lang at $width pt', (tester) async {
          final s = FakeSettings(apiKey: 'k', watcherEnabled: true)
            ..calorieGoal = 20000
            ..dietaryProfile = 'vegetarian';
          await pumpApp(
            tester,
            _settings(s),
            size: Size(width, 3200),
            locale: Locale(lang),
          );
          final rows = find.byType(GroupedRow);
          expect(rows, findsWidgets);
          expect(_ellipsised(tester, find.byType(SettingsScreen)), isEmpty);
          // The goal reads like every other number in the app.
          expect(find.textContaining('20,000'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }, skip: !haveIphoneFonts);
      }
    }
  });

  // 'Allow notif / ications'.
  for (final lang in const ['en', 'zh']) {
    for (final width in const [320.0, 375.0, 390.0]) {
      testWidgets('$lang at $width pt, the largest text: the notifications '
          'button breaks no word', (tester) async {
        await pumpApp(
          tester,
          Scaffold(
            body: SettingsScreen(
              settings: FakeSettings(apiKey: 'k'),
              analyzer: FakeAnalyzer(),
              dao: FakeDao(),
              requestPhotoPermission: () async => true,
              notificationsEnabled: () async => false,
              openSystemSettings: () async {},
            ),
          ),
          size: Size(width, 844),
          locale: Locale(lang),
          scale: _ax5,
        );
        final button = find.byKey(const Key('notificationsOffOpenSettings'));
        await _scrollTo(tester, button);
        final label = tester.renderObject<RenderParagraph>(
          find.descendant(of: button, matching: find.byType(RichText)),
        );
        expect(
          label.size.width,
          greaterThanOrEqualTo(label.getMinIntrinsicWidth(double.infinity)),
          reason: '${label.size.width} for "${label.text.toPlainText()}"',
        );
        expect(tester.takeException(), isNull);
      }, skip: !haveIphoneFonts);
    }
  }

  group('fields inside grouped cells draw no outline', () {
    InputDecoration decorationOf(WidgetTester tester, Key key) => tester
        .widget<InputDecorator>(
          find.descendant(
            of: find.byKey(key),
            matching: find.byType(InputDecorator),
          ),
        )
        .decoration;

    Future<void> expectBorderless(
      WidgetTester tester,
      Key key, {
      bool focus = true,
    }) async {
      final before = decorationOf(tester, key);
      expect(before.enabledBorder, InputBorder.none, reason: '$key enabled');
      expect(before.focusedBorder, InputBorder.none, reason: '$key focused');
      expect(before.filled, isFalse, reason: '$key fill');
      if (!focus) return;
      await tester.tap(find.byKey(key));
      await tester.pump();
      final focused = decorationOf(tester, key);
      expect(
        focused.focusedBorder,
        InputBorder.none,
        reason: '$key while focused',
      );
      // The decorator really paints the focused border it was given.
      final decorator = tester.widget<InputDecorator>(
        find.descendant(
          of: find.byKey(key),
          matching: find.byType(InputDecorator),
        ),
      );
      expect(decorator.isFocused, isTrue);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
    }

    for (final dark in const [false, true]) {
      final mode = dark ? 'dark' : 'light';
      testWidgets('API key, model picker and custom model ($mode)', (
        tester,
      ) async {
        final s = FakeSettings(apiKey: 'k', model: 'my-own-model');
        await pumpApp(
          tester,
          ApiKeyProviderPage(settings: s),
          size: const Size(390, 1600),
          brightness: dark ? Brightness.dark : Brightness.light,
        );
        await expectBorderless(tester, const Key('apiKeyField'));
        await expectBorderless(tester, const Key('modelPicker'), focus: false);
        await expectBorderless(tester, const Key('modelField'));
      });

      testWidgets('server address and upload key ($mode)', (tester) async {
        final s = FakeSettings(apiKey: 'k')
          ..provider = 'server'
          ..serverBackend = 'claude';
        await pumpApp(
          tester,
          SubscriptionProviderPage(settings: s),
          size: const Size(390, 1600),
          brightness: dark ? Brightness.dark : Brightness.light,
        );
        await expectBorderless(tester, const Key('serverUrlField'));
        await expectBorderless(tester, const Key('serverUploadKeyField'));
      });

      testWidgets('dietary profile ($mode)', (tester) async {
        await pumpApp(
          tester,
          ProfileSettingsPage(settings: FakeSettings()),
          brightness: dark ? Brightness.dark : Brightness.light,
        );
        await expectBorderless(tester, const Key('dietaryProfileField'));
      });
    }
  });

  // Show key turned obscureText off, and Android only sets its
  // no-suggestions/password input flags while a field is obscured or has
  // suggestions off: Gboard offered suggestions and could learn the key
  // (run-7 review UIS-2).
  testWidgets('Show key keeps keyboard suggestions and learning off', (
    tester,
  ) async {
    await pumpApp(
      tester,
      ApiKeyProviderPage(settings: FakeSettings(apiKey: 'k')),
      size: const Size(390, 1600),
    );
    EditableText field() => tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('apiKeyField')),
            matching: find.byType(EditableText),
          ),
        );
    expect(field().obscureText, isTrue);
    await tester.tap(find.byKey(const Key('apiKeyVisibility')));
    await tester.pump();
    expect(field().obscureText, isFalse, reason: 'the key is shown');
    expect(field().enableSuggestions, isFalse);
    expect(field().enableIMEPersonalizedLearning, isFalse);
    expect(field().autocorrect, isFalse);
  });

  group('first-run card', () {
    for (final lang in const ['en', 'zh']) {
      testWidgets('$lang: a button that opens the page the key goes into', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final l = lookupAppLocalizations(Locale(lang));
        await pumpApp(
          tester,
          _settings(FakeSettings(apiKey: '')),
          size: const Size(375, 1400),
          locale: Locale(lang),
        );
        final card = find.byKey(const Key('firstRunCard'));
        expect(card, findsOneWidget);
        expect(find.text(l.settingsWelcomeTitle), findsOneWidget);
        final node = tester.getSemantics(
          find.descendant(of: card, matching: find.byType(Semantics)).first,
        );
        expect(node.flagsCollection.isButton, isTrue);
        expect(node.label, contains(l.settingsWelcomeTitle));

        await tester.tap(card);
        await tester.pumpAndSettle();
        expect(find.byType(ApiKeyProviderPage), findsOneWidget);
        expect(find.byKey(const Key('apiKeyGet')), findsOneWidget);
        expect(find.byKey(const Key('apiKeyPaste')), findsOneWidget);
        handle.dispose();
      });
    }

    // The card itself opens the page the key goes into, so its copy must
    // not still send the user to a row below it (run-7 E2E-5), nor to Test
    // This Provider on another page: the key is checked where it is pasted.
    testWidgets('the body does not point at a row below the card', (
      tester,
    ) async {
      final en = lookupAppLocalizations(const Locale('en'));
      final zh = lookupAppLocalizations(const Locale('zh'));
      for (final body in [en.settingsWelcomeBody, en.settingsWelcomeBodyPlay]) {
        expect(body, isNot(contains('below')));
        expect(body, isNot(contains('Test This Provider')));
        expect(body, contains('a kind of password'));
      }
      for (final body in [zh.settingsWelcomeBody, zh.settingsWelcomeBodyPlay]) {
        expect(body, isNot(contains('下方')));
        expect(body, isNot(contains('测试当前服务')));
        expect(body, contains('Key 是否有效'));
      }
    });

    testWidgets('the title no longer promises "one step"', (tester) async {
      final en = lookupAppLocalizations(const Locale('en'));
      expect(en.settingsWelcomeTitle, isNot(contains('one step')));
      expect(en.settingsWelcomeTitle, 'Set up AI to start logging');
    });

    testWidgets('at AX5 on an SE the text takes the whole card', (
      tester,
    ) async {
      await pumpApp(
        tester,
        _settings(FakeSettings(apiKey: '')),
        size: const Size(375, 667),
        scale: _ax5,
        locale: const Locale('zh'),
      );
      expect(tester.takeException(), isNull);
      final card = tester.getRect(find.byKey(const Key('firstRunCard')));
      final title = tester.getRect(
        find.text(
          lookupAppLocalizations(const Locale('zh')).settingsWelcomeTitle,
        ),
      );
      // The card's key is on its margin box: 16 gutter + 16 padding.
      expect(
        title.left - card.left,
        32,
        reason: 'no badge column beside the text at AX5',
      );
    });
  });

  group('Stop sharing', () {
    for (final dark in const [false, true]) {
      testWidgets('the confirm is the danger action '
          '(${dark ? 'dark' : 'light'})', (tester) async {
        await pumpApp(
          tester,
          _settings(
            FakeSettings(
              apiKey: 'k',
              watcherEnabled: true,
              watcherDisclosureSeen: true,
            ),
          ),
          size: const Size(390, 1600),
          brightness: dark ? Brightness.dark : Brightness.light,
        );
        await tester.tap(find.byKey(const Key('aiStopSharingRow')));
        await tester.pumpAndSettle();
        final dialog = tester.widget<AlertDialog>(
          find.byKey(const Key('aiStopSharingDialog')),
        );
        expect(dialog.scrollable, isTrue);
        final colors = dark ? AppColors.dark : AppColors.light;
        final label = tester.widget<Text>(
          find.descendant(
            of: find.byKey(const Key('aiStopSharingConfirm')),
            matching: find.byType(Text),
          ),
        );
        final style = DefaultTextStyle.of(
          tester.element(find.text(label.data!)),
        ).style;
        expect(style.color, colors.danger);
      });
    }
  });

  group('AI consent dialog restyles through the theme only', () {
    for (final dark in const [false, true]) {
      testWidgets(dark ? 'dark' : 'light', (tester) async {
        final s = FakeSettings(apiKey: 'k')..aiConsent = {};
        late BuildContext ctx;
        await pumpApp(
          tester,
          Scaffold(
            body: Builder(
              builder: (c) {
                ctx = c;
                return const SizedBox.expand();
              },
            ),
          ),
          brightness: dark ? Brightness.dark : Brightness.light,
        );
        final result = ensureAiConsent(ctx, s);
        await tester.pumpAndSettle();
        final dialog = find.byKey(const Key('aiConsentDialog'));
        expect(dialog, findsOneWidget);
        expect(find.byKey(const Key('aiConsentNotNow')), findsOneWidget);
        expect(find.byKey(const Key('aiConsentAllow')), findsOneWidget);
        final surface = tester.widget<Material>(
          find.descendant(of: dialog, matching: find.byType(Material)).first,
        );
        expect(
          surface.color,
          dark ? const Color(0xFF2C2C2E) : const Color(0xFFFFFFFF),
        );
        await tester.tap(find.byKey(const Key('aiConsentAllow')));
        await tester.pumpAndSettle();
        expect(await result, isTrue);
      });
    }
  });

  group('daily goal dialog (B19)', () {
    Future<FakeSettings> openGoal(WidgetTester tester, String lang) async {
      final s = FakeSettings(apiKey: 'k')..calorieGoal = 1800;
      await pumpApp(
        tester,
        _settings(s),
        size: const Size(390, 1600),
        locale: Locale(lang),
      );
      await _scrollTo(tester, find.byKey(const Key('calorieGoalTile')));
      await tester.tap(find.byKey(const Key('calorieGoalTile')));
      await tester.pumpAndSettle();
      return s;
    }

    Future<void> save(WidgetTester tester, String text) async {
      await tester.enterText(find.byKey(const Key('calorieGoalField')), text);
      await tester.tap(find.byKey(const Key('calorieGoalSave')));
      await tester.pumpAndSettle();
    }

    test('the cap is the store\'s', () {
      expect(maxDailyGoalKcal, 20000);
    });

    for (final lang in const ['en', 'zh']) {
      final l = lookupAppLocalizations(Locale(lang));
      final error = l.goalInvalid('20,000');

      testWidgets('$lang: out of range or not whole stays open with a reason', (
        tester,
      ) async {
        final s = await openGoal(tester, lang);
        for (final bad in const ['25000', '1800.5', '0', '-5', 'abc']) {
          await save(tester, bad);
          expect(
            find.byKey(const Key('calorieGoalField')),
            findsOneWidget,
            reason: '"$bad" keeps the dialog open',
          );
          expect(find.text(error), findsOneWidget, reason: bad);
          expect(s.calorieGoal, 1800, reason: '"$bad" saves nothing');
        }
        // Typing again clears the complaint.
        await tester.enterText(find.byKey(const Key('calorieGoalField')), '2');
        await tester.pump();
        expect(find.text(error), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$lang: grouping separators are fine', (tester) async {
        final s = await openGoal(tester, lang);
        await save(tester, '2,000');
        expect(find.byKey(const Key('calorieGoalField')), findsNothing);
        expect(s.calorieGoal, 2000);
        expect(find.textContaining('2,000'), findsOneWidget);
        await tester.tap(find.byKey(const Key('calorieGoalTile')));
        await tester.pumpAndSettle();
        await save(tester, '2 100');
        expect(s.calorieGoal, 2100);
      });

      // The number pad types the phone region's digits: '٢٠٠٠' where the
      // numbers are Arabic-Indic. The meal editor reads those
      // (normalizeTypedNumber); the dialog took only 0-9 (r171 C19).
      testWidgets('$lang: the digits a region\'s number pad types are fine', (
        tester,
      ) async {
        final s = await openGoal(tester, lang);
        for (final (typed, goal) in const [
          ('٢٠٠٠', 2000), // Arabic-Indic
          ('۲۱۰۰', 2100), // Extended Arabic-Indic (Persian)
          ('२२००', 2200), // Devanagari
          ('２，３００', 2300), // full-width, with its comma
          ('٢٬٤٠٠', 2400), // the Arabic thousands separator
        ]) {
          await save(tester, typed);
          expect(
            find.byKey(const Key('calorieGoalField')),
            findsNothing,
            reason: '"$typed" saves',
          );
          expect(s.calorieGoal, goal, reason: typed);
          await tester.tap(find.byKey(const Key('calorieGoalTile')));
          await tester.pumpAndSettle();
        }
        // Still a whole number: the Arabic decimal mark is no way round it.
        for (final bad in const ['١٨٠٠٫٥', '１８００．５']) {
          await save(tester, bad);
          expect(find.text(error), findsOneWidget, reason: bad);
          expect(s.calorieGoal, 2400, reason: '"$bad" saves nothing');
        }
      });

      testWidgets('$lang: empty or Clear clears', (tester) async {
        final s = await openGoal(tester, lang);
        await save(tester, '');
        expect(s.calorieGoal, 0);
        expect(
          find.descendant(
            of: find.byKey(const Key('calorieGoalTile')),
            matching: find.text(l.goalNotSet),
          ),
          findsOneWidget,
        );
        s.calorieGoal = 1800;
        await tester.tap(find.byKey(const Key('calorieGoalTile')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('calorieGoalClear')));
        await tester.pumpAndSettle();
        expect(s.calorieGoal, 0);
      });
    }
  });

  group('selection sheets at AX5 on an SE (A2)', () {
    Future<void> pumpSe(
      WidgetTester tester,
      Widget home, {
      String lang = 'en',
      bool dark = false,
    }) => pumpApp(
      tester,
      home,
      size: const Size(375, 667),
      scale: _ax5,
      locale: Locale(lang),
      brightness: dark ? Brightness.dark : Brightness.light,
      padding: const EdgeInsets.only(top: 20),
    );

    Future<void> pickLast(WidgetTester tester, Key opener, Key last) async {
      await _scrollTo(tester, find.byKey(opener));
      await tester.tap(find.byKey(opener));
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'the sheet overflowed before the last option',
      );
      await tester.ensureVisible(find.byKey(last));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(last));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    for (final lang in const ['en', 'zh']) {
      testWidgets('$lang: Language reaches 中文', (tester) async {
        final s = FakeSettings(apiKey: 'k');
        await pumpSe(tester, _settings(s), lang: lang, dark: lang == 'zh');
        await pickLast(
          tester,
          const Key('languageRow'),
          const Key('language-zh'),
        );
        expect(s.appLanguage, 'zh');
      });
    }

    testWidgets('en: Units reaches Imperial', (tester) async {
      final s = FakeSettings(apiKey: 'k');
      await pumpSe(tester, _settings(s));
      await pickLast(
        tester,
        const Key('unitsRow'),
        const Key('units-imperial'),
      );
      expect(s.units, 'imperial');
    });

    for (final lang in const ['en', 'zh']) {
      testWidgets('$lang: the lookback sheet reaches its Set button', (
        tester,
      ) async {
        final s = FakeSettings(apiKey: 'k');
        await pumpSe(tester, _settings(s), lang: lang);
        await _scrollTo(
          tester,
          find.text(lookupAppLocalizations(Locale(lang)).settingsRowLookback),
        );
        await tester.tap(
          find.text(lookupAppLocalizations(Locale(lang)).settingsRowLookback),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('lookbackSlider')), findsOneWidget);
        await tester.ensureVisible(find.byKey(const Key('lookbackSetButton')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('lookbackSetButton')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('lookbackSlider')), findsNothing);
        expect(s.lookbackDays, 2);
      });
    }

    for (final (key, last) in const [
      ('planModelRow', 'plan-model-haiku'),
      ('planEffortRow', 'plan-effort-high'),
    ]) {
      testWidgets('own server: $key reaches $last', (tester) async {
        final s = FakeSettings(apiKey: 'k')
          ..provider = 'server'
          ..serverBackend = 'claude';
        await pumpSe(tester, SubscriptionProviderPage(settings: s));
        await pickLast(tester, Key(key), Key(last));
        expect(
          key == 'planModelRow' ? s.serverModel : s.serverEffort,
          last.split('-').last,
        );
      });
    }
  });

  group('checkmark sheets', () {
    testWidgets('the current choice is checked and announced selected', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final s = FakeSettings(apiKey: 'k')..appLanguage = 'en';
      await pumpApp(tester, _settings(s), size: const Size(390, 1600));
      await _scrollTo(tester, find.byKey(const Key('languageRow')));
      await tester.tap(find.byKey(const Key('languageRow')));
      await tester.pumpAndSettle();
      for (final (value, selected) in const [
        ('system', false),
        ('en', true),
        ('zh', false),
      ]) {
        final row = find.byKey(Key('language-$value'));
        expect(
          find.descendant(of: row, matching: find.byIcon(Icons.check_rounded)),
          selected ? findsOneWidget : findsNothing,
        );
        expect(
          find.descendant(
            of: row,
            matching: find.byIcon(Icons.chevron_right_rounded),
          ),
          findsNothing,
          reason: 'a choice is not a disclosure',
        );
        final node = tester.getSemantics(row);
        expect(
          node.flagsCollection.isSelected,
          selected ? Tristate.isTrue : isNot(Tristate.isTrue),
        );
      }
      handle.dispose();
    });

    // The AI provider, the own server's plan and the restaurant mode are
    // checkmark lists too, and the AI Provider page checks the connection
    // type in use. Their check was a bare icon, so a screen reader read
    // every row alike: nobody could hear which one was current.
    Finder checkIn(Finder row) => find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (w) =>
            w is Icon &&
            (w.icon == Icons.check_rounded || w.icon == Icons.check),
      ),
    );

    /// The row keyed [current] is checked and announced selected, on the
    /// row's own node (the button read with its title); the others are
    /// neither. [rows]: key → title.
    void expectCurrent(
      WidgetTester tester,
      Map<String, String> rows, {
      required String? current,
    }) {
      for (final MapEntry(key: key, value: title) in rows.entries) {
        final row = find.byKey(Key(key));
        final selected = key == current;
        expect(
          checkIn(row),
          selected ? findsOneWidget : findsNothing,
          reason: key,
        );
        final node = tester.getSemantics(row);
        expect(node.label, contains(title), reason: key);
        expect(node.flagsCollection.isButton, isTrue, reason: key);
        expect(
          node.flagsCollection.isSelected,
          selected ? Tristate.isTrue : isNot(Tristate.isTrue),
          reason: key,
        );
      }
    }

    testWidgets('the AI provider list announces the provider in use', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final s = FakeSettings(apiKey: 'k')..provider = 'deepseek';
      await pumpApp(
        tester,
        ApiKeyProviderPage(settings: s),
        size: const Size(390, 1600),
      );
      final rows = {
        for (final (id, name, _) in kApiKeyChoices) 'providerChoice-$id': name,
      };
      expectCurrent(tester, rows, current: 'providerChoice-deepseek');
      handle.dispose();
    });

    for (final (provider, current) in const [
      ('server', 'planChoice-glm'),
      ('gemini', null), // the API key type is in use: no plan is current
    ]) {
      testWidgets('the own server plans announce the plan in use '
          '(provider $provider)', (tester) async {
        final handle = tester.ensureSemantics();
        final l = lookupAppLocalizations(const Locale('en'));
        final s = FakeSettings(apiKey: 'k')
          ..provider = provider
          ..serverBackend = 'glm';
        await pumpApp(
          tester,
          SubscriptionProviderPage(settings: s),
          size: const Size(390, 1600),
        );
        final rows = {
          for (final (backend, _, _) in kPlanChoices)
            'planChoice-$backend': serverPlanName(l, backend),
        };
        expectCurrent(tester, rows, current: current);
        handle.dispose();
      });
    }

    testWidgets('the restaurant mode sheet announces the mode in use', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final l = lookupAppLocalizations(const Locale('en'));
      final s = FakeSettings(apiKey: 'k')
        ..provider = 'anthropic'
        ..restaurantAssist = 'auto'
        ..restaurantAssistConsentAt = DateTime(2026, 10, 1)
        ..restaurantAssistConsentRecipient = 'anthropic';
      await pumpApp(
        tester,
        _settings(
          s,
          restaurantAssist: RestaurantAssistControls(
            lookupSupport: () => const LookupSupport(
              supported: true,
              recipient: LookupRecipient.anthropic,
              locationAllowed: true,
            ),
            clearLearnedPlaces: () async => true,
          ),
        ),
        size: const Size(390, 1600),
      );
      await _scrollTo(tester, find.byKey(const Key('restaurantRow')));
      await tester.tap(find.byKey(const Key('restaurantRow')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('restaurantModeRow')));
      await tester.pumpAndSettle();
      expectCurrent(tester, {
        'restaurantMode-off': l.restaurantModeOff,
        'restaurantMode-auto': l.restaurantModeAuto,
        'restaurantMode-always': l.restaurantModeAlways,
      }, current: 'restaurantMode-auto');
      handle.dispose();
    });

    for (final server in const [false, true]) {
      testWidgets('the AI Provider page announces the connection type in '
          'use (${server ? 'own server' : 'API key'})', (tester) async {
        final handle = tester.ensureSemantics();
        final l = lookupAppLocalizations(const Locale('en'));
        final s = FakeSettings(apiKey: 'k');
        if (server) {
          s
            ..provider = 'server'
            ..serverBackend = 'claude';
        }
        await pumpApp(
          tester,
          ProviderSettingsPage(settings: s, analyzer: FakeAnalyzer()),
          size: const Size(390, 1600),
        );
        expectCurrent(tester, {
          'apiKeyTypeRow': l.typeApiKey,
          'subscriptionTypeRow': l.typeSubscription,
        }, current: server ? 'subscriptionTypeRow' : 'apiKeyTypeRow');
        handle.dispose();
      });
    }

    testWidgets('the lookback slider sets the window', (tester) async {
      final s = FakeSettings(apiKey: 'k');
      await pumpApp(tester, _settings(s), size: const Size(390, 1600));
      final l = lookupAppLocalizations(const Locale('en'));
      await tester.tap(find.text(l.settingsRowLookback));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('lookbackValue')), findsOneWidget);
      await tester.drag(
        find.byKey(const Key('lookbackSlider')),
        const Offset(400, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text(l.lookbackDays(30)), findsWidgets);
      await tester.tap(find.byKey(const Key('lookbackSetButton')));
      await tester.pumpAndSettle();
      expect(s.lookbackDays, 30);
    });

    // Setting more days sends the photos of the added days at once, not
    // only at the next return to the app, and the sheet says so before Set.
    //
    // The days are set on the slider itself: an iPhone's takes a drag only
    // where its thumb is.
    Future<void> setLookback(WidgetTester tester, int days) async {
      final l = lookupAppLocalizations(const Locale('en'));
      await tester.tap(find.text(l.settingsRowLookback));
      await tester.pumpAndSettle();
      tester
          .widget<Slider>(find.byKey(const Key('lookbackSlider')))
          .onChanged!(days.toDouble());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('lookbackSetButton')));
      await tester.pumpAndSettle();
    }

    Future<FakeIntake> setDays(
      WidgetTester tester,
      FakeSettings s,
      int days,
    ) async {
      final intake = FakeIntake();
      await pumpApp(
        tester,
        _settings(s, photoIntake: intake),
        size: const Size(390, 1600),
      );
      await setLookback(tester, days);
      return intake;
    }

    const longer = 30;
    const shorter = 1;

    // With the real intake: it decides which photos a scan goes over.
    testWidgets('a longer lookback scans the days just set at once; fewer '
        'days set meanwhile leave out the older photos again', (tester) async {
      final s = FakeSettings(
        apiKey: 'k',
        watcherEnabled: true,
        lookbackDays: 2,
      );
      final library = FakePhotoLibrary()
        ..assets = [
          for (var ago = 29; ago >= 0; ago--)
            FakeAsset(
              '$ago days ago',
              'IMG_$ago.JPG',
              DateTime(2026, 7, 30 - ago, 12),
              Uint8List.fromList([ago, 1, 2]),
            ),
        ];
      final sent = <String>[];
      final firstAnswer = Completer<bool>();
      final intake = LibraryPhotoIntake(
        lookbackDays: () => s.lookbackDays,
        library: library,
        clock: () => DateTime(2026, 7, 30, 20),
      )..attachSink((photo, _) {
          sent.add(photo.assetId);
          return firstAnswer.future;
        });
      await pumpApp(
        tester,
        _settings(s, photoIntake: intake),
        size: const Size(390, 1600),
      );

      await setLookback(tester, longer);
      expect(s.lookbackDays, longer);
      expect(sent, ['29 days ago'], reason: 'one at a time');

      await setLookback(tester, shorter);
      expect(s.lookbackDays, shorter);
      firstAnswer.complete(true);
      await tester.pumpAndSettle();
      expect(sent, ['29 days ago', '0 days ago']);
    });

    // The scan that starts here asks before each photo what the catch-ups of
    // the launch and the return to the app ask.
    for (final (platform, inBackground) in const [
      (TargetPlatform.iOS, false),
      (TargetPlatform.android, true),
    ]) {
      testWidgets('${platform.name}: its scan '
          '${inBackground ? 'goes on' : 'reads no more photos'} once the user '
          'leaves the app, and ends with the switch or a pause', (
        tester,
      ) async {
        final s = FakeSettings(apiKey: 'k', watcherEnabled: true);
        final intake = await setDays(tester, s, longer);
        final goOn = intake.scanShouldContinue!;
        expect(goOn(), isTrue);

        addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        expect(goOn(), inBackground);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        expect(goOn(), isTrue);

        s.isQuotaPaused = true;
        expect(goOn(), isFalse);
        s.isQuotaPaused = false;
        s.watcherEnabled = false;
        expect(goOn(), isFalse);
        await tester.pumpAndSettle();
      }, variant: TargetPlatformVariant.only(platform));
    }

    // As switching Watch Camera Roll on does, and Retry on Today.
    testWidgets('a longer lookback also scans while the scan rests: the user '
        'asks', (tester) async {
      final s = FakeSettings(apiKey: 'k', watcherEnabled: true)
        ..autoScanRestKind = AnalysisErrorKind.serverBusy
        ..autoScanRestUntil = DateTime.now().add(const Duration(minutes: 30));
      final intake = await setDays(tester, s, longer);
      expect(s.autoScanRestUntil, isNull);
      expect(intake.backfillScans, 1);
    });

    for (final (what, days, change) in <(
      String,
      int,
      void Function(FakeSettings),
    )>[
      ('fewer days', shorter, (s) {}),
      ('the same days', 7, (s) {}),
      ('Watch Camera Roll off', longer, (s) => s.watcherEnabled = false),
      ('no key', longer, (s) => s.apiKey = ''),
      ('a quota pause', longer, (s) => s.isQuotaPaused = true),
      (
        'a pause after a refused key',
        longer,
        (s) => s
          ..autoScanBlockedKind = 'rejectedKey'
          ..autoScanBlockedUntil = DateTime.now().add(const Duration(hours: 3)),
      ),
    ]) {
      testWidgets('$what: setting the lookback starts no scan', (tester) async {
        final s = FakeSettings(
          apiKey: 'k',
          watcherEnabled: true,
          lookbackDays: 7,
        );
        change(s);
        final intake = await setDays(tester, s, days);
        expect(s.lookbackDays, days);
        expect(intake.backfillScans, 0);
      });
    }

    for (final (lang, sends, plain) in const [
      (
        'en',
        'How many days back Chopstats looks for food photos it has not '
            'checked yet. Photos missed during a '
            'pause or without a network are checked later, up to 30 days '
            'back; if more than 20 wait, Today tells you instead.\n'
            'With more days, the photos of the added days that were not '
            'checked yet are sent to Gemini too, one AI request each.',
        'How many days back Chopstats looks for food photos it has not '
            'checked yet. Photos missed during a '
            'pause or without a network are checked later, up to 30 days '
            'back; if more than 20 wait, Today tells you instead.',
      ),
      (
        'zh',
        '往回几天查找还没检查过的食物照片。因为暂停或没有网络而漏掉的照片，之后会补上，最多往回 '
            '30 天；如果超过 20 张，会改为在「今天」提示你。\n'
            '天数调多后，新增那几天里还没检查过的照片也会发送给 Gemini，每张一次 AI 请求。',
        '往回几天查找还没检查过的食物照片。因为暂停或没有网络而漏掉的照片，之后会补上，最多往回 '
            '30 天；如果超过 20 张，会改为在「今天」提示你。',
      ),
    ]) {
      testWidgets('$lang: the lookback sheet says what more days send and to '
          'whom, while Watch Camera Roll is on', (tester) async {
        final l = lookupAppLocalizations(Locale(lang));
        for (final (watching, hint) in [(true, sends), (false, plain)]) {
          await pumpApp(
            tester,
            KeyedSubtree(
              key: ValueKey(watching),
              child: _settings(
                FakeSettings(apiKey: 'k', watcherEnabled: watching),
              ),
            ),
            size: const Size(390, 1600),
            locale: Locale(lang),
          );
          await tester.tap(find.text(l.settingsRowLookback));
          await tester.pumpAndSettle();
          expect(find.text(hint), findsOneWidget, reason: 'watching: $watching');
          await tester.tap(find.byKey(const Key('lookbackSetButton')));
          await tester.pumpAndSettle();
        }
        // The recipient by the name the AI Provider row has; the Chinese
        // name of the own server keeps no space beside Chinese text.
        await pumpApp(
          tester,
          KeyedSubtree(
            key: const ValueKey('server'),
            child: _settings(
              FakeSettings(watcherEnabled: true)
                ..provider = 'server'
                ..apiKey = 'k',
            ),
          ),
          size: const Size(390, 1600),
          locale: Locale(lang),
        );
        await tester.tap(find.text(l.settingsRowLookback));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            lang == 'en' ? 'sent to Claude (server) too' : '发送给你服务器上的 Claude，',
          ),
          findsOneWidget,
        );
      });
    }

    // On its own the slider read '21%' with no name on an iPhone (the
    // Cupertino slider) and '7' on Android, for a window the sheet shows
    // as '7 days'.
    testWidgets('the lookback slider reads as the setting and its days', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final l = lookupAppLocalizations(const Locale('en'));
      final s = FakeSettings(apiKey: 'k', lookbackDays: 7);
      await pumpApp(tester, _settings(s), size: const Size(390, 1600));
      await tester.tap(find.text(l.settingsRowLookback));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('lookbackSlider')), findsOneWidget);
      // The one slider a screen reader finds on the sheet.
      SemanticsNode slider() => find.semantics
          .byPredicate((n) => n.flagsCollection.isSlider)
          .evaluate()
          .single;
      var node = slider();
      expect(node.label, l.settingsRowLookback);
      expect(node.value, l.lookbackDays(7));
      expect(node.increasedValue, l.lookbackDays(8));
      expect(node.decreasedValue, l.lookbackDays(6));
      expect(node.flagsCollection.isSlider, isTrue);
      // A screen reader's swipe up / down still moves it, a day at a time,
      // and the count on the screen follows.
      Future<void> act(SemanticsAction action) async {
        final n = slider();
        expect(n.getSemanticsData().hasAction(action), isTrue);
        n.owner!.performAction(n.id, action);
        await tester.pumpAndSettle();
      }

      await act(SemanticsAction.increase);
      node = slider();
      expect(node.value, l.lookbackDays(8));
      expect(
        tester.widget<Text>(find.byKey(const Key('lookbackValue'))).data,
        l.lookbackDays(8),
      );
      await act(SemanticsAction.decrease);
      await act(SemanticsAction.decrease);
      expect(slider().value, l.lookbackDays(6));
      await tester.tap(find.byKey(const Key('lookbackSetButton')));
      await tester.pumpAndSettle();
      expect(s.lookbackDays, 6);
      handle.dispose();
    }, variant: TargetPlatformVariant(const {
      TargetPlatform.iOS,
      TargetPlatform.android,
    }));
  });

  group('report time is displayed the phone\'s way', () {
    testWidgets('en: 12-hour by default, 24-hour with the switch', (
      tester,
    ) async {
      await pumpApp(
        tester,
        _settings(FakeSettings(apiKey: 'k')),
        size: const Size(390, 1600),
      );
      final row = find.byKey(const Key('reportTimeTile'));
      expect(
        find.descendant(of: row, matching: find.text('9:00 PM')),
        findsOneWidget,
      );
    });

    testWidgets('zh: 24-hour', (tester) async {
      await pumpApp(
        tester,
        _settings(FakeSettings(apiKey: 'k')),
        size: const Size(390, 1600),
        locale: const Locale('zh'),
      );
      final row = find.byKey(const Key('reportTimeTile'));
      expect(
        find.descendant(of: row, matching: find.text('21:00')),
        findsOneWidget,
      );
    });
  });

  group('limited Photos access is said under the switch (U7)', () {
    for (final lang in const ['en', 'zh']) {
      final l = lookupAppLocalizations(Locale(lang));

      testWidgets('$lang: watcher on + limited → the line; full → none', (
        tester,
      ) async {
        final library = _AccessLibrary(full: false);
        final s = FakeSettings(
          apiKey: 'k',
          watcherEnabled: true,
          watcherDisclosureSeen: true,
        );
        await pumpApp(
          tester,
          _settings(s, library: library),
          size: const Size(390, 2400),
          locale: Locale(lang),
        );
        expect(find.textContaining(l.watcherLimitedFooter), findsOneWidget);

        // Fixed in system settings, then back to the app: the line clears.
        library.full = true;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining(l.watcherLimitedFooter), findsNothing);
      });

      testWidgets('$lang: watcher off → no line', (tester) async {
        await pumpApp(
          tester,
          _settings(
            FakeSettings(apiKey: 'k'),
            library: _AccessLibrary(full: false),
          ),
          size: const Size(390, 2400),
          locale: Locale(lang),
        );
        expect(find.textContaining(l.watcherLimitedFooter), findsNothing);
      });
    }

    // The Play push (UX screenshots 18, 19, 21): the Fix led to App info,
    // three screens from 'Allow all'. On Android it now shows Android
    // 14+'s own dialog in place (photo_library.dart reselectPhotoAccess),
    // and App info only when that cannot help.
    group('Android: fixed in place', () {
      final l = lookupAppLocalizations(const Locale('en'));
      final android = TargetPlatformVariant.only(TargetPlatform.android);
      late int opened;
      late int reselects;
      late _AccessLibrary library;
      tearDown(() => debugReselectPhotoAccess = null);

      Future<void> pumpLimited(WidgetTester tester, PhotoAccessFix answer,
          {bool watcher = true}) async {
        opened = 0;
        reselects = 0;
        library = _AccessLibrary(full: false);
        debugReselectPhotoAccess = () async {
          reselects++;
          if (answer == PhotoAccessFix.full) library.full = true;
          return answer;
        };
        await pumpApp(
          tester,
          _settings(
            FakeSettings(
                apiKey: 'k',
                watcherEnabled: watcher,
                watcherDisclosureSeen: true),
            library: library,
            openSystemSettings: () async => opened++,
          ),
          size: const Size(390, 2400),
        );
      }

      testWidgets('the button under the line: Allow all clears the line', (
        tester,
      ) async {
        await pumpLimited(tester, PhotoAccessFix.full);
        final link = find.byKey(const Key('photosAllowAllLink'));
        expect(find.text(l.watcherAllowAllPhotos), findsOneWidget);
        await tester.tap(link);
        await tester.pumpAndSettle();
        expect((reselects, opened), (1, 0));
        expect(find.textContaining(l.watcherLimitedFooter), findsNothing);
        expect(link, findsNothing);
      }, variant: android);

      // Review (finding 12a): the line above it said to go to the
      // Settings app.
      testWidgets('the line above the button does not send the user to the '
          'Settings app', (tester) async {
        await pumpLimited(tester, PhotoAccessFix.answered);
        expect(find.textContaining(l.watcherLimitedFooter), findsOneWidget);
        expect(find.textContaining(l.watcherLimitedFooterIos), findsNothing);
        expect(find.textContaining('Settings app'), findsNothing);
      }, variant: android);

      testWidgets('a selection kept is the user\'s answer: no App info, the '
          'line stays', (tester) async {
        await pumpLimited(tester, PhotoAccessFix.answered);
        await tester.tap(find.byKey(const Key('photosAllowAllLink')));
        await tester.pumpAndSettle();
        expect((reselects, opened), (1, 0));
        expect(find.textContaining(l.watcherLimitedFooter), findsOneWidget);
      }, variant: android);

      testWidgets('withdrawn, below Android 14 or an error → App info, as '
          'before', (tester) async {
        await pumpLimited(tester, PhotoAccessFix.openSettings);
        await tester.tap(find.byKey(const Key('photosAllowAllLink')));
        await tester.pumpAndSettle();
        expect((reselects, opened), (1, 1));
      }, variant: android);

      testWidgets('turning the watcher on: the snackbar\'s Fix reselects too',
          (tester) async {
        await pumpLimited(tester, PhotoAccessFix.full, watcher: false);
        expect(find.byKey(const Key('photosAllowAllLink')), findsNothing,
            reason: 'the watcher is off');
        await tester.tap(find.byKey(const Key('watcherToggle')));
        await tester.pumpAndSettle();
        expect(find.text(l.watcherLimitedAccess), findsOneWidget);
        expect(l.watcherLimitedAccess, isNot(contains('SELECTED')));
        await tester.tap(find.text(l.fixAction));
        await tester.pumpAndSettle();
        expect((reselects, opened), (1, 0));
        expect(find.textContaining(l.watcherLimitedFooter), findsNothing);
      }, variant: android);

      testWidgets('iOS: the line says where to fix it, and its button goes '
          'there', (tester) async {
        await pumpLimited(tester, PhotoAccessFix.full);
        final line = find.text(l.watcherLimitedFooterIos);
        expect(tester.widget<Text>(line).style?.color,
            tester.element(line).colors.danger);
        // Right under the switch it is about.
        expect(
            tester.getTopLeft(line).dy,
            lessThan(tester
                .getTopLeft(find.text(l.settingsRowLookback))
                .dy));
        expect(find.text(l.openSystemSettings), findsOneWidget);
        await tester.tap(find.byKey(const Key('photosAllowAllLink')));
        await tester.pumpAndSettle();
        expect((reselects, opened), (0, 1));
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    });

    testWidgets('turning the watcher on under limited access adds the line', (
      tester,
    ) async {
      final library = _AccessLibrary(full: false);
      final s = FakeSettings(apiKey: 'k', watcherDisclosureSeen: true);
      final l = lookupAppLocalizations(const Locale('en'));
      await pumpApp(
        tester,
        _settings(s, library: library),
        size: const Size(390, 2400),
      );
      expect(find.textContaining(l.watcherLimitedFooter), findsNothing);
      await tester.tap(find.byKey(const Key('watcherToggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining(l.watcherLimitedFooter), findsOneWidget);
      // The warning snackbar is unchanged.
      expect(find.text(l.watcherLimitedAccess), findsOneWidget);
    });
  });

  group('import and export (U20)', () {
    for (final lang in const ['en', 'zh']) {
      testWidgets('$lang: clipboard first, no autofocus, a plain hint', (
        tester,
      ) async {
        final l = lookupAppLocalizations(Locale(lang));
        await pumpApp(
          tester,
          Scaffold(
            body: ListView(
              children: [
                DataSection(dao: FakeDao(), onOpenPrivacyPolicy: () {}),
              ],
            ),
          ),
          size: const Size(375, 667),
          locale: Locale(lang),
        );
        await tester.tap(find.byKey(const Key('importButton')));
        await tester.pumpAndSettle();
        final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
        expect(dialog.scrollable, isTrue);
        final button = tester.getRect(
          find.byKey(const Key('importFromClipboard')),
        );
        final field = tester.getRect(find.byKey(const Key('importField')));
        expect(
          button.top,
          lessThan(field.top),
          reason: 'the clipboard path comes first',
        );
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: find.byKey(const Key('importField')),
                  matching: find.byType(EditableText),
                ),
              )
              .focusNode
              .hasFocus,
          isFalse,
          reason: 'no keyboard over the dialog until the user asks',
        );
        expect(find.text(l.importFieldHint), findsOneWidget);
        expect(find.textContaining('calorie_tracker_export'), findsNothing);
      });
    }

    test('the export file is named after the app; both names are swept', () {
      expect(
        exportFileName(DateTime(2026, 10, 31, 9)),
        'chopstats-2026-10-31.json',
      );
      expect(isExportFileName('chopstats-2026-10-31.json'), isTrue);
      expect(isExportFileName('calorietracker-2026-01-01.json'), isTrue);
      expect(isExportFileName('IMG_0001.jpg'), isFalse);
    });
  });

  testWidgets('dark: the clipboard button stands off the dialog surface', (
    tester,
  ) async {
    await pumpApp(
      tester,
      Scaffold(
        body: ListView(
          children: [DataSection(dao: FakeDao(), onOpenPrivacyPolicy: () {})],
        ),
      ),
      brightness: Brightness.dark,
    );
    await tester.tap(find.byKey(const Key('importButton')));
    await tester.pumpAndSettle();
    final style = tester
        .widget<ButtonStyleButton>(find.byKey(const Key('importFromClipboard')))
        .style;
    expect(
      style?.backgroundColor?.resolve({}),
      AppColors.dark.highlight,
      reason: 'the tonal default is the dialog colour itself in dark',
    );
  });

  testWidgets('the closed model picker ellipsises a long label', (
    tester,
  ) async {
    await pumpApp(
      tester,
      ApiKeyProviderPage(settings: FakeSettings()),
      size: const Size(320, 1600),
    );
    final shown = find.descendant(
      of: find.byKey(const Key('modelPicker')),
      matching: find.textContaining('gemini-3.8-flash'),
    );
    expect(shown, findsWidgets);
    for (final e in shown.evaluate()) {
      final t = e.widget as Text;
      expect(t.maxLines, 1);
      expect(t.overflow, TextOverflow.ellipsis);
    }
    expect(tester.takeException(), isNull);
  });

  group('cell fields at AX5 on an SE', () {
    for (final lang in const ['en', 'zh']) {
      testWidgets('$lang: the field names wrap instead of "Gemini …"', (
        tester,
      ) async {
        final l = lookupAppLocalizations(Locale(lang));
        await pumpApp(
          tester,
          ApiKeyProviderPage(settings: FakeSettings()),
          size: const Size(375, 667),
          scale: _ax5,
          locale: Locale(lang),
        );
        final field = find.byKey(const Key('apiKeyField'));
        await _scrollTo(tester, field);
        expect(
          find.descendant(
            of: field,
            matching: find.text(l.apiKeyLabel('Gemini')),
          ),
          findsOneWidget,
        );
        expect(_ellipsised(tester, field), isEmpty);
        expect(tester.takeException(), isNull);

        final s = FakeSettings()
          ..provider = 'server'
          ..serverBackend = 'claude';
        await pumpApp(
          tester,
          SubscriptionProviderPage(settings: s),
          size: const Size(375, 667),
          scale: _ax5,
          locale: Locale(lang),
        );
        for (final key in const ['serverUrlField', 'serverUploadKeyField']) {
          await _scrollTo(tester, find.byKey(Key(key)));
          expect(
            _ellipsised(tester, find.byKey(Key(key))),
            isEmpty,
            reason: key,
          );
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('own server, not set up (U3)', () {
    for (final lang in const ['en', 'zh']) {
      testWidgets('$lang: the inactive page says who it is for', (
        tester,
      ) async {
        final l = lookupAppLocalizations(Locale(lang));
        await pumpApp(
          tester,
          SubscriptionProviderPage(settings: FakeSettings()),
          locale: Locale(lang),
        );
        expect(find.text(l.subInactiveFooter), findsOneWidget);
        expect(
          l.subInactiveFooter,
          contains(
            lang == 'en' ? 'Go back and use an API key' : '返回使用 API Key',
          ),
        );
        // The footer stands alone: no empty cell above it.
        final section = find.ancestor(
          of: find.text(l.subInactiveFooter),
          matching: find.byType(GroupedSection),
        );
        expect(tester.widget<GroupedSection>(section).children, isEmpty);
      });
    }
  });
}

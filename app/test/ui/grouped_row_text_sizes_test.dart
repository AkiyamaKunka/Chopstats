/// Settings-style rows (GroupedRow) at every text size up to the
/// accessibility ones, on narrow and common phones, with the app's theme and
/// the iPhone's glyphs. Nothing in a row is cut, and no word is broken.
///
/// - A title held to one line is cut beside its value: 'Describe a meal' and
///   'AI 服务' on a 360 pt phone at the default text size, many more at iOS's
///   larger standard ones.
/// - A title that wraps in what its value leaves of the line breaks inside a
///   word: 'Thinkin' / 'g effort' on a 375 pt phone, 'Lookup' / 's' and
///   'Descri' / 'be a' / 'meal' on a 360 pt one. The value goes under the
///   title instead.
///
/// The accessibility sizes, where every value is under its title, are in
/// large_text_overflow_test; the default size, where a row is one line on
/// the common phones, in row_fit_layout_test.
library;

import 'package:calorie_tracker/services/assist/clients/lookup_client.dart'
    show LookupRecipient, LookupSupport;
import 'package:calorie_tracker/ui/restaurant_assist_controls.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart' show openAddFlow;
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart'
    show ProviderSettingsPage;
import 'package:calorie_tracker/ui/screens/settings/subscription_page.dart';
import 'package:calorie_tracker/ui/screens/settings/restaurant_section.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart' show GroupedRow;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

/// Body text: iOS's standard sizes from the default up, then Android's 1.5x,
/// the largest below the accessibility layout (isLargeText).
const _bodySizes = [17.0, 19.0, 21.0, 23.0, 25.5];

/// The oldest or a zoomed iPhone, a common Android phone, an SE, a common
/// iPhone.
const _widths = [320.0, 360.0, 375.0, 390.0];

/// What does not read well inside [row]: a text cut to '…', and a word (of
/// Latin letters) that a line break splits.
List<String> _faults(WidgetTester tester, Finder row) {
  final faults = <String>[];
  for (final p in tester.renderObjectList<RenderParagraph>(
      find.descendant(of: row, matching: find.byType(RichText)))) {
    // As drawn: a Chinese text can read shorter than it is drawn
    // (lib/ui/unit_text.dart).
    final text = p.text.toPlainText(includeSemanticsLabels: false);
    if (p.didExceedMaxLines) faults.add('cut: $text');
    for (final word in RegExp('[A-Za-z]{2,}').allMatches(text)) {
      final lines = {
        for (final box in p.getBoxesForSelection(TextSelection(
            baseOffset: word.start, extentOffset: word.end)))
          box.top.round(),
      };
      if (lines.length > 1) faults.add('broken: ${word[0]} in $text');
    }
  }
  return faults;
}

void main() {
  setUpAll(loadIphoneFonts);

  /// Reads every row of the screens [show] puts up, at each width and size.
  /// [keys]: rows that must be among them.
  Future<void> sweep(
    WidgetTester tester,
    String lang, {
    required Widget Function() page,
    required List<String> keys,
    Future<void> Function()? open,
    Future<void> Function()? close,
  }) async {
    final faults = <String>[];
    for (final width in _widths) {
      for (final body in _bodySizes) {
        // Tall: a list builds only the rows near the screen.
        await pumpApp(tester, KeyedSubtree(key: UniqueKey(), child: page()),
            size: Size(width, 6000), locale: Locale(lang), scale: body / 17);
        await open?.call();
        final where = '$width pt, text $body';
        for (final key in keys) {
          expect(find.byKey(Key(key)), findsOneWidget, reason: '$key, $where');
        }
        for (final row in find.byType(GroupedRow).evaluate().toList()) {
          faults.addAll([
            for (final fault in _faults(tester, find.byWidget(row.widget)))
              '$fault ($where)',
          ]);
        }
        expect(tester.takeException(), isNull, reason: where);
        await close?.call();
      }
    }
    expect(faults, isEmpty);
  }

  for (final lang in const ['en', 'zh']) {
    group(lang, () {
      testWidgets('the Log sheet', (tester) async {
        final dao = FakeDao();
        final services = makeServices(
            dao: dao, usualFoods: await makeUsualFoods(dao, clock: DateTime.now));
        await sweep(
          tester,
          lang,
          page: () => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openAddFlow(context, services),
                child: const Text('open'),
              ),
            ),
          ),
          open: () async {
            await tester.tap(find.text('open'));
            await tester.pumpAndSettle();
          },
          close: () async {
            Navigator.of(tester.element(find.byKey(const Key('addFixMeal'))))
                .pop();
            await tester.pumpAndSettle();
          },
          keys: const [
            'addFromPhotos',
            'addFromText',
            'addUsual',
            'addManually',
            'addLeftover',
            'addFixMeal',
          ],
        );
      });

      // The owner's own server with Claude: the longest provider name. Every
      // row that can show at once does.
      testWidgets('Settings', (tester) async {
        final now = DateTime.now();
        await sweep(
          tester,
          lang,
          page: () => SettingsScreen(
            settings: FakeSettings(apiKey: 'k', watcherEnabled: true)
              ..provider = 'server'
              ..serverBackend = 'claude'
              ..calorieGoal = 1800
              ..restaurantAssist = 'auto'
              ..restaurantAssistLocation = true
              ..restaurantAssistConsentAt = DateTime(2026, 10, 1)
              ..restaurantAssistConsentRecipient = 'claude_plan:ffffffff',
            analyzer: FakeAnalyzer(),
            dao: FakeDao(),
            requestPhotoPermission: () async => true,
            lastBackgroundScan: () async =>
                DateTime(now.year, now.month, now.day - 1, 22, 45),
            backgroundRefreshEnabled: () async => true,
            openSystemSettings: () async {},
            nextSummaryAt: () async =>
                DateTime(now.year, now.month, now.day + 1, 22, 45),
            restaurantAssist: RestaurantAssistControls(
              lookupSupport: () => const LookupSupport(
                supported: true,
                recipient: LookupRecipient.claudePlan,
                locationAllowed: true,
                recipientHostTag: '0a1b2c3d',
              ),
              clearLearnedPlaces: () async => true,
              locationSupported: true,
            ),
          ),
          keys: const [
            'aiProviderRow',
            'aiStopSharingRow',
            'dietaryProfileRow',
            'restaurantRow',
            'backgroundScanRow',
            'skipNearCopiesRow',
            'watchGlassesRow',
            'reportTimeTile',
            'nextSummaryRow',
            'calorieGoalTile',
            'languageRow',
          ],
        );
      });

      testWidgets('Restaurant nutrition', (tester) async {
        await sweep(
          tester,
          lang,
          page: () => RestaurantAssistPage(
            settings: FakeSettings(apiKey: 'k')
              ..provider = 'server'
              ..serverBackend = 'claude'
              ..restaurantAssist = 'auto'
              ..restaurantAssistConsentAt = DateTime(2026, 10, 1)
              ..restaurantAssistConsentRecipient = 'claude_plan:ffffffff',
            controls: RestaurantAssistControls(
              lookupSupport: () => const LookupSupport(
                supported: true,
                recipient: LookupRecipient.claudePlan,
                locationAllowed: true,
                recipientHostTag: '0a1b2c3d',
              ),
              clearLearnedPlaces: () async => true,
              locationSupported: true,
            ),
          ),
          keys: const ['restaurantModeRow', 'restaurantPausedRow'],
        );
      });

      testWidgets('the AI provider page', (tester) async {
        for (final provider in const ['server', 'openrouter']) {
          await sweep(
            tester,
            lang,
            page: () => ProviderSettingsPage(
              settings: FakeSettings(apiKey: 'k')
                ..provider = provider
                ..serverBackend = 'claude',
              analyzer: FakeAnalyzer(),
            ),
            keys: const ['apiKeyTypeRow', 'subscriptionTypeRow'],
          );
        }
      });

      testWidgets('Your own server', (tester) async {
        await sweep(
          tester,
          lang,
          page: () => SubscriptionProviderPage(
            settings: FakeSettings()
              ..provider = 'server'
              ..serverBackend = 'claude'
              ..serverEffort = 'high',
          ),
          keys: const [
            'planChoice-claude',
            'planChoice-doubao',
            'planModelRow',
            'planEffortRow',
          ],
        );
      });

      testWidgets('the API key providers', (tester) async {
        await sweep(
          tester,
          lang,
          page: () => ApiKeyProviderPage(settings: FakeSettings(apiKey: 'k')),
          keys: const ['providerChoice-gemini', 'providerChoice-openrouter'],
        );
      });
    }, skip: haveIphoneFonts ? false : 'needs the macOS system fonts');
  }
}

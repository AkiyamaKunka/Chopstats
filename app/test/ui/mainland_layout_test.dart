// The mainland edition's own texts and rows (core/mainland_edition.dart) on
// the narrowest iPhone, 375 pt, at the default text size, at iOS's largest
// standard one and at the largest there is: nothing overflows, is cut to
// '…' or runs out of the page, and the first dialog can be read to its end
// with its button in sight all the while.
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/diagnostics.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/mainland_notice.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/diagnostics_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/about_section.dart';
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

const _width = 375.0;

/// The body text at iOS's default size, its largest standard one, and the
/// largest of all.
const _bodySizes = [17.0, 23.0, 53.0];

/// A number as long as the ones the ministry gives.
const _filingNumber = '某ICP备0000000000号-10A';

FakeSettings _qwen({String key = 'k'}) =>
    FakeSettings(keys: {'qwen': key})..provider = 'qwen';

/// Checks that the page shows each of [texts], and in full.
void _expectWhole(WidgetTester tester, List<String> texts, String where) {
  expect(tester.takeException(), isNull, reason: where);
  for (final text in texts) {
    final drawn = tester.renderObjectList<RenderParagraph>(find.descendant(
        of: find.textContaining(text), matching: find.byType(RichText)));
    expect(drawn, isNotEmpty, reason: '$where: "$text" is not there');
    for (final p in drawn) {
      expect(p.didExceedMaxLines, isFalse, reason: '$where: "$text" is cut');
      final left = p.localToGlobal(Offset.zero).dx;
      expect(left, greaterThanOrEqualTo(0), reason: '$where: "$text"');
      expect(left + p.textSize.width, lessThanOrEqualTo(_width),
          reason: '$where: "$text"');
    }
  }
}

void main() {
  setUpAll(loadIphoneFonts);
  setUp(() => debugMainlandEditionOverride = true);
  tearDown(() => debugMainlandEditionOverride = null);

  for (final lang in ['zh', 'en']) {
    final l = lookupAppLocalizations(Locale(lang));

    /// Shows [page] at each text size, with [texts] of the edition on it.
    void fits(String name, Widget Function() page, List<String> texts,
            {Future<void> Function(WidgetTester tester)? then}) =>
        testWidgets('[$lang] $name', (tester) async {
          for (final body in _bodySizes) {
            await tester.pumpWidget(const SizedBox());
            await pumpApp(tester, page(),
                size: const Size(_width, 40000), // every row is built
                locale: Locale(lang),
                scale: body / 17);
            await then?.call(tester);
            _expectWhole(tester, texts, 'text size $body');
          }
        }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    fits(
        'Settings of a new user',
        () => Scaffold(
            body: SettingsScreen(
                settings: _qwen(key: ''),
                analyzer: FakeAnalyzer(),
                dao: FakeDao(),
                requestPhotoPermission: () async => true)),
        [
          l.settingsWelcomeBodyMainland,
          l.settingsRowWatchGlassesMainland,
          l.aiModelRowMainland,
        ]);
    fits(
        'AI Provider',
        () => ProviderSettingsPage(settings: _qwen(), analyzer: FakeAnalyzer()),
        [l.apiProviderFooterMainland]);
    fits('the API key page', () => ApiKeyProviderPage(settings: _qwen()),
        [l.apiProviderFooterMainland]);
    fits(
        'About with the filing number',
        () => Scaffold(
            body: ListView(children: [
              AboutSection(
                  onOpenPage: (_) async => true, filingNumber: _filingNumber),
            ])),
        [l.aiModelRowMainland, l.filingRowMainland, _filingNumber]);
    fits(
        'Test This Provider without a network',
        () => DiagnosticsScreen(
            diagnostics: ProviderDiagnostics(
                settings: _qwen(),
                analyzer: FakeAnalyzer(),
                l10n: l,
                client: MockClient((_) async =>
                    throw http.ClientException('Connection failed'))),
            loadBackgroundRuns: () async => const []),
        [
          l.diagIntroMainland,
          l.diagEditionMainland,
          l.diagFixNetworkMainland,
        ],
        then: (tester) async {
      await tester.tap(find.byKey(const Key('runDiagnostics')));
      await tester.pumpAndSettle();
    });

    final meal = foodMeal(
        id: 1,
        date: isoDate(DateTime.now()),
        description: 'Rice',
        items: [foodItem('Rice', 300)]);
    fits(
        'Today',
        () => Scaffold(body: TodayScreen(dao: FakeDao()..seed(meal))),
        [l.aiNumbersMainland]);
    fits(
        'a past day',
        () => DayDetailScreen(dao: FakeDao()..seed(meal), date: meal.date),
        [l.aiNumbersMainland]);
    fits(
        'the meal editor',
        () => MealEditorScreen(dao: FakeDao()..seed(meal), meal: meal),
        [l.aiNumbersMainland]);

    testWidgets('[$lang] the first dialog at the largest text size',
        (tester) async {
      Uri? opened;
      await pumpApp(
          tester,
          Builder(
              builder: (context) => TextButton(
                  onPressed: () => showMainlandNotice(context,
                      setUpKept: true, openUrl: (uri) async {
                        opened = uri;
                        return true;
                      }),
                  child: const Text('open'))),
          size: const Size(_width, 667),
          locale: Locale(lang),
          scale: 53 / 17);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      _expectWhole(
          tester,
          [
            l.firstLaunchTitleMainland,
            l.firstLaunchBodyMainland,
            l.firstLaunchKeptMainland,
            l.settingsRowPrivacy,
            l.firstLaunchButtonMainland,
          ],
          'the dialog');
      final ok = find.byKey(const Key('mainlandNoticeOk'));
      final link = find.byKey(const Key('mainlandNoticePrivacy'));
      expect(ok.hitTestable(), findsOneWidget);
      expect(link.hitTestable(), findsNothing, reason: 'further down');
      // More than the usual 50 drags: a machine without the iPhone's fonts
      // measures with the test font, and the English text is longer in it.
      await tester.dragUntilVisible(
          link.hitTestable(), find.byType(AlertDialog), const Offset(0, -60),
          maxIteration: 200);
      await tester.pumpAndSettle();
      expect(ok.hitTestable(), findsOneWidget);
      await tester.tap(link);
      expect(opened, privacyPolicyUri);
      await tester.tap(ok);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }
}

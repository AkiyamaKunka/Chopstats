/// Settings screen behavior: the ONE test action (diagnostics), key and
/// model persistence, the server backend selector, and the Claude OAuth
/// re-connect flow. The old 'Validate key' states are gone with the button
/// (2026-07-31) — the diagnostics page answers strictly more.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:calorie_tracker/core/outcome_kind.dart' show AnalysisErrorKind;
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/photo/background_restriction.dart'
    show backgroundRestrictionChannel;
import 'package:calorie_tracker/services/report/notification_permission.dart';
import 'package:calorie_tracker/ui/screens/settings/profile_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart' show RowBadge;

import 'fakes.dart';

/// AppSettings' notifier, as the screen sees it.
class _Changes extends ChangeNotifier {
  void fire() => notifyListeners();
}

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

/// Settings now carries both the Stop Sharing row (AI consent) and the
/// glasses row (design G3), so the report section sits below the default
/// 800×600 test surface's build extent: give the screen a tall view.
void _tallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// The 2026-08-02 Apple restructure moved provider/key/model/server
/// controls onto their own page (progressive disclosure): tests that
/// exercise them walk through the root's AI Provider row first.
Future<void> openProviderPage(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('aiProviderRow')));
  await tester.pumpAndSettle();
}

/// v2 IA (2026-08-02): each connection TYPE has its own page below the
/// chooser — API-key controls and plan controls need one more hop.
Future<void> openApiKeyPage(WidgetTester tester) async {
  await openProviderPage(tester);
  await tester.tap(find.byKey(const Key('apiKeyTypeRow')));
  await tester.pumpAndSettle();
}

Future<void> openSubscriptionPage(WidgetTester tester) async {
  await openProviderPage(tester);
  await tester.tap(find.byKey(const Key('subscriptionTypeRow')));
  await tester.pumpAndSettle();
}

void main() {
  // A date below is written before any app has set this up.
  setUpAll(initializeDateFormatting);

  connectClaudeTests();
  importExportTests();
  planTuningTests();

  testWidgets('ONE test action: the key field has no separate Validate — '
      'it opens the diagnostics page', (tester) async {
    // 'Validate key' ran the same analyzer.validateKey the diagnostics
    // page runs as stage 3 of six, and its persist-on-success job became
    // redundant when the field started persisting on type (2026-07-31).
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(apiKey: 'k');
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    await openProviderPage(tester);
    expect(find.text('Test This Provider'), findsOneWidget);
    expect(find.byKey(const Key('diagnosticsTile')), findsNothing,
        reason: 'the tile was a third door to the same page');
    expect(find.text('Validate key'), findsNothing);
    expect(find.text('Key OK'), findsNothing);

    await tester.tap(find.byKey(const Key('testProviderButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('runDiagnostics')), findsOneWidget,
        reason: 'the one action opens the page that answers everything');
  });

  testWidgets('a typed key persists without any button', (tester) async {
    final settings = FakeSettings(apiKey: '');
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    await openApiKeyPage(tester);
    await tester.enterText(find.byKey(const Key('apiKeyField')), 'my-key');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(settings.apiKey, 'my-key');
  });
  testWidgets('server backend selector shows for the server provider and '
      'persists the choice', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(apiKey: 'k')..provider = 'server';
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    await openSubscriptionPage(tester);
    // The segmented control became the Subscription checklist (user-
    // designed two-type IA, 2026-08-02): picking a plan row selects both
    // the server provider AND the backend.
    expect(find.byKey(const Key('planChoice-claude')), findsOneWidget);
    expect(settings.serverBackend, 'claude');

    await tester.tap(find.byKey(const Key('planChoice-glm')));
    await tester.pumpAndSettle();
    expect(settings.serverBackend, 'glm',
        reason: 'the tap must reach SettingsStore.update(serverBackend:)');
    expect(settings.provider, 'server');

    await tester.tap(find.byKey(const Key('planChoice-doubao')));
    await tester.pumpAndSettle();
    expect(settings.serverBackend, 'doubao');
  });

  testWidgets('picking a plan from an API provider switches to the server '
      'in one tap', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(apiKey: 'k'); // gemini default
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    await openSubscriptionPage(tester);
    expect(find.byKey(const Key('serverBackendSelector')), findsNothing,
        reason: 'the segmented control is gone — plans are first-class rows');
    await tester.ensureVisible(find.byKey(const Key('planChoice-doubao')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('planChoice-doubao')));
    await tester.pumpAndSettle();
    expect(settings.provider, 'server');
    expect(settings.serverBackend, 'doubao');
  });

  testWidgets('model is PICKED from a curated list, not typed', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(apiKey: 'k'); // gemini, curated default
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    await openApiKeyPage(tester);
    expect(find.byKey(const Key('modelPicker')), findsOneWidget);
    expect(find.byKey(const Key('modelField')), findsNothing,
        reason: 'no raw text entry unless the user asks for Custom');

    await tester.ensureVisible(find.byKey(const Key('modelPicker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('modelPicker')));
    await tester.pumpAndSettle();
    await tester.tap(
        find.text('gemini-3.1-pro-preview — strongest, paid').last);
    await tester.pumpAndSettle();
    expect(settings.model, 'gemini-3.1-pro-preview',
        reason: 'picking persists');

    // The Custom row reveals the text field for unlisted models.
    await tester.tap(find.byKey(const Key('modelPicker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom — type a model name…').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('modelField')), findsOneWidget);
  });

  testWidgets('a stored unlisted model renders as Custom with the field '
      'visible', (tester) async {
    final settings =
        FakeSettings(apiKey: 'k', model: 'gemini-exp-something-new');
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    await openApiKeyPage(tester);
    expect(find.byKey(const Key('modelField')), findsOneWidget,
        reason: 'an unlisted stored model must stay visible and editable');
    expect(find.text('Custom — type a model name…'), findsOneWidget);
  });

  testWidgets('switching provider reloads BOTH the key and the model, and '
      'remounts the picker', (tester) async {
    // The dropdown's onChanged is the only place these three move
    // together; nothing tested it, so a dropped line would have shown
    // Gemini's key under Doubao (review 2026-07-31).
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(
      keys: {'gemini': 'gem-key', 'glm': 'glm-key'},
      models: {'gemini': 'gemini-3.8-flash', 'glm': 'glm-4.6v-flash'},
    );
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    await openApiKeyPage(tester);
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('apiKeyField')))
            .controller!
            .text,
        'gem-key');

    // The dropdown became an Apple checkmark list (2026-08-02).
    await tester.tap(find.byKey(const Key('providerChoice-glm')));
    await tester.pumpAndSettle();

    expect(settings.provider, 'glm');
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('apiKeyField')))
            .controller!
            .text,
        'glm-key',
        reason: "the key field must show the NEW provider's key");
    // The picker remounted onto the GLM list (its free flash default).
    expect(find.textContaining('glm-4.6v-flash'), findsWidgets);
    expect(find.byKey(const Key('modelField')), findsNothing,
        reason: 'the GLM default IS curated — no custom field');
  });

  testWidgets('enabling the watcher without a usable key warns instead of '
      'arming a switch that does nothing', (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(
        apiKey: '', watcherEnabled: false, watcherDisclosureSeen: true);
    final intake = FakeIntake();
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      photoIntake: intake,
      requestPhotoPermission: () async => true,
    )));
    await tester.tap(find.byKey(const Key('watcherToggle')));
    await tester.pumpAndSettle();

    expect(settings.watcherEnabled, isTrue, reason: 'the toggle still arms');
    expect(intake.started, isTrue);
    expect(find.textContaining('nothing is logged until'), findsOneWidget);
    expect(intake.backfillScans, 0,
        reason: 'no key: reading photo bytes would be for nothing');
  });

  testWidgets('a quota pause gets its OWN warning wording', (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final paused = FakeSettings(apiKey: 'k', watcherDisclosureSeen: true)
      ..isQuotaPaused = true;
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: paused,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      photoIntake: FakeIntake(),
      requestPhotoPermission: () async => true,
    )));
    await tester.tap(find.byKey(const Key('watcherToggle')));
    await tester.pumpAndSettle();
    // The BANNER also says it is paused — assert the snackbar's own words.
    expect(find.textContaining('New photos wait until it resets'),
        findsOneWidget);
  });

  testWidgets('a healthy enable is silent and sweeps immediately',
      (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final healthy = FakeSettings(apiKey: 'k', watcherDisclosureSeen: true);
    final intake = FakeIntake();
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: healthy,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      photoIntake: intake,
      requestPhotoPermission: () async => true,
    )));
    await tester.tap(find.byKey(const Key('watcherToggle')));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(intake.backfillScans, 1,
        reason: 'a healthy enable sweeps the window immediately');
  });

  testWidgets('the Photos footer shows a pause the moment it starts and '
      'drops it the moment it ends — no tab switch', (tester) async {
    // The shell's rebuild keeps the same SettingsScreen instance, so a
    // pause armed while Settings was open only appeared after switching
    // tabs (API 35 emulator, 2026-10-12).
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(
        apiKey: 'k', watcherEnabled: true, watcherDisclosureSeen: true);
    final changes = _Changes();
    addTearDown(changes.dispose);
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
      changes: changes,
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('rejected the API key'), findsNothing);

    settings
      ..autoScanBlockedKind = 'rejectedKey'
      ..autoScanBlockedUntil = DateTime.now().add(const Duration(hours: 3));
    changes.fire();
    await tester.pump();
    expect(find.textContaining('rejected the API key'), findsOneWidget);

    settings
      ..autoScanBlockedKind = null
      ..autoScanBlockedUntil = null;
    changes.fire();
    await tester.pump();
    expect(find.textContaining('rejected the API key'), findsNothing);
  });

  testWidgets('the Photos footer says that photos wait while the AI service '
      'cannot answer, why, and when the app looks again; switching the scan '
      'on looks at once', (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final settings = FakeSettings(
        apiKey: 'k', watcherEnabled: true, watcherDisclosureSeen: true)
      ..autoScanRestKind = AnalysisErrorKind.serverBusy
      ..autoScanRestUntil = DateTime(now.year, now.month, now.day, 23, 59);
    final intake = FakeIntake();
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      photoIntake: intake,
      requestPhotoPermission: () async => true,
    )));
    await tester.pumpAndSettle();
    final waiting = find.textContaining(
        'Watch Camera Roll is waiting (your server is busy with another '
        'analysis). Photos are kept; next try:');
    expect(waiting, findsOneWidget);

    final toggle = find.byKey(const Key('watcherToggle'));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(waiting, findsNothing, reason: 'nothing waits while it is off');
    final scans = intake.backfillScans;
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(settings.autoScanRestUntil, isNull);
    expect(intake.backfillScans, scans + 1);
    expect(waiting, findsNothing);
  });

  // The scan rests after a few photos without an answer, and one the user
  // adds then meets the daily limit: the rest is over in a minute, and
  // nothing is sent then.
  testWidgets('the daily limit while the scan rests: the Photos footer gives '
      'the limit and its end, not the next try of the rest', (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(
        apiKey: 'k', watcherEnabled: true, watcherDisclosureSeen: true)
      ..autoScanRestKind = AnalysisErrorKind.network
      ..autoScanRestUntil = DateTime(2026, 7, 31, 18, 5)
      ..isQuotaPaused = true
      ..quotaPauseUntil = DateTime(2026, 8, 1, 2, 5);
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('Watch Camera Roll is waiting (the daily quota '
            'was hit). Photos are kept; next try: Aug 1'),
        findsOneWidget);
    // It goes on by itself: not red, and nothing to press.
    expect(
        tester
            .widget<Text>(find.byKey(const Key('photosPausedNotice')))
            .style
            ?.color,
        AppColors.light.secondaryLabel);
    expect(find.byKey(const Key('photosPausedFix')), findsNothing);
    expect(find.textContaining('next try: Jul 31'), findsNothing);
  });

  testWidgets('a latched automatic scan says why — in the Photos footer, '
      'and on enable, without sweeping', (tester) async {
    // A rejected key / blocked region (perhaps found by a background run,
    // which has no snackbar) parks the automatic scan for up to a day;
    // without a visible line it just silently stopped (review 2026-10-12).
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final latched = FakeSettings(apiKey: 'k', watcherDisclosureSeen: true)
      ..autoScanBlockedKind = 'rejectedKey'
      ..autoScanBlockedUntil = DateTime.now().add(const Duration(hours: 3));
    final intake = FakeIntake();
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: latched,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      photoIntake: intake,
      requestPhotoPermission: () async => true,
    )));
    expect(find.textContaining('rejected the API key'), findsNothing,
        reason: 'watcher off: nothing is paused');
    await tester.tap(find.byKey(const Key('watcherToggle')));
    await tester.pumpAndSettle();
    expect(find.textContaining('rejected the API key'), findsNWidgets(2),
        reason: 'the enable snackbar and the line under the switch');
    expect(intake.backfillScans, 0,
        reason: 'the latch means the sweep would upload for nothing');

    latched
      ..autoScanBlockedKind = 'regionBlocked'
      ..provider = 'openai';
    await tester.pumpWidget(_wrap(SettingsScreen(
      key: const Key('again'),
      settings: latched,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      photoIntake: intake,
      requestPhotoPermission: () async => true,
    )));
    await tester.pumpAndSettle();
    expect(
        find.textContaining(
            'OpenAI is not available from this network region'),
        findsOneWidget);
    // Red, with the way to the page that fixes it.
    final line = find.byKey(const Key('photosPausedNotice'));
    expect(tester.widget<Text>(line).style?.color, AppColors.light.danger);
    await tester.tap(find.byKey(const Key('photosPausedFix')));
    await tester.pumpAndSettle();
    expect(find.byType(ProviderSettingsPage), findsOneWidget);
  });

  testWidgets('a scan paused by a dietary profile that is too long leads to '
      'the profile', (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(apiKey: 'k', watcherEnabled: true)
      ..provider = 'server'
      ..serverBaseUrl = 'https://bitewise.example.test'
      ..autoScanBlockedKind = 'profileTooLong'
      ..autoScanBlockedUntil = DateTime.now().add(const Duration(hours: 3));
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photosPausedFix')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileSettingsPage), findsOneWidget);
  });

  testWidgets('first-run card shows only without a key, and the quota '
      'banner only while paused', (tester) async {
    final fresh = FakeSettings(apiKey: '');
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: fresh,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    expect(find.byKey(const Key('firstRunCard')), findsOneWidget);
    // The mainland steer is the point of the CHINESE card; the English one
    // is neutral (owner decision R-F11, 2026-10-29).
    expect(find.textContaining('中国大陆用户'), findsNothing);
    expect(find.textContaining('VPN'), findsNothing);
    expect(AppLocalizationsZh().settingsWelcomeBody, contains('中国大陆用户'));
    expect(find.byKey(const Key('quotaPauseBanner')), findsNothing);
    // The card must not still name a button that no longer exists.
    expect(find.textContaining('Validate key'), findsNothing);

    final paused = FakeSettings(apiKey: 'k')
      ..isQuotaPaused = true
      ..quotaPauseUntil = DateTime(2026, 7, 31, 23, 30);
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: paused,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    expect(find.byKey(const Key('firstRunCard')), findsNothing);
    // The banner moved WITH the provider controls to the AI Provider
    // page; the root footer still states the pause in prose.
    await openProviderPage(tester);
    expect(find.byKey(const Key('quotaPauseBanner')), findsOneWidget);
  });

  testWidgets('the watcher toggle is ONE screen-reader stop: its name and '
      'its on/off state together', (tester) async {
    // Unmerged, VoiceOver stopped on 'Watch Camera Roll' and then on an
    // unnamed switch — the state was never read with its name.
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      photoIntake: FakeIntake(),
      requestPhotoPermission: () async => true,
    )));
    await tester.pumpAndSettle();
    final node = tester.getSemantics(find.byKey(const Key('watcherToggle')));
    expect(node.label, contains('Watch Camera Roll'));
    expect(node, isSemantics(hasToggledState: true, isToggled: true));
    expect(find.bySemanticsLabel('Watch Camera Roll'), findsOneWidget,
        reason: 'one node, not a title node plus a nameless switch');
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('the Privacy Policy row opens the published policy',
      (tester) async {
    // App Store 5.1.1(i) / Google Play: the policy must be reachable from
    // inside the app.
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final opened = <Uri>[];
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: FakeSettings(apiKey: 'k'),
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
      openUrl: (uri) async {
        opened.add(uri);
        return true;
      },
    )));
    final row = find.byKey(const Key('privacyPolicyRow'));
    await tester.scrollUntilVisible(row, 200);
    expect(find.text('Privacy Policy'), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(opened, [privacyPolicyUri]);
    expect(privacyPolicyUri.toString(),
        'https://github.com/AkiyamaKunka/Chopstats/blob/main/docs/PRIVACY.md');
  });

  // GroupedRow was a bare InkWell: VoiceOver read every navigation row,
  // the privacy link included, as static text.
  testWidgets('screen readers hear the Privacy Policy row as a link and '
      'navigation rows as buttons', (tester) async {
    final handle = tester.ensureSemantics();
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: FakeSettings(apiKey: 'k'),
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    final row = find.byKey(const Key('privacyPolicyRow'));
    await tester.scrollUntilVisible(row, 200);
    final privacy = tester.getSemantics(row);
    expect(privacy.flagsCollection.isLink, isTrue);
    expect(privacy.flagsCollection.isButton, isFalse);
    expect(privacy.label, 'Privacy Policy',
        reason: 'one label, not doubled by the wrapper');
    expect(privacy.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    final ai = tester.getSemantics(find.byKey(const Key('aiProviderRow')));
    expect(ai.flagsCollection.isButton, isTrue);
    expect(ai.flagsCollection.isLink, isFalse);
    handle.dispose();
  });

  for (final (label, fails) in <(String, Future<bool> Function(Uri))>[
    ('returns false', (_) async => false),
    ('throws', (_) async => throw StateError('no browser')),
  ]) {
    testWidgets('a Privacy Policy launch that $label shows the address',
        (tester) async {
      // A phone with no browser (or one that refuses the launch) used to
      // get no reaction at all from the row.
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_wrap(SettingsScreen(
        settings: FakeSettings(apiKey: 'k'),
        analyzer: FakeAnalyzer(),
        dao: FakeDao(),
        requestPhotoPermission: () async => true,
        openUrl: fails,
      )));
      final row = find.byKey(const Key('privacyPolicyRow'));
      await tester.scrollUntilVisible(row, 200);
      await tester.tap(row);
      await tester.pump();
      expect(
          find.text('Could not open the privacy policy. '
              'It is at $privacyPolicyUri'),
          findsOneWidget);
      // Snackbar text cannot be selected: Copy puts the address on the
      // clipboard.
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      expect(find.text('Copy'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const Key('privacyCopyAction')));
      await tester.pump();
      expect(copied, privacyPolicyUri.toString());
    });
  }

  test('the privacy-link notice names the address in Chinese too', () {
    expect(lookupAppLocalizations(const Locale('zh')).privacyOpenFailed('U'),
        '无法打开隐私政策，网址：U');
    expect(lookupAppLocalizations(const Locale('zh')).privacyCopyAction, '复制');
  });

  testWidgets('watcher toggle stays off when permission is denied',
      (tester) async {
    final settings =
        FakeSettings(watcherEnabled: false, watcherDisclosureSeen: true);

    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => false,
    )));

    await tester.ensureVisible(find.byKey(const Key('watcherToggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('watcherToggle')));
    await tester.pumpAndSettle();

    expect(settings.watcherEnabled, isFalse);
    expect(
        find.text(
            'Chopstats needs access to your photos to log them automatically.'),
        findsOneWidget);
  });
}

// ── Claude OAuth re-connect flow (server provider) ──────────────────

/// The server provider with an address and an upload key: only then does
/// Connect Claude call the server (U3).
FakeSettings _configuredServer() => FakeSettings(keys: {'server': 'up'})
  ..provider = 'server'
  ..serverBaseUrl = 'https://server.test';

Widget _serverWrap({
  required FakeSettings settings,
  required Future<({String? url, String? error})> Function() start,
  required Future<String?> Function(String) complete,
  required Future<bool> Function(Uri) openUrl,
}) =>
    MaterialApp(
        home: Scaffold(
            body: SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
      startClaudeAuth: start,
      completeClaudeAuth: complete,
      openUrl: openUrl,
    )));

void connectClaudeTests() {
  testWidgets('connect: opens the OFFICIAL url, collects code, completes',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = _configuredServer();
    final opened = <Uri>[];
    final completed = <String>[];
    await tester.pumpWidget(_serverWrap(
      settings: settings,
      start: () async =>
          (url: 'https://claude.ai/oauth/authorize?code=true', error: null),
      complete: (code) async {
        completed.add(code);
        return null;
      },
      openUrl: (uri) async {
        opened.add(uri);
        return true;
      },
    ));

    await openSubscriptionPage(tester);
    await tester.tap(find.byKey(const Key('connectClaudeButton')));
    // Fixed pumps: the busy spinner animates while the dialog is up, so
    // pumpAndSettle would wait forever.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    // RFC 8252: the system browser got Anthropic's own page.
    expect(opened.single.host, 'claude.ai');
    expect(find.text('Finish connecting Claude'), findsOneWidget);

    await tester.enterText(
        find.byKey(const Key('claudeAuthCodeField')), ' abc#state ');
    await tester.tap(find.byKey(const Key('claudeAuthSubmit')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(completed.single, 'abc#state'); // trimmed
    expect(find.textContaining('Claude connected'), findsOneWidget);
  });

  testWidgets('connect: start failure surfaces the reason, no dialog',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = _configuredServer();
    await tester.pumpWidget(_serverWrap(
      settings: settings,
      start: () async => (url: null, error: 'the CLI did not produce a URL'),
      complete: (_) async => fail('must not be called'),
      openUrl: (_) async => fail('must not be called'),
    ));
    await openSubscriptionPage(tester);
    await tester.tap(find.byKey(const Key('connectClaudeButton')));
    await tester.pumpAndSettle();
    expect(find.textContaining('did not produce'), findsOneWidget);
    expect(find.text('Finish connecting Claude'), findsNothing);
  });

  testWidgets('connect: cancelling the dialog completes nothing',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = _configuredServer();
    var completions = 0;
    await tester.pumpWidget(_serverWrap(
      settings: settings,
      start: () async => (url: 'https://claude.ai/oauth/x', error: null),
      complete: (_) async {
        completions++;
        return null;
      },
      openUrl: (_) async => true,
    ));
    await openSubscriptionPage(tester);
    await tester.tap(find.byKey(const Key('connectClaudeButton')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(completions, 0);
  });

  // U3 (run 7): the button stays (the plan rows are one tap), but with no
  // address or upload key it calls nothing and says what is missing,
  // instead of the server analyzer's English 'Set the server address and
  // key first.'.
  testWidgets('connect: without the address or upload key nothing is called',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    var starts = 0;
    for (final (url, key) in const [
      ('', 'up'),
      ('https://server.test', ''),
      ('', ''),
      ('  ', 'up'),
    ]) {
      final settings = FakeSettings(keys: {'server': key})
        ..provider = 'server'
        ..serverBaseUrl = url;
      await tester.pumpWidget(_serverWrap(
        settings: settings,
        start: () async {
          starts++;
          return (url: 'https://claude.ai/oauth/x', error: null);
        },
        complete: (_) async => fail('must not be called'),
        openUrl: (_) async => fail('must not be called'),
      ));
      await openSubscriptionPage(tester);
      expect(find.byKey(const Key('connectClaudeButton')), findsOneWidget,
          reason: 'still shown');
      await tester.tap(find.byKey(const Key('connectClaudeButton')));
      await tester.pumpAndSettle();
      expect(starts, 0, reason: 'url "$url", key "$key"');
      expect(find.text('Enter your server address and upload key above first.'),
          findsOneWidget);
      expect(find.text('Finish connecting Claude'), findsNothing);
      // Off the page, so the next case opens it fresh.
      await tester.pumpWidget(const SizedBox());
    }
    expect(AppLocalizationsZh().connectNeedsServer, '请先在上方填写服务器地址和上传密钥。');
  });

  // Connecting sends the server the upload key, then the pasted
  // authorization code (the server hands it to `claude setup-token`). The
  // consent says nothing is sent before Allow and nothing more after Stop
  // Sharing, so Connect asks first, as Describe does.
  for (final (state, consent) in [
    ('never allowed', <String>{}),
    (
      'after Stop Sharing',
      {...FakeSettings().aiConsent}..remove('server:claude'),
    ),
  ]) {
    for (final allow in [false, true]) {
      testWidgets('connect, $state: asks first; '
          '${allow ? 'Allow starts it' : 'Not now sends nothing'}',
          (tester) async {
        tester.view.physicalSize = const Size(800, 2000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final settings = _configuredServer()..aiConsent = {...consent};
        var starts = 0;
        await tester.pumpWidget(_serverWrap(
          settings: settings,
          start: () async {
            starts++;
            return (url: null, error: 'stop here');
          },
          complete: (_) async => fail('must not be called'),
          openUrl: (_) async => fail('must not be called'),
        ));
        await openSubscriptionPage(tester);
        await tester.tap(find.byKey(const Key('connectClaudeButton')));
        // Fixed pumps: the busy spinner runs while the question is up.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('aiConsentDialog')), findsOneWidget);
        expect(starts, 0, reason: 'nothing before the answer');
        // A second tap while the question is up stacks no second one.
        await tester.tap(find.byKey(const Key('connectClaudeButton')),
            warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('aiConsentDialog')), findsOneWidget);

        await tester.tap(find.byKey(
            Key(allow ? 'aiConsentAllow' : 'aiConsentNotNow')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('aiConsentDialog')), findsNothing);
        if (allow) {
          expect(starts, 1);
          expect(settings.aiConsentWrites, [('server:claude', true)]);
          // The start's reason, after the page's own lead (settings-4).
          expect(find.textContaining('stop here'), findsOneWidget);
        } else {
          expect(starts, 0);
          expect(settings.aiConsentWrites, isEmpty);
          expect(find.text('Nothing was sent.'), findsOneWidget);
        }
      });
    }
  }

  testWidgets('button hidden off the server provider and without wiring',
      (tester) async {
    final settings = FakeSettings(); // gemini
    await tester.pumpWidget(_serverWrap(
      settings: settings,
      start: () async => (url: null, error: null),
      complete: (_) async => null,
      openUrl: (_) async => true,
    ));
    expect(find.byKey(const Key('connectClaudeButton')), findsNothing);
  });
}

void importExportTests() {
  testWidgets('import: a pasted export merges and reports what happened',
      (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dao = FakeDao();
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: FakeSettings(apiKey: 'k'),
      analyzer: FakeAnalyzer(),
      dao: dao,
      requestPhotoPermission: () async => true,
    )));
    await tester.tap(find.byKey(const Key('importButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('importField')),
        '{"format":"calorie_tracker_export","version":1,'
        '"exported_at":"2026-07-30T10:00:00.000",'
        '"tables":{"meals":[{"date":"2026-07-30"}]}}');
    await tester.pump();
    await tester.tap(find.byKey(const Key('importConfirm')));
    await tester.pumpAndSettle();

    expect(dao.imported, hasLength(1));
    expect(find.textContaining('Imported 1 meal'), findsOneWidget);
  });

  testWidgets('import: a wrong file is REFUSED with a readable reason',
      (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dao = FakeDao();
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: FakeSettings(apiKey: 'k'),
      analyzer: FakeAnalyzer(),
      dao: dao,
      requestPhotoPermission: () async => true,
    )));
    await tester.tap(find.byKey(const Key('importButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('importField')), 'my shopping list');
    await tester.pump();
    await tester.tap(find.byKey(const Key('importConfirm')));
    await tester.pumpAndSettle();

    expect(find.textContaining("Chopstats can't read this"), findsOneWidget);
  });

  testWidgets('import: cancelling after PASTING writes nothing', (tester) async {
    // Cancelling an EMPTY dialog proves nothing (an unconditional import
    // of '' would also leave dao.imported empty by throwing) — paste a
    // valid payload first, so only the Cancel path can explain the
    // silence (review 2026-07-31).
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dao = FakeDao();
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: FakeSettings(apiKey: 'k'),
      analyzer: FakeAnalyzer(),
      dao: dao,
      requestPhotoPermission: () async => true,
    )));
    await tester.tap(find.byKey(const Key('importButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('importField')),
        '{"format":"calorie_tracker_export","version":1,'
        '"tables":{"meals":[{"date":"2026-07-30"}]}}');
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(dao.imported, isEmpty,
        reason: 'a pasted-but-cancelled payload must not be written');
    expect(find.textContaining('Imported'), findsNothing);
  });

  // A year of meals is 1–2 MB of JSON: bound to the 4-line field it froze
  // the first frame and cost hundreds of MB on iOS (2026-10-12). The
  // clipboard route hands it to importJson without ever touching the field.
  for (final (locale, read) in [
    (const Locale('en'), 'Read 2.0 MB from the clipboard'),
    (const Locale('zh'), '已读取 2.0 MB'),
  ]) {
    testWidgets('import [${locale.languageCode}]: a 2 MB export comes '
        'straight from the clipboard, never through the field',
        (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final payload = '{"format":"calorie_tracker_export","version":1,'
          '"tables":{"meals":[{"date":"2026-07-30","pad":"'
          '${'x' * (2 * 1024 * 1024 - 99)}"}]}}';
      expect(payload.length, 2 * 1024 * 1024);
      var reads = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          reads++;
          return <String, dynamic>{'text': payload};
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      final dao = FakeDao();
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SettingsScreen(
            settings: FakeSettings(apiKey: 'k'),
            analyzer: FakeAnalyzer(),
            dao: dao,
            requestPhotoPermission: () async => true,
          ),
        ),
      ));
      await tester.tap(find.byKey(const Key('importButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('importFromClipboard')));
      await tester.pumpAndSettle();

      expect(reads, 1);
      expect(find.text(read), findsOneWidget);
      expect(find.byKey(const Key('importField')), findsNothing,
          reason: 'the payload is never laid out as text');
      expect(
          tester
              .widgetList<EditableText>(find.byType(EditableText))
              .where((e) => e.controller.text.isNotEmpty),
          isEmpty);
      await tester.tap(find.byKey(const Key('importConfirm')));
      await tester.pumpAndSettle();

      expect(dao.imported, [payload]);
      expect(
          find.text(locale.languageCode == 'zh'
              ? '已导入 1 餐。'
              : 'Imported 1 meal.'),
          findsOneWidget);
    });
  }

  // iOS answers an empty clipboard and a paste the user did not allow the
  // same way: with nothing. The line under the button is true of both, says
  // what to do, and doing it works in the dialog that is still open.
  for (final (locale, line, read) in [
    (
      const Locale('en'),
      'No text came from the clipboard. Copy the export and try again. If '
          'your phone asks, allow the paste.',
      'Read 1 KB from the clipboard',
    ),
    (
      const Locale('zh'),
      '没有从剪贴板读到文本。请先复制导出内容，再试一次。如果手机询问，请允许粘贴。',
      '已读取 1 KB',
    ),
  ]) {
    testWidgets('import [${locale.languageCode}]: no text from the clipboard '
        'says what to do and keeps the field', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      Map<String, dynamic>? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async =>
              call.method == 'Clipboard.getData' ? clipboard : null);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      final dao = FakeDao();
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SettingsScreen(
            settings: FakeSettings(apiKey: 'k'),
            analyzer: FakeAnalyzer(),
            dao: dao,
            requestPhotoPermission: () async => true,
          ),
        ),
      ));
      await tester.tap(find.byKey(const Key('importButton')));
      await tester.pumpAndSettle();
      for (final nothing in [
        null, // empty, or a paste that was not allowed
        <String, dynamic>{'text': ' \n'},
      ]) {
        clipboard = nothing;
        await tester.tap(find.byKey(const Key('importFromClipboard')));
        await tester.pumpAndSettle();
        expect(find.text(line), findsOneWidget, reason: '$nothing');
        expect(find.byKey(const Key('importField')), findsOneWidget);
      }

      clipboard = <String, dynamic>{'text': '{"tables":{}}'};
      await tester.tap(find.byKey(const Key('importFromClipboard')));
      await tester.pumpAndSettle();
      expect(find.text(line), findsNothing);
      expect(find.text(read), findsOneWidget);
      expect(dao.imported, isEmpty, reason: 'nothing before Import is tapped');
    });
  }
}

// ─── Claude-plan model & effort choice (2026-08-05) ──────────────────

void planTuningTests() {
  Future<FakeSettings> pumpPlan(WidgetTester tester,
      {String backend = 'claude'}) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(apiKey: 'k')
      ..provider = 'server'
      ..serverBackend = backend;
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    await openSubscriptionPage(tester);
    return settings;
  }

  testWidgets('the Claude plan offers model + effort; picks persist',
      (tester) async {
    final settings = await pumpPlan(tester);
    await tester.ensureVisible(find.byKey(const Key('planModelRow')));
    await tester.tap(find.byKey(const Key('planModelRow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plan-model-haiku')));
    await tester.pumpAndSettle();
    expect(settings.serverModel, 'haiku');

    await tester.ensureVisible(find.byKey(const Key('planEffortRow')));
    await tester.tap(find.byKey(const Key('planEffortRow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plan-effort-low')));
    await tester.pumpAndSettle();
    expect(settings.serverEffort, 'low');

    // Back to server default.
    await tester.tap(find.byKey(const Key('planModelRow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plan-model-default')));
    await tester.pumpAndSettle();
    expect(settings.serverModel, '');
  });

  testWidgets('vendor plans hide the tuning rows entirely', (tester) async {
    await pumpPlan(tester, backend: 'glm');
    expect(find.byKey(const Key('planModelRow')), findsNothing,
        reason: 'GLM maps models server-side — offering a choice would '
            '400 every photo');
    expect(find.byKey(const Key('planEffortRow')), findsNothing);
  });

  group('daily summary switch (2026-10-10)', () {
    // Friends on the pre-08-16 APKs got a nightly card they never opted
    // into and could not stop short of muting the whole notification
    // channel (meal cards included) — which this screen then painted as a
    // fault with the red notifications-off remedy.
    Widget screen(FakeSettings settings) => _wrap(SettingsScreen(
          key: UniqueKey(),
          settings: settings,
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          notificationsEnabled: () async => false,
          nextSummaryAt: () async => DateTime.now(),
          openSystemSettings: () async {},
        ));

    testWidgets(
        'off persists through the store and hides the time row, the '
        'notifications-off remedy', (tester) async {
      _tallView(tester);
      final settings = FakeSettings(apiKey: 'k');
      await tester.pumpWidget(screen(settings));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const Key('summaryToggle'));
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      expect(toggle, findsOneWidget);
      expect(find.byKey(const Key('reportTimeTile')), findsOneWidget);
      expect(find.byKey(const Key('notificationsOffHint')), findsOneWidget);
      expect(find.byKey(const Key('nextSummaryRow')), findsNothing,
          reason: 'a time under "can\'t be delivered" says that it comes');

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(settings.summaryEnabled, isFalse, reason: 'persisted via update');
      expect(find.byKey(const Key('reportTimeTile')), findsNothing);
      expect(find.byKey(const Key('nextSummaryRow')), findsNothing);
      expect(find.byKey(const Key('notificationsOffHint')), findsNothing,
          reason: 'off is a choice, not a fault');
      expect(find.byKey(const Key('calorieGoalTile')), findsNothing,
          reason: 'only the summary reads the goal');
      expect(find.text('A notification each day with what you ate.'),
          findsOneWidget);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(settings.summaryEnabled, isTrue);
      expect(find.byKey(const Key('reportTimeTile')), findsOneWidget);
      expect(find.byKey(const Key('calorieGoalTile')), findsOneWidget);
    });

    testWidgets('a stored off shows the switch off from the first frame',
        (tester) async {
      _tallView(tester);
      await tester.pumpWidget(
          screen(FakeSettings(apiKey: 'k', summaryEnabled: false)));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const Key('summaryToggle'));
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(find.byKey(const Key('reportTimeTile')), findsNothing);
      expect(find.byKey(const Key('notificationsOffHint')), findsNothing);
    });
  });

  testWidgets('Notify When Logged: under Watch Camera Roll while that is on',
      (tester) async {
    _tallView(tester);
    final settings = FakeSettings(apiKey: 'k', watcherEnabled: true);
    await tester.pumpWidget(_wrap(SettingsScreen(
      settings: settings,
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => true,
    )));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('mealCardsToggle'));
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(settings.mealCards, isFalse);
    expect(settings.summaryEnabled, isTrue);
    await tester.tap(find.byKey(const Key('watcherToggle')));
    await tester.pumpAndSettle();
    expect(toggle, findsNothing);
  });

  group('next-summary row (2026-09-30)', () {
    testWidgets('quiet after days without a meal: says when the next comes, '
        'and follows once one is logged', (tester) async {
      _tallView(tester);
      final arms = ValueNotifier(0);
      addTearDown(arms.dispose);
      DateTime? next;
      await tester.pumpWidget(_wrap(SettingsScreen(
        settings: FakeSettings(apiKey: 'k'),
        analyzer: FakeAnalyzer(),
        dao: FakeDao(),
        requestPhotoPermission: () async => true,
        nextSummaryAt: () async => next,
        summaryWaitsForMeal: () => next == null,
        summaryArms: arms,
      )));
      await tester.pumpAndSettle();
      expect(find.text('After your next meal'), findsOneWidget);
      expect(find.text('Not scheduled'), findsNothing);
      final now = DateTime.now();
      next = DateTime(now.year, now.month, now.day + 1, 21, 30);
      arms.value++; // a meal logged on Today armed it
      await tester.pumpAndSettle();
      expect(find.text('Tomorrow 9:30 PM'), findsOneWidget);
      expect(find.text('After your next meal'), findsNothing);
    });

    testWidgets('a time in the morning says which day the summary is about',
        (tester) async {
      _tallView(tester);
      const line = 'Before noon, the summary is about the day before.';
      for (final (time, shown) in [
        ('08:00', true),
        ('11:59', true),
        ('12:00', false),
        ('21:30', false),
      ]) {
        await tester.pumpWidget(_wrap(SettingsScreen(
          key: UniqueKey(),
          settings: FakeSettings(apiKey: 'k')..reportTime = time,
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
        )));
        await tester.pumpAndSettle();
        expect(find.textContaining(line), shown ? findsOneWidget : findsNothing,
            reason: time);
      }
    });

    // A fresh key per pump: the probe runs in initState, and a same-typed
    // widget at the same slot would otherwise keep the old State.
    Widget screen({Future<DateTime?> Function()? next}) =>
        _wrap(SettingsScreen(
          key: UniqueKey(),
          settings: FakeSettings(apiKey: 'k'),
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          nextSummaryAt: next,
        ));

    testWidgets('shows the armed slot, today or tomorrow', (tester) async {
      _tallView(tester);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 21, 30);
      await tester.pumpWidget(screen(next: () async => today));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nextSummaryRow')), findsOneWidget);
      expect(find.textContaining('Today 9:30 PM'), findsOneWidget);
      expect(find.textContaining('Today'), findsOneWidget);
      final tomorrow = today.add(const Duration(days: 1));
      await tester.pumpWidget(screen(next: () async => tomorrow));
      await tester.pumpAndSettle();
      expect(find.textContaining('Tomorrow'), findsOneWidget);
    });

    // 2026-10-09: on a first run the startup arm sits behind the
    // notification-permission dialog; di.dart makes the probe wait for the
    // arm, so the row must stay a neutral '…' while it is pending — never a
    // red 'Not scheduled' — and settle on the slot once the arm completes.
    testWidgets('a probe still waiting on the startup arm shows …, then slot',
        (tester) async {
      _tallView(tester);
      final now = DateTime.now();
      final slot = DateTime(now.year, now.month, now.day + 1, 21, 30);
      final armed = Completer<DateTime?>();
      await tester.pumpWidget(screen(next: () => armed.future));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('nextSummaryRow')), findsOneWidget);
      expect(find.text('…'), findsOneWidget);
      expect(find.textContaining('Not scheduled'), findsNothing);
      armed.complete(slot);
      await tester.pumpAndSettle();
      expect(find.text('…'), findsNothing);
      expect(find.textContaining('Not scheduled'), findsNothing);
      expect(find.textContaining('Tomorrow'), findsOneWidget);
      expect(find.textContaining('Tomorrow 9:30 PM'), findsOneWidget);
    });

    testWidgets('background-scan row: last OS launch, or "Not run yet"',
        (tester) async {
      Widget bg(Future<DateTime?> Function()? last) => _wrap(SettingsScreen(
            key: UniqueKey(),
            settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
            analyzer: FakeAnalyzer(),
            dao: FakeDao(),
            requestPhotoPermission: () async => true,
            lastBackgroundScan: last,
          ));
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1, 14, 2);
      await tester.pumpWidget(bg(() async => yesterday));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backgroundScanRow')), findsOneWidget);
      expect(find.textContaining('Yesterday 2:02 PM'), findsOneWidget);
      await tester.pumpWidget(bg(() async => null));
      await tester.pumpAndSettle();
      expect(find.text('Not run yet'), findsOneWidget);
      await tester.pumpWidget(bg(null));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backgroundScanRow')), findsNothing);
    });

    // True in any font, so a computer without the iPhone's checks it too;
    // row_fit_layout_test measures the widths a phone has.
    testWidgets('a day and a time too long for the line go under the title, '
        'and neither is cut', (tester) async {
      tester.view.physicalSize = const Size(375, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final now = DateTime.now();
      DateTime at(int days) =>
          DateTime(now.year, now.month, now.day + days, 22, 45);
      await tester.pumpWidget(_wrap(SettingsScreen(
        settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
        analyzer: FakeAnalyzer(),
        dao: FakeDao(),
        requestPhotoPermission: () async => true,
        lastBackgroundScan: () async => at(-1),
        nextSummaryAt: () async => at(1),
      )));
      await tester.pumpAndSettle();
      for (final (key, title, value) in const [
        ('backgroundScanRow', 'Background Scan', 'Yesterday 10:45 PM'),
        ('nextSummaryRow', 'Next Summary', 'Tomorrow 10:45 PM'),
      ]) {
        Finder shown(String text) => find.descendant(
            of: find.byKey(Key(key)), matching: find.text(text));
        for (final text in [title, value]) {
          final drawn = tester.renderObject<RenderParagraph>(shown(text));
          expect(drawn.didExceedMaxLines, isFalse, reason: text);
        }
        expect(tester.getTopLeft(shown(value)).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(shown(title)).dy),
            reason: value);
      }
    });

    // 2026-10-19: the launch time kept advancing through the Oct 11 and
    // Oct 15 stalls while no run logged a thing; the recorded runs say so.
    testWidgets('a stuck background scan turns the row red and the footer '
        'says to open the app once', (tester) async {
      Widget bg({
        bool stuck = true,
        bool watcher = true,
        bool refreshOn = true,
      }) =>
          _wrap(SettingsScreen(
            key: UniqueKey(),
            settings: FakeSettings(apiKey: 'k', watcherEnabled: watcher),
            analyzer: FakeAnalyzer(),
            dao: FakeDao(),
            requestPhotoPermission: () async => true,
            lastBackgroundScan: () async => DateTime.now(),
            backgroundRefreshEnabled: () async => refreshOn,
            backgroundScanStuck: () async => stuck,
            openSystemSettings: () async {},
          ));
      const hint = 'Background scan is stuck';
      await tester.pumpWidget(bg());
      await tester.pumpAndSettle();
      expect(find.textContaining(hint), findsOneWidget);
      expect(find.textContaining('Today'), findsOneWidget,
          reason: 'the last launch time stays in the row');
      final badge = tester.widget<RowBadge>(find.descendant(
          of: find.byKey(const Key('backgroundScanRow')),
          matching: find.byType(RowBadge)));
      final context =
          tester.element(find.byKey(const Key('backgroundScanRow')));
      expect(badge.color, Theme.of(context).colorScheme.error);

      for (final quiet in [
        bg(stuck: false),
        bg(watcher: false),
        bg(refreshOn: false), // the Off remedy says what to do already
      ]) {
        await tester.pumpWidget(quiet);
        await tester.pumpAndSettle();
        expect(find.textContaining(hint), findsNothing);
      }
      // Watcher off: no red row either — no row at all (review 171, C8:
      // Android runs no job then; iOS waits for the watcher, U21).
      await tester.pumpWidget(bg(watcher: false));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backgroundScanRow')), findsNothing);
    });

    // 2026-10-10: iOS alone decides when BGAppRefresh launches the scan (a
    // few times a day), and swiping the app away in the app switcher stops
    // every launch until the next open — so a 后台扫描 time that stopped
    // advancing looked exactly like a bug. The Background scan page says so,
    // on iOS only (Android's WorkManager survives a swipe-away); the Photos
    // footer says in short when photos are checked.
    // 2026-11-28: the hint was rewritten after a noon meal waited until
    // 23:05 (no background turn came all day): it now says when new photos
    // are checked (the open app, or iOS's background turn), that iOS's
    // turn can be hours apart and lasts about 30 seconds, and keeps the
    // swipe-away sentence. "usually a few times a day" promised more than
    // iOS gave.
    testWidgets('iOS: the Photos footer says when photos are checked, and the '
        'Background scan page explains the OS cadence and force-quit',
        (tester) async {
      _tallView(tester);
      const short = 'now and then in the background; iOS decides when';
      Widget bg({
        Future<DateTime?> Function()? last,
        bool refreshOn = true,
      }) =>
          _wrap(SettingsScreen(
            key: UniqueKey(),
            settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
            analyzer: FakeAnalyzer(),
            dao: FakeDao(),
            requestPhotoPermission: () async => true,
            lastBackgroundScan: last,
            backgroundRefreshEnabled: () async => refreshOn,
            openSystemSettings: () async {},
          ));
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1, 14, 2);
      await tester.pumpWidget(bg(last: () async => yesterday));
      await tester.pumpAndSettle();
      expect(find.textContaining('Yesterday 2:02 PM'), findsOneWidget);
      expect(find.textContaining(short), findsOneWidget);
      expect(find.textContaining('app switcher'), findsNothing,
          reason: 'one tap away, on the page behind the row');
      await tester.tap(find.byKey(const Key('backgroundScanRow')));
      await tester.pumpAndSettle();
      expect(find.textContaining('when iOS gives it a short background turn'),
          findsOneWidget);
      expect(find.textContaining('it can be hours'), findsOneWidget);
      expect(find.textContaining('app switcher'), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      // Refresh off: the red 'Off' remedy is the explanation.
      await tester.pumpWidget(bg(last: () async => null, refreshOn: false));
      await tester.pumpAndSettle();
      expect(find.text('Off'), findsOneWidget);
      expect(find.textContaining(short), findsNothing,
          reason: 'no background check to promise');
      expect(find.textContaining('They are checked when you open Chopstats.'),
          findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Android: no force-quit note — WorkManager survives a swipe',
        (tester) async {
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1, 14, 2);
      await tester.pumpWidget(_wrap(SettingsScreen(
        key: UniqueKey(),
        settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
        analyzer: FakeAnalyzer(),
        dao: FakeDao(),
        requestPhotoPermission: () async => true,
        lastBackgroundScan: () async => yesterday,
        backgroundRefreshEnabled: () async => true,
        openSystemSettings: () async {},
      )));
      await tester.pumpAndSettle();
      expect(find.textContaining('Yesterday 2:02 PM'), findsOneWidget);
      expect(find.textContaining('app switcher'), findsNothing);
      expect(find.textContaining('background turn'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    // The phone can hold the scan back with no Restricted setting to show
    // for it: a maker's own launch switch, or Android's limits on an app
    // that was not opened for days. The row then kept an old time in its
    // usual colour, and the missing meals read as a fault of the app.
    group('no background scan for a day', () {
      const held = 'No background scan since';
      final row = find.byKey(const Key('backgroundScanRow'));

      DateTime daysAgo(int days) {
        final now = DateTime.now();
        return DateTime(now.year, now.month, now.day - days, 14, 2);
      }

      Future<void> open(
        WidgetTester tester, {
        required Future<DateTime?> Function() last,
        bool watcher = true,
        bool allowed = true,
        Future<void> Function()? openSettings,
      }) async {
        tester.view.physicalSize = const Size(800, 3000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(_wrap(SettingsScreen(
          key: UniqueKey(),
          settings: FakeSettings(
              apiKey: 'k',
              watcherEnabled: watcher,
              watcherDisclosureSeen: true),
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          lastBackgroundScan: last,
          backgroundRefreshEnabled: () async => allowed,
          openSystemSettings: openSettings ?? () async {},
        )));
        await tester.pumpAndSettle();
      }

      bool red(WidgetTester tester) =>
          tester
              .widget<RowBadge>(
                  find.descendant(of: row, matching: find.byType(RowBadge)))
              .color ==
          Theme.of(tester.element(row)).colorScheme.error;

      testWidgets('Android: the row is red, says what to allow, and opens '
          'App info', (tester) async {
        var opened = 0;
        await open(tester,
            last: () async => daysAgo(3), openSettings: () async => opened++);
        expect(red(tester), isTrue);
        final date = DateFormat.MMMd('en').format(daysAgo(3));
        expect(
            find.textContaining('$held $date. Your phone may be holding '
                'Chopstats back: in App info, set battery use to '
                'Unrestricted'),
            findsOneWidget);
        await tester.tap(row);
        await tester.pump();
        expect(opened, 1);
        await tester.tap(find.byKey(const Key('backgroundHeldOpenSettings')));
        await tester.pump();
        expect(opened, 2);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      testWidgets('Android: not within a day, not before the first scan, not '
          'over the Restricted remedy', (tester) async {
        final recently = DateTime.now().subtract(const Duration(hours: 23));
        for (final last in [recently, null]) {
          await open(tester, last: () async => last);
          expect(red(tester), isFalse, reason: '$last');
          expect(find.textContaining(held), findsNothing, reason: '$last');
        }
        await open(tester, last: () async => daysAgo(3), allowed: false);
        expect(find.text('Restricted'), findsOneWidget);
        expect(find.textContaining(held), findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      // Off, no scan is due; the time of the last one is forgotten then
      // (background_glue.dart syncBackgroundScan). The screen may have
      // read it before.
      testWidgets('Android: Watch Camera Roll just switched on is not blamed '
          'on the phone', (tester) async {
        DateTime? last = daysAgo(9);
        await open(tester, last: () async => last, watcher: false);
        expect(row, findsNothing);
        expect(find.textContaining(held), findsNothing);
        last = null;
        await tester.tap(find.byKey(const Key('watcherToggle')));
        await tester.pumpAndSettle();
        expect(red(tester), isFalse);
        expect(find.text('Not run yet'), findsOneWidget);
        expect(find.textContaining(held), findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      testWidgets('iPhone: nothing new, its footer explains the gaps',
          (tester) async {
        await open(tester, last: () async => daysAgo(3));
        expect(red(tester), isFalse);
        expect(find.textContaining(held), findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    });

    // U21 (run 7): the background job records its launches whatever the
    // watcher is, so a fresh iPhone install showed 'Not run yet', a time
    // or a red 'Off' for a scan it never asked for.
    testWidgets('iOS: the row and its footer line wait for Watch Camera Roll',
        (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1, 14, 2);
      final settings = FakeSettings(apiKey: 'k', watcherDisclosureSeen: true);
      for (final refreshOn in [true, false]) {
        await tester.pumpWidget(_wrap(SettingsScreen(
          key: UniqueKey(),
          settings: settings,
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          lastBackgroundScan: () async => yesterday,
          backgroundRefreshEnabled: () async => refreshOn,
          openSystemSettings: () async {},
        )));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('backgroundScanRow')), findsNothing,
            reason: 'refresh ${refreshOn ? 'on' : 'off'}');
        expect(find.textContaining('app switcher'), findsNothing);
        expect(find.text('Off'), findsNothing);
        // What turning it on sends is said, and the days can be changed first.
        expect(find.text('Check Earlier Photos'), findsOneWidget);
        expect(
            find.textContaining('While it is on, new photos are sent to '
                'Gemini, food or not. Turning it on also sends the photos of '
                'the last 2 days.'),
            findsOneWidget);
        expect(find.byKey(const Key('skipNearCopiesRow')), findsNothing);
      }
      // Turning the watcher on brings both back.
      await tester.tap(find.byKey(const Key('watcherToggle')));
      await tester.pumpAndSettle();
      expect(settings.watcherEnabled, isTrue);
      expect(find.byKey(const Key('backgroundScanRow')), findsOneWidget);
      expect(find.text('Off'), findsOneWidget, reason: 'refresh is off');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    // Review 171, C8: with the watcher off Android registers no job (the
    // summary is an OS alarm, os_summary.dart), so a last-run time says
    // nothing; the Restricted setting still blocks the summary's alarm,
    // and the summary's own group says so (the next group).
    testWidgets('Android: the row waits for Watch Camera Roll too',
        (tester) async {
      _tallView(tester);
      for (final refreshOn in [true, false]) {
        await tester.pumpWidget(_wrap(SettingsScreen(
          key: UniqueKey(),
          settings: FakeSettings(apiKey: 'k'),
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          lastBackgroundScan: () async => DateTime.now(),
          backgroundRefreshEnabled: () async => refreshOn,
          openSystemSettings: () async {},
        )));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('backgroundScanRow')), findsNothing,
            reason: 'restricted: ${!refreshOn}');
        expect(find.text('Not run yet'), findsNothing);
      }
      // The summary's warning still says Restricted (it is on by default).
      expect(find.byKey(const Key('summaryRestrictedHint')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('Background App Refresh off → the row becomes the remedy',
        (tester) async {
      // iOS refuses every BGTask request while the system switch (or Low
      // Power Mode) is off, and the plugin swallows the error: the row
      // must say so instead of "not run yet" forever.
      var opened = 0;
      await tester.pumpWidget(_wrap(SettingsScreen(
        key: UniqueKey(),
        settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
        analyzer: FakeAnalyzer(),
        dao: FakeDao(),
        requestPhotoPermission: () async => true,
        lastBackgroundScan: () async => null,
        backgroundRefreshEnabled: () async => false,
        openSystemSettings: () async => opened++,
      )));
      await tester.pumpAndSettle();
      // Bare 'Off' (the red icon and chevron point to the remedy): 'Off in
      // Settings' cut the 'Background scan' title (row_fit_layout_test).
      expect(find.text('Off'), findsOneWidget);
      expect(find.text('Not run yet'), findsNothing);
      await tester
          .ensureVisible(find.byKey(const Key('backgroundScanRow')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('backgroundScanRow')));
      await tester.pump();
      expect(opened, 1);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    // 2026-10-10: on Android the same probe answers for the user-set 电池 ›
    // 受限 bucket (ActivityManager.isBackgroundRestricted), which parks the
    // periodic WorkManager job — the closed-app scan AND the nightly
    // summary — for days. Until now the row showed 'Not run yet' / a
    // frozen time with no hint and no link, exactly like a healthy phone.
    testWidgets('Android Restricted battery → "Restricted", tap opens App info',
        (tester) async {
      _tallView(tester);
      var opened = 0;
      await tester.pumpWidget(_wrap(SettingsScreen(
        key: UniqueKey(),
        settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
        analyzer: FakeAnalyzer(),
        dao: FakeDao(),
        requestPhotoPermission: () async => true,
        lastBackgroundScan: () async => null,
        backgroundRefreshEnabled: () async => false,
        openSystemSettings: () async => opened++,
      )));
      await tester.pumpAndSettle();
      // Named after the switch the chevron leads to (App battery usage ›
      // Restricted), not iOS's 'Off'.
      expect(find.text('Restricted'), findsOneWidget);
      expect(find.text('Off'), findsNothing);
      expect(find.text('Not run yet'), findsNothing);
      await tester
          .ensureVisible(find.byKey(const Key('backgroundScanRow')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('backgroundScanRow')));
      await tester.pump();
      expect(opened, 1);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('an unanswered Android probe keeps the plain row',
        (tester) async {
      // No channel (an older native build) → null: no remedy, the last-run
      // time still shows, and a tap opens what the scans did, not App info.
      SharedPreferences.setMockInitialValues({});
      var opened = 0;
      await tester.pumpWidget(_wrap(SettingsScreen(
        key: UniqueKey(),
        settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
        analyzer: FakeAnalyzer(),
        dao: FakeDao(),
        requestPhotoPermission: () async => true,
        lastBackgroundScan: () async => null,
        backgroundRefreshEnabled: () async => null,
        openSystemSettings: () async => opened++,
      )));
      await tester.pumpAndSettle();
      expect(find.text('Not run yet'), findsOneWidget);
      expect(find.text('Restricted'), findsNothing);
      await tester
          .ensureVisible(find.byKey(const Key('backgroundScanRow')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('backgroundScanRow')));
      await tester.pumpAndSettle();
      expect(opened, 0);
      expect(find.byKey(const Key('diagBackgroundRuns')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('nothing armed → "Not scheduled"; no probe → no row',
        (tester) async {
      _tallView(tester);
      await tester.pumpWidget(screen(next: () async => null));
      await tester.pumpAndSettle();
      expect(find.text('Not scheduled'), findsOneWidget);
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nextSummaryRow')), findsNothing);
    });
  });

  group('notifications-off remedy (2026-09-28)', () {
    // On iOS a declined notification permission makes every scheduled
    // daily summary vanish with no trace. The report section must say so
    // and offer the only fix, and must clear itself when the user comes
    // back from system settings.
    Widget screen({Future<bool?> Function()? enabled,
            Future<void> Function()? open}) =>
        _wrap(SettingsScreen(
          settings: FakeSettings(apiKey: 'k'),
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          notificationsEnabled: enabled,
          openSystemSettings: open,
        ));

    testWidgets('iOS, asked long ago (no dialog comes): the button opens '
        'system settings', (tester) async {
      debugRequestNotificationPermission = () async => false;
      addTearDown(() {
        debugRequestNotificationPermission = null;
        debugForgetNotificationAsk();
      });
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      var opened = 0;
      await tester.pumpWidget(screen(
          enabled: () async => false, open: () async => opened++));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notificationsOffHint')), findsOneWidget);
      expect(find.text('Allow notifications'), findsOneWidget);
      // Nobody has refused anything yet, as far as the app knows.
      expect(find.text('To get the daily summary, allow notifications.'),
          findsOneWidget);
      expect(find.byIcon(Icons.notifications_off_outlined), findsNothing);
      await tester.ensureVisible(
          find.byKey(const Key('notificationsOffOpenSettings')));
      await tester.tap(find.byKey(const Key('notificationsOffOpenSettings')));
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(find.text('Open system settings'), findsOneWidget);
      expect(find.textContaining('Notifications are off'), findsOneWidget);
      expect(find.byIcon(Icons.notifications_off_outlined), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('meal alerts without the summary: the notice stands under '
        'their switch, and only once', (tester) async {
      _tallView(tester);
      debugRequestNotificationPermission = () async => false;
      addTearDown(() {
        debugRequestNotificationPermission = null;
        debugForgetNotificationAsk();
      });
      var opened = 0;
      await tester.pumpWidget(_wrap(SettingsScreen(
        settings: FakeSettings(
            apiKey: 'k', watcherEnabled: true, summaryEnabled: false),
        analyzer: FakeAnalyzer(),
        dao: FakeDao(),
        requestPhotoPermission: () async => true,
        notificationsEnabled: () async => false,
        openSystemSettings: () async => opened++,
      )));
      await tester.pumpAndSettle();
      final hint = find.byKey(const Key('mealCardsOffHint'));
      expect(tester.widget<Text>(hint).data,
          'To be told when a meal is logged, allow notifications.');
      await tester.tap(find.byKey(const Key('mealCardsOffOpenSettings')));
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(tester.widget<Text>(hint).data,
          'Notifications are off, so nothing tells you when a meal is '
              'logged.');

      await tester.tap(find.byKey(const Key('mealCardsToggle')));
      await tester.pumpAndSettle();
      expect(hint, findsNothing, reason: 'off is a choice');
      await tester.tap(find.byKey(const Key('mealCardsToggle')));
      await tester.pumpAndSettle();
      expect(hint, findsOneWidget);

      await tester.tap(find.byKey(const Key('summaryToggle')));
      await tester.pumpAndSettle();
      expect(hint, findsNothing);
      expect(find.byKey(const Key('notificationsOffHint')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    // The Play push (2026-11-13): Android 13+ asks once, in context
    // (notification_permission.dart). Until then the row's button asks;
    // after, it opens the app's notification settings page, or App info on
    // a native build without that method.
    group('Android', () {
      late int requests;
      late List<String> nativeCalls;
      setUp(() {
        SharedPreferences.setMockInitialValues({});
        requests = 0;
        nativeCalls = [];
        debugRequestNotificationPermission = () async {
          requests++;
          return false;
        };
      });
      tearDown(() {
        debugRequestNotificationPermission = null;
        debugForgetNotificationAsk();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(backgroundRestrictionChannel, null);
      });

      Future<void> tapRemedy(WidgetTester tester) async {
        await tester.ensureVisible(
            find.byKey(const Key('notificationsOffOpenSettings')));
        await tester.tap(find.byKey(const Key('notificationsOffOpenSettings')));
        await tester.pumpAndSettle();
      }

      testWidgets('never asked → "Allow notifications" shows the dialog; '
          'then the button opens the notification settings', (tester) async {
        _tallView(tester);
        // Android's dialog takes the focus while it is up.
        debugRequestNotificationPermission = () async {
          requests++;
          tester.binding
              .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          tester.binding
              .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          return false;
        };
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(backgroundRestrictionChannel,
                (call) async {
          nativeCalls.add(call.method);
          return true;
        });
        var opened = 0;
        await tester.pumpWidget(screen(
            enabled: () async => false, open: () async => opened++));
        await tester.pumpAndSettle();
        expect(find.text('Allow notifications'), findsOneWidget);
        await tapRemedy(tester);
        expect(requests, 1);
        expect(nativeCalls, isEmpty);
        // Denied: the button now leads to the settings page.
        expect(find.text('Open system settings'), findsOneWidget);
        await tapRemedy(tester);
        expect(requests, 1, reason: 'never a second dialog');
        expect(nativeCalls, ['openNotificationSettings']);
        expect(opened, 0, reason: 'the notification page, not App info');
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      // Review (finding 8): Android 12 and older has no dialog, and a
      // denial Android no longer asks about shows none: the first tap
      // used to do nothing.
      testWidgets('never asked, and no dialog comes up: the first tap opens '
          'the notification settings', (tester) async {
        _tallView(tester);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(backgroundRestrictionChannel,
                (call) async {
          nativeCalls.add(call.method);
          return true;
        });
        await tester.pumpWidget(
            screen(enabled: () async => false, open: () async {}));
        await tester.pumpAndSettle();
        expect(find.text('Allow notifications'), findsOneWidget);
        await tapRemedy(tester);
        expect(requests, 1);
        expect(nativeCalls, ['openNotificationSettings']);
        expect(find.text('Open system settings'), findsOneWidget);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      testWidgets('an older native build falls back to App info',
          (tester) async {
        _tallView(tester);
        SharedPreferences.setMockInitialValues(
            {notificationPermissionAskedPrefsKey: true});
        // A native build without openNotificationSettings.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(backgroundRestrictionChannel,
                (call) async {
          nativeCalls.add(call.method);
          throw MissingPluginException();
        });
        var opened = 0;
        await tester.pumpWidget(screen(
            enabled: () async => false, open: () async => opened++));
        await tester.pumpAndSettle();
        expect(find.text('Open system settings'), findsOneWidget);
        await tapRemedy(tester);
        expect(nativeCalls, ['openNotificationSettings']);
        expect(opened, 1);
        expect(requests, 0);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      testWidgets('switching the summary on asks, once', (tester) async {
        _tallView(tester);
        final settings = FakeSettings(apiKey: 'k', summaryEnabled: false);
        await tester.pumpWidget(_wrap(SettingsScreen(
          settings: settings,
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
        )));
        await tester.pumpAndSettle();
        expect(requests, 0, reason: 'opening Settings asks nothing');
        for (var i = 0; i < 2; i++) {
          await tester.tap(find.byKey(const Key('summaryToggle')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('summaryToggle')));
          await tester.pumpAndSettle();
        }
        expect(settings.summaryEnabled, isFalse);
        expect(requests, 1);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      testWidgets('switching Watch Camera Roll on asks after its photo '
          'prompt', (tester) async {
        _tallView(tester);
        final order = <String>[];
        debugRequestNotificationPermission = () async {
          order.add('notifications');
          return true;
        };
        final settings = FakeSettings(
            apiKey: 'k', watcherDisclosureSeen: true, summaryEnabled: false);
        await tester.pumpWidget(_wrap(SettingsScreen(
          settings: settings,
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async {
            order.add('photos');
            return true;
          },
        )));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('watcherToggle')));
        await tester.pumpAndSettle();
        expect(settings.watcherEnabled, isTrue);
        expect(order, ['photos', 'notifications']);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      testWidgets('photos refused → the watcher stays off and nothing more '
          'is asked', (tester) async {
        _tallView(tester);
        final settings = FakeSettings(apiKey: 'k', watcherDisclosureSeen: true);
        await tester.pumpWidget(_wrap(SettingsScreen(
          settings: settings,
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => false,
        )));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('watcherToggle')));
        await tester.pumpAndSettle();
        expect(settings.watcherEnabled, isFalse);
        expect(requests, 0);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      testWidgets('iOS: switching the summary on asks too', (tester) async {
        _tallView(tester);
        final settings = FakeSettings(apiKey: 'k', summaryEnabled: false);
        await tester.pumpWidget(_wrap(SettingsScreen(
          settings: settings,
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
        )));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('summaryToggle')));
        await tester.pumpAndSettle();
        expect(settings.summaryEnabled, isTrue);
        expect(requests, 1);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    });

    testWidgets('on, or unknown → no row', (tester) async {
      await tester.pumpWidget(screen(enabled: () async => true));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notificationsOffHint')), findsNothing);
      await tester.pumpWidget(screen(enabled: () async => null));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notificationsOffHint')), findsNothing);
      await tester.pumpWidget(screen()); // not probed at all (tests/Android)
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notificationsOffHint')), findsNothing);
    });

    testWidgets('re-probes on resume and clears itself', (tester) async {
      _tallView(tester);
      var enabled = false;
      await tester.pumpWidget(screen(enabled: () async => enabled));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notificationsOffHint')), findsOneWidget);
      enabled = true; // the user flipped it in system settings…
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notificationsOffHint')), findsNothing);
    });

    testWidgets('a throwing probe keeps the row hidden', (tester) async {
      await tester.pumpWidget(
          screen(enabled: () async => throw StateError('no channel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notificationsOffHint')), findsNothing);
    });
  });

  // The Play push (2026-11-13): Android's summary is an OS alarm, and
  // Android's battery 'Restricted' setting blocks alarms as well as jobs.
  // The warning belongs to the summary, so it shows with the watcher off
  // (and in a build without photo watching), but only while the summary
  // is on, and only on Android (iOS cards need no background refresh).
  group('Android: the summary under a Restricted battery setting', () {
    Widget screen({
      bool summary = true,
      bool watcher = false,
      Future<bool?> Function()? refresh,
      Future<void> Function()? open,
      bool withLastRun = true,
    }) =>
        _wrap(SettingsScreen(
          key: UniqueKey(),
          settings: FakeSettings(
              apiKey: 'k', summaryEnabled: summary, watcherEnabled: watcher),
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          lastBackgroundScan: withLastRun ? () async => null : null,
          backgroundRefreshEnabled: refresh,
          openSystemSettings: open,
        ));

    testWidgets('Restricted → the summary says it cannot arrive, and the '
        'button opens App info', (tester) async {
      _tallView(tester);
      var opened = 0;
      await tester.pumpWidget(screen(
          refresh: () async => false, open: () async => opened++));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('summaryRestrictedHint')), findsOneWidget);
      expect(find.textContaining('Restricted'), findsOneWidget);
      await tester.ensureVisible(
          find.byKey(const Key('summaryRestrictedOpenSettings')));
      await tester.tap(find.byKey(const Key('summaryRestrictedOpenSettings')));
      await tester.pump();
      expect(opened, 1);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('without the last-run probe the setting is still read',
        (tester) async {
      _tallView(tester);
      await tester.pumpWidget(screen(
          refresh: () async => false, open: () async {}, withLastRun: false));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('summaryRestrictedHint')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('not Restricted, unknown, or the summary off → no warning',
        (tester) async {
      _tallView(tester);
      for (final quiet in [
        screen(refresh: () async => true),
        screen(refresh: () async => null),
        screen(),
        screen(refresh: () async => false, summary: false),
      ]) {
        await tester.pumpWidget(quiet);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('summaryRestrictedHint')), findsNothing);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('both on → the Photos row and the summary each say it',
        (tester) async {
      _tallView(tester);
      await tester.pumpWidget(screen(
          watcher: true, refresh: () async => false, open: () async {}));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backgroundScanRow')), findsOneWidget);
      expect(find.byKey(const Key('summaryRestrictedHint')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('iOS: Background App Refresh off says nothing about the '
        'summary', (tester) async {
      _tallView(tester);
      await tester.pumpWidget(screen(
          watcher: true, refresh: () async => false, open: () async {}));
      await tester.pumpAndSettle();
      expect(find.text('Off'), findsOneWidget, reason: 'the scan row');
      expect(find.byKey(const Key('summaryRestrictedHint')), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}

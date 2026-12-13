// Settings › AI provider › Test This Provider sends the API key, a prompt
// and a test photo to the AI service (ProviderDiagnostics.run in
// ui/diagnostics.dart). None of it may leave before the consent question
// is answered Allow (App Store 5.1.2(i)).
//
// ai_consent_test checks that Not now leaves the test page closed, and
// ai_send_sites_test pins where the diagnostics are built and run. This
// test checks what reaches the AI service itself. A run started in the
// row's onTap ahead of the question, with the page opened after it,
// passed the other two (h1212 tests-lane review, 2026-12-12).
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/diagnostics_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

/// The analyzer, with every call that would reach the AI service written
/// down.
class _Recording extends FakeAnalyzer {
  final sent = <String>[];

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) {
    sent.add('analyzePhoto');
    return super.analyzePhoto(originalBytes, recentMeals: recentMeals);
  }

  @override
  Future<Map<String, dynamic>?> textIntent(String prompt) {
    sent.add('textIntent');
    return super.textIntent(prompt);
  }

  @override
  Future<String?> validateKey(String apiKey) {
    sent.add('validateKey');
    return super.validateKey(apiKey);
  }

  @override
  Future<KeyProbe> probeKey(String apiKey) {
    sent.add('probeKey');
    return super.probeKey(apiKey);
  }

  @override
  Future<Map<String, dynamic>?> leftoverIntent(
      Uint8List originalBytes, String originalCompact) {
    sent.add('leftoverIntent');
    return super.leftoverIntent(originalBytes, originalCompact);
  }
}

Widget _app(Widget home) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Test This Provider: nothing reaches the AI before Allow, '
      'and the checks send only once they are run', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    // A key the checks would send, to a recipient never allowed.
    final settings = FakeSettings(apiKey: 'k')..aiConsent = {};
    final analyzer = _Recording();
    await tester.pumpWidget(
        _app(ProviderSettingsPage(settings: settings, analyzer: analyzer)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('testProviderButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('aiConsentDialog')), findsOneWidget);
    expect(analyzer.sent, isEmpty,
        reason: 'the question is still open: no key probe, prompt or '
            'photo may have gone yet');
    await tester.tap(find.byKey(const Key('aiConsentNotNow')));
    await tester.pumpAndSettle();
    expect(find.byType(DiagnosticsScreen), findsNothing);
    expect(analyzer.sent, isEmpty, reason: 'Not now sends nothing');

    // Allow opens the page; the checks still wait for Run checks.
    await tester.tap(find.byKey(const Key('testProviderButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('aiConsentAllow')));
    await tester.pumpAndSettle();
    expect(find.byType(DiagnosticsScreen), findsOneWidget);
    expect(analyzer.sent, isEmpty);
    await tester.tap(find.byKey(const Key('runDiagnostics')));
    await tester.pumpAndSettle();
    // The recording sees the sends: the key probe, the prompt, the photo.
    expect(analyzer.sent,
        containsAll(['probeKey', 'textIntent', 'analyzePhoto']));
  });
}

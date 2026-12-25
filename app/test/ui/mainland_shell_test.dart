// The app shell in the mainland edition (core/mainland_edition.dart): a
// setup link sets nothing up.
import 'dart:async';

import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

AppLocalizations _l(String lang) => lookupAppLocalizations(Locale(lang));

Future<void> _launch(WidgetTester tester, UiServices services,
    {String lang = 'en'}) async {
  await tester.pumpWidget(MaterialApp(
    locale: Locale(lang),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: HomeShell(services: services),
  ));
  await tester.pumpAndSettle();
}

/// Qwen in use, allowed under the consent text from before versions were
/// recorded: the shell asks the consent-update question at launch.
FakeSettings _olderGrant() => FakeSettings(keys: {'qwen': 'k'})
  ..provider = 'qwen'
  ..aiConsent = {'qwen'}
  ..aiConsentVersions = {};

void main() {
  tearDown(() => debugMainlandEditionOverride = null);

  group('a setup link', () {
    const key = 'k1234567890abcdef';
    final link = Uri.parse('bitewise://setup?server=https%3A%2F%2F10.0.0.7'
        '&key=$key&backend=claude');
    final question = find.byKey(const Key('setupLinkConfirm'));

    late StreamController<Uri> links;
    setUp(() => links = StreamController<Uri>.broadcast());
    tearDown(() => links.close());

    UiServices services(FakeSettings settings) => UiServices(
          dao: FakeDao(),
          analyzer: FakeAnalyzer(),
          executor: FakeExecutor(),
          settings: settings,
          picker: FakePicker(),
          requestPhotoPermission: () async => true,
          setupLinks: links.stream,
        );

    FakeSettings qwen() =>
        FakeSettings(keys: {'qwen': 'k'})..provider = 'qwen';

    void expectNothingSaved(FakeSettings settings) {
      expect(settings.provider, 'qwen');
      expect(settings.serverSetups, isEmpty);
      expect(settings.serverBaseUrl, '');
      expect(settings.aiConsentWrites, isEmpty);
      expect(settings.updateCalls, 0);
    }

    for (final lang in ['zh', 'en']) {
      testWidgets('[$lang] says once that there is no such service, and '
          'saves nothing', (tester) async {
        debugMainlandEditionOverride = true;
        final settings = qwen();
        await _launch(tester, services(settings), lang: lang);
        links
          ..add(link)
          ..add(link);
        await tester.pumpAndSettle();
        expect(question, findsNothing);
        final said = find.text(_l(lang).setupLinkMainland);
        expect(said, findsOneWidget);
        expectNothingSaved(settings);
        // Said once, and the tab is the one it was.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(said, findsNothing);
        expect(find.byKey(const Key('addMealFab')), findsOneWidget);
      });
    }

    testWidgets('one that would set nothing up anyway gets the same answer; '
        'one that is not ours stays ignored', (tester) async {
      debugMainlandEditionOverride = true;
      final settings = qwen();
      await _launch(tester, services(settings));
      links.add(Uri.parse('ShareMedia-app://dataUrl=x'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      links.add(Uri.parse('bitewise://setup?server=ftp%3A%2F%2Fx&key=$key'));
      await tester.pumpAndSettle();
      expect(find.text(_l('en').setupLinkMainland), findsOneWidget);
      expect(find.text(_l('en').setupLinkInvalid), findsNothing);
      expectNothingSaved(settings);
    });

    testWidgets('while its question is open the edition comes on: the answer '
        'saves nothing', (tester) async {
      final settings = qwen();
      await _launch(tester, services(settings));
      links.add(link);
      await tester.pumpAndSettle();
      expect(question, findsOneWidget);
      debugMainlandEditionOverride = true;
      await tester.tap(question);
      await tester.pumpAndSettle();
      expect(find.text(_l('en').setupLinkMainland), findsOneWidget);
      expect(find.text(_l('en').setupLinkDone), findsNothing);
      expectNothingSaved(settings);
    });

    testWidgets('while it waits for another question the edition comes on: '
        'it does not ask', (tester) async {
      final settings = _olderGrant();
      await _launch(tester, services(settings));
      final update = find.byKey(const Key('aiConsentUpdateDialog'));
      expect(update, findsOneWidget);
      links.add(link);
      await tester.pumpAndSettle();
      debugMainlandEditionOverride = true;
      expect(find.byType(SnackBar), findsNothing,
          reason: 'it waits for the open question');
      await tester.tap(find.byKey(const Key('aiConsentUpdateNotNow')));
      await tester.pumpAndSettle();
      expect(question, findsNothing);
      expect(find.text(_l('en').setupLinkMainland), findsOneWidget);
      expectNothingSaved(settings);
    });
  });
}

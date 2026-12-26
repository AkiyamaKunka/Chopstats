// The Your own server page's address field. It saved only on Done or on a
// tap outside it — and Flutter does not count a tap into another text field
// (the upload key, right under it) as outside. So the natural order (type
// the address, tap the upload key, type it, Done) lost the address: Test
// This Provider said "No server address is set", and Connect Claude (U3)
// asked for an address the field still showed. Found on the run-7
// decisions simulator walk.
//
// The run-7 fix saved the address on every keystroke instead, and the
// analyzer, the Garmin fetch and the lookups all read the saved address at
// each request: an automatic photo sent while the user retyped the address
// went, with the upload key, to whatever host the half-typed text named
// (review 171, C10). The address is saved now when the edit is over — Done,
// focus moving to another field (or a sheet or dialog), leaving the page,
// or an action about to use it (Connect Claude, a plan pick) — and never
// when a pointer goes down outside while the field keeps its focus (a
// scroll, a tap beside it), nor as typed.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart' show aiSendGateFor;
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/settings/subscription_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;
import 'fakes.dart';

void main() {
  testWidgets('the address is kept when the next tap is the upload key',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(keys: {'server': ''})..provider = 'server';
    var starts = 0;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SubscriptionProviderPage(
        settings: settings,
        startClaudeAuth: () async {
          starts++;
          return (url: null, error: 'stop here');
        },
        completeClaudeAuth: (_) async => null,
      ),
    ));
    await tester.pumpAndSettle();

    final address = find.byKey(const Key('serverUrlField'));
    final key = find.byKey(const Key('serverUploadKeyField'));
    await tester.tap(address);
    await tester.enterText(address, 'https://10.0.0.7');
    await tester.tap(key);
    await tester.enterText(key, 'up');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(settings.serverBaseUrl, 'https://10.0.0.7');
    expect(settings.apiKey, 'up');

    // So Connect Claude asks the server instead of for the address.
    await tester.tap(find.byKey(const Key('connectClaudeButton')));
    await tester.pumpAndSettle();
    expect(starts, 1);
    expect(find.text('Enter your server address and upload key above first.'),
        findsNothing);
  });

  // A screen reader (VoiceOver, TalkBack, Switch Control) activates a row
  // with a semantics tap: no pointer, so no tap outside, and the address
  // field keeps its focus. Connect Claude then read the saved address, not
  // the one the field showed: it asked for an address the field held (the
  // U3 bug run 7 fixed) or went to the old server (review 171). A finger's
  // tap must keep working too, now that a pointer going down outside the
  // field saves nothing.
  for (final reader in const [false, true]) {
    final by = reader ? 'a screen reader' : 'a tap';
    Future<void> activate(
        WidgetTester tester, String key, Pattern label) async {
      if (reader) {
        tester.semantics.tap(find.semantics.byLabel(label));
      } else {
        await tester.tap(find.byKey(Key(key)));
      }
    }

    for (final (saved, typed) in const [
      ('', 'https://10.0.0.7'),
      ('https://10.0.0.7', 'https://10.0.0.55'),
    ]) {
      testWidgets('Connect Claude by $by right after "$typed" is typed '
          '(saved: "$saved") uses the typed address', (tester) async {
        tester.view.physicalSize = const Size(800, 2000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final semantics = tester.ensureSemantics();
        final settings = FakeSettings(keys: {'server': 'up'})
          ..provider = 'server'
          ..serverBaseUrl = saved;
        final asked = <String>[]; // the saved address at each start
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SubscriptionProviderPage(
            settings: settings,
            startClaudeAuth: () async {
              asked.add(settings.serverBaseUrl);
              return (url: null, error: 'stop here');
            },
            completeClaudeAuth: (_) async => null,
          ),
        ));
        await tester.pumpAndSettle();

        final address = find.byKey(const Key('serverUrlField'));
        await tester.tap(address);
        await tester.enterText(address, typed);
        await tester.pump();
        expect(settings.serverBaseUrl, saved, reason: 'not committed yet');
        await activate(
            tester, 'connectClaudeButton', RegExp('^Connect Claude'));
        await tester.pumpAndSettle();
        expect(asked, [typed]);
        expect(
            find.text(
                'Enter your server address and upload key above first.'),
            findsNothing);
        semantics.dispose();
      });
    }

    // The same for a plan picked while Watch Camera Roll is on: its
    // question names the host the photos would go to, and it named the
    // saved one while the field showed the new one (saved a moment later,
    // when the dialog took the focus).
    testWidgets('a plan picked by $by right after typing names the typed '
        'host in its question', (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final semantics = tester.ensureSemantics();
      final settings =
          FakeSettings(keys: {'server': 'up'}, watcherEnabled: true)
            ..provider = 'server'
            ..serverBaseUrl = 'https://10.0.0.7'
            ..aiConsent = {'server:claude'};
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SubscriptionProviderPage(settings: settings),
      ));
      await tester.pumpAndSettle();

      final address = find.byKey(const Key('serverUrlField'));
      await tester.tap(address);
      await tester.enterText(address, 'https://10.0.0.55');
      await tester.pump();
      await activate(tester, 'planChoice-glm', RegExp('^GLM'));
      await tester.pumpAndSettle();
      final dialog = find.byKey(const Key('aiConsentDialog'));
      expect(dialog, findsOneWidget);
      expect(
          find.descendant(
              of: dialog, matching: find.textContaining('10.0.0.55')),
          findsOneWidget);
      expect(
          find.descendant(
              of: dialog, matching: find.textContaining('10.0.0.7')),
          findsNothing);
      await tester.tap(find.byKey(const Key('aiConsentNotNow')));
      await tester.pumpAndSettle();
      expect(settings.serverBackend, 'claude');
      expect(settings.serverBaseUrl, 'https://10.0.0.55');
      semantics.dispose();
    });
  }

  testWidgets('a space around the address is trimmed when it is saved',
      (tester) async {
    final settings = FakeSettings(keys: {'server': 'up'})..provider = 'server';
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SubscriptionProviderPage(settings: settings),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('serverUrlField')), ' https://10.0.0.7 ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.serverBaseUrl, 'https://10.0.0.7');
    expect(find.text(' https://10.0.0.7 '), findsOneWidget,
        reason: 'the field keeps what was typed; only the saved value is trimmed');
  });

  testWidgets('typing saves nothing; Done saves the address once',
      (tester) async {
    final settings = FakeSettings(keys: {'server': 'up'})
      ..provider = 'server'
      ..serverBaseUrl = 'https://10.0.0.7';
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SubscriptionProviderPage(settings: settings),
    ));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('serverUrlField'));
    final before = settings.updateCalls;
    // The last octet edited in place: 7 deleted, then 5 and 5 typed.
    for (final typed in ['https://10.0.0.', 'https://10.0.0.5']) {
      await tester.enterText(field, typed);
      await tester.pump();
      expect(settings.serverBaseUrl, 'https://10.0.0.7',
          reason: 'half-typed "$typed" must not become the address');
    }
    await tester.enterText(field, 'https://10.0.0.55');
    await tester.pump();
    expect(settings.serverBaseUrl, 'https://10.0.0.7');
    expect(settings.updateCalls, before, reason: 'no keystroke saves');

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(settings.serverBaseUrl, 'https://10.0.0.55');
    expect(settings.updateCalls, before + 1,
        reason: 'Done saves once, and losing focus with it saves nothing more');
  });

  // A pointer going down outside the field is not the end of the edit: on
  // a phone the field keeps its focus and the keyboard stays up. A scroll
  // of the page or a tap just beside the field, mid-edit, saved the
  // half-typed address while the user went on typing (review 171).
  testWidgets('a scroll or a tap beside the field mid-edit saves nothing; '
      'the edit goes on', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final settings = FakeSettings(keys: {'server': 'up'})
      ..provider = 'server'
      ..serverBaseUrl = 'https://10.0.0.7';
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SubscriptionProviderPage(settings: settings),
    ));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('serverUrlField'));
    final before = settings.updateCalls;
    await tester.tap(field);
    await tester.enterText(field, 'https://10.0.0.5');
    await tester.pump();

    await scrollAndMissField(tester, field);
    expect(settings.serverBaseUrl, 'https://10.0.0.7');
    expect(settings.updateCalls, before);
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue,
        reason: 'still editing, the keyboard up');

    await tester.enterText(field, 'https://10.0.0.55');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(settings.serverBaseUrl, 'https://10.0.0.55');
    expect(settings.updateCalls, before + 1);
  });

  testWidgets('leaving the page saves an edit not committed yet; a visit '
      'without an edit saves nothing', (tester) async {
    final settings = FakeSettings(keys: {'server': 'up'})
      ..provider = 'server'
      ..serverBaseUrl = 'https://10.0.0.7';
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => SubscriptionProviderPage(settings: settings))),
          child: const Text('open'),
        ),
      ),
    ));
    Future<void> open() async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
    }

    final field = find.byKey(const Key('serverUrlField'));
    final key = find.byKey(const Key('serverUploadKeyField'));

    // A visit: into the address field, on to the upload key, back out.
    await open();
    final before = settings.updateCalls;
    await tester.tap(field);
    await tester.pump();
    await tester.tap(key);
    await tester.pump();
    await back();
    expect(settings.updateCalls, before,
        reason: 'an address nobody edited is not saved again');

    // An edit, then Back with the field still focused.
    await open();
    await tester.enterText(field, 'https://10.0.0.55');
    await tester.pump();
    expect(settings.serverBaseUrl, 'https://10.0.0.7');
    await back();
    expect(settings.serverBaseUrl, 'https://10.0.0.55');
  });

  // The reported case, with the production pieces: the store the app uses,
  // the photo pipeline with its consent gate, and the server analyzer.
  testWidgets('an automatic photo sent while the address is retyped goes to '
      'the saved address, never to a half-typed host', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    late AppSettings app;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      app = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: MemoryKeyStore());
      await app.setProvider(AiProvider.server);
      await app.setServerBaseUrl('https://10.0.0.7');
      await app.setServerApiKey('upload-key');
      await app.setAiConsent('server:claude', granted: true);
    });

    final uploads = <String>[]; // host <- X-API-Key
    final pipeline = PhotoPipeline(
        dao: FakeDao(),
        analyzer: ServerAnalyzer(app,
            normalizer: (b) async => b,
            client: MockClient((req) async {
              uploads.add('${req.url.host} <- ${req.headers['X-API-Key']}');
              return http.Response(
                  jsonEncode({
                    'ok': true,
                    'analysis': {'is_food': false},
                    'analyzed_by': 'claude',
                  }),
                  200);
            })),
        sendGate: aiSendGateFor(app),
        hasher: (b) async => 'h${b.first}',
        thumbnailer: (_) async => null);
    var n = 0;
    Future<void> automaticPhoto() => tester.runAsync(() => pipeline.process(
        IntakePhoto(Uint8List.fromList([++n, n, n]), 'a$n', 'IMG_$n.jpg')));

    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SubscriptionProviderPage(settings: createSettingsStore(app)),
    ));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('serverUrlField'));

    // The server moved to .55: the last octet is edited in place, and an
    // automatic photo goes out after each keystroke.
    for (final typed in ['https://10.0.0.', 'https://10.0.0.5', 'https://10.0.0.55']) {
      await tester.enterText(field, typed);
      await tester.pump();
      await automaticPhoto();
    }
    expect(uploads, List.filled(3, '10.0.0.7 <- upload-key'));
    expect(app.serverBaseUrl, 'https://10.0.0.7');

    // Nor after a scroll or a tap beside the field while it is retyped.
    await tester.enterText(field, 'https://10.0.0.5');
    await tester.pump();
    await scrollAndMissField(tester, field);
    await tester.runAsync(() async {}); // a save, had one started, finishes
    await automaticPhoto();
    expect(uploads, List.filled(4, '10.0.0.7 <- upload-key'));
    expect(app.serverBaseUrl, 'https://10.0.0.7');

    await tester.enterText(field, 'https://10.0.0.55');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {}); // the store's save finishes
    expect(app.serverBaseUrl, 'https://10.0.0.55');
    // The key was saved for .7, and goes nowhere else (review of PR 74):
    // nothing is sent to .55 with it, and the field says so.
    await automaticPhoto();
    expect(uploads, hasLength(4));
    expect(find.text('Saved for 10.0.0.7: not sent to the address above.'),
        findsOneWidget);
    // The same server at its new address: one tap makes the key its own.
    await tester.tap(find.text('Use this key for 10.0.0.55'));
    await tester.runAsync(() async {}); // the store's save finishes
    await tester.pumpAndSettle();
    expect(find.textContaining('Saved for 10.0.0.7'), findsNothing);
    await automaticPhoto();
    expect(uploads.last, '10.0.0.55 <- upload-key');
  });

  // Owner decision 2026-11-13: plain http is refused everywhere. With the
  // https switch on (shipped), an address that does not start with
  // https:// is never saved, and one saved before shows "Needs https://"
  // and a footer saying nothing is sent to it. With it off, http:// is
  // saved and the footer says it travels unencrypted.
  group('an address that is not https://', () {
    setUp(() => debugRequireHttpsServerOverride = true);
    tearDown(() => debugRequireHttpsServerOverride = null);
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));

    Future<(FakeSettings, List<String>)> pumpPage(WidgetTester tester,
        {String saved = '', Locale locale = const Locale('en')}) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final settings = FakeSettings(keys: {'server': 'up'})
        ..provider = 'server'
        ..serverBaseUrl = saved;
      final asked = <String>[];
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SubscriptionProviderPage(
          settings: settings,
          startClaudeAuth: () async {
            asked.add(settings.serverBaseUrl);
            return (url: null, error: 'stop here');
          },
          completeClaudeAuth: (_) async => null,
        ),
      ));
      await tester.pumpAndSettle();
      return (settings, asked);
    }

    Finder footerWith(String text) => find.byWidgetPredicate(
        (w) => w is Text && (w.data ?? '').contains(text));

    testWidgets('the hint is an https:// address', (tester) async {
      await pumpPage(tester);
      final field = tester.widget<TextField>(
          find.byKey(const Key('serverUrlField')));
      expect(field.decoration!.hintText, 'https://your.server');
    });

    for (final typed in ['http://10.0.0.7', 'HTTP://h.example:5000', '10.0.0.7']) {
      testWidgets('switch on: "$typed" is not saved, and the field says '
          'why until the next keystroke', (tester) async {
        final (settings, _) = await pumpPage(tester, saved: 'https://10.0.0.5');
        final field = find.byKey(const Key('serverUrlField'));
        await tester.enterText(field, typed);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(settings.serverBaseUrl, 'https://10.0.0.5',
            reason: 'the saved address is left as it was');
        expect(find.text(en.serverNeedsHttpsField), findsOneWidget);
        await tester.enterText(field, 'https://10.0.0.7');
        await tester.pump();
        expect(find.text(en.serverNeedsHttpsField), findsNothing);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(settings.serverBaseUrl, 'https://10.0.0.7');
        expect(find.text(en.serverNeedsHttpsField), findsNothing);
      });
    }

    testWidgets('switch on: Connect Claude after an http:// edit stops and '
        'says why, calling nothing', (tester) async {
      final (settings, asked) =
          await pumpPage(tester, saved: 'https://10.0.0.5');
      await tester.enterText(
          find.byKey(const Key('serverUrlField')), 'http://10.0.0.7');
      await tester.tap(find.byKey(const Key('connectClaudeButton')));
      await tester.pumpAndSettle();
      expect(asked, isEmpty);
      expect(find.text(en.errServerNeedsHttps), findsOneWidget);
      expect(settings.serverBaseUrl, 'https://10.0.0.5');
    });

    testWidgets('switch on: leaving the page with an http:// edit saves '
        'nothing', (tester) async {
      final (settings, _) = await pumpPage(tester, saved: 'https://10.0.0.5');
      await tester.enterText(
          find.byKey(const Key('serverUrlField')), 'http://10.0.0.7');
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      expect(settings.serverBaseUrl, 'https://10.0.0.5');
    });

    for (final (locale, l) in [(const Locale('en'), en), (const Locale('zh'), zh)]) {
      testWidgets('switch on: an http:// address saved before is shown with '
          '"needs https" and Connect Claude calls nothing '
          '(${locale.languageCode})', (tester) async {
        final (settings, asked) =
            await pumpPage(tester, saved: 'http://10.0.0.7', locale: locale);
        expect(find.text(l.serverNeedsHttpsField), findsOneWidget);
        expect(footerWith(l.serverNeedsHttpsFooter), findsOneWidget);
        expect(footerWith(l.serverFooter), findsOneWidget);
        await tester.tap(find.byKey(const Key('connectClaudeButton')));
        await tester.pumpAndSettle();
        expect(asked, isEmpty);
        expect(find.text(l.errServerNeedsHttps), findsOneWidget);
        expect(settings.serverBaseUrl, 'http://10.0.0.7',
            reason: 'kept, so fixing it is an edit, not a retype');
      });
    }

    testWidgets('switch on: an https:// address has neither line',
        (tester) async {
      await pumpPage(tester, saved: 'https://10.0.0.7');
      expect(find.text(en.serverNeedsHttpsField), findsNothing);
      expect(footerWith(en.serverNeedsHttpsFooter), findsNothing);
      expect(footerWith(en.serverHttpFooter), findsNothing);
    });

    testWidgets('switch off: http:// is saved, and the footer says it '
        'travels unencrypted', (tester) async {
      debugRequireHttpsServerOverride = false;
      final (settings, asked) = await pumpPage(tester);
      await tester.enterText(
          find.byKey(const Key('serverUrlField')), 'http://10.0.0.7');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(settings.serverBaseUrl, 'http://10.0.0.7');
      expect(find.text(en.serverNeedsHttpsField), findsNothing);
      expect(footerWith(en.serverHttpFooter), findsOneWidget);
      await tester.tap(find.byKey(const Key('connectClaudeButton')));
      await tester.pumpAndSettle();
      expect(asked, ['http://10.0.0.7']);
    });
  });

  // The app appends /api/… to the address as typed. '…/api' (the docs'
  // curl URL pasted, less or with its end) asked POST
  // /api/api/analyze_photo, and a query or a fragment sent every photo to
  // the server's root: a 404 burning each (settings-2). One that does not
  // parse ('…:5OOO', a letter O in the port) had every photo refused
  // (settings-6). The field refuses these now, the way it refuses http://;
  // any other path (a path-prefixed proxy) and user:password@ are taken as
  // before (review of the settings lane).
  group('just the server\'s address', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));

    Future<(FakeSettings, List<String>)> pumpPage(WidgetTester tester,
        {String saved = '', Locale locale = const Locale('en')}) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final settings = FakeSettings(keys: {'server': 'up'})
        ..provider = 'server'
        ..serverBaseUrl = saved;
      final asked = <String>[];
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SubscriptionProviderPage(
          settings: settings,
          startClaudeAuth: () async {
            asked.add(settings.serverBaseUrl);
            return (url: null, error: 'stop here');
          },
          completeClaudeAuth: (_) async => null,
        ),
      ));
      await tester.pumpAndSettle();
      return (settings, asked);
    }

    for (final (typed, locale, l) in [
      ('https://10.0.0.7/api', const Locale('en'), en),
      ('https://10.0.0.7/api/auth_check', const Locale('zh'), zh),
      ('https://10.0.0.7/?', const Locale('en'), en),
      ('https://10.0.0.7#top', const Locale('zh'), zh),
      ('https://10.0.0.7/chopstats/api', const Locale('en'), en),
      ('https://10.0.0.7:5OOO', const Locale('zh'), zh),
      // A port no socket can use (hunt r2setup-2).
      ('https://10.0.0.7:65536', const Locale('en'), en),
      ('https://10.0.0.7:99999999999999999999', const Locale('zh'), zh),
      // A host no DNS name or IP holds: a zero-width space from a paste,
      // the Chinese keyboard's full-width colon (hunt r4input2-2). One at
      // either end of the text is dropped instead (below).
      ('https://10.0.\u200b0.7', const Locale('en'), en),
      ('https://10.0.0.7\uff1a8443', const Locale('zh'), zh),
      // Nor a path that holds one: no proxy prefix does (review of hunt
      // r4input2-2).
      ('https://10.0.0.7/\u200bchop', const Locale('zh'), zh),
      ('https://10.0.0.7/chop\u2060/x', const Locale('en'), en),
    ]) {
      testWidgets('"$typed" is not saved, and the field says why until the '
          'next keystroke (${locale.languageCode})', (tester) async {
        final (settings, _) = await pumpPage(tester,
            saved: 'https://10.0.0.5', locale: locale);
        final field = find.byKey(const Key('serverUrlField'));
        await tester.enterText(field, typed);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(settings.serverBaseUrl, 'https://10.0.0.5',
            reason: 'the saved address is left as it was');
        expect(find.text(l.serverAddressInvalidField), findsOneWidget);
        await tester.enterText(field, 'https://10.0.0.7');
        await tester.pump();
        expect(find.text(l.serverAddressInvalidField), findsNothing);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(settings.serverBaseUrl, 'https://10.0.0.7');
      });
    }

    testWidgets('Connect Claude after such an edit stops and says why, '
        'calling nothing; leaving the page saves nothing', (tester) async {
      final (settings, asked) =
          await pumpPage(tester, saved: 'https://10.0.0.5');
      await tester.enterText(
          find.byKey(const Key('serverUrlField')), 'https://10.0.0.7/api');
      await tester.tap(find.byKey(const Key('connectClaudeButton')));
      await tester.pumpAndSettle();
      expect(asked, isEmpty);
      expect(find.text(en.serverAddressInvalidField), findsNWidgets(2),
          reason: 'under the field and in the snackbar');
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      expect(settings.serverBaseUrl, 'https://10.0.0.5');
    });

    testWidgets('a plan pick after such an edit stops and says why',
        (tester) async {
      final (settings, _) = await pumpPage(tester, saved: 'https://10.0.0.5');
      await tester.enterText(
          find.byKey(const Key('serverUrlField')), 'https://10.0.0.7/api');
      await tester.tap(find.byKey(const Key('planChoice-glm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('aiConsentDialog')), findsNothing);
      expect(find.text(en.serverAddressInvalidField), findsNWidgets(2));
      expect(settings.serverBackend, 'claude');
      expect(settings.serverBaseUrl, 'https://10.0.0.5');
    });

    testWidgets('a trailing / is taken, and clearing the field still '
        'saves ""', (tester) async {
      final (settings, _) = await pumpPage(tester, saved: 'https://10.0.0.5');
      final field = find.byKey(const Key('serverUrlField'));
      await tester.enterText(field, 'https://10.0.0.7/');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      // As typed into the fake; AppSettings saves it without the '/'.
      expect(settings.serverBaseUrl, 'https://10.0.0.7/');
      expect(find.text(en.serverAddressInvalidField), findsNothing);
      await tester.enterText(field, '');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(settings.serverBaseUrl, '');
      expect(find.text(en.serverAddressInvalidField), findsNothing);
    });

    // Review of hunt r4input2-2: the invisible character a copy picks up
    // (a zero-width space, a word joiner, a direction mark) at either end
    // of the text. After 'https://10.0.0.7/' it was saved into the path,
    // and every photo went to '/%E2%80%8B/api/analyze_photo', a 404 that
    // failed it for good, while the field showed only the address; in
    // front of 'https://' the field said "Needs https://" under an
    // address that showed https://. Dropped, as spaces are.
    for (final (typed, saved, locale, l) in [
      ('https://10.0.0.7/\u200b', 'https://10.0.0.7/', const Locale('en'), en),
      ('\u200bhttps://10.0.0.7', 'https://10.0.0.7', const Locale('zh'), zh),
      ('https://10.0.0.7\u200b', 'https://10.0.0.7', const Locale('en'), en),
      (
        '\u2060https://10.0.0.7/chop\u200e ',
        'https://10.0.0.7/chop',
        const Locale('zh'),
        zh
      ),
    ]) {
      testWidgets('"$typed" is saved without its invisible ends, with no '
          'line (${locale.languageCode})', (tester) async {
        final (settings, asked) = await pumpPage(tester,
            saved: 'https://10.0.0.5', locale: locale);
        await tester.enterText(
            find.byKey(const Key('serverUrlField')), typed);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(settings.serverBaseUrl, saved);
        expect(find.text(l.serverAddressInvalidField), findsNothing);
        expect(find.text(l.serverNeedsHttpsField), findsNothing);
        await tester.tap(find.byKey(const Key('connectClaudeButton')));
        await tester.pumpAndSettle();
        expect(asked, [saved]);
      });
    }

    testWidgets('leaving the page with such an edit saves it without its '
        'invisible ends', (tester) async {
      final (settings, _) = await pumpPage(tester, saved: 'https://10.0.0.5');
      await tester.enterText(find.byKey(const Key('serverUrlField')),
          '\u200bhttps://10.0.0.7/\u200b');
      await tester.pump();
      expect(settings.serverBaseUrl, 'https://10.0.0.5');
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      expect(settings.serverBaseUrl, 'https://10.0.0.7/');
    });

    for (final (locale, l) in [
      (const Locale('en'), en),
      (const Locale('zh'), zh),
    ]) {
      testWidgets('one with a query saved before is shown with the line, and '
          'Connect Claude calls nothing (${locale.languageCode})',
          (tester) async {
        final (settings, asked) = await pumpPage(tester,
            saved: 'https://10.0.0.7/?', locale: locale);
        expect(find.text(l.serverAddressInvalidField), findsOneWidget);
        await tester.tap(find.byKey(const Key('connectClaudeButton')));
        await tester.pumpAndSettle();
        expect(asked, isEmpty);
        expect(find.text(l.errBadServerAddress), findsOneWidget);
        expect(settings.serverBaseUrl, 'https://10.0.0.7/?',
            reason: 'kept, so fixing it is an edit, not a retype');
      });
    }

    testWidgets('one with a path saved before is left alone: no line, and '
        'Connect Claude goes to it as before', (tester) async {
      final (settings, asked) =
          await pumpPage(tester, saved: 'https://10.0.0.7/chopstats');
      expect(find.text(en.serverAddressInvalidField), findsNothing);
      await tester.tap(find.byKey(const Key('connectClaudeButton')));
      await tester.pumpAndSettle();
      expect(asked, ['https://10.0.0.7/chopstats']);
      expect(settings.serverBaseUrl, 'https://10.0.0.7/chopstats');
    });

    // Both worked before the field refused more than the https rule: a
    // server behind a path-prefixed proxy (Caddy's handle_path), and basic
    // auth in the address. Refusing them is the owner's call.
    for (final typed in [
      'https://10.0.0.7/chopstats',
      'https://u:p@10.0.0.7',
    ]) {
      testWidgets('"$typed" is saved as before, with no line',
          (tester) async {
        final (settings, _) =
            await pumpPage(tester, saved: 'https://10.0.0.5');
        final field = find.byKey(const Key('serverUrlField'));
        await tester.enterText(field, typed);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(settings.serverBaseUrl, typed);
        expect(find.text(en.serverAddressInvalidField), findsNothing);
      });
    }

    // An older app saved '…/api': still sent to as typed (a 404 for every
    // photo, said as the address), and the field's line under it now says
    // what to take off, in the app's language.
    for (final (locale, l) in [
      (const Locale('en'), en),
      (const Locale('zh'), zh),
    ]) {
      testWidgets('one with /api saved before is shown with the line '
          '(${locale.languageCode})', (tester) async {
        final (settings, asked) = await pumpPage(tester,
            saved: 'https://10.0.0.7/api', locale: locale);
        expect(find.text(l.serverAddressInvalidField), findsOneWidget);
        await tester.tap(find.byKey(const Key('connectClaudeButton')));
        await tester.pumpAndSettle();
        expect(asked, ['https://10.0.0.7/api'],
            reason: 'still sent to, as before');
        expect(settings.serverBaseUrl, 'https://10.0.0.7/api');
      });
    }
  });

  // Leaving the page saves an address typed last, but never one the field
  // refuses: with Back right after it, that one was dropped without a word.
  group('Back right after an address the field refuses', () {
    final page = find.byType(SubscriptionProviderPage);
    final field = find.byKey(const Key('serverUrlField'));

    Future<FakeSettings> open(WidgetTester tester,
        {Locale locale = const Locale('en'),
        TargetPlatform platform = TargetPlatform.android}) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final settings = FakeSettings(keys: {'server': 'up'})
        ..provider = 'server'
        ..serverBaseUrl = 'https://10.0.0.5';
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        theme: ThemeData(platform: platform),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('home')),
      ));
      unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(
          MaterialPageRoute<void>(
              builder: (_) => SubscriptionProviderPage(settings: settings))));
      await tester.pumpAndSettle();
      return settings;
    }

    final tapBack = ('the Back button', TargetPlatform.android,
        (WidgetTester tester) => tester.tap(find.byType(BackButton)));
    for (final (typed, lang, (way, platform, back)) in [
      ('http://192.168.1.20:5000', 'en', tapBack),
      ('calories.example.com', 'zh', tapBack),
      ('https://10.0.0.7/api', 'zh', tapBack),
      (
        'calories.example.com',
        'en',
        (
          "Android's Back",
          TargetPlatform.android,
          (WidgetTester tester) async {
            await tester.binding.handlePopRoute();
          }
        )
      ),
      (
        'calories.example.com',
        'en',
        (
          "a screen reader's Back",
          TargetPlatform.iOS,
          (WidgetTester tester) async =>
              tester.semantics.tap(find.semantics.byLabel('Back'))
        )
      ),
      // It is off while a page holds its pop, and the page hears of no pop.
      (
        'https://10.0.0.7/api',
        'en',
        (
          "the iPhone's edge swipe",
          TargetPlatform.iOS,
          (WidgetTester tester) =>
              tester.dragFrom(const Offset(4, 400), const Offset(380, 0))
        )
      ),
    ]) {
      testWidgets('"$typed", $way: the page stays once and says why, with '
          'what was typed; the next one leaves without it ($lang)',
          (tester) async {
        final semantics = tester.ensureSemantics();
        final l = lookupAppLocalizations(Locale(lang));
        final settings =
            await open(tester, locale: Locale(lang), platform: platform);
        await tester.enterText(field, typed);
        await tester.pump();
        await back(tester);
        await tester.pumpAndSettle();
        expect(page, findsOneWidget);
        // Under the field, and in full in the snackbar, which a screen
        // reader reads out.
        if (typed.startsWith('https://')) {
          expect(find.text(l.serverAddressInvalidField), findsNWidgets(2));
        } else {
          expect(find.text(l.serverNeedsHttpsField), findsOneWidget);
          expect(find.text(l.errServerNeedsHttps), findsOneWidget);
        }
        expect(tester.widget<TextField>(field).controller!.text, typed);

        await back(tester);
        await tester.pumpAndSettle();
        expect(page, findsNothing);
        expect(settings.serverBaseUrl, 'https://10.0.0.5');
        semantics.dispose();
      });
    }

    testWidgets('put right after that, the address is saved by the next Back',
        (tester) async {
      final settings = await open(tester);
      await tester.enterText(field, 'calories.example.com');
      await tester.pump();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'https://calories.example.com');
      await tester.pump();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      expect(settings.serverBaseUrl, 'https://calories.example.com');
    });

    testWidgets('one the field has already said it about: Back leaves at once',
        (tester) async {
      final settings = await open(tester);
      await tester.enterText(field, 'calories.example.com');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Needs https://'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      expect(settings.serverBaseUrl, 'https://10.0.0.5');
    });
  });

  // "Signed in" stayed for a server that was never asked.
  testWidgets('the sign-in row follows the server: a new address and a new '
      'key are asked about, and an older answer is dropped', (tester) async {
    final settings = FakeSettings(keys: {'server': 'k1'})
      ..provider = 'server'
      ..serverBackend = 'claude'
      ..serverBaseUrl = 'https://a.example.test';
    final asked = <String>[];
    Completer<String?>? hold;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SubscriptionProviderPage(
        settings: settings,
        serverLoginState: () async {
          asked.add('${settings.serverBaseUrl} ${settings.serverKeyForAddress}');
          if (hold case final h?) return h.future;
          return 'token';
        },
      ),
    ));
    await tester.pumpAndSettle();
    final l = AppLocalizationsEn();
    expect(find.text(l.serverLoginOk), findsOneWidget);
    expect(asked, hasLength(1));

    hold = Completer();
    await tester.enterText(
        find.byKey(const Key('serverUrlField')), 'https://b.example.test');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.text(l.serverLoginOk), findsNothing,
        reason: 'that was the other server');
    final slow = hold;
    hold = null;

    await tester.enterText(
        find.byKey(const Key('serverUploadKeyField')), 'k');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(
        find.byKey(const Key('serverUploadKeyField')), 'k2');
    await tester.pump(const Duration(milliseconds: 500));
    final typing = asked.length;
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(asked.length, typing + 1, reason: 'once, when the key rests');
    expect(asked.last, 'https://b.example.test k2');
    expect(find.text(l.serverLoginOk), findsOneWidget);
    slow.complete('none');
    await tester.pumpAndSettle();
    expect(find.text(l.serverLoginMissing), findsNothing);
  });
}

/// Two pointers going down outside the focused address [field], neither of
/// them a commit: a scroll that starts on the plan list's footer, then a
/// tap that just misses the field (in its cell, above it).
Future<void> scrollAndMissField(WidgetTester tester, Finder field) async {
  final l = lookupAppLocalizations(const Locale('en'));
  await tester.dragFrom(
      tester.getCenter(find.text(l.planFooter)), const Offset(0, -40));
  await tester.pumpAndSettle();
  final rect = tester.getRect(field);
  await tester.tapAt(Offset(rect.left + 8, rect.top - 6));
  await tester.pumpAndSettle();
}

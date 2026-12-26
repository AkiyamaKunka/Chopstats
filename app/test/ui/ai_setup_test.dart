/// Setting up the AI from where it is missed (ui/ai_setup.dart).
///
/// A picked photo that could not be analyzed because no AI service is set
/// up used to end there: "add one in Settings", with no way to it, and the
/// photo to be found and picked again afterwards. The dialog now opens the
/// page where the missing part goes, and on the way back the same photo is
/// analyzed, after the same AI question as always.
library;

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Tristate;

import 'package:calorie_tracker/core/app_channel.dart';
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/analyzer/api_key_chars.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart';
import 'package:calorie_tracker/services/photo/system_photo_picker.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/ai_setup.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/background_glue.dart' show aiSendGateFor;
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/restaurant_assist_controls.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart';
import 'package:calorie_tracker/ui/screens/settings/subscription_page.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:calorie_tracker/ui/widgets/meal_result_sheet.dart';
import 'package:calorie_tracker/ui/widgets/states.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;
import '../support/app_theme_harness.dart';
import 'add_flow_system_picker_test.dart' show FakeSystemPicker;
import 'fakes.dart';

const _en = Locale('en');
const _zh = Locale('zh');

AppLocalizations _l(Locale locale) => lookupAppLocalizations(locale);

/// What the analyzers answer with, before anything is sent, while the key
/// (or the own server's address or key) is missing.
const _noKey = 'No Gemini API key — add one in Settings.';
const _noServer =
    'No server address or upload key is set — add them in Settings.';

/// A failure whose kind is what the app makes of [message].
PhotoOutcome _failed(String message, {bool retryable = true}) =>
    PhotoOutcome(PhotoOutcomeKind.failed, message,
        retryable: retryable,
        errorKind: classifyAnalysisError(message),
        detail: message);

final _rejected = _failed('The provider rejected the API key. Check Settings.',
    retryable: false);

/// A phone with no AI service set up and nobody allowed yet.
FakeSettings _fresh({String provider = 'gemini'}) => FakeSettings(apiKey: '')
  ..provider = provider
  ..aiConsent = {};

/// Two photos to pick. A photo is answered as the analyzers would answer it
/// with nothing set up, and else with [verdict].
class _World {
  _World(this.settings,
      {this.verdict, RestaurantAssistControls? restaurantAssist}) {
    picker.photos = [
      for (var i = 0; i < 2; i++)
        IntakePhoto(Uint8List.fromList(List.filled(16, 3 + i)), 'a$i',
            'a$i.jpg', capturedAt: DateTime.now()),
    ];
    services = makeServices(
        settings: settings,
        dao: dao,
        picker: picker,
        restaurantAssist: restaurantAssist,
        processPhoto: (photo) async {
          processed.add(photo);
          if (settings.provider == 'server') {
            if (settings.apiKey.isEmpty || settings.serverBaseUrl.isEmpty) {
              return _failed(_noServer);
            }
          } else if (settings.apiKey.isEmpty) {
            return _failed(_noKey);
          }
          return verdict?.call() ?? _saved();
        });
  }

  final FakeSettings settings;

  /// What the AI service that is set up says.
  final PhotoOutcome Function()? verdict;
  final dao = FakeDao();
  final picker = FakePicker();
  final processed = <IntakePhoto>[];
  late final UiServices services;

  PhotoOutcome _saved() {
    final meal = foodMeal(
        id: 7,
        date: isoDate(DateTime.now()),
        items: [foodItem('Ramen', 600)]);
    dao.seed(meal);
    return PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged',
        mealId: 7, mealDate: meal.date, mealName: 'Ramen', kcal: '600');
  }
}

NavigatorState _nav(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

/// The photo screen over a screen that says 'home'. [systemPicker]: as on
/// Android without access to all photos.
Future<void> _open(WidgetTester tester, UiServices services,
    {Locale locale = _en,
    Size size = const Size(390, 844),
    double scale = 1,
    SystemPhotoPicker? systemPicker}) async {
  await pumpApp(tester, const Scaffold(body: Center(child: Text('home'))),
      locale: locale,
      size: size,
      scale: scale,
      padding: const EdgeInsets.only(top: 20));
  unawaited(_nav(tester).push(MaterialPageRoute<void>(
      builder: (_) =>
          AddPhotoScreen(services: services, systemPicker: systemPicker))));
  await tester.pumpAndSettle();
}

/// [_open], then the first photo is tapped.
Future<void> _pick(WidgetTester tester, UiServices services,
    {Locale locale = _en,
    Size size = const Size(390, 844),
    double scale = 1}) async {
  await _open(tester, services, locale: locale, size: size, scale: scale);
  await tester.tap(find.byKey(const Key('recentPhoto0')));
  await tester.pumpAndSettle();
}

final _setUp = find.byKey(const Key('setUpAiButton'));
final _manually = find.byKey(const Key('logManuallyButton'));
final _barFix = find.byKey(const Key('pickedPhotosFix'));
final _barRetry = find.byKey(const Key('pickedPhotosRetry'));
String? _barText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('pickedPhotosText'))).data;
final _question = find.byKey(const Key('aiConsentDialog'));

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await tester.pumpAndSettle();
}

/// The app on Today, on a phone where a meal was logged before: with no AI
/// service set up, one with none opens on Settings.
Future<void> _today(WidgetTester tester, FakeSettings settings,
    {Locale locale = _en,
    List<Meal> meals = const [],
    Size size = const Size(390, 844),
    double scale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final stored = FakeDao();
  meals.forEach(stored.seed);
  settings
    ..mealLogged = true
    ..appLanguage = locale.languageCode;
  await tester.pumpWidget(CalorieTrackerApp(
      services: makeServices(settings: settings, dao: stored)));
  await tester.pumpAndSettle();
  expect(find.byType(TodayScreen), findsOneWidget);
}

/// What Today says under "No meals logged yet today", whether or not a page
/// lies over it.
String? _hint(WidgetTester tester) => tester
    .widget<EmptyState>(
        find.byKey(const Key('todayEmpty'), skipOffstage: false))
    .message;

/// Every text of [row] that ran out of room. None where the iPhone's own
/// fonts are missing: whether a text fits depends on its glyphs.
List<String> _cut(WidgetTester tester, String row) => [
      if (haveIphoneFonts)
        for (final p in tester.renderObjectList<RenderParagraph>(
            find.descendant(
                of: find.byKey(Key(row)), matching: find.byType(RichText))))
          if (p.didExceedMaxLines) p.text.toPlainText(),
    ];

/// Back, as the page's own button does it.
Future<void> _back(WidgetTester tester) =>
    _tap(tester, find.byType(BackButton));

void main() {
  setUpAll(loadIphoneFonts);

  group('a picked photo with no AI service set up', () {
    testWidgets('Set up AI opens the API Key page; with a key there, Back '
        'asks the usual question, and Allow analyzes the same photo',
        (tester) async {
      final w = _World(_fresh());
      await _pick(tester, w.services);
      expect(w.processed, hasLength(1));

      await _tap(tester, _setUp);
      expect(find.byType(ApiKeyProviderPage), findsOneWidget);
      await tester.enterText(find.byKey(const Key('apiKeyField')), 'my-key');
      expect(w.processed, hasLength(1), reason: 'nothing goes by itself');
      await _back(tester);

      expect(_question, findsOneWidget);
      expect(w.processed, hasLength(1), reason: 'not before the answer');
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));

      expect(w.settings.aiConsentWrites, [('gemini', true)]);
      expect(w.processed, hasLength(2));
      expect(w.processed.last.bytes, same(w.processed.first.bytes));
      expect(w.processed.last.assetId, 'a0');
      expect(w.processed.last.deliberate, isTrue);
      expect(w.picker.loadedOriginals, ['a0'],
          reason: 'the photo was not read, or picked, again');
      expect(find.byType(MealResultSheet), findsOneWidget);
    });

    testWidgets('Paste and Done do the same: the photo goes on',
        (tester) async {
      const key = 'AIza' 'SyD-EXAMPLE0123456789abcdefghijklmn';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => call.method == 'Clipboard.getData'
              ? <String, Object?>{'text': key}
              : null);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      final w = _World(_fresh());
      await _pick(tester, w.services);
      await _tap(tester, _setUp);
      await _tap(tester, find.byKey(const Key('apiKeyPaste')));
      expect(w.settings.apiKey, key);
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect(w.processed, hasLength(1), reason: 'nothing goes by itself');
      await _tap(tester, find.byKey(const Key('apiKeyDone')));
      expect(find.byType(ApiKeyProviderPage), findsNothing);
      expect(_question, findsNothing, reason: 'it was answered there');
      expect(w.processed, hasLength(2));
      expect(w.processed.last.assetId, 'a0');
      expect(find.byType(MealResultSheet), findsOneWidget);
    });

    testWidgets('Not now sends nothing and says so', (tester) async {
      final w = _World(_fresh());
      await _pick(tester, w.services);
      await _tap(tester, _setUp);
      await tester.enterText(find.byKey(const Key('apiKeyField')), 'my-key');
      await _back(tester);
      await _tap(tester, find.byKey(const Key('aiConsentNotNow')));

      expect(find.text(_l(_en).aiConsentDeclined), findsOneWidget);
      expect(w.processed, hasLength(1));
      expect(w.settings.aiConsent, isEmpty);

      // The key is there now: the bar no longer asks for one.
      expect(_barText(tester), _l(_en).pickedNotSentYet);
      expect(_barFix, findsNothing);
      // Nor does the photo itself; both ask the question again.
      await _tap(tester, find.byKey(const Key('recentPhoto0')));
      expect(_setUp, findsNothing);
      expect(_question, findsOneWidget);
      await _tap(tester, find.byKey(const Key('aiConsentNotNow')));
      await _tap(tester, _barRetry);
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect(w.processed, hasLength(2));
      expect(find.byType(MealResultSheet), findsOneWidget);
    });

    for (final locale in [_en, _zh]) {
      testWidgets('it says what setting up does, not where a key goes, and '
          'the bar has the same button (${locale.languageCode})',
          (tester) async {
        final l = _l(locale);
        final w = _World(_fresh());
        await _pick(tester, w.services, locale: locale);
        expect(find.text('${l.pickedNoAiYet}\n\n'
            '${l.outcomeLogManuallyFailedHint}'), findsOneWidget);
        await _tap(tester, find.text(l.okButton));
        expect(_barText(tester), l.pickedNoAiYet);
        expect(_barRetry, findsNothing);
        expect(find.descendant(of: _barFix, matching: find.text(l.setUpAi)),
            findsOneWidget);
        await _tap(tester, _barFix);
        expect(find.byType(ApiKeyProviderPage), findsOneWidget);
        await tester.enterText(find.byKey(const Key('apiKeyField')), 'my-key');
        await _back(tester);
        expect(_question, findsOneWidget);
        await _tap(tester, find.byKey(const Key('aiConsentAllow')));
        expect(w.processed, hasLength(2));
        expect(find.byType(MealResultSheet), findsOneWidget);
      });
    }

    testWidgets('Back with nothing added: the same dialog, and the photo can '
        'still be logged by hand', (tester) async {
      final w = _World(_fresh());
      await _pick(tester, w.services);
      await _tap(tester, _setUp);
      await _back(tester);

      expect(_question, findsNothing, reason: 'there is nobody to send to');
      expect(find.text(_l(_en).outcomeNotSetUp), findsOneWidget);
      expect(_setUp, findsOneWidget);
      await _tap(tester, _manually);
      final editor =
          tester.widget<MealEditorScreen>(find.byType(MealEditorScreen));
      expect(editor.fromPhoto?.bytes, same(w.processed.first.bytes));
    });

    testWidgets('the own server chosen: its page, where the address and the '
        'key go', (tester) async {
      final w = _World(_fresh(provider: 'server'));
      await _pick(tester, w.services);
      expect(find.text(_l(_en).outcomeNotSetUp), findsOneWidget);
      await _tap(tester, _setUp);
      expect(find.byType(SubscriptionProviderPage), findsOneWidget);
      await _back(tester);
      expect(find.text(_l(_en).outcomeNotSetUp), findsOneWidget);
    });

    // Without it, a server that is not signed in to Claude could not be
    // set up to the end from here.
    testWidgets('the own server\'s page has its Claude sign-in, as from '
        'Settings', (tester) async {
      final base = _World(_fresh(provider: 'server')).services;
      await _pick(
          tester,
          UiServices(
              dao: base.dao,
              analyzer: base.analyzer,
              executor: base.executor,
              settings: base.settings,
              picker: base.picker,
              requestPhotoPermission: base.requestPhotoPermission,
              processPhoto: base.processPhoto,
              startClaudeAuth: () async => (url: null, error: 'not asked for'),
              completeClaudeAuth: (_) async => null,
              serverLoginState: () async => 'none'));
      await _tap(tester, _setUp);
      final l = _l(_en);
      expect(find.text(l.serverLoginMissing), findsOneWidget);
      final connect = find.byKey(const Key('connectClaudeButton'));
      await tester.ensureVisible(connect);
      await tester.pumpAndSettle();
      await _tap(tester, connect);
      expect(find.text(l.connectNeedsServer), findsOneWidget);
    });

    testWidgets('a photo from Android\'s own picker goes again as well, and '
        'the picker does not open a second time', (tester) async {
      final w = _World(_fresh());
      final system = FakeSystemPicker(replies: [
        SystemPick(SystemPickStatus.ok, photos: [
          IntakePhoto(Uint8List.fromList([1, 2, 3]), '', 'picked.jpg',
              deliberate: true)
        ])
      ]);
      await _open(tester, w.services, systemPicker: system);
      await _tap(tester, _setUp);
      await tester.enterText(find.byKey(const Key('apiKeyField')), 'my-key');
      await _back(tester);
      expect(w.processed, hasLength(1));
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect([for (final p in w.processed) p.bytes], [
        [1, 2, 3],
        [1, 2, 3]
      ]);
      expect(system.picks, hasLength(1));
      expect(find.byType(MealResultSheet), findsOneWidget);
    });

    testWidgets('a photo tapped while the page slides away is not taken: one '
        'photo at a time', (tester) async {
      final w = _World(_fresh());
      await _pick(tester, w.services);
      await _tap(tester, _setUp);
      await tester.enterText(find.byKey(const Key('apiKeyField')), 'my-key');
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const Key('recentPhoto1')),
          warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(_question, findsOneWidget);
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect(_question, findsNothing);
      expect([for (final p in w.processed) p.assetId], ['a0', 'a0']);
    });

    testWidgets('left meanwhile: nothing is asked and nothing is sent',
        (tester) async {
      final w = _World(_fresh());
      await _pick(tester, w.services);
      await _tap(tester, _setUp);
      await tester.enterText(find.byKey(const Key('apiKeyField')), 'my-key');
      // Both screens closed at once, as for a tap on a meal's notification.
      _nav(tester).popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();

      expect(find.text('home'), findsOneWidget);
      expect(_question, findsNothing);
      expect(w.processed, hasLength(1));
    });

    for (final locale in [_en, _zh]) {
      testWidgets('the buttons (${locale.languageCode}): Set up AI is the main '
          'one, Log manually stays', (tester) async {
        await _pick(tester, _World(_fresh()).services, locale: locale);
        final l = _l(locale);
        expect(tester.widget(_setUp), isA<FilledButton>());
        expect(find.descendant(of: _setUp, matching: find.text(l.setUpAi)),
            findsOneWidget);
        expect(tester.widget(_manually), isA<TextButton>());
        expect(find.text(l.okButton), findsOneWidget);
        expect(find.byKey(const Key('retryAnalysisButton')), findsNothing);
      });

      // How many lines the stacked buttons take depends on the glyphs.
      testWidgets('at the largest text on a 320 pt phone '
          '(${locale.languageCode}) every button is in reach', (tester) async {
        await _pick(tester, _World(_fresh()).services,
            locale: locale, size: const Size(320, 568), scale: 53 / 17);
        expect(tester.takeException(), isNull);
        final ok = find.text(_l(locale).okButton);
        for (final button in [_setUp, _manually, ok]) {
          expect(button.hitTestable(), findsOneWidget);
        }
      }, skip: !haveIphoneFonts);
    }
  });

  group('an AI service that is set up but refused', () {
    testWidgets('a rejected key: Fix opens the key, and the photo goes again',
        (tester) async {
      const key = 'half-a-key';
      final settings = FakeSettings(apiKey: key);
      final w = _World(settings,
          verdict: () => settings.apiKey == key ? _rejected : _outcomeNotFood);
      await _pick(tester, w.services);
      expect(find.text(_l(_en).outcomeFailed), findsOneWidget);
      expect(find.descendant(of: _setUp, matching: find.text('Fix')),
          findsOneWidget);
      expect(tester.widget(_manually), isA<TextButton>());

      await _tap(tester, _setUp);
      expect(find.byType(ApiKeyProviderPage), findsOneWidget);
      await tester.enterText(
          find.byKey(const Key('apiKeyField')), 'the-whole-key');
      await _back(tester);
      expect(w.processed, hasLength(2), reason: 'allowed already: no question');
      expect(find.text(_l(_en).outcomeSkipped), findsOneWidget);
      expect(_setUp, findsNothing);
    });

    // The line of a key with a character no request can carry. It is a
    // rejected key by its words; whatever kind the app gives it, the fix is
    // the same.
    test('a key that cannot be sent is still the key', () {
      expect(isApiKeyUnsendableMessage(_unsendable.message), isTrue);
    });

    for (final (what, outcome) in [
      ('a key that cannot be sent', _unsendable),
      (
        'a key that cannot be sent, under a kind of its own',
        PhotoOutcome(PhotoOutcomeKind.failed, _unsendable.message,
            errorKind: AnalysisErrorKind.unknown)
      ),
    ]) {
      testWidgets('$what: Fix', (tester) async {
        final w = _World(FakeSettings(), verdict: () => outcome);
        await _pick(tester, w.services, locale: _zh);
        expect(find.descendant(of: _setUp, matching: find.text('去修复')),
            findsOneWidget);
      });
    }

    const modelMissing = 'OpenAI model "gpt-0" not found — check the '
        'model name in Settings.';
    PhotoOutcome refused(AnalysisErrorKind kind, {bool retryable = false}) =>
        PhotoOutcome(PhotoOutcomeKind.failed, 'refused',
            retryable: retryable, errorKind: kind);

    for (final (outcome, retry) in [
      (refused(AnalysisErrorKind.billing, retryable: true), true),
      (refused(AnalysisErrorKind.regionBlocked, retryable: true), true),
      (refused(AnalysisErrorKind.serverNotReady, retryable: true), true),
      (refused(AnalysisErrorKind.accountBlocked), false),
      (_failed(modelMissing, retryable: false), false),
      (refused(AnalysisErrorKind.modelRefused), false),
    ]) {
      testWidgets('${outcome.errorKind.name}: Fix opens AI Provider, from the '
          'dialog and from the bar, and the photo goes again', (tester) async {
        final settings = FakeSettings();
        final model = settings.model;
        final w = _World(settings,
            verdict: () =>
                settings.model == model ? outcome : _outcomeNotFood);
        await _pick(tester, w.services);
        expect(tester.widget(_setUp), isA<FilledButton>());
        expect(find.descendant(of: _setUp, matching: find.text('Fix')),
            findsOneWidget);
        expect(find.byKey(const Key('retryAnalysisButton')),
            retry ? findsOneWidget : findsNothing);
        await _tap(tester, _setUp);
        expect(find.byType(ProviderSettingsPage), findsOneWidget);
        await _back(tester);
        expect(w.processed, hasLength(2));
        // Nothing was changed there: the same again.
        await _tap(tester, find.text(_l(_en).okButton));
        expect(_barRetry, findsNothing);
        await _tap(tester, _barFix);
        expect(find.byType(ProviderSettingsPage), findsOneWidget);
        settings.model = 'another';
        await _back(tester);
        expect(w.processed, hasLength(3));
        expect(find.text(_l(_en).outcomeSkipped), findsOneWidget);
      });
    }

    for (final locale in [_en, _zh]) {
      testWidgets('no credit, the largest text on a small phone: the reason '
          'has room over the buttons (${locale.languageCode})',
          (tester) async {
        final w = _World(FakeSettings(),
            verdict: () => refused(AnalysisErrorKind.billing, retryable: true));
        await _pick(tester, w.services,
            locale: locale, size: const Size(320, 568), scale: 53 / 17);
        expect(tester.takeException(), isNull);
        for (final button in [
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text(_l(locale).okButton)),
          _manually,
          _setUp,
        ]) {
          expect(button.hitTestable(), findsOneWidget);
        }
        final body = tester.getSize(find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(SingleChildScrollView)));
        expect(body.height, greaterThan(100));
      }, skip: !haveIphoneFonts);
    }

    testWidgets('no credit: it says what to do, not to tap Retry',
        (tester) async {
      final w = _World(FakeSettings(),
          verdict: () => refused(AnalysisErrorKind.billing, retryable: true));
      await _pick(tester, w.services);
      expect(
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.textContaining(_l(_en).errBillingText)),
          findsOneWidget);
      expect(find.textContaining('tap Retry'), findsNothing);
      await _tap(tester, find.text(_l(_en).okButton));
      expect(_barText(tester), _l(_en).errBillingText);
    });

    testWidgets('the mainland edition has no other service for a region: '
        'Retry stays the way on', (tester) async {
      debugMainlandEditionOverride = true;
      addTearDown(() => debugMainlandEditionOverride = null);
      final o = refused(AnalysisErrorKind.regionBlocked, retryable: true);
      expect(aiFixFor(o), isNull);
      expect(aiFixFor(refused(AnalysisErrorKind.billing)), AiFix.provider);
    });

    testWidgets('a server address that cannot be used: Fix opens the server '
        'page', (tester) async {
      final settings = FakeSettings(keys: {'server': 'upload-key'})
        ..provider = 'server'
        ..serverBaseUrl = 'https://host:5OOO';
      final w = _World(settings,
          verdict: () => _failed('Check your server address in Settings — it '
              'is not a valid web address.'));
      await _pick(tester, w.services);
      expect(find.text(_l(_en).outcomeCheckServer), findsOneWidget);
      expect(find.descendant(of: _setUp, matching: find.text('Fix')),
          findsOneWidget);
      await _tap(tester, _setUp);
      expect(find.byType(SubscriptionProviderPage), findsOneWidget);
    });

    /// Restaurant lookups on, for a server that is not the one the user
    /// agreed to; the own server refuses the key once.
    _World lookupsOn() {
      final settings = FakeSettings(keys: {'server': 'half-a-key'})
        ..provider = 'server'
        ..serverBaseUrl = 'https://old.example'
        ..restaurantAssist = 'auto'
        ..restaurantAssistConsentAt = DateTime(2026, 10, 1)
        ..restaurantAssistConsentRecipient = 'claude_plan:first.example';
      var rejected = true;
      return _World(settings, verdict: () {
        final outcome = rejected ? _rejected : _outcomeNotFood;
        rejected = false;
        return outcome;
      },
          restaurantAssist: RestaurantAssistControls(
              lookupSupport: () => LookupSupport(
                  supported: true,
                  recipient: LookupRecipient.claudePlan,
                  locationAllowed: true,
                  recipientHostTag: Uri.parse(settings.serverBaseUrl).host),
              clearLearnedPlaces: () async => true));
    }

    // As on the way back from AI Provider in Settings: the restaurant
    // lookups stay paused until the user agrees to the new recipient. They
    // are paused already here; that question is not asked again when the
    // page changed nothing about it.
    for (final (what, address, asked) in [
      ('another server', 'https://new.example', true),
      ('the same server', 'https://old.example/', false),
    ]) {
      testWidgets('restaurant lookups are on, and the page is left with '
          '$what: ${asked ? 'the' : 'no'} restaurant question, and the photo '
          'goes ${asked ? 'after it' : 'at once'}', (tester) async {
        final w = lookupsOn();
        await _pick(tester, w.services);
        await _tap(tester, _setUp);
        await tester.enterText(
            find.byKey(const Key('serverUrlField')), address);
        await _back(tester);

        final question = find.byKey(const Key('restaurantConsentSheet'));
        expect(question, asked ? findsOneWidget : findsNothing);
        expect(w.processed, hasLength(asked ? 1 : 2));
        if (asked) {
          final decline = find.byKey(const Key('restaurantConsentDecline'));
          await tester.ensureVisible(decline);
          await tester.pumpAndSettle();
          await _tap(tester, decline);
          expect(w.processed, hasLength(2));
        }
        expect(find.text(_l(_en).outcomeSkipped), findsOneWidget);
      });
    }

    testWidgets('restaurant lookups are on, and everything is closed over '
        'another server: no question on a screen that is gone', (tester) async {
      final w = lookupsOn();
      await _pick(tester, w.services);
      await _tap(tester, _setUp);
      await tester.enterText(
          find.byKey(const Key('serverUrlField')), 'https://new.example');
      _nav(tester).popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      expect(w.settings.serverBaseUrl, 'https://new.example');
      expect(find.text('home'), findsOneWidget);
      expect(find.byKey(const Key('restaurantConsentSheet')), findsNothing);
      expect(w.processed, hasLength(1));
    });

    for (final (what, outcome, again) in [
      ('a rate limit', _failed('Rate limited — try again in a minute.'), true),
      ('a dropped connection', _failed('Network or service error.'), true),
      ('the quota pause', _failed('Gemini quota exhausted — paused.'), false),
      ('not food', _outcomeNotFood, false),
      (
        'still analyzing',
        const PhotoOutcome(PhotoOutcomeKind.inFlight, '…'),
        false
      ),
    ]) {
      testWidgets('$what is not a matter of setup: no such button, and '
          '${again ? 'Retry' : 'Log manually'} is the main one',
          (tester) async {
        await _pick(
            tester, _World(FakeSettings(), verdict: () => outcome).services);
        expect(_setUp, findsNothing);
        expect(tester.widget(_manually),
            again ? isA<TextButton>() : isA<FilledButton>());
        final retry = find.byKey(const Key('retryAnalysisButton'));
        expect(retry, again ? findsOneWidget : findsNothing);
        if (again) expect(tester.widget(retry), isA<FilledButton>());
      });
    }
  });

  group('Today with no meal yet', () {
    tearDown(() => debugAppChannelOverride = null);

    for (final locale in [_en, _zh]) {
      testWidgets('no AI service set up (${locale.languageCode}): it says so '
          'once, with the way to set one up', (tester) async {
        await _today(tester, _fresh(), locale: locale);
        final l = _l(locale);
        expect(_hint(tester), l.todayEmptyHintNoAi);
        expect(find.text(l.todayEmptyHintNoAi), findsOneWidget);
        await _tap(tester, find.text(l.setUpAi));
        expect(find.byType(ApiKeyProviderPage), findsOneWidget);
      });
    }

    for (final locale in [_en, _zh]) {
      testWidgets('at the largest text on a 320 pt phone '
          '(${locale.languageCode}) the button is in reach, clear of + Log',
          (tester) async {
        await _today(tester, _fresh(),
            locale: locale, size: const Size(320, 568), scale: 53 / 17);
        final label = find.text(_l(locale).setUpAi);
        final button = find.ancestor(
            of: label,
            matching: find.byWidgetPredicate((w) => w is FilledButton));
        // Twice: the list only knows its length once its last row is built.
        for (var i = 0; i < 2; i++) {
          await tester.drag(
              find.byType(CustomScrollView).first, const Offset(0, -20000));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        expect(button.hitTestable(), findsOneWidget);
        expect(
            tester
                .getRect(button)
                .overlaps(tester.getRect(find.byKey(const Key('addMealFab')))),
            isFalse);
        // It takes two lines here.
        expect(tester.widget<Text>(label).textAlign, TextAlign.center);
      });
    }

    testWidgets('back with a key: the usual hint, from the first moment Today '
        'shows again', (tester) async {
      await _today(tester, _fresh());
      final l = _l(_en);
      await _tap(tester, find.text(l.setUpAi));
      await tester.enterText(find.byKey(const Key('apiKeyField')), 'my-key');
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      expect(_hint(tester), l.todayEmptyHint);
      await tester.pumpAndSettle();
      expect(find.text(l.todayEmptyHint), findsOneWidget);
      expect(find.text(l.setUpAi), findsNothing);
    });

    testWidgets('back with nothing added: it still says so', (tester) async {
      await _today(tester, _fresh());
      await _tap(tester, find.text(_l(_en).setUpAi));
      await _back(tester);
      expect(find.text(_l(_en).todayEmptyHintNoAi), findsOneWidget);
    });

    testWidgets('the own server chosen: set up once both its address and its '
        'key are there', (tester) async {
      final settings = _fresh(provider: 'server');
      await _today(tester, settings);
      final l = _l(_en);
      await _tap(tester, find.text(l.setUpAi));
      expect(find.byType(SubscriptionProviderPage), findsOneWidget);
      await tester.enterText(
          find.byKey(const Key('serverUploadKeyField')), 'up-key');
      await tester.pump();
      expect(_hint(tester), l.todayEmptyHintNoAi, reason: 'no address yet');
      await tester.enterText(
          find.byKey(const Key('serverUrlField')), 'https://food.example');
      await _back(tester);
      expect(_hint(tester), l.todayEmptyHint);
    });

    testWidgets('a quota pause is a service that is set up: the usual hint',
        (tester) async {
      await _today(
          tester,
          FakeSettings()
            ..isQuotaPaused = true
            ..quotaPauseUntil = DateTime.now().add(const Duration(hours: 3)));
      expect(_hint(tester), _l(_en).todayEmptyHint);
      expect(find.text(_l(_en).setUpAi), findsNothing);
    });

    testWidgets('a meal is there: no word of it', (tester) async {
      final now = DateTime.now();
      await _today(tester, _fresh(), meals: [
        foodMeal(
            id: 1,
            date: isoDate(now),
            items: [foodItem('Ramen', 600)],
            source: MealSource.appManual)
      ]);
      expect(find.byKey(const Key('todayEmpty')), findsNothing);
      expect(find.text(_l(_en).setUpAi), findsNothing);
    });

    testWidgets('the Google Play build says the same', (tester) async {
      debugAppChannelOverride = AppChannel.play;
      final settings = _fresh();
      await _today(tester, settings);
      expect(_hint(tester), _l(_en).todayEmptyHintNoAi);
      await settings.update(apiKey: 'my-key');
      await tester.pumpAndSettle();
      expect(_hint(tester), _l(_en).todayEmptyHintPlay);
    });

    testWidgets('a Today that knows no settings keeps the usual hint',
        (tester) async {
      await pumpApp(tester, Scaffold(body: TodayScreen(dao: FakeDao())));
      expect(_hint(tester), _l(_en).todayEmptyHint);
    });
  });

  // Gemini is what a new install starts with: nobody chose it.
  group('AI Provider names no service that has no key', () {
    Finder rowText(String row, String text) =>
        find.descendant(of: find.byKey(Key(row)), matching: find.text(text));
    Finder check(String row) => find.descendant(
        of: find.byKey(Key(row)), matching: find.byIcon(Icons.check));

    /// Whether a screen reader is told that [row] is the one in use.
    bool selected(WidgetTester tester, String row) =>
        tester
            .getSemantics(find.byKey(Key(row)))
            .flagsCollection
            .isSelected ==
        Tristate.isTrue;

    Future<void> page(WidgetTester tester, FakeSettings settings,
            {Locale locale = _en}) =>
        pumpApp(tester,
            ProviderSettingsPage(settings: settings, analyzer: FakeAnalyzer()),
            locale: locale, size: const Size(320, 1600));

    Future<void> root(WidgetTester tester, FakeSettings settings,
            {Locale locale = _en}) =>
        pumpApp(
            tester,
            Scaffold(
                body: SettingsScreen(
                    settings: settings,
                    analyzer: FakeAnalyzer(),
                    dao: FakeDao(),
                    requestPhotoPermission: () async => true,
                    changes: settings)),
            locale: locale,
            size: const Size(320, 1600));

    for (final (locale, notSet) in [(_en, 'Not set'), (_zh, '未设置')]) {
      testWidgets('no key (${locale.languageCode}): "$notSet", with no check, '
          'and nothing cut on a 320 pt phone', (tester) async {
        final handle = tester.ensureSemantics();
        await page(tester, _fresh(), locale: locale);
        expect(rowText('apiKeyTypeRow', notSet), findsOneWidget);
        expect(rowText('apiKeyTypeRow', 'Gemini'), findsNothing);
        for (final row in ['apiKeyTypeRow', 'subscriptionTypeRow']) {
          expect(check(row), findsNothing);
          expect(selected(tester, row), isFalse, reason: row);
          expect(_cut(tester, row), isEmpty);
        }
        await root(tester, _fresh(), locale: locale);
        expect(rowText('aiProviderRow', notSet), findsOneWidget);
        expect(_cut(tester, 'aiProviderRow'), isEmpty);
        handle.dispose();
      });
    }

    testWidgets('a key typed on the API Key page: the service, with its check',
        (tester) async {
      final handle = tester.ensureSemantics();
      await page(tester, _fresh());
      await _tap(tester, find.byKey(const Key('apiKeyTypeRow')));
      await tester.enterText(find.byKey(const Key('apiKeyField')), 'my-key');
      await _back(tester);
      expect(rowText('apiKeyTypeRow', 'Gemini'), findsOneWidget);
      expect(check('apiKeyTypeRow'), findsOneWidget);
      expect(selected(tester, 'apiKeyTypeRow'), isTrue);
      await root(tester, FakeSettings(apiKey: 'my-key'));
      expect(rowText('aiProviderRow', 'Gemini'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('the own server shows as chosen without a key: the user chose '
        'it', (tester) async {
      final handle = tester.ensureSemantics();
      final settings = _fresh(provider: 'server');
      await page(tester, settings);
      expect(rowText('subscriptionTypeRow', 'Claude'), findsOneWidget);
      expect(check('subscriptionTypeRow'), findsOneWidget);
      expect(selected(tester, 'subscriptionTypeRow'), isTrue);
      expect(rowText('apiKeyTypeRow', 'Not set'), findsNothing);
      await root(tester, settings);
      expect(rowText('aiProviderRow', 'Claude (server)'), findsOneWidget);
      handle.dispose();
    });
  });

  // The real settings store, pipeline and send gate, with an analyzer that
  // only notes what it is asked to send, and to whom.
  group('with the app\'s own settings and pipeline', () {
    late AppSettings settings;
    late _Sender sender;
    late FakeDao dao;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: MemoryKeyStore());
      sender = _Sender(settings);
      dao = FakeDao();
    });

    /// Built in the test itself: a pipeline waits on the queue it was
    /// created with, and one from setUp never runs in the test's time.
    UiServices build() {
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: sender,
          sendGate: aiSendGateFor(settings),
          // No isolates and no decoding in a widget test.
          hasher: (bytes) async => 'h${bytes.first}',
          thumbnailer: (_) async => null);
      final base = makeServices(
          dao: dao,
          picker: FakePicker()
            ..photos = [
              IntakePhoto(Uint8List.fromList([9]), 'a0', 'a0.jpg',
                  capturedAt: DateTime.now())
            ],
          processPhoto: pipeline.enqueue);
      return UiServices(
          dao: base.dao,
          analyzer: sender,
          executor: base.executor,
          settings: createSettingsStore(settings),
          picker: base.picker,
          photoIntake: base.photoIntake,
          requestPhotoPermission: base.requestPhotoPermission,
          processPhoto: base.processPhoto);
    }

    testWidgets('nothing is sent before Allow; then the photo goes once',
        (tester) async {
      await _pick(tester, build());
      await _tap(tester, _setUp);
      await tester.enterText(find.byKey(const Key('apiKeyField')), 'my-key');
      await _back(tester);
      expect(_question, findsOneWidget);
      expect(sender.sent, isEmpty);
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect(sender.sent, ['gemini my-key [9]']);
      expect(find.text(_l(_en).outcomeSkipped), findsOneWidget);
    });

    // The page saves an address when its edit is over, and Back ends it:
    // that save comes after the page was popped.
    testWidgets('the server address typed last, then Back: it is saved, the '
        'question is asked, and the photo goes there', (tester) async {
      await settings.setProvider(AiProvider.server);
      await _pick(tester, build());
      await _tap(tester, _setUp);
      await tester.enterText(
          find.byKey(const Key('serverUploadKeyField')), 'up-key');
      await tester.enterText(
          find.byKey(const Key('serverUrlField')), 'https://food.example');
      await _back(tester);
      expect(settings.serverBaseUrl, 'https://food.example');
      expect(_question, findsOneWidget);
      expect(find.textContaining('food.example'), findsWidgets);
      expect(sender.sent, isEmpty);
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect(sender.sent, ['server up-key [9]']);
    });

    testWidgets('an address the page refuses typed last: Back stays there and '
        'says why; put right, the photo goes to it', (tester) async {
      await settings.setProvider(AiProvider.server);
      await _pick(tester, build());
      await _tap(tester, _setUp);
      await tester.enterText(
          find.byKey(const Key('serverUploadKeyField')), 'up-key');
      final address = find.byKey(const Key('serverUrlField'));
      await tester.enterText(address, 'food.example');
      await tester.pump();
      await _back(tester);
      expect(find.byType(SubscriptionProviderPage), findsOneWidget);
      expect(find.text(_l(_en).serverNeedsHttpsField), findsOneWidget);
      expect(_question, findsNothing);
      await tester.enterText(address, 'https://food.example');
      await _back(tester);
      expect(_question, findsOneWidget);
      expect(sender.sent, isEmpty);
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect(settings.serverBaseUrl, 'https://food.example');
      expect(sender.sent, ['server up-key [9]']);
    });

    testWidgets('a rejected key leaves the photo in the ledger as failed; '
        'after Fix it is analyzed all the same', (tester) async {
      await settings.setGeminiApiKey('half-a-key');
      await settings.setAiConsent('gemini', granted: true);
      sender.rejects = 'half-a-key';
      await _pick(tester, build());
      expect(dao.ledger['h9'], IngestionStatus.failed);
      await _tap(tester, _setUp);
      await tester.enterText(
          find.byKey(const Key('apiKeyField')), 'the-whole-key');
      await _back(tester);
      expect(sender.sent,
          ['gemini half-a-key [9]', 'gemini the-whole-key [9]']);
      expect(find.text(_l(_en).outcomeSkipped), findsOneWidget);
    });
  });
}

const _outcomeNotFood = PhotoOutcome(PhotoOutcomeKind.skipped, 'not food');

final _unsendable = _failed(
    apiKeyUnsendableMessage('Gemini', apiKeySites['gemini']!),
    retryable: false);

/// Notes every photo it sends as 'provider key bytes', and answers that it
/// is no food, or that the key is wrong.
class _Sender extends FakeAnalyzer {
  _Sender(this.settings);
  final AppSettings settings;
  final sent = <String>[];
  String? rejects;

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    final key = settings.activeApiKey ?? '';
    if (key.isEmpty) {
      return AnalysisOutcome(
          error: settings.provider == AiProvider.server ? _noServer : _noKey,
          retryable: true,
          wall: Duration.zero);
    }
    sent.add('${settings.provider.name} $key $originalBytes');
    if (key == rejects) {
      return AnalysisOutcome(error: _rejected.message, wall: Duration.zero);
    }
    return const AnalysisOutcome(
        analysis: {'is_food': false}, isFood: false, wall: Duration.zero);
  }
}

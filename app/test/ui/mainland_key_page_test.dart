// The API Key page open while the App Store's answer puts another service
// in use (core/mainland_edition.dart, AppSettings.setMainlandStore). The
// key field saves as it is typed in, for the service in use, and an empty
// one deletes that service's key. What was typed or shown for one service
// must never become another's key or model, or delete it, whichever way
// the change goes and whatever is open on the page.
import 'dart:async' show unawaited;

import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart'
    show providerLabel;
import 'package:calorie_tracker/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;

const _gemini = (key: 'gemini-key', model: 'gemini-3.8-flash');
const _qwen = (key: 'qwen-key', model: 'qwen3.7-plus');

final _keyField = find.byKey(const Key('apiKeyField'));
final _modelField = find.byKey(const Key('modelField'));
final _modelPicker = find.byKey(const Key('modelPicker'));

late MemoryKeyStore _keys;

/// The real settings: Gemini chosen, and a key and a model saved for it and
/// for Qwen.
Future<AppSettings> _load(WidgetTester tester,
    {AiProvider chosen = AiProvider.gemini,
    bool mainland = false,
    Map<String, Object> also = const {}}) async {
  _keys = MemoryKeyStore();
  _keys.data['gemini_api_key'] = _gemini.key;
  _keys.data['qwen_api_key'] = _qwen.key;
  SharedPreferences.setMockInitialValues({
    'settings.provider': chosen.name,
    'settings.model': _gemini.model,
    'settings.qwen_model': _qwen.model,
    'settings.mainland_store': mainland,
    ...also,
  });
  return (await tester.runAsync(() async => AppSettings.load(
      prefs: await SharedPreferences.getInstance(), keyStore: _keys)))!;
}

Future<void> _open(WidgetTester tester, AppSettings app) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.build(Brightness.light),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: ApiKeyProviderPage(settings: createSettingsStore(app)),
  ));
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

/// A key the keyboard sends now: it still holds the text it was given
/// before the change.
void _lateKeystroke(WidgetTester tester, String text) =>
    tester.testTextInput.updateEditingValue(TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: text.length)));

/// Below every row of the page.
Future<void> _tapOutside(WidgetTester tester) =>
    tester.tapAt(const Offset(400, 2390));

/// The keys and models the services have, in memory and in the Keychain.
void _expectSaved(AppSettings app,
    {(String?, String) gemini = const ('gemini-key', 'gemini-3.8-flash'),
    (String?, String) qwen = const ('qwen-key', 'qwen3.7-plus')}) {
  expect((app.geminiApiKey, app.model), gemini, reason: 'Gemini');
  expect((app.qwenApiKey, app.qwenModel), qwen, reason: 'Qwen');
  expect((_keys.data['gemini_api_key'], _keys.data['qwen_api_key']),
      (gemini.$1, qwen.$1),
      reason: 'the Keychain');
}

/// An iPhone, once the edition is released.
void _test(String name, Future<void> Function(WidgetTester) body) =>
    testWidgets(name, body,
        variant: TargetPlatformVariant.only(TargetPlatform.iOS));

void main() {
  setUp(() => debugMainlandEditionReleasedOverride = true);

  tearDown(() {
    debugMainlandEditionReleasedOverride = null;
    mainlandStoreAnswer = null;
  });

  // Both ways: the edition comes on over a page that shows Gemini, or goes
  // off over one that shows Qwen in Gemini's place.
  for (final on in [true, false]) {
    final (shown, next) = on ? (_gemini, _qwen) : (_qwen, _gemini);
    final way = on ? 'the edition comes on' : 'the edition goes off';

    /// The page that shows the service in use before the change.
    Future<AppSettings> open(WidgetTester tester) async {
      final app = await _load(tester, mainland: !on);
      await _open(tester, app);
      expect(_text(tester, _keyField), shown.key);
      return app;
    }

    void expectNext(WidgetTester tester, AppSettings app) {
      expect(app.provider, on ? AiProvider.qwen : AiProvider.gemini);
      expect(_text(tester, _keyField), next.key);
      expect(find.text('${providerLabel(app.provider.name)} API key'),
          findsOneWidget);
      expect(_modelField, findsNothing);
      expect(find.text(next.model), findsOneWidget, reason: 'its model');
    }

    group(way, () {
      _test('the fields then show the other service, and nothing is saved',
          (tester) async {
        final app = await open(tester);
        final revision = app.credentialRevision;
        await app.setMainlandStore(on);
        await tester.pumpAndSettle();
        _expectSaved(app);
        expectNext(tester, app);
        expect(app.credentialRevision, revision + 1,
            reason: 'the change itself, and no edit');
      });

      _test('a key half typed stays with its own service; what the keyboard '
          'still sends is dropped', (tester) async {
        for (final frames in [0, 1, 5]) {
          final app = await open(tester);
          await tester.enterText(_keyField, 'half-a-ke');
          await app.setMainlandStore(on);
          for (var i = 0; i < frames; i++) {
            await tester.pump();
          }
          _lateKeystroke(tester, 'half-a-key');
          await tester.pumpAndSettle();
          _expectSaved(app,
              gemini: (on ? 'half-a-ke' : _gemini.key, _gemini.model),
              qwen: (on ? _qwen.key : 'half-a-ke', _qwen.model));
          expectNext(tester, app);
          await tester.pumpWidget(const SizedBox());
          mainlandStoreAnswer = null;
        }
      });

      _test("an emptied field deletes its own service's key and never the "
          "other's", (tester) async {
        final app = await open(tester);
        await tester.enterText(_keyField, '');
        await tester.pump();
        _expectSaved(app,
            gemini: (on ? null : _gemini.key, _gemini.model),
            qwen: (on ? _qwen.key : null, _qwen.model));
        await app.setMainlandStore(on);
        // Before the page is drawn again, and after.
        await _tapOutside(tester);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await _tapOutside(tester);
        await tester.pumpAndSettle();
        _expectSaved(app,
            gemini: (on ? null : _gemini.key, _gemini.model),
            qwen: (on ? _qwen.key : null, _qwen.model));
        expectNext(tester, app);
      });

      _test('a tap outside the field, before or after the page is drawn '
          'again, saves nothing', (tester) async {
        for (final drawn in [false, true]) {
          final app = await open(tester);
          await tester.showKeyboard(_keyField);
          await tester.pump();
          await app.setMainlandStore(on);
          if (drawn) await tester.pumpAndSettle();
          await _tapOutside(tester);
          await tester.pumpAndSettle();
          _expectSaved(app);
          expectNext(tester, app);
          await tester.pumpWidget(const SizedBox());
          mainlandStoreAnswer = null;
        }
      });

      _test('a key typed after it is the key of the service then shown',
          (tester) async {
        final app = await open(tester);
        await tester.enterText(_keyField, 'half-a-ke');
        await app.setMainlandStore(on);
        await tester.pumpAndSettle();
        await tester.enterText(_keyField, 'another-key');
        await tester.pumpAndSettle();
        _expectSaved(app,
            gemini: (on ? 'half-a-ke' : 'another-key', _gemini.model),
            qwen: (on ? 'another-key' : 'half-a-ke', _qwen.model));
      });

      _test('a model typed and not saved yet is dropped, however the edit '
          'ends', (tester) async {
        for (final end in <Future<void> Function()>[
          () => _tapOutside(tester),
          () => tester.testTextInput.receiveAction(TextInputAction.done),
          () => tester.tap(_keyField),
          () async => _lateKeystroke(tester, 'my-model'),
          () => tester.pumpWidget(const SizedBox()),
        ]) {
          for (final drawn in [false, true]) {
            final app = await open(tester);
            await tester.tap(_modelPicker);
            await tester.pumpAndSettle();
            await tester.tap(find.text('Custom — type a model name…').last);
            await tester.pumpAndSettle();
            await tester.enterText(_modelField, 'my-mode');
            await tester.pump();
            await app.setMainlandStore(on);
            if (drawn) await tester.pumpAndSettle();
            await end();
            await tester.pumpAndSettle();
            _expectSaved(app);
            if (_keyField.evaluate().isNotEmpty) expectNext(tester, app);
            await tester.pumpWidget(const SizedBox());
            await tester.pump();
            _expectSaved(app);
            mainlandStoreAnswer = null;
          }
        }
      });

      _test('the page closing in the same frame: its last model edit is not '
          "saved as the other service's", (tester) async {
        final app = await open(tester);
        await tester.tap(_modelPicker);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Custom — type a model name…').last);
        await tester.pumpAndSettle();
        await tester.enterText(_modelField, 'my-model');
        await tester.pump();
        // The page is gone, and its edit is saved right after this frame.
        tester.binding.addPostFrameCallback(
            (_) => unawaited(app.setMainlandStore(on)));
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(app.provider, on ? AiProvider.qwen : AiProvider.gemini);
        _expectSaved(app);
      });

      _test('the open model menu closes, and a model picked in it in that '
          "very moment is not the other service's", (tester) async {
        final other = on
            ? 'gemini-3.5-flash-lite — cheapest, free tier'
            : 'qwen3.8-flash — cheap, default';
        for (final picked in [false, true]) {
          final app = await open(tester);
          await tester.tap(_modelPicker);
          await tester.pumpAndSettle();
          expect(find.text(other), findsWidgets);
          await app.setMainlandStore(on);
          if (picked) await tester.tap(find.text(other).last);
          await tester.pumpAndSettle();
          _expectSaved(app);
          expect(find.text(other), findsNothing);
          expectNext(tester, app);
          await tester.pumpWidget(const SizedBox());
          mainlandStoreAnswer = null;
        }
      });
    });
  }

  _test('a page opened on the own server has no fields; with the edition on '
      "they are Qwen's, and with it off they are gone", (tester) async {
    final app = await _load(tester, chosen: AiProvider.server);
    await _open(tester, app);
    expect(_keyField, findsNothing);
    await app.setMainlandStore(true);
    await tester.pumpAndSettle();
    expect(_text(tester, _keyField), _qwen.key);
    await tester.showKeyboard(_keyField);
    await app.setMainlandStore(false);
    _lateKeystroke(tester, 'late');
    await tester.pumpAndSettle();
    expect(_keyField, findsNothing);
    expect(app.provider, AiProvider.server);
    _expectSaved(app);
    expect(app.serverApiKey, isNull);
  });

  _test('another service chosen here while the answer comes in: the choice is '
      "stored, and the fields show the edition's", (tester) async {
    final app = await _load(tester, also: {
      'settings.watcher_enabled': true,
      'settings.ai_consent_routes': <String>['gemini'],
    });
    await tester.runAsync(() => app.setGlmApiKey('glm-key'));
    await _open(tester, app);
    await tester.showKeyboard(_keyField);
    await tester.tap(find.byKey(const Key('providerChoice-glm')));
    await tester.pumpAndSettle();
    // The question about the new recipient is open.
    final allow = find.byKey(const Key('aiConsentAllow'));
    expect(allow, findsOneWidget);
    await app.setMainlandStore(true);
    await tester.pumpAndSettle();
    await tester.tap(allow);
    await tester.pumpAndSettle();
    expect(app.provider, AiProvider.qwen);
    expect(_text(tester, _keyField), _qwen.key);
    await tester.enterText(_keyField, 'another-key');
    await tester.pumpAndSettle();
    _expectSaved(app, qwen: ('another-key', _qwen.model));
    await app.setMainlandStore(false);
    await tester.pumpAndSettle();
    expect(app.provider, AiProvider.glm);
    expect(_text(tester, _keyField), 'glm-key');
    _expectSaved(app, qwen: ('another-key', _qwen.model));
  });

  _test('and in the very moment the choice is saved, with a key still to come '
      'from the keyboard', (tester) async {
    final app = await _load(tester);
    await _open(tester, app);
    await tester.showKeyboard(_keyField);
    var flipped = false;
    app.addListener(() {
      if (flipped || app.provider != AiProvider.glm) return;
      flipped = true;
      unawaited(app.setMainlandStore(true));
      _lateKeystroke(tester, 'gemini-keyx');
    });
    await tester.tap(find.byKey(const Key('providerChoice-glm')));
    await tester.pumpAndSettle();
    expect(flipped, isTrue);
    expect(app.provider, AiProvider.qwen);
    _expectSaved(app);
    expect(app.glmApiKey, isNull);
    expect(_text(tester, _keyField), _qwen.key);
  });

  // As everywhere before: only a change that was not made here closes it.
  _test('another service chosen here leaves the keyboard open', (tester) async {
    final app = await _load(tester);
    await _open(tester, app);
    await tester.showKeyboard(_keyField);
    await tester.tap(find.byKey(const Key('providerChoice-qwen')));
    await tester.pumpAndSettle();
    expect(_text(tester, _keyField), _qwen.key);
    expect(tester.testTextInput.isVisible, isTrue);
    await app.setProvider(AiProvider.gemini); // a setup link, say
    await tester.pumpAndSettle();
    expect(_text(tester, _keyField), _gemini.key);
    expect(tester.testTextInput.isVisible, isFalse);
    _expectSaved(app);
  });
}

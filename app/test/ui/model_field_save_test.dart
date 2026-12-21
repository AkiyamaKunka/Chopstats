// The Custom model field on the API Key page (Settings › AI Provider › API
// Key › Model › "Custom — type a model name…"), bug hunt 2026-12-12
// settings-3. It saved only on the keyboard's Done and on a pointer going
// down outside it, so an id typed and then left with Android's system Back
// (3-button Back, a hardware key, the back gesture), with a screen
// reader's Back, or after moving on into the key field was dropped
// without a word: analyses kept going to the previous model, and the
// analysis pause stayed. The edit now saves when it ends (focus leaving
// the field, another provider chosen, the page closing) and never per
// keystroke: every save bumps the credential revision and lifts the
// pause, and the analyzers read the model at each request, so a
// half-typed id must reach neither.
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/services.dart' show SettingsStore;
import 'package:calorie_tracker/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;
import 'fakes.dart';

final _field = find.byKey(const Key('modelField'));

/// Opens the API Key page over a plain screen, as the AI Provider page
/// pushes it.
Future<void> _open(WidgetTester tester, SettingsStore settings) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.build(Brightness.light),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => ApiKeyProviderPage(settings: settings))),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void _expectClosed(WidgetTester tester) {
  expect(find.byType(ApiKeyProviderPage), findsNothing,
      reason: 'the API Key page is closed');
  expect(find.text('open'), findsOneWidget);
}

/// Android's system Back (3-button Back, a hardware key): a popRoute
/// message, no pointer.
Future<void> _systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> _backGesture(WidgetTester tester, String method,
    [Map<String, Object?>? args]) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
    (ByteData? _) {},
  );
}

void main() {
  // The real store behind the real adapter: the model the Qwen analyzer
  // reads at its next request, and the credential revision whose bump
  // lifts the analysis pause.
  group('the store the analyzers read', () {
    const stored = 'qwen-vl-custom-1101'; // not on the list: the field shows
    const typed = 'qwen3.5-vl-plus-1201';

    Future<AppSettings> openTyped(WidgetTester tester) async {
      late AppSettings app;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        app = await AppSettings.load(
            prefs: await SharedPreferences.getInstance(),
            keyStore: MemoryKeyStore());
        await app.setProvider(AiProvider.qwen);
        await app.setQwenApiKey('test-key');
        await app.setQwenModel(stored);
      });
      await _open(tester, createSettingsStore(app));
      expect(tester.widget<TextField>(_field).controller!.text, stored);
      await tester.enterText(_field, typed);
      await tester.pump();
      expect(app.qwenModel, stored, reason: 'typing alone saves nothing');
      return app;
    }

    void expectSaved(AppSettings app, int revisionBefore) {
      expect(app.qwenModel, typed,
          reason: 'the id the field showed is the one analyses use next');
      expect(app.credentialRevision, greaterThan(revisionBefore),
          reason: 'a model edit lifts the analysis pause');
    }

    testWidgets("Android's system Back keeps the typed model",
        (tester) async {
      final app = await openTyped(tester);
      final revision = app.credentialRevision;
      await _systemBack(tester);
      _expectClosed(tester);
      expectSaved(app, revision);
    });

    testWidgets("Android's back gesture keeps the typed model",
        (tester) async {
      final app = await openTyped(tester);
      final revision = app.credentialRevision;
      await _backGesture(tester, 'startBackGesture', {
        'touchOffset': <double>[5.0, 1200.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await tester.pump();
      await _backGesture(tester, 'updateBackGestureProgress', {
        'x': 200.0,
        'y': 1200.0,
        'progress': 0.6,
        'swipeEdge': 0,
      });
      await tester.pump();
      await _backGesture(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      _expectClosed(tester);
      expectSaved(app, revision);
    });

    testWidgets("a screen reader's Back keeps the typed model",
        (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await openTyped(tester);
      final revision = app.credentialRevision;
      tester.semantics.tap(find.semantics.byLabel('Back'));
      await tester.pumpAndSettle();
      _expectClosed(tester);
      expectSaved(app, revision);
      semantics.dispose();
    });

    testWidgets('moving on into the key field, then Back, keeps the typed '
        'model', (tester) async {
      // Text fields share one tap region: the tap into the key field is
      // not "outside" the model field, so only its focus leaving says the
      // edit is over.
      final app = await openTyped(tester);
      final revision = app.credentialRevision;
      await tester.tap(find.byKey(const Key('apiKeyField')));
      await tester.pump();
      expectSaved(app, revision);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      _expectClosed(tester);
      expect(app.qwenModel, typed);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  // The field shows the model in use. Saving it unedited would store the
  // app's default as a choice, and a later version's better default would
  // no longer reach this phone.
  group('a field left as it was saves nothing', () {
    const modelPref = 'settings.qwen_model';
    late AppSettings app;
    late SharedPreferences prefs;

    /// The field open on Qwen's default model, which nobody chose.
    Future<void> openOnDefault(WidgetTester tester) async {
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        prefs = await SharedPreferences.getInstance();
        app = await AppSettings.load(prefs: prefs, keyStore: MemoryKeyStore());
        await app.setProvider(AiProvider.qwen);
        await app.setQwenApiKey('test-key');
      });
      await _open(tester, createSettingsStore(app));
      await tester.tap(find.byKey(const Key('modelPicker')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom — type a model name…').last);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_field).controller!.text, app.qwenModel);
      expect(prefs.getString(modelPref), isNull);
    }

    void expectNothingSaved(int revisionBefore) {
      expect(prefs.getString(modelPref), isNull,
          reason: 'the default is not stored as a choice');
      expect(app.credentialRevision, revisionBefore,
          reason: 'nothing was edited');
    }

    /// The page's bottom edge, below every row. The field hears of a tap
    /// outside only once it has been drawn with the focus.
    Future<void> tapOutside(WidgetTester tester) async {
      await tester.pump();
      await tester.tapAt(const Offset(400, 2390));
      await tester.pumpAndSettle();
    }

    testWidgets('a tap outside', (tester) async {
      await openOnDefault(tester);
      final revision = app.credentialRevision;
      await tester.showKeyboard(_field);
      await tapOutside(tester);
      expectNothingSaved(revision);
    });

    testWidgets("the keyboard's Done", (tester) async {
      await openOnDefault(tester);
      final revision = app.credentialRevision;
      await tester.showKeyboard(_field);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expectNothingSaved(revision);
    });

    testWidgets('a character typed and taken back, then a tap outside, Done '
        'or the page closing', (tester) async {
      for (final leave in <Future<void> Function()>[
        () => tapOutside(tester),
        () => tester.testTextInput.receiveAction(TextInputAction.done),
        () => _systemBack(tester),
        () => tester.pumpWidget(const SizedBox()),
      ]) {
        await openOnDefault(tester);
        final revision = app.credentialRevision;
        final shown = app.qwenModel;
        await tester.enterText(_field, '${shown}x');
        await tester.enterText(_field, shown);
        await tester.pump();
        await leave();
        await tester.pump();
        expectNothingSaved(revision);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('an edit is still saved by a tap outside, once',
        (tester) async {
      await openOnDefault(tester);
      final revision = app.credentialRevision;
      await tester.enterText(_field, 'qwen3.5-vl-plus-1201');
      await tapOutside(tester);
      expect(prefs.getString(modelPref), 'qwen3.5-vl-plus-1201');
      expect(app.credentialRevision, revision + 1);
      await _systemBack(tester);
      _expectClosed(tester);
      expect(app.credentialRevision, revision + 1);
    });

    testWidgets('a field emptied goes back to the default', (tester) async {
      await openOnDefault(tester);
      final fallback = app.qwenModel;
      await tester.enterText(_field, 'qwen3.5-vl-plus-1201');
      await tapOutside(tester);
      expect(app.qwenModel, 'qwen3.5-vl-plus-1201');
      await tester.enterText(_field, '');
      await tapOutside(tester);
      expect(app.qwenModel, fallback);
    });
  });

  group('one save when the edit ends', () {
    const stored = 'gemini-exp-1101'; // not on the list: the field shows
    const typed = 'gemini-exp-1212';

    testWidgets('keystrokes save nothing; leaving saves the edit once',
        (tester) async {
      final settings = FakeSettings(model: stored);
      await _open(tester, settings);
      final before = settings.updateCalls;
      for (final text in ['gemini-exp-1', 'gemini-exp-12', typed]) {
        await tester.enterText(_field, text);
        await tester.pump();
      }
      expect(settings.updateCalls, before,
          reason: 'a half-typed id is never saved');
      expect(settings.model, stored);
      await _systemBack(tester);
      _expectClosed(tester);
      expect(settings.model, typed);
      expect(settings.updateCalls, before + 1);
    });

    testWidgets('Done, then Back, saves the edit exactly once',
        (tester) async {
      final settings = FakeSettings(model: stored);
      await _open(tester, settings);
      final before = settings.updateCalls;
      await tester.enterText(_field, typed);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(settings.model, typed);
      expect(settings.updateCalls, before + 1);
      await _systemBack(tester);
      _expectClosed(tester);
      expect(settings.updateCalls, before + 1,
          reason: 'leaving does not save the same edit again');
    });

    testWidgets('the page taken down while the field still has focus saves '
        'the edit once', (tester) async {
      // No focus change reaches the field before the page is gone (the
      // whole tree replaced): the page's own dispose saves the edit.
      final settings = FakeSettings(model: stored);
      await _open(tester, settings);
      final before = settings.updateCalls;
      await tester.enterText(_field, typed);
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(settings.model, typed);
      expect(settings.updateCalls, before + 1);
    });

    testWidgets('a visit without an edit saves nothing', (tester) async {
      // Into the field and out again.
      final settings = FakeSettings(model: stored);
      await _open(tester, settings);
      var before = settings.updateCalls;
      await tester.showKeyboard(_field);
      await tester.pump();
      await _systemBack(tester);
      _expectClosed(tester);
      expect(settings.updateCalls, before);
      expect(settings.model, stored);

      // Custom picked from the picker, nothing typed.
      settings.model = 'gemini-3.8-flash';
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(_field, findsNothing);
      before = settings.updateCalls;
      await tester.tap(find.byKey(const Key('modelPicker')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom — type a model name…').last);
      await tester.pumpAndSettle();
      expect(_field, findsOneWidget);
      await _systemBack(tester);
      _expectClosed(tester);
      expect(settings.updateCalls, before);
      expect(settings.model, 'gemini-3.8-flash');
    });

    testWidgets('another provider chosen with no pointer (a screen reader): '
        'the typed model stays with the provider it was typed for',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final settings = FakeSettings(
        keys: {'gemini': 'gem-key', 'glm': 'glm-key'},
        models: {'gemini': stored, 'glm': 'glm-4.6v-flash'},
      );
      await _open(tester, settings);
      await tester.enterText(_field, typed);
      await tester.pump();
      tester.semantics.tap(find.semantics.byLabel(RegExp('^GLM')));
      await tester.pumpAndSettle();
      expect(settings.provider, 'glm');
      expect(settings.modelsByProvider['gemini'], typed,
          reason: 'saved for Gemini before the switch');
      expect(settings.modelsByProvider['glm'], 'glm-4.6v-flash',
          reason: "GLM's model is untouched");
      final before = settings.updateCalls;
      await _systemBack(tester);
      _expectClosed(tester);
      expect(settings.updateCalls, before,
          reason: 'nothing typed for Gemini is saved into GLM on leaving');
      expect(settings.modelsByProvider['glm'], 'glm-4.6v-flash');
      semantics.dispose();
    });

    testWidgets('a listed model picked after a custom edit wins, and the '
        'custom text is not saved over it later', (tester) async {
      final semantics = tester.ensureSemantics();
      final settings = FakeSettings(model: stored);
      final saved = <String>[];
      settings.addListener(() => saved.add(settings.model));
      await _open(tester, settings);
      await tester.enterText(_field, typed);
      await tester.pump();
      // With a screen reader: no pointer goes down outside the field.
      tester.semantics.tap(find.semantics.byPredicate((node) =>
          node.label.startsWith('Model') &&
          node.getSemanticsData().hasAction(SemanticsAction.tap)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('gemini-3.5-flash-lite — cheapest, free '
              'tier')
          .last);
      await tester.pumpAndSettle();
      expect(settings.model, 'gemini-3.5-flash-lite');
      expect(_field, findsNothing);
      await _systemBack(tester);
      _expectClosed(tester);
      expect(settings.model, 'gemini-3.5-flash-lite');
      final picked = saved.indexOf('gemini-3.5-flash-lite');
      expect(picked, isNot(-1));
      expect(saved.skip(picked), everyElement('gemini-3.5-flash-lite'),
          reason: 'nothing saves the custom text after the pick');
      semantics.dispose();
    });
  });
}

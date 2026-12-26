/// Getting a key into the app: the button that opens the page where it is
/// made, Paste, and the line that says whether it works. Every key here is
/// made up.
library;

import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:calorie_tracker/core/ai_consent.dart' show aiConsentRoute;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/analyzer/api_key_chars.dart';
import 'package:calorie_tracker/ui/provider_names.dart';
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/api_key_status.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart'
    show
        ProviderSettingsPage,
        kApiKeyChoices,
        kKnownModels,
        modelChoiceLabel;
import 'package:calorie_tracker/ui/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

const _gemini = 'AIza' 'SyD-EXAMPLE0123456789abcdefghijklmn';
const _geminiOther = 'AIza' 'SyD-EXAMPLE9876543210zyxwvutsrqponm';
/// DeepSeek, Qwen and older OpenAI keys all look like this.
const _shared = 'sk-EXAMPLE0123456789abcdef012345678';
const _claude = 'sk-ant-api03-EXAMPLE_0123456789abcdefghijABCDEFGHIJ-AA';

final _get = find.byKey(const Key('apiKeyGet'));
final _paste = find.byKey(const Key('apiKeyPaste'));
final _field = find.byKey(const Key('apiKeyField'));
final _status = find.byKey(const Key('apiKeyStatus'));
final _done = find.byKey(const Key('apiKeyDone'));
final _question = find.byKey(const Key('aiConsentDialog'));
final _allow = find.byKey(const Key('aiConsentAllow'));
final _notNow = find.byKey(const Key('aiConsentNotNow'));
final _checkKey = find.byKey(const Key('apiKeyCheck'));

final _en = lookupAppLocalizations(const Locale('en'));

/// The clipboard: what is on it, and how often it was read.
class _Clipboard {
  _Clipboard(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        reads++;
        return text == null ? null : <String, Object?>{'text': text};
      }
      if (call.method == 'Clipboard.setData') {
        text = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
  }

  String? text;
  int reads = 0;
}

/// The key page over a screen that says 'home', and what it asked.
class _Page {
  _Page({FakeSettings? settings, this.answer = const KeyProbe(KeyProbeResult.ok)})
      : settings = settings ?? _fresh() {
    analyzer.onProbeKey = (key) {
      asked.add((this.settings.provider, key));
      return later?.future ?? Future.value(answer);
    };
  }

  final FakeSettings settings;
  final analyzer = FakeAnalyzer();
  KeyProbe answer;

  /// When set, the answer waits for it.
  Completer<KeyProbe>? later;
  final asked = <(String, String)>[];
  final opened = <Uri>[];
  bool browser = true;

  /// What the page was closed with; 'open' until then.
  Object? closed = 'open';

  Future<void> open(WidgetTester tester,
      {Locale locale = const Locale('en'),
      Size size = const Size(390, 844),
      double scale = 1}) async {
    await pumpApp(tester, const Scaffold(body: Text('home')),
        locale: locale,
        size: size,
        scale: scale,
        padding: const EdgeInsets.only(top: 47, bottom: 34));
    unawaited(tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push<Object?>(MaterialPageRoute(
            builder: (_) => ApiKeyProviderPage(
                settings: settings,
                analyzer: analyzer,
                openUrl: (uri) async {
                  opened.add(uri);
                  return browser;
                })))
        .then((v) => closed = v));
    await tester.pumpAndSettle();
  }
}

/// No key yet. [allowed]: every service may be sent to already, so nothing
/// stands before the check.
FakeSettings _fresh({String provider = 'gemini', bool allowed = true}) =>
    FakeSettings(apiKey: '', keys: {})
      ..provider = provider
      ..aiConsent = {
        if (allowed)
          for (final (id, _, _) in kApiKeyChoices) aiConsentRoute(id, 'claude'),
      };

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.pumpAndSettle();
  await tester.tap(what);
  await tester.pumpAndSettle();
}

/// [text] typed one character after the other.
Future<void> _type(WidgetTester tester, String text) async {
  for (var i = 1; i <= text.length; i++) {
    await tester.enterText(_field, text.substring(0, i));
  }
}

String _shown(WidgetTester tester) =>
    tester.widget<TextField>(_field).controller!.text;

void main() {
  setUpAll(loadIphoneFonts);

  group('the button to the page where a key is made', () {
    for (final (id, _, _) in kApiKeyChoices) {
      testWidgets('$id: opens it in the browser', (tester) async {
        final p = _Page(settings: _fresh(provider: id));
        await p.open(tester);
        expect(
            find.descendant(
                of: _get,
                matching: find.text(_en.apiKeyGet(providerLabel(id)))),
            findsOneWidget);
        expect(p.opened, isEmpty);
        await _tap(tester, _get);
        expect(p.opened, [Uri.parse(apiKeyPages[id]!)]);
        expect(find.textContaining(apiKeySites[id]!), findsOneWidget,
            reason: 'the text under the field says where it leads');
        expect(p.asked, isEmpty, reason: 'nothing to check yet');
      });
    }

    testWidgets('is read as a link', (tester) async {
      final handle = tester.ensureSemantics();
      await _Page().open(tester);
      final said = tester.getSemantics(_get).getSemanticsData();
      expect(said.label, _en.apiKeyGet('Gemini'));
      expect(said.flagsCollection.isLink, isTrue);
      expect(said.hasAction(SemanticsAction.tap), isTrue);
      handle.dispose();
    });

    testWidgets('without a browser its address is shown, and Copy takes it',
        (tester) async {
      final clipboard = _Clipboard(tester);
      final p = _Page()..browser = false;
      await p.open(tester);
      await _tap(tester, _get);
      final address = apiKeyPages['gemini']!;
      expect(find.text(_en.pageOpenFailed(address)), findsOneWidget);
      await tester.tap(find.text(_en.privacyCopyAction));
      await tester.pumpAndSettle();
      expect(clipboard.text, address);
    });

    testWidgets('is on the first screen of a phone, with the field and '
        'Paste', (tester) async {
      await _Page().open(tester);
      expect(tester.getRect(_get).bottom, lessThan(844));
      expect(tester.getRect(_paste).bottom, lessThan(844));
    },
        skip: !haveIphoneFonts,
        variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('what comes first', () {
    double top(WidgetTester tester, Finder what) => tester.getTopLeft(what).dy;
    final list = find.byKey(const Key('providerChoice-gemini'));

    testWidgets('without a key: the button, the field and what to do are on '
        'the first screen of a small phone', (tester) async {
      final p = _Page();
      await p.open(tester, size: const Size(375, 667));
      expect(_get.hitTestable(), findsOneWidget);
      expect(_paste.hitTestable(), findsOneWidget);
      expect(find.textContaining(apiKeySites['gemini']!).hitTestable(),
          findsOneWidget);
      expect(top(tester, _get), lessThan(top(tester, list)));
      // Nothing changes its place when the key is there.
      await _type(tester, _gemini);
      await tester.pump();
      expect(top(tester, _get), lessThan(top(tester, list)));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(p.asked, hasLength(1));
    });

    testWidgets('with a key, and in Chinese, the list of services',
        (tester) async {
      for (final (settings, locale) in [
        (_fresh()..keysByProvider['gemini'] = _gemini, const Locale('en')),
        (_fresh(), const Locale('zh')),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await _Page(settings: settings)
            .open(tester, locale: locale, size: const Size(390, 1600));
        expect(top(tester, list), lessThan(top(tester, _get)));
      }
    });

    for (final lang in ['en', 'zh']) {
      testWidgets('$lang, the largest text: no name of a service breaks '
          'inside a word', (tester) async {
        await _Page().open(tester,
            locale: Locale(lang), size: const Size(375, 5000), scale: 53 / 17);
        final name = find.descendant(
            of: find.byKey(const Key('providerChoice-openrouter')),
            matching: find.text('OpenRouter'));
        final text = tester.renderObject<RenderParagraph>(name);
        expect(text.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(text.constraints.maxWidth));
      }, skip: !haveIphoneFonts);
    }
  });

  group('Paste', () {
    testWidgets('takes the key out of what was copied, saves it, and the '
        'page says that it works; Done closes it', (tester) async {
      final clipboard = _Clipboard(tester)..text = ' "$_gemini",\n';
      final p = _Page();
      await p.open(tester);
      expect(clipboard.reads, 0, reason: 'only the tap reads it');
      await _tap(tester, _paste);
      expect(clipboard.reads, 1);
      expect(_shown(tester), _gemini);
      expect(p.settings.apiKey, _gemini);
      expect(p.asked, [('gemini', _gemini)]);
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
      final mark = tester.widget<Icon>(
          find.descendant(of: _status, matching: find.byType(Icon)));
      expect(mark.icon, Icons.check_circle_rounded);
      expect(mark.color, AppColors.light.success);
      expect(p.settings.credentialsProvenCalls, [true]);
      expect(_paste, findsNothing, reason: 'the field is full');

      await _tap(tester, _done);
      expect(find.text('home'), findsOneWidget);
      expect(p.closed, true);
      expect(clipboard.reads, 1);
    });

    for (final (id, copied) in [
      ('gemini', _shared),
      ('anthropic', _shared),
      ('openrouter', _shared),
      ('xai', _shared),
    ]) {
      testWidgets('$id: a key that begins as others do is neither saved nor '
          'sent', (tester) async {
        _Clipboard(tester).text = copied;
        final p = _Page(settings: _fresh(provider: id));
        await p.open(tester);
        await _tap(tester, _paste);
        expect(find.text(_en.apiKeyNotOfThis(providerLabel(id))),
            findsOneWidget);
        expect(find.text(_en.apiKeyNotOfThisFix), findsOneWidget);
        expect(find.byKey(const Key('apiKeySwitch')), findsNothing);
        expect(p.settings.apiKey, isEmpty);
        await tester.enterText(_field, copied);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(p.settings.apiKey, isEmpty);
        expect(p.asked, isEmpty);
      });
    }

    testWidgets('with animations off, the page is at once where what is said '
        'about the key shows', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      _Clipboard(tester).text = _shared;
      await _Page().open(tester, size: const Size(375, 667), scale: 2);
      // At the foot of the screen: what is said comes under it.
      await Scrollable.ensureVisible(tester.element(_paste), alignment: 1);
      await tester.pumpAndSettle();
      final position = Scrollable.of(tester.element(_paste)).position;
      final before = position.pixels;
      await tester.tap(_paste);
      while (find.text(_en.apiKeyNotOfThisFix).evaluate().isEmpty) {
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 1));
      final soon = position.pixels;
      await tester.pumpAndSettle();
      expect(position.pixels, isNot(before), reason: 'premise: it moves');
      expect(soon, position.pixels);
    });

    for (final id in ['openai', 'deepseek', 'qwen']) {
      testWidgets('$id: takes the key that begins with sk-', (tester) async {
        _Clipboard(tester).text = _shared;
        final p = _Page(settings: _fresh(provider: id));
        await p.open(tester);
        await _tap(tester, _paste);
        expect(p.asked, [(id, _shared)]);
      });
    }

    testWidgets('a refused key can be swapped for the one it replaced',
        (tester) async {
      final clipboard = _Clipboard(tester)
        ..text = '550e8400-e29b-41d4-a716-446655440000';
      final p = _Page(
          settings: _fresh()..keysByProvider['gemini'] = _geminiOther,
          answer: const KeyProbe(KeyProbeResult.rejected));
      await p.open(tester);
      await _tap(tester, find.byKey(const Key('apiKeyReplace')));
      expect(p.settings.apiKey, clipboard.text);
      // A second try that is refused too: still the key from before both.
      clipboard.text = _gemini;
      await _tap(tester, find.byKey(const Key('apiKeyPasteAgain')));
      p.answer = const KeyProbe(KeyProbeResult.ok);
      await _tap(tester, find.byKey(const Key('apiKeyRestore')));
      expect(p.settings.apiKey, _geminiOther);
      expect(_shown(tester), _geminiOther);
      expect(p.asked.last, ('gemini', _geminiOther));
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
    });

    testWidgets('a refused first key has nothing to go back to',
        (tester) async {
      _Clipboard(tester).text = _gemini;
      final p = _Page(answer: const KeyProbe(KeyProbeResult.rejected));
      await p.open(tester);
      await _tap(tester, _paste);
      expect(find.byKey(const Key('apiKeyPasteAgain')), findsOneWidget);
      expect(find.byKey(const Key('apiKeyRestore')), findsNothing);
    });

    for (final lang in ['en', 'zh']) {
      testWidgets('$lang: a clipboard without a key says so, and what to do',
          (tester) async {
        final l = lookupAppLocalizations(Locale(lang));
        final clipboard = _Clipboard(tester);
        final p = _Page();
        await p.open(tester, locale: Locale(lang));
        for (final copied in [null, '', 'two eggs and toast', 'sk-short']) {
          clipboard.text = copied;
          await _tap(tester, _paste);
          expect(find.text(l.apiKeyPasteNothing), findsOneWidget);
          expect(find.text(l.apiKeyPasteNothingFix(apiKeySites['gemini']!)),
              findsOneWidget);
          expect(_shown(tester), isEmpty);
          expect(p.settings.apiKey, isEmpty);
        }
        expect(p.asked, isEmpty);
        clipboard.text = _gemini;
        await _tap(tester, _paste);
        expect(find.text(l.apiKeyPasteNothing), findsNothing);
        expect(find.text(l.apiKeyWorks), findsOneWidget);
      });
    }

    testWidgets('what is said about the key comes into view under the field',
        (tester) async {
      _Clipboard(tester).text = _gemini;
      final p = _Page();
      await p.open(tester);
      await tester.tap(_paste);
      await tester.pumpAndSettle();
      expect(tester.getRect(_done).bottom, lessThan(844 - 34));
      expect(tester.getRect(_status).top, greaterThan(47 + 44));
    },
        skip: !haveIphoneFonts,
        variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets("another service's key is not saved; the switch takes it "
        'there', (tester) async {
      _Clipboard(tester).text = _claude;
      final p = _Page();
      await p.open(tester);
      await _tap(tester, _paste);
      expect(find.text(_en.apiKeyOfOther('Claude')), findsOneWidget);
      expect(find.text(_en.apiKeyOfOtherNotSaved('Gemini')), findsOneWidget);
      expect(p.settings.keysByProvider.values.where((k) => k.isNotEmpty),
          isEmpty);
      expect(p.asked, isEmpty);

      await _tap(tester, find.byKey(const Key('apiKeySwitch')));
      expect(p.settings.provider, 'anthropic');
      expect(p.settings.apiKey, _claude);
      expect(p.settings.keysByProvider['gemini'] ?? '', isEmpty);
      expect(_shown(tester), _claude);
      expect(p.asked, [('anthropic', _claude)]);
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
    });

    testWidgets('the switch asks the question a new AI service is due while '
        'photos go out on their own, and Not now changes nothing',
        (tester) async {
      _Clipboard(tester).text = _claude;
      final p = _Page(
          settings: _fresh(allowed: false)
            ..keysByProvider['gemini'] = _gemini
            ..watcherEnabled = true);
      await p.open(tester);
      await tester.enterText(_field, '');
      await tester.pumpAndSettle();
      await _tap(tester, _paste);
      await _tap(tester, find.byKey(const Key('apiKeySwitch')));
      expect(find.byKey(const Key('aiConsentDialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('aiConsentNotNow')));
      await tester.pumpAndSettle();
      expect(p.settings.provider, 'gemini');
      expect(p.settings.keysByProvider.values, isNot(contains(_claude)));
      expect(p.asked, isEmpty);
    });

    testWidgets('a refused key says what to do, and Paste is right there',
        (tester) async {
      final clipboard = _Clipboard(tester)..text = _gemini;
      final p = _Page(answer: const KeyProbe(KeyProbeResult.rejected));
      await p.open(tester);
      await _tap(tester, _paste);
      expect(find.text(_en.apiKeyRefused('Gemini')), findsOneWidget);
      expect(find.text(_en.apiKeyRefusedFix), findsOneWidget);
      expect(_done, findsNothing);
      expect(p.settings.credentialsProvenCalls, isEmpty);

      final again = find.byKey(const Key('apiKeyPasteAgain'));
      clipboard.text = 'lunch';
      await _tap(tester, again);
      expect(find.text(_en.apiKeyPasteNothing), findsOneWidget);
      expect(p.settings.apiKey, _gemini, reason: 'the key there stays');

      clipboard.text = _geminiOther;
      p.answer = const KeyProbe(KeyProbeResult.ok);
      await _tap(tester, again);
      expect(p.settings.apiKey, _geminiOther);
      expect(_shown(tester), _geminiOther);
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
      expect([for (final (_, key) in p.asked) key], [_gemini, _geminiOther]);
    });

    testWidgets('over a key that is there: the new one takes its place; a '
        'clipboard without one leaves it', (tester) async {
      final clipboard = _Clipboard(tester)..text = 'lunch';
      final p =
          _Page(settings: _fresh()..keysByProvider['gemini'] = _geminiOther);
      await p.open(tester);
      final replace = find.byKey(const Key('apiKeyReplace'));
      await _tap(tester, replace);
      expect(find.text(_en.apiKeyPasteNothing), findsOneWidget);
      expect(p.settings.apiKey, _geminiOther);
      expect(_shown(tester), _geminiOther);

      clipboard.text = _gemini;
      await _tap(tester, replace);
      expect(p.settings.apiKey, _gemini);
      expect(_shown(tester), _gemini);
      expect(p.asked, [('gemini', _gemini)]);
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
    });

    testWidgets('large text: Paste has a row of its own, and nothing is cut',
        (tester) async {
      for (final lang in ['en', 'zh']) {
        _Clipboard(tester).text = _gemini;
        final p = _Page(settings: _fresh());
        await p.open(tester,
            locale: Locale(lang), size: const Size(375, 667), scale: 53 / 17);
        expect(tester.getRect(_paste).top,
            greaterThanOrEqualTo(tester.getRect(_field).bottom));
        await _tap(tester, _paste);
        expect(find.text(lookupAppLocalizations(Locale(lang)).apiKeyWorks),
            findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('a typed key', () {
    testWidgets('is asked about once, when the field is left, and not in a '
        'pause', (tester) async {
      final p = _Page();
      await p.open(tester);
      for (var i = 1; i <= _gemini.length; i++) {
        await tester.enterText(_field, _gemini.substring(0, i));
        await tester.pump(const Duration(milliseconds: 1200));
      }
      expect(p.settings.apiKey, _gemini, reason: 'saved as it is typed');
      expect(p.asked, isEmpty);
      await tester.tapAt(const Offset(195, 20));
      await tester.pumpAndSettle();
      expect(p.asked, [('gemini', _gemini)]);
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(p.asked, hasLength(1), reason: 'the same key');
    });

    testWidgets('is asked about by Done on the keyboard, without the moment',
        (tester) async {
      final p = _Page();
      await p.open(tester);
      await _type(tester, _gemini);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(p.asked, hasLength(1));
      await tester.pumpAndSettle();
    });

    testWidgets('that is short is saved, and nothing is asked',
        (tester) async {
      final p = _Page();
      await p.open(tester);
      await _type(tester, 'my-key');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(seconds: 2));
      expect(p.settings.apiKey, 'my-key');
      expect(p.asked, isEmpty);
      expect(_status, findsNothing);
    });

    testWidgets('a saved key: a look into the field sends nothing, nor does '
        'deleting it; a new key is asked about', (tester) async {
      final p = _Page(settings: _fresh()..keysByProvider['gemini'] = _gemini);
      await p.open(tester);
      Future<void> leave() async {
        await tester.tapAt(const Offset(195, 20));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
      }

      await tester.showKeyboard(_field);
      await leave();
      await tester.showKeyboard(_field);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(p.asked, isEmpty);
      // Backspace from the end, then a piece out of the middle.
      for (final left in [
        for (var i = 1; i <= 6; i++) _gemini.substring(0, _gemini.length - i),
        _gemini.substring(0, 10) + _gemini.substring(14, 33),
      ]) {
        await tester.showKeyboard(_field);
        await tester.enterText(_field, left);
        await tester.pump(const Duration(milliseconds: 1200));
        await leave();
        expect(p.settings.apiKey, left);
      }
      expect(p.asked, isEmpty);
      await tester.showKeyboard(_field);
      await _type(tester, _geminiOther);
      await leave();
      expect(p.asked, [('gemini', _geminiOther)]);
    });

    testWidgets('a key typed here with a character too many is asked about '
        'again without it', (tester) async {
      final p = _Page(answer: const KeyProbe(KeyProbeResult.rejected));
      await p.open(tester);
      await _type(tester, '${_gemini}x');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      p.answer = const KeyProbe(KeyProbeResult.ok);
      await tester.showKeyboard(_field);
      await tester.enterText(_field, _gemini);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(p.asked.map((a) => a.$2), ['${_gemini}x', _gemini]);
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
    });

    testWidgets("the keyboard's own Paste is cleaned as well",
        (tester) async {
      final p = _Page();
      await p.open(tester);
      await tester.enterText(_field, 'GEMINI_API_KEY="$_gemini"');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(_shown(tester), _gemini);
      expect(p.settings.apiKey, _gemini);
      expect(p.asked, [('gemini', _gemini)]);
    });

    testWidgets("the keyboard's own Paste over an old key is cleaned too",
        (tester) async {
      final p =
          _Page(settings: _fresh()..keysByProvider['gemini'] = _geminiOther);
      await p.open(tester);
      await tester.enterText(_field, '"$_gemini"');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(_shown(tester), _gemini);
      expect(p.settings.apiKey, _gemini);
      expect(p.asked, [('gemini', _gemini)]);
    });

    testWidgets("that turns out to be another service's is not kept: not its "
        'first characters either', (tester) async {
      final p = _Page();
      await p.open(tester);
      await _type(tester, _claude);
      await tester.pump(const Duration(seconds: 2));
      expect(p.settings.apiKey, isEmpty);
      expect(p.asked, isEmpty);
      expect(find.text(_en.apiKeyOfOther('Claude')), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(p.settings.apiKey, isEmpty);
    });
  });

  group('nothing goes to a service nobody has allowed', () {
    testWidgets('Paste asks first; Allow checks the key, and the consent '
        'stays', (tester) async {
      _Clipboard(tester).text = _gemini;
      final p = _Page(settings: _fresh(allowed: false));
      await p.open(tester);
      await _tap(tester, _paste);
      expect(_question, findsOneWidget);
      expect(p.settings.apiKey, _gemini);
      expect(p.asked, isEmpty);
      await _tap(tester, _allow);
      expect(p.asked, [('gemini', _gemini)]);
      expect(p.settings.aiConsent, {aiConsentRoute('gemini', 'claude')});
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
    });

    for (final lang in ['en', 'zh']) {
      testWidgets('$lang: Not now keeps the key and sends nothing; the button '
          'asks again', (tester) async {
        final l = lookupAppLocalizations(Locale(lang));
        _Clipboard(tester).text = _gemini;
        final p = _Page(settings: _fresh(allowed: false));
        await p.open(tester, locale: Locale(lang));
        await _tap(tester, _paste);
        await _tap(tester, _notNow);
        expect(find.text(l.apiKeyNotAllowed('Gemini')), findsOneWidget);
        expect(find.text(l.aiConsentDeclined), findsNothing,
            reason: 'the line on the page says it');
        expect(p.settings.apiKey, _gemini);
        expect(p.settings.aiConsent, isEmpty);
        expect(p.asked, isEmpty);
        await _tap(tester, _checkKey);
        await _tap(tester, _notNow);
        expect(p.asked, isEmpty);
        await _tap(tester, _checkKey);
        await _tap(tester, _allow);
        expect(p.asked, [('gemini', _gemini)]);
        expect(find.text(l.apiKeyWorks), findsOneWidget);
      });
    }

    testWidgets("the keyboard's own Paste asks as well, and the answer is "
        'what the page then says', (tester) async {
      final p = _Page(settings: _fresh(allowed: false));
      await p.open(tester);
      await tester.showKeyboard(_field);
      await tester.enterText(_field, '"$_gemini"');
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(_question, findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      await _tap(tester, _allow);
      await tester.pump(const Duration(seconds: 1));
      expect(p.asked, [('gemini', _gemini)]);
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
    });

    testWidgets('a typed key: the question comes on Done, once',
        (tester) async {
      final p = _Page(settings: _fresh(allowed: false));
      await p.open(tester);
      await _type(tester, _gemini);
      await tester.pump(const Duration(seconds: 3));
      expect(_question, findsNothing, reason: 'not over the keyboard');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(_question, findsOneWidget);
      await _tap(tester, _notNow);
      await tester.pump(const Duration(seconds: 2));
      expect(_question, findsNothing);
      expect(_checkKey, findsOneWidget);
      expect(p.asked, isEmpty);
    });

    testWidgets('a typed key: a tap beside the field ends the edit, and the '
        'question comes without the keyboard', (tester) async {
      final p = _Page(settings: _fresh(allowed: false));
      await p.open(tester);
      await tester.showKeyboard(_field);
      await _type(tester, _gemini);
      await tester.tapAt(const Offset(195, 20));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_question, findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(_question, findsOneWidget);
      expect(p.asked, isEmpty);
    });

    testWidgets('a typed key: a tap that chooses another service asks nothing',
        (tester) async {
      final p = _Page(settings: _fresh(allowed: false));
      await p.open(tester, size: const Size(390, 1600));
      await tester.showKeyboard(_field);
      await _type(tester, _gemini);
      await tester.tap(find.byKey(const Key('providerChoice-openai')));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(p.settings.provider, 'openai');
      expect(p.settings.keysByProvider['gemini'], _gemini);
      expect(_question, findsNothing);
      expect(_status, findsNothing);
    });

    testWidgets('a typed key: Back leaves the page and asks nothing',
        (tester) async {
      final p = _Page(settings: _fresh(allowed: false));
      await p.open(tester);
      await tester.showKeyboard(_field);
      await _type(tester, _gemini);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(_question, findsNothing);
      expect(p.asked, isEmpty);
      expect(p.settings.apiKey, _gemini);
    });

    testWidgets('a look into the field of a saved key asks nothing',
        (tester) async {
      final p = _Page(
          settings: _fresh(allowed: false)
            ..keysByProvider['gemini'] = _gemini);
      await p.open(tester);
      await tester.showKeyboard(_field);
      await tester.tapAt(const Offset(195, 20));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(_question, findsNothing);
      expect(p.asked, isEmpty);
    });
  });

  group('the check', () {
    testWidgets('no answer in 20 seconds reads as no network, and a late one '
        'is dropped', (tester) async {
      _Clipboard(tester).text = _gemini;
      final p = _Page()..later = Completer();
      await p.open(tester);
      await tester.tap(_paste);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(_en.apiKeyChecking), findsOneWidget);
      await tester.pump(const Duration(seconds: 20));
      await tester.pumpAndSettle();
      expect(find.text(_en.apiKeySavedNotChecked), findsOneWidget);
      expect(find.text(_en.diagFixVpn), findsOneWidget);
      p.later!.complete(const KeyProbe(KeyProbeResult.rejected));
      await tester.pumpAndSettle();
      expect(find.text(_en.apiKeySavedNotChecked), findsOneWidget);
      expect(find.byKey(const Key('apiKeyRetry')), findsOneWidget);
    });

    for (final (result, asksAgain) in [
      (KeyProbeResult.ok, true),
      (KeyProbeResult.outOfCredit, true),
      (KeyProbeResult.rateLimited, true),
      (KeyProbeResult.unclear, true),
      (KeyProbeResult.rejected, false),
      (KeyProbeResult.regionBlocked, false),
      (KeyProbeResult.accountBlocked, false),
    ]) {
      testWidgets('after ${result.name}, another model '
          '${asksAgain ? 'is asked about' : 'changes nothing'}',
          (tester) async {
        _Clipboard(tester).text = _gemini;
        final p = _Page(answer: KeyProbe(result));
        await p.open(tester, size: const Size(390, 1600));
        await _tap(tester, _paste);
        await _tap(tester, find.byKey(const Key('modelPicker')));
        final (_, other) = kKnownModels['gemini']!
            .firstWhere((m) => m.$1 != p.settings.model);
        await tester.tap(find.text(modelChoiceLabel(_en, other)).last);
        await tester.pumpAndSettle();
        expect(p.asked, hasLength(asksAgain ? 2 : 1));
      });
    }

    testWidgets('Qwen: a model that is not open to the key, then another one: '
        'that one is asked about', (tester) async {
      _Clipboard(tester).text = _shared;
      final p = _Page(
          settings: _fresh(provider: 'qwen'),
          answer: const KeyProbe(KeyProbeResult.accountBlocked,
              message: 'Qwen does not let this account use the model yet: '
                  "activate it in the provider's console."));
      await p.open(tester, size: const Size(390, 1600));
      await _tap(tester, _paste);
      expect(find.text(_en.errBadModelQwen), findsOneWidget);
      p.answer = const KeyProbe(KeyProbeResult.ok);
      await _tap(tester, find.byKey(const Key('modelPicker')));
      final (_, other) =
          kKnownModels['qwen']!.firstWhere((m) => m.$1 != p.settings.model);
      await tester.tap(find.text(modelChoiceLabel(_en, other)).last);
      await tester.pumpAndSettle();
      expect(p.asked, hasLength(2));
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
    });

    testWidgets('a key already saved is not asked about by opening the page',
        (tester) async {
      final p = _Page(settings: _fresh()..keysByProvider['gemini'] = _gemini);
      await p.open(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(p.asked, isEmpty);
      expect(_status, findsNothing);
      expect(_paste, findsNothing);
    });

    testWidgets('is shown while it runs, holds nothing up, and an answer '
        'about a key that is gone is dropped', (tester) async {
      _Clipboard(tester).text = _gemini;
      final p = _Page()..later = Completer();
      await p.open(tester);
      await tester.tap(_paste);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(_en.apiKeyChecking), findsOneWidget);
      expect(p.settings.apiKey, _gemini, reason: 'saved before the answer');

      await tester.enterText(_field, '');
      await tester.pump();
      expect(_status, findsNothing);
      p.later!.complete(const KeyProbe(KeyProbeResult.ok));
      await tester.pumpAndSettle();
      expect(_status, findsNothing);
      expect(p.settings.credentialsProvenCalls, isEmpty);
    });

    testWidgets('the page can be left while it runs', (tester) async {
      _Clipboard(tester).text = _gemini;
      final p = _Page()..later = Completer();
      await p.open(tester);
      await tester.tap(_paste);
      // The answer's line comes into view first; a list that moves takes no
      // tap.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(p.asked, hasLength(1));
      await tester.pageBack();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('home'), findsOneWidget);
      p.later!.complete(const KeyProbe(KeyProbeResult.rejected));
      await tester.pumpAndSettle();
      expect(p.settings.apiKey, _gemini);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no network: the key is saved, and Retry asks again',
        (tester) async {
      _Clipboard(tester).text = _gemini;
      final p = _Page(
          answer: const KeyProbe(KeyProbeResult.rateLimited,
              message: 'Gemini network or service trouble — try again.'));
      await p.open(tester);
      await _tap(tester, _paste);
      expect(find.text(_en.apiKeySavedNotChecked), findsOneWidget);
      expect(p.settings.apiKey, _gemini);
      p.answer = const KeyProbe(KeyProbeResult.ok);
      await _tap(tester, find.byKey(const Key('apiKeyRetry')));
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
      expect(p.asked, hasLength(2));
    });

    testWidgets('a model the service does not have: another one is asked '
        'about at once', (tester) async {
      _Clipboard(tester).text = _gemini;
      final p = _Page(answer: const KeyProbe(KeyProbeResult.modelNotFound));
      await p.open(tester, size: const Size(390, 1600));
      await _tap(tester, _paste);
      expect(find.text(_en.apiKeyPickModel), findsOneWidget);
      p.answer = const KeyProbe(KeyProbeResult.ok);
      await _tap(tester, find.byKey(const Key('modelPicker')));
      final (_, other) = kKnownModels['gemini']!
          .firstWhere((m) => m.$1 != p.settings.model);
      await tester.tap(find.text(modelChoiceLabel(_en, other)).last);
      await tester.pumpAndSettle();
      expect(p.asked, hasLength(2));
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
    });

    testWidgets('another service in use: nothing is said about the key of '
        'the one before', (tester) async {
      _Clipboard(tester).text = _gemini;
      final p = _Page();
      await p.open(tester, size: const Size(390, 1600));
      await _tap(tester, _paste);
      expect(_status, findsOneWidget);
      await _tap(tester, find.byKey(const Key('providerChoice-openai')));
      expect(_status, findsNothing);
      expect(_paste, findsOneWidget);
    });

    testWidgets('a screen reader hears the answer', (tester) async {
      final handle = tester.ensureSemantics();
      _Clipboard(tester).text = _gemini;
      final p = _Page();
      await p.open(tester);
      await _tap(tester, _paste);
      final node = tester.getSemantics(find.text(_en.apiKeyWorks));
      expect(node.flagsCollection.isLiveRegion, isTrue);
      expect(node.label, contains(_en.apiKeyWorks));
      expect(node.label, contains(_en.apiKeyWorksNext));
      handle.dispose();
    });
  });

  group('a saved key the service refused before, for a photo or words', () {
    FakeSettings refused({bool allowed = true}) => _fresh(allowed: allowed)
      ..apiKey = _gemini
      ..activeKeyRefused = true;

    for (final (lang, size) in [
      ('en', const Size(390, 844)),
      ('zh', const Size(320, 568)),
    ]) {
      testWidgets('$lang: is named as refused when the page opens, in view, '
          'and nothing is sent', (tester) async {
        final l = lookupAppLocalizations(Locale(lang));
        final page = _Page(settings: refused());
        await page.open(tester, locale: Locale(lang), size: size);
        expect(_status, findsOneWidget);
        expect(find.textContaining(l.apiKeyRefusedFix), findsOneWidget);
        expect(tester.getRect(_status).bottom,
            lessThanOrEqualTo(size.height - 34));
        expect(page.asked, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Paste takes the new one', (tester) async {
      final clipboard = _Clipboard(tester)..text = _geminiOther;
      final page = _Page(settings: refused());
      await page.open(tester);
      expect(clipboard.reads, 0);
      await _tap(tester, find.byKey(const Key('apiKeyPasteAgain')));
      expect(page.asked, [('gemini', _geminiOther)]);
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
    });

    testWidgets('Check the key asks again: it can have been put right at the '
        'service', (tester) async {
      final page = _Page(settings: refused());
      await page.open(tester);
      await _tap(tester, _checkKey);
      expect(page.asked, [('gemini', _gemini)]);
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
    });

    testWidgets('after Stop Sharing, Check the key asks first', (tester) async {
      final page = _Page(settings: refused(allowed: false));
      await page.open(tester);
      await _tap(tester, _checkKey);
      expect(_question, findsOneWidget);
      expect(page.asked, isEmpty);
      await _tap(tester, _notNow);
      expect(page.asked, isEmpty);
    });

    testWidgets('a key no request can carry says so', (tester) async {
      final page = _Page(settings: _fresh()..apiKey = '$_gemini\u200B');
      await page.open(tester);
      expect(find.text(_en.errKeyUnsendable), findsOneWidget);
      expect(page.asked, isEmpty);
    });

    testWidgets('AI Provider, one page before, names it too, until it works',
        (tester) async {
      final settings = refused();
      final analyzer = FakeAnalyzer()
        ..onProbeKey = (_) async {
          settings.activeKeyRefused = false; // As the app's own does.
          return const KeyProbe(KeyProbeResult.ok);
        };
      await pumpApp(tester,
          ProviderSettingsPage(settings: settings, analyzer: analyzer));
      final row = find.byKey(const Key('apiKeyTypeRow'));
      Finder inRow(Finder what) => find.descendant(of: row, matching: what);
      expect(inRow(find.text(_en.apiKeyRefused('Gemini'))), findsOneWidget);
      expect(inRow(find.byIcon(Icons.check)), findsNothing);

      await _tap(tester, row);
      await _tap(tester, _checkKey);
      expect(find.text(_en.apiKeyWorks), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inRow(find.text(_en.apiKeyRefused('Gemini'))), findsNothing);
      expect(inRow(find.byIcon(Icons.check)), findsOneWidget);
    });

    testWidgets('one that was not: nothing is said', (tester) async {
      final page = _Page(settings: _fresh()..apiKey = _gemini);
      await page.open(tester);
      expect(_status, findsNothing);
    });
  });

  test('every answer has its own words, and a way on where there is one', () {
    KeyVerdict say(KeyProbeResult result,
            {String? message, String provider = 'gemini', bool keeps = false}) =>
        keyVerdict(_en,
            provider: provider,
            model: 'm-1',
            probe: KeyProbe(result, message: message),
            keepsPhotos: keeps);
    void expectSaid(KeyVerdict v, KeyNews news, String title,
        {String? detail, KeyStep? step}) {
      expect((v.news, v.title, v.detail, v.step), (news, title, detail, step));
    }

    expectSaid(say(KeyProbeResult.ok), KeyNews.good, _en.apiKeyWorks,
        detail: _en.apiKeyWorksNext, step: KeyStep.done);
    expectSaid(say(KeyProbeResult.rejected), KeyNews.bad,
        _en.apiKeyRefused('Gemini'),
        detail: _en.apiKeyRefusedFix, step: KeyStep.paste);
    expectSaid(
        say(KeyProbeResult.rejected,
            message:
                apiKeyUnsendableMessage('Gemini', apiKeySites['gemini']!)),
        KeyNews.bad,
        _en.errKeyUnsendable,
        step: KeyStep.paste);
    expectSaid(say(KeyProbeResult.outOfCredit, message: 'no credit'),
        KeyNews.wait, _en.diagOutOfCredit,
        detail: _en.diagFixTopUp, step: KeyStep.retry);
    // What helps is not the same everywhere: a free amount that never comes
    // back, a free model, or money only.
    for (final (provider, fix) in [
      ('qwen', _en.diagFixTopUpMainland),
      ('glm', _en.diagFixTopUpGlm),
      ('doubao', _en.diagFixTopUpConsole),
      ('deepseek', _en.diagFixTopUpConsole),
      ('openai', _en.diagFixTopUp),
    ]) {
      expectSaid(
          say(KeyProbeResult.outOfCredit,
              message: 'no credit', provider: provider),
          KeyNews.wait,
          _en.diagOutOfCredit,
          detail: fix,
          step: KeyStep.retry);
    }
    expectSaid(say(KeyProbeResult.accountBlocked, provider: 'doubao'),
        KeyNews.wait, _en.apiKeyModelNotActivated,
        detail: _en.apiKeyActivateDoubao, step: KeyStep.retry);
    expectSaid(say(KeyProbeResult.rateLimited, message: 'HTTP 429'),
        KeyNews.wait, _en.diagRateLimited,
        step: KeyStep.retry);
    const noNetwork = 'network or service';
    // Reached, and in trouble itself: neither a VPN nor the connection.
    for (final provider in ['gemini', 'qwen']) {
      final v = keyVerdict(_en,
          provider: provider,
          model: 'm-1',
          probe: const KeyProbe(KeyProbeResult.rateLimited,
              message: noNetwork, serviceDown: true),
          keepsPhotos: false);
      expectSaid(v, KeyNews.wait, _en.apiKeySavedNotChecked,
          detail: _en.apiKeyServiceDown(providerLabel(provider)),
          step: KeyStep.retry);
    }
    expectSaid(say(KeyProbeResult.rateLimited, message: noNetwork),
        KeyNews.wait, _en.apiKeySavedNotChecked,
        detail: _en.diagFixVpn, step: KeyStep.retry);
    expectSaid(
        say(KeyProbeResult.rateLimited, message: noNetwork, provider: 'qwen'),
        KeyNews.wait,
        _en.apiKeySavedNotChecked,
        detail: _en.diagFixNetwork,
        step: KeyStep.retry);
    expectSaid(say(KeyProbeResult.modelNotFound), KeyNews.wait,
        _en.diagModelNotFound('m-1'),
        detail: _en.apiKeyPickModel);
    expectSaid(
        say(KeyProbeResult.modelNotFound,
            message: 'Gemini model not found in the free tier — choose '
                'another model in Settings, or turn on billing in Google AI '
                'Studio.'),
        KeyNews.wait,
        _en.errModelNotFree,
        detail: _en.apiKeyPickModel);
    expectSaid(say(KeyProbeResult.regionBlocked), KeyNews.bad,
        _en.errRegionBlocked('Gemini'),
        step: KeyStep.retry);
    expectSaid(say(KeyProbeResult.accountBlocked), KeyNews.bad,
        _en.errProjectBlocked,
        step: KeyStep.retry);
    expectSaid(say(KeyProbeResult.unclear, message: 'HTTP 418'), KeyNews.wait,
        _en.apiKeySavedNotChecked,
        detail: 'HTTP 418', step: KeyStep.retry);
  });

  testWidgets('the mainland edition keeps its page: no button, no Paste, no '
      'check, and the text that names the place', (tester) async {
    debugMainlandEditionReleasedOverride = true;
    mainlandStoreAnswer = true;
    addTearDown(() {
      debugMainlandEditionReleasedOverride = null;
      mainlandStoreAnswer = null;
    });
    final clipboard = _Clipboard(tester)..text = _gemini;
    final p = _Page(settings: _fresh(provider: 'qwen'));
    await p.open(tester);
    expect(mainlandEdition, isTrue);
    expect(_get, findsNothing);
    expect(_paste, findsNothing);
    expect(find.byKey(const Key('apiKeyReplace')), findsNothing);
    expect(find.byKey(const Key('apiKeyVisibility')), findsOneWidget);
    expect(find.text(_en.apiKeyFooterQwenMainland), findsOneWidget);
    await tester.enterText(_field, _claude);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 2));
    expect(p.settings.apiKey, _claude, reason: 'no other service is named');
    await tester.enterText(_field, '');
    await tester.enterText(_field, 'DASHSCOPE_API_KEY=$_shared');
    await tester.pump(const Duration(seconds: 2));
    expect(_shown(tester), _shared, reason: 'what was copied with it is off');
    expect(p.settings.apiKey, _shared);
    expect(_status, findsNothing);
    expect(p.asked, isEmpty);
    expect(clipboard.reads, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}

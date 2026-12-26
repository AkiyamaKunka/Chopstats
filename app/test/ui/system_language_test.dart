// The app's language on 'system' (the default) is one answer everywhere
// (hunt r2setup-1). MaterialApp picks the UI's language over the phone's
// WHOLE list of preferred languages, so a phone set to [日本語, 简体中文]
// gets the Chinese app. The app's own 'system' readers looked at the FIRST
// language only, took that phone for an English one, and inside the
// Chinese app the AI named meals in English (no lang: zh to the server),
// the snackbars, notifications and chat replies were English, and on the
// iPhone Chinese text got Apple's Latin tracking. Every reader now asks
// core/app_locales.dart systemAppLanguage, which uses MaterialApp's own
// rule; the pins below hold them together.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/app_locales.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/coach_strings.dart' show localizationsFor;
import 'package:calorie_tracker/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart'
    show MemoryKeyStore, serverSettings;
import 'fakes.dart';

Locale _l(String language, {String? script, String? country}) =>
    Locale.fromSubtags(
        languageCode: language, scriptCode: script, countryCode: country);

final _zhHansCN = _l('zh', script: 'Hans', country: 'CN');
final _enUS = _l('en', country: 'US');
final _jaJP = _l('ja', country: 'JP');

/// Phones whose first language the app does not have, with Chinese ahead
/// of English: the UI is Chinese, and so is everything else now.
final _chineseSecond = <String, List<Locale>>{
  'ja-JP, zh-Hans-CN': [_jaJP, _zhHansCN],
  'ko-KR, zh-Hans-CN': [_l('ko', country: 'KR'), _zhHansCN],
  'de-DE, zh-Hans-CN, en-US': [_l('de', country: 'DE'), _zhHansCN, _enUS],
  'ms-MY, zh-Hans-MY': [
    _l('ms', country: 'MY'),
    _l('zh', script: 'Hans', country: 'MY'),
  ],
};

/// Phones whose answer does not change.
final _unchanged = <String, (List<Locale>, String)>{
  'en-US, zh-Hans-CN': ([_enUS, _zhHansCN], 'en'),
  'zh-Hans-CN, en-US': ([_zhHansCN, _enUS], 'zh'),
  'zh-Hant-TW': ([_l('zh', script: 'Hant', country: 'TW')], 'zh'),
  'ja-JP, en-US, zh-Hans-CN': ([_jaJP, _enUS, _zhHansCN], 'en'),
  'ja-JP': ([_jaJP], 'en'),
};

/// Every phone above, and one whose answer comes from Flutter's rule
/// rather than "the first language the app has": a bare 'en' after
/// Chinese is an exact match, which MaterialApp takes (English).
Map<String, List<Locale>> get _phones => {
      for (final e in _chineseSecond.entries) e.key: e.value,
      for (final e in _unchanged.entries) e.key: e.value.$1,
      'ja-JP, zh-Hans-CN, en': [_jaJP, _zhHansCN, const Locale('en')],
    };

/// The app's own reader of the phone's languages, pointed at the test's
/// dispatcher (PlatformDispatcher.instance ignores a widget test's
/// locales), for the rest of the test.
void _readTestLocales(WidgetTester tester) {
  final real = phoneLocales;
  phoneLocales = () => tester.platformDispatcher.locales;
  addTearDown(() => phoneLocales = real);
}

/// Real settings on 'system', the default after install.
Future<AppSettings> _systemSettings() async {
  SharedPreferences.setMockInitialValues({});
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: MemoryKeyStore());
  expect(s.appLanguage, 'system');
  return s;
}

void main() {
  test("systemAppLanguage: a phone's later Chinese counts when the first "
      'language is one the app lacks', () {
    for (final e in _chineseSecond.entries) {
      expect(systemAppLanguage(e.value), 'zh', reason: e.key);
    }
  });

  test('systemAppLanguage: every other phone keeps its answer', () {
    for (final e in _unchanged.entries) {
      expect(systemAppLanguage(e.value.$1), e.value.$2, reason: e.key);
    }
    expect(systemAppLanguage(const []), 'en', reason: 'no languages at all');
  });

  test("systemAppLanguage chooses from the app's languages, the ARB files'",
      () {
    expect(appSupportedLocales, AppLocalizations.supportedLocales);
  });

  // The agreement pin: for each phone, the UI MaterialApp shows, the
  // helper, the meal names' language, the headless strings and the theme
  // say the same language. iPhone: there the Chinese theme differs (no
  // Latin tracking), so the theme's answer can be read.
  testWidgets(
      "on 'system', every reader says the language the UI shows",
      (tester) async {
    _readTestLocales(tester);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final settings = await _systemSettings();
    for (final e in _phones.entries) {
      tester.platformDispatcher.localesTestValue = e.value;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
          CalorieTrackerApp(services: makeServices(settings: FakeSettings())));
      await tester.pumpAndSettle();
      // MaterialApp chooses from the same languages as the helper.
      expect(tester.widget<MaterialApp>(find.byType(MaterialApp))
          .supportedLocales, appSupportedLocales);
      final ctx = tester.element(find.byType(HomeShell));
      final ui = Localizations.localeOf(ctx).languageCode;
      expect(systemAppLanguage(e.value), ui, reason: e.key);
      expect(settings.repliesInChinese, ui == 'zh',
          reason: '${e.key}: meal names and the server\'s lang');
      expect(localizationsFor('system').localeName, ui,
          reason: '${e.key}: snackbars, notifications, chat replies');
      expect(
          Theme.of(ctx).textTheme.bodyLarge!.letterSpacing,
          AppTheme.build(Brightness.light, cjk: ui == 'zh')
              .textTheme
              .bodyLarge!
              .letterSpacing,
          reason: '${e.key}: the theme of the language shown');
    }
    // The theme check means something: the two languages differ there.
    expect(
        AppTheme.build(Brightness.light, cjk: true).textTheme.bodyLarge!
            .letterSpacing,
        isNot(AppTheme.build(Brightness.light).textTheme.bodyLarge!
            .letterSpacing));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
      'phone [ja-JP, zh-Hans-CN] on the iPhone: the Chinese UI is themed as '
      'the Chinese picked in Settings is', (tester) async {
    tester.platformDispatcher.localesTestValue = [_jaJP, _zhHansCN];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(
        CalorieTrackerApp(services: makeServices(settings: FakeSettings())));
    await tester.pumpAndSettle();
    final ctx = tester.element(find.text('今天').first);
    expect(Localizations.localeOf(ctx).languageCode, 'zh');
    final spacing = Theme.of(ctx).textTheme.bodyLarge!.letterSpacing;

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(CalorieTrackerApp(
        services: makeServices(settings: FakeSettings()..appLanguage = 'zh')));
    await tester.pumpAndSettle();
    expect(
        Theme.of(tester.element(find.text('今天').first))
            .textTheme
            .bodyLarge!
            .letterSpacing,
        spacing);
    expect(spacing, 0, reason: 'Chinese text takes no Latin tracking');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  group("the server is asked for Chinese meal names on 'system'", () {
    Future<Map<String, dynamic>> photoBody(List<Locale> phone) async {
      final real = phoneLocales;
      phoneLocales = () => phone;
      addTearDown(() => phoneLocales = real);
      final s = await serverSettings(); // 'system', the default
      final sent = <http.Request>[];
      final a = ServerAnalyzer(s,
          normalizer: (b) async => b,
          sleep: (_) async {},
          client: MockClient((r) async {
            sent.add(r);
            return http.Response(
                jsonEncode({
                  'ok': true,
                  'analysis': {
                    'is_food': true,
                    'meal_description': 'Noodles',
                    'total_calories': 500,
                    'food_items': [
                      {'name': 'Noodles', 'estimated_calories': 500}
                    ],
                  },
                  'analyzed_by': 'claude',
                }),
                200);
          }));
      await a.analyzePhoto(Uint8List.fromList([1, 2, 3, 4]));
      return jsonDecode(sent.single.body) as Map<String, dynamic>;
    }

    test('[ja-JP, zh-Hans-CN]: the Chinese app sends lang: zh', () async {
      expect((await photoBody([_jaJP, _zhHansCN]))['lang'], 'zh');
    });

    test('[en-US, zh-Hans-CN]: the English app sends no lang', () async {
      expect((await photoBody([_enUS, _zhHansCN])).containsKey('lang'),
          isFalse);
    });
  });

  // No AppLocalizations exists yet when startup fails: the screen's two
  // lines and its title follow the phone's languages by the same rule.
  testWidgets('the startup error screen speaks the language the app would',
      (tester) async {
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    tester.platformDispatcher.localesTestValue = [_jaJP, _zhHansCN];
    await tester.pumpWidget(StartupErrorApp(error: 'x', onRetry: () async {}));
    expect(find.text('动筷日记无法启动。'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(tester.widget<Title>(find.byType(Title)).title, '动筷日记');

    await tester.pumpWidget(const SizedBox.shrink());
    tester.platformDispatcher.localesTestValue = [_enUS, _zhHansCN];
    await tester.pumpWidget(StartupErrorApp(error: 'x', onRetry: () async {}));
    expect(find.text('Chopstats could not start.'), findsOneWidget);
    expect(tester.widget<Title>(find.byType(Title)).title, 'Chopstats');
  });

  // Nothing in the app reads the phone's FIRST language as the app's: the
  // dispatcher's `locale` (the first of `locales`) is the reading that
  // disagreed with the UI. Language choices go through systemAppLanguage;
  // reading `locales` stays free (the background engine's first locale on
  // Android, which is the app's own language there; the phone's regions).
  test("no reader of the app's language takes the phone's first language",
      () {
    final first = RegExp(
        r'(platformDispatcher|PlatformDispatcher\.instance|window)\s*'
        r'\.\s*locale\b');
    var root = Directory.current;
    while (!File('${root.path}/pubspec.yaml').existsSync()) {
      root = root.parent;
    }
    final found = <String>[];
    for (final f in Directory('${root.path}/lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final code = lines[i].split('//').first;
        if (first.hasMatch(code)) found.add('${f.path}:${i + 1}');
      }
    }
    expect(found, isEmpty);
  });
}

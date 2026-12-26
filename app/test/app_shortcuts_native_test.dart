/// The app icon's shortcuts on the phones' side: what the native files say,
/// as no test here can press an icon. The three are the ones Dart knows
/// (services/app_shortcuts.dart), in the words of the Log button's sheet, on
/// both phones, and Android's never start MainActivity by themselves. The
/// native code has its own tests (RunnerTests.swift ShortcutsPluginTests,
/// PickedShortcutTest.kt); the channel is in native_channel_parity_test.dart.
library;

import 'dart:io';

import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/app_shortcuts.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import 'support/source_code.dart';

const _res = 'android/app/src/main/res';
const _kotlin =
    'android/app/src/main/kotlin/dev/calorietracker/calorie_tracker';

final _ids = [for (final s in AppShortcut.values) s.name];

/// [xml] without its comments.
String _xml(String path) => squeezed(
    appSource(path).replaceAll(RegExp(r'<!--.*?-->', dotAll: true), ''));

/// The words of each shortcut in an InfoPlist.strings, by the English ones
/// that Info.plist has.
Map<String, String> _iosWords(String lproj) => {
      for (final m in RegExp(r'^"([^"]+)" = "([^"]+)";', multiLine: true)
          .allMatches(appSource('ios/Runner/$lproj/InfoPlist.strings')))
        m.group(1)!: m.group(2)!,
    };

/// The strings of an Android values folder, by name.
Map<String, String> _androidWords(String folder) => {
      for (final m in RegExp(r'<string name="(\w+)">([^<]*)</string>')
          .allMatches(_xml('$_res/$folder/strings.xml')))
        m.group(1)!: m.group(2)!,
    };

/// The value of [key] in each quick action of Info.plist.
List<String> _actions(String key) {
  final plist = _xml('ios/Runner/Info.plist');
  final from = plist.indexOf('<key>UIApplicationShortcutItems</key>');
  expect(from, isNonNegative);
  final list = plist.substring(from, plist.indexOf('</array>', from));
  return [
    for (final m
        in RegExp('<key>$key</key> ?<string>([^<]*)</string>').allMatches(list))
      m.group(1)!,
  ];
}

void main() {
  test('both phones have the three Dart knows, in one order', () {
    expect(_actions('UIApplicationShortcutItemType'), _ids);
    final xml = _xml('$_res/xml/shortcuts.xml');
    expect([
      for (final m in RegExp(r'android:shortcutId="(\w+)"').allMatches(xml))
        m.group(1),
    ], _ids);
    expect([
      for (final m in RegExp(
              r'<extra android:name="shortcut" android:value="(\w+)" />')
          .allMatches(xml))
        m.group(1),
    ], _ids, reason: 'what ShortcutActivity reads');
    expect('<shortcut '.allMatches(xml), hasLength(_ids.length));
    expect(
        codeOf(appSource('$_kotlin/ShortcutActivity.kt')),
        contains('getStringExtra("shortcut")'));
  });

  test('their words: the same on both phones, and those of the pages they '
      'open', () {
    final titles = _actions('UIApplicationShortcutItemTitle');
    expect(titles, hasLength(3));
    for (final (language, lproj, folders) in [
      ('en', 'en.lproj', ['values']),
      // A phone in Traditional Chinese has the label's folder of its own.
      ('zh', 'zh-Hans.lproj', ['values-zh', 'values-b+zh+Hant']),
    ]) {
      final l = lookupAppLocalizations(Locale(language));
      final words = _iosWords(lproj);
      final ios = [for (final title in titles) words[title]];
      // Shorter than the sheet's "From recent photos", which has "Log a
      // meal" above it.
      expect(ios, [
        language == 'en' ? 'Log a photo' : '选照片记录',
        l.addDescribe,
        l.addUsual,
      ]);
      if (language == 'en') expect(ios, titles, reason: 'also with no strings');
      for (final folder in folders) {
        final android = _androidWords(folder);
        expect([for (final id in _ids) android['shortcut_$id']], ios,
            reason: folder);
      }
      for (final word in ios) {
        // Android's guide: 10 characters for the short label, which the
        // home screens cut much later than that; none is a sentence.
        expect(word!.length, lessThanOrEqualTo(15), reason: word);
      }
    }
    expect(_xml('$_res/xml/shortcuts.xml'), isNot(contains('LongLabel')));
  });

  test('their icons: symbols the oldest iOS of the app has, and drawings of '
      'our own', () {
    // iOS 13 and 14; the app needs 15. An unknown name shows no icon.
    expect(_actions('UIApplicationShortcutItemIconSymbolName'), [
      'photo.on.rectangle',
      'square.and.pencil',
      'clock.arrow.circlepath',
    ]);
    final xml = _xml('$_res/xml/shortcuts.xml');
    for (final id in _ids) {
      expect(xml, contains('android:icon="@drawable/ic_shortcut_$id"'));
      expect(xml, contains('android:shortcutShortLabel="@string/shortcut_$id"'));
      final drawing = _xml('$_res/drawable/ic_shortcut_$id.xml');
      expect(drawing, contains('android:width="48dp" android:height="48dp"'));
    }
  });

  test('iOS: the plugin is built into Runner, and has a scene to listen to',
      () {
    final project = appSource('ios/Runner.xcodeproj/project.pbxproj');
    expect('ShortcutsPlugin.swift in Sources'.allMatches(project),
        hasLength(2));
    expect('path = ShortcutsPlugin.swift;'.allMatches(project), hasLength(1));
    final plugin =
        squeezed(codeOf(appSource('ios/Runner/ShortcutsPlugin.swift')));
    expect(plugin, contains('registrar.addSceneDelegate(plugin)'));
    expect(plugin, contains('connectionOptions?.shortcutItem'));
    expect(squeezed(codeOf(appSource('ios/Runner/SceneDelegate.swift'))),
        contains('class SceneDelegate: FlutterSceneDelegate'),
        reason: 'which hands both calls on to the plugins');
  });

  // Android starts a shortcut of the file with FLAG_ACTIVITY_CLEAR_TASK
  // (developer.android.com, "Manage shortcuts"): MainActivity there would be
  // finished, and its engine with everything typed, at every use.
  test('Android: they start an activity of their own, never MainActivity', () {
    final xml = _xml('$_res/xml/shortcuts.xml');
    expect(
        'android:targetClass='
                '"dev.calorietracker.calorie_tracker.ShortcutActivity"'
            .allMatches(xml),
        hasLength(3));
    expect('android:targetClass='.allMatches(xml), hasLength(3));
    expect(
        'android:targetPackage="dev.calorietracker.calorie_tracker"'
            .allMatches(xml),
        hasLength(3));
    expect(appSource('android/app/build.gradle.kts'),
        contains('applicationId = "dev.calorietracker.calorie_tracker"'));

    final manifest = _xml('android/app/src/main/AndroidManifest.xml');
    final activity = RegExp(r'<activity android:name="\.ShortcutActivity"[^>]*>')
        .firstMatch(manifest)!
        .group(0)!;
    // Not in MainActivity's task, which the start would clear; no other app
    // starts it; and it has no window to flash.
    expect(activity, contains('android:taskAffinity=""'));
    expect(activity, contains('android:exported="false"'));
    expect(activity, contains('android:excludeFromRecents="true"'));
    expect(activity,
        contains('android:theme="@android:style/Theme.NoDisplay"'));
    expect(activity, isNot(contains('launchMode')));
    // The list hangs on the activity the home screen shows.
    final main = manifest.substring(
        manifest.indexOf('android:name=".MainActivity"'),
        manifest.indexOf('</activity>'));
    expect(
        main,
        contains('<meta-data android:name="android.app.shortcuts" '
            'android:resource="@xml/shortcuts" />'));
  });

  // Theme.NoDisplay must finish before onResume, or Android stops the app.
  test('Android: it notes the shortcut, brings MainActivity up as it is, and '
      'is gone', () {
    final code = squeezed(codeOf(appSource('$_kotlin/ShortcutActivity.kt')));
    expect(
        code,
        contains('super.onCreate(savedInstanceState) '
            'PickedShortcut.pick(intent?.getStringExtra("shortcut")) '
            'startActivity( Intent(Intent.ACTION_MAIN) '
            '.setClass(this, MainActivity::class.java) '
            '.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), ) finish() }'));
    expect(code, isNot(contains('CLEAR')));
    expect(code, isNot(contains('putExtra')),
        reason: 'MainActivity is exported: nothing in its intent is trusted');
    final main = squeezed(codeOf(appSource('$_kotlin/MainActivity.kt')));
    expect(main, contains('"take" -> result.success(PickedShortcut.take())'));
    expect('PickedShortcut'.allMatches(main), hasLength(2));
    // The file name is not in main's code path by accident.
    expect(File('${appRoot().path}/android/app/src/test/kotlin/dev/'
            'calorietracker/calorie_tracker/PickedShortcutTest.kt')
        .existsSync(), isTrue);
  });
}

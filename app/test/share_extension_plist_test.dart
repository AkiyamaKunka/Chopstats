// The share extension links Photos.framework (receive_sharing_intent's
// PHAsset lookup, compiled statically into the appex through SPM), and App
// Store Connect's purpose-string scan (ITMS-90683) runs per bundle — so the
// extension carries Runner's NSPhotoLibraryUsageDescription too, in both
// languages (release finding T-TC-1). The extension never asks at runtime.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _appRoot() {
  var dir = Directory.current;
  while (!File('${dir.path}/pubspec.yaml').existsSync()) {
    dir = dir.parent;
  }
  return dir;
}

String? _plistString(String plist, String key) => RegExp(
        '<key>${RegExp.escape(key)}</key>\\s*<string>([^<]*)</string>')
    .firstMatch(plist)
    ?.group(1);

String? _stringsValue(String strings, String key) =>
    RegExp('"${RegExp.escape(key)}"\\s*=\\s*"([^"]*)";')
        .firstMatch(strings)
        ?.group(1);

void main() {
  final ios = '${_appRoot().path}/ios';
  const key = 'NSPhotoLibraryUsageDescription';

  // The share sheet offers Chopstats for this many photos at once. More than
  // one needs the extension's own page: the plugin's gave up or lost photos
  // of a share of several.
  test('Chopstats is offered for a share of up to 10 photos', () {
    final ext = File('$ios/ShareExtension/Info.plist').readAsStringSync();
    expect(
        RegExp('<key>NSExtensionActivationSupportsImageWithMaxCount</key>'
                r'\s*<integer>(\d+)</integer>')
            .firstMatch(ext)
            ?.group(1),
        '10');
    expect(
        File('$ios/ShareExtension/ShareViewController.swift')
            .readAsStringSync(),
        contains('class ShareViewController: UIViewController {'));
  });

  // Without it iOS offers the extension only when it takes everything that is
  // shared: one video among the photos, and Chopstats was missing.
  test('and also when something else is shared with the photos', () {
    final ext = File('$ios/ShareExtension/Info.plist').readAsStringSync();
    expect(
        RegExp('<key>NSExtensionActivationDictionaryVersion</key>'
                r'\s*<integer>(\d+)</integer>')
            .firstMatch(ext)
            ?.group(1),
        '2');
  });

  test('the share extension has the photo purpose string, same as Runner',
      () {
    final runner = File('$ios/Runner/Info.plist').readAsStringSync();
    final ext = File('$ios/ShareExtension/Info.plist').readAsStringSync();
    final runnerText = _plistString(runner, key);
    expect(runnerText, isNotNull);
    expect(_plistString(ext, key), runnerText);
  });

  test('and its localized copies match Runner\'s, per language', () {
    for (final lang in ['en', 'zh-Hans']) {
      final runner =
          File('$ios/Runner/$lang.lproj/InfoPlist.strings').readAsStringSync();
      final ext = File('$ios/ShareExtension/$lang.lproj/InfoPlist.strings')
          .readAsStringSync();
      final runnerText = _stringsValue(runner, key);
      expect(runnerText, isNotNull, reason: lang);
      expect(_stringsValue(ext, key), runnerText, reason: lang);
    }
  });
}

// The mainland edition's gate (core/mainland_edition.dart). It is off in
// every build until it is released, and from then on only an iPhone whose
// App Store country is mainland China has it.
import 'dart:io';

import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart'
    show AiProvider;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/source_code.dart';

void main() {
  tearDown(() {
    debugMainlandEditionOverride = null;
    debugMainlandEditionReleasedOverride = null;
    debugDefaultTargetPlatformOverride = null;
    mainlandStoreAnswer = null;
  });

  test('released only together with its filing number', () {
    expect(mainlandEditionReleased, mainlandFilingNumber.isNotEmpty,
        reason: 'the number the mainland asks an app to show comes first, '
            'and the edition is turned on with it');
  });

  test('not released: off on every phone, and the App Store is not asked', () {
    debugMainlandEditionReleasedOverride = false;
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      for (final answer in [null, false, true]) {
        mainlandStoreAnswer = answer;
        expect(mainlandEdition, isFalse, reason: '$platform, $answer');
        expect(asksAppStoreCountry, isFalse, reason: '$platform');
      }
    }
  });

  test('released: an iPhone goes by the App Store, and no answer is no', () {
    debugMainlandEditionReleasedOverride = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(asksAppStoreCountry, isTrue);
    expect(mainlandEdition, isFalse);
    mainlandStoreAnswer = true;
    expect(mainlandEdition, isTrue);
    mainlandStoreAnswer = false;
    expect(mainlandEdition, isFalse);
  });

  test('released: an Android phone never has it, whatever is known', () {
    debugMainlandEditionReleasedOverride = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    mainlandStoreAnswer = true;
    expect(asksAppStoreCountry, isFalse);
    expect(mainlandEdition, isFalse);
  });

  test('a test runs either way, whatever else is said', () {
    debugMainlandEditionOverride = true;
    expect(mainlandEdition, isTrue);
    debugMainlandEditionReleasedOverride = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    mainlandStoreAnswer = true;
    debugMainlandEditionOverride = false;
    expect(mainlandEdition, isFalse);
  });

  group("a developer's own build (CHOPSTATS_MAINLAND)", () {
    test('turns it on, but never in a release build', () {
      expect(mainlandForced(defined: true, release: false), isTrue);
      expect(mainlandForced(defined: true, release: true), isFalse);
      expect(mainlandForced(defined: false, release: false), isFalse);
      expect(mainlandEditionForced, isFalse, reason: 'this run has no define');
      expect(mainlandForced(), isFalse);
      expect(
          squeezed(codeOf(appSource('lib/core/mainland_edition.dart'))),
          contains('bool mainlandForced( {bool defined = '
              'mainlandEditionForced, bool release = kReleaseMode}) =>'),
          reason: 'the build itself says both when the app asks');
    });

    test('is named by no script, workflow or native project of the repo', () {
      // The places a build is made from. Folders that a build fills (and
      // CocoaPods) are not the repo's.
      const built = {'build', 'Pods', '.gradle', '.dart_tool', 'ephemeral'};
      final repo = appRoot().parent.path;
      final read = <String>[];
      void look(FileSystemEntity entity) {
        final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if (entity is Directory && !built.contains(name)) {
          entity.listSync(followLinks: false).forEach(look);
        }
        if (entity is! File ||
            !RegExp(r'\.(ya?ml|sh|py|kts?|gradle|properties|xcconfig|xcscheme|'
                    r'pbxproj|plist|json|example|swift)$|(^|/)Podfile$')
                .hasMatch(name)) {
          return;
        }
        read.add(entity.path.substring(repo.length + 1));
        expect(String.fromCharCodes(entity.readAsBytesSync()),
            isNot(contains('CHOPSTATS_MAINLAND')),
            reason: '${entity.path}: only a developer passes it, by hand');
      }

      for (final dir in const [
        '.github',
        'scripts',
        'app/android',
        'app/ios',
        'app/test_driver',
        'app/integration_test',
      ]) {
        look(Directory('$repo/$dir'));
      }
      expect(
          read,
          containsAll([
            '.github/workflows/mobile-build.yml',
            '.github/workflows/release.yml',
            'scripts/run_e2e_ios.sh',
            'app/android/app/build.gradle.kts',
            'app/ios/Runner.xcodeproj/project.pbxproj',
          ]));
    });
  });

  group('its AI services', () {
    test('are services of the app, sent to directly', () {
      expect(mainlandProviders, isNotEmpty);
      for (final name in mainlandProviders) {
        expect(AiProvider.values.asNameMap(), contains(name));
        expect(name, isNot('server'), reason: 'the user\'s own server');
      }
      expect(mainlandHosts, hasLength(mainlandProviders.length));
    });

    test('answer at the only hosts a request may go to', () {
      Uri at(String host) => Uri.https(host, '/v1');
      expect(mainlandRefuses(at('api.openai.com')), isFalse,
          reason: 'off: every host as before');
      debugMainlandEditionOverride = true;
      for (final host in mainlandHosts) {
        expect(mainlandRefuses(at(host)), isFalse, reason: host);
        expect(mainlandRefuses(at('$host.example.com')), isTrue);
        expect(mainlandRefuses(at('x.$host')), isTrue);
      }
      expect(mainlandRefuses(at('api.openai.com')), isTrue);
      expect(mainlandRefuses(Uri.parse('https://10.0.0.5/api')), isTrue);
      expect(mainlandRefuses(Uri.parse('/api/analyze_photo')), isTrue,
          reason: 'no host is none of its hosts');
    });
  });

  test('only tests set the overrides, and only the settings set the answer',
      () {
    final setters = <String, Set<String>>{};
    for (final file in Directory('${appRoot().path}/lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final code = codeOf(file.readAsStringSync());
      for (final name in const [
        'debugMainlandEditionOverride',
        'debugMainlandEditionReleasedOverride',
        'mainlandStoreAnswer',
      ]) {
        if (RegExp('\\b$name\\s*(\\?\\?)?=(?!=)').hasMatch(code)) {
          (setters[name] ??= {})
              .add(file.path.substring(appRoot().path.length + 1));
        }
      }
    }
    expect(setters, {
      'mainlandStoreAnswer': {'lib/services/settings/app_settings.dart'},
    });
  });
}

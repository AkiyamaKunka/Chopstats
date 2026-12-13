// Every native name the Dart side depends on is spelled the same on the
// native side (review N3, 2026-12-12).
//
// A drift here compiles, and every Dart test still passes, because Dart
// tests mock the channels by the Dart constants. On the phone the call
// answers MissingPluginException (or notImplemented), which the Dart side
// turns into a quiet "unavailable" by design (cloud_backup_channel.dart
// _call, file_pick_channel.dart, background_restriction.dart): iCloud
// Backup, Import › Choose File… or the Restricted-battery row would stop
// with no error shown. A drift in the background task's identifier, or a
// lost background mode, quietly ends the iPhone photo scan that runs
// while the app is closed. RunnerTests check a few channel names, but CI
// never runs them; mobile-build only compiles. So the names are read
// from the sources here, the way manifest_gate_test reads the Xcode
// project.
//
// The tables below are the contract. A new channel method needs its
// native handler AND an entry here; a new channel needs its native home.
import 'dart:io';

import 'package:calorie_tracker/services/analysis_keep_alive.dart'
    show keepAliveChannelName;
import 'package:calorie_tracker/services/analyzer/platform_decode.dart'
    show imageIOChannelName;
import 'package:calorie_tracker/services/backup/cloud_backup_channel.dart'
    show cloudBackupChannelName;
import 'package:calorie_tracker/services/backup/file_pick_channel.dart'
    show filesChannelName;
import 'package:calorie_tracker/services/backup/save_file_channel.dart'
    show saveFileMethod, takeSaveResultMethod;
import 'package:calorie_tracker/services/photo/background.dart'
    show photoBackfillUniqueName;
import 'package:calorie_tracker/services/photo/background_restriction.dart'
    show backgroundRestrictionChannel;
import 'package:calorie_tracker/services/photo/background_schedule.dart'
    show backgroundScheduleChannelName;
import 'package:calorie_tracker/services/photo/background_time.dart'
    show backgroundTimeChannelName;
import 'package:calorie_tracker/services/photo/photo_changes.dart'
    show photoChangesChannelName;
import 'package:calorie_tracker/services/photo/share_intake.dart'
    show shareIntakeReadyMethod;
import 'package:calorie_tracker/services/photo/system_photo_picker.dart'
    show pickImagesMethod;
import 'package:calorie_tracker/services/places/places.dart'
    show placesChannelName;
import 'package:calorie_tracker/services/settings/app_language_sync.dart'
    show appLanguageChannelName;
import 'package:calorie_tracker/ui/app.dart' show systemBarsChannelName;
import 'package:flutter_test/flutter_test.dart';

import 'support/source_code.dart';

/// The methods iCloud Backup's Dart side calls (cloud_backup_channel.dart
/// `_call`), spelled out: a reader that matched nothing could not pass.
const _cloudBackupMethods = {
  'status',
  'deviceKey',
  'startWatching',
  'stopWatching',
  'list',
  'itemState',
  'readHeader',
  'fetch',
  'startDownloads',
  'write',
  'delete',
  'conflicts',
  'resolveConflicts',
  'pickFiles',
  'backgroundTimeRemaining',
};

/// Every Dart file that sends on a platform channel: channel name → the
/// methods it sends there. The file's sends must be exactly these.
final Map<String, Map<String, Set<String>>> _senders = {
  'lib/services/backup/cloud_backup_channel.dart': {
    cloudBackupChannelName: _cloudBackupMethods,
  },
  'lib/services/places/places.dart': {
    placesChannelName: {'nearbyFood'},
  },
  'lib/services/analyzer/platform_decode.dart': {
    imageIOChannelName: {'downscaleJpeg'},
  },
  'lib/services/photo/food_prefilter.dart': {
    imageIOChannelName: {'foodScore'},
  },
  'lib/services/photo/photo_changes.dart': {
    photoChangesChannelName: {
      'currentToken',
      'insertedImagesSince',
      'albumAssetIds',
      'assetDates',
    },
  },
  'lib/services/photo/background_time.dart': {
    backgroundTimeChannelName: {'begin', 'end'},
  },
  'lib/services/photo/background_schedule.dart': {
    backgroundScheduleChannelName: {'pending', 'submit'},
  },
  'lib/services/backup/file_pick_channel.dart': {
    filesChannelName: {'pickFiles'},
  },
  'lib/services/backup/save_file_channel.dart': {
    filesChannelName: {saveFileMethod, takeSaveResultMethod},
  },
  'lib/services/photo/system_photo_picker.dart': {
    filesChannelName: {pickImagesMethod},
  },
  'lib/services/photo/share_intake.dart': {
    filesChannelName: {shareIntakeReadyMethod},
  },
  'lib/services/photo/background_restriction.dart': {
    backgroundRestrictionChannel.name: {'isBackgroundRestricted'},
  },
  'lib/services/report/notification_permission.dart': {
    backgroundRestrictionChannel.name: {
      'installTimes',
      'openNotificationSettings',
    },
  },
  'lib/services/settings/app_language_sync.dart': {
    appLanguageChannelName: {'phone', 'get', 'set'},
    backgroundRestrictionChannel.name: {'installTimes'},
  },
  'lib/services/analysis_keep_alive.dart': {
    keepAliveChannelName: {'reset', 'begin', 'end'},
  },
  'lib/ui/app.dart': {
    systemBarsChannelName: {'navigationBarColor'},
  },
};

/// The method-name constants Dart sends by name, so the reader can
/// resolve them.
final Map<String, String> _methodConstants = {
  'saveFileMethod': saveFileMethod,
  'takeSaveResultMethod': takeSaveResultMethod,
  'pickImagesMethod': pickImagesMethod,
  'shareIntakeReadyMethod': shareIntakeReadyMethod,
};

/// Where each channel is served: an iOS plugin in Runner (its class, in
/// `ios/Runner/<class>.swift`), or MainActivity.kt (its `const val`).
final Map<String, ({String? swiftPlugin, String? kotlinConst})> _homes = {
  cloudBackupChannelName: (swiftPlugin: 'CloudBackupPlugin', kotlinConst: null),
  placesChannelName: (swiftPlugin: 'PlacesPlugin', kotlinConst: null),
  imageIOChannelName: (swiftPlugin: 'ImageIOPlugin', kotlinConst: null),
  photoChangesChannelName: (
    swiftPlugin: 'PhotoChangesPlugin',
    kotlinConst: null
  ),
  backgroundTimeChannelName: (
    swiftPlugin: 'BackgroundTimePlugin',
    kotlinConst: null
  ),
  backgroundScheduleChannelName: (
    swiftPlugin: 'BackgroundSchedulePlugin',
    kotlinConst: null
  ),
  filesChannelName: (swiftPlugin: null, kotlinConst: 'FILES_CHANNEL'),
  backgroundRestrictionChannel.name: (swiftPlugin: null, kotlinConst: 'CHANNEL'),
  keepAliveChannelName: (swiftPlugin: null, kotlinConst: 'KEEP_ALIVE_CHANNEL'),
  systemBarsChannelName: (swiftPlugin: null, kotlinConst: 'SYSTEM_BARS_CHANNEL'),
  appLanguageChannelName: (
    swiftPlugin: null,
    kotlinConst: 'APP_LANGUAGE_CHANNEL'
  ),
};

const _mainActivityPath = 'android/app/src/main/kotlin/dev/calorietracker/'
    'calorie_tracker/MainActivity.kt';

/// How a Dart send names its method: `invokeMethod<T>('name'`, or one of
/// the files' own wrappers (`_call`, `_invoke`, `_send`); a literal, or a
/// constant ([_methodConstants]). `method` is a wrapper passing its own
/// parameter on. Declarations (`_send(String method`) do not match.
final _dartSend = RegExp(
    r'(?:\binvoke(?:Map|List)?Method(?:<[^>()]*>)?|\b_call|\b_invoke|\b_send)'
    r"\(\s*(?:'(\w+)'|([A-Za-z_]\w*)\s*[,)])");

Set<String> _dartSends(String path) {
  final code = codeOf(appSource(path));
  final sends = <String>{};
  for (final m in _dartSend.allMatches(code)) {
    final literal = m.group(1);
    if (literal != null) {
      sends.add(literal);
      continue;
    }
    final name = m.group(2)!;
    if (name == 'method') continue;
    final value = _methodConstants[name];
    expect(value, isNotNull,
        reason: '$path sends a method named by $name, which this gate '
            'cannot read: add it to _methodConstants');
    sends.add(value!);
  }
  return sends;
}

/// The methods [channel]'s senders use, from [_senders].
Set<String> _methodsOf(String channel) => {
      for (final byChannel in _senders.values) ...?byChannel[channel],
    };

/// The `<string>`s of the array under [key] in a plist's XML.
List<String> _plistArray(String plist, String key) {
  final m = RegExp('<key>${RegExp.escape(key)}</key>\\s*<array>(.*?)</array>',
          dotAll: true)
      .firstMatch(plist);
  expect(m, isNotNull, reason: '$key missing');
  return [
    for (final s in RegExp('<string>([^<]*)</string>').allMatches(m!.group(1)!))
      s.group(1)!,
  ];
}

/// The method names a Swift `handle(_ call:)` body answers: `case "a",
/// "b":` and `call.method == "a"`.
Set<String> _swiftCases(String body) => {
      for (final m in RegExp(r'\bcase\s+("[^"]*"(?:\s*,\s*"[^"]*")*)\s*:')
          .allMatches(body))
        for (final n in RegExp(r'"([^"]*)"').allMatches(m.group(1)!))
          n.group(1)!,
      for (final m
          in RegExp(r'call\.method\s*==\s*"([^"]*)"').allMatches(body))
        m.group(1)!,
    };

/// The method names a Kotlin handler block answers: `"a" ->` (in a
/// `when (call.method)`) and `call.method == "a"`.
Set<String> _kotlinCases(String block) => {
      for (final m in RegExp(r'"(\w+)"\s*->').allMatches(block)) m.group(1)!,
      for (final m
          in RegExp(r'call\.method\s*==\s*"(\w+)"').allMatches(block))
        m.group(1)!,
    };

void main() {
  group('the iPhone background photo scan', () {
    String info() => appSource('ios/Runner/Info.plist');

    test('AppDelegate names the identifier Dart registers, and registers '
        'that constant, once', () {
      final delegate = codeOf(appSource('ios/Runner/AppDelegate.swift'));
      expect(
          squeezed(delegate),
          contains('static let photoBackfillIdentifier = '
              '"$photoBackfillUniqueName"'));
      final launch = squeezed(blockAfter(
          delegate, 'didFinishLaunchingWithOptions launchOptions:'));
      expect('registerPeriodicTask('.allMatches(launch), hasLength(1),
          reason: 'one periodic task, registered at launch');
      expect(
          launch,
          matches(RegExp(r'WorkmanagerPlugin\.registerPeriodicTask\(\s*'
              r'withIdentifier:\s*AppDelegate\.photoBackfillIdentifier\s*,')),
          reason: 'the constant, not a literal that can drift from it');
      expect('registerPeriodicTask('.allMatches(squeezed(delegate)),
          hasLength(1),
          reason: 'no second registration elsewhere in AppDelegate');
    });

    test('Info.plist permits exactly that identifier', () {
      expect(_plistArray(info(), 'BGTaskSchedulerPermittedIdentifiers'),
          [photoBackfillUniqueName],
          reason: 'iOS launches only permitted identifiers, and a new one '
              'must also be registered in AppDelegate before '
              'didFinishLaunching returns');
    });

    test('Info.plist declares Background fetch, which BGAppRefreshTask '
        'needs, and no other background mode', () {
      expect(_plistArray(info(), 'UIBackgroundModes'), ['fetch'],
          reason: 'without fetch iOS never runs the BGAppRefreshTask; any '
              'other mode is an App Review question, so add it here on '
              'purpose');
    });
  });

  group('every method Dart sends has a native handler on the same channel',
      () {
    test("each sender's sends are exactly its table entry", () {
      for (final MapEntry(key: path, value: byChannel) in _senders.entries) {
        expect(_dartSends(path), {for (final s in byChannel.values) ...s},
            reason: '$path: a send was added or removed; give it a native '
                'handler and update _senders');
      }
      expect(_methodsOf(cloudBackupChannelName), _cloudBackupMethods);
      expect(_cloudBackupMethods, hasLength(15));
    });

    test('no other file in lib/ sends on a platform channel', () {
      final lib = Directory('${appRoot().path}/lib');
      final senders = <String>{
        for (final f in lib.listSync(recursive: true).whereType<File>())
          if (f.path.endsWith('.dart') &&
              RegExp(r'\binvoke(?:Map|List)?Method\b')
                  .hasMatch(codeOf(f.readAsStringSync())))
            f.path.substring(appRoot().path.length + 1),
      };
      expect(senders, _senders.keys.toSet(),
          reason: 'a new sender needs its native handler and an entry in '
              '_senders');
    });

    test('every channel Dart names has a native home', () {
      final lib = Directory('${appRoot().path}/lib');
      final named = <String>{
        for (final f in lib.listSync(recursive: true).whereType<File>())
          if (f.path.endsWith('.dart'))
            for (final m in RegExp(r"'(dev\.calorietracker/[\w.]+)'")
                .allMatches(codeOf(f.readAsStringSync())))
              m.group(1)!,
      };
      expect(named, _homes.keys.toSet());
      for (final channel in _homes.keys) {
        expect(_methodsOf(channel), isNotEmpty, reason: channel);
      }
    });

    String registerAll() => squeezed(blockAfter(
        codeOf(appSource('ios/Runner/AppDelegate.swift')),
        'static func registerAppPlugins('));
    String kotlin() => squeezed(codeOf(appSource(_mainActivityPath)));

    for (final MapEntry(key: channel, value: home) in _homes.entries) {
      final plugin = home.swiftPlugin;
      if (plugin != null) {
        test('iOS: $plugin serves $channel and answers what Dart sends', () {
          final swift = codeOf(appSource('ios/Runner/$plugin.swift'));
          expect(squeezed(swift),
              contains('static let channelName = "$channel"'));
          final register = blockAfter(swift,
              'static func register(with registrar: FlutterPluginRegistrar)');
          expect(register,
              matches(RegExp(r'FlutterMethodChannel\(\s*name:\s*channelName\s*,')),
              reason: 'the channel is opened under that name');
          final handled = _swiftCases(
              blockAfter(swift, 'func handle(_ call: FlutterMethodCall'));
          for (final method in _methodsOf(channel)) {
            expect(handled, contains(method),
                reason: '$plugin.handle has no case "$method": Dart would '
                    'get notImplemented');
          }
          expect(registerAll(),
              contains('registrar(forPlugin: "$plugin") { $plugin.register('
                  'with: registrar) }'),
              reason: 'registered for both engines (registerAppPlugins)');
        });
      }
      final constant = home.kotlinConst;
      if (constant != null) {
        test('Android: MainActivity serves $channel ($constant) and answers '
            'what Dart sends', () {
          final code = kotlin();
          expect(code, contains('const val $constant = "$channel"'));
          final handled = _kotlinCases(blockAfter(code,
              'MethodChannel(flutterEngine.dartExecutor.binaryMessenger, '
              '$constant)'));
          for (final method in _methodsOf(channel)) {
            expect(handled, contains(method),
                reason: 'the $constant handler has no "$method" branch: '
                    'Dart would get notImplemented');
          }
        });
      }
    }

    test('what MainActivity calls into Dart, Dart answers', () {
      final calls = {
        for (final m
            in RegExp(r'\.invokeMethod\(\s*"(\w+)"').allMatches(kotlin()))
          m.group(1)!,
      };
      expect(calls, {'phoneChanged'});
      final sync = squeezed(
          codeOf(appSource('lib/services/settings/app_language_sync.dart')));
      for (final method in calls) {
        expect(sync, contains("call.method == '$method'"));
      }
    });
  });
}

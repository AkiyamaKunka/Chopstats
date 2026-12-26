// iPhone: what the share extension (ShareViewController.swift) leaves in the
// App Group's share folder is taken like Android's shares: one photo at a
// time, each copy kept until its photo is settled, and a copy left from an
// earlier run taken at the next start. The extension's own half is checked by
// scripts/test_share_extension.sh.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart'
    show IntakePhoto, ShareRefusal;
import 'package:calorie_tracker/services/photo/photo_library.dart'
    show maxPhotoBytes;
import 'package:calorie_tracker/services/photo/share_intake.dart';
import 'package:calorie_tracker/ui/ai_consent.dart' show SharedPhotoConsentGate;
import 'package:calorie_tracker/ui/photo_pipeline.dart' show PhotoPipeline;
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart'
    show SharedMediaFile, SharedMediaType;

import '../ui/fakes.dart' show FakeAnalyzer, FakeDao, FakeSettings;
import 'share_intake_test.dart' show FakeShareSource;

void main() {
  late Directory appGroup;
  late String folder;
  final read = <int>[];

  setUp(() async {
    appGroup = Directory.systemTemp.createTempSync('share_iphone_');
    addTearDown(() => appGroup.deleteSync(recursive: true));
    folder = await iosSharedPhotoFolder(appGroup: () async => appGroup.path);
    read.clear();
  });

  /// The extension's copy of photo [tag] named [name], in a folder of its
  /// own.
  String copied(int tag, String name, {DateTime? at}) {
    final file = File('$folder/$tag/$name')..createSync(recursive: true);
    file.writeAsBytesSync([tag, tag, tag]);
    if (at != null) file.setLastModifiedSync(at);
    return file.path;
  }

  /// Share intake as createShareIntake makes it on iPhone, on the real disk.
  ShareIntake intake(FakeShareSource source) => ShareIntake(
      source: source,
      readBytes: (path) async {
        final bytes = await File(path).readAsBytes();
        read.add(bytes.first);
        return bytes;
      },
      sharedFolder: () =>
          iosSharedPhotoFolder(appGroup: () async => appGroup.path));

  List<String> onDisk() => Directory(folder).existsSync()
      ? [
          for (final f in Directory(folder).listSync(recursive: true))
            if (f is File) f.path.substring(folder.length + 1)
        ]
      : [];

  test('the share folder is in the App Group; without one, nothing is read',
      () async {
    expect(folder, '${appGroup.path}/shared_photos');
    expect(iosSharedPhotoFolder(appGroup: () async => null), throwsStateError);
  });

  test('both of iOS\'s spellings of the App Group are one folder', () {
    const private = '/private/var/mobile/Containers/Shared/AppGroup/G';
    const plain = '/var/mobile/Containers/Shared/AppGroup/G';
    for (final (path, inside) in [
      (private, private),
      (private, plain),
      (plain, private),
    ]) {
      expect(isWithinFolder('$path/shared_photos/1/a.jpg', '$inside/shared_photos'),
          isTrue);
      expect(isWithinFolder('$path/a.jpg', '$inside/shared_photos'), isFalse);
    }
    expect(isWithinFolder('/private/a.jpg', '/a'), isFalse);
  });

  test('one copy named in both spellings is one photo', () async {
    const group = '/var/mobile/Containers/Shared/AppGroup/G';
    final source = FakeShareSource();
    final got = <IntakePhoto>[];
    final sub = ShareIntake(
            source: source,
            readBytes: (_) async => Uint8List.fromList([1]),
            cleanup: (_) {},
            sharedFolder: () =>
                iosSharedPhotoFolder(appGroup: () async => group))
        .photos()
        .listen(got.add);
    await pumpEventQueue();
    // As the extension names it, and as the sweep at the app's start finds it.
    for (final at in ['/private$group', group]) {
      source.controller.add(['$at/shared_photos/1/a.jpg']);
    }
    source.controller.add(['/private$group/shared_photos/2/a.jpg']);
    await _until(() => got.length > 1);
    await pumpEventQueue(times: 50);
    expect(got.map((p) => p.shareDelivery), [1, 2],
        reason: 'the photo of each folder, once');
    await sub.cancel();
  });

  test('photos of one name, in one share and the next, are all logged, one '
      'after another', () async {
    final hashed = <int>[];
    final slow = Completer<void>();
    final pipeline = PhotoPipeline(
        dao: FakeDao(),
        analyzer: FakeAnalyzer(),
        hasher: (b) async {
          hashed.add(b[0]);
          if (hashed.length == 1) await slow.future;
          return 'h${b[0]}';
        },
        thumbnailer: (_) async => null);
    addTearDown(pipeline.dispose);
    final source = FakeShareSource();
    pipeline.bindStream(
        SharedPhotoConsentGate(FakeSettings()).gate(intake(source).photos()));
    await pumpEventQueue();

    source.controller
        .add([for (var i = 1; i <= 5; i++) copied(i, 'FullSizeRender.jpg')]);
    await _until(() => hashed.isNotEmpty);
    source.controller.add([copied(6, 'FullSizeRender.jpg')]);
    await pumpEventQueue(times: 50);
    expect(read.length, lessThan(4),
        reason: 'the others wait on disk, not in memory');
    expect(onDisk(), hasLength(6), reason: 'none is settled yet');

    slow.complete();
    await _until(() => onDisk().isEmpty);
    expect(hashed, [1, 2, 3, 4, 5, 6]);
  });

  test('a copy an earlier run left is taken at the next start', () async {
    final now = DateTime.now();
    copied(1, 'IMG_1.jpg', at: now.subtract(const Duration(hours: 2)));
    copied(2, 'IMG_2.jpg', at: now.subtract(const Duration(days: 2)));
    final got = <IntakePhoto>[];
    final sub = intake(FakeShareSource()).photos().listen(got.add);
    await _until(() => got.isNotEmpty);
    await pumpEventQueue(times: 50);
    expect(got.map((p) => p.fileName), ['IMG_1.jpg']);
    expect(onDisk(), ['1/IMG_1.jpg'],
        reason: 'one from days ago goes unread; this one once it is settled');
    got.single.onSettled!();
    expect(onDisk(), isEmpty);
    await sub.cancel();
  });

  test('a photo the extension could not copy is in the list, with why', () {
    SharedMediaFile refused(String why) => SharedMediaFile(
        // What the plugin leaves of the extension's file:// address.
        path: '/chopstats-refused/$why',
        type: SharedMediaType.file,
        mimeType: 'application/x-chopstats-refused');
    final batch = sharedBatchOf([
      SharedMediaFile(
          path: '/g/shared_photos/1/a.heic',
          type: SharedMediaType.image,
          mimeType: 'image/heic'),
      refused('unreadable'),
      refused('too_big/jpeg'),
      refused('too_big/'),
      refused('too_big/dng'),
    ]);
    expect(batch.paths, ['/g/shared_photos/1/a.heic']);
    expect(batch.refused, [
      ShareRefusal.unreadable,
      ShareRefusal.tooBig,
      ShareRefusal.tooBig,
      ShareRefusal.photoType,
    ]);
    expect(batch.photoTypes, ['DNG']);
  });

  group('iOS did not open the app for a share', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    void go(List<AppLifecycleState> states) =>
        states.forEach(WidgetsBinding.instance.handleAppLifecycleStateChanged);
    void awayAndBack() => go([
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]);
    Future<void> aMoment() =>
        Future<void>.delayed(const Duration(milliseconds: 200));
    DateTime ago(Duration time) => DateTime.now().subtract(time);

    ShareIntake running(FakeShareSource source,
            {bool looksOnReturn = true}) =>
        ShareIntake(
            source: source,
            readBytes: (path) => File(path).readAsBytes(),
            looksOnReturn: looksOnReturn,
            recheckAfter: const Duration(milliseconds: 50),
            sharedFolder: () async => folder);

    setUp(() => go([AppLifecycleState.resumed]));

    test('its photo is taken when the user is back in the app, once',
        () async {
      final got = <IntakePhoto>[];
      final sub = running(FakeShareSource()).photos().listen(got.add);
      await aMoment();
      final path =
          copied(1, 'IMG_1.heic', at: ago(const Duration(minutes: 1)));
      // An alert over the app is no return.
      go([AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await aMoment();
      expect(got, isEmpty);

      awayAndBack();
      await _until(() => got.isNotEmpty);
      awayAndBack();
      await aMoment();
      expect(got, hasLength(1));
      expect(File(path).existsSync(), isTrue, reason: 'until it is settled');
      got.single.onSettled!();
      expect(onDisk(), isEmpty);
      await sub.cancel();
    });

    test('a share whose event comes with the return is one photo', () async {
      final source = FakeShareSource();
      final got = <IntakePhoto>[];
      final sub = running(source).photos().listen(got.add);
      await aMoment();
      final path = copied(1, 'IMG_1.heic');
      awayAndBack();
      source.controller.add([path]);
      await _until(() => got.isNotEmpty);
      await aMoment();
      expect(got, hasLength(1));
      await sub.cancel();
    });

    test('a photo still waiting for its turn after a day is not deleted',
        () async {
      final path = copied(1, 'IMG_1.heic', at: ago(const Duration(hours: 1)));
      final source = FakeShareSource()..initial = [path];
      final got = <IntakePhoto>[];
      final sub = running(source).photos().listen(got.add);
      await _until(() => got.isNotEmpty);
      File(path).setLastModifiedSync(ago(const Duration(hours: 25)));
      awayAndBack();
      await aMoment();
      expect(File(path).existsSync(), isTrue);
      expect(got, hasLength(1));
      await sub.cancel();
    });

    test('nothing is looked for once nobody listens, nor on Android',
        () async {
      final got = <IntakePhoto>[];
      final gone = running(FakeShareSource()).photos().listen(got.add);
      final android = running(FakeShareSource(), looksOnReturn: false)
          .photos()
          .listen(got.add);
      await aMoment();
      await gone.cancel();
      copied(1, 'IMG_1.heic', at: ago(const Duration(minutes: 1)));
      awayAndBack();
      await aMoment();
      expect(got, isEmpty);
      await android.cancel();
    });

    test('the app looks on an iPhone', () {
      expect(File('lib/services/photo/share_intake.dart').readAsStringSync(),
          contains('looksOnReturn: Platform.isIOS,'));
    });
  });

  group('the extension and the app agree on', () {
    final swift =
        File('ios/ShareExtension/ShareViewController.swift').readAsStringSync();

    test('where the copies are', () {
      expect(swift, contains('static let shareFolder = "$androidShareFolderName"'));
      final project =
          File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      final groups = RegExp(r'CUSTOM_GROUP_ID = ([^;]+);')
          .allMatches(project)
          .map((m) => m.group(1))
          .toSet();
      expect(groups, {iosAppGroupId});
      for (final target in ['Runner', 'ShareExtension']) {
        expect(File('ios/$target/$target.entitlements').readAsStringSync(),
            contains('<string>$iosAppGroupId</string>'));
      }
    });

    test('how a photo that was not copied is named', () {
      expect(swift, contains('path: "file://$androidRefusedSharePath/\\(why)"'));
      expect(swift, contains('mimeType: "$androidRefusedShareType"'));
      final reasons = RegExp(r'Self\.refused\("([a-z_]+)')
          .allMatches(swift)
          .map((m) => m.group(1));
      expect(reasons, ['too_big', 'unreadable', 'video']);
      expect(androidRefusalTokens.keys, containsAll(reasons));
    });

    test('the largest photo', () {
      expect(swift, contains('static let maxBytes = 25 * 1024 * 1024'));
      expect(maxPhotoBytes, 25 * 1024 * 1024);
    });
  });
}

/// Real files are read and deleted outside the event queue a test can pump.
Future<void> _until(bool Function() done) async {
  final end = DateTime.now().add(const Duration(seconds: 20));
  while (!done() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue, reason: 'nothing more happened');
}

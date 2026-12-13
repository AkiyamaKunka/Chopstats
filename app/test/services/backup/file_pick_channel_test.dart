// Import › Choose File…: what each platform's answer to a pick gives
// (file_pick_channel.dart).
//
// r2native-2 (2026-12-12): "busy" (an earlier pick still holds the system's
// file window) read as "unavailable", whose snackbar says files cannot be
// opened here and sends the user to paste a file that no clipboard
// carries. On iOS an earlier picker that left the screen without a word
// kept every later pick busy until the app was quit. Busy is its own
// answer now, on both platforms.
import 'package:calorie_tracker/services/backup/cloud_backup_channel.dart';
import 'package:calorie_tracker/services/backup/file_pick_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a [PickedFiles] says besides its paths.
(bool cancelled, bool busy, bool unavailable) said(PickedFiles p) =>
    (p.cancelled, p.busy, p.unavailable);

const nothing = (false, false, false);
const cancelled = (true, false, false);
const busy = (false, true, false);
const unavailable = (false, false, true);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ios/Runner/CloudBackupPlugin.swift pickFiles, through the iCloud
  // Backup channel's reply decoding.
  group('iPhone', () {
    PickedFiles answer(Object? reply) =>
        pickedFilesFromCloud(cloudResultFromReply(reply));

    test('busy: a picker is on screen, which is no phone that cannot open '
        'files', () {
      final p = answer({'status': 'busy'});
      expect(said(p), busy);
      expect(p.paths, isEmpty);
    });

    test('ok, cancelled and unavailable read as before', () {
      final ok = answer({
        'status': 'ok',
        'paths': ['/tmp/a.json', '/tmp/b.json'],
      });
      expect(said(ok), nothing);
      expect(ok.paths, ['/tmp/a.json', '/tmp/b.json']);
      expect(said(answer({'status': 'cancelled'})), cancelled);
      for (final reply in <Object?>[
        {'status': 'unavailable'},
        {'status': 'error', 'domain': 'platform', 'code': 1},
        {'status': 'somethingNew'},
        null,
      ]) {
        expect(said(answer(reply)), unavailable, reason: '$reply');
      }
    });
  });

  // MainActivity.kt pickFiles on `dev.calorietracker/files`: the macOS test
  // host takes this branch of PlatformFilePicker.
  group('Android', () {
    const channel = MethodChannel(filesChannelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    Future<PickedFiles> pick(Future<Object?> Function() reply) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pickFiles');
        return reply();
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      return const PlatformFilePicker().pickJsonFiles();
    }

    test('busy: a pick still open or still copying its files', () async {
      final p = await pick(() async => {'status': 'busy'});
      expect(said(p), busy);
      expect(p.paths, isEmpty);
    });

    test('ok, cancelled and unavailable read as before', () async {
      final ok = await pick(() async => {
            'status': 'ok',
            'paths': ['/cache/picked/a.json'],
            'tooBig': 1,
            'failed': 2,
          });
      expect(said(ok), nothing);
      expect(ok.paths, ['/cache/picked/a.json']);
      expect((ok.tooBig, ok.failed), (1, 2));
      expect(said(await pick(() async => {'status': 'cancelled'})), cancelled);
      for (final reply in <Object?>[
        {'status': 'unavailable'},
        {'status': 'somethingNew'},
        'not a map',
        null,
      ]) {
        expect(said(await pick(() async => reply)), unavailable,
            reason: '$reply');
      }
      expect(said(await pick(() async => throw PlatformException(code: 'x'))),
          unavailable);
    });
  });
}

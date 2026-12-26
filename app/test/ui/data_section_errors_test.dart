// Settings › Your Data (L4, as Day detail and Photo Coverage): an import
// or an export that throws says one translated sentence. Import and Export
// printed importFailed('$e') and exportFailed('$e'): the exception's
// English text (sqflite's with the statement and its arguments, a file's
// with its path) in the Chinese UI too. The error goes to the debug log as
// its type only. The parser's own refusals (importErr*) are not errors of
// this kind: each keeps its own sentence (settings_strings_l10n_test).
import 'dart:async';
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/backup/file_pick_channel.dart';
import 'package:calorie_tracker/ui/message_time.dart';
import 'package:calorie_tracker/ui/screens/settings/data_section.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart' show pumpApp;
import 'fakes.dart';

const _valid = '{"format":"calorie_tracker_export","version":1,'
    '"tables":{"meals":[{"date":"2026-07-30"}]}}';

/// sqflite's text for a full disk: the statement and its arguments, an
/// imported meal's description among them.
class _DiskFull implements Exception {
  const _DiskFull();

  @override
  String toString() =>
      'DatabaseException(database or disk is full (code 13)) '
      "sql 'INSERT OR IGNORE INTO meals (chat_id, date, analysis) VALUES "
      "(?, ?, ?)' args [0, 2026-07-30, {\"meal_description\":\"Oatmeal\"}]";
}

/// A file's failure: the path in the app's folder and the OS error.
const _noSpace = FileSystemException(
    'Cannot open file',
    '/private/var/mobile/Containers/Data/Application/1F2E/Library/Caches/'
        'chopstats-2026-12-13.json',
    OSError('No space left on device', 28));

const _ioError = FileSystemException(
    'Cannot write file',
    '/private/var/mobile/Containers/Data/Application/1F2E/Library/Caches/'
        'chopstats-2026-12-13.json',
    OSError('Input/output error', 5));

class _Dao extends FakeDao {
  Object? importError;
  Object? exportError;

  /// Held, both wait for it: a long log takes seconds.
  Completer<void>? hold;

  @override
  Future<ImportSummary> importJson(String json) async {
    await hold?.future;
    if (importError case final e?) throw e;
    return super.importJson(json);
  }

  @override
  Future<Map<String, List<Map<String, Object?>>>> backupRecordTables() async {
    await hold?.future;
    if (exportError case final e?) throw e;
    return super.backupRecordTables();
  }
}

class _Picker implements FilePicker {
  _Picker(this.paths);
  final List<String> paths;
  @override
  Future<PickedFiles> pickJsonFiles() async => PickedFiles(paths);
}

Future<void> _pump(WidgetTester tester, String lang, FakeDao dao,
        {FilePicker? picker}) =>
    pumpApp(
        tester,
        Scaffold(
          body: ListView(children: [
            DataSection(
              dao: dao,
              onOpenPrivacyPolicy: () {},
              filePicker: picker ?? _Picker(const []),
            ),
          ]),
        ),
        locale: Locale(lang),
        size: const Size(390, 1400));

/// What the debug log got while [body] ran.
Future<String> _logOf(Future<void> Function() body) async {
  final logged = <String>[];
  final debugPrintBefore = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) logged.add(message);
  };
  try {
    await body();
  } finally {
    debugPrint = debugPrintBefore;
  }
  return logged.join('\n');
}

/// The snackbar's text.
String _snack(WidgetTester tester) => tester
    .widgetList<Text>(find.descendant(
        of: find.byType(SnackBar), matching: find.byType(Text)))
    .map((t) => t.data ?? '')
    .join();

/// Nothing of the raw errors on screen.
void _expectNoRaw() {
  for (final raw in const [
    'DatabaseException',
    'disk is full',
    'INSERT',
    'Oatmeal',
    'FileSystemException',
    'Cannot',
    'chopstats-',
    'No space left',
    'No such file',
    'PlatformException',
    'pasteboard',
    'FormatException',
    'Unexpected character',
  ]) {
    expect(find.textContaining(raw), findsNothing,
        reason: 'the raw exception is for the debug log only: $raw');
  }
}

/// Settings itself, on a phone: its list drops the groups scrolled well out
/// of sight. [key]'s row is in view when this returns.
Future<void> _pumpSettings(WidgetTester tester, FakeDao dao, Key key,
    {VoidCallback? onImported}) async {
  await pumpApp(
      tester,
      Scaffold(
        body: SettingsScreen(
          settings: FakeSettings(),
          analyzer: FakeAnalyzer(),
          dao: dao,
          requestPhotoPermission: () async => true,
          onImported: onImported,
        ),
      ),
      size: const Size(390, 844));
  await tester.scrollUntilVisible(find.byKey(key), 300,
      scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> _toTop(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

void main() {
  group('scrolled away while it works, it still ends as it should', () {
    testWidgets('an import says how many it added and tells the app',
        (tester) async {
      final dao = _Dao();
      var told = 0;
      await _pumpSettings(tester, dao, const Key('importButton'),
          onImported: () => told++);
      await tester.tap(find.byKey(const Key('importButton')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('importField')), _valid);
      await tester.pump(); // Import is grey until there is something in it
      dao.hold = Completer();
      await tester.tap(find.byKey(const Key('importConfirm')));
      await tester.pump(const Duration(seconds: 1));
      await _toTop(tester);
      dao.hold!.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SnackBar), findsOneWidget);
      expect(told, 1);
      await tester.pumpAndSettle();
    });

    testWidgets('an export that failed says so', (tester) async {
      final dao = _Dao()..exportError = _ioError;
      await _pumpSettings(tester, dao, const Key('exportButton'));
      dao.hold = Completer();
      await tester.tap(find.byKey(const Key('exportButton')));
      await tester.pump(const Duration(seconds: 1));
      await _toTop(tester);
      dao.hold!.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_snack(tester), 'Export failed. Try again.');
      await tester.pumpAndSettle();
      // Done: nothing keeps the group any more.
      expect(find.byType(DataSection, skipOffstage: false), findsNothing);
    });

    testWidgets('an import finished after Settings was closed still tells '
        'the app', (tester) async {
      final dao = _Dao();
      var told = 0;
      await _pumpSettings(tester, dao, const Key('importButton'),
          onImported: () => told++);
      await tester.tap(find.byKey(const Key('importButton')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('importField')), _valid);
      await tester.pump(); // Import is grey until there is something in it
      dao.hold = Completer();
      await tester.tap(find.byKey(const Key('importConfirm')));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
      dao.hold!.complete();
      await tester.pump();
      expect(told, 1);
      expect(tester.takeException(), isNull);
    });
  });

  for (final (lang, importFailed, exportFailed, notJson) in const [
    (
      'en',
      'Import failed. Try again.',
      'Export failed. Try again.',
      "Chopstats can't read this. Choose the file that Export Data saved; if "
          'you pasted it, paste all of it.',
    ),
    (
      'zh',
      '导入失败，请再试一次。',
      '导出失败，请再试一次。',
      '动筷日记无法读取这些内容。请选择「导出数据」保存的文件；如果是粘贴的，请粘贴完整。',
    ),
  ]) {
    group('[$lang] L4', () {
      testWidgets('a pasted import the database refuses', (tester) async {
        final dao = _Dao()..importError = const _DiskFull();
        await _pump(tester, lang, dao);
        await tester.tap(find.byKey(const Key('importButton')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('importField')), _valid);
        await tester.pump();
        final log = await _logOf(() async {
          await tester.tap(find.byKey(const Key('importConfirm')));
          await tester.pumpAndSettle();
        });
        expect(_snack(tester), importFailed);
        _expectNoRaw();
        expect(log, contains('Import: failed (_DiskFull)'));
        expect(log, isNot(contains('Oatmeal')), reason: log);
      });

      testWidgets('a file that is no export, and an export that is damaged',
          (tester) async {
        final l = lookupAppLocalizations(Locale(lang));
        expect(messageTime(notJson), greaterThan(shortMessageTime),
            reason: 'premise: longer than a message stays by default');
        for (final (payload, said) in [
          ('not an export', notJson),
          ('[]', l.importErrNotExport),
          ('{"format":"other"}', l.importErrNotExport),
          (_valid.replaceFirst('"version":1', '"version":"x"'),
              l.importErrDamaged),
          ('{"format":"calorie_tracker_export","version":1}',
              l.importErrDamaged),
        ]) {
          final dao = _Dao();
          await _pump(tester, lang, dao);
          await tester.tap(find.byKey(const Key('importButton')));
          await tester.pumpAndSettle();
          await tester.enterText(find.byKey(const Key('importField')), payload);
          await tester.pump();
          await tester.tap(find.byKey(const Key('importConfirm')));
          await tester.pumpAndSettle();
          expect(_snack(tester), said, reason: payload);
          expect(
              tester.widget<SnackBar>(find.byType(SnackBar)).duration,
              messageTime(said),
              reason: 'up for as long as it takes to read');
          expect(dao.imported, isEmpty);
          // The next one starts with no message up.
          ScaffoldMessenger.of(tester.element(find.byType(DataSection)))
              .clearSnackBars();
          await tester.pumpAndSettle();
        }
      });

      testWidgets('a chosen file that cannot be read', (tester) async {
        final dir = Directory.systemTemp.createTempSync('ct_gone');
        addTearDown(() => dir.deleteSync(recursive: true));
        // Picked, then gone before it was read: File.length() throws a
        // FileSystemException with the path.
        final gone = '${dir.path}/chopstats-2026-12-13.json';
        final dao = _Dao();
        await _pump(tester, lang, dao, picker: _Picker([gone]));
        await tester.tap(find.byKey(const Key('importButton')));
        await tester.pumpAndSettle();
        final log = await _logOf(() async {
          await tester.tap(find.byKey(const Key('importChooseFile')));
          // Real file I/O: each await needs the real event loop, then a
          // pump for the continuation in the test's zone.
          for (var i = 0; i < 40 && find.byType(SnackBar).evaluate().isEmpty;
              i++) {
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 10)));
            await tester.pump();
          }
          await tester.pumpAndSettle();
        });
        expect(_snack(tester), importFailed);
        _expectNoRaw();
        expect(find.textContaining(dir.path), findsNothing);
        // A FileSystemException: PathNotFoundException on this platform.
        expect(log, contains('Import: a file failed (PathNotFoundException)'));
        expect(log, isNot(contains(dir.path)), reason: log);
        expect(dao.imported, isEmpty);
      });

      testWidgets('a chosen file that is not UTF-8 is refused as not JSON',
          (tester) async {
        // Review of 12a4f159: File.readAsString wraps a decoding failure in
        // a FileSystemException, which reached the catch for files that
        // could not be read and said "Import failed. Try again.", though
        // the same file fails every time. An export saved again as UTF-16
        // (with its byte-order mark) in a desktop editor is refused as the
        // parser refuses text it cannot read.
        final dir = Directory.systemTemp.createTempSync('ct_utf16');
        addTearDown(() => dir.deleteSync(recursive: true));
        final path = '${dir.path}/chopstats-2026-12-13.json';
        File(path).writeAsBytesSync([
          0xFF, 0xFE, // UTF-16LE byte-order mark
          for (final unit in _valid.codeUnits) ...[unit & 0xFF, unit >> 8],
        ]);
        final dao = _Dao();
        await _pump(tester, lang, dao, picker: _Picker([path]));
        await tester.tap(find.byKey(const Key('importButton')));
        await tester.pumpAndSettle();
        final log = await _logOf(() async {
          await tester.tap(find.byKey(const Key('importChooseFile')));
          for (var i = 0; i < 40 && find.byType(SnackBar).evaluate().isEmpty;
              i++) {
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 10)));
            await tester.pump();
          }
          await tester.pumpAndSettle();
        });
        expect(_snack(tester), notJson);
        _expectNoRaw();
        expect(find.textContaining(dir.path), findsNothing);
        expect(log, isNot(contains(dir.path)), reason: log);
        expect(dao.imported, isEmpty);
        expect(File(path).existsSync(), isFalse, reason: 'the copy is deleted');
      });

      testWidgets('a clipboard that cannot be read', (tester) async {
        tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.getData') {
            throw PlatformException(
                code: 'clipboard',
                message: 'pasteboard read failed: Oatmeal 300 kcal');
          }
          return null;
        });
        addTearDown(() => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null));
        await _pump(tester, lang, _Dao());
        await tester.tap(find.byKey(const Key('importButton')));
        await tester.pumpAndSettle();
        final log = await _logOf(() async {
          await tester.tap(find.byKey(const Key('importFromClipboard')));
          await tester.pumpAndSettle();
        });
        expect(
            tester
                .widget<Text>(find.byKey(const Key('importClipboardSize')))
                .data,
            importFailed);
        _expectNoRaw();
        expect(log, contains('Import: reading the clipboard failed '
            '(PlatformException)'));
        expect(log, isNot(contains('Oatmeal')), reason: log);
      });

      testWidgets('a FormatException that is not a refusal of the parser',
          (tester) async {
        // Nothing throws one today, but the DAO contract allows it: the
        // generic sentence, not its message (which may quote the input).
        final dao = _Dao()
          ..importError =
              const FormatException('Unexpected character', 'Oatmeal', 0);
        await _pump(tester, lang, dao);
        await tester.tap(find.byKey(const Key('importButton')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('importField')), _valid);
        await tester.pump();
        final log = await _logOf(() async {
          await tester.tap(find.byKey(const Key('importConfirm')));
          await tester.pumpAndSettle();
        });
        expect(_snack(tester), importFailed);
        _expectNoRaw();
        expect(log, contains('Import: refused (FormatException)'));
        expect(log, isNot(contains('Oatmeal')), reason: log);
      });

      testWidgets('an export that fails for another reason', (tester) async {
        final dao = _Dao()..exportError = const _DiskFull();
        await _pump(tester, lang, dao);
        await tester.tap(find.byKey(const Key('exportButton')));
        await tester.pumpAndSettle();
        expect(_snack(tester), exportFailed);
        _expectNoRaw();
      });

      testWidgets('Import is grey until there is something to import',
          (tester) async {
        await _pump(tester, lang, _Dao());
        await tester.tap(find.byKey(const Key('importButton')));
        await tester.pumpAndSettle();
        bool enabled() => tester
            .widget<FilledButton>(find.byKey(const Key('importConfirm')))
            .enabled;
        expect(enabled(), isFalse);
        await tester.enterText(find.byKey(const Key('importField')), '  ');
        await tester.pump();
        expect(enabled(), isFalse);
        await tester.enterText(find.byKey(const Key('importField')), _valid);
        await tester.pump();
        expect(enabled(), isTrue);
      });

      testWidgets('an export that cannot be written', (tester) async {
        // A full storage is named: trying again does not help there.
        for (final (error, said) in [
          (_noSpace, lookupAppLocalizations(Locale(lang)).errStorageFull),
          (_ioError, exportFailed),
        ]) {
          final dao = _Dao()..exportError = error;
          await _pump(tester, lang, dao);
          final log = await _logOf(() async {
            await tester.tap(find.byKey(const Key('exportButton')));
            await tester.pumpAndSettle();
          });
          expect(_snack(tester), said);
          _expectNoRaw();
          expect(log, contains('Export: failed (FileSystemException)'));
          expect(log, isNot(contains('chopstats-')), reason: log);
          await tester.pumpWidget(const SizedBox());
        }
      });
    });
  }
}

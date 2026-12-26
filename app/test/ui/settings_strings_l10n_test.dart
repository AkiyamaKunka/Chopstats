/// The 监控相册 toggle path and 导入数据…/导出数据… spoke English inside the
/// Chinese UI (2026-10-07 testing loop): the permission snackbar and its
/// action, the "watching is on, but…" notices, the limited-access warning
/// and its Fix button, the import dialog, every import/export result line
/// and the parser's refusals were string literals in settings_screen.dart.
/// Each is an ARB key now. These tests pump the REAL delegates in zh and
/// in en, so the Chinese actually appears and the English stays
/// byte-identical to what the literals said.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/ui/screens/settings/data_section.dart'
    show combineImportSummaries, importSummaryText;
import 'package:calorie_tracker/ui/screens/settings_screen.dart';

import 'fakes.dart';

/// One locale's expected copy. The en record IS the pre-l10n literal set,
/// except that one imported row now reads "1 row" (review r171), and that
/// an import or export that fails says a fixed sentence, without the
/// error's own text (L4).
typedef _Copy = ({
  Locale locale,
  String denied,
  String openSettings,
  String noKey,
  String paused,
  String limited,
  String fix,
  String dialogTitle,
  String dialogBody,
  String cancel,
  String importBtn,
  String imported,
  String importedKept,
  String nothingNew,
  String notJson,
  String importFailed,
  String exportFailed,
});

const _en = (
  locale: Locale('en'),
  denied: 'Chopstats needs access to your photos to log them automatically.',
  openSettings: 'Open system settings',
  noKey: 'Watch Camera Roll is on, but nothing is logged until AI Provider '
      'above is set up.',
  paused: "Watch Camera Roll is on, but the AI's daily limit is used up. New "
      'photos wait until it resets.',
  limited: "Only selected photos are shared, so new food photos won't be "
      'seen automatically. Allow access to all photos for automatic '
      'logging.',
  fix: 'Fix',
  dialogTitle: 'Import exported data',
  dialogBody: 'Choose an exported file, or paste its contents. New meals are '
      'added, and meals already on this phone stay. If you corrected a meal '
      'in the file but not on this phone, your corrected numbers are used.',
  cancel: 'Cancel',
  importBtn: 'Import',
  imported: 'Imported 1 meal.',
  importedKept: 'Imported 2 meals. 1 meal was already on this phone.',
  nothingNew: 'Nothing new to import — everything in that file is already '
      'here.',
  notJson: "Chopstats can't read this. Choose the file that Export Data saved; "
      'if you pasted it, paste all of it.',
  importFailed: 'Import failed. Try again.',
  exportFailed: 'Export failed. Try again.',
);

const _zh = (
  locale: Locale('zh'),
  denied: '自动记录需要相册访问权限。',
  openSettings: '打开系统设置',
  noKey: '监控相册已打开，但上方的「AI 服务」设置好之前，照片不会被记录。',
  paused: '监控相册已打开，但 AI 今天的额度已用完。新照片会等额度恢复后再分析。',
  limited: '目前只共享了部分选中的照片，新的食物照片不会被自动看到。'
      '请允许访问所有照片，才能自动记录。',
  fix: '去修复',
  dialogTitle: '导入数据',
  dialogBody: '选择导出的文件，或粘贴文件的内容。新的餐会加进来，'
      '这台手机上已有的餐会保留。如果某一餐你在文件里改过、在这台手机上没改过，'
      '就采用你改过的数字。',
  cancel: '取消',
  importBtn: '导入',
  imported: '已导入 1 餐。',
  importedKept: '已导入 2 餐。另有 1 餐这台手机上已经有了。',
  nothingNew: '没有可导入的新内容 —— 那个文件里的记录这里都已经有了。',
  notJson: '动筷日记无法读取这些内容。请选择「导出数据」保存的文件；如果是粘贴的，请粘贴完整。',
  importFailed: '导入失败，请再试一次。',
  exportFailed: '导出失败，请再试一次。',
);

const _validPayload = '{"format":"calorie_tracker_export","version":1,'
    '"exported_at":"2026-07-30T10:00:00.000",'
    '"tables":{"meals":[{"date":"2026-07-30"}]}}';
const _emptyPayload = '{"format":"calorie_tracker_export","version":1,'
    '"tables":{"meals":[]}}';

/// iOS "selected photos" / Android partial grant: every other method is
/// unreachable from the toggle path and says so loudly if that changes.
class _LimitedLibrary implements PhotoLibrary {
  @override
  Future<bool> hasFullAccess() async => false;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId, {int size = 160}) =>
      throw UnimplementedError();
  @override
  Future<Uint8List?> originBytesByAssetId(String assetId) =>
      throw UnimplementedError();
  @override
  Future<List<LibraryAsset>> imagesCreatedAfter(DateTime cutoff,
          {int limit = 500}) =>
      throw UnimplementedError();
  @override
  Future<List<LibraryAsset>> recentImages(int limit) =>
      throw UnimplementedError();
  @override
  Future<Map<String, LibraryAsset?>> imagesByIds(List<String> ids) =>
      throw UnimplementedError();
  @override
  Future<void> startChangeNotify(void Function() onChange) =>
      throw UnimplementedError();
  @override
  Future<void> stopChangeNotify() => throw UnimplementedError();
}

/// The merge found one row already present — the only way to reach the
/// "; N already here" sentence (the base fake never reports skips).
class _KeptDao extends FakeDao {
  @override
  Future<ImportSummary> importJson(String json) async =>
      const ImportSummary({'meals': 2}, {'meals': 1});
}

/// A non-format failure on either side: the generic "failed" sentences,
/// without the error's own text (L4; data_section_errors_test).
class _FailingDao extends FakeDao {
  @override
  Future<ImportSummary> importJson(String json) async =>
      throw StateError('disk full');
  @override
  Future<String> exportJson() async => throw StateError('disk full');
  // 1.7.0: Export writes the full file (records and pictures) through
  // the backup writer, which reads the tables here.
  @override
  Future<Map<String, List<Map<String, Object?>>>> backupRecordTables() async =>
      throw StateError('disk full');
}

void main() {
  Future<void> pump(
    WidgetTester tester,
    Locale locale, {
    FakeSettings? settings,
    FakeDao? dao,
    bool permission = true,
    PhotoLibrary? library,
    Future<void> Function()? openSystemSettings,
  }) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SettingsScreen(
          settings: settings ?? FakeSettings(apiKey: 'k'),
          analyzer: FakeAnalyzer(),
          dao: dao ?? FakeDao(),
          requestPhotoPermission: () async => permission,
          photoLibrary: library,
          openSystemSettings: openSystemSettings,
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> importVia(WidgetTester tester, String payload) async {
    await tester.tap(find.byKey(const Key('importButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('importField')), payload);
    await tester.pump();
    await tester.tap(find.byKey(const Key('importConfirm')));
    await tester.pumpAndSettle();
  }

  for (final c in <_Copy>[_zh, _en]) {
    final tag = c.locale.languageCode;

    group('[$tag] 监控相册 toggle path', () {
      testWidgets('permission denied: the sentence and its system-settings '
          'action', (tester) async {
        var opened = 0;
        await pump(tester, c.locale,
            settings: FakeSettings(
                watcherEnabled: false, watcherDisclosureSeen: true),
            permission: false,
            openSystemSettings: () async => opened++);
        await tester.tap(find.byKey(const Key('watcherToggle')));
        await tester.pumpAndSettle();
        expect(find.text(c.denied), findsOneWidget);
        expect(find.text(c.openSettings), findsOneWidget,
            reason: 'the action reuses the app-wide openSystemSettings key');
        await tester.tap(find.text(c.openSettings));
        await tester.pump();
        expect(opened, 1);
      });

      testWidgets('no usable key: "watching is on, but…"', (tester) async {
        await pump(tester, c.locale,
            settings: FakeSettings(
                apiKey: '', watcherEnabled: false, watcherDisclosureSeen: true));
        await tester.tap(find.byKey(const Key('watcherToggle')));
        await tester.pumpAndSettle();
        expect(find.text(c.noKey), findsOneWidget);
      });

      testWidgets('quota pause: the paused variant', (tester) async {
        await pump(tester, c.locale,
            settings: FakeSettings(
                apiKey: 'k', watcherEnabled: false, watcherDisclosureSeen: true)
              ..isQuotaPaused = true);
        await tester.tap(find.byKey(const Key('watcherToggle')));
        await tester.pumpAndSettle();
        expect(find.text(c.paused), findsOneWidget);
      });

      testWidgets('limited photo access: the warning and its Fix action',
          (tester) async {
        var opened = 0;
        await pump(tester, c.locale,
            settings: FakeSettings(
                apiKey: 'k', watcherEnabled: false, watcherDisclosureSeen: true),
            library: _LimitedLibrary(),
            openSystemSettings: () async => opened++);
        await tester.tap(find.byKey(const Key('watcherToggle')));
        await tester.pumpAndSettle();
        expect(find.text(c.limited), findsOneWidget);
        expect(find.text(c.fix), findsOneWidget);
        await tester.tap(find.text(c.fix));
        await tester.pump();
        expect(opened, 1);
        // Android fixes it in place instead (settings_refresh_test).
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    });

    // Design G3: the switch under 监控相册. Its default per platform is
    // AppSettings.defaultWatchGlasses (app_settings_test).
    group('[$tag] the Meta glasses photos switch', () {
      final title =
          tag == 'zh' ? '包括 Meta 眼镜拍的照片' : 'Meta Glasses Photos';
      final note = tag == 'zh'
          ? '在 Android 上，「包括 Meta 眼镜拍的照片」默认关闭：这些照片无法先在'
              '手机上检查有没有食物，打开后每一张都会不经检查就发送给 AI 服务。'
          : 'On Android, the Meta Glasses Photos switch starts off: these '
              "photos can't be checked for food on the phone first, so each "
              'one would go to the AI service unchecked.';

      testWidgets('the row under Watch Camera Roll; it switches the setting '
          'off and on', (tester) async {
        final settings = FakeSettings(watcherEnabled: true, watchGlasses: true);
        await pump(tester, c.locale, settings: settings);
        final row = find.byKey(const Key('watchGlassesRow'));
        expect(find.descendant(of: row, matching: find.text(title)),
            findsOneWidget);
        expect(
            tester.getTopLeft(row).dy,
            greaterThan(tester
                .getTopLeft(find.byKey(const Key('watcherToggle')))
                .dy),
            reason: 'under Watch Camera Roll');
        final toggle = find.byKey(const Key('watchGlassesToggle'));
        expect(tester.widget<Switch>(toggle).value, isTrue);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(settings.watchGlasses, isFalse);
        expect(tester.widget<Switch>(toggle).value, isFalse);
        await tester.tap(row); // the whole row toggles too
        await tester.pumpAndSettle();
        expect(settings.watchGlasses, isTrue);
      });

      // Owner decision 8 (2026-11-20): Android has no on-phone food check
      // for glasses photos, so the switch starts off there, and the Photos
      // footer says why, under the generic watcher sentence, whatever the
      // switch shows. iPhone checks each one and says nothing.
      testWidgets('Android: the Photos footer says why the switch starts off',
          (tester) async {
        expect(lookupAppLocalizations(c.locale).watchGlassesAndroidNote, note);
        for (final on in [false, true]) {
          await pump(tester, c.locale,
              settings: FakeSettings(watcherEnabled: on, watchGlasses: on));
          final footer = find.textContaining(note);
          expect(footer, findsOneWidget, reason: 'switch on: $on');
          final widget = tester.widget<Text>(footer);
          final text = widget.data ?? widget.textSpan!.toPlainText();
          expect(text, endsWith(note), reason: 'the last line');
          expect(
              tester.getTopLeft(footer).dy,
              greaterThan(tester
                  .getTopLeft(find.byKey(const Key('watchGlassesRow')))
                  .dy));
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      testWidgets('iPhone: no such line', (tester) async {
        await pump(tester, c.locale,
            settings: FakeSettings(watcherEnabled: true));
        expect(find.byKey(const Key('watchGlassesRow')), findsOneWidget);
        expect(find.textContaining(note), findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    });

    group('[$tag] 导入数据… / 导出数据…', () {
      testWidgets('the dialog: title, body, Cancel and Import',
          (tester) async {
        await pump(tester, c.locale);
        await tester.tap(find.byKey(const Key('importButton')));
        await tester.pumpAndSettle();
        expect(find.text(c.dialogTitle), findsOneWidget);
        expect(find.text(c.dialogBody), findsOneWidget);
        expect(find.text(c.cancel), findsOneWidget);
        expect(find.text(c.importBtn), findsOneWidget);
      });

      testWidgets('a merge reports what it did', (tester) async {
        await pump(tester, c.locale);
        await importVia(tester, _validPayload);
        expect(find.text(c.imported), findsOneWidget);
      });

      testWidgets('rows already here are counted in the same sentence',
          (tester) async {
        await pump(tester, c.locale, dao: _KeptDao());
        await importVia(tester, _validPayload);
        expect(find.text(c.importedKept), findsOneWidget);
      });

      testWidgets('an import with nothing new says so', (tester) async {
        await pump(tester, c.locale);
        await importVia(tester, _emptyPayload);
        expect(find.text(c.nothingNew), findsOneWidget);
      });

      testWidgets("the parser's refusal is spoken, not echoed in English",
          (tester) async {
        await pump(tester, c.locale);
        await importVia(tester, 'my shopping list');
        expect(find.text(c.notJson), findsOneWidget);
      });

      testWidgets('a non-format import failure: "Import failed."',
          (tester) async {
        await pump(tester, c.locale, dao: _FailingDao());
        await importVia(tester, _validPayload);
        expect(find.text(c.importFailed), findsOneWidget);
        expect(find.textContaining('disk full'), findsNothing);
      });

      testWidgets('an export failure: "Export failed."', (tester) async {
        await pump(tester, c.locale, dao: _FailingDao());
        await tester.tap(find.byKey(const Key('exportButton')));
        await tester.pumpAndSettle();
        expect(find.text(c.exportFailed), findsOneWidget);
        expect(find.textContaining('disk full'), findsNothing);
      });
    });
  }

  testWidgets('the bare-MaterialApp English fallback (every other suite) '
      'still gets the literal sentences', (tester) async {
    // settings_validation_test pins two of these through the fallback;
    // this one pins that the fallback path and the en delegate agree.
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SettingsScreen(
      settings: FakeSettings(watcherEnabled: false, watcherDisclosureSeen: true),
      analyzer: FakeAnalyzer(),
      dao: FakeDao(),
      requestPhotoPermission: () async => false,
    ))));
    await tester.tap(find.byKey(const Key('watcherToggle')));
    await tester.pumpAndSettle();
    expect(find.text(_en.denied), findsOneWidget);
  });

  // The message names what the user can check: never rows, and never the
  // photos the other phone had only looked at.
  test('an import says what came in, by name', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));
    void says(ImportSummary s, String inEnglish, String inChinese) {
      expect(importSummaryText(en, s), inEnglish);
      expect(importSummaryText(zh, s), inChinese);
    }

    says(
        const ImportSummary({
          'meals': 4384,
          'photo_ingestions': 9864,
          'body_weight': 1096,
          'activities': 1,
          'fitness_profile': 1,
        }, {}, thumbsAdded: 2192),
        'Imported 4,384 meals, 2,192 pictures, 1,096 weigh-ins and '
            '1 activity.',
        '已导入 4,384 餐、2,192 张图片、1,096 条体重记录和 1 条活动记录。');
    says(const ImportSummary({'body_measurements': 1, 'workouts': 2}, {}),
        'Imported body measurements for 1 day and 2 workouts.',
        '已导入 1 天的围度和 2 条健身记录。');
    says(const ImportSummary({'meals': 0, 'photo_ingestions': 57}, {'meals': 9}),
        en.importNothingNew, zh.importNothingNew);
    // Corrected numbers are news, on their own too.
    says(const ImportSummary({}, {'meals': 5}, mealsCorrected: 1),
        '1 meal on this phone now has your corrected numbers. '
            '4 meals were already on this phone.',
        '这台手机上有 1 餐换成了你改过的数字。另有 4 餐这台手机上已经有了。');
    // Corrected on both phones: not "everything is already here".
    says(
        combineImportSummaries(const [
          ImportSummary({}, {'meals': 5}, mealsDiffer: 1),
          ImportSummary({}, {'meals': 1}, mealsDiffer: 1),
        ]),
        "2 meals have different numbers in the file. This phone's numbers "
            'were kept. 4 meals were already on this phone.',
        '有 2 餐在文件里的数字不一样，保留了这台手机上的数字。另有 4 餐这台手机上已经有了。');
  });

  test('nothing is called already here that was left out or not read', () {
    final en = lookupAppLocalizations(const Locale('en'));
    expect(
        importSummaryText(
            en, const ImportSummary({}, {'meals': 2}, mealsSkippedDeleted: 2)),
        '2 meals you deleted on this phone were left out.');
    final newer = importSummaryText(
        en,
        const ImportSummary({'photo_ingestions': 3}, {'meals': 25},
            refused: {'meals': 25, 'photo_ingestions': 4}));
    expect(newer, startsWith('25 records in the file could not be read'));
    expect(newer, isNot(contains('already on this phone')));
  });
}

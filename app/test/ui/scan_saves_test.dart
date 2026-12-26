/// The meals a scan of the phone's photos logs are said once, when the scan
/// is over. Every one of them had a message of its own: ten photos made ten,
/// one after another for up to a minute, and one that needs the user (a meal
/// that could not be logged) waited behind them.
library;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/photo/scan_status.dart';
import 'package:calorie_tracker/ui/outcome_text.dart' show outcomeSnackbar;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/scan_saves.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart' show initializeDateFormatting;

import '../support/photo_scan_rig.dart';

final _now = DateTime(2026, 12, 20, 19, 30);

PhotoOutcome _saved(String name, num kcal, {String day = '2026-12-20'}) =>
    PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: $name',
        analysis: {
          'is_food': true,
          'meal_description': name,
          'total_calories': kcal
        },
        mealName: name,
        kcal: '${kcal.round()}',
        mealId: 1,
        mealDate: day);

void main() {
  // The names of the days, as the app's first frame loads them.
  setUpAll(initializeDateFormatting);

  final en = AppLocalizationsEn(), zh = AppLocalizationsZh();

  group('the line', () {
    void says(List<PhotoOutcome> saved, String inEnglish, String inChinese) {
      expect(scanSavesLine(en, saved, now: _now), inEnglish);
      expect(scanSavesLine(zh, saved, now: _now), inChinese);
    }

    test('one meal is said by its name, as any photo\'s', () {
      final one = _saved('Ramen', 380);
      says([one], 'Meal logged: Ramen — ~380 kcal', '已记录：Ramen —— 约 380 千卡');
      expect(scanSavesLine(en, [one], now: _now),
          outcomeSnackbar(en, one, now: _now));
      final yesterday = _saved('Ramen', 380, day: '2026-12-19');
      expect(scanSavesLine(zh, [yesterday], now: _now),
          outcomeSnackbar(zh, yesterday, now: _now));
    });

    test('several of today: how many, and their calories together', () {
      says([_saved('Ramen', 1380.4), _saved('Latte', 120.4), _saved('Rice', 0)],
          '3 meals logged — ~1,501 kcal', '已记录 3 餐 —— 共约 1,501 千卡');
    });

    test('several of one other day: with the day', () {
      says([
        _saved('Ramen', 380, day: '2026-12-19'),
        _saved('Latte', 120, day: '2026-12-19')
      ], '2 meals logged for Saturday, Dec 19 — ~500 kcal',
          '已记到12月19日周六：2 餐 —— 共约 500 千卡');
    });

    test('of several days: how many are not on Today', () {
      final today = _saved('Ramen', 380);
      final friday = _saved('Rice', 200, day: '2026-12-18');
      final saturday = _saved('Latte', 120, day: '2026-12-19');
      says([friday, today, today],
          '3 meals logged, 1 of them on an earlier day.',
          '已记录 3 餐，其中 1 餐是今天之前的。');
      says([friday, saturday, today],
          '3 meals logged, 2 of them on earlier days.',
          '已记录 3 餐，其中 2 餐是今天之前的。');
      says([friday, saturday], '2 meals logged on earlier days.',
          '已记录 2 餐，都是今天之前的。');
    });

    test('a meal without a total counts, and adds nothing', () {
      const bare = PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged');
      says([bare, _saved('Rice', 200)], '2 meals logged — ~200 kcal',
          '已记录 2 餐 —— 共约 200 千卡');
    });
  });

  group('a scan', () {
    /// The rig's own pipeline, wired as ui/di.dart wires the app's.
    (PhotoScanRig, List<String>) app() {
      final said = <String>[];
      late final PhotoScanRig rig;
      late final ScanSaves saves;
      rig = PhotoScanRig(
          notify: (o) => said.add(outcomeSnackbar(en, o)),
          notifyScanned: (o) => saves.add(o));
      saves = ScanSaves(status: rig.status, l10n: () => en, say: said.add);
      return (rig, said);
    }

    test('ten meals of a catch-up: one line, as it ends', () async {
      final (rig, said) = app();
      final whileSending = <int, List<String>>{};
      rig.analyzer.onSend = (n) async => whileSending[n] = [...said];
      for (var n = 1; n <= 10; n++) {
        rig.library.assets.add(rig.photo('p$n', n, yesterdayAt(8, n)));
        rig.analyzer.script[n] = (_) => foodReply('Meal $n', 100);
      }
      await rig.catchUp();
      expect(rig.offered, hasLength(10));
      expect(whileSending.values, everyElement(isEmpty));
      expect(said, hasLength(1));
      expect(said.single, startsWith('10 meals logged for '));
      expect(said.single, endsWith(' — ~1,000 kcal'));
    });

    test('a failure in between is said at once, in its own words', () async {
      final (rig, said) = app();
      for (var n = 1; n <= 3; n++) {
        rig.library.assets.add(rig.photo('p$n', n, yesterdayAt(8, n)));
        rig.analyzer.script[n] = (_) => foodReply('Meal $n', 100);
      }
      rig.analyzer.script[2] = (_) => const AnalysisOutcome(
          error: 'AI response was not valid JSON', wall: Duration.zero);
      final after = <int, int>{};
      rig.analyzer.onSend = (n) async => after[n] = said.length;
      await rig.catchUp();
      expect(said, hasLength(2));
      expect(said.first, isNot(contains('meals logged')));
      expect(said.last, startsWith('2 meals logged'));
      // The scan sends the oldest first: the third photo went after it.
      expect(after[3], 1);
    });

    test('one photo that arrives with the app open is said as it is logged',
        () async {
      final (rig, said) = app();
      rig.library.assets.add(rig.photo('p1', 1, yesterdayAt(12)));
      rig.analyzer.script[1] = (_) => foodReply('Ramen', 380);
      await rig.catchUp();
      expect(said, hasLength(1));
      expect(said.single, contains('Ramen — ~380 kcal'));
    });

    test('photos that could not be sent end the wait too', () async {
      final (rig, said) = app();
      for (var n = 1; n <= 3; n++) {
        rig.library.assets.add(rig.photo('p$n', n, yesterdayAt(8, n)));
        rig.analyzer.script[n] = (_) => foodReply('Meal $n', 100);
      }
      rig.analyzer.script[3] = (_) => unreachableReply;
      await rig.catchUp();
      expect(rig.status.phase, PhotoScanPhase.waiting);
      expect(said, hasLength(1));
      expect(said.single, startsWith('2 meals logged'));
    });

    test('Watch Camera Roll switched off in the middle: what was logged is '
        'said, and the photo still in flight after it', () async {
      final said = <String>[];
      final status = PhotoScanStatus();
      final saves = ScanSaves(
          status: status, l10n: () => en, say: said.add, clock: () => _now);
      final scan = status.begin(expected: ['a', 'b', 'c']);
      status.checking('a');
      saves.add(_saved('Ramen', 380));
      status.finished('a', ScanVerdict.checked);
      status.checking('b');
      expect(said, isEmpty);
      status.reset();
      expect(said, ['Meal logged: Ramen — ~380 kcal']);
      saves.add(_saved('Latte', 120));
      status.finished('b', ScanVerdict.checked);
      scan.end();
      expect(said, [
        'Meal logged: Ramen — ~380 kcal',
        'Meal logged: Latte — ~120 kcal',
      ]);
    });

    test('the next scan starts from nothing', () async {
      final said = <String>[];
      final status = PhotoScanStatus();
      final saves = ScanSaves(
          status: status, l10n: () => en, say: said.add, clock: () => _now);
      for (final name in ['Ramen', 'Latte']) {
        final scan = status.begin(expected: [name]);
        status.checking(name);
        saves.add(_saved(name, 100));
        status.finished(name, ScanVerdict.checked);
        scan.end();
      }
      expect(said, [
        'Meal logged: Ramen — ~100 kcal',
        'Meal logged: Latte — ~100 kcal',
      ]);
    });
  });

  test('a photo the user picked or shared is said by itself, scan or not',
      () async {
    final said = <String>[];
    final collected = <PhotoOutcome>[];
    final rig = PhotoScanRig(
        notify: (o) => said.add(o.mealName ?? ''), notifyScanned: collected.add);
    rig.analyzer.script[1] = (_) => foodReply('Ramen', 380);
    rig.analyzer.script[2] = (_) => foodReply('Latte', 120);
    final picked = rig.photo('p1', 1, yesterdayAt(12));
    await rig.pipeline.enqueue(IntakePhoto(
        picked.bytes!, picked.id, picked.name,
        capturedAt: yesterdayAt(12), deliberate: true));
    expect(said, ['Ramen']);
    expect(collected, isEmpty);
    // Without a place of its own (the background run) as before.
    final plain = PhotoScanRig(notify: (o) => said.add(o.mealName ?? ''));
    plain.analyzer.script[2] = (_) => foodReply('Latte', 120);
    plain.library.assets.add(plain.photo('p2', 2, yesterdayAt(13)));
    await plain.catchUp();
    expect(said, ['Ramen', 'Latte']);
  });
}

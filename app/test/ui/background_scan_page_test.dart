// Settings › Photos › Background scan: each scan says when it ran and what
// came of it, in plain words and with times as Settings writes them. The
// test page keeps the full figures (diagnostics_test).
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/background_schedule.dart';
import 'package:calorie_tracker/services/photo/glasses_check.dart';
import 'package:calorie_tracker/services/photo/photo_changes.dart'
    show LateImportStats;
import 'package:calorie_tracker/ui/screens/settings/background_scan_page.dart';
import 'package:calorie_tracker/ui/widgets/headings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';

final _now = DateTime(2026, 12, 25, 15, 4);

BackgroundRunRecord _run(int hour,
        {String? stop = BackgroundStop.done,
        int listed = 0,
        int read = 0,
        int saved = 0,
        int released = 0,
        Map<String, int> left = const {}}) =>
    BackgroundRunRecord(
      start: DateTime(2026, 12, 25, hour, 5),
      end: DateTime(2026, 12, 25, hour, 5, 24),
      platform: 'ios',
      stage: BackgroundRunStage.done,
      enumerated: listed,
      offered: read,
      analyzed: read,
      saved: saved,
      released: released,
      left: left,
      stopReason: stop,
      watermarkBefore: DateTime(2026, 12, 25, 6),
      watermarkAfter: DateTime(2026, 12, 25, 13),
    );

Future<void> _pump(WidgetTester tester, {String lang = 'en'}) => pumpApp(
      tester,
      Scaffold(
        body: ListView(children: [
          BackgroundScanReport(
            details: false,
            now: () => _now,
            loadRuns: () async => [
              _run(14,
                  listed: 14,
                  read: 1,
                  saved: 1,
                  released: 1,
                  stop: BackgroundStop.budget,
                  left: {BackgroundLeft.notOffered: 1}),
              _run(12),
              _run(10, listed: 3, read: 3),
              _run(8, stop: BackgroundStop.paused),
            ],
            loadSchedule: () async => BackgroundSchedule(
                at: DateTime(2026, 12, 25, 14, 30), scheduled: true),
            loadLateImports: () async =>
                LateImportStats(lastAt: DateTime(2026, 12, 24, 9)),
            loadGlassesChecks: () async => [
              GlassesCheckEntry(
                  assetId: 'g1',
                  at: DateTime(2026, 12, 25, 12, 45),
                  outcome: GlassesCheckOutcome.logged,
                  signal: 'exif',
                  make: 'Meta AI',
                  hasGps: true,
                  lagSeconds: 7200,
                  foodScore: 0.82),
            ],
          ),
        ]),
      ),
      locale: Locale(lang),
      size: const Size(390, 1600),
    );

String _all(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.data ?? '')
    .join('\n');

void main() {
  testWidgets('what came of each scan, in words', (tester) async {
    await _pump(tester);
    for (final line in [
      'Today 2:05 PM',
      '1 photo logged; 1 left for the next scan',
      'No new photos',
      '3 photos checked, none logged',
      'Automatic analysis is paused.',
      'Today 12:45 PM · logged',
      'Next scan: scheduled. iOS holds the request and picks the time. '
          'Checked today 2:30 PM.',
    ]) {
      expect(find.text(line), findsOneWidget, reason: line);
    }
    final all = _all(tester);
    for (final raw in [
      '2026-12', 'listed', 'Scanned up to', 'EXIF', 'GPS', '0.82', 'Meta AI', //
    ]) {
      expect(all, isNot(contains(raw)));
    }
    expect(find.text('Finished.'), findsNothing);
    expect(all, isNot(contains('Used its time')),
        reason: 'the line above says what waits');
  });

  testWidgets('in Chinese', (tester) async {
    await _pump(tester, lang: 'zh');
    final l = lookupAppLocalizations(const Locale('zh'));
    expect(find.text('今天 14:05'), findsOneWidget);
    expect(find.text('已记录 1 张照片；1 张留到下次扫描'), findsOneWidget);
    expect(find.text(l.diagBgRunNoNewPhotos), findsOneWidget);
    expect(_all(tester), isNot(contains('2026-12')));
  });

  testWidgets('each section\'s title is a heading', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    final l = lookupAppLocalizations(const Locale('en'));
    for (final title in [
      l.diagBgRunsTitle,
      l.diagLateImportsTitle,
      l.diagGlassesTitle,
    ]) {
      final node = tester.getSemantics(find.text(title));
      expect(node.label, title, reason: 'a stop of its own');
      expect(node.getSemanticsData().headingLevel, sectionHeadingLevel);
    }
    handle.dispose();
  });
}

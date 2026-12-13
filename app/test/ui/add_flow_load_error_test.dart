// Log › From recent photos when the photo library cannot be listed
// (round 3, r3l10n-2).
//
// The grid printed addPhotosLoadFailed('${snap.error}'), so the Chinese
// screen read '无法加载照片：PlatformException(PHPhotosErrorDomain, The
// operation couldn’t be completed. …, null, null)', with no way to try
// again short of leaving the screen. It is now the InlineError Today and
// History use: one fixed sentence in the app language and a Retry. The
// raw error goes to the debug log only.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/services.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

/// PhotoKit's error 3300 the first time; the library as it is once
/// [broken] is cleared.
class _FlakyLibraryPicker extends FakePicker {
  bool broken = true;
  int listed = 0;

  @override
  Future<List<RecentAsset>> recentAssets({int limit = 30}) {
    listed++;
    if (broken) {
      return Future.error(PlatformException(
          code: 'PHPhotosErrorDomain',
          message: 'The operation couldn’t be completed. '
              '(PHPhotosErrorDomain error 3300.)'));
    }
    return super.recentAssets(limit: limit);
  }
}

void main() {
  test('the sentence, as pinned: no placeholder, nothing appended', () {
    expect(AppLocalizationsEn().addPhotosLoadFailed,
        "Couldn't load your photos.");
    expect(AppLocalizationsZh().addPhotosLoadFailed, '无法加载照片。');
  });

  for (final (lang, l) in [
    ('en', AppLocalizationsEn() as AppLocalizations),
    ('zh', AppLocalizationsZh()),
  ]) {
    testWidgets('[$lang] a library that cannot be listed: one fixed '
        'sentence and a Retry that lists it again', (tester) async {
      final picker = _FlakyLibraryPicker()
        ..photos = [
          IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a0', 'a0.jpg',
              capturedAt: DateTime(2026, 7, 30, 12))
        ];
      final services = makeServices(picker: picker);
      await pumpApp(tester, AddPhotoScreen(services: services),
          locale: Locale(lang));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('addPhotosLoadError')), findsOneWidget);
      expect(find.text(l.addPhotosLoadFailed), findsOneWidget);
      final texts = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '');
      for (final s in texts) {
        expect(s, isNot(contains('PlatformException')), reason: s);
        expect(s, isNot(contains('PHPhotosErrorDomain')), reason: s);
        expect(s, isNot(contains('operation')), reason: s);
      }
      expect(find.byKey(const Key('recentPhoto0')), findsNothing);

      picker.broken = false;
      await tester.tap(find.byKey(const Key('addPhotosRetry')));
      await tester.pumpAndSettle();
      expect(picker.listed, 2);
      expect(find.byKey(const Key('addPhotosLoadError')), findsNothing);
      expect(find.byKey(const Key('recentPhoto0')), findsOneWidget);
    });
  }
}

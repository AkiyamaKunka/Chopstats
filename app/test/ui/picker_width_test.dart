// Android push (ui lane, 2026-11-13): the date picker's text-scale clamp
// (kPickerMaxTextScale = 1.6) was tuned on 375-pt iPhones. Android's
// largest Display size takes a phone to 320 dp, where at font scale 2.0
// the selected '13' drew as '1' and the month as 'Novembe…' (UX run
// screenshots 46 and 46zoom). The date dialog's clamp now follows the
// screen width; the time picker, fine at those settings, keeps 1.6.
//
// Measured with Roboto, Android's own font, from the Flutter SDK's
// material_fonts (the test font's square glyphs are wider than any real
// font: without Roboto the checks run on it, which is stricter).
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/settings/app_language_sync.dart'
    show PhoneSettings;
import 'package:calorie_tracker/ui/theme/app_theme.dart';
import 'package:calorie_tracker/ui/widgets/pickers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart' show cjkFontPath;

const _roboto = 'RobotoTest';

/// Roboto's regular, medium and bold faces (the picker's header and
/// selected day are medium), or empty without the SDK's material_fonts.
List<String> _robotoPaths() {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return const [];
  final paths = [
    for (final face in const ['Regular', 'Medium', 'Bold'])
      '$root/bin/cache/artifacts/material_fonts/Roboto-$face.ttf',
  ];
  return paths.every((p) => File(p).existsSync()) ? paths : const [];
}

final bool _haveRoboto = _robotoPaths().isNotEmpty;

/// A CJK font for the Chinese header checks: the test environment has
/// none, and its fallback boxes are under half the width of a real
/// ideograph, so a Chinese date that Android cuts fitted in a test. The
/// iPhone harness's Hiragino Sans GB on macOS (Android's Noto Sans CJK
/// draws ideographs as wide); without it those checks are skipped.
const _cjk = 'CjkTest';
final bool _haveCjk = File(cjkFontPath).existsSync();

/// The text scaler Android 14 and later give Flutter at font size 2.0.
/// From Android 14 text scales non-linearly, small sizes more than large
/// (AOSP FontScaleConverterFactory's 2.0 table, the same on main): 32 sp
/// draws at 39.8 dp (1.24x), 29 sp at 37.7 (1.30x). Flutter asks the
/// platform for each whole size and interpolates in between
/// (PlatformDispatcher.scaleFontSize); the platform interpolates between
/// its table's points (FontScaleConverter.convertSpToDp).
class _Android14FontSize2 extends TextScaler {
  const _Android14FontSize2();

  static const _sp = <double>[8, 10, 12, 14, 18, 20, 24, 30, 100];
  static const _dp = <double>[16, 20, 24, 26, 30, 34, 36, 38, 100];

  /// convertSpToDp for a whole [size]: from 0 below the first point, the
  /// last point's ratio above the last.
  static double _platform(int size) {
    final sp = size.toDouble();
    var fromSp = 0.0, fromDp = 0.0;
    for (var i = 0; i < _sp.length; i++) {
      if (sp <= _sp[i]) {
        return fromDp + (_dp[i] - fromDp) * (sp - fromSp) / (_sp[i] - fromSp);
      }
      fromSp = _sp[i];
      fromDp = _dp[i];
    }
    return sp * _dp.last / _sp.last;
  }

  @override
  double scale(double fontSize) {
    final floor = fontSize.floor();
    final low = _platform(floor);
    return low + (_platform(fontSize.ceil()) - low) * (fontSize - floor);
  }

  @override
  double get textScaleFactor => 2.0;

  @override
  bool operator ==(Object other) => other is _Android14FontSize2;

  @override
  int get hashCode => textScaleFactor.hashCode;
}

Future<void> _pump(WidgetTester tester, Size size, double scale,
    {Locale locale = const Locale('en'),
    bool cjkFont = false,
    TextScaler? textScaler,
    bool clock24 = false,
    required Future<void> Function(BuildContext) open}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    locale: locale,
    theme: AppTheme.build(Brightness.light,
        cjk: locale.languageCode == 'zh',
        debugFontFamily: _haveRoboto ? _roboto : null,
        debugFontFallback: cjkFont && _haveCjk ? const [_cjk] : null),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
          textScaler: textScaler ?? TextScaler.linear(scale),
          alwaysUse24HourFormat: clock24),
      child: child!,
    ),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          key: const Key('open'),
          onPressed: () => open(context),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.byKey(const Key('open')));
  await tester.pumpAndSettle();
}

Future<void> _openDate(BuildContext context) => showAppDatePicker(
      context: context,
      initialDate: DateTime(2026, 11, 13),
      firstDate: DateTime(2020),
      lastDate: DateTime(2026, 11, 14),
      currentDate: DateTime(2026, 11, 13),
    );

/// Every day label of the shown month is laid out on one line: nothing
/// wrapped (a wrapped '13' showed only its '1' in the round cell).
void _expectDaysWhole(WidgetTester tester) {
  final grid = find.byType(CalendarDatePicker);
  for (var day = 1; day <= 30; day++) {
    final label = find.descendant(of: grid, matching: find.text('$day'));
    if (label.evaluate().isEmpty) continue; // a header digit elsewhere
    for (final element in label.evaluate()) {
      final paragraph = _firstParagraph(element.renderObject!);
      final needs = paragraph.getMaxIntrinsicWidth(double.infinity);
      expect(paragraph.size.width, greaterThanOrEqualTo(needs - 0.01),
          reason: 'day $day needs ${needs.toStringAsFixed(1)} px but got '
              '${paragraph.size.width.toStringAsFixed(1)}: it wraps');
    }
  }
}

RenderParagraph _firstParagraph(RenderObject r) => _paragraphIn(r)!;

RenderParagraph? _paragraphIn(RenderObject r) {
  if (r is RenderParagraph) return r;
  RenderParagraph? found;
  r.visitChildren((c) => found ??= _paragraphIn(c));
  return found;
}

/// The month header ('November 2026' / '2026年11月') is not cut short.
void _expectMonthWhole(WidgetTester tester, String month) {
  final header = find.text(month);
  expect(header, findsWidgets, reason: 'the month header shows');
  for (final element in header.evaluate()) {
    final paragraph = _firstParagraph(element.renderObject!);
    expect(paragraph.didExceedMaxLines, isFalse,
        reason: '"$month" is ellipsized');
  }
}

void main() {
  setUpAll(() async {
    if (_haveCjk) {
      await (FontLoader(_cjk)
            ..addFont(Future.value(ByteData.sublistView(
                File(cjkFontPath).readAsBytesSync()))))
          .load();
    }
    if (!_haveRoboto) return;
    final loader = FontLoader(_roboto);
    for (final path in _robotoPaths()) {
      loader.addFont(
          Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
    }
    await loader.load();
  });

  group('the date picker clamp follows the screen width', () {
    test('1.6 at 375 dp and wider, 0.01 less per dp below, never under 1',
        () {
      expect(datePickerMaxTextScale(430), kPickerMaxTextScale);
      expect(datePickerMaxTextScale(375), kPickerMaxTextScale);
      expect(datePickerMaxTextScale(360), closeTo(1.45, 1e-9));
      expect(datePickerMaxTextScale(320), closeTo(1.05, 1e-9));
      expect(datePickerMaxTextScale(280), 1.0);
    });

    for (final (lang, month) in const [
      ('en', 'November 2026'),
      ('zh', '2026年11月'),
    ]) {
      for (final width in const [320.0, 340.0, 350.0, 360.0, 368.0, 375.0, 411.0]) {
        testWidgets('$lang at $width dp, font 2.0: two-digit days and the '
            'month are whole', (tester) async {
          await _pump(tester, Size(width, 640), 2.0,
              locale: Locale(lang), open: _openDate);
          final grid = tester.element(find.byType(CalendarDatePicker));
          expect(MediaQuery.textScalerOf(grid).scale(1),
              datePickerMaxTextScale(width));
          _expectDaysWhole(tester);
          _expectMonthWhole(tester, month);
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('below the clamp nothing changes at 360 dp', (tester) async {
      await _pump(tester, const Size(360, 640), 1.3, open: _openDate);
      expect(
          MediaQuery.textScalerOf(
                  tester.element(find.byType(CalendarDatePicker)))
              .scale(1),
          closeTo(1.3, 1e-9));
    });

    testWidgets('the default size is never shrunk, even at 280 dp',
        (tester) async {
      await _pump(tester, const Size(280, 640), 1.0, open: _openDate);
      expect(
          MediaQuery.textScalerOf(
                  tester.element(find.byType(CalendarDatePicker)))
              .scale(1),
          1.0);
    });
  });

  // Android QA Q8: the header gives the selected date one line and cuts
  // it with an ellipsis. In Chinese at 320 dp and font size 2.0 the weekday
  // went ('11月13日周…'), and from about font size 1.3 the Chinese date
  // did not fit wider phones either. The longest dates: two-digit months
  // and days in Chinese, 'Wed' and 'May' in English.
  group('the selected-date header fits its line', () {
    final longest = {
      'en': DateTime(2026, 5, 27), // Wed, May 27
      'zh': DateTime(2026, 12, 30), // 12月30日周三
    };

    Future<void> Function(BuildContext) openAt(DateTime date) =>
        (context) => showAppDatePicker(
              context: context,
              initialDate: date,
              firstDate: DateTime(2020),
              lastDate: DateTime(2027, 12, 31),
              currentDate: date,
            );

    /// The header's date, as the dialog formats it.
    Finder headline(WidgetTester tester, DateTime date) {
      final l = MaterialLocalizations.of(
          tester.element(find.byType(DatePickerDialog)));
      return find.text(l.formatMediumDate(date));
    }

    void expectWhole(WidgetTester tester, DateTime date, String why) {
      final title = headline(tester, date);
      expect(title, findsOneWidget, reason: why);
      final paragraph = _firstParagraph(tester.renderObject(title));
      expect(paragraph.didExceedMaxLines, isFalse,
          reason: '$why: "${(tester.widget<Text>(title)).data}" is cut');
    }

    for (final lang in const ['en', 'zh']) {
      for (final width in const [320.0, 340.0, 360.0, 375.0, 411.0]) {
        for (final scale in const [1.0, 1.3, 1.6, 2.0]) {
          testWidgets('$lang at $width dp, font $scale: the longest date is '
              'whole', (tester) async {
            final date = longest[lang]!;
            await _pump(tester, Size(width, 760), scale,
                locale: Locale(lang), cjkFont: true, open: openAt(date));
            expectWhole(tester, date, 'calendar');
            expect(tester.takeException(), isNull);
          }, skip: lang == 'zh' && !_haveCjk);
        }
      }
      testWidgets('$lang at 320 dp, font 2.0: whole in the input mode too',
          (tester) async {
        final date = longest[lang]!;
        await _pump(tester, const Size(320, 760), 2.0,
            locale: Locale(lang), cjkFont: true, open: openAt(date));
        await tester.tap(find.byIcon(Icons.edit_outlined));
        await tester.pumpAndSettle();
        expect(find.byType(InputDatePickerFormField), findsOneWidget);
        expectWhole(tester, date, 'input');
        expect(tester.takeException(), isNull);
      }, skip: lang == 'zh' && !_haveCjk);
    }

    testWidgets('where the date fits, the theme\'s own headline stays',
        (tester) async {
      final date = longest['zh']!;
      await _pump(tester, const Size(411, 760), 1.0,
          locale: const Locale('zh'), cjkFont: true, open: openAt(date));
      final style = tester.widget<Text>(headline(tester, date)).style;
      expect(style?.fontSize, 32, reason: 'Material 3 headlineLarge');
    });

    testWidgets('zh at 320 dp, font 2.0: a smaller headline, not a cut one',
        (tester) async {
      final date = longest['zh']!;
      await _pump(tester, const Size(320, 760), 2.0,
          locale: const Locale('zh'), cjkFont: true, open: openAt(date));
      final style = tester.widget<Text>(headline(tester, date)).style;
      expect(style?.fontSize, lessThan(32));
      expect(style?.fontSize, greaterThanOrEqualTo(20),
          reason: 'still a headline');
    }, skip: !_haveCjk);

    test('the Android 14 stand-in scales as the platform does at 2.0', () {
      const scaler = _Android14FontSize2();
      expect(scaler.scale(14), 26);
      expect(scaler.scale(32), closeTo(39.771, 0.001));
      expect(scaler.scale(29), closeTo(37.667, 0.001));
      expect(scaler.scale(28.5), closeTo(37.5, 0.001));
      expect(scaler.scale(29) / 29, greaterThan(scaler.scale(32) / 32),
          reason: 'a smaller size is scaled more');
    });

    // Android 14 and later scale text non-linearly ([_Android14FontSize2]).
    // A headline shrunk in proportion to its 32-sp width drew wider than
    // that, the smaller size being scaled more, so where the clamp let the
    // scale through the Chinese date was still cut at font size 2.0:
    // '12月30日周…' at 345.6 dp (one Display size under the largest on a
    // 411-dp Pixel) and at every width from about 342 to 358 dp.
    for (final lang in const ['en', 'zh']) {
      for (final width in [
        for (var w = 341; w <= 359; w++) w.toDouble(),
        345.6,
        352.65,
      ]) {
        testWidgets('$lang at $width dp, Android 14 font size 2.0: the '
            'longest date is whole', (tester) async {
          final date = longest[lang]!;
          await _pump(tester, Size(width, 760), 2.0,
              locale: Locale(lang),
              cjkFont: true,
              textScaler: const _Android14FontSize2(),
              open: openAt(date));
          expectWhole(tester, date, 'calendar');
          final style = tester.widget<Text>(headline(tester, date)).style;
          expect(style?.fontSize, greaterThanOrEqualTo(20),
              reason: 'still a headline');
          expect(tester.takeException(), isNull);
        }, skip: lang == 'zh' && !_haveCjk);
      }
    }
  });

  // The app's English is American. Its date form reads the 03/12/2026 a
  // British user types for 3 December as 12 March, and the meal goes there.
  group('the date form of the phone\'s region, in English', () {
    tearDown(PhoneSettings.reset);

    /// Opens the picker on a phone in [region] and types [typed] into its
    /// input form. The dialog is still open.
    Future<Future<DateTime?>> typeOn(
        WidgetTester tester, String region, String typed,
        {Locale locale = const Locale('en')}) async {
      PhoneSettings.locales = [region];
      late Future<DateTime?> picked;
      await _pump(tester, const Size(390, 760), 1.0,
          locale: locale,
          open: (context) => picked = showAppDatePicker(
                context: context,
                initialDate: DateTime(2026, 12, 21),
                firstDate: DateTime(2020),
                lastDate: DateTime(2027, 12, 31),
                currentDate: DateTime(2026, 12, 21),
              ));
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), typed);
      await tester.pump();
      return picked;
    }

    MaterialLocalizations wordsOf(WidgetTester tester) =>
        MaterialLocalizations.of(
            tester.element(find.byType(DatePickerDialog)));

    String? hintOf(WidgetTester tester) => tester
        .widget<TextField>(find.byType(TextField))
        .decoration!
        .hintText;

    for (final (region, filled, firstDay) in const [
      ('en-GB', '21/12/2026', 1),
      ('en-IE', '21/12/2026', 1),
      ('en-AU', '21/12/2026', 1),
      ('en-NZ', '21/12/2026', 1),
      ('en-IN', '21/12/2026', 0),
      ('en-SG', '21/12/2026', 0),
    ]) {
      testWidgets('$region: the day first, as the form says and shows it',
          (tester) async {
        final picked = await typeOn(tester, region, '03/12/2026');
        final l = wordsOf(tester);
        expect(hintOf(tester), 'dd/mm/yyyy');
        expect(l.formatCompactDate(DateTime(2026, 12, 21)), filled);
        expect(l.firstDayOfWeekIndex, firstDay);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(await picked, DateTime(2026, 12, 3));
      });
    }

    // Flutter's forms for Canada and South Africa read another order than
    // their own hint asks for, so those stay American too.
    for (final region in const [
      'en-US',
      'en-CA',
      'en-ZA',
      'en-PH',
      'en-DE',
      'en',
    ]) {
      testWidgets('$region: the month first, as the form says',
          (tester) async {
        final picked = await typeOn(tester, region, '03/12/2026');
        expect(hintOf(tester), 'mm/dd/yyyy');
        expect(wordsOf(tester).firstDayOfWeekIndex, 0);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(await picked, DateTime(2026, 3, 12));
      });
    }

    testWidgets('the app in Chinese keeps its own form on a British phone',
        (tester) async {
      final picked = await typeOn(tester, 'en-GB', '2026/12/3',
          locale: const Locale('zh'));
      expect(wordsOf(tester).formatCompactDate(DateTime(2026, 12, 21)),
          '2026/12/21');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(await picked, DateTime(2026, 12, 3));
    });

    // 'Wed, 30 Sept' is longer than any American date: the header measures
    // the form it shows.
    for (final region in const ['en-GB', 'en-AU', 'en-IN']) {
      for (final width in const [320.0, 345.6, 360.0, 411.0]) {
        for (final scale in const [1.0, 1.3, 2.0]) {
          testWidgets('$region at $width dp, font $scale: the longest date '
              'is whole in the header', (tester) async {
            PhoneSettings.locales = [region];
            final date = DateTime(2026, 9, 30);
            await _pump(tester, Size(width, 760), scale,
                textScaler: scale == 2.0 ? const _Android14FontSize2() : null,
                open: (context) => showAppDatePicker(
                      context: context,
                      initialDate: date,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2027, 12, 31),
                      currentDate: date,
                    ));
            final title = find.text(wordsOf(tester).formatMediumDate(date));
            expect(title, findsOneWidget);
            expect(tester.widget<Text>(title).data, contains('30 Sept'));
            expect(
                _firstParagraph(tester.renderObject(title)).didExceedMaxLines,
                isFalse);
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  });

  testWidgets('the time picker keeps its 1.6 clamp at 320 dp', (tester) async {
    await _pump(tester, const Size(320, 640), 2.0,
        open: (c) => showAppTimePicker(
            context: c, initialTime: const TimeOfDay(hour: 13, minute: 5)));
    final dialog = tester.element(find.byType(TimePickerDialog));
    expect(MediaQuery.textScalerOf(dialog).scale(1), kPickerMaxTextScale);
    expect(tester.takeException(), isNull);
  });

  // The picker opens from a row that reads '21:30' in Chinese on every
  // phone (AppFormats.time), so it is on the same clock: Chinese always
  // 24-hour, English as the phone's 24-Hour Time switch.
  group('the time picker is on the clock of the row it opens from', () {
    Future<void> open(WidgetTester tester, String lang,
            {required bool clock24, Size size = const Size(390, 760),
            double scale = 1.0}) =>
        _pump(tester, size, scale,
            locale: Locale(lang),
            cjkFont: true,
            clock24: clock24,
            open: (c) => showAppTimePicker(
                context: c, initialTime: const TimeOfDay(hour: 21, minute: 30)));

    for (final (lang, clock24, hour, halves) in [
      ('zh', false, '21', false),
      ('zh', true, '21', false),
      ('en', false, '9', true),
      ('en', true, '21', false),
    ]) {
      testWidgets('$lang on a ${clock24 ? 24 : 12}-hour phone', (tester) async {
        await open(tester, lang, clock24: clock24);
        final dialog = find.byType(TimePickerDialog);
        final l = MaterialLocalizations.of(tester.element(dialog));
        for (final half in [
          l.anteMeridiemAbbreviation,
          l.postMeridiemAbbreviation,
        ]) {
          expect(find.descendant(of: dialog, matching: find.text(half)),
              halves ? findsOneWidget : findsNothing,
              reason: half);
        }
        expect(find.descendant(of: dialog, matching: find.text(hour)),
            findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the 24-hour dial fits a 320-dp phone at font size 2.0',
        (tester) async {
      await open(tester, 'zh',
          clock24: false, size: const Size(320, 640), scale: 2.0);
      final dialog = tester.element(find.byType(TimePickerDialog));
      expect(MediaQuery.alwaysUse24HourFormatOf(dialog), isTrue);
      expect(MediaQuery.textScalerOf(dialog).scale(1), kPickerMaxTextScale);
      expect(tester.takeException(), isNull);
    });
  });
}

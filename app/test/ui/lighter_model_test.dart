/// Gemini's lighter model, offered while the daily limit of the one in use
/// holds every request up (lib/ui/lighter_model.dart): when, and what a tap
/// does in each place that shows the pause.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/photo/scan_status.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/services/settings/retired_models.dart';
import 'package:calorie_tracker/ui/described_meals.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/lighter_model.dart';
import 'package:calorie_tracker/ui/outcome_text.dart' show dayTimeLabel;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/picked_photo_queue.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

final _en = AppLocalizationsEn();
final _zh = AppLocalizationsZh();

const _phones = <(Locale, Size, double)>[
  (Locale('en'), Size(390, 844), 1),
  (Locale('zh'), Size(390, 844), 1),
  (Locale('en'), Size(320, 568), 1),
  (Locale('en'), Size(375, 667), 53 / 17),
  (Locale('zh'), Size(375, 667), 53 / 17),
];

/// 12:05 AM tomorrow, when the pause on the screens below ends.
DateTime get _until {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day + 1, 0, 5);
}

class _Keys implements SecureKeyStore {
  final _values = <String, String>{'gemini_api_key': 'k'};
  @override
  Future<String?> read(String key) async => _values[key];
  @override
  Future<void> write(String key, String value) async => _values[key] = value;
  @override
  Future<void> delete(String key) async => _values.remove(key);
}

/// As AppSettings.setModel: another model ends the pause.
class _Settings extends FakeSettings {
  _Settings() : super(apiKey: 'k', watcherEnabled: true);

  void pause() {
    isQuotaPaused = true;
    quotaPauseUntil = _until;
  }

  @override
  set model(String name) {
    if (name != model) {
      isQuotaPaused = false;
      quotaPauseUntil = null;
    }
    super.model = name;
  }
}

/// Frames for what slides in or out: a spinner never settles.
Future<void> _frames(WidgetTester tester) async {
  for (var t = 0; t < 800; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Finder _key(String key) => find.byKey(Key(key));

/// The button says which model, is large enough for a finger, and stands
/// inside the screen.
void _expectButton(WidgetTester tester, Finder button, AppLocalizations l) {
  expect(
      find.descendant(
          of: button,
          matching: find.text(l.lighterModelUse)),
      findsOneWidget);
  final at = tester.getRect(button);
  final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
  expect(at.height, greaterThanOrEqualTo(44));
  expect(at.left, greaterThanOrEqualTo(0));
  expect(at.right, lessThanOrEqualTo(width));
}

void main() {
  setUpAll(loadIphoneFonts);
  tearDown(() {
    debugMainlandEditionReleasedOverride = null;
    debugMainlandEditionOverride = null;
  });

  group('the offer', () {
    test('stands while the daily limit of another Gemini model holds the '
        'requests up', () {
      final s = _Settings();
      expect(lighterModelFor(s), isNull, reason: 'nothing is held up');
      s.pause();
      expect(lighterModelFor(s), lighterGeminiModel);
      s
        ..model = ' $lighterGeminiModel '
        ..pause();
      expect(lighterModelFor(s), isNull, reason: 'its own limit is reached');
      s
        ..model = 'gemini-3.1-pro-preview'
        ..pause();
      expect(lighterModelFor(s), lighterGeminiModel);
      s.provider = 'openai';
      expect(lighterModelFor(s), isNull, reason: 'a name of Gemini only');
    });

    test('names no other AI service in the mainland edition', () {
      final s = _Settings()..pause();
      debugMainlandEditionReleasedOverride = true;
      debugMainlandEditionOverride = true;
      expect(mainlandEdition, isTrue);
      expect(lighterModelFor(s), isNull);
    });

    test('is a model of the list, not the default, and not switched off', () {
      expect([for (final (name, _) in kKnownModels['gemini']!) name],
          contains(lighterGeminiModel));
      expect(lighterGeminiModel, isNot(AppSettings.defaultModel));
      expect(isRetiredModel(lighterGeminiModel, DateTime(2100)), isFalse);
    });
  });

  testWidgets('a tap ends the pause of the app itself; one that comes late '
      'changes nothing', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final app = await AppSettings.load(
        prefs: await SharedPreferences.getInstance(), keyStore: _Keys());
    final store = createSettingsStore(app);
    late BuildContext page;
    await pumpApp(tester, Scaffold(body: Builder(builder: (context) {
      page = context;
      return const SizedBox();
    })));
    await app.setQuotaPauseUntil(DateTime.now().add(const Duration(hours: 3)),
        forProvider: AiProvider.gemini, revision: app.credentialRevision);
    expect(store.isQuotaPaused, isTrue);
    expect(store.canAnalyze, isFalse);
    expect(lighterModelFor(store), lighterGeminiModel);

    await useLighterModel(page, store, lighterGeminiModel);
    expect(app.model, lighterGeminiModel);
    expect(store.isQuotaPaused, isFalse);
    expect(store.canAnalyze, isTrue);
    await tester.pumpAndSettle();
    expect(find.text(_en.lighterModelInUse(lighterGeminiModel)),
        findsOneWidget);

    // The user has another service by now: its model stays as it is.
    await app.setProvider(AiProvider.openai);
    await useLighterModel(page, store, lighterGeminiModel);
    expect(app.openaiModel, AppSettings.defaultOpenaiModel);
  });

  for (final (locale, size, scale) in _phones) {
    final l = locale.languageCode == 'zh' ? _zh : _en;
    final on = '${locale.languageCode}, ${size.width.round()} pt'
        '${scale == 1 ? '' : ', the largest text'}';

    testWidgets('AI Provider ($on): under the pause, and the pause is gone '
        'after a tap', (tester) async {
      final settings = _Settings()..pause();
      await pumpApp(
          tester,
          ProviderSettingsPage(settings: settings, analyzer: FakeAnalyzer()),
          locale: locale,
          size: size,
          scale: scale);
      expect(find.text(l.lighterModelOffer(lighterGeminiModel)),
          findsOneWidget);
      final use = _key('useLighterModel');
      await tester.ensureVisible(use);
      await tester.pumpAndSettle();
      _expectButton(tester, use, l);
      expect(tester.takeException(), isNull);

      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(settings.model, lighterGeminiModel);
      expect(_key('quotaPauseBanner'), findsNothing);
      expect(
          find.text(l.lighterModelInUse(lighterGeminiModel)), findsOneWidget);
    });

    testWidgets("Today's waiting photos ($on): the tap looks at them with it",
        (tester) async {
      final settings = _Settings()..pause();
      final status = PhotoScanStatus(
          held: () =>
              settings.isQuotaPaused ? AnalysisErrorKind.quotaPaused : null);
      settings.addListener(status.refresh); // as di.dart
      final scan = status.begin(expected: ['a', 'b']);
      for (final id in ['a', 'b']) {
        status.finished(id, ScanVerdict.waiting,
            kind: AnalysisErrorKind.quotaPaused);
      }
      scan.end();
      final models = <String>[];
      final looked = Completer<void>();
      await pumpApp(
          tester,
          Scaffold(
              body: TodayScreen(
                  dao: FakeDao(),
                  scanStatus: status,
                  settings: settings,
                  onRetryScan: () {
                    models.add(settings.model);
                    return looked.future;
                  })),
          locale: locale,
          size: size,
          scale: scale);
      final use = _key('photoScanUseLighter');
      await tester.scrollUntilVisible(use, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(_key('photoScanCaption'), findsOneWidget, reason: 'the reason');
      expect(find.text(l.lighterModelOffer(lighterGeminiModel)),
          findsOneWidget);
      expect(_key('photoScanRetry'), findsNothing);
      _expectButton(tester, use, l);
      expect(tester.takeException(), isNull);

      await tester.tap(use);
      await _frames(tester);
      expect(models, [lighterGeminiModel], reason: 'in use before the look');
      expect(use, findsNothing);
      // The row is shorter now; at the largest text it is above the screen.
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      final retry = _key('photoScanRetry');
      await _frames(tester);
      expect(tester.widget<FilledButton>(retry).onPressed, isNull,
          reason: 'the look is under way');
      looked.complete();
      await tester.pumpAndSettle();
      expect(models, hasLength(1));
    });

    testWidgets('the limit was reached before the app was opened ($on): no '
        'photo waits yet, and the lighter model is offered all the same',
        (tester) async {
      final settings = _Settings()..pause();
      final status = PhotoScanStatus(
          held: () =>
              settings.isQuotaPaused ? AnalysisErrorKind.quotaPaused : null,
          watching: () => true);
      settings.addListener(status.refresh); // as di.dart
      final models = <String>[];
      await pumpApp(
          tester,
          Scaffold(
              body: TodayScreen(
                  dao: FakeDao(),
                  scanStatus: status,
                  settings: settings,
                  onOpenAiProvider: () {},
                  onRetryScan: () async => models.add(settings.model))),
          locale: locale,
          size: size,
          scale: scale);
      final use = _key('photoScanUseLighter');
      await tester.scrollUntilVisible(use, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.text(l.autoScanPausedTitle), findsOneWidget);
      expect(find.text(l.lighterModelOffer(lighterGeminiModel)),
          findsOneWidget);
      expect(_key('photoScanOpenProvider'), findsNothing);
      _expectButton(tester, use, l);
      expect(tester.takeException(), isNull);

      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(models, [lighterGeminiModel], reason: 'and the photos are looked at');
      expect(_key('photoScanRow'), findsNothing);
    });

    testWidgets('a described meal ($on): the tap sends its words with it',
        (tester) async {
      final settings = _Settings()..pause();
      final executor = FakeExecutor()
        ..nextDescribe = const DescribeOutcome(
            error: "Gemini's daily limit was reached", quotaPaused: true);
      final dao = FakeDao();
      final line = DescribedMeals(
          executor: executor,
          dao: dao,
          settings: settings,
          clock: tester.binding.clock.now);
      await pumpApp(
          tester,
          Scaffold(
              body: TodayScreen(dao: dao, settings: settings, described: line)),
          locale: locale,
          size: size,
          scale: scale);
      line.add('two eggs');
      await _frames(tester);
      final use = _key('describedUseLighter');
      await tester.scrollUntilVisible(use, 200,
          scrollable: find.byType(Scrollable).first);
      await _frames(tester);
      expect(_key('describedRetry'), findsNothing,
          reason: 'it could send nothing');
      expect(
          line.reasonOf(line.entries.single, l),
          l.describedQuotaPausedLighter(
              dayTimeLabel(l, _until), lighterGeminiModel));
      _expectButton(tester, use, l);
      expect(tester.takeException(), isNull);

      final models = <String>[];
      executor
        ..nextDescribe = FakeExecutor().nextDescribe
        ..onDescribe = () async => models.add(settings.model);
      await tester.tap(use);
      await _frames(tester);
      expect(models, [lighterGeminiModel]);
      expect(executor.describedTexts, ['two eggs', 'two eggs']);
      expect(dao.meals, hasLength(1));
      await tester.pump(DescribedMeals.loggedFor);
      await tester.pumpAndSettle();
    });

    for (final button in ['describedUseLighter', 'photoScanUseLighter']) {
      testWidgets('several held by the limit ($on, $button): one tap sends '
          'them all, and the photos too', (tester) async {
        final settings = _Settings()..pause();
        final executor = FakeExecutor()
          ..nextDescribe = const DescribeOutcome(
              error: "Gemini's daily limit was reached", quotaPaused: true);
        final dao = FakeDao();
        final line = DescribedMeals(
            executor: executor,
            dao: dao,
            settings: settings,
            clock: tester.binding.clock.now);
        final status = PhotoScanStatus(
            held: () =>
                settings.isQuotaPaused ? AnalysisErrorKind.quotaPaused : null,
            watching: () => true);
        settings.addListener(status.refresh);
        var looks = 0;
        await pumpApp(
            tester,
            Scaffold(
                body: TodayScreen(
                    dao: dao,
                    settings: settings,
                    described: line,
                    scanStatus: status,
                    onRetryScan: () async => looks++)),
            locale: locale,
            size: size,
            scale: scale);
        line
          ..add('two eggs')
          ..add('a salad');
        await _frames(tester);
        await tester.scrollUntilVisible(_key(button).first, 200,
            scrollable: find.byType(Scrollable).first);
        await _frames(tester);
        executor
          ..nextDescribe = FakeExecutor().nextDescribe
          ..describedTexts.clear();
        await tester.tap(_key(button).first);
        await _frames(tester);
        expect(executor.describedTexts, ['two eggs', 'a salad']);
        expect(dao.meals, hasLength(2));
        expect(looks, 1);
        await tester.pump(DescribedMeals.loggedFor);
        await tester.pumpAndSettle();
      });
    }

    testWidgets('a picked photo ($on): the tap sends it again with it',
        (tester) async {
      final settings = _Settings()..pause();
      final picker = FakePicker()
        ..photos = [
          IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a0', '',
              capturedAt: DateTime(2026, 7, 30, 12, 5)),
        ];
      final models = <String>[];
      Future<PhotoOutcome> process(IntakePhoto photo) async {
        if (settings.isQuotaPaused) {
          return const PhotoOutcome(PhotoOutcomeKind.failed, 'paused',
              retryable: true, errorKind: AnalysisErrorKind.quotaPaused);
        }
        models.add(settings.model);
        return const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food');
      }

      final services = makeServices(
          settings: settings,
          picker: picker,
          processPhoto: process,
          pickedPhotos: PickedPhotoQueue(
              loadOriginal: picker.loadOriginal,
              process: process,
              settings: settings));
      await pumpApp(tester, const Scaffold(body: SizedBox()),
          locale: locale, size: size, scale: scale);
      unawaited(tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(MaterialPageRoute<void>(
              builder: (_) => AddPhotoScreen(services: services))));
      await _frames(tester);
      // Under the page's words at the largest text.
      await tester.scrollUntilVisible(_key('recentPhoto0'), 200,
          scrollable: find.byType(Scrollable).first);
      await _frames(tester);
      await tester.tap(_key('recentPhoto0'));
      await _frames(tester);
      expect(
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text(l.outcomeQuotaPausedLighterMsg(
                  'gemini-3.8-flash',
                  dayTimeLabel(l, _until),
                  lighterGeminiModel))),
          findsOneWidget);
      expect(_key('logManuallyButton'), findsOneWidget);
      expect(_key('retryAnalysisButton'), findsNothing,
          reason: 'it could send nothing');
      final use = _key('useLighterModel');
      await tester.ensureVisible(use);
      await _frames(tester);
      _expectButton(tester, use, l);
      expect(tester.takeException(), isNull);

      await tester.tap(use);
      await _frames(tester);
      expect(models, [lighterGeminiModel]);
      expect(
          find.text(l.lighterModelInUse(lighterGeminiModel)), findsOneWidget);
      expect(use, findsNothing);
    },
        // The dialog's three buttons are too tall for this screen in the test
        // font, which is wider.
        skip: scale > 2 && !haveIphoneFonts);
  }
}

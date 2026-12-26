// The question about sharing with an AI service (ui/ai_consent.dart) while
// the App Store's answer puts another service in use
// (AppSettings.setMainlandStore): an Allow, or a Stop, is for the service
// that the question named, and nothing goes to the other one before the user
// has allowed that one too.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/ai_consent.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/screens/leftover_flow.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;
import 'fakes.dart';

/// Gemini chosen, with a key for it and for Qwen; [allowed] as stored.
Future<AppSettings> _load(WidgetTester tester,
    {List<String> allowed = const [],
    List<String> versions = const [],
    bool mainland = false}) async {
  final keys = MemoryKeyStore();
  keys.data['gemini_api_key'] = 'gemini-key';
  keys.data['qwen_api_key'] = 'qwen-key';
  SharedPreferences.setMockInitialValues({
    'settings.ai_consent_routes': allowed,
    'settings.ai_consent_versions': versions,
    'settings.mainland_store': mainland,
  });
  return (await tester.runAsync(() async => AppSettings.load(
      prefs: await SharedPreferences.getInstance(), keyStore: keys)))!;
}

typedef _Ask = Future<bool> Function(BuildContext, SettingsStore);

/// A screen with one button, which asks as a send does; its answers.
Future<List<bool>> _screen(
    WidgetTester tester, AppSettings app, _Ask ask) async {
  final store = createSettingsStore(app);
  final answers = <bool>[];
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async => answers.add(await ask(context, store)),
          child: const Text('send'),
        ),
      ),
    ),
  ));
  return answers;
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await tester.pumpAndSettle();
}

final _allow = find.byKey(const Key('aiConsentAllow'));
final _notNow = find.byKey(const Key('aiConsentNotNow'));

/// The one question on the screen names [company].
void _expectAsked(String company) {
  expect(find.byType(AlertDialog), findsOneWidget);
  expect(
      find.descendant(
          of: find.byType(AlertDialog), matching: find.textContaining(company)),
      findsWidgets);
}

/// An iPhone, once the edition is released.
void _test(String name, Future<void> Function(WidgetTester) body) =>
    testWidgets(name, body,
        variant: TargetPlatformVariant.only(TargetPlatform.iOS));

void main() {
  setUp(() => debugMainlandEditionReleasedOverride = true);

  tearDown(() {
    debugMainlandEditionReleasedOverride = null;
    mainlandStoreAnswer = null;
  });

  _test("Allow for Gemini is no Allow for Qwen: that one's question follows",
      (tester) async {
    for (final yes in [true, false]) {
      final app = await _load(tester);
      final answers = await _screen(tester, app, ensureAiConsent);
      await _tap(tester, find.text('send'));
      _expectAsked('Google (Gemini)');
      await app.setMainlandStore(true);
      await _tap(tester, _allow);
      _expectAsked('Alibaba Cloud (Qwen)');
      expect(answers, isEmpty);
      await _tap(tester, yes ? _allow : _notNow);
      expect(find.byType(AlertDialog), findsNothing);
      expect(answers, [yes]);
      expect(app.hasAiConsent('gemini'), isTrue);
      expect(app.hasAiConsent('qwen'), yes);
      mainlandStoreAnswer = null;
    }
  });

  _test('a service the user had already allowed is not asked about again',
      (tester) async {
    final app = await _load(tester, allowed: ['gemini'], mainland: true);
    final answers = await _screen(tester, app, ensureAiConsent);
    await _tap(tester, find.text('send'));
    _expectAsked('Alibaba Cloud (Qwen)');
    await app.setMainlandStore(false);
    await _tap(tester, _allow);
    expect(find.byType(AlertDialog), findsNothing);
    expect(answers, [true]);
  });

  _test('with Watch Camera Roll on, the question before any send says that '
      'the camera roll goes too', (tester) async {
    for (final (mainland, watching) in [
      (true, true),
      (true, false),
      (false, true),
    ]) {
      mainlandStoreAnswer = null;
      final app = await _load(tester, mainland: mainland);
      await app.setWatcherEnabled(watching);
      await _screen(tester, app, ensureAiConsent);
      await _tap(tester, find.text('send'));
      _expectAsked(mainland ? 'Alibaba Cloud (Qwen)' : 'Google (Gemini)');
      expect(find.textContaining('every new photo in your library'),
          mainland && watching ? findsOneWidget : findsNothing);
      await _tap(tester, _notNow);
    }
  });

  _test("and so for a note in Edit meal, asked about anew with Gemini",
      (tester) async {
    final app = await _load(tester,
        allowed: ['gemini'], versions: ['gemini=2']);
    final answers = await _screen(tester, app, ensureMealNoteConsent);
    await _tap(tester, find.text('send'));
    _expectAsked('Google (Gemini)');
    await app.setMainlandStore(true);
    await _tap(tester, find.byKey(const Key('mealNoteConsentAllow')));
    _expectAsked('Alibaba Cloud (Qwen)');
    await _tap(tester, _notNow);
    expect(answers, [false]);
    expect(app.hasAiConsent('qwen'), isFalse);
  });

  _test('Stop Sharing takes back what was allowed for the service its dialog '
      'names, and no other', (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = await _load(tester, allowed: ['gemini', 'qwen']);
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
            body: SettingsScreen(
          settings: createSettingsStore(app),
          changes: app,
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          photoIntake: FakeIntake(),
          requestPhotoPermission: () async => true,
        ))));
    await tester.pumpAndSettle();
    final stop = find.byKey(const Key('aiStopSharingConfirm'));
    await _tap(tester, find.text('Stop Sharing with Gemini'));
    _expectAsked('Gemini');
    await app.setMainlandStore(true);
    await tester.pumpAndSettle();
    expect(find.textContaining('Gemini'), findsNothing);
    _expectAsked('Qwen');
    await _tap(tester, stop);
    expect((app.hasAiConsent('gemini'), app.hasAiConsent('qwen')),
        (true, false));
    expect(find.textContaining('nothing more is sent to Qwen'), findsOneWidget);

    await app.setMainlandStore(false);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Stop Sharing with Gemini'));
    await _tap(tester, stop);
    expect(app.hasAiConsent('gemini'), isFalse);
  });

  // The question is answered, then the photo is read, which can take a
  // while from iCloud.
  testWidgets('leftovers: a photo read while another service comes into use '
      'is not sent', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final today = isoDate(DateTime.now());
    final dao = FakeDao()
      ..put(Meal(
        id: 1,
        date: today,
        time: '12:30',
        timestamp: '${today}T12:30:00',
        source: 'app_watch',
        imageHash: '',
        analysis: const {
          'is_food': true,
          'meal_description': 'Rice',
          'total_calories': 600,
        },
      ));
    final analyzer = FakeAnalyzer();
    final picker = _SlowPicker()
      ..photos = [IntakePhoto(Uint8List.fromList([9, 9]), 'p1', 'IMG.jpg')];
    final settings =
        FakeSettings(keys: {'gemini': 'gemini-key', 'qwen': 'qwen-key'})
          ..aiConsent = {'gemini'};
    await tester.pumpWidget(MaterialApp(
        supportedLocales: const [Locale('en', 'US')],
        home: LeftoverScreen(
            services: makeServices(
                dao: dao,
                analyzer: analyzer,
                picker: picker,
                settings: settings))));
    await tester.pumpAndSettle();
    for (final sent in [false, true]) {
      if (find.byKey(const Key('leftoverMeal-1')).evaluate().isNotEmpty) {
        await _tap(tester, find.byKey(const Key('leftoverMeal-1')));
      }
      picker.read = Completer();
      await tester.tap(find.byKey(const Key('leftoverPhoto-p1')));
      await tester.pump();
      expect(find.byKey(const Key('aiConsentDialog')), findsNothing);
      if (!sent) settings.provider = 'qwen';
      picker.read.complete();
      await tester.pumpAndSettle();
      expect(analyzer.lastLeftoverCompact, sent ? isNotNull : isNull);
      if (!sent) {
        expect(find.text('Nothing was sent.'), findsOneWidget);
        expect(settings.hasAiConsent('qwen'), isFalse);
        settings.provider = 'gemini';
      }
    }
  });
}

/// Hands the photo over once [read] completes.
class _SlowPicker extends FakePicker {
  Completer<void> read = Completer();

  @override
  Future<IntakePhoto?> loadOriginal(RecentAsset asset) async {
    await read.future;
    return super.loadOriginal(asset);
  }
}

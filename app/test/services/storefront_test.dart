// Asking the App Store which country it is of (services/store/storefront
// .dart), and what the answer does to the settings: at the app's start, on
// a return to the app, and in a background run.
import 'dart:async';

import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/services/store/storefront.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;

const _stored = 'settings.mainland_store';

/// Preferences on a phone that takes no write.
class _NoWrites extends InMemorySharedPreferencesStore {
  _NoWrites() : super.empty();
  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      throw PlatformException(code: 'full');
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(storefrontChannelName);
  late List<MethodCall> asked;
  late List<String?> logged;
  final savedPrint = debugPrint;

  /// The App Store's answer from here on; null: this build has no channel.
  void store(Future<Object?> Function()? answer) =>
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          answer == null
              ? null
              : (call) {
                  asked.add(call);
                  return answer();
                });

  void answers(String? country) => store(() async => country);

  setUp(() {
    asked = [];
    logged = [];
    debugPrint = (message, {wrapWidth}) => logged.add(message);
    debugMainlandEditionReleasedOverride = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });

  tearDown(() {
    store(null);
    debugPrint = savedPrint;
    debugMainlandEditionReleasedOverride = null;
    debugDefaultTargetPlatformOverride = null;
    mainlandStoreAnswer = null;
  });

  /// The settings of an install with [prefs]; [key]: its Gemini key.
  Future<AppSettings> load(
      {Map<String, Object> prefs = const {'settings.model': 'gemini-x'},
      String? key}) async {
    SharedPreferences.setMockInitialValues(prefs);
    return AppSettings.load(
        prefs: await SharedPreferences.getInstance(),
        keyStore: MemoryKeyStore()
          ..data.addAll({'gemini_api_key': ?key}));
  }

  /// A test in the test's own time, which must leave these two unset.
  void timed(String name, Future<void> Function(WidgetTester tester) body) =>
      testWidgets(name, (tester) async {
        try {
          await body(tester);
        } finally {
          debugPrint = savedPrint;
          debugDefaultTargetPlatformOverride = null;
        }
      });

  Future<bool?> onDisk() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getBool(_stored);
  }

  group('appStoreCountry', () {
    test("StoreKit's own word, asked for with nothing else", () async {
      answers('CHN');
      expect(await appStoreCountry(), 'CHN');
      expect(asked.single.method, 'country');
      expect(asked.single.arguments, isNull);
    });

    test('null: no channel, a platform error, an empty answer or none',
        () async {
      store(null);
      expect(await appStoreCountry(), isNull);
      store(() => throw PlatformException(code: 'no', message: 'a reason'));
      expect(await appStoreCountry(), isNull);
      store(() async => 5);
      expect(await appStoreCountry(), isNull);
      answers('');
      expect(await appStoreCountry(), isNull);
      answers(null);
      expect(await appStoreCountry(), isNull);
      expect(logged, isEmpty);
    });

    timed('null after two seconds without a reply', (tester) async {
      store(() => Completer<Object?>().future);
      String? country = 'not answered';
      unawaited(appStoreCountry().then((c) => country = c));
      await tester.pump(const Duration(milliseconds: 1999));
      expect(country, 'not answered');
      await tester.pump(const Duration(milliseconds: 1));
      expect(country, isNull);
    });

    test('not an iPhone: null, and nothing is asked', () async {
      answers('CHN');
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await appStoreCountry(), isNull);
      expect(asked, isEmpty);
    });
  });

  group('askMainlandStore', () {
    test('CHN is the mainland; every other country is not', () async {
      final s = await load();
      for (final (country, mainland) in const [
        ('CHN', true),
        ('USA', false),
        ('CHN', true),
        ('HKG', false),
        ('MAC', false),
        ('TWN', false),
        ('CHE', false),
      ]) {
        answers(country);
        expect(await askMainlandStore(s), isTrue, reason: country);
        expect(mainlandEdition, mainland, reason: country);
        expect(await onDisk(), mainland, reason: country);
      }
    });

    test('without an answer everything stays as it was', () async {
      final s = await load(prefs: {_stored: true});
      for (final none in <Future<Object?> Function()?>[
        null,
        () async => null,
        () async => '',
        () => throw PlatformException(code: 'no'),
      ]) {
        store(none);
        expect(await askMainlandStore(s), isFalse);
        expect(mainlandEdition, isTrue);
        expect(await onDisk(), isTrue);
      }
    });

    test('only the yes or no is kept: no country is stored or logged',
        () async {
      final s = await load();
      final prefs = await SharedPreferences.getInstance();
      final before = prefs.getKeys();
      for (final country in const ['CHN', 'USA', 'CHN']) {
        answers(country);
        await askMainlandStore(s);
      }
      await prefs.reload();
      expect(prefs.getKeys(), {
        ...before,
        _stored,
        'settings.credential_revision',
      });
      for (final key in prefs.getKeys()) {
        expect('${prefs.get(key)}', isNot(matches('CHN|USA')), reason: key);
      }
      expect(logged, isEmpty);
    });

    test('a phone that stores nothing has it all the same', () async {
      final s = await load();
      SharedPreferencesStorePlatform.instance = _NoWrites();
      answers('CHN');
      expect(await askMainlandStore(s), isTrue);
      expect(mainlandEdition, isTrue);
      expect(logged.single, isNot(contains('CHN')));
    });

    test('not released, or not an iPhone: nothing is asked, applied or '
        'stored', () async {
      final s = await load();
      answers('CHN');
      debugMainlandEditionReleasedOverride = false;
      expect(await askMainlandStore(s), isFalse);
      await askMainlandStoreForRun(s);
      await settleMainlandStore(s, phoneRegion: () => 'CN');
      debugMainlandEditionReleasedOverride = true;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await askMainlandStore(s), isFalse);
      await askMainlandStoreForRun(s);
      await settleMainlandStore(s, phoneRegion: () => 'CN');
      expect(asked, isEmpty);
      expect(mainlandStoreAnswer, isNull);
      expect(await onDisk(), isNull);
    });
  });

  group("the app's start (settleMainlandStore)", () {
    test('a known answer counts at once; the new one is not waited for',
        () async {
      final s = await load(prefs: {_stored: true});
      final reply = Completer<Object?>();
      store(() => reply.future);
      await settleMainlandStore(s, phoneRegion: () => 'US');
      expect(asked, hasLength(1));
      expect(mainlandEdition, isTrue, reason: 'as it was stored');
      reply.complete('USA');
      await pumpEventQueue();
      expect(mainlandEdition, isFalse, reason: 'the App Store has moved');
      expect(await onDisk(), isFalse);
    });

    test('a first start waits for the answer', () async {
      final s = await load();
      final reply = Completer<Object?>();
      store(() => reply.future);
      var settled = false;
      final start = settleMainlandStore(s, phoneRegion: () => 'US')
          .then((_) => settled = true);
      await pumpEventQueue();
      expect(settled, isFalse);
      reply.complete('CHN');
      await start;
      expect(mainlandEdition, isTrue);
      expect(await onDisk(), isTrue);
    });

    for (final (region, key, mainland) in const [
      ('CN', null, true),
      ('CN', 'a-key', false),
      ('US', null, false),
      ('HK', null, false),
      (null, null, false),
    ]) {
      timed(
          'no answer in two seconds, region $region, '
          '${key == null ? 'no key' : 'a key'}: '
          '${mainland ? 'the edition for this start, not stored' : 'as today'}',
          (tester) async {
        final s = await load(key: key);
        store(() => Completer<Object?>().future);
        var settled = false;
        unawaited(settleMainlandStore(s, phoneRegion: () => region)
            .then((_) => settled = true));
        await tester.pump(const Duration(milliseconds: 1999));
        expect(settled, isFalse);
        await tester.pump(const Duration(milliseconds: 1));
        expect(settled, isTrue, reason: 'never longer than two seconds');
        expect(mainlandEdition, mainland);
        expect(s.provider,
            mainland ? AiProvider.qwen : AiProvider.gemini);
        expect((await SharedPreferences.getInstance()).getBool(_stored),
            isNull);
      });
    }

    test('an answer after that start is the one that counts', () async {
      final s = await load();
      store(null);
      await settleMainlandStore(s, phoneRegion: () => 'CN');
      expect(mainlandEdition, isTrue);
      answers('USA');
      await askMainlandStore(s); // the next return to the app
      expect(mainlandEdition, isFalse);
      expect(await onDisk(), isFalse);
    });
  });

  group('a background run (askMainlandStoreForRun)', () {
    test('goes by the answer it gets, and writes nothing', () async {
      for (final (stored, country, mainland) in const [
        (false, 'CHN', true),
        (true, 'USA', false),
        (null, 'CHN', true),
      ]) {
        mainlandStoreAnswer = null; // each run has its own engine
        final s = await load(prefs: {
          'settings.model': 'gemini-x',
          _stored: ?stored,
        });
        final prefs = await SharedPreferences.getInstance();
        final before = prefs.getKeys();
        var told = 0;
        s.addListener(() => told++);
        answers(country);
        await askMainlandStoreForRun(s);
        expect(mainlandEdition, mainland);
        expect(s.provider,
            mainland ? AiProvider.qwen : AiProvider.gemini);
        expect(await onDisk(), stored);
        expect(prefs.getKeys(), before);
        expect(told, 0);
      }
    });

    test('without an answer it goes by what the app stored', () async {
      for (final stored in [true, false]) {
        mainlandStoreAnswer = null;
        final s = await load(prefs: {_stored: stored});
        store(null);
        await askMainlandStoreForRun(s);
        expect(mainlandEdition, stored);
      }
    });
  });
}

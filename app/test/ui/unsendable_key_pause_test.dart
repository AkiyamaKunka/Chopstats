// An API key with a character no request can carry (a zero-width space, an
// accented letter, a full-width character picked up by a copy) is refused
// on the phone, and nothing is sent (api_key_chars_test.dart). Photos and
// the Watch Camera Roll pause said "the provider rejected the API key" all
// the same: a provider that was never asked. They now say what is wrong
// with the key, and the automatic scan's pause is one of its own kind: one
// notice, the photos kept, lifted by the key copied again. Real settings,
// analyzer, pipeline and pause; only the network is a fake.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/api_key_chars.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/coach_strings.dart' show localizationsFor;
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_theme_harness.dart';
import 'background_glue_test.dart' show EmittingIntake, photo;
import 'fakes.dart' show FakeDao;

class _MemKeys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

IntakePhoto _auto(int n) =>
    IntakePhoto(Uint8List.fromList([n, n, n]), 'k$n', 'IMG_$n.jpg');

/// A photo the user added by hand.
IntakePhoto _picked(int n) => IntakePhoto(
    Uint8List.fromList([n, n, n]), 'k$n', 'IMG_$n.jpg',
    deliberate: true);

const _goodKey = 'sk-test-abc';

/// A key as a copy spoils it, by what it picked up.
const _spoiltKeys = {
  'a zero-width space': 'sk-test-\u200Babc',
  'an accented letter': 'sk-t\u00E9st-abc',
  'a full-width letter': 'sk-test-\uFF21bc',
};

/// The provider: it takes [_goodKey], rejects any other key it is sent,
/// and keeps the key of each request.
class _Provider {
  final List<String> asked = [];

  late final http.Client client = MockClient((req) async {
    final key = '${req.headers['Authorization']}'.replaceFirst('Bearer ', '');
    asked.add(key);
    if (key != _goodKey) {
      return http.Response(
          jsonEncode({
            'error': {'message': 'Incorrect API key provided.'},
          }),
          401);
    }
    return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {
                'role': 'assistant',
                'content': jsonEncode({
                  'is_food': true,
                  'total_calories': 420,
                  'meal_description': 'Fried rice',
                  'food_items': [
                    {'name': 'Fried rice', 'estimated_calories': 420},
                  ],
                }),
              },
            },
          ],
        }),
        200);
  });

  OpenAiAnalyzer analyzer(AppSettings s) => OpenAiAnalyzer(s,
      normalizer: (b) async => b, sleep: (_) async {}, client: client);
}

Future<AppSettings> _onOpenAi(String key, {_MemKeys? keys}) async {
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: keys ?? _MemKeys());
  await s.setProvider(AiProvider.openai);
  await s.setOpenaiApiKey(key);
  return s;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final en = AppLocalizationsEn();
  final zh = AppLocalizationsZh();

  setUpAll(loadIphoneFonts);

  setUp(() => SharedPreferences.setMockInitialValues({
        'settings.watcher_enabled': true,
        'settings.lookback_days': 2,
      }));

  test('a key that cannot be sent is a kind of its own, not a rejected key',
      () {
    for (final site in apiKeySites.values) {
      expect(classifyAnalysisError(apiKeyUnsendableMessage('OpenAI', site)),
          AnalysisErrorKind.unsendableKey,
          reason: site);
    }
    // A provider that did answer keeps its own kind.
    expect(classifyAnalysisError('OpenAI rejected the API key.'),
        AnalysisErrorKind.rejectedKey);
  });

  test('a photo says what is wrong with the key and what to do, never '
      '"rejected"', () async {
    for (final MapEntry(key: what, value: key) in _spoiltKeys.entries) {
      final provider = _Provider();
      final s = await _onOpenAi(key);
      final out = await PhotoPipeline(
              dao: FakeDao(), analyzer: provider.analyzer(s))
          .process(_picked(1));
      expect(provider.asked, isEmpty, reason: what);
      expect(out.kind, PhotoOutcomeKind.failed, reason: what);
      expect(outcomeBody(en, out),
          "The API key in Settings has a character that can't be sent — copy "
          'the key again.',
          reason: what);
      expect(outcomeBody(zh, out),
          '设置里的 API Key 含有无法发送的字符 —— 请重新复制 Key。',
          reason: what);
      // The dialog of a photo picked by hand, and the snackbar.
      for (final (l, rejected) in [(en, 'rejected'), (zh, '拒绝')]) {
        final body = outcomeBody(l, out);
        expect(outcomeBody(l, out, deliberate: true), body, reason: what);
        expect(outcomeSnackbar(l, out), contains(body), reason: what);
        expect(outcomeSnackbar(l, out), isNot(contains(rejected)),
            reason: what);
      }
    }
  });

  // A shared photo's failure is said in a snackbar and nowhere else, and
  // the line ends with what to do. The whole explanation, which Test This
  // Provider gives, is taller than the screen at the largest text size. The
  // line of a photo that failed for good is longer still: it ends with
  // where to retry it.
  for (final AppLocalizations l in [en, zh]) {
    testWidgets('${l.localeName}: the snackbar fits a phone at the largest '
        'text size', (tester) async {
      const phone = Size(390, 844);
      for (final line in [
        l.outcomeFailedKeptMsg(l.errKeyUnsendable),
        for (final reason in [
          l.errAnswerCutOff,
          l.errBadModel,
          l.errBadPhoto,
          l.errBadResponse,
          l.errKeyUnsendable,
          l.errPhotoNotSaved,
          l.errRejectedKey,
        ])
          l.outcomeFailedFinalMsg(reason),
      ]) {
        await pumpApp(
            tester,
            Scaffold(
                body: Builder(
                    builder: (context) => TextButton(
                        onPressed: () => ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(line))),
                        child: const Text('show')))),
            size: phone,
            locale: Locale(l.localeName),
            scale: 53 / 17);
        await tester.tap(find.text('show'));
        await tester.pumpAndSettle();
        final shown = tester.getRect(find.text(line));
        expect(shown.top, greaterThanOrEqualTo(0), reason: line);
        expect(shown.bottom, lessThanOrEqualTo(phone.height),
            reason: 'what to do is the end of the line: $line');
        await tester.pumpWidget(const SizedBox()); // no snackbar left up
      }
    }, skip: !haveIphoneFonts);
  }

  test('open app: nothing is sent, one notice across scans, the photos are '
      'kept; the key copied again lifts the pause', () async {
    final provider = _Provider();
    final s = await _onOpenAi(_spoiltKeys.values.first);
    final notes = <PhotoOutcome>[];
    final dao = FakeDao();
    final pipeline = PhotoPipeline(
        dao: dao,
        analyzer: provider.analyzer(s),
        notify: notes.add,
        latch: autoScanLatchFor(s));
    for (var scan = 0; scan < 2; scan++) {
      for (var n = 1; n <= 3; n++) {
        final out = await pipeline.process(_auto(n));
        expect(out.kind, PhotoOutcomeKind.failed);
        expect(out.retryable, isTrue, reason: 'scan $scan photo $n kept');
        expect(out.errorKind, AnalysisErrorKind.unsendableKey);
      }
    }
    expect(provider.asked, isEmpty);
    expect(dao.ledger, isEmpty, reason: 'released, never burned to failed');
    expect(notes, hasLength(1), reason: 'one problem, not one per photo');
    expect(outcomeSnackbar(en, notes.single), isNot(contains('rejected')));
    expect(s.analysisBlockedKind, 'unsendableKey');
    expect(s.canAutoAnalyze, isFalse);
    expect(s.canAnalyze, isTrue, reason: 'a photo added by hand still tries');

    // Another spoilt copy is another pause, said again.
    await s.setOpenaiApiKey(_spoiltKeys.values.last);
    expect(s.analysisBlockedKind, isNull);
    await pipeline.process(_auto(1));
    expect(s.analysisBlockedKind, 'unsendableKey');
    expect(notes, hasLength(2));

    // The key as the provider shows it: lifted, and the photo goes through.
    await s.setOpenaiApiKey(_goodKey);
    expect(s.analysisBlockedKind, isNull);
    expect(s.canAutoAnalyze, isTrue);
    expect((await pipeline.process(_auto(1))).kind, PhotoOutcomeKind.saved);
    expect(provider.asked, [_goodKey]);
  });

  test('a key the provider itself rejects is still a rejected key', () async {
    final provider = _Provider();
    final s = await _onOpenAi('sk-test-revoked');
    final notes = <PhotoOutcome>[];
    await PhotoPipeline(
            dao: FakeDao(),
            analyzer: provider.analyzer(s),
            notify: notes.add,
            latch: autoScanLatchFor(s))
        .process(_auto(1));
    expect(provider.asked, ['sk-test-revoked']);
    expect(s.analysisBlockedKind, 'rejectedKey');
    expect(outcomeSnackbar(en, notes.single), contains(en.errRejectedKey));
  });

  test('closed app: the background run pauses the same way with one card, '
      'and keeps the photos for the key copied again', () async {
    final provider = _Provider();
    final prefs = await SharedPreferences.getInstance();
    final keys = _MemKeys();
    final app = await _onOpenAi(_spoiltKeys.values.first, keys: keys);
    final intake = EmittingIntake()..batch = [photo(1), photo(2), photo(3)];
    final dao = FakeDao();
    final cards = <(String, String)>[];
    // Each run loads its own settings, as a background isolate does.
    Future<String?> run() async {
      final s = await AppSettings.load(prefs: prefs, keyStore: keys);
      final recorder = BackgroundRunRecorder(prefs, platform: 'android');
      await recorder.begin();
      await headlessBackfillWith(
        settings: s,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(
            dao: dao,
            analyzer: provider.analyzer(s),
            latch: autoScanLatchFor(s, rereadProfile: true)),
        showMealCard: (t, b, {payload}) async => cards.add((t, b)),
        recorder: recorder,
      );
      return recorder.current?.stopReason;
    }

    expect(await run(), BackgroundStop.paused);
    expect(provider.asked, isEmpty);
    expect(dao.ledger, isEmpty, reason: 'kept, not burned in silence');
    expect(cards, hasLength(1));
    final (title, body) = cards.single;
    final l = localizationsFor(app.appLanguage);
    expect(title, l.autoScanPausedTitle);
    expect(body, contains("a character that can't be sent"));
    expect(body, isNot(contains('rejected')));

    // The open app reads the run's pause as the same kind.
    await app.reloadAnalysisBlock();
    expect(app.analysisBlockedKind, 'unsendableKey');

    expect(await run(), BackgroundStop.paused);
    expect(cards, hasLength(1), reason: 'one notice per pause');

    await app.setOpenaiApiKey(_goodKey);
    expect(await run(), BackgroundStop.done);
    expect(dao.meals, hasLength(3));
  });

  test('the pause line names the key, what resumes it, and no provider '
      'refusal', () {
    final until = DateTime(2026, 12, 22, 9, 30);
    final now = DateTime(2026, 12, 21, 9, 30);
    String line(l) =>
        autoScanPausedLine(l,
            kind: 'unsendableKey',
            until: until,
            provider: 'openai',
            serverBackend: 'claude',
            now: now) ??
        '(no line)';
    expect(
        line(en),
        'Watch Camera Roll is paused: the saved key has a character that '
        "can't be sent, so nothing was sent with it. Photos are kept — "
        'copying the key again into AI Provider resumes it now (next try: '
        '${dayTimeLabel(en, until, now: now)}).');
    expect(
        line(zh),
        '监控相册已暂停：保存的 Key 含有无法发送的字符，所以没有用它发送任何内容。'
        '照片都会保留 —— 重新复制 Key 并粘贴到 AI 服务里即可立即恢复'
        '（${dayTimeLabel(zh, until, now: now)} 自动再试）。');
    for (final l in [en, zh]) {
      expect(line(l), isNot(contains(l.testProvider)),
          reason: 'it cannot pass with such a key');
    }
  });
}

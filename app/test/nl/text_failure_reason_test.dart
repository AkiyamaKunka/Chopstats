/// A text request that fails for a reason a retry cannot fix says so (loop
/// find 2026-10-08). textIntent folds every failure into null, so 文字描述一餐
/// and 修改某餐 told a friend with a wrong key "联系 AI 失败，请重试" forever,
/// while the photo path on the same key said the key was rejected. The
/// analyzers now also answer [TextIntentExplainer.textIntentOutcome] with the
/// photo path's English failure line; the executor names a rejected key or
/// model and keeps spec §4 step 4's retry wording for everything else.
library;

import 'dart:convert';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/api_key_chars.dart';
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/nl/executor.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/outcome_text.dart' show dayTimeLabel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

/// The nl fake plus a failure reason, the way the real analyzers report it.
class ExplainingAnalyzer extends FakeAnalyzer implements TextIntentExplainer {
  String? nextError;
  bool nextNotJson = false;

  @override
  Future<TextIntentOutcome> textIntentOutcome(String prompt,
      {bool Function()? stillWanted}) async {
    lastPrompt = prompt;
    return TextIntentOutcome(next, error: nextError, notJson: nextNotJson);
  }
}

Future<AppSettings> _settings(AiProvider provider) async {
  SharedPreferences.setMockInitialValues(const {});
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(), keyStore: MemoryKeyStore());
  await s.setProvider(provider);
  switch (provider) {
    case AiProvider.qwen:
      await s.setQwenApiKey('sk-test-123');
    case AiProvider.openai:
      await s.setOpenaiApiKey('sk-test-123');
    case AiProvider.anthropic:
      await s.setAnthropicApiKey('sk-test-123');
    case AiProvider.gemini:
      await s.setGeminiApiKey('test-key');
    case AiProvider.server:
      await s.setServerBaseUrl('https://10.0.0.5');
      await s.setServerApiKey('upload-key');
    default:
      fail('unused provider $provider');
  }
  return s;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('zh'));

  group('executor wording', () {
    late ExplainingAnalyzer analyzer;
    late AppSettings settings;

    setUp(() async {
      analyzer = ExplainingAnalyzer();
      settings = await testSettings();
    });

    DefaultNlExecutor zh() => DefaultNlExecutor(FakeDao(), analyzer, settings,
        l10n: AppLocalizationsZh());
    DefaultNlExecutor en() => DefaultNlExecutor(FakeDao(), analyzer, settings,
        l10n: AppLocalizationsEn());

    test('a rejected key is named in both text paths, never "请重试"',
        () async {
      analyzer
        ..next = null
        ..nextError = 'The provider rejected the API key. Check Settings.';
      final chat = (await zh().handleText('午饭改成 600')).single.text;
      final describe = (await zh().describeMeal('一碗米饭')).error;
      for (final line in [chat, describe]) {
        expect(line, '❌ 服务拒绝了 API Key，请在设置里检查。');
        expect(line, isNot(contains('请重试')));
      }
      expect((await en().handleText('x')).single.text,
          '❌ The provider rejected the API key. Check the key in Settings.');
    });

    // Nothing was sent with such a key (services/analyzer/
    // api_key_chars.dart), so no provider rejected it, and the same text
    // sent again fails the same way.
    test('a key that cannot be sent is named in both text paths, in the '
        "photo path's words: never \"rejected\", never \"try again\"",
        () async {
      analyzer
        ..next = null
        ..nextError = apiKeyUnsendableMessage('Qwen', apiKeySites['qwen']!);
      for (final (executor, said, wrong) in [
        (
          en(),
          "❌ The API key in Settings has a character that can't be sent — "
              'copy the key again.',
          RegExp('rejected|try again'),
        ),
        (
          zh(),
          '❌ 设置里的 API Key 含有无法发送的字符 —— 请重新复制 Key。',
          RegExp('拒绝|请重试'),
        ),
      ]) {
        for (final line in [
          (await executor.handleText('午饭改成 600')).single.text,
          (await executor.describeMeal('一碗米饭')).error,
        ]) {
          expect(line, said);
          expect(line, isNot(contains(wrong)));
        }
      }
    });

    test("the own server's upload key that cannot be sent is named too",
        () async {
      analyzer
        ..next = null
        ..nextError = kServerKeyUnsendableMessage;
      final l = AppLocalizationsZh();
      expect((await zh().handleText('午饭改成 600')).single.text,
          '❌ ${l.errServerKeyUnsendable}');
      expect((await zh().describeMeal('一碗米饭')).error,
          '❌ ${l.errServerKeyUnsendable}');
      expect((await en().handleText('x')).single.text,
          "❌ The upload key in Settings has a character that can't be sent "
          '— copy the key again.');
    });

    test('a rejected model is named in both text paths', () async {
      analyzer
        ..next = null
        ..nextError = 'Qwen model not found — check the model name in '
            'Settings.';
      expect((await zh().handleText('x')).single.text,
          '❌ 服务不接受这个模型 —— 请在设置里检查模型名。');
      expect((await zh().describeMeal('一碗米饭')).error,
          '❌ 服务不接受这个模型 —— 请在设置里检查模型名。');
    });

    test('Doubao / OpenRouter "model not found" keep their own remedy',
        () async {
      // Neither hint says "model name", so both classified as unknown and
      // the chat said 请重试 to a model id a retry cannot fix (2026-10-12).
      analyzer
        ..next = null
        ..nextError = 'Doubao model not found — Ark needs the EXACT '
            'versioned ID from its model list, and the model must be '
            'activated (开通管理) in the Volcengine console.';
      for (final line in [
        (await zh().handleText('x')).single.text,
        (await zh().describeMeal('一碗米饭')).error!,
      ]) {
        expect(line, startsWith('❌ 豆包找不到这个模型'));
        expect(line, contains('开通管理'));
        expect(line, isNot(contains('请重试')));
      }
      // English names no Chinese console label (owner decision R-F11).
      expect((await en().handleText('x')).single.text,
          allOf(contains('must be activated in the Volcengine console'),
              isNot(contains('开通管理'))));
      analyzer.nextError = 'OpenRouter model not found — use the full slug '
          'from openrouter.ai/models (vendor/model, for example '
          'google/gemini-3.8-flash) and pick one that accepts images.';
      for (final line in [
        (await zh().handleText('x')).single.text,
        (await zh().describeMeal('一碗米饭')).error!,
      ]) {
        expect(line, contains('支持图片'));
        expect(line, contains('openrouter.ai/models'));
        expect(line, isNot(contains('请重试')));
      }
      expect((await en().handleText('x')).single.text,
          contains('accepts images'));
    });

    // Sent again, the same words are billed again and most likely end the
    // same way.
    test('an answer cut off or declined says so in both text paths, never '
        '"请重试"', () async {
      for (final (error, zhLine, enLine) in [
        (
          "The AI's answer was too long and was cut off.",
          '❌ AI 的回答太长，被截断了。请一次少记几样食物。',
          "❌ The AI's answer was too long and was cut off. Try fewer foods "
              'at a time.',
        ),
        (
          'Anthropic declined to analyze this text.',
          '❌ 服务拒绝回答，请换个说法。',
          '❌ The provider declined to answer. Try other words.',
        ),
        (
          'Gemini declined to analyze this photo.',
          '❌ 服务拒绝回答，请换个说法。',
          '❌ The provider declined to answer. Try other words.',
        ),
      ]) {
        analyzer
          ..next = null
          ..nextError = error;
        expect((await zh().handleText('x')).single.text, zhLine);
        expect((await zh().describeMeal('一碗米饭')).error, zhLine);
        expect((await en().handleText('x')).single.text, enLine);
      }
    });

    test('an empty provider balance says "top up", never "请重试"', () async {
      // A retry cannot refill an account; the chat used to say 联系 AI
      // 失败，请重试 to a friend whose DeepSeek balance hit zero (2026-10-12).
      analyzer
        ..next = null
        ..nextError =
            'Provider balance or credits exhausted — check your DeepSeek billing.';
      for (final line in [
        (await zh().handleText('x')).single.text,
        (await zh().describeMeal('一碗米饭')).error,
      ]) {
        expect(line,
            '❌ 账户余额或额度已用完，或已达到消费上限 —— 请到服务商控制台充值或调高上限。');
        expect(line, isNot(contains('请重试')));
      }
      expect((await en().handleText('x')).single.text,
          '❌ The provider account is out of credit or at a spending limit. '
          "Add credit or raise the limit in the provider's console.");
    });

    test('a project or an account the provider keeps out says what to do '
        'there, never "请重试" or a new key', () async {
      analyzer
        ..next = null
        ..nextError = 'Gemini does not let this project use the API: verify '
            'it or turn on billing in Google AI Studio. A new key in the '
            'same project does not help.';
      for (final line in [
        (await zh().handleText('x')).single.text,
        (await zh().describeMeal('一碗米饭')).error,
      ]) {
        expect(line, '❌ ${AppLocalizationsZh().errProjectBlocked}');
      }
      expect((await en().handleText('x')).single.text,
          '❌ ${AppLocalizationsEn().errProjectBlocked}');
      analyzer.nextError = 'Doubao does not let this account use the model '
          "yet: activate it in the provider's console.";
      expect((await zh().handleText('x')).single.text,
          '❌ ${AppLocalizationsZh().errModelNotActivatedDoubao}');
      analyzer.nextError = 'Qwen does not let this account use the model '
          "yet: activate it in the provider's console.";
      expect((await zh().handleText('x')).single.text,
          '❌ ${AppLocalizationsZh().errBadModelQwen}');
    });

    test("the server's refused sign-in and used-up plan are named", () async {
      analyzer
        ..next = null
        ..nextError = "The server cannot analyze right now: the server's "
            'Claude sign-in was refused (API 401); connect Claude again from '
            'the app.';
      expect((await zh().describeMeal('一碗米饭')).error,
          '❌ ${AppLocalizationsZh().errServerSignInText}');
      expect((await en().handleText('x')).single.text,
          '❌ ${AppLocalizationsEn().errServerSignInText}');
      analyzer.nextError = "The server cannot analyze right now: the server's "
          'Claude sign-in was refused (API 403): its plan has ended or a '
          'payment is past due; renew it at claude.ai.';
      expect((await zh().describeMeal('一碗米饭')).error,
          '❌ ${AppLocalizationsZh().errServerPlanEnded}');
      final at = DateTime(2030, 3, 4, 15);
      analyzer.nextError = "The server's Claude plan has reached its limit "
          'until ${at.toUtc().toIso8601String()}, so it cannot analyze right '
          'now: x.';
      expect((await zh().describeMeal('一碗米饭')).error,
          '❌ 你服务器上的 Claude 套餐额度已用完，3月4日 15:00 恢复，请到时再试。');
      analyzer.nextError = "The server's Claude model has reached its limit "
          'until ${at.toUtc().toIso8601String()}, so it cannot analyze right '
          'now: x.';
      expect((await zh().describeMeal('一碗米饭')).error,
          '❌ ${AppLocalizationsZh().errServerModelLimitText('3月4日 15:00')}');
    });

    test('the plan refusing the model for credits says "switch model"',
        () async {
      // retry:false from the Claude Plan server: the selected model needs
      // usage credits this plan lacks; 请重试 reproduces it forever.
      analyzer
        ..next = null
        ..nextError = 'The server cannot analyze right now: Fable 5 requires '
            'usage credits..';
      for (final line in [
        (await zh().handleText('x')).single.text,
        (await zh().describeMeal('一碗米饭')).error,
      ]) {
        expect(line,
            '❌ 你的服务器无法使用所选模型：Fable 5 requires usage credits —— '
            '请在 设置 › AI 服务 › 你自己的服务器 › 模型 里换一个模型。');
      }
      expect((await en().handleText('x')).single.text,
          '❌ Your server cannot use the selected model: Fable 5 requires '
          'usage credits — choose another model in Settings › AI Provider › '
          'Your own server › Model.');
    });

    test('a region-blocked CJK provider reads without a space before 在 '
        '(joinCjkSpaces, #193); a Latin one keeps it', () async {
      analyzer
        ..next = null
        ..nextError = '豆包 is not available from your current network region '
            '(check the VPN).';
      final chat = (await zh().handleText('午饭改成 600')).single.text;
      final describe = (await zh().describeMeal('一碗米饭')).error;
      for (final line in [chat, describe]) {
        expect(line, '❌ 豆包在当前网络地区不可用 —— 请检查 VPN 节点（香港等地区不支持）。');
      }
      analyzer.nextError = 'Gemini is not available from your current '
          'network region (check the VPN).';
      expect((await zh().handleText('x')).single.text,
          '❌ Gemini 在当前网络地区不可用 —— 请检查 VPN 节点（香港等地区不支持）。');
    });

    test('retryable and unknown failures keep the spec §4 step 4 wording',
        () async {
      for (final error in [
        null, // parse failure / no reason
        'Error contacting the provider (network or service issue).',
        'Provider rate/spend limit hit — will retry later.',
        'The analyzer is busy',
        'The server cannot analyze right now: the analyzer is busy with '
            'another photo.',
        'The server cannot analyze right now: You have hit your usage '
            'limit. It resets at 3pm.',
        'The server cannot analyze right now: the analysis ran but produced '
            'no usable result.',
      ]) {
        analyzer
          ..next = null
          ..nextError = error;
        expect((await zh().handleText('x')).single.text,
            '❌ 联系 AI 失败，请重试。',
            reason: '$error');
        expect((await en().handleText('x')).single.text,
            '❌ Error contacting AI. Please try again.',
            reason: '$error');
      }
    });

    // Its row stays on Today: it says why the words did not get through, and
    // that they are kept (ui/widgets/described_meals_rows.dart).
    test('Describe: no way to the AI, a busy one, and the rest', () async {
      Future<String?> said(DefaultNlExecutor executor, String? error) async {
        analyzer
          ..next = null
          ..nextError = error;
        return (await executor.describeMeal('x')).error;
      }

      const network =
          'Error contacting the provider (network or service issue).';
      expect(
          await said(zh(), network), '连不上 AI 服务（网络或服务问题）。文字已保留。');
      expect(
          await said(en(), network),
          'Could not reach the AI service (network or service issue). Your '
          'text is kept.');
      for (final busy in [
        'Provider rate/spend limit hit — will retry later.',
        'The server cannot analyze right now: the analyzer is busy with '
            'another photo.',
      ]) {
        expect(await said(zh(), busy), 'AI 现在很忙。文字已保留。');
        expect(await said(en(), busy),
            'The AI is busy right now. Your text is kept.');
      }
      for (final error in [
        null,
        'The server cannot analyze right now: the analysis ran but produced '
            'no usable result.',
      ]) {
        expect(await said(zh(), error), '❌ 联系 AI 失败，请重试。');
      }
      settings = await _settings(AiProvider.server);
      expect(await said(zh(), network), '连不上你的服务器。文字已保留。');
      expect(await said(en(), network),
          'Could not reach your server. Your text is kept.');
    });

    test('Describe: what helps is told apart', () async {
      for (final (error, help) in [
        ('Error contacting the provider (network or service issue).',
            DescribeHelp.again),
        ('The provider rejected the API key (HTTP 401).',
            DescribeHelp.settings),
        ('Provider credits exhausted — top up the account.',
            DescribeHelp.settings),
        ('The server cannot use the selected model: Fable 5 requires usage '
            'credits.', DescribeHelp.settings),
        ("The provider declined to analyze this photo.", DescribeHelp.words),
        ("The AI's answer was too long and was cut off.", DescribeHelp.words),
        (null, DescribeHelp.again),
      ]) {
        analyzer
          ..next = null
          ..nextError = error;
        expect((await en().describeMeal('x')).help, help, reason: '$error');
      }
      analyzer
        ..nextError = null
        ..next = {'intent': 'chat', 'reply': 'That is no food.'};
      expect((await en().describeMeal('a rock')).help, DescribeHelp.words);
      settings = await testSettings();
      await settings.setGeminiApiKey('');
      expect((await en().describeMeal('x')).help, DescribeHelp.settings);
    });

    // The AI did answer: "Error contacting AI" sent the user to look for a
    // connection problem (a note in Edit meal: meal_correction_executor_test).
    test('an answer in prose is one that cannot be used, not a failure to '
        'reach the AI', () async {
      analyzer
        ..next = null
        ..nextError = null
        ..nextNotJson = true;
      expect((await zh().handleText('x')).single.text,
          '❌ AI 的回答无法使用，所以没有修改。请换个说法再试。');
      expect((await zh().describeMeal('一碗米饭')).error,
          'AI 的回答无法使用。请重试，或换个说法。');
      expect((await en().handleText('x')).single.text,
          "❌ The AI's answer could not be used, so nothing changed. Try "
          'saying it another way.');
    });

    // The line of described meals sends the same words again by itself then
    // (ui/described_meals.dart). An answer is paid for, whatever it says.
    test('Describe: only a request that did not get through may pass',
        () async {
      for (final (error, notJson, passes) in [
        ('Error contacting the provider (network or service issue).', false,
            true),
        ('Provider rate/spend limit hit — will retry later.', false, true),
        ('The server cannot analyze right now: the analyzer is busy with '
            'another photo.', false, true),
        (null, true, false), // prose
        ('The server cannot analyze right now: the analysis ran but produced '
            'no usable result.', false, false),
        ('The server cannot analyze right now: You have hit your usage '
            'limit. It resets at 3pm.', false, false),
        ('Provider request failed: HTTP 400', false, false),
      ]) {
        analyzer
          ..next = null
          ..nextError = error
          ..nextNotJson = notJson;
        final out = await en().describeMeal('eggs');
        if (notJson) {
          expect(
              out.error,
              "The AI's answer could not be used. Try again, or say it "
              'another way.');
        }
        expect(out.passing, passes, reason: '$error');
      }
    });

    test('a reply that parsed still runs, whatever the error field says',
        () async {
      analyzer
        ..next = {'intent': 'chat', 'reply': '好的'}
        ..nextError = null;
      expect((await zh().handleText('x')).single.text, contains('好的'));
    });
  });

  group('analyzers report the reason', () {
    test('Qwen 401: textIntent stays null, the outcome names the key',
        () async {
      final s = await _settings(AiProvider.qwen);
      final a = createQwenAnalyzer(s,
          client: MockClient((_) async => http.Response(
              '{"error":{"code":"invalid_api_key"}}', 401)));
      expect(await a.textIntent('p'), isNull);
      final out = await (a as TextIntentExplainer).textIntentOutcome('p');
      expect(out.json, isNull);
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.rejectedKey);
    });

    test('own server 401: the outcome names the key', () async {
      final s = await _settings(AiProvider.server);
      final a = ServerAnalyzer(s,
          client: MockClient(
              (_) async => http.Response('{"error":"bad key"}', 401)));
      final out = await a.textIntentOutcome('p');
      expect(out.json, isNull);
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.rejectedKey);
    });

    test('OpenAI / Anthropic: a retired model id names the model, so the '
        'executor stops saying "try again"', () async {
      // Both post to one fixed endpoint, so a 404 is the model id. The bare
      // 'Provider request failed: HTTP 404' classified as unknown, which
      // the executor maps to nlErrorContactingAi — forever (2026-10-10).
      final oa = await _settings(AiProvider.openai);
      final oaOut = await OpenAiAnalyzer(oa,
              client: MockClient((_) async => http.Response(
                  '{"error": {"message": "The model `gpt-4o-mini` does not '
                  'exist or you do not have access to it.", "type": '
                  '"invalid_request_error", "code": "model_not_found"}}',
                  404)))
          .textIntentOutcome('p');
      expect(oaOut.json, isNull);
      expect(classifyAnalysisError(oaOut.error), AnalysisErrorKind.badModel,
          reason: '${oaOut.error}');
      final an = await _settings(AiProvider.anthropic);
      final anOut = await AnthropicAnalyzer(an,
              client: MockClient((_) async => http.Response(
                  '{"type": "error", "error": {"type": "not_found_error", '
                  '"message": "model: claude-3-5-sonnet-20241022"}}',
                  404)))
          .textIntentOutcome('p');
      expect(anOut.json, isNull);
      expect(classifyAnalysisError(anOut.error), AnalysisErrorKind.badModel,
          reason: '${anOut.error}');
    });

    test('Gemini: 401 names the key, 404 names the model, daily quota '
        'still latches the pause', () async {
      final s = await _settings(AiProvider.gemini);
      Future<TextIntentOutcome> ask(http.Response r) =>
          GeminiAnalyzer(s, client: MockClient((_) async => r))
              .textIntentOutcome('p');
      expect(
          classifyAnalysisError((await ask(http.Response(
                  '{"error":{"status":"UNAUTHENTICATED"}}', 401)))
              .error),
          AnalysisErrorKind.rejectedKey);
      expect(
          classifyAnalysisError((await ask(http.Response(
                  '{"error":{"status":"NOT_FOUND"}}', 404)))
              .error),
          AnalysisErrorKind.badModel);
      await ask(http.Response(
          '{"error": {"code": 429, "status": "RESOURCE_EXHAUSTED", "message": '
          '"Quota exceeded for quota metric '
          'generate_content_free_tier_requests limit '
          'GenerateRequestsPerDayPerProjectPerModel-FreeTier"}}',
          429));
      expect(s.isQuotaPaused, isTrue);
    });

    // It set the pause itself, and still answered "Error contacting AI.
    // Please try again."; only the next request named the pause.
    test("the request that meets Gemini's daily limit names the pause, in "
        'every text path', () async {
      for (final (l, said) in [
        (AppLocalizationsEn(), "❌ Gemini's daily limit was reached"),
        (AppLocalizationsZh(), '❌ Gemini 今天的额度已用完'),
      ]) {
        for (final ask in <Future<String?> Function(DefaultNlExecutor)>[
          (x) async => (await x.handleText('lunch was 600')).single.text,
          (x) async => (await x.describeMeal('a bowl of rice')).error,
          (x) async => (await x.correctMeal(
                  const MealCorrectionInput(
                      description: 'Coffee',
                      items: [],
                      totals: MealCorrectionTotals(
                          calories: 420, protein: 8, carbs: 50, fat: 20)),
                  'half of it'))
              .error,
        ]) {
          final s = await _settings(AiProvider.gemini);
          var sent = 0;
          final analyzer = GeminiAnalyzer(s, client: MockClient((_) async {
            sent++;
            return http.Response(
                '{"error": {"code": 429, "status": "RESOURCE_EXHAUSTED", '
                '"message": "Quota exceeded for quota metric '
                'generate_content_free_tier_requests limit '
                'GenerateRequestsPerDayPerProjectPerModel-FreeTier"}}',
                429);
          }));
          final line =
              await ask(DefaultNlExecutor(FakeDao(), analyzer, s, l10n: l));
          expect(sent, 1);
          expect(line, startsWith(said));
          // Until when, in the words of the pause's other lines.
          expect(line, contains(dayTimeLabel(l, s.quotaPauseUntil!)));
          expect(line, isNot(contains(RegExp('try again|请重试'))));
        }
      }
    });

    test('an answer in prose or a bare value says so; a failed request '
        'and a parsed reply do not', () async {
      String chat(String content) => jsonEncode({
            'choices': [
              {
                'message': {'role': 'assistant', 'content': content}
              }
            ]
          });
      final s = await _settings(AiProvider.qwen);
      Future<TextIntentOutcome> qwen(http.Response r) =>
          (createQwenAnalyzer(s, client: MockClient((_) async => r))
                  as TextIntentExplainer)
              .textIntentOutcome('p');
      for (final content in ['Sorry, which meal?', '"just a string"', '42']) {
        final out = await qwen(http.Response(chat(content), 200));
        expect(out.json, isNull, reason: content);
        expect(out.notJson, isTrue, reason: content);
        expect(out.error, isNull, reason: content);
      }
      expect((await qwen(http.Response(chat('{"intent": "chat"}'), 200)))
          .notJson, isFalse);
      expect((await qwen(http.Response('{"error":{"code":"x"}}', 500)))
          .notJson, isFalse);

      final g = await _settings(AiProvider.gemini);
      Future<TextIntentOutcome> gemini(String text) => GeminiAnalyzer(g,
              client: MockClient((_) async => http.Response(
                  jsonEncode({
                    'candidates': [
                      {
                        'content': {
                          'parts': [
                            {'text': text}
                          ]
                        }
                      }
                    ]
                  }),
                  200)))
          .textIntentOutcome('p');
      for (final text in ['Sorry, which meal?', 'true']) {
        final out = await gemini(text);
        expect(out.json, isNull, reason: text);
        expect(out.notJson, isTrue, reason: text);
      }
      expect((await gemini('[{"intent": "chat"}]')).notJson, isFalse);
    });

    test('a parsed reply carries no error', () async {
      final s = await _settings(AiProvider.qwen);
      final a = createQwenAnalyzer(s,
          client: MockClient((_) async => http.Response(
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'role': 'assistant',
                      'content': '{"intent": "chat", "reply": "hi"}'
                    }
                  }
                ]
              }),
              200)));
      final out = await (a as TextIntentExplainer).textIntentOutcome('p');
      expect(out.json, {'intent': 'chat', 'reply': 'hi'});
      expect(out.error, isNull);
    });

    test('MultiProviderAnalyzer forwards the reason of the ACTIVE provider',
        () async {
      final s = await _settings(AiProvider.qwen);
      final multi = MultiProviderAnalyzer(s,
          client: MockClient((_) async => http.Response('{}', 401)));
      final out = await askTextIntent(multi, 'p');
      expect(out.json, isNull);
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.rejectedKey);
      // And the executor, built on the real wrapper, says so.
      final exec = DefaultNlExecutor(FakeDao(), multi, s,
          l10n: AppLocalizationsZh());
      expect((await exec.describeMeal('一碗米饭')).error,
          '❌ 服务拒绝了 API Key，请在设置里检查。');
    });
  });

  // Review of the privacy lane, finding 2: at a saved server address the
  // app sends nothing to (not https://), a typed meal and a chat edit said
  // "Error contacting AI. Please try again." — a retry can never fix it.
  // Now they say what the photo path says, and a bad address likewise.
  group('own server address', () {
    tearDown(() => debugRequireHttpsServerOverride = null);

    for (final (name, l) in [
      ('en', AppLocalizationsEn()),
      ('zh', AppLocalizationsZh()),
    ]) {
      test('not https:// ($name): both text paths name it, nothing is sent',
          () async {
        debugRequireHttpsServerOverride = true;
        SharedPreferences.setMockInitialValues(const {});
        final s = await AppSettings.load(
            prefs: await SharedPreferences.getInstance(),
            keyStore: MemoryKeyStore());
        await s.setProvider(AiProvider.server);
        await s.setServerBaseUrl('http://10.0.0.5');
        await s.setServerApiKey('upload-key');
        var sent = 0;
        final a = ServerAnalyzer(s, client: MockClient((_) async {
          sent++;
          return http.Response('{}', 200);
        }));
        final ex = DefaultNlExecutor(FakeDao(), a, s, l10n: l);
        expect((await ex.handleText('lunch 500 kcal')).single.text,
            '❌ ${l.errServerNeedsHttps}');
        expect((await ex.describeMeal('a bowl of rice')).error,
            '❌ ${l.errServerNeedsHttps}');
        expect(sent, 0);
      });

      // Review of PR 74: the upload key goes only to the host it was saved
      // for. A new address saved before its key gets nothing, and the chat
      // says why in the photo path's words.
      test('a key saved for another address ($name): both text paths name '
          'it, nothing is sent', () async {
        SharedPreferences.setMockInitialValues(const {});
        final s = await AppSettings.load(
            prefs: await SharedPreferences.getInstance(),
            keyStore: MemoryKeyStore());
        await s.setProvider(AiProvider.server);
        await s.setServerBaseUrl('https://10.0.0.5');
        await s.setServerApiKey('upload-key');
        await s.setServerBaseUrl('https://10.0.0.6');
        var sent = 0;
        final a = ServerAnalyzer(s, client: MockClient((_) async {
          sent++;
          return http.Response('{}', 200);
        }));
        final ex = DefaultNlExecutor(FakeDao(), a, s, l10n: l);
        expect((await ex.handleText('lunch 500 kcal')).single.text,
            '❌ ${l.errServerKeyOtherHost}');
        expect((await ex.describeMeal('a bowl of rice')).error,
            '❌ ${l.errServerKeyOtherHost}');
        expect(sent, 0);
      });

      test('not a web address ($name): both text paths say so', () async {
        SharedPreferences.setMockInitialValues(const {});
        final s = await AppSettings.load(
            prefs: await SharedPreferences.getInstance(),
            keyStore: MemoryKeyStore());
        await s.setProvider(AiProvider.server);
        await s.setServerBaseUrl('https://10.0.0.5:5OOO');
        await s.setServerApiKey('upload-key');
        final a = ServerAnalyzer(s,
            client: MockClient((_) async => http.Response('{}', 200)));
        final ex = DefaultNlExecutor(FakeDao(), a, s, l10n: l);
        expect((await ex.handleText('lunch 500 kcal')).single.text,
            '❌ ${l.errBadServerAddress}');
        expect((await ex.describeMeal('a bowl of rice')).error,
            '❌ ${l.errBadServerAddress}');
      });
    }
  });
}

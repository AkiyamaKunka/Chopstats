// outcomeBody is what the add-flow dialog and the headless meal card show.
// English must stay byte-identical to the pipeline's own prose (older tests
// pin it); Chinese must never leak English for a recognised kind; anything
// unrecognised falls back to the raw line rather than a wrong guess.
import 'dart:io' show HandshakeException, OSError;

import 'package:calorie_tracker/core/cjk_spacing.dart' show joinCjkSpaces;
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/core/server_transport.dart'
    show
        kServerKeyOtherHostMessage,
        kServerNeedsHttpsMessage,
        serverCertificateMessage,
        serverNotHttpsMessage;
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/server_http_client.dart'
    show ServerCertificateException, ServerNotHttpsException;
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart' show initializeDateFormatting;

void main() {
  final en = AppLocalizationsEn();
  final zh = AppLocalizationsZh();

  test('English is byte-identical to the pipeline message', () {
    const saved = PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: Ramen (~600 kcal)',
        detail: 'Ramen (~600 kcal)');
    expect(outcomeBody(en, saved), saved.message);
    const skipped = PhotoOutcome(PhotoOutcomeKind.skipped, 'No food detected in this photo.');
    expect(outcomeBody(en, skipped), skipped.message);
    const dup = PhotoOutcome(PhotoOutcomeKind.duplicate,
        'Looks like a duplicate of a photo logged minutes ago.');
    expect(outcomeBody(en, dup), dup.message);
    const tracked = PhotoOutcome(PhotoOutcomeKind.alreadyTracked, 'This photo was already logged.');
    expect(outcomeBody(en, tracked), tracked.message);
    const inFlight = PhotoOutcome(PhotoOutcomeKind.inFlight,
        'This photo is still being analyzed — check back in a moment.',
        retryable: true);
    expect(outcomeBody(en, inFlight), inFlight.message);
  });

  test('a photo mid-analysis elsewhere is "still analyzing", not "already '
      'logged", in both languages', () {
    // The deliberate add used to answer 已经记录过了 for a photo the watcher
    // (or an iOS run cut off mid-analysis) was still holding (2026-10-07).
    const o = PhotoOutcome(PhotoOutcomeKind.inFlight,
        'This photo is still being analyzed — check back in a moment.',
        retryable: true);
    expect(outcomeBody(zh, o), zh.outcomeInFlightMsg);
    expect(outcomeBody(zh, o), isNot(zh.outcomeAlreadyTrackedMsg));
    expect(RegExp(r'[a-z]{4,}').hasMatch(outcomeBody(zh, o)), isFalse,
        reason: 'no English leaking into the Chinese UI');
    expect(outcomeBody(en, o), isNot(en.outcomeAlreadyTrackedMsg));
    expect(en.outcomeInFlight, isNot(en.outcomeAlreadyTracked));
    expect(zh.outcomeInFlight, isNot(zh.outcomeAlreadyTracked));
  });

  test('Chinese for every recognised failure kind, no English leaking', () {
    for (final kind in AnalysisErrorKind.values) {
      if (kind == AnalysisErrorKind.none || kind == AnalysisErrorKind.unknown) continue;
      // A terminal server refusal repeats the server's reason — realistic
      // here, since an arbitrary English reason is passed through verbatim.
      final line = switch (kind) {
        AnalysisErrorKind.serverError =>
          'The server cannot analyze right now: the analysis ran but '
              'produced no usable result.',
        AnalysisErrorKind.serverNotReady =>
          'The server cannot run its AI, so it cannot analyze right now: '
              'off.',
        _ => 'raw english line',
      };
      final o = PhotoOutcome(PhotoOutcomeKind.failed, line,
          errorKind: kind, detail: line);
      var body = outcomeBody(zh, o);
      // A model the own server's plan refuses repeats the CLI's own words
      // by design (errServerModelRefused), as the terminal serverError
      // line does; the rest of it is Chinese.
      if (kind == AnalysisErrorKind.modelRefused) {
        expect(body, startsWith('你的服务器无法使用所选模型：raw english line'));
        body = body.replaceAll('raw english line', '');
      }
      // A provider's NAME is not English leaking (Gemini's region line and
      // the one about its project are about Google's service specifically),
      // and neither is the site where the server's plan is renewed.
      expect(
          RegExp(r'[a-z]{4,}').hasMatch(
              body.replaceAll(
                  RegExp('Gemini|Google Cloud|Google|AI Studio|Claude'
                      r'|claude\.ai'),
                  '')),
          isFalse,
          reason: '$kind -> $body');
    }
  });

  test('unrecognised failures fall back to the raw message', () {
    const o = PhotoOutcome(PhotoOutcomeKind.failed, 'Provider request failed: 418',
        errorKind: AnalysisErrorKind.unknown, detail: 'Provider request failed: 418');
    expect(outcomeBody(zh, o), o.message);
    expect(outcomeBody(en, o), o.message);
  });

  test("a refusal nobody knows is said in the app's language", () {
    const o = PhotoOutcome(
        PhotoOutcomeKind.failed, 'Provider request failed: HTTP 400',
        errorKind: AnalysisErrorKind.unknown);
    for (final l in <AppLocalizations>[en, zh]) {
      expect(outcomeBody(l, o), l.errRequestFailed('400'));
      expect(l.errRequestFailed('400'), contains(l.settingsRowAiProvider));
    }
  });

  test('a picked photo and an empty Qwen account: what helps there', () {
    const o = PhotoOutcome(
        PhotoOutcomeKind.failed,
        'Provider balance or credits exhausted — check your Qwen billing.',
        errorKind: AnalysisErrorKind.billing);
    for (final l in <AppLocalizations>[en, zh]) {
      expect(pickedFailureText(l, o, pausedUntil: null), l.errBillingQwenText);
    }
  });

  // A leftover photo is not a meal photo: nothing keeps it or sends it again,
  // and Photo Coverage does not list it.
  group('why Leftovers has no estimate', () {
    String pickAgain(AppLocalizations l, String reason) =>
        l.outcomePickRetryMsg(reason);
    final lines = <(String?, String Function(AppLocalizations))>[
      (null, (l) => l.leftoverFailed),
      ('The AI returned an unusable analysis.', (l) => l.leftoverFailed),
      (
        'Gemini daily free-tier quota exhausted — analysis paused until '
            '2026-12-22T02:05:00.000 (~5h 54m left). Photos are kept as '
            'failed and can be retried later.',
        (l) => l.leftoverQuotaPaused
      ),
      ('Gemini rate limit hit — please try again shortly.',
          (l) => pickAgain(l, l.reasonRateLimited)),
      ('Provider rate/spend limit hit — will retry later.',
          (l) => pickAgain(l, l.reasonRateLimited)),
      (
        'Provider balance or credits exhausted — check your OpenAI billing.',
        (l) => pickAgain(l, l.reasonBilling)
      ),
      ('Error contacting the provider (network or service issue).',
          (l) => pickAgain(l, l.reasonNetwork)),
      (
        serverCertificateMessage('chop.example'),
        (l) => pickAgain(l, l.reasonServerCertificate)
      ),
      (serverNotHttpsMessage('chop.example'),
          (l) => pickAgain(l, l.reasonServerNotHttps)),
      (
        'The server cannot analyze right now: the analyzer is busy with '
            'another photo.',
        (l) => pickAgain(l, l.reasonServerBusy)
      ),
      (
        'The server cannot analyze right now: You have hit your usage limit.',
        (l) => pickAgain(l, l.reasonServerFailed)
      ),
      // The run is over: the same photo again would cost another one.
      (
        'The server cannot analyze right now: the estimation ran but produced '
            'no usable result.',
        (l) => l.leftoverFailed
      ),
      ('No OpenAI API key — add one in Settings.', (l) => l.errNoApiKey),
      ('No server address or upload key is set — add them in Settings.',
          (l) => l.errNoServerKey),
      (kServerNeedsHttpsMessage, (l) => l.errServerNeedsHttps),
      (kServerKeyOtherHostMessage, (l) => l.errServerKeyOtherHost),
      ('The provider rejected the API key. Check Settings.',
          (l) => l.errRejectedKey),
      (
        'OpenAI is not available from your current network region (check the '
            'VPN).',
        (l) => joinCjkSpaces(l.errRegionBlocked('OpenAI'))
      ),
      // The name that AI Provider and the pause's line have for it.
      (
        'Anthropic is not available from your current network region (check '
            'the VPN).',
        (l) => joinCjkSpaces(l.errRegionBlocked('Claude'))
      ),
      // "You can log it manually" and "try fewer foods" are for a meal to
      // log: following either here would add the calories to deduct.
      ('OpenRouter declined to analyze this photo.', (l) => l.leftoverFailed),
      ("The AI's answer was too long and was cut off.",
          (l) => l.leftoverFailed),
      (
        'Gemini does not let this project use the API: verify it or turn on '
            'billing in Google AI Studio. A new key in the same project does '
            'not help.',
        (l) => l.errProjectBlocked
      ),
      ('Gemini model error — check the model name in Settings.',
          (l) => l.errBadModel),
      ('Gemini could not process this photo.', (l) => l.errBadPhoto),
      ('The server rejected this request (bad_model).',
          (l) => l.errServerRejectedPlay('bad_model')),
      ('Provider request failed: HTTP 418',
          (l) => l.errRequestFailed('418')),
    ];

    for (final (error, line) in lines) {
      test(error ?? '(no reason)', () {
        for (final l in <AppLocalizations>[en, zh]) {
          final said = leftoverFailureText(l, error);
          expect(said, line(l));
          expect(
              said,
              isNot(anyOf(
                  contains('kept'),
                  contains('Photo Coverage'),
                  contains('已保留'),
                  contains('自动重试'),
                  contains('照片覆盖检查'))));
        }
      });
    }
  });

  test('a saved outcome without detail (older callers) keeps its message', () {
    const o = PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: ok');
    expect(outcomeBody(zh, o), 'Meal logged: ok');
  });

  test('the no-key case names the SERVER path for subscription users', () {
    const o = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
        errorKind: AnalysisErrorKind.noServerKey, detail: 'x');
    expect(outcomeBody(zh, o), contains('服务器'));
    expect(outcomeBody(en, o), contains('server'));
  });

  // A photo's meal goes to the day the photo was taken: last night's
  // dinner, logged this morning, is not on Today, and "Meal logged" alone
  // sent the user looking for it there.
  group('a meal logged for another day', () {
    final now = DateTime(2026, 12, 21, 8, 30);
    PhotoOutcome logged(String? date,
            {bool shared = false, bool named = true}) =>
        PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: Ramen — ~600 kcal',
            detail: 'Ramen — ~600 kcal',
            mealName: named ? 'Ramen' : null,
            kcal: named ? '600' : null,
            mealId: 4,
            mealDate: date,
            shared: shared);
    String said(AppLocalizations l, PhotoOutcome o) =>
        outcomeSnackbar(l, o, now: now);

    // First here: the day names are loaded with the app's first frame, for
    // the rest of the process.
    test('before the app has drawn a frame no day names are loaded: the line '
        'is said without the day', () async {
      expect(said(zh, logged('2026-12-20')), '已记录：Ramen —— 约 600 千卡');
      expect(said(en, logged('2026-12-20')), 'Meal logged: Ramen — ~600 kcal');
      await initializeDateFormatting('zh');
      expect(said(zh, logged('2026-12-20')),
          '已记到12月20日周日：Ramen —— 约 600 千卡');
    });

    test('names the day, as History writes it', () async {
      await initializeDateFormatting('zh');
      expect(said(en, logged('2026-12-20')),
          'Meal logged for Sunday, Dec 20: Ramen — ~600 kcal');
      expect(said(en, logged('2026-11-25', shared: true)),
          'Meal logged for Wednesday, Nov 25: Ramen — ~600 kcal');
      expect(said(zh, logged('2026-11-25')),
          '已记到11月25日周三：Ramen —— 约 600 千卡');
      // A reply with only the ready-made summary.
      expect(said(en, logged('2026-12-20', named: false)),
          'Meal logged for Sunday, Dec 20: Ramen — ~600 kcal');
    });

    test('one of today, or of a day nobody gave: the line it was', () {
      for (final date in ['2026-12-21', null]) {
        expect(said(en, logged(date)), 'Meal logged: Ramen — ~600 kcal');
        expect(said(zh, logged(date)), '已记录：Ramen —— 约 600 千卡');
      }
      // Today is the phone's day, whatever the hour.
      expect(
          outcomeSnackbar(en, logged('2026-12-21'),
              now: DateTime(2026, 12, 21, 23, 59)),
          'Meal logged: Ramen — ~600 kcal');
      expect(
          outcomeSnackbar(en, logged('2026-12-21'),
              now: DateTime(2026, 12, 22, 0, 1)),
          'Meal logged for Monday, Dec 21: Ramen — ~600 kcal');
    });

    test('other verdicts, and the words of the notification card, name no '
        'day', () async {
      await initializeDateFormatting('zh');
      expect(outcomeBody(en, logged('2026-12-20')),
          'Meal logged: Ramen — ~600 kcal');
      const cut = PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
          'Leftovers deducted: Ramen — −180 kcal, now ~420 kcal',
          detail: 'Ramen — −180 kcal, now ~420 kcal', mealDate: '2026-12-20');
      expect(said(en, cut), cut.message);
    });
  });

  group('outcomeSnackbar (the pipeline notify in di.dart)', () {
    // The snackbar used to get the pipeline's English sentence verbatim, so
    // every photo the automatic scan saved with the app open said "Meal
    // logged: …" in the Chinese UI (2026-10-08).
    const saved = PhotoOutcome(
        PhotoOutcomeKind.saved, 'Meal logged: Ramen — ~600 kcal',
        detail: 'Ramen — ~600 kcal');
    const leftover = PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
        'Leftovers deducted: Ramen — −180 kcal, now ~420 kcal',
        detail: 'Ramen — −180 kcal, now ~420 kcal');

    test('English is byte-identical to what the snackbar used to show', () {
      expect(outcomeSnackbar(en, saved), 'Meal logged: Ramen — ~600 kcal');
      expect(outcomeSnackbar(en, leftover),
          'Leftovers deducted: Ramen — −180 kcal, now ~420 kcal');
    });

    // "Kept for retry" of a photo that failed for good: the ledger marks it
    // failed and no scan takes it again, so the user waited for a meal that
    // never came.
    test('only a photo that was let go is "kept for retry"; one that failed '
        'for good says where to find it', () {
      PhotoOutcome failed(AnalysisErrorKind kind, {required bool retryable}) =>
          PhotoOutcome(PhotoOutcomeKind.failed, 'x',
              errorKind: kind, retryable: retryable, detail: 'x');
      // An automatic photo, let go for a key every photo needs.
      final released = failed(AnalysisErrorKind.rejectedKey, retryable: true);
      expect(
          outcomeSnackbar(en, released),
          'Photo analysis failed — kept for retry. The provider rejected the '
          'API key. Check the key in Settings.');
      expect(outcomeSnackbar(zh, released),
          '照片分析失败，已保留以便重试。服务拒绝了 API Key，请在设置里检查。');

      final unusable = failed(AnalysisErrorKind.badResponse, retryable: false);
      expect(
          outcomeSnackbar(en, unusable),
          "Photo not logged. The AI's answer could not be used. Find the "
          'photo in Settings › Photo Coverage.');
      expect(outcomeSnackbar(zh, unusable),
          '照片没能记录。AI 的回答无法使用。可在 设置 › 照片覆盖检查 里重试或手动记录。');
      for (final kind in AnalysisErrorKind.values) {
        final said = failed(kind, retryable: false);
        expect(outcomeSnackbar(en, said), isNot(contains('kept for retry')),
            reason: '$kind');
        expect(outcomeSnackbar(zh, said), isNot(contains('已保留以便重试')),
            reason: '$kind');
      }
      // The path it names is the row's, in both languages.
      for (final l in [en as AppLocalizations, zh]) {
        expect(outcomeSnackbar(l, unusable), contains(l.settingsRowCoverage));
      }
    });

    // "Check the key in Settings. Retry or enter it in Settings › Photo
    // Coverage" reads as entering the key there, on a page that has no field
    // for one. The key, the model or the account is put right first; then
    // the photo still waits, so the line names the photo.
    test('after a reason about the key, the model or the account, the line '
        'names the photo and where it is', () {
      PhotoOutcome failed(AnalysisErrorKind kind, [String line = 'x']) =>
          PhotoOutcome(PhotoOutcomeKind.failed, line,
              errorKind: kind, detail: line);
      expect(
          outcomeSnackbar(en, failed(AnalysisErrorKind.rejectedKey)),
          'Photo not logged. The provider rejected the API key. Check the key '
          'in Settings. Find the photo in Settings › Photo Coverage.');
      expect(
          outcomeSnackbar(en, failed(AnalysisErrorKind.badModel)),
          'Photo not logged. The provider rejected the model — check the '
          'model name in Settings. Find the photo in Settings › Photo '
          'Coverage.');
      expect(
          outcomeSnackbar(
              en,
              failed(AnalysisErrorKind.accountBlocked,
                  'Gemini does not let this project use the API: verify it.')),
          'Photo not logged. The key is fine, but Google does not let this '
          'project use the API. Verify it or turn on billing in AI Studio, or '
          'enable the API in Google Cloud; a new key in the same project does '
          'not help. Find the photo in Settings › Photo Coverage.');
      for (final kind in AnalysisErrorKind.values) {
        expect(outcomeSnackbar(en, failed(kind)), isNot(contains('enter it')),
            reason: '$kind');
      }
    });

    test('a raw line gets its full stop before the next sentence', () {
      PhotoOutcome raw(String line) => PhotoOutcome(
          PhotoOutcomeKind.failed, line,
          errorKind: AnalysisErrorKind.unknown, detail: line);
      for (final line in ['Provider said no', 'Provider said no.']) {
        expect(
            outcomeSnackbar(en, raw(line)),
            'Photo not logged. Provider said no. Find the photo in '
            'Settings › Photo Coverage.');
        expect(outcomeSnackbar(zh, raw(line)),
            '照片没能记录。Provider said no。可在 设置 › 照片覆盖检查 里重试或手动记录。');
      }
    });

    test('a reason that already says what to do is said alone', () {
      const unsure = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          errorKind: AnalysisErrorKind.leftoverUnsure, detail: 'x');
      const declined = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          errorKind: AnalysisErrorKind.contentBlocked, detail: 'x');
      const profile = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          errorKind: AnalysisErrorKind.profileTooLong, detail: 'x');
      const refused = PhotoOutcome(PhotoOutcomeKind.failed,
          'The server rejected this request (bad_model).',
          errorKind: AnalysisErrorKind.serverRejected);
      const server = PhotoOutcome(PhotoOutcomeKind.failed,
          'The server cannot analyze right now: the CLI exited 1.',
          errorKind: AnalysisErrorKind.serverError);
      for (final l in [en as AppLocalizations, zh]) {
        expect(outcomeSnackbar(l, unsure), l.errLeftoverUnsure);
        expect(outcomeSnackbar(l, declined), l.errContentBlocked);
        expect(outcomeSnackbar(l, profile), l.errProfileTooLong);
        expect(outcomeSnackbar(l, refused), l.errServerRejected('bad_model'));
        expect(outcomeSnackbar(l, server),
            l.errServerFailedFinal('the CLI exited 1'));
      }
      // The credits refusal names another model, not where the photo is.
      const credits = PhotoOutcome(
          PhotoOutcomeKind.failed,
          'The server cannot analyze right now: Fable 5 requires usage '
          'credits.',
          errorKind: AnalysisErrorKind.serverError);
      expect(
          outcomeSnackbar(en, credits),
          'Photo not logged. Your server cannot use the selected model: '
          'Fable 5 requires usage credits — choose another model in Settings '
          '› AI Provider › Your own server › Model. Find the photo in '
          'Settings › Photo Coverage.');
      // Said alone, out of nowhere for a photo the app logs by itself.
      expect(en.errLeftoverUnsure, startsWith('This photo '));
      expect(zh.errLeftoverUnsure, startsWith('这张照片'));
    });

    // Photo Coverage lists the photos in the phone's library, which a
    // shared photo need not be one of, and goes back two days until the
    // user asks for more, while Log offers the last 30 photos whatever their
    // age. Either photo is analyzed again when it is added again.
    for (final (what, shared) in [
      ('a shared photo', true),
      ('a photo picked in Log and left', false),
    ]) {
      test('$what that failed for good is not sent to Photo Coverage: it is '
          'to be added again', () {
        PhotoOutcome failed(AnalysisErrorKind kind, [String line = 'x']) {
          final o = PhotoOutcome(PhotoOutcomeKind.failed, line,
              errorKind: kind, detail: line, shared: shared);
          return shared ? o : pickedOutcomeToSay(o);
        }

        expect(
            outcomeSnackbar(en, failed(AnalysisErrorKind.badPhoto)),
            'Photo not logged. This photo could not be read. Add the photo '
            'again, or log the meal by hand.');
        expect(outcomeSnackbar(zh, failed(AnalysisErrorKind.badPhoto)),
            '照片没能记录。这张照片无法读取。可以重新添加这张照片，或手动记录这一餐。');
        final server = failed(AnalysisErrorKind.serverError,
            'The server cannot analyze right now: the CLI exited 1.');
        final refused = failed(AnalysisErrorKind.serverRejected,
            'The server rejected this request (bad_model).');
        for (final l in [en as AppLocalizations, zh]) {
          expect(outcomeSnackbar(l, server),
              l.errServerFailedFinalPlay('the CLI exited 1'));
          expect(outcomeSnackbar(l, refused),
              l.errServerRejectedPlay('bad_model'));
          for (final kind in AnalysisErrorKind.values) {
            expect(outcomeSnackbar(l, failed(kind)),
                isNot(contains(l.settingsRowCoverage)),
                reason: '$kind');
          }
        }
      });
    }

    test('Chinese frames the save and the deduction in Chinese', () {
      expect(outcomeSnackbar(zh, saved), startsWith('已记录'));
      expect(outcomeSnackbar(zh, saved), isNot(contains('Meal logged')));
      expect(outcomeSnackbar(zh, leftover), startsWith('已扣除剩菜'));
      expect(outcomeSnackbar(zh, leftover),
          isNot(contains('Leftovers deducted')));
    });

    test('the summary itself is Chinese when the numbers ride along', () {
      // The {summary} was built in English by the pipeline, so the zh
      // snackbar and the headless card read '已记录：… — ~485 kcal'.
      const s = PhotoOutcome(
          PhotoOutcomeKind.saved, 'Meal logged: Ramen — ~600 kcal',
          detail: 'Ramen — ~600 kcal', mealName: 'Ramen', kcal: '600');
      const c = PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
          'Leftovers deducted: Ramen — −180 kcal, now ~420 kcal',
          detail: 'Ramen — −180 kcal, now ~420 kcal',
          mealName: 'Ramen',
          kcal: '420',
          deductedKcal: 180);
      expect(outcomeSnackbar(en, s), s.message);
      expect(outcomeSnackbar(en, c), c.message);
      expect(outcomeBody(zh, s), '已记录：Ramen —— 约 600 千卡');
      expect(outcomeBody(zh, c), '已扣除剩菜：Ramen —— 减 180 千卡，现约 420 千卡');
    });

    // The L3 rule (format.dart displayTotalCalories): '1,200', as every
    // other total prints it (h1212 notif-5).
    test('a deduction over a thousand kcal has its separator', () {
      const c = PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
          'Leftovers deducted: Party platter — −1,200 kcal, now ~1,300 kcal',
          detail: 'Party platter — −1,200 kcal, now ~1,300 kcal',
          mealName: 'Party platter',
          kcal: '1,300',
          deductedKcal: 1200);
      expect(outcomeSnackbar(en, c), c.message);
      expect(outcomeBody(en, c), c.message);
      expect(outcomeBody(zh, c),
          '已扣除剩菜：Party platter —— 减 1,200 千卡，现约 1,300 千卡');
    });

    // h1212 r2reports-1: a second leftover photo of a meal already cut can
    // put calories back, or change nothing; deductedKcal is then the change
    // to the meal as it stood, negative or 0, and nothing says "−".
    test('leftovers that put calories back, or changed nothing, say so', () {
      const up = PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
          'Leftovers updated: Tray — +1,150 kcal, now ~1,815 kcal',
          detail: 'Tray — +1,150 kcal, now ~1,815 kcal',
          mealName: 'Tray',
          kcal: '1,815',
          deductedKcal: -1150);
      expect(outcomeSnackbar(en, up), up.message);
      expect(outcomeBody(zh, up), '剩菜扣除已更新：Tray —— 加 1,150 千卡，现约 1,815 千卡');
      const same = PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
          'Leftovers updated: Tray — no change, still ~483 kcal',
          detail: 'Tray — no change, still ~483 kcal',
          mealName: 'Tray',
          kcal: '483',
          deductedKcal: 0);
      expect(outcomeSnackbar(en, same), same.message);
      expect(outcomeBody(zh, same), '剩菜扣除已更新：Tray —— 没有变化，仍约 483 千卡');
      for (final l in [en, zh]) {
        expect(outcomeBody(l, up), isNot(contains('−')));
        expect(outcomeBody(l, same), isNot(contains('−')));
      }
    });

    test('a recognised permanent failure has no English in Chinese', () {
      const o = PhotoOutcome(PhotoOutcomeKind.failed, 'raw english line',
          errorKind: AnalysisErrorKind.badPhoto, detail: 'raw english line');
      final body = outcomeSnackbar(zh, o);
      expect(body, startsWith('照片没能记录'));
      expect(body, contains(zh.errBadPhoto));
      expect(RegExp(r'[a-z]{4,}').hasMatch(body), isFalse, reason: body);
    });

    test('the backlog warning is Chinese too', () {
      expect(RegExp(r'[a-z]{4,}').hasMatch(zh.backlogTruncatedWarning),
          isFalse);
      expect(en.backlogTruncatedWarning,
          'Photo library backlog is very large — some older photos may need '
          'to be added manually.');
    });
  });

  // Claude, Gemini and an OpenRouter key also stop at a limit the user set:
  // the money is there, and "top it up" alone does not get past that.
  test('no credit left: every line names a spending limit too', () {
    for (final (l, word) in [(en, 'limit'), (zh, '上限')]) {
      final paused = autoScanPausedLine(l,
          kind: 'billing',
          until: DateTime.now().add(const Duration(hours: 2)),
          provider: 'anthropic',
          serverBackend: 'claude')!;
      for (final line in [
        l.errBilling,
        l.errBillingText,
        l.reasonBilling,
        paused,
        l.diagFixTopUp,
      ]) {
        expect(line, contains(word), reason: l.localeName);
      }
    }
  });

  test('an empty provider balance says "top up" in both languages', () {
    const line =
        'Provider balance or credits exhausted — check your DeepSeek billing.';
    final o = PhotoOutcome(PhotoOutcomeKind.failed, line,
        retryable: true,
        errorKind: classifyAnalysisError(line),
        detail: line);
    expect(o.errorKind, AnalysisErrorKind.billing);
    expect(outcomeBody(zh, o), contains('充值'));
    expect(outcomeBody(zh, o), isNot(contains('billing')));
    expect(outcomeBody(en, o), contains('Add credit'));
    // No automatic re-analysis promise: false with the automatic scan off
    // and on the coverage stop line.
    expect(outcomeBody(zh, o), isNot(contains('会重新分析')));
    expect(outcomeBody(en, o), isNot(contains('analyzed again after')));
  });

  // Its free amount does not come back, and an account can be set to stop
  // there: money alone does not help then.
  test('Qwen without money or free tokens: the switch is named', () {
    const line =
        'Provider balance or credits exhausted — check your Qwen billing.';
    final o = PhotoOutcome(PhotoOutcomeKind.failed, line,
        retryable: true,
        errorKind: classifyAnalysisError(line),
        detail: line);
    expect(o.errorKind, AnalysisErrorKind.billing);
    expect(outcomeBody(zh, o), zh.errBillingQwen);
    expect(outcomeBody(zh, o), contains('「免费额度用完即停」'));
    expect(outcomeBody(en, o), en.errBillingQwen);
    expect(billingText(en, line, photo: false), en.errBillingQwenText);
    expect(billingText(en, null, photo: false), en.errBillingText);
  });

  test('Doubao / OpenRouter model errors keep their provider remedy', () {
    PhotoOutcome o(String line) => PhotoOutcome(PhotoOutcomeKind.failed, line,
        errorKind: classifyAnalysisError(line), detail: line);
    final doubao = o('Doubao model not found — Ark needs the EXACT versioned '
        'ID from its model list, and the model must be activated (开通管理) '
        'in the Volcengine console.');
    expect(outcomeBody(zh, doubao), zh.errBadModelDoubao);
    expect(outcomeBody(zh, doubao), contains('开通管理'));
    expect(outcomeBody(en, doubao), en.errBadModelDoubao);
    final openRouter = o('OpenRouter model not found — use the full slug from '
        'openrouter.ai/models (vendor/model, for example '
        'google/gemini-3.8-flash) and pick one that accepts images.');
    expect(outcomeBody(zh, openRouter), zh.errBadModelOpenRouter);
    expect(outcomeBody(zh, openRouter), contains('支持图片'));
    expect(outcomeBody(zh, openRouter), contains('完整模型 ID'));
    expect(outcomeBody(zh, openRouter), isNot(contains('slug')));
    final qwen = o('Qwen model not found — check the model name in Settings.');
    expect(outcomeBody(zh, qwen), zh.errBadModel);
  });

  group('a server that cannot analyze', () {
    PhotoOutcome o(String reason, {required bool retryable}) {
      final line = 'The server cannot analyze right now: $reason.';
      return PhotoOutcome(PhotoOutcomeKind.failed, line,
          retryable: retryable,
          errorKind: classifyAnalysisError(line),
          detail: line);
    }

    test('retryable (no verdict / "later"): kept and retried automatically',
        () {
      final later = o('You have hit your usage limit', retryable: true);
      expect(outcomeBody(zh, later), zh.errServerFailed);
      expect(outcomeBody(en, later), en.errServerFailed);
    });

    test('terminal (retry:false): says why and where to retry, never '
        '"automatically"', () {
      // The photo is marked failed and no scan offers it again, yet the
      // snackbar said 稍后会自动重试 with no reason (2026-10-12).
      final refused = o('the CLI exited 1', retryable: false);
      expect(outcomeBody(zh, refused),
          '你的服务器没能分析这张照片：the CLI exited 1。'
          '可在 设置 › 照片覆盖检查 里重试。');
      expect(outcomeBody(en, refused),
          'Your server could not analyze this photo: the CLI exited 1. '
          'You can retry it from Settings › Photo Coverage.');
      // A credits refusal repeats on every retry: the fix is another
      // model, so it says that instead of sending the user to retry.
      final credits = o('Fable 5 requires usage credits', retryable: false);
      expect(outcomeBody(zh, credits),
          '你的服务器无法使用所选模型：Fable 5 requires usage credits —— '
          '请在 设置 › AI 服务 › 你自己的服务器 › 模型 里换一个模型。');
      expect(outcomeBody(zh, credits), isNot(contains('重试')));
      expect(outcomeBody(zh, credits), isNot(contains('❌')));
      expect(outcomeBody(en, credits),
          contains('Settings › AI Provider › Your own server › Model'));
      final empty = o('the analysis ran but produced no usable result',
          retryable: false);
      expect(outcomeBody(zh, empty), contains('AI 的回答无法使用'));
      expect(RegExp(r'[a-z]{4,}').hasMatch(outcomeBody(zh, empty)), isFalse);
      expect(outcomeBody(en, empty), contains("the AI's answer was unusable"));
      for (final out in [refused, credits, empty]) {
        expect(outcomeBody(zh, out), isNot(contains('自动重试')));
        expect(outcomeBody(en, out), isNot(contains('retried later')));
      }
    });

    test('serverReason is bounded and absent without the marker', () {
      expect(serverReason('no marker'), isNull);
      final long = serverReason(
          'The server cannot analyze right now: ${'x' * 500}.')!;
      expect(long.runes.length, 160);
      expect(long, endsWith('…'));
    });
  });

  group("the own server's Claude plan", () {
    const refused = 'The server cannot analyze right now: the server\'s Claude '
        'sign-in was refused (API 401); connect Claude again from the app.';
    final at = DateTime(2030, 3, 4, 15);
    final full = "The server's Claude plan has reached its limit until "
        "${at.toUtc().toIso8601String()}, so it cannot analyze right now: "
        "You've hit your limit.";
    PhotoOutcome failed(String line) =>
        PhotoOutcome(PhotoOutcomeKind.failed, line,
            retryable: true, errorKind: classifyAnalysisError(line));

    test('a refused sign-in names Connect Claude', () {
      final o = failed(refused);
      expect(o.errorKind, AnalysisErrorKind.serverSignIn);
      for (final l in [en, zh]) {
        expect(outcomeBody(l, o), l.errServerSignIn);
        // Nothing keeps a picked or a leftover photo.
        expect(outcomeBody(l, o, deliberate: true), l.errServerSignInText);
        expect(leftoverFailureText(l, refused), l.errServerSignInText);
        expect(retryReason(l, o), l.reasonServerSignIn);
        expect(l.errServerSignIn, contains(l.connectClaude));
        expect(l.errServerSignIn, contains(l.subPageTitle));
      }
      expect(couldNotBeHad(o.errorKind), isTrue);
    });

    test('a plan that ended asks to renew it, not for a new sign-in', () {
      const ended = "The server cannot analyze right now: the server's Claude "
          'sign-in was refused (API 403): its plan has ended or a payment is '
          'past due; renew it at claude.ai.';
      final o = failed(ended);
      expect(o.errorKind, AnalysisErrorKind.serverPlanEnded);
      expect(couldNotBeHad(o.errorKind), isTrue);
      expect(promisesRetry(o), isFalse);
      for (final l in [en, zh]) {
        expect(outcomeBody(l, o), l.errServerPlanEndedPhoto);
        expect(outcomeBody(l, o, deliberate: true), l.errServerPlanEnded);
        expect(leftoverFailureText(l, ended), l.errServerPlanEnded);
        expect(retryReason(l, o), l.reasonServerPlanEnded);
        expect('${l.errServerPlanEnded}${l.errServerPlanEndedPhoto}',
            isNot(contains(l.connectClaude)));
      }
    });

    test('a used-up plan says until when', () {
      final o = failed(full);
      expect(o.errorKind, AnalysisErrorKind.serverPlanLimit);
      expect(serverPlanLimitUntil(full), at);
      for (final l in [en, zh]) {
        final time = dayTimeLabel(l, at);
        expect(outcomeBody(l, o), l.errServerPlanLimit(time));
        expect(outcomeBody(l, o, deliberate: true),
            l.errServerPlanLimitText(time));
        expect(leftoverFailureText(l, full), l.errServerPlanLimitText(time));
        expect(retryReason(l, o), l.reasonServerPlanLimit);
      }
      expect(couldNotBeHad(o.errorKind), isTrue);
    });

    test('the limit of one model names the way to another', () {
      final line = full.replaceFirst('Claude plan', 'Claude model');
      final o = failed(line);
      expect(o.errorKind, AnalysisErrorKind.serverModelLimit);
      for (final l in [en, zh]) {
        final time = dayTimeLabel(l, at);
        expect(outcomeBody(l, o), l.errServerModelLimit(time));
        expect(outcomeBody(l, o, deliberate: true),
            l.errServerModelLimitText(time));
        expect(leftoverFailureText(l, line), l.errServerModelLimitText(time));
        expect(retryReason(l, o), l.reasonServerModelLimit);
        for (final text in [
          l.errServerModelLimit(time),
          l.errServerModelLimitText(time)
        ]) {
          expect(text, contains(l.subPageTitle));
          expect(text, contains(time));
        }
      }
      expect(couldNotBeHad(o.errorKind), isTrue);
    });
  });

  group('a deliberate add (the add-flow dialog)', () {
    // Its photo was RELEASED on a transient failure and nothing re-offers
    // a picked photo, so "kept and retried later" was a false promise
    // (2026-10-12). Snackbars and the coverage screen keep the default.
    const promising = {
      AnalysisErrorKind.rateLimited: 'rate limit',
      AnalysisErrorKind.quotaPaused: 'Gemini daily quota exhausted',
      AnalysisErrorKind.billing: 'Provider balance or credits exhausted',
      AnalysisErrorKind.network: 'network or service issue',
      AnalysisErrorKind.serverBusy: 'busy',
      AnalysisErrorKind.serverError: 'The server cannot analyze right now.',
    };

    test('transient kinds: no automatic-retry promise, point at Retry', () {
      for (final MapEntry(key: kind, value: line) in promising.entries) {
        final o = PhotoOutcome(PhotoOutcomeKind.failed, line,
            retryable: true, errorKind: kind, detail: line);
        final zhBody = outcomeBody(zh, o, deliberate: true);
        final enBody = outcomeBody(en, o, deliberate: true);
        expect(zhBody, zh.outcomeRetryLaterMsg(retryReason(zh, o)!),
            reason: '$kind');
        expect(zhBody, isNot(contains('自动重试')), reason: '$kind');
        expect(zhBody, isNot(contains('已保留')), reason: '$kind');
        expect(RegExp(r'[a-z]{4,}').hasMatch(zhBody), isFalse, reason: zhBody);
        expect(enBody, contains('tap Retry'), reason: '$kind');
        expect(enBody, isNot(contains('retried later')), reason: '$kind');
        // The default (snackbar / coverage) wording is untouched.
        expect(outcomeBody(zh, o), isNot(zhBody), reason: '$kind');
      }
    });

    test('a permanent failure and a missing key keep their own lines', () {
      const rejected = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          errorKind: AnalysisErrorKind.rejectedKey, detail: 'x');
      expect(outcomeBody(zh, rejected, deliberate: true), zh.errRejectedKey);
      const noKey = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          retryable: true, errorKind: AnalysisErrorKind.noApiKey, detail: 'x');
      expect(outcomeBody(zh, noKey, deliberate: true), zh.errNoApiKey);
      // Gemini's region refusal keeps its VPN hint in the dialog, and a
      // share names it instead of the raw English line.
      const geminiRegion = 'Gemini is not available from your current '
          'network region (check the VPN).';
      const region = PhotoOutcome(PhotoOutcomeKind.failed, geminiRegion,
          retryable: true,
          errorKind: AnalysisErrorKind.regionBlocked,
          detail: geminiRegion);
      expect(outcomeBody(zh, region, deliberate: true),
          zh.errRegionBlocked('Gemini'));
      expect(
          outcomeSnackbar(
              zh,
              const PhotoOutcome(PhotoOutcomeKind.failed, geminiRegion,
                  retryable: true,
                  errorKind: AnalysisErrorKind.regionBlocked,
                  detail: geminiRegion,
                  shared: true)),
          zh.outcomeShareRetryMsg(zh.reasonRegionBlocked('Gemini')));
      const withheld = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          errorKind: AnalysisErrorKind.contentBlocked, detail: 'x');
      expect(outcomeBody(zh, withheld, deliberate: true),
          '服务拒绝分析这张照片 —— 可以手动记录。');
    });

    test('an account or project the provider keeps out: the line says the '
        'key is fine and where to go, for a photo, a share and the chat',
        () {
      const gemini = 'Gemini does not let this project use the API: verify '
          'it or turn on billing in Google AI Studio. A new key in the same '
          'project does not help.';
      const doubao = 'Doubao does not let this account use the model yet: '
          "activate it in the provider's console.";
      const qwen = 'Qwen does not let this account use the model yet: '
          "activate it in the provider's console.";
      for (final l in [en, zh]) {
        PhotoOutcome failed(String line, {bool shared = false}) =>
            PhotoOutcome(PhotoOutcomeKind.failed, line,
                errorKind: AnalysisErrorKind.accountBlocked,
                detail: line,
                shared: shared);
        expect(outcomeBody(l, failed(gemini)), l.errProjectBlocked);
        expect(outcomeBody(l, failed(gemini), deliberate: true),
            l.errProjectBlocked);
        expect(outcomeSnackbar(l, failed(gemini, shared: true)),
            l.outcomeFailedKeptMsgPlay(l.errProjectBlocked));
        expect(outcomeBody(l, failed(doubao)), l.errModelNotActivatedDoubao);
        expect(outcomeBody(l, failed(qwen)), l.errBadModelQwen);
        // Never the words for a bad key.
        expect(l.errProjectBlocked, isNot(contains(l.errRejectedKey)));
      }
      for (final text in [en.errProjectBlocked, en.errBadModelQwen]) {
        expect(text, startsWith('The key is fine'));
      }
      for (final text in [zh.errProjectBlocked, zh.errBadModelQwen]) {
        expect(text, startsWith('Key 有效'));
      }
      expect(en.errBadModelQwen, contains('Model Studio console'));
      expect(zh.errBadModelQwen, contains('百炼控制台'));
    });

    test('a region refusal names the provider that refused, not always '
        'Gemini', () {
      const openai = PhotoOutcome(PhotoOutcomeKind.failed,
          'OpenAI is not available from your current network region '
          '(check the VPN).',
          retryable: true, errorKind: AnalysisErrorKind.regionBlocked);
      expect(outcomeBody(zh, openai),
          'OpenAI 在当前网络地区不可用 —— 请检查 VPN 节点（香港等地区不支持）。');
      expect(outcomeBody(zh, openai), isNot(contains('Gemini')));
      // A line without the provider never invents one.
      const bare = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          retryable: true, errorKind: AnalysisErrorKind.regionBlocked);
      expect(outcomeBody(zh, bare), startsWith('当前 AI 服务'));
    });

    test('a share that failed transiently asks for a re-share', () {
      const o = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          retryable: true,
          errorKind: AnalysisErrorKind.network,
          detail: 'x',
          shared: true);
      expect(outcomeSnackbar(zh, o),
          '分享的照片这次没能分析（网络或服务问题）—— 请稍后重新分享。');
      expect(outcomeSnackbar(en, o),
          'The shared photo was not analyzed this time (network or service '
          'issue) — share it again later.');
      const raw = PhotoOutcome(PhotoOutcomeKind.failed, 'Odd failure.',
          retryable: true,
          errorKind: AnalysisErrorKind.unknown,
          detail: 'Odd failure.',
          shared: true);
      expect(outcomeSnackbar(en, raw),
          'The shared photo was not analyzed this time (Odd failure) — share '
          'it again later.');
    });

    test('a picked photo that ended the line for the ones behind it: their '
        'number after its own line', () {
      PhotoOutcome ended(PhotoOutcome o, int unsent) =>
          pickedOutcomeToSay(o, unsent: unsent);
      const offline = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          retryable: true, errorKind: AnalysisErrorKind.network, detail: 'x');
      final alone = outcomeSnackbar(en, ended(offline, 0));
      expect(alone, isNot(contains('sent')));
      expect(outcomeSnackbar(en, ended(offline, 1)),
          '$alone The photo picked after it was not sent.');
      expect(outcomeSnackbar(en, ended(offline, 4)),
          '$alone The 4 photos picked after it were not sent.');
      expect(outcomeSnackbar(zh, ended(offline, 1)),
          '${outcomeSnackbar(zh, ended(offline, 0))}之后选择的 1 张也没有发送。');
      // One that no later pick can change keeps its own line as well.
      const rejected = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          errorKind: AnalysisErrorKind.rejectedKey, detail: 'x');
      expect(
          outcomeSnackbar(en, ended(rejected, 2)),
          '${outcomeSnackbar(en, ended(rejected, 0))} The 2 photos picked after '
          'it were not sent.');
    });

    // Android QA Q5: a share the app refused because the saved server
    // address is http:// said "share it again later", but every later
    // share fails the same way until the address changes. Not retryable,
    // as the add flow's dialog already treats it: what to change, then
    // share again.
    test('a share refused for the server address says what to change, '
        'never "later"', () {
      PhotoOutcome shared(String message) => PhotoOutcome(
          PhotoOutcomeKind.failed, message,
          retryable: true,
          errorKind: classifyAnalysisError(message),
          detail: message,
          shared: true);
      final http = shared(kServerNeedsHttpsMessage);
      expect(http.errorKind, AnalysisErrorKind.noServerKey);
      expect(
          outcomeSnackbar(en, http),
          'The shared photo was not analyzed. Your server address does not '
          'start with https:// — Chopstats sends nothing to it. Change it to '
          'an https:// address in Settings. Then share it again.');
      expect(
          outcomeSnackbar(zh, http),
          '分享的照片没有分析。你的服务器地址不是以 https:// 开头的 —— 动筷日记不会向它'
          '发送任何内容。请在设置里把它改成 https:// 地址。改好后请重新分享。');
      // An address that is not a web address at all: the same, with its
      // own line.
      final typo = shared('Check your server address in Settings — it is '
          'not a valid web address.');
      expect(typo.errorKind, AnalysisErrorKind.noServerKey);
      expect(outcomeSnackbar(en, typo),
          'The shared photo was not analyzed. ${en.errBadServerAddress} '
          'Then share it again.');
      expect(outcomeSnackbar(zh, typo),
          '分享的照片没有分析。${zh.errBadServerAddress}改好后请重新分享。');
      for (final l in [en, zh]) {
        for (final o in [http, typo]) {
          final line = outcomeSnackbar(l, o);
          expect(line, isNot(contains('later')));
          expect(line, isNot(contains('稍后')));
        }
      }
      // A missing address or key keeps the re-share line it had.
      final unset = shared(
          'No server address or upload key is set — add them in Settings.');
      expect(unset.errorKind, AnalysisErrorKind.noServerKey);
      expect(outcomeSnackbar(en, unset),
          en.outcomeShareRetryMsg(en.reasonNoServerKey));
    });

    // Review of PR 74: the upload key goes only to the host it was saved
    // for. A photo refused for that is user state with its own line, in
    // both languages, and a share says to fix it, then share again.
    test('a key saved for another address: its own line, kept, and a '
        'share says to fix it first', () {
      PhotoOutcome failed({bool shared = false, bool picked = false}) =>
          PhotoOutcome(PhotoOutcomeKind.failed, kServerKeyOtherHostMessage,
              retryable: true,
              errorKind: classifyAnalysisError(kServerKeyOtherHostMessage),
              detail: kServerKeyOtherHostMessage,
              shared: shared,
              picked: picked);
      final o = failed();
      expect(o.errorKind, AnalysisErrorKind.noServerKey);
      expect(outcomeBody(en, o),
          'Your server upload key was saved for another server address, and '
          'Chopstats sends it only there. In AI Provider › Your own server, '
          "paste this server's key or use the saved one for it.");
      expect(outcomeBody(zh, o), zh.errServerKeyOtherHost);
      expect(outcomeBody(en, o, deliberate: true), en.errServerKeyOtherHost,
          reason: 'no "retried later": it waits for the key');
      expect(retryReason(zh, o), zh.reasonServerKeyOtherHost);
      expect(outcomeSnackbar(en, failed(shared: true)),
          'The shared photo was not analyzed. ${en.errServerKeyOtherHost} '
          'Then share it again.');
      expect(outcomeSnackbar(zh, failed(shared: true)),
          '分享的照片没有分析。${zh.errServerKeyOtherHost}改好后请重新分享。');
      expect(outcomeSnackbar(zh, failed(picked: true)),
          zh.outcomePickRetryMsg(zh.reasonServerKeyOtherHost));
      for (final s in [
        zh.errServerKeyOtherHost,
        zh.reasonServerKeyOtherHost,
        zh.serverKeyOtherHostField('10.0.0.7'),
        zh.serverKeyUseHere('10.0.0.55'),
        zh.autoScanServerKeyOtherHost,
        zh.diagServerKeyOtherHost,
        zh.diagFixServerKeyOtherHost,
      ]) {
        expect(RegExp('[A-Za-z]{4,}').hasMatch(s.replaceAll('https', '')),
            isFalse,
            reason: 'no English in zh: $s');
      }
    });

    test('a PICKED photo whose add flow was closed asks for a re-pick, not '
        'a re-share', () {
      const o = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          retryable: true,
          errorKind: AnalysisErrorKind.network,
          detail: 'x',
          picked: true);
      expect(outcomeSnackbar(zh, o), '这张照片没能分析（网络或服务问题）—— 请稍后重新选择它。');
      expect(outcomeSnackbar(en, o),
          'This photo was not analyzed (network or service issue) — pick it '
          'again later.');
      // The filter both detached callers share: refusals pass through
      // untouched, a transient failure is flagged, announced kinds drop.
      const notFood = PhotoOutcome(PhotoOutcomeKind.skipped, 'n');
      expect(unannouncedOutcome(notFood, picked: true), same(notFood));
      final flagged = unannouncedOutcome(
          const PhotoOutcome(PhotoOutcomeKind.failed, 'x', retryable: true),
          picked: true)!;
      expect((flagged.picked, flagged.shared), (true, false));
      expect(
          unannouncedOutcome(const PhotoOutcome(PhotoOutcomeKind.failed, 'x'),
              picked: true),
          isNull);
      expect(
          unannouncedOutcome(const PhotoOutcome(PhotoOutcomeKind.saved, 's'),
              shared: true),
          isNull);
    });

    // The add flow hands its photo in with callerAnnounces, so process()
    // says none of its verdicts: once the screen is gone, each kind is the
    // add flow's to say, the three the filter above drops included.
    test('the add flow, once closed, says every kind of verdict', () {
      for (final kind in PhotoOutcomeKind.values) {
        if (kind == PhotoOutcomeKind.failed) continue;
        final o = PhotoOutcome(kind, 'x');
        expect(pickedOutcomeToSay(o), same(o), reason: kind.name);
      }
      for (final retryable in [true, false]) {
        final flagged = pickedOutcomeToSay(PhotoOutcome(
            PhotoOutcomeKind.failed, 'x',
            retryable: retryable, errorKind: AnalysisErrorKind.badPhoto));
        expect((flagged.picked, flagged.shared), (true, false),
            reason: 'it asks for the photo again');
        expect((flagged.message, flagged.retryable, flagged.errorKind),
            ('x', retryable, AnalysisErrorKind.badPhoto));
      }
    });
  });

  // Photo Coverage words a stop differently with Watch Camera Roll off,
  // when nothing retries a photo (coverage_screen.dart), so promisesRetry
  // has to know every line that says "retried later".
  test('promisesRetry is true of exactly the lines that say so', () {
    const host = 'my.server.example';
    final outcomes = [
      for (final kind in AnalysisErrorKind.values)
        PhotoOutcome(PhotoOutcomeKind.failed, 'x',
            retryable: true, errorKind: kind),
      // The own server's failed handshakes, each with words of its own.
      for (final line in [
        serverCertificateMessage(host),
        serverNotHttpsMessage(host),
      ])
        PhotoOutcome(PhotoOutcomeKind.failed, line,
            retryable: true, errorKind: classifyAnalysisError(line)),
      // Its final refusal, which no scan offers again.
      const PhotoOutcome(PhotoOutcomeKind.failed, 'x',
          errorKind: AnalysisErrorKind.serverError),
      const PhotoOutcome(PhotoOutcomeKind.saved, 'ok'),
    ];
    for (final o in outcomes) {
      final promises = promisesRetry(o);
      final why = '${o.errorKind} retryable ${o.retryable}: ${o.message}';
      expect(outcomeBody(en, o).contains('retried later'), promises,
          reason: why);
      expect(outcomeBody(zh, o).contains('自动重试'), promises, reason: why);
      // The short reason the other wording needs.
      if (promises) expect(retryReason(en, o), isNotNull, reason: why);
    }
    expect(outcomes.where(promisesRetry), hasLength(9));
  });

  test('a server rejection shows the CODE in both languages', () {
    const o = PhotoOutcome(
        PhotoOutcomeKind.failed, 'The server rejected this request (bad_model).',
        errorKind: AnalysisErrorKind.serverRejected,
        detail: 'The server rejected this request (bad_model).');
    expect(outcomeBody(zh, o), contains('bad_model'));
    expect(outcomeBody(en, o), contains('bad_model'));
    expect(rejectionCode('no code here'), '?');
  });

  // The pause line used a third name (自动扫描) for 监控相册 next to a
  // different 后台扫描 row, and '手动添加' read as 手动输入, which calls no
  // AI and so never lifts the pause.
  test('the scan-pause line names the toggle and the path that resumes it',
      () {
    final until = DateTime(2026, 10, 12, 15);
    final now = DateTime(2026, 10, 12, 9);
    String line(l, String kind) => autoScanPausedLine(l,
        kind: kind,
        until: until,
        provider: 'gemini',
        serverBackend: 'claude',
        now: now)!;
    expect(line(zh, 'rejectedKey'), startsWith('监控相册已暂停：'));
    expect(line(zh, 'regionBlocked'), startsWith('监控相册已暂停：'));
    expect(line(zh, 'regionBlocked'), contains('记录 › 从最近照片选择'));
    expect(line(en, 'rejectedKey'), startsWith('Watch Camera Roll is paused:'));
    expect(line(en, 'rejectedKey'), contains('in AI Provider,'));
    expect(line(en, 'regionBlocked'), contains('Log › From recent photos'));
  });

  // The own server has an upload key and no API key.
  test('a refused key of the own server is called its upload key', () {
    final until = DateTime(2026, 10, 12, 15);
    for (final l in [en, zh]) {
      for (final provider in ['gemini', 'server']) {
        final own = provider == 'server';
        final texts = [
          autoScanPausedLine(l,
              kind: 'rejectedKey',
              until: until,
              provider: provider,
              serverBackend: 'claude',
              now: DateTime(2026, 10, 12, 9))!,
          autoScanPausedNotice(l,
              kind: 'rejectedKey',
              provider: provider,
              serverBackend: 'claude')!,
        ];
        for (final text in texts) {
          expect(text, contains(l == zh ? 'AI 服务' : 'AI Provider'));
          expect(text.contains('API'), !own, reason: text);
          expect(text.contains(l == zh ? '上传密钥' : 'upload key'), own,
              reason: text);
        }
      }
    }
  });

  // r171 C22: paused for a dietary profile too long for the own server.
  // The line names where to shorten it, and the path that resumes the
  // scan at once (a photo added by hand, whose analysis lifts the pause).
  // Test This Provider is not offered: its key check never sends the
  // profile (only its photo stage does), so a pass there proves nothing
  // about it.
  test('the profile pause names where to shorten it and what resumes it',
      () {
    final until = DateTime(2026, 12, 12, 15);
    final now = DateTime(2026, 12, 12, 9);
    String line(AppLocalizations l) => autoScanPausedLine(l,
        kind: 'profileTooLong',
        until: until,
        provider: 'server',
        serverBackend: 'claude',
        now: now)!;
    expect(line(zh), startsWith('监控相册已暂停：'));
    expect(line(zh), contains('「设置 › 饮食偏好」'));
    expect(line(zh), contains('「记录 › 从最近照片选择」'));
    expect(line(zh), contains(dayTimeLabel(zh, until, now: now)));
    expect(line(en), startsWith('Watch Camera Roll is paused:'));
    expect(line(en), contains('Settings › Dietary Profile'));
    expect(line(en), contains('Log › From recent photos'));
    expect(line(en), contains(dayTimeLabel(en, until, now: now)));
    for (final l in [en, zh]) {
      expect(line(l), isNot(contains(l.testProvider)),
          reason: 'the key check never sends the profile');
    }
  });

  test('a profile too long for the own server is said in the app language, '
      'English word for word', () {
    const line = 'Your dietary profile is too long for your server: shorten '
        'it in Settings › Dietary Profile, then retry the photo.';
    const o = PhotoOutcome(PhotoOutcomeKind.failed, line,
        errorKind: AnalysisErrorKind.profileTooLong, detail: line);
    expect(outcomeBody(en, o), line);
    expect(en.errProfileTooLong, line);
    expect(outcomeBody(zh, o), zh.errProfileTooLong);
    expect(outcomeSnackbar(zh, o), contains(zh.errProfileTooLong));
    expect(retryReason(zh, o), isNull,
        reason: 'no "later": the same profile is refused again');
  });

  // The own server's failed handshakes (settings-5 and the settings lane's
  // review): a certificate that fails verification, and an https://
  // address where what answers does not speak https at all (the server's
  // http port, a Wi-Fi sign-in page). Each is kept like a request that did
  // not get through (network: Today counts the photo as waiting), but each
  // was also worded as one, "Could not reach the provider (network or
  // service issue)", which sent the user to their Wi-Fi for a certificate
  // that expired on the server. Each now has a line of its own.
  group("the own server's failed handshake", () {
    final uri = Uri.parse('https://203.0.113.7/api/analyze_photo');
    // As the analyzer passes them on, verbatim (provider_analyzers.dart
    // _post): the client's line, then the system's reason.
    final certificate = ServerCertificateException(
        uri,
        const HandshakeException(
            'Handshake error in client',
            OSError('\n\tCERTIFICATE_VERIFY_FAILED: certificate has '
                'expired(handshake.cc:393)'))).message;
    final notHttps = ServerNotHttpsException(
        uri,
        const HandshakeException('Handshake error in client',
            OSError('\n\tWRONG_VERSION_NUMBER(tls_record.cc:127)'))).message;

    PhotoOutcome failed(String line,
            {bool shared = false, bool picked = false}) =>
        PhotoOutcome(PhotoOutcomeKind.failed, line,
            retryable: true,
            errorKind: classifyAnalysisError(line),
            detail: line,
            shared: shared,
            picked: picked);

    final cases = <(
      String,
      String,
      String Function(AppLocalizations),
      String Function(AppLocalizations)
    )>[
      (
        'a certificate',
        certificate,
        (l) => l.errServerCertificate,
        (l) => l.reasonServerCertificate
      ),
      (
        'an answer that is not https',
        notHttps,
        (l) => l.errServerNotHttps,
        (l) => l.reasonServerNotHttps
      ),
    ];
    for (final (name, line, body, reason) in cases) {
      test('$name: a line of its own in both languages, the photo kept and '
          'waiting as before', () {
        final o = failed(line);
        expect(o.errorKind, AnalysisErrorKind.network,
            reason: 'kept, and waiting on Today, like any request that did '
                'not get through');
        for (final l in [en, zh]) {
          expect(outcomeBody(l, o), body(l), reason: l.localeName);
          expect(outcomeBody(l, o), isNot(l.errNetwork));
          expect(retryReason(l, o), reason(l), reason: l.localeName);
          expect(outcomeBody(l, o, deliberate: true),
              l.outcomeRetryLaterMsg(reason(l)));
          expect(outcomeSnackbar(l, failed(line, shared: true)),
              l.outcomeShareRetryMsg(reason(l)));
          expect(outcomeSnackbar(l, failed(line, picked: true)),
              l.outcomePickRetryMsg(reason(l)));
        }
        for (final s in [
          body(zh),
          reason(zh),
          outcomeSnackbar(zh, failed(line, shared: true)),
        ]) {
          expect(
              RegExp('[A-Za-z]{4,}')
                  .hasMatch(s.replaceAll(RegExp('https?'), '')),
              isFalse,
              reason: 'no English in zh: $s');
        }
      });
    }

    test('the not-https line is told apart from the certificate line', () {
      expect(isServerNotHttpsMessage(notHttps), isTrue);
      expect(isServerNotHttpsMessage(certificate), isFalse);
      expect(
          isServerNotHttpsMessage(
              'Error contacting the provider (network or service issue).'),
          isFalse);
    });

    // Control: every other request that did not get through keeps the
    // network words, as Today's row does (it has the kind, not the line).
    test('any other network line keeps the network words', () {
      for (final line in [
        'Error contacting the provider (network or service issue).',
        'Error contacting Gemini (network or service issue). Please try '
            'again.',
      ]) {
        final o = failed(line);
        expect(o.errorKind, AnalysisErrorKind.network);
        for (final l in [en, zh]) {
          expect(outcomeBody(l, o), l.errNetwork);
          expect(retryReason(l, o), l.reasonNetwork);
        }
      }
      final row = PhotoOutcome(PhotoOutcomeKind.failed, '',
          retryable: true, errorKind: AnalysisErrorKind.network);
      expect(retryReason(zh, row), zh.reasonNetwork);
    });
  });

  // Run 7 (B2) gave a saved address no request can be built on its own
  // words where the photo is said in full (errBadServerAddress), but the
  // short reason a picked photo's snackbar puts in parentheses still said
  // "no server address or upload key is set": the address IS set (settings
  // lane handoff).
  test('a bad saved address is never "no server address is set", in the '
      'short reason either', () {
    PhotoOutcome failed(String line, {bool retryable = true}) => PhotoOutcome(
        PhotoOutcomeKind.failed, line,
        retryable: retryable,
        errorKind: classifyAnalysisError(line),
        detail: line,
        picked: true);
    final unusable = failed(
        'Check your server address in Settings — it is not a valid web '
        'address.');
    // ServerAnalyzer's 404: the address leads to no Chopstats API. It
    // fails for good, so no pick line wraps it; the reason is still right.
    final notFound = failed(
        'Check your server address in Settings — it is not a valid web '
        "address for your server (HTTP 404). Enter just the server's "
        'address, like https://your.server.',
        retryable: false);
    for (final o in [unusable, notFound]) {
      expect(o.errorKind, AnalysisErrorKind.noServerKey);
      for (final l in [en, zh]) {
        expect(retryReason(l, o), l.reasonBadServerAddress,
            reason: '${l.localeName}: ${o.message}');
      }
    }
    for (final l in [en, zh]) {
      expect(outcomeSnackbar(l, unusable),
          l.outcomePickRetryMsg(l.reasonBadServerAddress));
      expect(outcomeSnackbar(l, unusable), isNot(contains(l.reasonNoServerKey)));
    }
    expect(RegExp('[A-Za-z]{4,}').hasMatch(zh.reasonBadServerAddress), isFalse);
    // A missing address or key keeps its reason, and the others theirs.
    expect(
        retryReason(
            en,
            failed('No server address or upload key is set — add them in '
                'Settings.')),
        en.reasonNoServerKey);
    expect(retryReason(zh, failed(kServerNeedsHttpsMessage)),
        zh.reasonServerNeedsHttps);
    expect(retryReason(zh, failed(kServerKeyOtherHostMessage)),
        zh.reasonServerKeyOtherHost);
  });

  // These pin the DAY count, so the clock is fixed at 24-hour (the label
  // follows the phone's 12/24-hour setting since the Android push; that is
  // pinned in clock_format_test.dart).
  String label24(AppLocalizations l, DateTime when, {DateTime? now}) =>
      dayTimeLabel(l, when, now: now, use24h: true);

  // dayTimeLabel took the elapsed time between two LOCAL midnights, and the
  // spring-forward day is 23 h long: in a DST zone it said "Today" for
  // tomorrow and for yesterday (run 7, B21). Counting calendar dates holds
  // in every host time zone, so these pass wherever the suite runs.
  group('dayTimeLabel counts calendar days', () {
    test('across the spring-forward change', () {
      expect(calendarDayDiff(DateTime(2027, 3, 14, 22), DateTime(2027, 3, 15, 21)), 1);
      expect(calendarDayDiff(DateTime(2027, 3, 15, 10), DateTime(2027, 3, 14, 14, 2)), -1);
      expect(calendarDayDiff(DateTime(2027, 3, 13, 23), DateTime(2027, 3, 15, 1)), 2);
      expect(calendarDayDiff(DateTime(2027, 3, 16, 0, 30), DateTime(2027, 3, 14, 23)), -2);
      expect(calendarDayDiff(DateTime(2026, 3, 8, 22), DateTime(2026, 3, 9, 21)), 1);
      // The fall-back day (25 h) and an ordinary day.
      expect(calendarDayDiff(DateTime(2026, 11, 1, 22), DateTime(2026, 11, 2, 7)), 1);
      expect(calendarDayDiff(DateTime(2026, 10, 12, 0, 1), DateTime(2026, 10, 12, 23, 59)), 0);
      // Month and year boundaries.
      expect(calendarDayDiff(DateTime(2026, 12, 31, 23), DateTime(2027, 1, 1, 1)), 1);
    });

    test('the labels on those days', () {
      expect(label24(en, DateTime(2027, 3, 15, 21), now: DateTime(2027, 3, 14, 22)),
          en.timeTomorrow('21:00'));
      expect(label24(zh, DateTime(2027, 3, 15, 21), now: DateTime(2027, 3, 14, 22)),
          zh.timeTomorrow('21:00'));
      expect(label24(en, DateTime(2027, 3, 14, 14, 2), now: DateTime(2027, 3, 15, 10)),
          en.timeYesterday('14:02'));
      expect(label24(en, DateTime(2027, 3, 15, 1), now: DateTime(2027, 3, 13, 23)),
          'Mar 15 01:00');
      expect(label24(en, DateTime(2027, 3, 14, 9, 5), now: DateTime(2027, 3, 14, 23)),
          en.timeToday('09:05'));
    });
  });

  // 2026-11-06: the label counted the HOURS between two local midnights and
  // divided by 24. On the day DST starts those are 23, which is "0 days":
  // the next summary read "Today 21:30" all that day once its slot had
  // passed, and the last background run read "Today 14:02" all the next.
  // Teeth under a US or EU zone; in UTC (CI) these days are ordinary.
  test('the day label counts CALENDAR days, also across a DST change', () {
    final now = DateTime(2026, 7, 17, 9);
    expect(label24(en, DateTime(2026, 7, 17, 21, 30), now: now),
        'Today 21:30');
    expect(label24(en, DateTime(2026, 7, 18, 7), now: now),
        'Tomorrow 07:00');
    expect(label24(en, DateTime(2026, 7, 16, 14, 2), now: now),
        'Yesterday 14:02');
    expect(label24(en, DateTime(2026, 7, 15, 14, 2), now: now),
        'Jul 15 14:02');
    expect(label24(en, DateTime(2026, 7, 19, 7), now: now), 'Jul 19 07:00');
    expect(label24(zh, DateTime(2026, 7, 18, 7), now: now), '明天 07:00');
    // 23:59 to 00:01 is tomorrow, two minutes away.
    expect(
        label24(en, DateTime(2026, 7, 18, 0, 1),
            now: DateTime(2026, 7, 17, 23, 59)),
        'Tomorrow 00:01');

    for (final (starts, next) in [
      (DateTime(2026, 3, 8), DateTime(2026, 3, 9)), // US: the 23-hour day
      (DateTime(2026, 3, 29), DateTime(2026, 3, 30)), // EU
      (DateTime(2026, 11, 1), DateTime(2026, 11, 2)), // US: the 25-hour day
    ]) {
      DateTime at(DateTime day, int h, int m) =>
          DateTime(day.year, day.month, day.day, h, m);
      for (final hour in const [0, 3, 12, 22, 23]) {
        expect(label24(en, at(next, 21, 30), now: at(starts, hour, 40)),
            'Tomorrow 21:30',
            reason: 'from $starts at $hour:40');
        expect(label24(en, at(starts, 14, 2), now: at(next, hour, 40)),
            'Yesterday 14:02',
            reason: 'from $next at $hour:40');
        expect(label24(en, at(starts, 21, 30), now: at(starts, hour, 40)),
            'Today 21:30');
      }
    }
  });
}

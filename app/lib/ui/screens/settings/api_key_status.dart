/// What the API Key page says under the key field: that the key works, or
/// what is wrong and what to do about it.
library;

import 'package:flutter/material.dart';

import '../../../core/cjk_spacing.dart';
import '../../../core/contracts.dart' show KeyProbe, KeyProbeResult;
import '../../../core/outcome_kind.dart';
import '../../../l10n/app_localizations.dart';
import '../../../services/analyzer/api_key_chars.dart';
import '../../diagnostics.dart' show providersBehindVpn;
import '../../large_text.dart';
import '../../outcome_text.dart' show accountBlockedText, isModelNotFree, topUpFix;
import '../../provider_names.dart';
import '../../theme/tokens.dart';

/// How good the news is: the colour and the mark of the line.
enum KeyNews { good, wait, bad }

/// The button under the line, if there is something to do right here.
enum KeyStep { done, retry, paste }

/// One answer about a key, in the app's words.
class KeyVerdict {
  const KeyVerdict(this.news, this.title, {this.detail, this.step});

  final KeyNews news;
  final String title;
  final String? detail;
  final KeyStep? step;
}

/// What [probe] means for the user who has just put a key in. [model] is the
/// one in use, which the check asks for; [keepsPhotos] is whether photos
/// wait on the phone meanwhile (Watch Camera Roll).
KeyVerdict keyVerdict(
  AppLocalizations l, {
  required String provider,
  required String model,
  required KeyProbe probe,
  required bool keepsPhotos,
}) {
  final name = providerLabel(provider);
  final kind = classifyAnalysisError(probe.message);
  switch (probe.result) {
    case KeyProbeResult.ok:
      return KeyVerdict(KeyNews.good, l.apiKeyWorks,
          detail: l.apiKeyWorksNext, step: KeyStep.done);
    case KeyProbeResult.outOfCredit:
      // A free tier's day is used up: nothing to pay, a day to wait.
      return kind == AnalysisErrorKind.quotaPaused
          ? KeyVerdict(KeyNews.wait, l.diagDailyQuotaUsed,
              detail: keepsPhotos ? l.diagFixQuota : l.diagFixQuotaPlay)
          : KeyVerdict(KeyNews.wait, l.diagOutOfCredit,
              detail: topUpFix(l, provider), step: KeyStep.retry);
    case KeyProbeResult.rateLimited:
      // No answer at all judged no key.
      return kind == AnalysisErrorKind.network
          ? KeyVerdict(KeyNews.wait, l.apiKeySavedNotChecked,
              detail: probe.serviceDown
                  ? joinCjkSpaces(l.apiKeyServiceDown(name))
                  : providersBehindVpn.contains(provider)
                      ? l.diagFixVpn
                      : l.diagFixNetwork,
              step: KeyStep.retry)
          : KeyVerdict(KeyNews.wait, l.diagRateLimited, step: KeyStep.retry);
    case KeyProbeResult.modelNotFound:
      return KeyVerdict(
          KeyNews.wait,
          isModelNotFree(probe.message)
              ? l.errModelNotFree
              : l.diagModelNotFound(model),
          detail: l.apiKeyPickModel);
    case KeyProbeResult.regionBlocked:
      return KeyVerdict(KeyNews.bad, joinCjkSpaces(l.errRegionBlocked(name)),
          step: KeyStep.retry);
    case KeyProbeResult.accountBlocked:
      // Doubao: a good key, and one step left in the console.
      if (provider == 'doubao') {
        return KeyVerdict(KeyNews.wait, l.apiKeyModelNotActivated,
            detail: l.apiKeyActivateDoubao, step: KeyStep.retry);
      }
      return KeyVerdict(KeyNews.bad, accountBlockedText(l, probe.message),
          step: KeyStep.retry);
    case KeyProbeResult.unclear:
      return KeyVerdict(KeyNews.wait, l.apiKeySavedNotChecked,
          detail: probe.message, step: KeyStep.retry);
    case KeyProbeResult.rejected:
      return isApiKeyUnsendableMessage(probe.message)
          ? KeyVerdict(KeyNews.bad, l.errKeyUnsendable, step: KeyStep.paste)
          : KeyVerdict(KeyNews.bad, joinCjkSpaces(l.apiKeyRefused(name)),
              detail: l.apiKeyRefusedFix, step: KeyStep.paste);
  }
}

/// The line itself, a row of the key's group: [mark], [title], what to do
/// ([detail]) and a button for it ([action]). A screen reader says it as it
/// comes, without being on it.
class KeyStatusRow extends StatelessWidget {
  const KeyStatusRow({
    super.key,
    required this.mark,
    required this.title,
    this.detail,
    this.action,
  });

  /// The mark and colour of [news].
  KeyStatusRow.news(
    BuildContext context, {
    super.key,
    required KeyNews news,
    required this.title,
    this.detail,
    this.action,
  }) : mark = switch (news) {
          KeyNews.good => Icon(Icons.check_circle_rounded,
              size: 22, color: context.colors.success),
          KeyNews.wait => Icon(Icons.error_outline_rounded,
              size: 22, color: context.colors.warning),
          KeyNews.bad => Icon(Icons.cancel_rounded,
              size: 22, color: context.colors.danger),
        };

  final Widget mark;
  final String title;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final colors = context.colors;
    final large = isLargeText(context);
    final size = large ? 40.0 : 22.0;
    final sign = ExcludeSemantics(
        child: SizedBox.square(dimension: size, child: FittedBox(child: mark)));
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          container: true,
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: theme.bodyLarge?.copyWith(
                      color: colors.label, fontWeight: FontWeight.w600)),
              if (detail case final detail?)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.s2),
                  child: Text(detail,
                      style: theme.bodyMedium
                          ?.copyWith(color: colors.secondaryLabel)),
                ),
            ],
          ),
        ),
        if (action case final action?)
          Padding(
              padding: const EdgeInsets.only(top: AppSpace.s8), child: action),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.rowH, vertical: AppSpace.s12),
      // In large text the mark beside it would take the text's room.
      child: large
          ? SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [sign, const SizedBox(height: AppSpace.s4), text],
              ),
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                sign,
                const SizedBox(width: AppSpace.s12),
                Expanded(child: text),
              ],
            ),
    );
  }
}

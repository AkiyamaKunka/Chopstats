/// Body's log check: what the last eight weeks of the food log say next to the
/// scale (core/log_check_logic.dart), the study behind it, and Hide. Body shows
/// it only when there is something to say.
library;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../../core/log_check_logic.dart';
import '../app_formats.dart';
import '../format.dart' show formatKcal;
import '../l10n.dart';
import '../theme/tokens.dart';
import '../unit_text.dart';
import 'grouped.dart' show GroupedCard, kGroupInset;
import 'source_link.dart';

/// What adults of a weight burn, worked out from 6,497 measurements (Bajunaid
/// et al., Nature Food 2025). The address forwards to nature.com.
final Uri logCheckSource =
    Uri.parse('https://doi.org/10.1038/s43016-024-01089-5');

class LogCheckCard extends StatelessWidget {
  const LogCheckCard(
      {super.key,
      required this.check,
      required this.now,
      required this.onHide,
      this.openUrl});

  final LogCheck check;

  /// Body's clock: a date of another year is shown with its year.
  final DateTime now;
  final VoidCallback onHide;

  /// Opens the source; injectable so widget tests need no url_launcher.
  final Future<bool> Function(Uri url)? openUrl;

  /// In the browser, as a restaurant's source opens (meal_editor_screen.dart
  /// _openSource); one that did not open says so.
  Future<void> _openSource(BuildContext context) async {
    final open = openUrl ??
        (url) => launcher.launchUrl(url,
            mode: launcher.LaunchMode.externalApplication);
    var opened = false;
    try {
      opened = await open(logCheckSource);
    } catch (_) {}
    if (opened || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.connectBrowserFailed)));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = context.colors;
    return GroupedCard(
      key: const Key('bodyLogCheck'),
      // Always under the weight card: without weigh-ins there is no check.
      margin: const EdgeInsets.fromLTRB(
          kGroupInset, AppSpace.cardGap, kGroupInset, 0),
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.logCheckTitle,
              style:
                  theme.textTheme.titleMedium?.copyWith(color: colors.label)),
          const SizedBox(height: AppSpace.s8),
          unitText(
            l,
            l.logCheckBody(AppFormats.shortDate(context, check.to, now: now),
                formatKcal(check.loggedKcal)),
            key: const Key('bodyLogCheckText'),
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: colors.secondaryLabel),
          ),
          const SizedBox(height: AppSpace.s4),
          SourceLink(
            key: const Key('bodyLogCheckSource'),
            host: 'nature.com',
            onOpen: () => _openSource(context),
          ),
          const SizedBox(height: AppSpace.s8),
          OutlinedButton(
            key: const Key('bodyLogCheckHide'),
            onPressed: onHide,
            child: Text(l.logCheckHide),
          ),
        ],
      ),
    );
  }
}

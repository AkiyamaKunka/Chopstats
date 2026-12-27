/// 'Source: {host}' on a line of its own, a link that opens the page in the
/// browser: under a restaurant's published numbers, and under Body's log check.
library;

import 'package:flutter/material.dart';

import '../l10n.dart';
import '../large_text.dart' show addressText;
import '../theme/tokens.dart' show AppSpace;

class SourceLink extends StatelessWidget {
  const SourceLink({super.key, required this.host, required this.onOpen});

  final String host;

  /// Null: nothing opens, and it is read as plain text.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    // Its own node, announced as a link: without one it is read as plain text
    // inside the card's text. The label replaces the visible text, so that
    // the host is read once.
    return Semantics(
      container: true,
      link: onOpen != null,
      label: onOpen == null
          ? l.assistSourceHost(host)
          : l.assistSourceLinkLabel(host),
      child: InkWell(
        onTap: onOpen,
        child: ExcludeSemantics(
          // It stands on its own line, not in a sentence, so it has the
          // platform's minimum tap height (44 pt iOS, 48 dp Android). The text
          // is at the top start; the extra height goes below it.
          child: ConstrainedBox(
            constraints:
                BoxConstraints(minHeight: AppSpace.tapHeightOf(context)),
            child: Align(
              alignment: AlignmentDirectional.topStart,
              widthFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  l.assistSourceHost(addressText(context, host)),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: color,
                    decoration: TextDecoration.underline,
                    decorationColor: color,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

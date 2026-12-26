/// The pieces one meal is drawn with, shared by Today's meal cards, Day
/// detail's rows and the result sheet (meal_result_sheet.dart) so a meal
/// reads the same everywhere: the header (thumbnail, title, calories, clock,
/// corrected mark), the number chips, the restaurant assist's chip and the
/// corrected mark itself.
library;

import 'package:flutter/material.dart';

import '../../core/leftover_logic.dart' show eatenShareOf;
import '../../services/photo/glasses.dart' show isMetaGlassesAnalysis;
import '../format.dart';
import '../l10n.dart';
import '../unit_text.dart';
import '../large_text.dart';
import '../theme/tokens.dart';
import 'glasses_badge.dart';
import 'macro_chart.dart' show MacroPalette;
import 'meal_check_panel.dart' show mealShareSpoken, mealShareText;

/// What a meal is, in two lines beside its thumbnail: the name with the
/// calories at the right edge, where the eye runs down the list, and under
/// them the clock with the rest of the numbers ([chips]).
///
/// Where the calories would leave the name too little of the line (a small
/// phone at a larger text size) they go to the chips, and the name has the
/// line to itself.
///
/// Above 1.5x (isLargeText) everything stands under one another and the
/// title takes every line it needs. Beside a 3x clock a meal name was
/// cut to a few glyphs ('拿铁/咖…', 'Ch…') on the main screen (A4). The
/// thumbnail moves ABOVE the title then too: beside it, the 60-pt column
/// left an AX5 title about 200 pt and English names broke mid-word
/// ('Pan- / fried du / mplings').
class MealHeader extends StatelessWidget {
  const MealHeader({
    super.key,
    required this.title,
    required this.total,
    required this.time,
    this.leading,
    this.marker,
    this.chips,
    this.maxTitleLines,
    this.showChevron = false,
    this.titleKey,
    this.timeKey,
  });

  final String title;

  /// The meal's calories as they are drawn ('~255 kcal').
  final String total;

  /// The meal's display clock (context.clock).
  final String time;

  /// The thumbnail; null gives the title the whole width.
  final Widget? leading;

  /// Shown beside the clock (the corrected mark).
  final Widget? marker;

  /// The rest of the meal's numbers; with [total] among them when it is
  /// called with true, because it does not stand beside the title.
  final Widget Function(bool withTotal)? chips;

  /// The title's line limit at standard sizes (ellipsis after it); none at
  /// accessibility sizes.
  final int? maxTitleLines;

  /// The disclosure chevron of a row that opens the editor. At accessibility
  /// sizes only: at the standard ones [total] has the right edge.
  final bool showChevron;
  final Key? titleKey;
  final Key? timeKey;

  /// The most of the title's line that [total] may take.
  static const double _mostOfLine = 0.45;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final below = isLargeText(context);
    final limit = below ? null : maxTitleLines;
    final titleText = Text(
      title,
      key: titleKey,
      maxLines: limit,
      overflow: limit == null ? null : TextOverflow.ellipsis,
      style: theme.textTheme.titleMedium?.copyWith(color: colors.label),
    );
    final timeText = Text(
      time,
      key: timeKey,
      style: theme.textTheme.bodySmall?.copyWith(
        color: colors.secondaryLabel,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final mark = marker;
    final numbers = chips;
    if (below) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(height: AppSpace.s8),
          ],
          titleText,
          const SizedBox(height: AppSpace.s2),
          // The chevron ends the clock's line: a column of its own beside
          // the title took the width that a long word needs.
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(child: timeText),
                    if (mark != null) ...[
                      const SizedBox(width: AppSpace.s8),
                      mark,
                    ],
                  ],
                ),
              ),
              if (showChevron) ...[
                const SizedBox(width: AppSpace.s4),
                Icon(Icons.chevron_right_rounded,
                    size: scaledGlyph(context, 20),
                    color: colors.tertiaryLabel),
              ],
            ],
          ),
          if (numbers != null) ...[
            const SizedBox(height: AppSpace.s8),
            numbers(true),
          ],
        ],
      );
    }
    final totalStyle = theme.textTheme.titleMedium?.copyWith(
      color: colors.accent,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Row(
      children: [
        if (leading != null) ...[
          leading!,
          const SizedBox(width: AppSpace.s12),
        ],
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            final beside = textWidth(context, total, totalStyle) <=
                box.maxWidth * _mostOfLine;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (beside)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: titleText),
                      const SizedBox(width: AppSpace.s8),
                      Text(total,
                          key: const Key('mealTotal'),
                          maxLines: 1,
                          softWrap: false,
                          style: totalStyle),
                    ],
                  )
                else
                  titleText,
                const SizedBox(height: AppSpace.chipGap),
                // The chips under the clock where the line is too short for
                // both.
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpace.s8,
                    runSpacing: AppSpace.s4,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: timeText),
                          if (mark != null) ...[
                            const SizedBox(width: AppSpace.s8),
                            mark,
                          ],
                        ],
                      ),
                      if (numbers != null) numbers(!beside),
                    ],
                  ),
                ),
              ],
            );
          }),
        ),
      ],
    );
  }
}

/// [base] pt scaled with the text, up to 1.5x: SF Symbols beside text grow
/// with Dynamic Type, and a 15-pt pencil beside a 3x clock all but vanished.
double scaledGlyph(BuildContext context, double base) =>
    MediaQuery.textScalerOf(context).scale(base).clamp(base, base * 1.5);

/// The ✏️ corrected-by-hand mark (spec §2.2 / §5.2). With [tooltip] its
/// name is a tooltip (long-press shows it); otherwise the icon's own
/// semantic label names it.
class CorrectedMark extends StatelessWidget {
  const CorrectedMark({super.key, this.iconKey, this.tooltip = false});

  /// On the Icon (Today keeps Key('correctedBadge')).
  final Key? iconKey;
  final bool tooltip;

  @override
  Widget build(BuildContext context) {
    final name = context.l10n.correctedBadge;
    final icon = Icon(
      Icons.edit_rounded,
      key: iconKey,
      size: scaledGlyph(context, 15),
      color: AppColors.of(context).secondaryLabel,
      semanticLabel: tooltip ? null : name,
    );
    return tooltip ? Tooltip(message: name, child: icon) : icon;
  }
}

/// One number chip: the meal's kcal (solid accent, [emphasized]) or a macro
/// in its fixed identity hue ([tint], at the chip alpha) with label-colour
/// text. Identity never rests on colour alone: the P/C/F letter stays in
/// [label]. The total is SOLID so it never turns into a near-twin of the
/// carb tint; the tint alpha (0.20 light / 0.25 dark, AppColors) was
/// a11y-measured: visible, with the text still 6:1 or better.
class MealChip extends StatelessWidget {
  const MealChip({
    super.key,
    required this.label,
    this.emphasized = false,
    this.tint,
  });

  final String label;
  final bool emphasized;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final tint = this.tint;
    final background = emphasized
        ? colors.accent
        : tint != null
            ? tint.withValues(alpha: colors.macroChipAlpha)
            : colors.fill;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: background,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.chipH, vertical: AppSpace.chipV),
        child: unitText(
          context.l10n,
          label,
          style: AppNumerals.of(context).chip.copyWith(
              color: emphasized ? colors.onAccent : colors.label),
        ),
      ),
    );
  }
}

/// A meal's numbers as chips: its calories, then protein, carbs and fat,
/// from its stored [analysis] (display fallbacks of spec §3.5).
///
/// Macro chips carry their FIXED identity hues (research: Apple's color
/// discipline — the same metric wears the same color on every screen; grey
/// chips made Today color-blind). The total wears the solid accent so it
/// stays the first thing read (see [MealChip]).
///
/// The short labels are for the eye: a screen reader hears each macro's
/// full name and unit ('Protein 53 g'), as Today's macro trio reads. Read
/// aloud, 'P: 53g' named nothing (C31).
///
/// Drawn as the chat prints a macro (nlMacroAmount): 'P: 53g' in English,
/// '蛋白 53g' in Chinese, with no ASCII colon after the label.
class MealNumberChips extends StatelessWidget {
  const MealNumberChips(this.analysis,
      {super.key, this.showTotal = true, this.showEaten = false});

  final Map<String, dynamic> analysis;

  /// The calories first; not where they stand beside the meal's name
  /// ([MealHeader]).
  final bool showTotal;

  /// Also says which part of the meal the user ate, once they told Quick
  /// check: these are that part's numbers.
  final bool showEaten;

  @override
  Widget build(BuildContext context) {
    final a = analysis;
    final eaten = showEaten ? eatenShareOf(a) ?? 1 : 1.0;
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        if (showTotal)
          _chip(context, mealTotalText(context.l10n, a), emphasized: true),
        _chip(
            context,
            context.l10n.nlMacroAmount(context.l10n.macroProteinShort,
                displayMacro(a, 'total_protein_g')),
            spoken: '${context.l10n.macroProtein} ${displayMacro(a, 'total_protein_g')} g',
            tint: MacroPalette.of(context).protein),
        _chip(
            context,
            context.l10n.nlMacroAmount(context.l10n.macroCarbsShort,
                displayMacro(a, 'total_carbs_g')),
            spoken: '${context.l10n.macroCarbs} ${displayMacro(a, 'total_carbs_g')} g',
            tint: MacroPalette.of(context).carbs),
        _chip(
            context,
            context.l10n.nlMacroAmount(context.l10n.macroFatShort,
                displayMacro(a, 'total_fat_g')),
            spoken: '${context.l10n.macroFat} ${displayMacro(a, 'total_fat_g')} g',
            tint: MacroPalette.of(context).fat),
        if (eaten < 1)
          KeyedSubtree(
            key: const Key('mealAteChip'),
            child: _chip(context,
                context.l10n.mealCardAte(mealShareText(context.l10n, eaten)),
                spoken: context.l10n
                    .mealCardAte(mealShareSpoken(context.l10n, eaten))),
          ),
        // Taken with Meta glasses (design G2a): where the photo came from,
        // after what the meal holds.
        if (isMetaGlassesAnalysis(a))
          const MetaGlassesBadge(key: Key('metaGlassesBadge')),
      ],
    );
  }

  /// [spoken], when given, is what a screen reader hears in place of the
  /// drawn [label].
  Widget _chip(BuildContext context, String label,
      {bool emphasized = false, Color? tint, String? spoken}) {
    final chip = MealChip(label: label, emphasized: emphasized, tint: tint);
    return spoken == null
        ? chip
        : Semantics(label: spoken, excludeSemantics: true, child: chip);
  }
}

/// A meal's calories as every list of meals prints them ('~255 kcal').
String mealTotalText(AppLocalizations l, Map<String, dynamic> analysis) =>
    '~${l.kcalAmount(displayTotalCalories(analysis))}';

/// The restaurant assist's chip: the chain's published numbers in use, or
/// a suggestion to review (a tap on it, or on the whole card on Today,
/// opens the editor). Outlined, not filled — the filled chips above are the
/// meal's numbers.
class AssistChip extends StatelessWidget {
  const AssistChip({super.key, required this.text, this.unseen = false});

  final String text;

  /// An automatic change the user has not opened yet: a dot beside it.
  final bool unseen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final icon = MediaQuery.textScalerOf(context).scale(14).clamp(14.0, 28.0);
    return Container(
      key: const Key('assistChip'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.storefront_outlined,
              size: icon, color: scheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Flexible(
            child: unitText(
              context.l10n,
              text,
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
              // The words take the lines they need, at every text size: a
              // cut chain name would say nothing. Two lines cut the long
              // table names (Red Robin Gourmet Burgers and Brews) on
              // 320–390 pt phones (RC 1.6.0); a name is at most
              // kAssistBrandNameMax characters, so the chip stays short.
            ),
          ),
          if (unseen) ...[
            const SizedBox(width: 6),
            Semantics(
              label: context.l10n.assistUnseenLabel,
              child: Container(
                key: const Key('assistUnseenDot'),
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

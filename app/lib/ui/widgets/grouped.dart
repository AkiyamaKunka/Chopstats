/// Apple-style grouped inset lists — the Settings restructure's foundation.
///
/// Anatomy per Apple's HIG and the iOS Settings app (2026 pass): sections
/// are inset rounded cards on a *grouped* background, headers are quiet
/// sentence-case captions, and FOOTERS carry the helper sentence that
/// Material screens scatter as inline paragraphs. Rows are ≥44pt (48 dp
/// on Android) with a 29pt icon badge, label, trailing value, and a
/// chevron when they disclose. Forms live one level down (progressive
/// disclosure): the root shows STATE, subpages hold controls.
///
/// Hand-rolled rather than CupertinoListSection so both platforms render
/// identically inside MaterialApp. Colours, type and radii come from the
/// design tokens (theme/tokens.dart).
library;

import 'dart:math' show min;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart' show HapticFeedback;

import '../l10n.dart';
import '../large_text.dart';
import '../own_route.dart' show IgnoresOpeningTap, OpeningTapShield;
import '../unit_text.dart';
import '../theme/tokens.dart';
import 'headings.dart';

/// Apple's ACTUAL neutral system values, not seed-derived: deriving these
/// from the clay scheme tinted every page pink (user verdict 2026-08-02).
/// Clay stays the ACCENT; surfaces are neutral — which is also exactly
/// how Apple does it (systemGroupedBackground #F2F2F7 / #000000).
/// Prefer [pageColor], which also knows when it is inside a sheet.
Color groupedBackground(ColorScheme scheme) =>
    AppColors.forBrightness(scheme.brightness).page;

/// The page colour at [context] (the sheet colour inside a grouped sheet).
Color pageColor(BuildContext context) => AppColors.of(context).page;

/// The cell colour at [context] (#FFFFFF / #1C1C1E; inside a grouped
/// sheet #FFFFFF / #2C2C2E, so dark cells stay visible on the sheet).
Color cellColor(BuildContext context) => AppColors.of(context).cell;

/// One physical pixel: Apple's hairline separator.
double hairlineWidth(BuildContext context) =>
    1 / MediaQuery.devicePixelRatioOf(context);

/// Shared cell geometry — ONE gutter, ONE radius everywhere.
const double kGroupInset = AppSpace.gutter;
const double kCellRadius = AppRadius.cell;

/// A standalone grouped cell (hero cards, meal cards): same geometry and
/// background as a GroupedSection's cell stack, with an optional tap whose
/// highlight always clips to the cell radius.
class GroupedCard extends StatelessWidget {
  const GroupedCard({
    super.key,
    required this.child,
    this.onTap,
    this.margin = const EdgeInsets.fromLTRB(kGroupInset, 12, kGroupInset, 0),
    this.padding = EdgeInsets.zero,
    this.actions,
  });
  final Widget child;
  final VoidCallback? onTap;

  /// More that a card with [onTap] can do, by name, in the actions menu of a
  /// screen reader: on the node that says the card.
  final Map<CustomSemanticsAction, VoidCallback>? actions;
  final EdgeInsetsGeometry margin;

  /// Inside the cell, around [child] (cards use 16; MealCard keeps 12).
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final content =
        padding == EdgeInsets.zero ? child : Padding(padding: padding, child: child);
    final tap = onTap;
    Widget card = Material(
      color: colors.cell,
      borderRadius: BorderRadius.circular(kCellRadius),
      clipBehavior: Clip.antiAlias,
      child: tap == null
          ? content
          : InkWell(
              highlightColor: colors.highlight,
              onTap: () {
                HapticFeedback.selectionClick();
                tap();
              },
              child: content,
            ),
    );
    // A bare InkWell only adds a tap action: VoiceOver read a tappable
    // card (a Today meal) as static text, never 'button' (A11).
    if (tap != null) {
      card = Semantics(
          button: true,
          container: true,
          customSemanticsActions: actions,
          child: card);
    }
    return Padding(padding: margin, child: card);
  }
}

/// One inset grouped section: optional header, rounded cell stack with
/// hairline separators, optional footer. With no [children] and a
/// [footer] it renders the footer alone (an explanation under a group
/// that has no rows of its own).
class GroupedSection extends StatelessWidget {
  const GroupedSection({
    super.key,
    this.header,
    this.footer,
    this.separatorInset = AppSpace.separatorInsetBadge,
    required this.children,
  });

  final String? header;

  /// 57 aligns past an icon badge; rows WITHOUT badges pass 16 so the
  /// hairline aligns with their text (Apple's rule: label-aligned).
  final double separatorInset;

  /// Apple puts explanations UNDER the group, small and quiet — not inside
  /// rows and not as paragraphs between fields.
  final String? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    // The header, each row and the footer are each a semantics node of
    // their own (container), in the order they are drawn. Inside a list
    // item (Settings, Body, Usual foods, the Leftover picker), whatever did
    // not conflict merged into the item's node: one row with the header and
    // the footer was ONE heading-button ('Profile, Dietary Profile, Not
    // set'), and the footer was read inside the heading, before the rows
    // (C29). A row's container takes in its own semantics (a custom action
    // around it), so they stay that row's. It carries the row's key, so a
    // keyed row is still moved, not built again, when a row before it
    // goes or comes.
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          kGroupInset, AppSpace.sectionTop, kGroupInset, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (header != null) _sectionHeader(context, header!),
          if (children.isNotEmpty)
            Material(
              color: colors.cell,
              borderRadius: BorderRadius.circular(kCellRadius),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0) _separator(context, separatorInset),
                    Semantics(
                        key: _rowKey(children[i]),
                        container: true,
                        child: children[i]),
                  ],
                ],
              ),
            ),
          if (footer != null)
            _sectionFooter(context, footer!,
                alone: children.isEmpty && header == null),
        ],
      ),
    );
  }
}

/// A section's header, as [GroupedSection] and [SliverGroupedSection]
/// draw it.
Widget _sectionHeader(BuildContext context, String header,
    {bool live = false}) {
  final theme = Theme.of(context);
  final colors = AppColors.of(context);
  return Padding(
    padding: const EdgeInsets.only(
        left: AppSpace.rowH, bottom: AppSpace.headerToCells),
    // iOS 26 dropped the all-caps footnote headers: sentence
    // case, a size up, semibold.
    child: Semantics(
      header: true,
      headingLevel: sectionHeadingLevel,
      container: true,
      liveRegion: live ? true : null,
      child: Text(
        header,
        style: theme.textTheme.titleSmall
            ?.copyWith(color: colors.secondaryLabel),
      ),
    ),
  );
}

/// The hairline between two rows of a section.
Widget _separator(BuildContext context, double inset) {
  final hairline = hairlineWidth(context);
  return Padding(
    // Separator inset aligns with the label, past the
    // icon badge (16 + 29 + 12); at the accessibility text sizes the rows
    // have no badge.
    padding: EdgeInsets.only(
        left: isLargeText(context) ? min(inset, AppSpace.separatorInset) : inset),
    child: Divider(
        height: hairline,
        thickness: hairline,
        color: AppColors.of(context).separator),
  );
}

/// A section's footer; [alone] when it has no header and no rows.
Widget _sectionFooter(BuildContext context, String footer,
    {required bool alone}) {
  final theme = Theme.of(context);
  final colors = AppColors.of(context);
  return Padding(
    padding: EdgeInsets.fromLTRB(AppSpace.footerSide,
        alone ? 0 : AppSpace.cellsToFooter, AppSpace.footerSide, 0),
    child: Semantics(
      container: true,
      child: unitText(
        context.l10n,
        footer,
        style: wholeWordStyle(context, footer,
            theme.textTheme.bodySmall?.copyWith(color: colors.secondaryLabel),
            width: min(MediaQuery.sizeOf(context).width, kContentMaxWidth) -
                2 * (kGroupInset + AppSpace.footerSide)),
      ),
    ),
  );
}

/// [GroupedSection] as a sliver whose rows are built as they scroll into
/// view, for a list without a bound: Body's history (a row per day
/// logged) sat in one Column, so every reload and tab tap built and laid
/// out every row — hundreds after a year — for the three on screen (C1).
///
/// It draws and reads the same: the header, the rows on one rounded cell
/// with hairlines between them, the footer, each a stop of its own (C29).
/// The cell is painted once behind the rows; each row clips its swipe and
/// its ink to its part of the cell's shape, as the one cell clipped them.
class SliverGroupedSection extends StatelessWidget {
  const SliverGroupedSection({
    super.key,
    this.header,
    this.headerIsLive = false,
    this.footer,
    this.separatorInset = AppSpace.separatorInsetBadge,
    required this.itemCount,
    required this.itemBuilder,
    this.findItemIndex,
    this.semanticIndexOffset = 0,
    this.rowsKey,
  });

  final String? header;

  /// Whether a screen reader says [header] again when it changes: it counts
  /// rows that change with what is typed elsewhere.
  final bool headerIsLive;
  final String? footer;

  /// As [GroupedSection.separatorInset].
  final double separatorInset;

  final int itemCount;

  /// Row [index]; built when it nears the screen.
  final IndexedWidgetBuilder itemBuilder;

  /// A row's index from the key [itemBuilder] gave it (null: gone): a row
  /// keeps its state when rows before it come or go, as a keyed Column's
  /// children do.
  final int? Function(Key key)? findItemIndex;

  /// The rows' first semantic index: the list items before the section.
  final int semanticIndexOffset;

  /// Which list of rows this is. The rows of another list start where the
  /// page is scrolled to; the same list would first build each row between
  /// there and where it was.
  final Key? rowsKey;

  @override
  Widget build(BuildContext context) {
    final find = findItemIndex;
    // Aligned to the start: the Column's start alignment, which gave the
    // header and footer their own width.
    Widget atStart(Widget child) => SliverToBoxAdapter(
        child: Align(alignment: AlignmentDirectional.centerStart, child: child));
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
          kGroupInset, AppSpace.sectionTop, kGroupInset, 0),
      sliver: SliverMainAxisGroup(
        slivers: [
          if (header != null)
            atStart(_sectionHeader(context, header!, live: headerIsLive)),
          if (itemCount > 0)
            DecoratedSliver(
              decoration: BoxDecoration(
                color: AppColors.of(context).cell,
                borderRadius: BorderRadius.circular(kCellRadius),
              ),
              sliver: SliverList(
                key: rowsKey,
                delegate: SliverChildBuilderDelegate(
                  _cell,
                  childCount: itemCount,
                  findChildIndexCallback: find == null
                      ? null
                      : (key) => key is _RowKey ? find(key.value) : null,
                  semanticIndexOffset: semanticIndexOffset,
                  // The rows paint in the cell's layer, as in the Column:
                  // a layer of their own each moved them half a pixel off
                  // the cell at some scroll offsets.
                  addRepaintBoundaries: false,
                ),
              ),
            ),
          if (footer != null)
            atStart(_sectionFooter(context, footer!,
                alone: itemCount == 0 && header == null)),
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, int i) {
    final row = itemBuilder(context, i);
    const corner = Radius.circular(kCellRadius);
    return Column(
      key: _rowKey(row),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (i > 0) _separator(context, separatorInset),
        // The ink surface, clipped to this row's part of the cell.
        Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.vertical(
            top: i == 0 ? corner : Radius.zero,
            bottom: i == itemCount - 1 ? corner : Radius.zero,
          ),
          clipBehavior: Clip.antiAlias,
          child: Semantics(container: true, child: row),
        ),
      ],
    );
  }
}

/// A row's key, on what a section wraps it in: [GroupedSection]'s
/// semantics container, [SliverGroupedSection]'s cell. A key of its own,
/// so a GlobalKey is never used twice.
class _RowKey extends ValueKey<Key> {
  const _RowKey(super.value);
}

/// The key for what wraps [row]; null when [row] has none.
Key? _rowKey(Widget row) {
  final key = row.key;
  return key == null ? null : _RowKey(key);
}

/// The 29pt rounded-square icon badge every iOS Settings row leads with.
///
/// [color] is what the call site asked for — usually a scheme role. The
/// fill PAINTED is resolved at render time: primary → badgeBrand,
/// secondary → badgeNeutral, tertiary → badgeInfo, error → badgeDanger,
/// any other colour as passed. Dark mode's tone-80 roles put the white
/// glyph at 1.70:1; the badge tokens keep it at 3:1 or better (A9).
class RowBadge extends StatelessWidget {
  const RowBadge({super.key, required this.icon, required this.color});
  final IconData icon;
  final Color color;

  /// The fill [RowBadge] paints for [color] at [context].
  static Color fillFor(BuildContext context, Color color) {
    final scheme = Theme.of(context).colorScheme;
    final c = AppColors.of(context);
    if (color == scheme.primary) return c.badgeBrand;
    if (color == scheme.secondary) return c.badgeNeutral;
    if (color == scheme.tertiary) return c.badgeInfo;
    if (color == scheme.error) return c.badgeDanger;
    return color;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: AppSpace.badge,
      height: AppSpace.badge,
      decoration: BoxDecoration(
        color: fillFor(context, color),
        borderRadius: BorderRadius.circular(AppRadius.badge),
      ),
      child: Icon(icon, size: 18, color: const Color(0xFFFFFFFF)),
    );
  }
}

/// One grouped row: badge · title · value · chevron/trailing. ≥44pt
/// (≥48dp on Android: AppSpace.tapHeightOf),
/// selection haptic on tap (Apple's interactions are FELT, not only seen).
class GroupedRow extends StatelessWidget {
  const GroupedRow({
    super.key,
    this.icon,
    this.iconColor,
    required this.title,
    this.titleMaxLines,
    this.value,
    this.trailing,
    this.onTap,
    this.showChevron,
    this.destructive = false,
    this.enabled = true,
    this.linkUrl,
    this.subtitle,
    this.selected = false,
  })  : child = null,
        semanticsLabel = null;

  /// The row frame — padding, minimum height, press highlight, haptic,
  /// chevron and Semantics(button, selected) — around bespoke [child]
  /// content (History days, Body days, checkmark choices in a sheet).
  ///
  /// [semanticsLabel] replaces what the content would read.
  const GroupedRow.custom({
    super.key,
    required Widget this.child,
    this.onTap,
    this.showChevron,
    this.selected = false,
    this.semanticsLabel,
    this.trailing,
    this.enabled = true,
  })  : icon = null,
        iconColor = null,
        title = '',
        titleMaxLines = null,
        value = null,
        destructive = false,
        linkUrl = null,
        subtitle = null;

  final IconData? icon;
  final Color? iconColor;
  final String title;

  /// The lines a title may take before it is cut, up to the accessibility
  /// text sizes. Null, for the app's own words: as many as they need. For
  /// words that can be of any length (a meal's name) in a row that has to
  /// leave room for what is below it.
  final int? titleMaxLines;

  /// The current state, shown where iOS shows it: right side, secondary.
  /// Under the title when one line cannot hold both, as in an iOS value
  /// cell: neither is cut, and no word is broken in a narrow title. Beside
  /// 'Yesterday 10:45 PM', 'Background scan' does not fit on a 393 pt
  /// iPhone; at the larger text sizes most values do not.
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Defaults to true when [onTap] is set and no custom [trailing].
  final bool? showChevron;
  final bool destructive;
  final bool enabled;

  /// Set when the row opens a web page: screen readers announce it as a
  /// link (to this address) instead of a button.
  final Uri? linkUrl;

  /// Optional second line, 2 pt under the title (bodySmall, secondary).
  final Widget? subtitle;

  /// [GroupedRow.custom]'s content.
  final Widget? child;

  /// Marks the row selected for screen readers (an unselected row stays
  /// unmarked) and, when no [trailing] is given, shows the accent
  /// checkmark. A row that draws its own check as [trailing] still sets
  /// it: screen readers do not read that icon, so without it every choice
  /// read alike.
  final bool selected;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final tappable = enabled && onTap != null;
    final custom = child;
    final checkmark = selected && trailing == null;
    final chevron = showChevron ??
        (onTap != null && trailing == null && !checkmark);
    // Accessibility text sizes: the value moves UNDER the title and both
    // wrap, the way iOS Settings lays its cells out there. Side by side,
    // the value's cap plus the chevron left a 2-glyph title 77 pt at AX5,
    // so the root Settings read '后…  系统已关闭' and 'AI…  Claud…'
    // (2026-10-10, test/ui/large_text_overflow_test.dart).
    final stacked = isLargeText(context);
    // There the row's own words get its whole width: the badge, the chevron
    // and a switch beside them left a strip in which names broke inside
    // their words ('Watc|h', 'Backgr|ound') on a 320 to 375 pt phone. The
    // switch goes under the name, at the side it always is.
    final bare = stacked && custom == null;
    final switchBelow = bare && trailing is Switch;

    final Widget body;
    if (custom != null) {
      body = semanticsLabel == null ? custom : ExcludeSemantics(child: custom);
    } else {
      final titleColor = destructive
          ? colors.danger
          : enabled
              ? colors.label
              : colors.label.withValues(alpha: 0.38);
      final titleStyle =
          theme.textTheme.bodyLarge?.copyWith(color: titleColor);
      final valueStyle =
          theme.textTheme.bodyLarge?.copyWith(color: colors.secondaryLabel);
      final sub = subtitle == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 2),
              child: DefaultTextStyle.merge(
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: colors.secondaryLabel),
                child: subtitle!,
              ),
            );
      if (stacked) {
        // From the screen and not from a LayoutBuilder, which a dialog that
        // sizes itself to its content cannot hold.
        final room = min(MediaQuery.sizeOf(context).width, kContentMaxWidth) -
            2 * (kGroupInset + AppSpace.rowH);
        body = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: bare && (trailing == null || switchBelow)
                    ? wholeWordStyle(context, title, titleStyle, width: room)
                    : titleStyle),
            ?sub,
            if (value != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                // Two lines may hold it here: the number keeps its unit.
                child: unitText(context.l10n, value!, style: valueStyle),
              ),
            if (switchBelow)
              Align(alignment: AlignmentDirectional.centerEnd, child: trailing),
          ],
        );
      } else {
        final titleText = Text(
          title,
          style: titleStyle,
          maxLines: titleMaxLines,
          overflow: titleMaxLines == null ? null : TextOverflow.ellipsis,
        );
        final titled = sub == null
            ? titleText
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [titleText, sub],
              );
        // One line while both fit in it, else the two lines above.
        body = value == null
            ? titled
            : OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                spacing: 12,
                overflowSpacing: 2,
                children: [
                  titled,
                  unitText(context.l10n, value!, style: valueStyle),
                ],
              );
      }
    }

    // A bare InkWell only adds a tap action: VoiceOver read navigation
    // rows as static text, never 'button'.
    return Semantics(
      button: tappable && linkUrl == null ? true : null,
      link: tappable && linkUrl != null ? true : null,
      linkUrl: tappable ? linkUrl : null,
      selected: selected ? true : null,
      label: semanticsLabel,
      child: InkWell(
        onTap: !tappable
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        child: ConstrainedBox(
          constraints:
              BoxConstraints(minHeight: AppSpace.tapHeightOf(context)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.rowH),
            child: Row(
              children: [
                if (icon != null && !bare) ...[
                  RowBadge(icon: icon!, color: iconColor ?? theme.colorScheme.primary),
                  const SizedBox(width: AppSpace.badgeGap),
                ],
                // The vertical margins belong to the TEXT, as in UIKit's
                // list cells: 22 + 2 x 11 = 44 pt, and the 29-pt badge or a
                // switch sits centred in that height instead of adding its
                // own margins (badge rows would grow to 51 pt).
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                        vertical:
                            stacked ? AppSpace.rowVStacked : AppSpace.rowV),
                    child: body,
                  ),
                ),
                if (trailing != null && !switchBelow) ...[
                  const SizedBox(width: 8),
                  trailing!,
                ],
                if (checkmark) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.check_rounded, size: 20, color: colors.accent),
                ],
                if (chevron && !bare) ...[
                  const SizedBox(width: 6),
                  ExcludeSemantics(
                    child: Icon(Icons.chevron_right_rounded,
                        size: 20, color: colors.tertiaryLabel),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A grouped toggle row: iOS-style switch, haptic on change.
class GroupedToggleRow extends StatelessWidget {
  const GroupedToggleRow({
    super.key,
    this.icon,
    this.iconColor,
    required this.title,
    required this.value,
    required this.onChanged,
    this.switchKey,
  });

  final IconData? icon;
  final Color? iconColor;
  final String title;
  final bool value;

  /// Null disables the row: dimmed title, inert switch and row.
  final ValueChanged<bool>? onChanged;

  /// Key on the SWITCH itself — existing tests find toggles by key.
  final Key? switchKey;

  @override
  Widget build(BuildContext context) {
    // One screen-reader node, as SwitchListTile does: unmerged, the title
    // was one stop and an unnamed switch another, so the state was never
    // read with the name it belongs to.
    final change = onChanged;
    return MergeSemantics(
      child: GroupedRow(
        icon: icon,
        iconColor: iconColor,
        title: title,
        showChevron: false,
        enabled: change != null,
        trailing: Switch.adaptive(
          key: switchKey,
          value: value,
          onChanged: change == null
              ? null
              : (v) {
                  HapticFeedback.selectionClick();
                  change(v);
                },
        ),
        onTap: change == null ? null : () => change(!value),
      ),
    );
  }
}

/// From this window width the content is capped ([ContentWidthCap]).
const double kWideLayoutMinWidth = 600;

/// The content column's width on a wide window.
const double kContentMaxWidth = 640;

/// Large screens (Android push, 2026-11-13): for targetSdk 36, Android 16
/// ignores orientation and resizability limits at 600 dp and wider, so
/// tablets, foldables and Chromebooks get the app whatever the manifest
/// says, and an 800 dp window stretched every card edge to edge (UX run
/// screenshot 62). From [kWideLayoutMinWidth] [child] is a centred column
/// at most [kContentMaxWidth] wide; below it, the full width as before.
/// The side insets are kept clear too: in landscape with 3-button
/// navigation the cards ran under the side bar (screenshot 73). The page
/// colour shows on either side (it is every scaffold's background).
///
/// The same widgets at every width, so crossing the breakpoint (unfolding,
/// a resized window) keeps [child]'s state.
class ContentWidthCap extends StatelessWidget {
  const ContentWidthCap({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= kWideLayoutMinWidth;
    return SafeArea(
      top: false,
      bottom: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxWidth: wide ? kContentMaxWidth : double.infinity),
          child: child,
        ),
      ),
    );
  }
}

/// The end padding of a scroll on a screen without the tab bar: [base]
/// past the system's bottom inset (Android, A36-2). From Android 15 the
/// app draws edge to edge, under a 3-button navigation bar of 48 dp that
/// covers whatever sits under it (the app's opaque band, NavBarBand, under
/// Android's contrast scrim): a scroll that ended [base] above the
/// screen's bottom left its last line or its last row of photos there
/// however far it scrolled. With the inset it scrolls clear, and the
/// viewport itself still reaches the bottom, edge to edge. MediaQuery's
/// bottom padding is 0 below Android 15 (an opaque bar the app does not
/// draw under) and while the keyboard is up, so nothing moves there; the
/// gesture bar's small inset is added the same way. iPhone keeps [base]
/// alone, as its layouts always had.
double scrollEndInset(BuildContext context, [double base = AppSpace.s32]) =>
    base +
    (Theme.of(context).platform == TargetPlatform.android
        ? MediaQuery.paddingOf(context).bottom
        : 0);

/// Scaffold for a grouped subpage (the disclosure targets): grouped
/// background + iOS-style large-title collapsing header. On a wide window
/// the page is a centred column ([ContentWidthCap]). Its scroll ends past
/// the system's bottom inset ([scrollEndInset]).
class GroupedPage extends StatelessWidget {
  const GroupedPage({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: pageColor(context),
      body: ContentWidthCap(
        child: CustomScrollView(
          // iOS: the grouped table's bounce, even on a short page. Android:
          // the app's Material scrolling, clamped with the stretch
          // overscroll (owner decision 6, 2026-11-20; app.dart).
          physics: Theme.of(context).platform == TargetPlatform.android
              ? null
              : const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics()),
          slivers: [
            appLargeTitleBar(context, title: title),
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ...children,
                  SizedBox(height: scrollEndInset(context)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The iOS large-title bar every tab and subpage uses: a 44-pt toolbar
/// (48 dp on Android: AppSpace.tapHeightOf),
/// a 34-pt bold title under it that collapses into the toolbar on scroll,
/// the page colour at rest and the chrome colour once content scrolls
/// under it.
///
/// Flutter adds the status-bar inset to a `.large` bar ONLY when
/// collapsedHeight is null, so the inset is added here by hand — a bare 44
/// put the collapsed bar under the status bar. The expanded height follows
/// the title's own (clamped, 1.34x) text scale: 113 pt at the default size
/// on iOS, 117 on Android, whose toolbar is 48 (Material's default was 152). That height holds ONE title line, so the
/// title never wraps: a title too wide for the screen shrinks to fit, as a
/// wrapped second line pushed the first up under the clip ("Your own
/// server" on a 375-402 pt iPhone at large text lost half its first line).
///
/// The title is a heading (and, on Android, the page's name) wherever it
/// shows. Flutter marks only the toolbar's copy so, and at rest that copy
/// is at opacity 0 and reads nothing: VoiceOver got the large 'Today' as
/// plain text, the Headings rotor found no page title until the bar had
/// collapsed, and TalkBack named a pushed page with nothing (C32). Once
/// collapsed, the large copy is clipped away and the toolbar's reads.
///
/// [collapsedNote] follows the title in the toolbar's copy alone ("Today ·
/// 2,546 kcal"): a figure the top of the page shows, which has scrolled
/// away by the time that copy shows.
Widget appLargeTitleBar(
  BuildContext context, {
  Key? key,
  required String title,
  String? collapsedNote,
  List<Widget>? actions,
  Widget? leading,
}) {
  final colors = AppColors.of(context);
  final top = MediaQuery.paddingOf(context).top;
  final toolbar = AppSpace.tapHeightOf(context);
  final titleScale =
      (MediaQuery.textScalerOf(context).scale(34) / 34).clamp(1.0, 1.34);
  return SliverAppBar.large(
    key: key,
    title: Semantics(
      header: true,
      headingLevel: pageHeadingLevel,
      // As AppBar names a route: Android names the page, iOS does not.
      namesRoute: switch (defaultTargetPlatform) {
        TargetPlatform.android ||
        TargetPlatform.fuchsia ||
        TargetPlatform.linux ||
        TargetPlatform.windows =>
          true,
        TargetPlatform.iOS || TargetPlatform.macOS => null,
      },
      child: FittedBox(
          fit: BoxFit.scaleDown, child: _BarTitle(title, collapsedNote)),
    ),
    leading: leading,
    actions: actions,
    toolbarHeight: toolbar,
    collapsedHeight: top + toolbar,
    expandedHeight: toolbar + 28 + 41 * titleScale,
    backgroundColor: WidgetStateColor.resolveWith((states) =>
        states.contains(WidgetState.scrolledUnder)
            ? colors.chrome
            : colors.page),
    surfaceTintColor: Colors.transparent,
    scrolledUnderElevation: 0,
  );
}

/// The title of a large-title bar. The bar builds it twice: in its toolbar,
/// with the [note] after it, and large, without.
class _BarTitle extends StatelessWidget {
  const _BarTitle(this.title, this.note);

  final String title;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final inToolbar =
        context.findAncestorWidgetOfExactType<NavigationToolbar>() != null;
    return Text(note != null && inToolbar ? '$title · $note' : title,
        maxLines: 1, softWrap: false);
  }
}

/// A modal sheet in the grouped style: the theme's handle and sheet
/// colour, a title2 heading, and [builder]'s content on in-sheet cells
/// (#FFFFFF light / #2C2C2E dark, so a dark sheet's rows stay visible).
/// Scrolls when taller than the screen; lifts above the keyboard. Takes no
/// tap before it has stood for a moment ([_GroupedSheetRoute]).
Future<T?> showGroupedSheet<T>(
  BuildContext context, {
  String? title,
  String? subtitle,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  RouteSettings? routeSettings,
}) {
  final navigator = Navigator.of(context);
  final words = MaterialLocalizations.of(context);
  // As showModalBottomSheet builds its route.
  return navigator.push(_GroupedSheetRoute<T>(
    builder: (context) => GroupedSheet(
      title: title,
      subtitle: subtitle,
      children: [Builder(builder: builder)],
    ),
    capturedThemes:
        InheritedTheme.capture(from: context, to: navigator.context),
    isScrollControlled: isScrollControlled,
    // What a tap on the area around the sheet does, for a screen reader:
    // without it Material reads out its own name for that area, "Scrim".
    barrierLabel: words.modalBarrierDismissLabel,
    barrierOnTapHint: words.scrimOnTapHint(words.bottomSheetLabel),
    modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
    useSafeArea: true,
    settings: routeSettings,
  ));
}

/// The route of a grouped sheet. A double tap on the button that opens it
/// (Log on Today, say) lands its second tap on whatever row has come up
/// under the finger, or on the dimmed area, and nobody has seen either yet:
/// a page nobody picked opened, or the sheet closed again and the button
/// seemed to do nothing. Until the sheet has stood for
/// [IgnoresOpeningTap.atLeast], a touch that begins anywhere on it or
/// around it does nothing.
class _GroupedSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _GroupedSheetRoute({
    required super.builder,
    super.capturedThemes,
    required super.isScrollControlled,
    super.barrierLabel,
    super.barrierOnTapHint,
    super.modalBarrierColor,
    super.useSafeArea,
    super.settings,
  });

  /// Runs from the moment the sheet is asked for. A ticker and no timer: it
  /// counts the frames' own time, so a phone too busy to draw the sheet does
  /// not use the wait up before the sheet can be seen.
  late final AnimationController _opening = AnimationController(
    vsync: navigator!,
    duration: IgnoresOpeningTap.atLeast,
    // Not a motion: as long with animations turned off.
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  TickerFuture didPush() {
    _opening.forward();
    return super.didPush();
  }

  @override
  void dispose() {
    _opening.dispose();
    super.dispose();
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation) =>
      OpeningTapShield(
        opening: () => _opening.isAnimating,
        child: super.buildPage(context, animation, secondaryAnimation),
      );
}

/// A sheet's drag handle that closes the sheet through
/// Navigator.maybePop, so a PopScope inside it (DiscardChangesGuard) asks
/// first. Material's own handle and drag-to-dismiss pop the sheet with
/// Navigator.pop, past any PopScope: 72.5 typed in the Body log sheet, a
/// fling down, and it was gone (review 2026-11-13). For a sheet opened with
/// `enableDrag: false, showDragHandle: false`: it looks like the theme's
/// handle (the same 48-pt strip), a drag down past [_closeDistance] or a
/// downward fling closes, and a screen reader's Dismiss does the same. The
/// sheet itself does not follow the finger.
class SheetDragHandle extends StatefulWidget {
  const SheetDragHandle({super.key});

  @override
  State<SheetDragHandle> createState() => _SheetDragHandleState();
}

class _SheetDragHandleState extends State<SheetDragHandle> {
  static const double _closeDistance = 24;
  static const double _closeVelocity = 700; // Material's sheet fling
  double _dragged = 0;

  void _close() => Navigator.maybePop(context);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = theme.bottomSheetTheme.dragHandleSize ?? const Size(32, 4);
    final color = theme.bottomSheetTheme.dragHandleColor ??
        theme.colorScheme.onSurfaceVariant;
    return Semantics(
      key: const Key('sheetDragHandle'),
      label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      container: true,
      button: true,
      onTap: _close,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onVerticalDragStart: (_) => _dragged = 0,
        onVerticalDragUpdate: (d) => _dragged += d.delta.dy,
        onVerticalDragEnd: (d) {
          if (_dragged > _closeDistance ||
              (d.primaryVelocity ?? 0) > _closeVelocity) {
            _close();
          }
        },
        child: SizedBox(
          height: kMinInteractiveDimension,
          child: Center(
            child: Container(
              width: size.width,
              height: size.height,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(size.height / 2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The body of a grouped sheet (see [showGroupedSheet]). [children] see
/// the in-sheet colours ([AppColors.inSheet]), so GroupedSection and
/// GroupedCard draw sheet cells inside it. [dragHandle] draws a
/// [SheetDragHandle] above the scrolling content, for a sheet opened
/// without Material's own handle. [footer] stays in view under the
/// scrolling content (the result sheet's buttons), with a hairline above it.
class GroupedSheet extends StatelessWidget {
  const GroupedSheet({
    super.key,
    this.title,
    this.headOnOneLine = false,
    this.subtitle,
    this.dragHandle = false,
    this.footer,
    required this.children,
  });
  final String? title;

  /// [title] and [subtitle] are drawn smaller where one does not fit one
  /// line: short ones over something that must be in view under them.
  final bool headOnOneLine;
  final String? subtitle;
  final bool dragHandle;
  final Widget? footer;
  final List<Widget> children;

  Widget _head(BuildContext context, String words, TextStyle? style) {
    final text = unitText(context.l10n, words, style: style);
    return headOnOneLine
        ? FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: text)
        : text;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final type = AppTypography.of(context);
    final sheetTheme = theme.copyWith(extensions: [
      ...theme.extensions.values.where((e) => e is! AppColors),
      colors.inSheet(),
    ]);
    final footer = this.footer;
    final scroll = SingleChildScrollView(
      // A sheet's decimal pad has no Return key (Log body): a drag of the
      // sheet puts the keyboard away.
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Semantics(
                header: true,
                headingLevel: pageHeadingLevel,
                child: _head(context, title!,
                    type.title2.copyWith(color: colors.label)),
              ),
            ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: _head(
                  context,
                  subtitle!,
                  theme.textTheme.bodyMedium
                      ?.copyWith(color: colors.secondaryLabel)),
            ),
          Theme(
            data: sheetTheme,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
    return Padding(
      // The keyboard: the sheet's content rises above it.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: dragHandle || footer != null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (dragHandle) const SheetDragHandle(),
                  Flexible(child: scroll),
                  if (footer != null) ...[
                    _separator(context, 0),
                    Theme(data: sheetTheme, child: footer),
                  ],
                ],
              )
            : scroll,
      ),
    );
  }
}

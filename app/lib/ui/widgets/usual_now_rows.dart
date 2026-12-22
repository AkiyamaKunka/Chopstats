/// The rows of the Log sheet, with the usual foods of this hour among them:
/// the first two of My usual foods' "Around this time", those logged at this
/// hour already last. One tap logs such a food as the same row of that page
/// does, and the sheet closes.
///
/// The sheet opens without them. Their list is worked out on the UI thread,
/// so it is read once the sheet has finished opening, and the section joins
/// then. No row that is in sight moves for it, or a finger on its way to one
/// would log a food: the section goes above the others, with as many foods
/// as the sheet has room to grow by, two, one or none. At large text it is
/// the last section instead, and the sheet keeps its height.
///
/// With nothing usual at this hour, or a list that cannot be read, the sheet
/// stays as it opened; My usual foods has the rest and its own Retry.
library;

import 'package:flutter/material.dart';

import '../../services/usual/usual_foods.dart';
import '../format.dart' show formatKcal;
import '../l10n.dart';
import '../large_text.dart';
import '../theme/tokens.dart';
import '../unit_text.dart';
import '../usual_log.dart';
import 'grouped.dart';
import 'reply_note.dart';

class UsualNowRows extends StatefulWidget {
  const UsualNowRows({
    super.key,
    required this.usual,
    required this.onLogged,
    required this.children,
  });

  /// Null: no usual foods in this sheet.
  final UsualFoods? usual;

  /// Closes the sheet; gets the id of the meal a tap logged.
  final ValueChanged<int> onLogged;

  /// The sheet's own sections.
  final List<Widget> children;

  @override
  State<UsualNowRows> createState() => _UsualNowRowsState();
}

class _UsualNowRowsState extends State<UsualNowRows> {
  static const int _maxRows = 2;

  /// The sheet's opening, once it is watched.
  Animation<double>? _opening;

  /// The foods of the section; empty until they are read.
  List<UsualMeal> _meals = const [];

  /// Whether the section is the first one, or else the last. Null while it
  /// is laid out out of sight, to be measured.
  bool? _above;

  /// The height the other sections had before the usual foods joined under
  /// them, which all of them together keep. Null: as tall as they are.
  double? _height;

  /// On all sections together, and on the usual foods while measured.
  final _sectionsKey = GlobalKey();
  final _measuredKey = GlobalKey();

  /// A tap is being logged, or was: no other tap logs.
  bool _logging = false;

  /// Why the last tap could not be saved, in words.
  String? _failed;
  final _failedKey = GlobalKey();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.usual == null || _opening != null) return;
    final opening = _opening = ModalRoute.of(context)!.animation!;
    if (opening.isCompleted) {
      _load();
    } else {
      opening.addStatusListener(_onOpening);
    }
  }

  @override
  void dispose() {
    _opening?.removeStatusListener(_onOpening);
    super.dispose();
  }

  void _onOpening(AnimationStatus status) {
    if (!status.isCompleted) return;
    _opening!.removeStatusListener(_onOpening);
    _load();
  }

  Future<void> _load() async {
    final UsualList list;
    try {
      list = await widget.usual!.frequentMeals();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    _measure([
      ...list.around.where((m) => !m.aroundToday),
      ...list.around.where((m) => m.aroundToday),
    ].take(_maxRows).toList());
  }

  /// Lays the section out with [meals], out of sight, for [_place]. No
  /// meals: no section.
  void _measure(List<UsualMeal> meals) {
    setState(() => _meals = meals);
    if (meals.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _place());
  }

  /// Puts the section, measured in the frame before, where the rows in sight
  /// keep their place. The sheet stands on the bottom of the screen: what
  /// joins above them moves them only once the sheet is as tall as it can
  /// be, so a food it has no room for is left out. What joins under them
  /// would move them as long as it is not, so the sheet keeps its height.
  void _place() {
    if (!mounted) return;
    double height(GlobalKey key) =>
        (key.currentContext!.findRenderObject()! as RenderBox).size.height;
    final sheet =
        Scrollable.of(context).context.findRenderObject()! as RenderBox;
    final room = sheet.constraints.maxHeight - sheet.size.height;
    final above = !isLargeText(context);
    if (above && height(_measuredKey) > room) {
      _measure(_meals.sublist(0, _meals.length - 1));
      return;
    }
    setState(() {
      _above = above;
      if (!above && room > 0) _height = height(_sectionsKey);
    });
  }

  Future<void> _log(UsualMeal meal) async {
    if (_logging) return;
    _logging = true;
    if (_failed != null) setState(() => _failed = null);
    final id = await logUsualFood(context, widget.usual!, meal,
        onFailed: _showFailed);
    if (!mounted) return;
    if (id != null && ModalRoute.of(context)!.isCurrent) {
      // Still logging for a second tap, on the sheet as it closes.
      widget.onLogged(id);
    } else {
      // Nothing was logged, or the user closed the sheet meanwhile and what
      // is on top is not the sheet's to close.
      _logging = false;
    }
  }

  /// Says it under the rows, and scrolls there: large text fills the sheet
  /// with the rows alone.
  void _showFailed(String why) {
    if (!mounted) return;
    setState(() => _failed = why);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final note = _failedKey.currentContext;
      if (!mounted || note == null) return;
      Scrollable.ensureVisible(note,
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.curve,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  @override
  Widget build(BuildContext context) {
    final above = _above;
    final Widget? usual = _meals.isEmpty
        ? null
        : above == null
            ? Offstage(
                child: KeyedSubtree(key: _measuredKey, child: _section(context)))
            : _Joining(fromTop: !above, child: _section(context));
    final sections = Column(
      key: _sectionsKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (above != false) ?usual,
        ...widget.children,
        if (above == false) ?usual,
      ],
    );
    final height = _height;
    return height == null
        ? sections
        : SizedBox(
            height: height, child: SingleChildScrollView(child: sections));
  }

  Widget _section(BuildContext context) {
    final l = context.l10n;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = isLargeText(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupedSection(
          header: l.usualNowHeader,
          separatorInset: AppSpace.separatorInset,
          children: [
            for (final m in _meals)
              GroupedRow.custom(
                key: ValueKey('usualNow:${m.key}'),
                // A plus and no chevron: a tap logs, nothing opens. Large
                // text needs the row's full width.
                trailing: large
                    ? null
                    : Icon(Icons.add_circle_outline_rounded,
                        color: colors.accent),
                showChevron: false,
                onTap: () => _log(m),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // On one line, so that a long name does not take the
                    // room the ways to log need on a small phone.
                    Text(m.title,
                        maxLines: large ? null : 1,
                        overflow: large ? null : TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge
                            ?.copyWith(color: colors.label)),
                    const SizedBox(height: AppSpace.s2),
                    unitText(
                        l,
                        [
                          l.kcalAmount(formatKcal(m.numbers.kcal)),
                          if (m.loggedTodayTime case final time?)
                            l.usualLoggedToday(context.clock(time)),
                        ].join(' · '),
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: colors.secondaryLabel)),
                  ],
                ),
              ),
          ],
        ),
        // Not a snackbar, which would be behind the sheet.
        if (_failed case final failed?)
          Padding(
            key: _failedKey,
            padding: const EdgeInsets.fromLTRB(
                AppSpace.gutter, AppSpace.s8, AppSpace.gutter, 0),
            child: ReplyNote(
                message: failed, textKey: const Key('usualLogFailed')),
          ),
      ],
    );
  }
}

/// Lets [child] in: it grows from its bottom edge, or [fromTop], and takes
/// no taps until it stands, so a tap meant for what was there before does
/// not log a meal. With animations turned off it is there at once, and takes
/// no taps for as long.
class _Joining extends StatefulWidget {
  const _Joining({required this.fromTop, required this.child});

  final bool fromTop;
  final Widget child;

  @override
  State<_Joining> createState() => _JoiningState();
}

class _JoiningState extends State<_Joining>
    with SingleTickerProviderStateMixin {
  /// AnimationBehavior.preserve: it times the wait for taps too, and with
  /// Android's Remove animations on a normal controller runs at 0.05x its
  /// duration.
  late final AnimationController _joining = AnimationController(
      vsync: this,
      duration: AppMotion.standard,
      animationBehavior: AnimationBehavior.preserve);

  @override
  void initState() {
    super.initState();
    _joining.forward();
  }

  @override
  void dispose() {
    _joining.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = AppMotion.isOff(context);
    return AnimatedBuilder(
      animation: _joining,
      builder: (context, child) => IgnorePointer(
        ignoring: _joining.value < 1,
        child: ClipRect(
          child: Align(
            alignment:
                widget.fromTop ? Alignment.topCenter : Alignment.bottomCenter,
            heightFactor: still ? 1 : AppMotion.curve.transform(_joining.value),
            child: child,
          ),
        ),
      ),
      child: widget.child,
    );
  }
}

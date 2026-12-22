/// Log › My usual foods (usual foods §4): the meals the user logged on at
/// least 2 of the last 90 days, the ones usually had around this time
/// first. One tap logs that meal again, now, with the numbers it had (the
/// user's own where they set them): zero AI calls, nothing sent, so no AI
/// consent is asked, as for Enter manually. The snackbar has Undo.
///
/// Opened for another day (the + of a day in History), the list is headed
/// by that day and a tap logs on it, at the clock the food was last eaten.
///
/// Before a log, a similar meal logged in the last 3 h (say the watcher
/// saved a photo of it), or on that other day, asks "Log it again?" first;
/// that check reads the meals fresh at the tap. Hide from this list takes
/// a meal off it (with Undo), and Hidden foods (n) shows it again.
///
/// The list is worked out once on open (UsualFoods.invalidate: a
/// background save bumps no signal) and does not reorder while open.
///
/// Drawn with run 7's kit (theme/tokens.dart, widgets/grouped.dart,
/// widgets/states.dart): grouped rows on the page colour, the shared
/// loading, failure and empty states, and the app's alert dialog.
library;

import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../../core/coerce.dart' show isoDate, otherDay;
import '../../core/contracts.dart';
import '../../services/usual/usual_foods.dart';
import '../format.dart' show formatGrams, formatKcal;
import '../l10n.dart';
import '../unit_text.dart';
import '../large_text.dart';
import '../own_route.dart';
import '../theme/app_dialog.dart';
import '../theme/tokens.dart';
import '../widgets/grouped.dart';
import '../widgets/states.dart';
import '../widgets/usual_offer_card.dart'
    show
        kUsualUndoSnackDuration,
        showUsualSnack,
        usualMacrosSpoken,
        usualUndoPersists;
import '../write_failure_text.dart';
import 'day_detail_screen.dart' show dayTitle;

/// The Log sheet's row for this screen (in the first section, right after
/// Add from photos); the sheet pops 'usual'. Its badge is the neutral grey
/// (badgeNeutral) of the sheet's other plain ways in: run 7 keeps the
/// brand for photos and indigo for Fix.
GroupedRow usualFoodsRow(BuildContext ctx) => GroupedRow(
      key: const Key('addUsual'),
      icon: Icons.history,
      iconColor: Theme.of(ctx).colorScheme.secondary,
      title: ctx.l10n.addUsual,
      value: ctx.l10n.addManualNote,
      onTap: () => Navigator.of(ctx).pop('usual'),
    );

class UsualFoodsScreen extends StatefulWidget {
  const UsualFoodsScreen(
      {super.key, required this.usual, this.day, this.now, this.onLogged});

  final UsualFoods usual;

  /// Told the id of each meal logged here. Undo takes that meal out of the
  /// log again and tells nobody.
  final void Function(int mealId)? onLogged;

  /// The day a tap logs on ('YYYY-MM-DD'). Null, or the day it is at the
  /// tap: now.
  final String? day;

  /// The clock the day labels read; null is the device's (tests inject).
  final DateTime Function()? now;

  @override
  State<UsualFoodsScreen> createState() => _UsualFoodsScreenState();
}

class _UsualFoodsScreenState extends State<UsualFoodsScreen>
    with IgnoresOpeningTap {
  UsualList? _list;
  bool _loading = true;
  bool _failed = false;

  /// A log (with its "Log it again?" check) is running: every row waits,
  /// so a double tap logs once.
  bool _saving = false;

  /// Meals logged since the screen opened: their rows show a check.
  final Set<String> _logged = {};

  /// Popped and still mounted for its exit transition (300–500 ms): the
  /// user has left, and a dialog or sheet shown from here lands over the
  /// screen below. Read only while [mounted].
  bool get _popped => !(ModalRoute.of(context)?.isActive ?? true);

  /// Meals hidden since the list was read, and how many listed meals are
  /// hidden in all.
  final Set<String> _hidden = {};
  int _hiddenCount = 0;

  @override
  void initState() {
    super.initState();
    // Fresh on every open: a photo the background run saved bumps no
    // signal (M1).
    widget.usual.invalidate();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await widget.usual.frequentMeals(day: widget.day);
      if (!mounted) return;
      setState(() {
        _list = list;
        _hidden.clear();
        _hiddenCount = list.hiddenCount;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _retry() {
    setState(() {
      _loading = true;
      _failed = false;
    });
    _load();
  }

  DateTime _now() => (widget.now ?? DateTime.now)();

  /// The day [m] was last logged, as it is said inside a line ('today').
  String _lastDay(UsualMeal m) {
    final now = _now();
    return m.lastDate == isoDate(now)
        ? context.l10n.tabToday.toLowerCase()
        : context.friendlyDay(m.lastDate, now: now);
  }

  /// The day a tap logs on, in the app's words; null while that is now.
  String? _dayName() {
    final now = _now();
    final day = otherDay(widget.day, now);
    return day == null ? null : dayTitle(context, day, now);
  }

  // ── One tap ──

  Future<void> _log(UsualMeal m) async {
    if (_saving || opening) return;
    final usual = widget.usual;
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      Meal? recent;
      try {
        recent = await usual.loggedRecently(m, day: widget.day);
      } catch (_) {
        recent = null; // unsure: a failed read never blocks the log
      }
      if (!mounted) return;
      // Backed out during the read: "Log it again?" would open over the
      // screen below, and its Log again would find this screen gone and
      // log nothing. Not asked, so not logged, as Cancel and as on a
      // disposed screen. A tap with no similar meal still logs, with Undo.
      if (recent != null &&
          (_popped || await _confirmAgain(recent) != true)) {
        return;
      }
      if (!mounted) return;
      final day = _dayName();
      final undoBelow = isLargeText(context);
      final UsualLogResult? done;
      try {
        done = await usual.logAgain(m, day: widget.day);
      } catch (e) {
        showUsualSnack(
            messenger,
            SnackBar(
                key: const Key('usualLogFailed'),
                content: Text(writeFailedText(l, e, l.usualLogFailed))));
        return;
      }
      if (done == null) return; // another log was still running
      widget.onLogged?.call(done.mealId);
      if (mounted) setState(() => _logged.add(m.key));
      final said = day == null
          ? l.usualLoggedSnack(done.title, formatKcal(done.kcal))
          : l.outcomeSavedOnDayMsg(
              day,
              '${done.title} · '
              '${l.kcalAmount(formatKcal(done.kcal))}');
      final undo = SnackBarAction(
        label: l.assistUndo,
        onPressed: () async {
          var undone = false;
          try {
            undone = await usual.undoLog(done!);
          } catch (_) {}
          if (undone) {
            if (mounted) setState(() => _logged.remove(m.key));
          } else {
            showUsualSnack(
                messenger,
                SnackBar(
                    key: const Key('usualUndoStale'),
                    content: Text(l.usualUndoStale)));
          }
        },
      );
      showUsualSnack(messenger, SnackBar(
        key: const Key('usualLoggedSnack'),
        duration: kUsualUndoSnackDuration,
        persist: usualUndoPersists(messenger),
        content: undoBelow
            ? _UndoBelow(
                words: (lines) => unitText(l, said,
                    maxLines: lines, overflow: TextOverflow.ellipsis),
                undo: undo)
            : unitText(l, said),
        action: undoBelow ? null : undo,
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// "Log it again?" over [recent], a similar meal of the last 3 h, or of
  /// the other day a tap logs on. That day stands above it then: the clock
  /// alone reads as today's.
  Future<bool?> _confirmAgain(Meal recent) {
    final day = _dayName();
    return showDialog<bool>(
      context: context,
      builder: (ctx) => appAlertDialog(
        key: const Key('usualAgainDialog'),
        title: Text(ctx.l10n.usualAgainTitle),
        content: Text([
          ?day,
          ctx.l10n.usualAgainBody(
              usualMealTitle(recent.analysis), ctx.clock(recent.time)),
        ].join('\n')),
        actions: [
          TextButton(
              key: const Key('usualAgainCancel'),
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(ctx.l10n.cancel)),
          FilledButton(
              key: const Key('usualAgainConfirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(ctx.l10n.usualAgainConfirm)),
        ],
      ),
    );
  }

  // ── Hiding ──

  Future<void> _hide(UsualMeal m) async {
    final usual = widget.usual;
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await usual.hide(m);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    setState(() {
      if (_hidden.add(m.key)) _hiddenCount++;
    });
    showUsualSnack(messenger, SnackBar(
      key: const Key('usualHiddenSnack'),
      duration: kUsualUndoSnackDuration,
      persist: usualUndoPersists(messenger),
      content: Text(l.usualHiddenSnack),
      action: SnackBarAction(
        label: l.assistUndo,
        onPressed: () async {
          try {
            await usual.unhide(m);
          } catch (_) {
            return;
          }
          if (mounted) {
            setState(() {
              if (_hidden.remove(m.key)) _hiddenCount--;
            });
          }
        },
      ),
    ));
  }

  /// Hidden foods (n): the hidden meals still in the last 90 days, each
  /// with Show again. The list is read again once it closes.
  Future<void> _showHidden() async {
    final usual = widget.usual;
    List<UsualMeal> hidden;
    try {
      hidden = await usual.hiddenMeals();
    } catch (_) {
      hidden = const [];
    }
    // Backed out during the read: no sheet over the screen below.
    if (!mounted || _popped) return;
    var changed = false;
    // showGroupedSheet's title is fixed when the sheet opens, and this one
    // counts the meals still hidden, so the route builds the same
    // GroupedSheet itself (as Body's log sheet does).
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) => GroupedSheet(
          key: const Key('usualHiddenSheet'),
          title: ctx.l10n.usualHiddenRow(hidden.length),
          children: [
            if (hidden.isNotEmpty)
              GroupedSection(
                separatorInset: AppSpace.separatorInset,
                children: [
                  for (final m in hidden)
                    _HiddenRow(
                      key: ValueKey('usualHidden:${m.key}'),
                      meal: m,
                      onShow: () async {
                        try {
                          await usual.unhide(m);
                        } catch (_) {
                          return;
                        }
                        changed = true;
                        setSheet(() => hidden = [
                              for (final h in hidden)
                                if (h.key != m.key) h,
                            ]);
                        if (hidden.isEmpty && ctx.mounted) {
                          Navigator.of(ctx).pop();
                        }
                      },
                    ),
                ],
              ),
          ],
        ),
      ),
    );
    if (!changed || !mounted) return;
    await _load();
  }

  // ── The screen ──

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      backgroundColor: pageColor(context),
      appBar: AppBar(title: Text(l.addUsual)),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    if (_loading) return const LoadingState(key: Key('usualLoading'));
    final list = _list;
    if (_failed || list == null) {
      return ListView(
        padding: EdgeInsets.only(bottom: scrollEndInset(context)),
        children: [
          InlineError(
            key: const Key('usualListFailed'),
            message: l.usualListFailed,
            onRetry: _retry,
            retryKey: const Key('usualRetry'),
          ),
        ],
      );
    }
    final around = [
      for (final m in list.around)
        if (!_hidden.contains(m.key)) m,
    ];
    final more = [
      for (final m in list.more)
        if (!_hidden.contains(m.key)) m,
    ];
    final hiddenRow = _hiddenCount > 0
        ? GroupedSection(children: [
            GroupedRow(
              key: const Key('usualHiddenRow'),
              icon: Icons.visibility_off_outlined,
              iconColor: theme.colorScheme.secondary,
              title: l.usualHiddenRow(_hiddenCount),
              onTap: _showHidden,
            ),
          ])
        : null;
    if (around.isEmpty && more.isEmpty) {
      final allHidden = _hiddenCount > 0;
      return ListView(
        padding: EdgeInsets.only(bottom: scrollEndInset(context)),
        children: [
          EmptyState(
            key: Key(allHidden ? 'usualAllHidden' : 'usualEmpty'),
            icon: allHidden
                ? Icons.visibility_off_rounded
                : Icons.history_rounded,
            title: allHidden ? l.usualAllHidden : l.usualEmpty,
          ),
          ?hiddenRow,
        ],
      );
    }
    final day = _dayName();
    Widget rows(List<UsualMeal> meals) => GroupedSection(
          header: identical(meals, around)
              ? l.usualNowHeader
              : (around.isNotEmpty ? l.usualMoreHeader : day),
          footer: identical(meals, more) || more.isEmpty
              ? (day == null ? l.usualScreenHint : l.usualScreenHintDay(day))
              : null,
          separatorInset: AppSpace.separatorInset,
          children: [
            for (final m in meals)
              _UsualRow(
                key: ValueKey('usualRow:${m.key}'),
                meal: m,
                enabled: !_saving,
                logged: _logged.contains(m.key),
                // In another day's list, "Logged today" would read as if
                // the food were on that day.
                stats: day == null && m.loggedTodayTime != null
                    ? l.usualLoggedToday(context.clock(m.loggedTodayTime!))
                    : l.usualRowStats(m.days90, _lastDay(m)),
                onTap: () => _log(m),
                onHide: () => _hide(m),
              ),
          ],
        );
    return ListView(
      padding: EdgeInsets.only(bottom: scrollEndInset(context)),
      children: [
        if (around.isNotEmpty) rows(around),
        if (more.isNotEmpty) rows(more),
        ?hiddenRow,
      ],
    );
  }
}

/// The message on a logged meal at large text, where a line beside Undo
/// holds a few letters: [undo] stands below the words.
///
/// A message taller than the screen loses its end, and Undo is there. So the
/// words get the lines there is room for on the page of a day, above its +,
/// where the message goes along when the user goes back. A longer food name
/// ends in '…'; a screen reader still says all of it.
class _UndoBelow extends StatelessWidget {
  const _UndoBelow({required this.words, required this.undo});

  /// The words, in at most this many lines.
  final Widget Function(int maxLines) words;
  final Widget undo;

  /// What else takes height there: the + and its margin, the message's
  /// margin and its padding.
  static const double _rest = 56 + kFloatingActionButtonMargin + 12 + 2 * 14;

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style;
    final line = MediaQuery.textScalerOf(context).scale(style.fontSize!) *
        style.height!;
    return ConstrainedBox(
      constraints: BoxConstraints(
          maxHeight: max(
              0,
              MediaQuery.sizeOf(context).height -
                  MediaQuery.viewPaddingOf(context).bottom -
                  _rest)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: LayoutBuilder(
                builder: (context, box) =>
                    words(max(1, box.maxHeight ~/ line))),
          ),
          Align(alignment: AlignmentDirectional.centerEnd, child: undo),
        ],
      ),
    );
  }
}

/// One meal: its title, the numbers a log writes, how often and when it
/// was last logged; ⋯ holds Hide from this list. A tap logs it (no
/// chevron: nothing opens).
class _UsualRow extends StatelessWidget {
  const _UsualRow({
    super.key,
    required this.meal,
    required this.enabled,
    required this.logged,
    required this.stats,
    required this.onTap,
    required this.onHide,
  });

  final UsualMeal meal;
  final bool enabled;
  final bool logged;
  final String stats;
  final VoidCallback onTap;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = context.colors;
    final n = meal.numbers;
    // Each macro as the chat and the meal cards print it (nlMacroAmount):
    // 'P: 10g', '蛋 10g' (no ASCII colon after a Chinese label).
    final numbers = '${l.kcalAmount(formatKcal(n.kcal))} · '
        '${l.nlMacroAmount(l.macroProteinShort, formatGrams(n.p))} · '
        '${l.nlMacroAmount(l.macroCarbsShort, formatGrams(n.c))} · '
        '${l.nlMacroAmount(l.macroFatShort, formatGrams(n.f))}';
    // The one-letter labels are for the eye: a screen reader hears each
    // macro's full name ('Protein 10 g'), as Today's macro trio reads.
    // Read aloud, 'P: 10g' named nothing, and in Chinese 蛋 alone is 'egg'
    // and 碳 'carbon' (C31).
    final spoken = '${l.kcalAmount(formatKcal(n.kcal))} · '
        '${usualMacrosSpoken(l, n, grams: formatGrams)}';
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (logged)
          Icon(Icons.check_circle,
              key: const Key('usualLoggedCheck'),
              size: 20,
              color: colors.accent,
              semanticLabel: l.usualLoggedLabel),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_horiz),
          // The theme's icon-button look (accent, dimmed while pressed
          // on iOS), as the app's other icon buttons: the menu button
          // hands its IconButton a colour of its own (black87 or white),
          // which would win over the theme.
          style: theme.iconButtonTheme.style,
          // Named for its meal, as Edit meal's Remove is (C33): the same
          // 'More actions' on every row said nothing reached by touch.
          tooltip: l.usualMoreActionsNamed(meal.title),
          enabled: enabled,
          onSelected: (_) => onHide(),
          itemBuilder: (_) => [
            PopupMenuItem<String>(
              key: const Key('usualHide'),
              value: 'hide',
              child: Text(l.usualHide),
            ),
          ],
        ),
      ],
    );
    // At large text the check and ⋯ go under the words, as History's day
    // value and the Hidden foods row's Show again do: beside them they
    // took 20 to 34 pt from a 256-pt column on a 320-pt phone, and at AX5
    // 'Avocado', 'Spaghetti' and 'Pepperoni' broke inside the word.
    final stacked = isLargeText(context);
    return GroupedRow.custom(
      onTap: onTap,
      enabled: enabled,
      showChevron: false,
      trailing: stacked ? null : actions,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(meal.title,
              style: theme.textTheme.bodyLarge?.copyWith(color: colors.label)),
          const SizedBox(height: AppSpace.s2),
          Semantics(
            label: spoken,
            excludeSemantics: true,
            child: unitText(l, numbers,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: colors.secondaryLabel)),
          ),
          Text(stats,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: colors.secondaryLabel)),
          if (stacked) actions,
        ],
      ),
    );
  }
}

/// A hidden meal in the Hidden foods sheet, with Show again.
class _HiddenRow extends StatelessWidget {
  const _HiddenRow({super.key, required this.meal, required this.onShow});

  final UsualMeal meal;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final title = Text(meal.title,
        style: Theme.of(context)
            .textTheme
            .bodyLarge
            ?.copyWith(color: context.colors.label));
    // Drawn 'Show again', read with the meal it shows ('Show again:
    // Oatmeal'): every row's was the same 'Show again' (C33's rule). The
    // drawn words come first, as Voice Control users say them.
    final show = TextButton(
      key: const Key('usualUnhide'),
      onPressed: onShow,
      child: Text(context.l10n.usualUnhide,
          semanticsLabel: context.l10n.usualUnhideNamed(meal.title)),
    );
    // At large text the button goes under the title.
    final stacked = isLargeText(context);
    return GroupedRow.custom(
      trailing: stacked ? null : show,
      child: stacked
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, show],
            )
          : title,
    );
  }
}

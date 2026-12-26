/// History: the calories of each day (spec §5.3 — the past 30 days up to
/// today, days sorted descending, average over the days WITH data before
/// today), and of tomorrow too when it has meals. A control above them
/// picks 7 days, 30 days (what the app opens on), 90 days or All; what a
/// bar and a row stand for is core/history_logic.dart's. Its title bar opens
/// Search (meal_search_page.dart).
library;

import 'dart:async' show FutureOr, Timer;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/coerce.dart' show addCalendarDays, isoDate;
import '../../core/contracts.dart';
import '../../core/history_logic.dart';
import '../described_meals.dart' show DescribedMeals;
import '../meal_in_use.dart';
import '../meal_thumbs.dart';
import '../refresh_signal.dart';
import '../restaurant_assist_controls.dart';
import '../services.dart' show SettingsStore;
import '../l10n.dart';
import '../widgets/grouped.dart';
import '../widgets/history_body.dart';
import '../widgets/pickers.dart' show showAppDatePicker;
import '../widgets/range_tabs.dart';
import '../widgets/states.dart';
import 'day_detail_screen.dart';
import 'history_period_screen.dart';
import 'meal_search_page.dart';
import '../similar_photos.dart' show SimilarPhotos;

class HistoryScreen extends StatefulWidget {
  final MealsDao dao;

  /// The range it opens on: 7, 30 or 90 days.
  final int days;
  final MealThumbResolver? thumbs;

  /// Handed to the day's editor (design R6a); null in tests.
  final MealInUseRegistry? mealInUse;

  /// Handed to the day's editor for its restaurant source card (design
  /// R7b), with the assist's mode and consent; null in tests.
  final RestaurantAssistControls? restaurantAssist;
  final SettingsStore? settings;

  /// Handed to the day's editor: its note ("Correct with a note"); null
  /// shows none.
  final MealNoteCorrector? noteCorrector;

  /// Test seam; defaults to [DateTime.now]. The window, the Today label and
  /// the gap rows all read it, so a test can seed its days from the same
  /// instant.
  @visibleForTesting
  final DateTime Function()? clock;
  const HistoryScreen(
      {super.key,
      required this.dao,
      this.days = 30,
      this.thumbs,
      this.mealInUse,
      this.restaurantAssist,
      this.settings,
      this.noteCorrector,
      this.similarPhotos,
      this.onAddMeal,
      this.onShowMeal,
      this.described,
      this.onOpenAiProvider,
      this.clock});

  /// Handed to Day detail's editor: the meal's near-copies
  /// (similar_photos.dart); null shows none.
  final SimilarPhotos? similarPhotos;

  /// Handed to Day detail: what its + opens; null is the blank editor.
  final AddMealToDay? onAddMeal;

  /// Handed to Day detail: goes to a meal of another day.
  final void Function(int mealId)? onShowMeal;

  /// Handed to Day detail: its described meals that are no meals yet; null
  /// shows none.
  final DescribedMeals? described;

  /// Handed to Day detail: opens AI Provider, for a described meal its AI
  /// service refused; null shows no button for it.
  final FutureOr<void> Function()? onOpenAiProvider;

  @override
  State<HistoryScreen> createState() => HistoryScreenState();
}

/// Public so the shell can trigger [reload] when the tab is (re)selected:
/// this screen lives in an IndexedStack, so initState runs once at app
/// launch — without an external reload it would show launch-time data
/// forever.
class HistoryScreenState extends State<HistoryScreen> {
  /// The range chosen. It stays while the app is open; the next launch
  /// opens on [HistoryScreen.days] again.
  late HistoryRange _range = HistoryRange.ofDays(widget.days);

  /// What is on screen, here and on the page of one of its weeks or months.
  /// Null before the first read, and after one that failed ([_failed]).
  final ValueNotifier<HistoryRead?> _read = ValueNotifier(null);
  bool _failed = false;

  /// Whether to show the range control and the way to Search: not before the
  /// first read, nor over a log without a single meal.
  bool _hasLog = false;

  /// The week or month whose page is open.
  HistoryEntry? _period;

  /// The last [reload] started, and its run. Reads overlap (another range
  /// chosen, a save's meals-changed signal, the return to the app): one
  /// that finishes after a newer one started shows nothing, or a slow read
  /// of All put its numbers under the 7 days chosen after it. Its caller
  /// waits for the newer one.
  int _reloadGen = 0;
  Future<void>? _lastReload;

  /// The reload a second past the next local midnight ([_armDayRoll]).
  Timer? _dayRoll;

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    _dayRoll?.cancel();
    _read.dispose();
    super.dispose();
  }

  DateTime _now() => (widget.clock ?? DateTime.now)();

  /// History read its window only when it reloaded (a tab tap, a return to
  /// the app while on History), so left open across midnight it kept the
  /// old [today-29, today]: no row for the new day, the Today label on the
  /// day before. Every reload arms one more, a second past the next LOCAL
  /// midnight, the way Today does (today_screen.dart _armDayRoll): a
  /// calendar step, as a DST day is 23 or 25 hours long, never sooner than
  /// a second, and only while the app is in front (or its state is not
  /// known yet). The shell reloads History, when it is the tab on screen,
  /// at every return to the app (app.dart _reloadOnReturn), and at every
  /// tab tap, which arm the roll again.
  void _armDayRoll(DateTime now) {
    _dayRoll?.cancel();
    if (!mounted) return;
    var wait =
        addCalendarDays(now, 1).difference(now) + const Duration(seconds: 1);
    if (wait < const Duration(seconds: 1)) wait = const Duration(seconds: 1);
    _dayRoll = Timer(wait, () {
      if (!mounted) return;
      final state = WidgetsBinding.instance.lifecycleState;
      if (state != null && state != AppLifecycleState.resumed) return;
      reload();
    });
  }

  Future<void> reload() => _lastReload = _reload(++_reloadGen);

  Future<void> _reload(int gen) async {
    final now = _now();
    _armDayRoll(now);
    final range = _range;
    HistoryRead? read;
    var hasLog = true;
    try {
      var (:from, :to) = range.windowAndBefore(now);
      // The page of the oldest week, left open across midnight, keeps its
      // first day: unread, it would be listed as one without meals.
      final open = _period?.first;
      if (from != null && open != null && open.compareTo(from) < 0) {
        from = open;
      }
      read = HistoryRead(
          range, await widget.dao.dayIntakes(from: from, to: to), now);
      if (read.summary.average == null) {
        hasLog = (await widget.dao.backupCounts()).meals > 0;
      }
    } catch (e) {
      // The raw error is for the log; the screen shows a sentence.
      debugPrint('History: load failed: $e');
      read = null;
    }
    if (!mounted) return;
    if (gen != _reloadGen) {
      await _lastReload;
      return;
    }
    setState(() {
      _read.value = read;
      _failed = read == null;
      _hasLog = hasLog;
    });
  }

  /// The meals changed while another tab is on screen. A tap on this one reads
  /// them in any case; they are read now too, so that it opens on them. Not
  /// All: that would be years of meals read again for each photo logged.
  Future<void> reloadHidden() async {
    if (_range != HistoryRange.all) await reload();
  }

  void _choose(HistoryRange range) {
    if (range == _range && !_failed) return;
    HapticFeedback.selectionClick();
    setState(() {
      _range = range;
      _failed = false;
    });
    reload();
  }

  /// Day drill-down. Always reloads on return: edits, adds and deletes all
  /// change this list, and a local query is far cheaper than plumbing a
  /// result back through a system back-gesture. [revealMealId]: a meal of
  /// that day the user asked to see (the shell's reveal,
  /// ui/meal_reveal.dart), brought on screen and briefly ringed there.
  Future<void> openDay(String date, {int? revealMealId}) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          DayDetailScreen(
              dao: widget.dao,
              date: date,
              now: widget.clock,
              thumbs: widget.thumbs,
              mealInUse: widget.mealInUse,
              restaurantAssist: widget.restaurantAssist,
              settings: widget.settings,
              noteCorrector: widget.noteCorrector,
              similarPhotos: widget.similarPhotos,
              onAddMeal: widget.onAddMeal,
              onShowMeal: widget.onShowMeal,
              described: widget.described,
              onOpenAiProvider: widget.onOpenAiProvider,
              revealMealId: revealMealId),
    ));
    // Same reason for the signal: today's meals edited from here must
    // reach Today and the iOS OS card, not only this list.
    final gen = _reloadGen;
    signalMealsChanged();
    // In the app the signal has the shell read this tab again: not twice.
    if (mounted) await (gen == _reloadGen ? reload() : _lastReload);
  }

  /// The page of a week or month. It shows what History has read, and
  /// opens its days through [openDay].
  Future<void> _openPeriod(HistoryEntry period) async {
    _period = period;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => HistoryPeriodScreen(
          period: period, read: _read, reload: reload, openDay: openDay),
    ));
    _period = null;
  }

  /// Any day up to today, by the calendar: one long ago without a way
  /// through All, and one before the first meal, which has no row.
  Future<void> _pickDay() async {
    final now = _now();
    final day = await showAppDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(2020), // as in Edit meal
      lastDate: now,
    );
    if (day != null && mounted) await openDay(isoDate(day));
  }

  Future<void> _openSearch() => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MealSearchPage(
            mealNames: widget.dao.mealNames, openDay: openDay, now: _now),
      ));

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final read = _read.value;
    final loading = read == null && !_failed;
    // The numbers of the range before, while the one just chosen is read.
    final old = read != null && read.range != _range;
    return RefreshIndicator(
      onRefresh: reload,
      child: CustomScrollView(
        physics: loading
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        slivers: [
          appLargeTitleBar(
            context,
            title: l.tabHistory,
            actions: [
              // Over an empty log too: last night's dinner is logged from
              // yesterday's page.
              if (!loading)
                IconButton(
                  key: const Key('historyGoToDay'),
                  icon: const Icon(Icons.calendar_month_outlined),
                  tooltip: l.historyGoToDay,
                  onPressed: _pickDay,
                ),
              if (_hasLog)
                IconButton(
                  key: const Key('historySearchButton'),
                  icon: const Icon(Icons.search),
                  tooltip: l.historySearch,
                  onPressed: _openSearch,
                ),
            ],
          ),
          if (_hasLog)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: kGroupInset),
                child: RangeTabs(selected: _range, onSelected: _choose),
              ),
            ),
          if (loading)
            const SliverFillRemaining(
                hasScrollBody: false, child: LoadingState())
          else if (read == null)
            SliverToBoxAdapter(
              child: InlineError(
                  key: const Key('historyError'),
                  message: l.historyLoadFailed,
                  onRetry: reload,
                  retryKey: const Key('historyRetry')),
            )
          else
            // They keep the page from jumping, but nobody may take them for
            // the new range's: faint, no taps, not read out.
            SliverSemantics(
              excludeSemantics: old,
              sliver: SliverIgnorePointer(
                ignoring: old,
                sliver: SliverOpacity(
                  opacity: old ? 0.4 : 1,
                  sliver: _content(read),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _content(HistoryRead read) {
    final l = context.l10n;
    if (read.summary.average == null) {
      // Empty copy per spec §5.3. Before the first meal ever it would speak
      // of 30 days to somebody who has only just started.
      return EmptyState.sliver(
        key: const Key('historyEmpty'),
        icon: Icons.bar_chart_rounded,
        title: !_hasLog
            ? l.historyEmptyLog
            : switch (read.range.days) {
                null => l.reportNoMeals,
                final days => l.historyEmpty(days),
              },
      );
    }
    return SliverHistoryBody(
      key: ValueKey(read.range),
      summary: read.summary,
      now: read.at,
      openDay: openDay,
      openPeriod: _openPeriod,
    );
  }
}

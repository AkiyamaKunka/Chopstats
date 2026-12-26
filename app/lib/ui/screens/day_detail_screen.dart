/// One day of history: totals with a macro breakdown, every meal on the day
/// (tap to edit, long-press-free — editing is an explicit screen), a FAB
/// with the ways to log a meal on THIS date
/// ([DayDetailScreen.onAddMeal]), and the day as a picture to share
/// (ui/share_day.dart).
library;

import 'dart:async' show FutureOr, Timer, unawaited;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsService;
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/ai_numbers.dart' show hasAiNumbers;
import '../../core/coerce.dart' show addCalendarDays, isoDate;
import '../../core/contracts.dart';
import '../../core/mainland_edition.dart';
import '../described_meals.dart';
import '../format.dart';
import '../in_view.dart';
import '../l10n.dart';
import '../large_text.dart';
import '../unit_text.dart';
import '../meal_edit_logic.dart' show isRealIsoDate;
import '../meal_in_use.dart';
import '../meal_moved.dart';
import '../meal_thumbs.dart';
import '../own_route.dart' show IgnoresOpeningTap;
import '../refresh_signal.dart';
import '../restaurant_assist_controls.dart';
import '../services.dart' show SettingsStore;
import '../share_day.dart';
import '../widgets/day_report.dart' show reportDateLabel;
import '../widgets/described_meals_rows.dart';
import '../widgets/list_head.dart';
import '../widgets/logged_activity_rows.dart';
import '../widgets/headings.dart';
import '../widgets/macro_chart.dart';
import '../widgets/meal_thumb.dart';
import 'meal_editor_screen.dart';
import '../theme/tokens.dart';
import '../widgets/grouped.dart' show GroupedCard;
import '../widgets/meal_card.dart' show MealFoodLine;
import '../widgets/meal_parts.dart';
import '../widgets/portion_eaten.dart' show mealFoodLines;
import '../widgets/reveal_highlight.dart';
import '../widgets/swipe_to_delete_meal.dart';
import '../widgets/states.dart';
import '../similar_photos.dart' show SimilarPhotos;

/// The title of [date]'s page: the day as its row in History names it. A
/// day of another year has the year too, as on the shared day image ('Sat,
/// Dec 20, 2025'): any day ever logged opens there, and nothing else on
/// the page says which year. What logs on that day names it the same way.
String dayTitle(BuildContext context, String date, DateTime now) =>
    DateTime.tryParse(date)?.year == now.year
        ? context.friendlyDay(date, now: now)
        : reportDateLabel(date,
            localeName: Localizations.maybeLocaleOf(context)?.toString());

/// Opens the ways to log a meal on [day] ('YYYY-MM-DD') over the page of
/// [context], and returns once what it opened has closed: the ids of the
/// meals the user logged there, or took leftovers off, in order.
typedef AddMealToDay = Future<List<int>> Function(
    BuildContext context, String day);

class DayDetailScreen extends StatefulWidget {
  const DayDetailScreen({
    super.key,
    required this.dao,
    required this.date,
    this.now,
    this.thumbs,
    this.mealInUse,
    this.restaurantAssist,
    this.settings,
    this.noteCorrector,
    this.revealMealId,
    this.similarPhotos,
    this.onAddMeal,
    this.onShowMeal,
    this.described,
    this.onOpenAiProvider,
  });

  /// Handed to the editor: the meal's near-copies (similar_photos.dart);
  /// null shows none.
  final SimilarPhotos? similarPhotos;

  final MealsDao dao;
  final String date; // YYYY-MM-DD
  final DateTime Function()? now;

  /// Photo thumbnails for the rows; null (tests) renders placeholders.
  final MealThumbResolver? thumbs;

  /// Held while a meal's editor is open (design R6a); null in tests.
  final MealInUseRegistry? mealInUse;

  /// The restaurant assist for the editor's source card (design R7b), and
  /// its mode and consent; null in tests.
  final RestaurantAssistControls? restaurantAssist;
  final SettingsStore? settings;

  /// Handed to the editor: its note ("Correct with a note"); null shows
  /// none.
  final MealNoteCorrector? noteCorrector;

  /// A meal of this day the user asked to see (the shell's reveal,
  /// ui/meal_reveal.dart): brought on screen and briefly ringed once the
  /// day is loaded. Null: none.
  final int? revealMealId;

  /// What the + opens (the Log sheet for this day). Null: the blank editor
  /// on it.
  final AddMealToDay? onAddMeal;

  /// Goes to a meal of another day: one that was given another date here.
  /// Null: its new day is only said.
  final void Function(int mealId)? onShowMeal;

  /// The meals described in words that are no meals yet: those of this day
  /// have a row each under its total (widgets/described_meals_rows.dart).
  /// Null shows none.
  final DescribedMeals? described;

  /// Opens AI Provider for one of them that its AI service refused, as on
  /// Today. Null shows no button for it.
  final FutureOr<void> Function()? onOpenAiProvider;

  @override
  State<DayDetailScreen> createState() => _DayDetailScreenState();
}

class _DayDetailScreenState extends State<DayDetailScreen>
    with
        RevealsCards<DayDetailScreen>,
        WidgetsBindingObserver,
        IgnoresOpeningTap<DayDetailScreen> {
  /// The day shown: the one the page was opened for, until the arrows beside
  /// the total go to another ([_go]).
  late String _date = widget.date;

  /// The day read next, shown once it is read: the title, the total and the
  /// meals change together.
  late String _next = widget.date;

  bool _loading = true;
  String? _error;
  List<Meal> _meals = const [];

  /// Those of this day that were logged in Fix a meal.
  List<LoggedActivity> _activities = const [];

  /// The day's total and the rows under it, always built while the list is:
  /// how a reveal finds the scroll view.
  final GlobalKey _headKey = GlobalKey(debugLabel: 'dayHead');

  @override
  BuildContext? get revealAnchor => _headKey.currentContext;

  /// The next look at which day it is ([_rollDay]).
  Timer? _dayRoll;

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _armDayRoll();
    // A meal of the day can be written while the page is open and nothing
    // over it says so: the Undo of a usual food tapped once the user is
    // back, a photo that was still being analyzed when they left it.
    mealsChangedSignal.addListener(_load);
    widget.described?.looks.addListener(_showTop);
    _load().then((_) => _ring(widget.revealMealId));
  }

  @override
  void dispose() {
    mealsChangedSignal.removeListener(_load);
    widget.described?.looks.removeListener(_showTop);
    WidgetsBinding.instance.removeObserver(this);
    _dayRoll?.cancel();
    super.dispose();
  }

  /// A page left open into another day: its title said "Today" the next
  /// morning, over yesterday's meals and a + that logs on yesterday. So it
  /// is worked out again a second past each LOCAL midnight, by the step of
  /// History's roll (history_screen.dart _armDayRoll), and at each return
  /// to the app, where the shell reloads its own tabs only.
  void _rollDay() {
    setState(() {});
    _armDayRoll();
  }

  void _armDayRoll() {
    _dayRoll?.cancel();
    final now = _now;
    var wait =
        addCalendarDays(now, 1).difference(now) + const Duration(seconds: 1);
    if (wait < const Duration(seconds: 1)) wait = const Duration(seconds: 1);
    _dayRoll = Timer(wait, _rollDay);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _rollDay();
  }

  /// To the rows of the described meals, at the top, for one of this day.
  void _showTop() {
    if (widget.described?.looked?.day == _date) {
      scrollToTop(revealAnchor);
    }
  }

  /// Brings the row of meal [id] on screen and rings it, once the day is
  /// read. Nothing when there is none.
  void _ring(int? id) {
    if (id == null || !mounted || _error != null) return;
    revealCard(id, [for (final m in _meals) m.id]);
  }

  /// The last read started, and its run. Reads overlap (a save's
  /// meals-changed signal, Back from the Log sheet): one that ends after a
  /// newer one started shows nothing, and its caller waits for the newer
  /// one, as on Today and in History.
  int _loadGen = 0;
  Future<void>? _lastLoad;

  Future<void> _load() => _lastLoad = _read(++_loadGen);

  Future<void> _read(int gen) async {
    try {
      final day = _next;
      // Ordered by the meal's own clock: the DAO sorts by ingestion
      // timestamp, which puts a hand-added or re-dated meal last.
      final meals = byMealClock(await widget.dao.mealsBetween(day, day));
      final activities = await loggedActivities(widget.dao, day);
      if (!mounted) return;
      if (gen != _loadGen) {
        await _lastLoad;
        return;
      }
      keepCardKeys(meals.map((m) => m.id));
      setState(() {
        _date = day;
        _meals = meals;
        _activities = activities;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      // The raw error is for the log; the page says one translated
      // sentence and offers Retry, as Today, History and Body do (L4).
      // sqflite's text is English and carries the statement and its
      // arguments.
      debugPrint('Day: load failed: $e');
      if (!mounted) return;
      if (gen != _loadGen) {
        await _lastLoad;
        return;
      }
      setState(() {
        _date = _next;
        _loading = false;
        _error = context.l10n.dayLoadFailed;
      });
    }
  }

  /// [days] on from the day shown, or from the one on its way after a quick
  /// second tap. A screen reader stays on the arrow, so it is told the day.
  Future<void> _go(int days) async {
    if (opening || (days > 0 && _next.compareTo(isoDate(_now)) >= 0)) return;
    HapticFeedback.selectionClick();
    final day = isoDate(addCalendarDays(DateTime.parse(_next), days));
    _next = day;
    await _load();
    if (!mounted || _date != day || _next != day) return;
    if (!(MediaQuery.maybeSupportsAnnounceOf(context) ?? false)) {
      // Android: the title says itself as it changes (a live region).
      return;
    }
    unawaited(SemanticsService.sendAnnouncement(View.of(context),
        dayTitle(context, day, _now), Directionality.of(context)));
  }

  /// To the day before and the day after, beside the total. None for a stored
  /// date that is no date; no day after today.
  Widget? _arrows(BuildContext context) {
    if (!isRealIsoDate(_date)) return null;
    final l = context.l10n;
    final last = _next.compareTo(isoDate(_now)) >= 0;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
        key: const Key('dayBefore'),
        icon: const Icon(Icons.chevron_left_rounded),
        tooltip: l.dayBefore,
        onPressed: () => _go(-1),
      ),
      IconButton(
        key: const Key('dayAfter'),
        icon: const Icon(Icons.chevron_right_rounded),
        tooltip: l.dayAfter,
        onPressed: last ? null : () => _go(1),
      ),
    ]);
  }

  /// The total and the number of meals, with [_arrows] on the right. A day
  /// without meals says so: nothing logged is not "~0 kcal". On a narrow
  /// phone and at large text the total has its line to itself, or the arrows
  /// push its unit under it.
  Widget _head(BuildContext context, {required num kcal, required int meals}) {
    final l = context.l10n;
    final quiet = Theme.of(context)
        .textTheme
        .bodyMedium
        ?.copyWith(color: AppColors.of(context).secondaryLabel);
    final none = meals == 0; // a photo that was no food is no meal
    final count = Text(none ? l.dayNoMeals : l.reportMeals(meals),
        key: const Key('dayMealCount'), style: quiet);
    final apart =
        isLargeText(context) || MediaQuery.sizeOf(context).width < 360;
    Widget withArrows(Widget left) =>
        Row(children: [Expanded(child: left), ?_arrows(context)]);
    if (none) return withArrows(count);
    final total = _total(context, kcal);
    Widget column(List<Widget> children) => Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: children);
    return apart
        ? column([total, withArrows(count)])
        : withArrows(column([total, count]));
  }

  /// The + of the page. Back from it, the meal it added is ringed: the
  /// last one that is on the page, when it added several. Not one that the
  /// automatic scan logged on this day meanwhile.
  Future<void> _add() async {
    if (opening) return;
    final onAddMeal = widget.onAddMeal;
    // An import can bring a day that is no date, which no meal can be
    // logged on: the editor asks for a real one.
    if (onAddMeal == null || !isRealIsoDate(_date)) return _openEditor();
    final added = await onAddMeal(context, _date);
    if (!mounted) return;
    await _load();
    final here = {for (final m in _meals) m.id};
    _ring(added.where(here.contains).lastOrNull);
  }

  /// Edit meal, of a new meal without [meal]. A tap on the line of one food
  /// opens it at that food ([food]: its place in the meal), as on Today.
  Future<void> _openEditor({Meal? meal, int? food}) async {
    // The second tap of a double tap on the day's row, in History: it lands
    // on whatever meal has come up under the finger.
    if (opening) return;
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => MealEditorScreen(
        dao: widget.dao,
        meal: meal,
        initialDate: _date,
        now: widget.now,
        inUse: widget.mealInUse,
        assist: widget.restaurantAssist,
        settings: widget.settings,
        noteCorrector: widget.noteCorrector,
        mealsChanged: mealsChangedSignal,
        similarPhotos: widget.similarPhotos,
        thumbs: widget.thumbs,
        openItem: food,
        focusOpenItem: false,
      ),
    ));
    // The form of a new meal, closed without a save, changed nothing.
    if (meal == null && saved != true) return;
    // The editor may have deleted the meal (SQLite can reuse a rowid
    // later) or re-dated it; drop any cached thumb for this id.
    if (saved == true && meal != null) widget.thumbs?.evict(meal.id);
    // With or without a Save, as on Today: the source card's answers
    // (design R7b) write at once, and a restaurant lookup may still be
    // running on the server. The assist's sweep passes over a meal that is
    // open in the editor; this signal has it look again, so the answer is
    // collected while the user stays on this page.
    signalMealsChanged();
    if (mounted) await _load();
    if (!mounted || meal == null) return;
    await tellIfMoved(context, widget.dao, meal,
        now: _now, onShowMeal: widget.onShowMeal);
  }

  bool _sharing = false;

  /// This day as a picture, as Today shares itself, with the typical day of
  /// the 7 days before it. No burn: only today's is ever fetched.
  Future<void> _shareDay() async {
    setState(() => _sharing = true);
    final first = DateTime.parse(_date);
    await shareDay(context,
        dao: widget.dao,
        day: _date,
        foodMeals: _meals.where(isFoodMeal).toList(),
        failed: context.l10n.shareThisDayFailed,
        typicalKcal: widget.dao
            .dayIntakes(
                from: isoDate(addCalendarDays(first, -7)),
                to: isoDate(addCalendarDays(first, -1)))
            .then((days) =>
                typicalDayToShow({for (final d in days) d.date: d.kcal})));
    if (mounted) setState(() => _sharing = false);
  }

  /// The day's total. In type this big, large text can leave a line no room
  /// for the number and its unit: the unit then goes under the number, as in
  /// History's rows (kcalValue). Held together, as [unitText] draws them in
  /// Chinese, they were cut inside the unit ('~2,170 千' / '卡'). At twice
  /// its size it grows no more, as Body's weight: past that the number
  /// itself was cut ('~1,83' / '4 kcal') on the narrower phones.
  Widget _total(BuildContext context, num kcal) {
    final l = context.l10n;
    final said = '~${l.kcalAmount(formatKcal(kcal))}';
    return Text.rich(
        TextSpan(
            text: drawnUnits(l, said).replaceAll(noBreakSpace, ' '),
            semanticsLabel: said),
        key: const Key('dayTotalKcal'),
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.0),
        style: AppNumerals.of(context)
            .large
            .copyWith(color: AppColors.of(context).label));
  }

  /// No meal on this day, unless one of it is on its way, with a row of its
  /// own.
  Widget _empty(BuildContext context) {
    final line = widget.described;
    return ListenableBuilder(
      listenable: Listenable.merge([line]),
      builder: (context, _) => line != null && line.hasOn(_date)
          ? const SizedBox.shrink()
          : EmptyState(
              key: const Key('dayEmpty'),
              icon: Icons.no_meals_rounded,
              title: context.l10n.dayEmpty,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totals = todayTotals(_meals);
    // The caller reloads on ANY return (cheap local query) — no result
    // plumbing, so a system back-gesture behaves like the back button.
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {},
      child: Scaffold(
        appBar: AppBar(
          title: PageTitle(dayTitle(context, _date, _now),
              // Beside the button too, at 320 pt and large text.
              onOneLine: true,
              live: _date != widget.date &&
                  !(MediaQuery.maybeSupportsAnnounceOf(context) ?? false)),
          actions: [
            // An import can bring a day that is no date.
            if (_error == null &&
                isRealIsoDate(_date) &&
                _meals.any(isFoodMeal))
              shareDayButton(
                  sharing: _sharing,
                  tooltip: context.l10n.shareThisDayTooltip,
                  onShare: _shareDay),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          FilledButton(
                              onPressed: _load, child: Text(context.l10n.retry)),
                        ],
                      ),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(AppSpace.gutter,
                              AppSpace.s12, AppSpace.gutter, 0),
                          sliver: ListHead(key: _headKey, children: [
                            // The day's total, its meal count and what it was
                            // made of, as one card (the bare headline over a
                            // divider read as loose text on the page).
                            GroupedCard(
                              margin: EdgeInsets.zero,
                              padding:
                                  const EdgeInsets.all(AppSpace.cardPadding),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _head(context,
                                      kcal: totals.cal, meals: totals.meals),
                                  if (totals.meals > 0) ...[
                                    const SizedBox(height: AppSpace.s12),
                                    MacroBreakdownBar(
                                      proteinG: totals.protein,
                                      carbsG: totals.carbs,
                                      fatG: totals.fat,
                                    ),
                                  ],
                                  // As under Today's totals, in the mainland
                                  // edition.
                                  if (mainlandEdition &&
                                      _meals
                                          .where(isFoodMeal)
                                          .any(hasAiNumbers)) ...[
                                    const SizedBox(height: AppSpace.cardGap),
                                    Text(context.l10n.aiNumbersMainland,
                                        key: const Key('aiNumbersLine'),
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                                color: AppColors.of(context)
                                                    .secondaryLabel)),
                                  ],
                                ],
                              ),
                            ),
                            LoggedActivityRows(
                              dao: widget.dao,
                              activities: _activities,
                              settings: widget.settings,
                              margin: const EdgeInsets.only(top: AppSpace.s8),
                              onDeleted: () async {
                                if (mounted) await _load();
                              },
                            ),
                            if (widget.described case final line?)
                              DescribedMealsRows(
                                line: line,
                                day: _date,
                                margin:
                                    const EdgeInsets.only(top: AppSpace.s8),
                                now: widget.now,
                                onOpenAiProvider: widget.onOpenAiProvider,
                                onShow: (entry) => _load()
                                    .then((_) => _ring(entry.meals.first.id)),
                              ),
                          ]),
                        ),
                        SliverPadding(
                          // The + button floats above the system's bottom
                          // inset (the 3-button bar): the clearance is over
                          // it.
                          padding: EdgeInsets.fromLTRB(
                              AppSpace.gutter,
                              0,
                              AppSpace.gutter,
                              AppSpace.fabClearanceOf(context)),
                          sliver: SliverList.list(children: [
                            if (_meals.isEmpty)
                              _empty(context)
                            else
                              const SizedBox(
                                  height:
                                      AppSpace.groupGap - AppSpace.cardGap),
                            for (final m in _meals)
                              // Identity key: element state must follow the
                              // MEAL when the list shifts (a delete above
                              // otherwise leaves this row showing its old
                              // neighbour's resolving photo). The reveal key
                              // (RevealsCards) is that key, and how a reveal
                              // finds the row.
                              RevealHighlight(
                                key: cardKey(m.id),
                                trigger: revealTrigger(m.id),
                                announcement: revealAnnounces(m.id)
                                    ? mealRevealLine(context.l10n, m)
                                    : null,
                                inset: _MealRow.margin,
                                child: SwipeToDeleteMeal(
                                  dao: widget.dao,
                                  meal: m,
                                  margin: _MealRow.margin,
                                  thumbs: widget.thumbs,
                                  inUse: widget.mealInUse,
                                  onDeleted: () async {
                                    if (mounted) await _load();
                                  },
                                  builder: (actions) => _MealRow(
                                    key: ValueKey('meal${m.id}'),
                                    meal: m,
                                    thumb: widget.thumbs?.thumbFor(m),
                                    actions: actions,
                                    onTap: () => _openEditor(meal: m),
                                    onFoodTap: (food) =>
                                        _openEditor(meal: m, food: food),
                                  ),
                                ),
                              ),
                          ]),
                        ),
                      ],
                    ),
                  ),
        floatingActionButton: FloatingActionButton(
          key: const Key('addMealToDay'),
          // A bare '+' read as just 'button' to a screen reader; the
          // tooltip names it (and shows on long-press). Stays the round
          // FAB: the list's bottom padding is sized for it.
          tooltip: context.l10n.dayAddMealTooltip,
          onPressed: _add,
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}

class _MealRow extends StatelessWidget {
  const _MealRow(
      {super.key,
      required this.meal,
      required this.onTap,
      required this.onFoodTap,
      this.thumb,
      this.actions});

  final Meal meal;
  final VoidCallback onTap;

  /// [MealCard.onFoodTap].
  final void Function(int food) onFoodTap;
  final Future<Uint8List?>? thumb;

  /// [GroupedCard.actions].
  final Map<CustomSemanticsAction, VoidCallback>? actions;

  /// Above the row's cell (a reveal's ring follows the cell).
  static const EdgeInsets margin = EdgeInsets.only(top: AppSpace.cardGap);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final a = meal.analysis;
    final food = isFoodMeal(meal);
    final title = mealDescription(a, fallback: context.l10n.nlUnnamedMeal);
    // What was in it, as its card on Today said on the day itself.
    final lines = food
        ? mealFoodLines(context.l10n, a, title,
            style: theme.textTheme.bodySmall)
        : const <Text>[];
    // A GroupedCard, like Today's meal cards: its press highlight clips to
    // the 18-pt corners (the old InkWell's radius-12 ink ran past them)
    // and VoiceOver announces the row as a button (A11).
    return GroupedCard(
      actions: actions,
      margin: margin,
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      onTap: onTap,
      child: Column(
        key: Key('mealRow${meal.id}'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MealHeader(
            // As on Today's cards: photo meals only (a text meal's grey
            // placeholder read as a failed image load), and two title
            // lines at standard sizes (a long dinner took seven).
            leading: thumb != null && meal.imageHash.isNotEmpty
                ? MealThumbView(thumb: thumb, isPhotoMeal: true)
                : null,
            title: title,
            titleKey: const Key('mealRowTitle'),
            total: mealTotalText(context.l10n, a),
            time: context.clock(meal.time),
            timeKey: const Key('mealRowTime'),
            maxTitleLines: 2,
            marker: meal.corrected ? const CorrectedMark() : null,
            chips: (withTotal) => food
                ? MealNumberChips(a, showTotal: withTotal, showEaten: true)
                : Wrap(
                    spacing: AppSpace.s8,
                    runSpacing: AppSpace.s4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (withTotal)
                        MealChip(
                            label: mealTotalText(context.l10n, a),
                            emphasized: true),
                      Text(context.l10n.notFoodTag,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: colors.secondaryLabel)),
                    ],
                  ),
            showChevron: true,
          ),
          if (lines.isNotEmpty) ...[
            const SizedBox(height: AppSpace.s8),
            for (final (i, line) in lines.indexed)
              MealFoodLine(onTap: () => onFoodTap(i), child: line),
          ],
        ],
      ),
    );
  }
}

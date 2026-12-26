/// Today: running totals header with the typical day (spec §5.1), today's
/// meal cards, pull-to-refresh, and the one Meals button (add + fix, spec §4
/// corrections now live in its sheet — the pinned chat bar is gone,
/// 2026-07-31).
library;

import 'dart:async' show FutureOr, Timer, unawaited;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../core/ai_numbers.dart' show hasAiNumbers;
import '../../core/app_channel.dart' show photoLibraryInBuild;
import '../../core/coerce.dart' show addCalendarDays;
import '../../core/contracts.dart';
import '../../core/mainland_edition.dart' show mainlandEdition;
import '../../core/meal_check_logic.dart' show MealCheckRow, mealCheckForToday;
import '../../services/backup/backup_coordinator.dart' show RestoreProgress;
import '../../services/garmin_client.dart';
import '../../services/meal_checks_done.dart' show MealChecksDone;
import '../../services/photo/scan_status.dart' show PhotoScanStatus;
import '../format.dart';
import '../ai_setup.dart' show AiFix, aiSetUp;
import '../auto_scan_paused.dart';
import '../described_meals.dart';
import '../in_view.dart';
import '../l10n.dart';
import '../lighter_model.dart';
import '../unit_text.dart';
import '../widgets/calorie_ring.dart';
import '../widgets/grouped.dart' show GroupedCard, appLargeTitleBar;
import '../widgets/macro_chart.dart' show MacroPalette;
import '../meal_in_use.dart';
import '../meal_moved.dart';
import '../meal_thumbs.dart';
import '../picked_photo_queue.dart' show PickedPhotoQueue;
import '../refresh_signal.dart';
import '../restaurant_assist_controls.dart';
import '../services.dart' show SettingsStore;
import '../share_day.dart';
import '../../services/usual/usual_foods.dart';
import '../widgets/described_meals_rows.dart';
import '../widgets/list_head.dart';
import '../widgets/logged_activity_rows.dart';
import '../widgets/picked_photos_row.dart';
import '../widgets/restoring_row.dart';
import '../widgets/usual_chip.dart';
import '../widgets/usual_offer_card.dart'
    show showUsualSnack, showUsualUsedSnack;
import '../widgets/meal_card.dart';
import '../widgets/meal_check_chip.dart';
import '../widgets/photo_scan_row.dart';
import '../widgets/reveal_highlight.dart';
import '../widgets/swipe_to_delete_meal.dart';
import 'meal_editor_screen.dart';
import '../large_text.dart';
import '../theme/tokens.dart';
import '../widgets/states.dart';
import '../similar_photos.dart' show SimilarPhotos;

class TodayScreen extends StatefulWidget {
  final MealsDao dao;

  /// Photo thumbnails for the cards; null (tests) renders placeholders.
  final MealThumbResolver? thumbs;

  /// Today's Garmin active burn, via the user's server (spec §9). Injected
  /// (null = feature off): Today must not know how the server is reached,
  /// only that a day may have an active-burn number.
  final GarminDailyFetch? garminDaily;

  /// Held while a meal's editor is open (design R6a); null in tests.
  final MealInUseRegistry? mealInUse;

  /// The restaurant assist (design R7b): the cards' 'updated' dot and the
  /// editor's source card. Null (tests) shows neither.
  final RestaurantAssistControls? restaurantAssist;

  /// The assist's mode and consent, for the editor's lookup; and whether an
  /// AI service is set up, for [onSetUpAi].
  final SettingsStore? settings;

  /// Opens the page that sets up an AI service (ui/ai_setup.dart): the
  /// button Today shows when it has no meal and none is set up. Null shows
  /// no button, and the usual hint.
  final FutureOr<void> Function()? onSetUpAi;

  /// Usual foods: a chip on a photo meal of today offering the numbers
  /// the user set for a food before (Use / Review), and the editor's card.
  /// Null (tests) shows neither.
  final UsualFoods? usual;

  /// Quick check: the meals the user is done with today, and what opens it
  /// on a meal as stored, completing once it has closed. Its chip stands on
  /// the one photo meal of today with the most at stake. Null (tests) shows
  /// none.
  final MealChecksDone? mealChecksDone;
  final Future<void> Function(BuildContext context, MealSnapshot stored)?
      onMealCheck;

  /// Corrects a meal from a note typed in its editor (Edit meal's "Correct
  /// with a note"); null shows no note.
  final MealNoteCorrector? noteCorrector;

  /// The clock that says which day is today; null is the device's (tests
  /// inject one to cross midnight).
  final DateTime Function()? now;

  /// What the automatic photo scan is doing now (Watch Camera Roll): the
  /// row under the totals that says photos are still being checked, or
  /// could not be (widgets/photo_scan_row.dart). Null (the Google Play
  /// build, tests) shows none.
  final PhotoScanStatus? scanStatus;

  /// How far an iCloud restore is: the row that says so while it runs
  /// (widgets/restoring_row.dart). Null (Android, tests) shows none.
  final ValueListenable<RestoreProgress?>? restoring;

  /// That row's Retry: starts the catch-up again and completes when it is
  /// over. Null shows no Retry.
  final Future<void> Function()? onRetryScan;

  /// That row's way to AI Provider, while a pause that is ended there holds
  /// the scan, and that of a described meal it has to be put right for
  /// (completes when the user is back); and its way to full photo access,
  /// while the app cannot see every photo. Null shows no button.
  final FutureOr<void> Function()? onOpenAiProvider;

  /// Opens the dietary profile, where one that is too long for the service
  /// is shortened.
  final VoidCallback? onOpenDietaryProfile;
  final Future<void> Function()? onFixPhotoAccess;

  /// That row's Photo Coverage button, for photos no scan sends by itself.
  /// Null shows no button.
  final VoidCallback? onShowUncheckedPhotos;

  /// Edit meal's near-copies (similar_photos.dart); null shows none.
  final SimilarPhotos? similarPhotos;

  /// The meals described in words that are no meals yet, each with a row
  /// under the totals (widgets/described_meals_rows.dart). Null (tests)
  /// shows none.
  final DescribedMeals? described;

  /// Turns Watch Camera Roll on as its switch in Settings does, with what
  /// that asks first. The button under the hint of the first days; null
  /// (tests) shows none.
  final VoidCallback? onTurnOnWatch;

  /// Goes to a meal of another day, from the row of one described for it.
  final void Function(int mealId)? onShowMeal;

  /// The photos picked in Recent photos: a row under the totals while they
  /// are analyzed (widgets/picked_photos_row.dart), whose tap is
  /// [onShowPicked]. Null (tests) shows none.
  final PickedPhotoQueue? picked;
  final VoidCallback? onShowPicked;
  const TodayScreen(
      {super.key,
      required this.dao,
      this.thumbs,
      this.garminDaily,
      this.mealInUse,
      this.restaurantAssist,
      this.settings,
      this.onSetUpAi,
      this.noteCorrector,
      this.usual,
      this.mealChecksDone,
      this.onMealCheck,
      this.now,
      this.scanStatus,
      this.restoring,
      this.onRetryScan,
      this.onOpenAiProvider,
      this.onOpenDietaryProfile,
      this.onFixPhotoAccess,
      this.onShowUncheckedPhotos,
      this.similarPhotos,
      this.described,
      this.onShowMeal,
      this.onTurnOnWatch,
      this.picked,
      this.onShowPicked});

  @override
  State<TodayScreen> createState() => TodayScreenState();
}

class TodayScreenState extends State<TodayScreen>
    with RevealsCards<TodayScreen> {
  bool _loading = true;
  String? _error;
  List<Meal> _todayMeals = const [];
  Map<String, num> _priorDayTotals = const {};
  GarminDaily? _garmin;

  /// Those of the day on screen that were logged in Fix a meal.
  List<LoggedActivity> _activities = const [];

  /// The day [_garmin] was fetched for.
  String? _garminDay;

  /// The day the list, its totals and the typical-day window were read for
  /// (null until the first read): what Share day draws, so what it names.
  String? _loadedDay;

  /// The reload a second past the next local midnight ([_armDayRoll]).
  Timer? _dayRoll;

  /// Meals an automatic restaurant lookup changed that were not opened
  /// since (design R7b).
  Set<int> _assistUnseen = const {};

  /// Today's usual-numbers offers by meal id (usual foods §3.4; never
  /// stored), the reply that may still replace them, and the meals whose
  /// Use is being written.
  Map<int, UsualOffer> _usualOffers = const {};
  int _usualGen = 0;
  final Set<int> _usualUsing = {};

  /// The meals the last such reply was about: it had an offer for them or
  /// had none.
  Set<int> _usualAnswered = const {};

  /// The meal Quick check's chip is for and what it asks, as of the last
  /// read of the list; and whether a tap on it is opening the sheet, or has.
  ({int mealId, MealCheckRow row, double grams})? _check;
  bool _checking = false;

  /// The last [reload] started, and its run. Reloads overlap (a save's
  /// meals-changed signal, the return to the app, Retry, Use usual): one
  /// that finishes after a newer one started shows nothing, or it put back
  /// the list from before it, and a meal just logged left Today until the
  /// next reload (h1213 r3life-3). Its caller waits for the newer one:
  /// [reveal] reads the list it leaves.
  int _reloadGen = 0;
  Future<void>? _lastReload;

  /// For the shell, which has the other tabs wait for the first one.
  Future<void>? get lastReload => _lastReload;

  @override
  void initState() {
    super.initState();
    widget.described?.looks.addListener(_showTop);
    reload();
  }

  @override
  void dispose() {
    widget.described?.looks.removeListener(_showTop);
    _dayRoll?.cancel();
    super.dispose();
  }

  /// To the rows of the described meals, at the top. One is put in line on
  /// a page over this one, which is there already once that has closed.
  void _showTop() => scrollToTop(revealAnchor);

  /// The meal of a described one's row, once it is logged.
  void _showDescribed(DescribedMeal entry) {
    final id = entry.meals.first.id;
    if (entry.day == isoDate(_now())) {
      unawaited(reveal(id));
    } else {
      widget.onShowMeal?.call(id);
    }
  }

  /// The sliver over the meals: always built while the list is, so [reveal]
  /// finds the scroll view however far it is scrolled.
  final GlobalKey _listKey = GlobalKey(debugLabel: 'todayList');

  @override
  BuildContext? get revealAnchor => _listKey.currentContext;

  /// The app shell's + Log button floats over the end of the list, as tall
  /// as its label needs at the user's text size.
  @override
  double get coveredBelow =>
      kFloatingActionButtonMargin + AppSpace.fabHeightOf(context);

  /// Shows the meal [mealId] (the shared photo's View, a tap on a Logged
  /// meals card: ui/meal_reveal.dart): the list re-read, the meal's card
  /// brought on screen and briefly ringed. Nothing more when it is not on
  /// today's list.
  Future<void> reveal(int mealId) async {
    await reload();
    if (!mounted || _error != null) return;
    await revealCard(mealId, [
      for (final m in _todayMeals)
        if (isFoodMeal(m)) m.id,
    ]);
  }

  DateTime _now() => (widget.now ?? DateTime.now)();

  /// Fire-and-forget: a cosmetic line must never delay the meal list. The
  /// date guard drops a reply that arrives after midnight rolled the day,
  /// and one to an earlier reload than the last is dropped too: a request
  /// cut off when the app was left can fail after the next one answered.
  /// The reply is kept with its day ([_burnOfDay]): one for the new day
  /// can land before the list it belongs to.
  void _refreshGarmin(String today) {
    final fetch = widget.garminDaily;
    if (fetch == null) return;
    final gen = _reloadGen;
    fetch(today).then((daily) {
      if (!mounted || gen != _reloadGen || isoDate(_now()) != today) return;
      setState(() {
        _garmin = daily;
        _garminDay = today;
      });
    }, onError: (Object _) {});
  }

  /// The burn of the day on screen; none while the last reply is another
  /// day's (h1213 r3time3-1: a reload for the new day whose fetch failed
  /// drew the day before's burn under the new day's meals, and Share day
  /// put it in the image).
  GarminDaily? get _burnOfDay => _garminDay == _loadedDay ? _garmin : null;

  /// Today read its day only when it reloaded (a return to the app, a tab
  /// tap, a saved meal), so left open across midnight it kept the day
  /// before: its meals, totals and typical day, and Share day sent them
  /// under the new date (h1213 r3time3-1). Every reload arms one more, a
  /// second past the next LOCAL midnight: a calendar step, as a DST day is
  /// 23 or 25 hours long. Never sooner than a second, so a clock that
  /// stands still (a test's) cannot spin.
  ///
  /// Only while the app is in front (or its state is not known yet): on
  /// Android the timer also runs in the background, where the reload
  /// asked the user's own server for the new day's burn for nothing. The
  /// shell reloads Today at every return to the app (app.dart
  /// _reloadOnReturn), which arms the roll again.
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

  Future<void> _reloadIfHere() async {
    if (mounted) await reload();
  }

  Future<void> reload() => _lastReload = _reload(++_reloadGen);

  Future<void> _reload(int gen) async {
    final now = _now();
    final today = isoDate(now);
    _armDayRoll(now);
    _refreshGarmin(today);
    try {
      final todayMeals =
          byMealClock(await widget.dao.mealsBetween(today, today));
      final unseen = await _readUnseen();
      final activities = await loggedActivities(widget.dao, today);
      // Typical-day window: prior 7 local days EXCLUDING today (spec §5.1).
      final prior = await widget.dao.mealsBetween(
        // Calendar days, matching summaryForDay — a 24 h step goes wrong
        // across a DST change.
        isoDate(DateTime(now.year, now.month, now.day - 7)),
        isoDate(DateTime(now.year, now.month, now.day - 1)),
      );
      if (!mounted) return;
      if (gen != _reloadGen) {
        // A newer reload started while this one read: it shows the list.
        await _lastReload;
        return;
      }
      keepCardKeys(todayMeals.map((m) => m.id));
      setState(() {
        _todayMeals = todayMeals;
        _activities = activities;
        _loadedDay = today;
        _assistUnseen = unseen;
        _priorDayTotals = dailyCalorieTotals(prior);
        _loading = false;
        _error = null;
        // Until the fresh reply: no chip on a meal that is gone or became
        // the user's (corrected) since the offers were worked out.
        _usualOffers = {
          for (final m in todayMeals)
            if (!m.corrected && _usualOffers[m.id] != null)
              m.id: _usualOffers[m.id]!,
        };
        _check = _checkFor(todayMeals, today, now);
      });
      _refreshUsual(todayMeals, today);
    } catch (e) {
      if (!mounted) return;
      if (gen != _reloadGen) {
        await _lastReload;
        return;
      }
      setState(() {
        _loading = false;
        _error = 'Could not load today\'s meals: $e';
      });
    }
  }

  /// Fire-and-forget, like the Garmin line: the list never waits for the
  /// offers, a reply older than the last reload or from before midnight is
  /// dropped, and a failure shows no chip.
  void _refreshUsual(List<Meal> meals, String today) {
    final usual = widget.usual;
    if (usual == null) return;
    final gen = ++_usualGen;
    void show(Map<int, UsualOffer> offers) => setState(() {
          _usualOffers = offers;
          _usualAnswered = {for (final m in meals) m.id};
        });
    Future<Map<int, UsualOffer>>.sync(() => usual.offersFor(meals)).then((o) {
      if (!mounted || gen != _usualGen || isoDate(_now()) != today) {
        return;
      }
      show(o);
    }, onError: (Object _) {
      if (!mounted || gen != _usualGen) return;
      show(const {});
    });
  }

  /// Use on a one-food chip: the user's numbers written through the
  /// compare-and-set (nothing changes without this tap), the meal totals
  /// on the snackbar with Undo. A meal changed since the chip was shown
  /// writes nothing and says so. Past midnight the meal is no longer
  /// today's and is offered nothing: the chip goes with the reload, and
  /// nothing is said (the meal did not change).
  Future<void> _useUsual(Meal meal, UsualOffer offer) async {
    final usual = widget.usual;
    if (usual == null) return;
    if (meal.date != isoDate(_now())) {
      setState(() => _usualOffers = {..._usualOffers}..remove(meal.id));
      await reload();
      return;
    }
    // A second tap that lands after the write but before the frame that
    // removes the chip still carries the used offer: it is not this
    // meal's offer any more, so it does nothing (it used to say "This
    // meal was just updated" over the "Used your usual numbers" line).
    if (!identical(_usualOffers[meal.id], offer)) return;
    if (!_usualUsing.add(meal.id)) return;
    setState(() {});
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    UsualAcceptResult? result;
    try {
      result = await usual.accept(meal.id, shown: offer);
    } catch (_) {
      result = null;
    } finally {
      _usualUsing.remove(meal.id);
    }
    switch (result?.status) {
      case UsualAcceptStatus.written:
        if (mounted) {
          setState(() => _usualOffers = {..._usualOffers}..remove(meal.id));
        }
        showUsualUsedSnack(messenger, l, usual, result!, onUndone: () {
          if (mounted) reload();
        });
      case UsualAcceptStatus.busy:
        break;
      case UsualAcceptStatus.conflict:
      case UsualAcceptStatus.gone:
      case null:
        showUsualSnack(
            messenger,
            SnackBar(
                key: const Key('usualConflict'),
                content: Text(l.editorSaveConflict)));
    }
    if (mounted) await reload();
  }

  /// The usual-numbers chip for [meal], or null.
  Widget? _usualChip(Meal meal) {
    final offer = _usualOffers[meal.id];
    if (offer == null || widget.usual == null) return null;
    return UsualChip(
      offer: offer,
      busy: _usualUsing.contains(meal.id),
      onUse: () => _useUsual(meal, offer),
      onReview: () => _editMeal(meal),
    );
  }

  /// The question for Quick check's chip, worked out from the list just
  /// read; null for none, or without what the chip needs.
  ({int mealId, MealCheckRow row, double grams})? _checkFor(
      List<Meal> meals, String today, DateTime now) {
    final done = widget.mealChecksDone;
    if (done == null || widget.onMealCheck == null) return null;
    return mealCheckForToday(meals, done: done.on(today), now: now);
  }

  /// Quick check's chip for [meal], or null. Not before the usual numbers
  /// have answered about the meal: their chip has the place first, and would
  /// take it from under a finger.
  Widget? _checkChip(Meal meal) {
    final check = _check;
    if (check == null ||
        check.mealId != meal.id ||
        (widget.usual != null && !_usualAnswered.contains(meal.id))) {
      return null;
    }
    return MealCheckChip(
      row: check.row,
      grams: check.grams,
      onTap: () => _checkMeal(meal),
    );
  }

  /// Quick check on [meal] as it is stored now. However it closes, the chip
  /// has asked about that meal: after an answer the meal is the user's
  /// (corrected), and without one the user is done with it for the day.
  Future<void> _checkMeal(Meal meal) async {
    final open = widget.onMealCheck, done = widget.mealChecksDone;
    if (open == null || done == null || _checking) return;
    _checking = true;
    try {
      final stored = await widget.dao.mealSnapshot(meal.id);
      if (!mounted) return;
      if (stored != null) {
        await open(context, stored);
        unawaited(done.add(meal.date, meal.id));
      }
    } catch (e) {
      // The list read next says so when the log cannot be read.
      debugPrint('Quick check: not opened (${e.runtimeType})');
    } finally {
      _checking = false;
    }
    if (mounted) await reload();
  }

  /// Retry on the photo scan's row: the catch-up again, then the list as
  /// it stands (a photo another run of the app logged meanwhile is found
  /// already logged, and saves nothing here to reload for).
  Future<void> _retryScan() async {
    final retry = widget.onRetryScan;
    if (retry == null) return;
    await retry();
    if (mounted) await reload();
  }

  /// Use lighter model on the row of a described meal: the photos that the
  /// same limit holds go on too.
  Future<void> _useLighterForDescribed(String model) async {
    final settings = widget.settings;
    if (settings == null) return;
    final scan = widget.scanStatus;
    final held = scan != null &&
        !scan.canRetry &&
        (scan.paused || scan.waitingCount > 0);
    await useLighterModel(context, settings, model);
    if (held && scan.canRetry) unawaited(_retryScan());
  }

  /// The 'updated' dots; none when the assist cannot say (never fails
  /// the list).
  Future<Set<int>> _readUnseen() async {
    final read = widget.restaurantAssist?.unseen;
    if (read == null) return const {};
    try {
      return await read();
    } catch (_) {
      return const {};
    }
  }

  /// Tap-through to the editor: correcting a number by hand is often faster
  /// than typing a sentence. Opening it costs no model call; only its
  /// note's Correct with AI sends anything. A tap on the line of one food
  /// opens it at that food ([food]: its place in the meal).
  Future<void> _editMeal(Meal meal, {int? food}) async {
    // Opened: its dot goes now (the editor tells the assist too).
    if (_assistUnseen.contains(meal.id)) {
      setState(() => _assistUnseen = {..._assistUnseen}..remove(meal.id));
    }
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MealEditorScreen(
          dao: widget.dao,
          meal: meal,
          inUse: widget.mealInUse,
          assist: widget.restaurantAssist,
          settings: widget.settings,
          noteCorrector: widget.noteCorrector,
          usual: widget.usual,
          mealsChanged: mealsChangedSignal,
          similarPhotos: widget.similarPhotos,
          thumbs: widget.thumbs,
          openItem: food,
          // A line is a small thing to hit: the keyboard waits for a tap on
          // the field itself.
          focusOpenItem: false,
          now: widget.now),
    ));
    widget.thumbs?.evict(meal.id); // deleted/re-dated: cache must not lie
    // An edit or delete changes the summary the iOS OS card carries; the
    // shell's listener re-arms it (and refreshes History).
    final gen = _reloadGen;
    signalMealsChanged();
    // In the app the signal has the shell read this list again: not twice.
    if (mounted) await (gen == _reloadGen ? reload() : _lastReload);
    if (!mounted) return;
    await tellIfMoved(context, widget.dao, meal,
        now: _now(), onShowMeal: widget.onShowMeal);
  }

  @override
  Widget build(BuildContext context) {
    // Today is purely the day's list: the + 记录 button is the shell
    // Scaffold's floatingActionButton (HomeShell, Today tab only), so
    // Material lifts it above snackbars instead of hiding it under them.
    return _body(context);
  }

  /// iOS-style collapsing large title above whatever [child] slivers show.
  /// Once it has collapsed it also says [eaten], the kcal of the day so far:
  /// the ring that shows them is off the screen by then.
  Widget _withTitle(BuildContext context, List<Widget> slivers,
      {bool scrollable = true, num? eaten}) {
    return CustomScrollView(
      physics: scrollable
          ? const AlwaysScrollableScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      slivers: [
        appLargeTitleBar(
          context,
          title: context.l10n.tabToday,
          collapsedNote: eaten == null
              ? null
              : context.l10n.kcalAmount(formatKcal(eaten.round())),
          actions: [
            // Report-to-my-coach (user request 2026-08-02): the whole day
            // as ONE tall image, straight into the share sheet.
            if (_todayMeals.where(isFoodMeal).isNotEmpty)
              shareDayButton(
                  sharing: _sharing,
                  tooltip: context.l10n.shareDayTooltip,
                  onShare: _shareDay),
          ],
        ),
        ...slivers,
      ],
    );
  }

  bool _sharing = false;

  /// Today as a picture (ui/share_day.dart).
  Future<void> _shareDay() async {
    setState(() => _sharing = true);
    await shareDay(context,
        dao: widget.dao,
        // The day the list was read for, which is what the image draws: just
        // past midnight, before the roll's reload, still the day before. Its
        // name, subject and printed date said the new day (r3time3-1).
        day: _loadedDay ?? isoDate(_now()),
        foodMeals: _todayMeals.where(isFoodMeal).toList(),
        failed: context.l10n.shareDayFailed,
        // Read with the list, before the first await: the roll's reload can
        // land while the photos are read, and the image then had the new
        // day's typical day (a window holding the day drawn) and burn.
        typicalKcal: typicalDayToShow(_priorDayTotals),
        burnKcal: _burnOfDay?.activeCalories ?? 0);
    if (mounted) setState(() => _sharing = false);
  }

  Widget _body(BuildContext context) {
    if (_loading) {
      return _withTitle(context,
          [const SliverFillRemaining(child: LoadingState())],
          scrollable: false);
    }
    if (_error != null) {
      return _errorBody(context);
    }
    return _loadedBody(context);
  }

  /// The raw failure as last logged, so a rebuild does not log it again.
  String? _loggedError;

  Widget _errorBody(BuildContext context) {
    // The user reads one translated sentence; the exception text (English,
    // technical) is for the debug log only (L4).
    final raw = _error!;
    if (raw != _loggedError) {
      _loggedError = raw;
      debugPrint(raw);
    }
    return _withTitle(context, [
      // InlineError's own 16-pt padding lines it up with the title.
      SliverToBoxAdapter(
        child: InlineError(
          key: const Key('todayLoadError'),
          message: context.l10n.todayLoadFailed,
          onRetry: reload,
          retryKey: const Key('todayRetry'),
        ),
      ),
    ]);
  }

  /// No meal today, none on the 7 days before it, no activity and no burn:
  /// the first days, or a return after a break. The totals could only say
  /// zero then, over the one thing there is to do.
  bool get _nothingToTotal =>
      !_todayMeals.any(isFoodMeal) &&
      _priorDayTotals.isEmpty &&
      _activities.isEmpty &&
      _burnOfDay == null;

  Widget _loadedBody(BuildContext context) {
    final foodMeals = _todayMeals.where(isFoodMeal).toList();
    return RefreshIndicator(
      onRefresh: reload,
      child: _withTitle(context,
          eaten: foodMeals.isEmpty ? null : todayTotals(foodMeals).cal, [
        ListHead(key: _listKey, children: [
          // One child either way: the rows under it keep their state when
          // the totals come with the first meal.
          _nothingToTotal
              ? const SizedBox(width: double.infinity)
              : _totalsHeader(context, foodMeals),
          LoggedActivityRows(
              dao: widget.dao,
              activities: _activities,
              settings: widget.settings,
              onDeleted: _reloadIfHere),
          // Under the totals, so they never move when it comes and goes.
          if (widget.scanStatus case final status?)
            PhotoScanRow(
                status: status,
                onRetry: widget.onRetryScan == null ? null : _retryScan,
                onShowUnchecked: widget.onShowUncheckedPhotos,
                pausedText: switch (widget.settings) {
                  null => null,
                  final settings => (l) => autoScanPausedShort(l, settings),
                },
                lighterModel: switch (widget.settings) {
                  null => null,
                  final settings => () => lighterModelFor(settings),
                },
                onUseLighter: switch (widget.settings) {
                  null => null,
                  final settings => (model) async {
                      await useLighterModel(context, settings, model);
                      widget.described?.retryHeld();
                    },
                },
                pausedFix: switch (widget.settings) {
                  null => null,
                  final settings => () {
                      final fix = autoScanPausedFix(settings);
                      return (
                        fix,
                        switch (fix) {
                          AutoScanFix.none => null,
                          AutoScanFix.provider => widget.onOpenAiProvider,
                          AutoScanFix.dietaryProfile =>
                            widget.onOpenDietaryProfile,
                        }
                      );
                    },
                },
                onFixAccess: widget.onFixPhotoAccess),
          if (widget.restoring case final restoring?)
            RestoringRow(progress: restoring),
          if (widget.described case final line?)
            DescribedMealsRows(
                line: line,
                onShow: _showDescribed,
                onUseLighter: _useLighterForDescribed,
                onOpenAiProvider: widget.onOpenAiProvider,
                now: widget.now),
          if (widget.picked case final line?)
            PickedPhotosRow(
                line: line,
                onShow: widget.onShowPicked,
                onFix: widget.onSetUpAi == null ||
                        widget.onOpenAiProvider == null
                    ? null
                    : (fix) async => await (fix == AiFix.provider
                        ? widget.onOpenAiProvider!()
                        : widget.onSetUpAi!())),
        ]),
        // Room under the last meal for the shell's + 记录 button.
        SliverPadding(
          padding: const EdgeInsets.only(bottom: AppSpace.fabClearance),
          sliver: SliverList.list(children: [
          if (foodMeals.isEmpty)
            _empty(context)
          else
            for (final meal in foodMeals)
              // Under its reveal key (RevealsCards): the card's identity
              // in the list, and how a reveal finds it.
              RevealHighlight(
                key: cardKey(meal.id),
                trigger: revealTrigger(meal.id),
                announcement: revealAnnounces(meal.id)
                    ? mealRevealLine(context.l10n, meal)
                    : null,
                inset: MealCard.margin,
                child: SwipeToDeleteMeal(
                  dao: widget.dao,
                  meal: meal,
                  margin: MealCard.margin,
                  thumbs: widget.thumbs,
                  inUse: widget.mealInUse,
                  onDeleted: _reloadIfHere,
                  builder: (actions) => MealCard(
                    key: ValueKey('meal${meal.id}'),
                    actions: actions,
                    meal: meal,
                    onTap: () => _editMeal(meal),
                    onFoodTap: (food) => _editMeal(meal, food: food),
                    thumb: widget.thumbs?.thumbFor(meal),
                    assistUnseen: _assistUnseen.contains(meal.id),
                    usualChip: _usualChip(meal),
                    checkChip: _checkChip(meal),
                  ),
                ),
              ),
          ]),
        ),
      ]),
    );
  }

  /// No meal yet. Empty copy per spec §5.1; the hint below is app-only (§9)
  /// — the bare sentence was a dead-ish end for a user who just finished
  /// setup.
  ///
  /// With no AI service set up, the photo and the description the usual hint
  /// offers lead nowhere: this one says so, with the way to set one up. The
  /// usual one advises turning on Watch Camera Roll only while that is off,
  /// with the button for it, and only while there are no meals of the last
  /// days ([_nothingToTotal]): not every morning again.
  /// It follows the settings, so it is right from the moment the user is
  /// back.
  Widget _empty(BuildContext context) {
    final first = _nothingToTotal;
    EmptyState hint({bool noAi = false, bool watching = false}) {
      final l = context.l10n;
      return EmptyState(
        key: const Key('todayEmpty'),
        icon: first && noAi
            ? Icons.auto_awesome_rounded
            : Icons.restaurant_rounded,
        title: first && noAi ? l.settingsWelcomeTitle : l.todayEmptyTitle,
        message: noAi
            ? l.todayEmptyHintNoAi
            // The Play build has no Watch Camera Roll to point to
            // (core/app_channel.dart).
            : !photoLibraryInBuild
                ? l.todayEmptyHintPlay
                : !first
                    ? l.todayEmptyHintWatching
                    : watching
                        ? l.todayEmptyHintWatchOn
                        : l.todayEmptyHint,
        actionLabel: noAi
            ? l.setUpAi
            : photoLibraryInBuild && !watching && first
                ? l.todayTurnOnWatch
                : null,
        onAction: noAi ? widget.onSetUpAi : widget.onTurnOnWatch,
        mainAction: noAi,
      );
    }

    final settings = widget.settings, line = widget.described;
    final picked = widget.picked;
    return ListenableBuilder(
      listenable: Listenable.merge([settings?.changes, line, picked]),
      builder: (_, _) {
        // A meal is on its way, or waits for a Retry, with a row of its own.
        if (line != null && line.hasOn(isoDate(_now())) ||
            picked != null &&
                (picked.checking ||
                    picked.checkingOutside ||
                    picked.waitsOnToday)) {
          return const SizedBox.shrink();
        }
        if (settings == null) return hint();
        return hint(
            noAi: widget.onSetUpAi != null && !aiSetUp(settings),
            watching: settings.watcherEnabled);
      },
    );
  }

  /// The day's totals: the calories in the ring, and beside it protein,
  /// carbs and fat by name, at a size to read. The eaten total stands once,
  /// in the ring: a row that said it again beside it was the result of a sum
  /// whose "remaining" went on 2026-08-06 (this screen reports intake, it
  /// does not run a countdown). What the ring compares the day with is one
  /// small line under both, and so is what it needs before it can.
  Widget _totalsHeader(BuildContext context, List<Meal> foodMeals) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final palette = MacroPalette.of(context);
    final l = context.l10n;
    final totals = todayTotals(foodMeals); // Σ safeNumber, spec §5.1
    final typical = typicalDayToShow(_priorDayTotals);
    final garmin = _burnOfDay;
    final burn = garmin?.activeCalories ?? 0;
    final footnote = theme.textTheme.bodySmall
        ?.copyWith(color: colors.secondaryLabel);
    final rows = [
      for (final (label, grams, dot) in [
        (l.macroProtein, totals.protein, palette.protein),
        (l.macroCarbs, totals.carbs, palette.carbs),
        (l.macroFat, totals.fat, palette.fat),
      ])
        ArithmeticRow(
            label: label,
            value: '${formatGrams(grams)} g',
            dot: dot,
            emphasized: true),
    ];
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(l.mealsToday(totals.meals),
            key: const Key('todayMealCount'),
            style: theme.textTheme.titleMedium?.copyWith(color: colors.label)),
        const SizedBox(height: AppSpace.s8),
        ...rows,
      ],
    );
    final ring = CalorieRing(
        eatenKcal: totals.cal, typicalKcal: typical, burnKcal: burn);
    // At accessibility sizes the rows beside the ring got a third of the
    // card and broke a number per line (zh stress shot 18): the ring centres
    // on top and the rows take the full width under it. The same wherever a
    // row cannot keep its label and number on one line beside the ring:
    // on a 320-pt phone (Display Zoom) the rows got 96 pt and every label
    // read 'Ty…' / '日…' at the standard sizes (hunt 2026-12-12).
    final hero = LayoutBuilder(builder: (context, constraints) {
      final beside = constraints.maxWidth - ring.size - AppSpace.s16;
      return isLargeText(context) ||
              rows.any((row) => row.oneLineWidth(context) > beside)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: ring),
                const SizedBox(height: AppSpace.s16),
                summary,
              ],
            )
          : Row(
              children: [
                ring,
                const SizedBox(width: AppSpace.s16),
                Expanded(child: summary),
              ],
            );
    });
    return GroupedCard(
      key: const Key('todayHero'),
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          hero,
          const SizedBox(height: AppSpace.s12),
          unitText(
            l,
            typical == null
                ? l.todayTypicalLater
                : l.todayTypicalLine(formatKcal(typical)),
            key: const Key('todayTypicalLine'),
            style: footnote,
          ),
          if (garmin != null) ...[
            const SizedBox(height: AppSpace.s4),
            if (garmin.signInRefused)
              Text(
                l.garminSignInLine,
                key: const Key('garminSignInLine'),
                style: footnote,
              )
            else if (garmin.activeCalories <= 0)
              Text(
                l.garminIdleLine,
                key: const Key('garminIdleLine'),
                style: footnote,
              )
            else
              unitText(
                l,
                _garminLine(context, totals.cal, garmin.activeCalories),
                key: const Key('garminBurnLine'),
                style: footnote,
              ),
          ],
          // The mainland edition says it once for the day, not per meal.
          if (mainlandEdition && foodMeals.any(hasAiNumbers)) ...[
            const SizedBox(height: AppSpace.s4),
            Text(
              l.aiNumbersMainland,
              key: const Key('aiNumbersLine'),
              style: footnote,
            ),
          ],
        ],
      ),
    );
  }

  /// The Garmin footnote. "net ~N kcal" is intake minus active burn — an
  /// INTAKE figure, so it is only stated while it still is one. On a light
  /// or empty day the burn exceeds what was eaten and the subtraction goes
  /// negative ("净摄入 ~-897 千卡", testing loop 2026-10-07): that is not a
  /// net intake, it is a countdown in disguise, and this screen reports
  /// intake, not a countdown (owner decision 2026-08-06). The line then
  /// states the burn alone — the eaten figure is already the hero above.
  /// Both terms are rounded first so the net reconciles
  /// with the rows as printed; a net of exactly 0 is dropped with the
  /// negatives (no "~0 kcal" noise, same rule as the idle line).
  String _garminLine(BuildContext context, num eaten, double burn) {
    final net = eaten.round() - burn.round();
    return net > 0
        ? context.l10n.garminBurnLine(formatKcal(burn), formatKcal(net))
        : context.l10n.garminBurnOnlyLine(formatKcal(burn));
  }
}

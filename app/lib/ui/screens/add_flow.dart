/// Add flow (FAB): pick recent photos (grid → a line of photos checked one
/// after another → meal cards, spec §2.3/§3/§6 pipeline with
/// deliberate=true), or DESCRIBE a meal
/// in free text (into the line of ui/described_meals.dart, which estimates
/// and logs it while the user goes on), enter numbers manually, or
/// FIX/delete a logged meal
/// (FixMealScreen → handleText, spec §4). Since 2026-07-31 this sheet is
/// the ONE owner of every meal action — the Today chat bar is gone. The +
/// of a day in History opens it for that day, with the ways in that log on
/// a day.
library;

import 'dart:async' show unawaited;
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../core/app_channel.dart' show photoLibraryInBuild;
import '../../core/coerce.dart'
    show addCalendarDays, formatClock, isoDate, otherDay, safeNumber;
import '../../core/contracts.dart';
import '../../core/meal_when.dart';
import '../../core/photo_marks.dart';
import '../../core/shared_generated.dart' show SharedConstants;
import '../../core/leftover_logic.dart' show revertedLeftover;
import '../../core/outcome_kind.dart';
import '../../services/analyzer/platform_decode.dart';
import '../../services/app_shortcuts.dart' show AppShortcut;
import '../../services/describe_draft.dart';
import '../../services/photo/filename_dates.dart' show datedForPage;
import '../../services/photo/system_photo_picker.dart';
import '../../services/report/notification_permission.dart'
    show holdNotificationAsk;
import '../ai_consent.dart';
import '../ai_setup.dart';
import '../app_formats.dart';
import '../described_meals.dart';
import '../outcome_text.dart';
import '../overflow_scroll_physics.dart';
import '../own_route.dart';
import '../photo_pipeline.dart';
import '../picked_photo_queue.dart';
import '../l10n.dart';
import '../lighter_model.dart';
import '../unit_text.dart';
import '../large_text.dart';
import '../meal_reveal.dart' show MealReveal, revealForMeal;
import '../refresh_signal.dart';
import '../theme/app_dialog.dart';
import '../theme/tokens.dart';
import '../widgets/discard_guard.dart';
import '../widgets/grouped.dart';
import '../widgets/headings.dart';
import '../widgets/just_taken_photos.dart';
import '../widgets/meal_day_choice.dart';
import '../widgets/meal_result_sheet.dart';
import '../widgets/message_bar.dart';
import '../widgets/photo_access.dart';
import '../widgets/photo_days.dart';
import '../widgets/photo_mark.dart';
import '../widgets/picked_photo_view.dart';
import '../widgets/picked_photos_bar.dart';
import '../widgets/reply_note.dart';
import '../widgets/states.dart';
import '../widgets/usual_now_rows.dart';
import 'day_detail_screen.dart' show dayTitle;
import 'fix_meal_screen.dart';
import 'leftover_flow.dart';
import 'meal_editor_screen.dart';
import 'usual_foods_screen.dart';
import '../services.dart';

/// Entry point wired to the FAB. [onChanged] refreshes the Today screen.
/// The app ends on the meal that was logged, or whose leftovers were
/// deducted: its card on screen, ringed ([_showLogged]).
///
/// [day] ('YYYY-MM-DD') is the day of the page whose + was tapped; null is
/// Today's own button. For another day than today the title names it, what
/// is logged goes on it (a photo keeps the day it was taken, so a day to
/// come has no photo row), and Leftovers and Fix are left out: they act on
/// the recent meals, whatever the day. [now] is the clock that says which
/// day is today; null is the device's (tests inject).
///
/// [shortcut] is one of the app icon's (services/app_shortcuts.dart), which
/// names its row: that row's page opens at once, with no sheet before it.
///
/// Returns the ids of the meals logged from here, or cut by leftovers, in
/// order: the page of [day] rings the last one it has. Without a photo's
/// meal of another day, which the app goes to by itself, and without a
/// described one: that is logged later, wherever the user is by then, and
/// its row says so (widgets/described_meals_rows.dart).
Future<List<int>> openAddFlow(BuildContext context, UiServices services,
    {String? day,
    DateTime Function()? now,
    AppShortcut? shortcut,
    Future<void> Function()? onChanged}) async {
  final at = (now ?? DateTime.now)();
  final other = otherDay(day, at);
  // The photo just taken that was tapped on the sheet, and the pictures of
  // those it shows.
  RecentAsset? justTaken;
  final thumbs = <String, Future<Uint8List?>>{};
  // The meals logged from here, in order; a photo that was analyzed goes to
  // its meal by itself (AddPhotoScreen).
  final logged = <int>[];
  // Native-ized in loop cycle 2 (interaction lens #1): drag handle, a
  // title, and the same grouped-row language as Settings — the sheet is
  // the app's single logging entry point and looked stock-Material.
  // Run 7: the shared grouped sheet (title2 heading, #1C1C1E sheet with
  // #2C2C2E cells in dark mode, where the hand-passed page colour put
  // #1C1C1E cells on black) and badge roles that say what each row is:
  // the brand for photos, grey for the plain ways in, indigo for Leftovers
  // and Fix — fixing a meal is not a fault, so not red.
  final choice = shortcut?.name ?? await showGroupedSheet<String>(
    context,
    routeSettings: const RouteSettings(arguments: logSheet),
    title: context.l10n.addSheetTitle,
    // On a line of its own: a phone is too narrow for both on one.
    subtitle: other == null ? null : dayTitle(context, other, at),
    // Scrolls inside the sheet since the 5th tile (leftovers, 2026-08-05):
    // on a short viewport the fixed Column overflowed instead of scrolling.
    builder: (ctx) => UsualNowRows(
      // They log now, so not in the sheet of another day.
      usual: other == null ? services.usualFoods : null,
      photos: other != null || services.fullPhotoAccess == null
          ? null
          : SheetPhotos(
              read: () => justTakenPhotos(services, (now ?? DateTime.now)()),
              thumbnail: (id) => thumbs.putIfAbsent(
                  id, () => services.picker.thumbnail(id)),
              now: at,
              onTap: (photo) {
                justTaken = photo;
                Navigator.of(ctx).pop('photos');
              },
            ),
      onLogged: (id) {
        logged.add(id);
        Navigator.of(ctx).pop('logged');
      },
      children: [
        GroupedSection(
          children: [
            if (other == null || other.compareTo(isoDate(at)) < 0)
              GroupedRow(
                key: const Key('addFromPhotos'),
                icon: Icons.photo_library_outlined,
                iconColor: Theme.of(ctx).colorScheme.primary,
                title: ctx.l10n.addFromPhotos,
                onTap: () => Navigator.of(ctx).pop('photos'),
              ),
            GroupedRow(
              key: const Key('addFromText'),
              icon: Icons.edit_note,
              iconColor: Theme.of(ctx).colorScheme.secondary,
              title: ctx.l10n.addDescribe,
              value: _isSmall(ctx) ? null : ctx.l10n.addDescribeNote,
              onTap: () => Navigator.of(ctx).pop('text'),
            ),
            if (services.usualFoods != null) usualFoodsRow(ctx),
            // The zero-dependency path: the other two options need a
            // working AI key and spend a model call — with no key
            // (first run), a quota pause, or offline, the + button was
            // a dead end.
            GroupedRow(
              key: const Key('addManually'),
              icon: Icons.keyboard_alt_outlined,
              iconColor: Theme.of(ctx).colorScheme.secondary,
              title: ctx.l10n.addManual,
              value: ctx.l10n.addManualNote,
              onTap: () => Navigator.of(ctx).pop('manual'),
            ),
          ],
        ),
        // Corrections lived in a chat bar pinned to Today until
        // 2026-07-31 — the user's verdict: one button owns ALL meal
        // actions, adding and fixing alike. These two change a meal that is
        // in the log already, so they stand apart from the ways to log.
        if (other == null)
          GroupedSection(
            // Left out on a small phone, where the photos just taken need
            // the room: the page behind the row has examples too.
            footer: _isSmall(ctx) ? null : ctx.l10n.addFixFooter,
            children: [
              GroupedRow(
                key: const Key('addLeftover'),
                icon: Icons.restaurant_outlined,
                iconColor: Theme.of(ctx).colorScheme.tertiary,
                title: ctx.l10n.addLeftover,
                value: ctx.l10n.addLeftoverNote,
                onTap: () => Navigator.of(ctx).pop('leftover'),
              ),
              GroupedRow(
                key: const Key('addFixMeal'),
                icon: Icons.build_outlined,
                iconColor: Theme.of(ctx).colorScheme.tertiary,
                title: ctx.l10n.addFix,
                onTap: () => Navigator.of(ctx).pop('fix'),
              ),
            ],
          ),
      ],
    ),
  );
  if (!context.mounted) return logged;
  final taken = services.mealReveals?.taken;
  // Completes once the editor opened from here has left the screen.
  Future<void>? editorGone;
  if (choice == 'photos') {
    await _recentPhotos(context, services, logged,
        day: day, onChanged: onChanged, first: justTaken);
  } else if (choice == 'leftover') {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => LeftoverScreen(
            services: services,
            onDeducted: logged.add,
            systemPicker: platformSystemPhotoPicker(),
            onChangedAfterClose: onChanged)));
  } else if (choice == 'text') {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        settings: _marked(AppShortcut.text, day),
        builder: (_) => AddTextScreen(
            line: services.describedMeals ??
                DescribedMeals(
                    executor: services.executor,
                    dao: services.dao,
                    settings: services.settings),
            settings: services.settings,
            draft: services.describeDraft,
            initialDate: day,
            now: now)));
  } else if (choice == 'usual') {
    // Logged again with saved numbers: no model, so no AI consent.
    await Navigator.of(context).push(MaterialPageRoute<void>(
        settings: _marked(AppShortcut.usual, day),
        builder: (_) => UsualFoodsScreen(
            usual: services.usualFoods!,
            onLogged: logged.add,
            day: day,
            now: now)));
  } else if (choice == 'manual') {
    // Without a day: today, inside the editor (MealDraft.blank). The time
    // is now's either way.
    final editor = MaterialPageRoute<void>(
        builder: (_) => MealEditorScreen(
            dao: services.dao,
            onLogged: logged.add,
            initialDate: day,
            now: now));
    editorGone = editor.completed;
    await Navigator.of(context).push(editor);
  } else if (choice == 'fix') {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => FixMealScreen(
            executor: services.executor,
            settings: services.settings,
            services: services,
            inUse: services.mealInUse,
            // A fix sent and left with Back lands after the reload below.
            onChangedAfterClose: onChanged)));
  } else if (choice != 'logged') {
    return logged; // closed; 'logged' is a usual food the sheet logged itself
  }
  await _showLogged(services, logged, editorGone, day, taken);
  await onChanged?.call();
  return logged;
}

/// Recent photos again, from Today's row for the photos picked there
/// (widgets/picked_photos_row.dart): they are on it in their line. It ends
/// as [openAddFlow] does.
Future<void> openRecentPhotos(BuildContext context, UiServices services,
    {Future<void> Function()? onChanged}) async {
  final logged = <int>[];
  final taken = services.mealReveals?.taken;
  await _recentPhotos(context, services, logged, onChanged: onChanged);
  await _showLogged(services, logged, null, null, taken);
  await onChanged?.call();
}

/// Whether the Log sheet is the one of a small phone (320x568), or of an iPhone
/// with Display Zoom (320 wide). Not at large text, which leaves the photos no
/// room anyway.
bool _isSmall(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return (size.height < 600 || size.width < 340) && !isLargeText(context);
}

/// Marks the Log button's sheet: it holds nothing to lose, so a shortcut of the
/// app icon closes it (app.dart).
const String logSheet = 'logSheet';

/// Marks the page as the one its shortcut opens, for the shell to find it
/// open (app.dart). The page of another day is not that one.
RouteSettings _marked(AppShortcut page, String? day) =>
    RouteSettings(arguments: day == null ? page : null);

/// The page of the recent photos, until it is left.
Future<void> _recentPhotos(
    BuildContext context, UiServices services, List<int> logged,
    {String? day,
    Future<void> Function()? onChanged,
    RecentAsset? first}) async {
  // Android: the system Photo Picker (Play's photo policy); null on iOS.
  // A write that lands after Back (the undo of a wrong leftover verdict,
  // the deduction) comes after the caller's reload, so it reloads again.
  final left = Navigator.of(context).push(MaterialPageRoute<void>(
      settings: _marked(AppShortcut.photos, day),
      builder: (_) => AddPhotoScreen(
          services: services,
          onLogged: logged.add,
          systemPicker: platformSystemPhotoPicker(),
          onChangedAfterClose: onChanged,
          first: first,
          day: day)));
  // The meal is saved, and its signal sent, before the result is on
  // screen: Android's notifications question waits for Today, where the
  // caller's reload sends the signal again.
  await holdNotificationAsk(until: left);
}

/// The app goes to the last of [logged] that is still in the log (Undo
/// takes a usual food out again), as it does for a tap on a meal's
/// notification. A card the user tapped meanwhile wins: its request still
/// waits, or the shell has taken it (it had taken [taken] when the way to
/// log was opened) and closed that way for it, as it does with My usual
/// foods left open.
///
/// The day of a meal of another day opens as a page of its own, so that
/// waits for [editorGone]. As the editor closes, its Save button flies back
/// to + Log, which goes away with its tab when the day opens, and Flutter
/// cannot send a button on from a place that is gone.
///
/// Nothing for a meal of [day], the page the sheet was opened from: that
/// page is what is on the screen again, and it rings the meal itself.
Future<void> _showLogged(UiServices services, List<int> logged,
    Future<void>? editorGone, String? day, int? taken) async {
  final reveals = services.mealReveals;
  if (reveals == null) return;
  bool cardTapped() => reveals.waiting != null || reveals.taken != taken;
  if (cardTapped()) return;
  try {
    for (final id in logged.reversed) {
      final meal = (await services.dao.mealSnapshot(id))?.meal;
      if (meal == null) continue;
      if (meal.date == day) return;
      if (meal.date != isoDate(DateTime.now())) await editorGone;
      if (!cardTapped()) reveals.request(MealReveal(id));
      return;
    }
  } catch (e) {
    // The page below says itself that the log cannot be read.
    debugPrint('Log: the new meal could not be read (${e.runtimeType})');
  }
}

/// Recent-photos grid: a tap puts the photo in the line of those being
/// checked (picked_photo_queue.dart), and the grid stays free for the next
/// one. The bar under it says how far they are. A photo picked on its own is
/// answered by its result card. On Android without full photo access: the
/// system Photo Picker → an analyzing spinner → the same card.
class AddPhotoScreen extends StatefulWidget {
  final UiServices services;

  /// Android's system Photo Picker (Google Play's photo policy; the Play
  /// build declares no photo permission at all). Without full access the
  /// screen never asks for the library: it asks for the AI consent and
  /// opens this picker at once. With full access it keeps the grid and
  /// adds a row that opens the picker. Null on iOS: the grid as before.
  final SystemPhotoPicker? systemPicker;

  /// The reload of the screen below (openAddFlow's onChanged), for the
  /// "Not leftovers" undo when it lands after the user went back: Back
  /// completes the push at once, so the screen below reloaded then,
  /// before the undo, and went on showing the meal cut. Called once the
  /// undo has changed the meal on a screen that was left; nothing is
  /// shown. Null: nothing to tell.
  final Future<void> Function()? onChangedAfterClose;

  /// Told the id of a meal logged by hand for a photo, and of a meal of
  /// [day] that a photo was logged as or took leftovers off.
  final void Function(int mealId)? onLogged;

  /// Which day is today, and which year is this one, for the days the photos
  /// stand under. Null: the phone's clock.
  final DateTime Function()? clock;

  /// The day of the History page this was opened from ('YYYY-MM-DD'); null
  /// from Today's button. A photo goes under the day it was taken; this one
  /// counts only where the photo has no date the app believes
  /// ([datedForPage]).
  final String? day;

  /// A photo tapped on the Log sheet: it is picked as soon as the page is
  /// there, as with a tap on it here. Null: nothing is picked yet.
  final RecentAsset? first;
  const AddPhotoScreen(
      {super.key,
      required this.services,
      this.onLogged,
      this.systemPicker,
      this.onChangedAfterClose,
      this.clock,
      this.first,
      this.day});

  @override
  State<AddPhotoScreen> createState() => _AddPhotoScreenState();
}

class _AddPhotoScreenState extends State<AddPhotoScreen>
    with IgnoresOpeningTap, WidgetsBindingObserver {
  late Future<List<RecentAsset>> _assets;

  /// The photos on the grid, newest first: [_assets], and the older ones
  /// listed since ([_listOlder]).
  List<RecentAsset> get _photos => _shownPhotos;
  List<RecentAsset> _shownPhotos = const [];

  /// Those chosen together in the system picker stand first, however the
  /// library is listed again.
  set _photos(List<RecentAsset> listed) => _shownPhotos = [
        ..._chosen,
        for (final p in listed)
          if (p is! ChosenPhoto) p
      ];
  List<ChosenPhoto> _chosen = const [];

  /// Never the same twice: a line that goes on without its screen can still
  /// have photos of an earlier one.
  static int _chosenSoFar = 0;

  /// How many photos the system picker lets the user choose at once: as many
  /// as the share sheet of an iPhone.
  static const int _mostChosen = 10;

  /// The grid begins with [_firstPhotos], and [_olderPhotos] more follow
  /// each time its end comes near, up to [_mostPhotos]: [_thumbs] keeps the
  /// picture of every photo shown for as long as the screen is open.
  static const int _firstPhotos = 30;
  static const int _olderPhotos = 60;
  static const int _mostPhotos = 600;

  /// How many photos the last listing was asked for, and whether there may be
  /// older ones ([_listOlder]).
  int _listed = 0;
  bool _mayHaveOlder = false;
  bool _listingOlder = false;

  /// Listing the older photos failed during this scroll: the next one tries
  /// again.
  bool _olderFailed = false;

  /// The app has been out of view, behind the Camera perhaps ([_listNew]).
  bool _wasHidden = false;

  /// What the phone knows about [_photos], by library id, and how many times
  /// it was read: only the newest read is shown.
  Map<String, PhotoMark> _marks = const {};
  int _markReads = 0;

  /// The photos picked on the grid that wait for their answer. It is the
  /// app's one line, and goes on when this screen is closed.
  late final PickedPhotoQueue _line;

  /// What the photos checked while this screen is open came to, by library
  /// id: also what the phone does not write down (why an analysis failed).
  final Map<String, _Answer> _answers = {};

  /// The one photo in the line, for as long as the user has done nothing
  /// else since picking it: its answer opens by itself. Nothing opens over
  /// the grid for someone who is looking for the next photo.
  String? _alone;

  /// The system picker's photo that could not be sent, once its answer was
  /// put away: it waits on Today when this screen closes without it, as those
  /// of the grid do.
  PickedPhotoAnswer? _unsentPick;

  /// The system picker's photo is being checked, under the overlay, which
  /// shows it ([_shown]: its bytes, as it has no id in the library).
  bool _analyzing = false;
  Uint8List? _shown;
  bool _permissionDenied = false;
  // iOS "limited" / Android "selected photos": the grid holds only the
  // photos picked in that one system dialog, so a meal shot later never
  // appears here. Settings warns when the watcher is switched on; this
  // screen said nothing (2026-10-09).
  bool _limited = false;
  // Future-cached per asset: dedupes in-flight fetches across rebuilds
  // (the same rule the coverage screen learned).
  final Map<String, Future<Uint8List?>> _thumbs = {};

  /// Android without full access: no grid, the system picker is the
  /// screen's one source.
  bool _pickerOnly = false;

  /// Android with full access: the grid, plus a row that opens the picker
  /// (for a photo older than the grid's thirty).
  bool _pickerRow = false;

  /// The picker could not open on this phone.
  bool _pickerUnavailable = false;

  /// Set while the picker is open: one pick at a time.
  bool _picking = false;

  /// Set from "Set up AI" until the page it opened has slid away: before
  /// that, a tap already reaches the grid under it.
  bool _settingUp = false;

  /// The listing error last written to the debug log: once, not at every
  /// rebuild of the error.
  Object? _loggedLoadError;

  /// Set while the answer to a photo is up, or on its way.
  bool _answering = false;

  /// Set while the original of a photo is read for the form (Log manually).
  bool _reading = false;

  /// One thing at a time over the grid: a grid tap while the picker was
  /// opening ran a second analysis beside the picked photo's, two dialogs
  /// stacked (review 2026-11-13). The photos in line are none of it: more
  /// can be picked while they are checked.
  bool get _busy =>
      _analyzing ||
      _askingConsent ||
      _picking ||
      _answering ||
      _reading ||
      _settingUp;

  @override
  void initState() {
    super.initState();
    mealsChangedSignal.addListener(_readMarks);
    WidgetsBinding.instance.addObserver(this);
    final services = widget.services;
    _line = services.pickedPhotos ??
        PickedPhotoQueue(
            loadOriginal: services.picker.loadOriginal,
            process: _process,
            settings: services.settings,
            announce: services.announceOutcome,
            keepAlive: services.analysisKeepAlive);
    _line
      ..addListener(_onLine)
      ..enter(_take);
    _assets = _load();
    final first = widget.first;
    if (first == null) return;
    // After the first frame, as for the system picker: the consent dialog
    // needs this route on screen. No [_tap], which leaves alone what comes
    // while the page opens.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_takeFirst(first));
    });
  }

  @override
  void dispose() {
    mealsChangedSignal.removeListener(_readMarks);
    WidgetsBinding.instance.removeObserver(this);
    _line
      ..removeListener(_onLine)
      ..leave(_take);
    deleteWhenDone(_line, _chosen);
    if (_unsentPick case final unsent?) _line.keepWaiting(unsent);
    super.dispose();
  }

  void _onLine() => setState(() {});

  /// Hidden, and not only inactive, as under a question of the phone or
  /// Control Center: no photo is taken there.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden) _wasHidden = true;
    if (state != AppLifecycleState.resumed || !_wasHidden) return;
    _wasHidden = false;
    unawaited(_listNew());
  }

  DateTime get _now => (widget.clock ?? DateTime.now)();

  Future<List<RecentAsset>> _load() async {
    final system = widget.systemPicker;
    if (system == null) return _loadGrid();
    // Play's photo policy: full access is READ, never asked for. The Play
    // build declares no photo permission, so a request there was a silent
    // denial and the "isn't allowed" dead end; it does not even read it
    // (core/app_channel.dart): the picker is its one way in.
    final full = photoLibraryInBuild && await system.hasBroadAccess();
    if (!mounted) return const [];
    if (full) {
      _pickerRow = true;
      return _listNewest();
    }
    _pickerOnly = true;
    // After the first frame: the consent dialog needs this route on
    // screen.
    WidgetsBinding.instance
      ..addPostFrameCallback(
          (_) => _openSystemPicker(leaveOnCancel: true))
      ..ensureVisualUpdate();
    return const [];
  }

  /// Ask for permission FIRST: the picker returns [] on denial, which
  /// rendered as 'No recent photos found.' — indistinguishable from an
  /// empty camera roll and, once the OS stops re-prompting, a permanent
  /// dead end in the app's headline flow.
  ///
  /// LISTS assets only. The previous version read up to 30 ORIGINALS (25 MB
  /// each) before showing anything and then decoded each 12 MP image
  /// full-res into a 120 px cell — hundreds of MB resident, on a screen
  /// that uses exactly one photo.
  Future<List<RecentAsset>> _loadGrid() async {
    final granted = await widget.services.requestPhotoPermission();
    if (!mounted) return const [];
    if (!granted) {
      setState(() => _permissionDenied = true);
      return const [];
    }
    // Unknown counts as full, the same rule as hasFullAccess itself: the
    // note is advisory, and a false "limited" would nag a full grant.
    var full = true;
    final lib = widget.services.photoLibrary;
    if (lib != null) {
      try {
        full = await lib.hasFullAccess();
      } catch (_) {}
      if (!mounted) return const [];
    }
    _limited = !full;
    return _listNewest();
  }

  /// The grid's first photos. What the phone knows about them is drawn once
  /// it has been read: the grid does not wait for it.
  Future<List<RecentAsset>> _listNewest() async {
    final photos =
        await widget.services.picker.recentAssets(limit: _firstPhotos);
    _photos = photos;
    _listed = _firstPhotos;
    _mayHaveOlder = photos.isNotEmpty;
    unawaited(_readMarks());
    return photos;
  }

  /// The photos that joined the library while the user was away, put before
  /// the ones on the grid. The app has no camera of its own: whoever misses
  /// a photo here goes and takes it. The older ones listed so far stay, and
  /// one that has been deleted meanwhile goes.
  Future<void> _listNew() async {
    final limit = _listed;
    if (limit == 0) return; // no grid: not listed yet, denied, the picker
    final List<RecentAsset> listed;
    try {
      listed = await widget.services.picker.recentAssets(limit: limit);
    } catch (e) {
      // Those on the grid can still be picked.
      debugPrint('New photos could not be listed: ${e.runtimeType}');
      return;
    }
    if (!mounted) return;
    final shown = {for (final p in _photos) p.id};
    final last = listed.lastIndexWhere((p) => shown.contains(p.id));
    // A listing that is full ends as many photos earlier as there are new
    // ones.
    final cut = last >= 0 && last == listed.length - 1 && last + 1 >= limit
        ? _photos.indexWhere((p) => p.id == listed[last].id) + 1
        : _photos.length;
    setState(() {
      _mayHaveOlder = _mayHaveOlder || _photos.isEmpty && listed.isNotEmpty;
      _photos = [...listed, ..._photos.sublist(cut)];
    });
    unawaited(_readMarks());
  }

  /// Older photos, put after the ones on the grid. The library lists the
  /// newest ones each time, so a photo taken meanwhile comes along: it is
  /// left out, because its place is not at the end.
  ///
  /// The place in the listing says which photos are older, not their dates:
  /// Android lists a photo by the day it joined the phone and dates it by the
  /// day it was taken, so one that was received or copied there can be years
  /// older than the photos after it.
  Future<void> _listOlder() async {
    if (!_mayHaveOlder || _listingOlder || _olderFailed) return;
    _listingOlder = true;
    final limit = min(_listed + _olderPhotos, _mostPhotos);
    try {
      final listed = await widget.services.picker.recentAssets(limit: limit);
      if (!mounted) return;
      final shown = {for (final p in _photos) p.id};
      final older = listed
          .sublist(listed.lastIndexWhere((p) => shown.contains(p.id)) + 1);
      setState(() {
        _photos = [..._photos, ...older];
        _listed = limit;
        // Fewer photos than asked for do not mean the end: Android counts an
        // entry whose file is gone, and leaves it out. A listing that is not
        // full and brings nothing more does.
        _mayHaveOlder = limit < _mostPhotos &&
            (older.isNotEmpty || listed.length >= limit);
      });
      unawaited(_readMarks());
      // The end looks near until they are laid out.
      await WidgetsBinding.instance.endOfFrame;
    } catch (e) {
      _olderFailed = true;
      debugPrint('Older photos could not be listed: ${e.runtimeType}');
    } finally {
      _listingOlder = false;
    }
  }

  bool _onScroll(ScrollNotification scroll) {
    if (scroll is ScrollStartNotification) _olderFailed = false;
    // The user looks on. Only a scroll that moves counts: a touch that
    // nothing else takes, such as a tap on the photo that is being checked,
    // starts one too.
    if (scroll is UserScrollNotification) _alone = null;
    final at = scroll.metrics;
    if (scroll is ScrollUpdateNotification &&
        at.extentAfter < at.viewportDimension) {
      unawaited(_listOlder());
    }
    return false;
  }

  /// Reads what the phone knows about the photos on the grid. Marks that
  /// cannot be read are not worth a word: every photo can be picked without.
  Future<void> _readMarks() async {
    final store = widget.services.dao;
    if (store is! PhotoMarkStore || _photos.isEmpty) return;
    final read = ++_markReads;
    try {
      final marks = await (store as PhotoMarkStore)
          .photoMarks({for (final p in _photos) p.id: p.createdAt});
      if (mounted && read == _markReads) setState(() => _marks = marks);
    } catch (e) {
      debugPrint("The photos' marks could not be read: ${e.runtimeType}");
    }
  }

  /// What the phone knows about [asset] now. Null when that is nothing, or
  /// cannot be read.
  Future<PhotoMark?> _markNow(RecentAsset asset) async {
    final store = widget.services.dao;
    if (store is! PhotoMarkStore) return null;
    try {
      return (await (store as PhotoMarkStore)
          .photoMarks({asset.id: asset.createdAt}))[asset.id];
    } catch (_) {
      return null;
    }
  }

  /// Says why photos are missing and where to grant the rest. Shown above
  /// the grid AND in place of "no recent photos": a limited grant with
  /// nothing selected is not an empty camera roll.
  Widget _limitedNote(BuildContext context) => LimitedPhotosNote(
      key: const Key('addPhotosLimited'),
      onChosen: () => setState(() {
            _assets = _load();
          }),
      openSystemSettings: widget.services.openSystemSettings);

  Future<Uint8List?> _thumbFor(String assetId) => _thumbs.putIfAbsent(
      assetId, () => widget.services.picker.thumbnail(assetId));

  /// Set while the AI consent dialog is up: a second tap in the same frame
  /// must not open a second one (the same race [_analyzing] guards).
  bool _askingConsent = false;

  /// What became of a photo: what the phone has written down, or what this
  /// screen has seen of it, where the phone names no meal.
  PhotoMark? _markOf(String assetId) {
    final stored = _marks[assetId];
    final outcome = _answers[assetId]?.outcome;
    if (outcome == null || stored?.mealId != null) return stored;
    return switch (outcome.kind) {
      PhotoOutcomeKind.saved =>
        PhotoMark(PhotoMarkKind.logged, mealId: outcome.mealId),
      PhotoOutcomeKind.alreadyTracked ||
      PhotoOutcomeKind.duplicate =>
        const PhotoMark(PhotoMarkKind.logged),
      PhotoOutcomeKind.leftoverApplied =>
        const PhotoMark(PhotoMarkKind.leftovers),
      PhotoOutcomeKind.skipped => const PhotoMark(PhotoMarkKind.noFood),
      PhotoOutcomeKind.failed => const PhotoMark(PhotoMarkKind.failed),
      PhotoOutcomeKind.inFlight || PhotoOutcomeKind.refusedFiles => stored,
    };
  }

  /// A tap on [asset]. One that waits its turn is taken out of the line, and
  /// so is one whose original is long in coming. Nothing stops any other that
  /// has its turn. What became of a photo that is not in the line is
  /// its answer where that is settled: nothing is read or sent for it then.
  /// The rest are picked. So is one of leftovers that this screen has no
  /// answer for: its answer comes from the pipeline again, and that one can
  /// be taken back ("Not leftovers").
  Future<void> _tap(RecentAsset asset) async {
    if (_busy || opening) return;
    switch (_line.stateOf(asset.id)) {
      case PickedPhotoState.checking:
        return;
      case PickedPhotoState.arriving:
      case PickedPhotoState.waiting:
        _line.remove(asset.id);
        return;
      case PickedPhotoState.stopped:
        // Set up since, and only the consent is missing: not "AI isn't set
        // up yet" once more.
        // Nor why it ended before the app was closed: that is not known.
        // Nor the day's limit, once it is over.
        final why = _line.whyNow!;
        await (aiSetUpSince(widget.services.settings, why) ||
                why.reason == notSentYetReason
            ? _retry()
            : _showStopped());
        return;
      case null:
        _alone = null;
    }
    await _openOrPick(asset, _markOf(asset.id));
  }

  /// The photo this screen was opened for ([AddPhotoScreen.first]). The scan
  /// may have logged it since it was offered, so its mark is read first.
  Future<void> _takeFirst(RecentAsset first) async {
    if (_busy) return;
    _answering = true;
    final mark = await _markNow(first);
    _answering = false;
    if (!mounted || _popped) return;
    await _openOrPick(first, mark);
  }

  /// A photo that is not in the line: its answer, or the line.
  Future<void> _openOrPick(RecentAsset asset, PhotoMark? mark) async {
    final outcome = _answers[asset.id]?.outcome ??
        (mark?.kind == PhotoMarkKind.noFood
            ? const PhotoOutcome(PhotoOutcomeKind.skipped, '')
            : null);
    if (mark?.mealId == null) {
      if (outcome == null) {
        await _pick(asset);
      } else {
        await _showOutcome(outcome, asset: asset, alone: false);
      }
      return;
    }
    _answering = true;
    final _Next next;
    try {
      next = await _showMealOf(asset, mark!);
    } finally {
      _answering = false;
    }
    if (!mounted || _popped) return;
    switch (next) {
      case _Next.stay:
        break;
      case _Next.pick:
        await _pick(asset);
      case _Next.pickApart:
        await _pick(asset, apart: true);
    }
  }

  /// The meal a photo already is, or looks the same as ([mark]). The user
  /// stays among the photos.
  Future<_Next> _showMealOf(RecentAsset asset, PhotoMark mark) async {
    final stored = await _mealOf(mark);
    if (!mounted || _popped) return _Next.stay;
    if (stored == null) {
      // Deleted since the marks were read.
      _answers.remove(asset.id);
      unawaited(_readMarks());
      return _Next.pick;
    }
    // Logged from this screen: the sheet is the answer to that pick.
    final answer = _answers[asset.id];
    final note = answer?.note;
    final justLogged = answer?.outcome.kind == PhotoOutcomeKind.saved &&
        answer?.outcome.mealId == mark.mealId;
    var next = _Next.stay;
    await showMealResultSheet(context,
        services: widget.services,
        stored: stored,
        title: justLogged ? null : context.l10n.outcomeAlreadyTracked,
        note: justLogged ? note : null,
        onLogSeparately: mark.kind == PhotoMarkKind.nearCopy
            ? () => next = _Next.pickApart
            : null);
    // Edit meal deletes too, and what this screen has seen goes with it.
    if (justLogged && await _mealOf(mark) == null && mounted) {
      setState(() => _answers.remove(asset.id));
    }
    return next;
  }

  /// Null when it is gone, or cannot be read.
  Future<MealSnapshot?> _mealOf(PhotoMark mark) async {
    try {
      return await widget.services.dao.mealSnapshot(mark.mealId!);
    } catch (_) {
      return null;
    }
  }

  /// The form with [asset] on it. Its original is read only now, and that
  /// takes seconds for one that is still in iCloud.
  Future<void> _readAndLogByHand(RecentAsset asset) async {
    if (_busy) return;
    setState(() => _reading = true);
    IntakePhoto? photo;
    try {
      photo = await (asset is ChosenPhoto
              ? asset.read()
              : widget.services.picker.loadOriginal(asset))
          .timeout(PickedPhotoQueue.longestRead, onTimeout: () => null);
    } catch (_) {} // unreadable
    if (!mounted) return;
    setState(() => _reading = false);
    if (_popped) return;
    if (photo == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(messageBar(context.l10n.addPhotoUnreadable));
      return;
    }
    await _logByHand(datedForPage(photo, widget.day), asset);
  }

  /// The form with [photo] on it, to type its meal. Once that is saved, true
  /// then, this screen is done too, unless photos are still in line.
  Future<bool> _logByHand(IntakePhoto photo, [RecentAsset? asset]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => MealEditorScreen(
        dao: widget.services.dao,
        initialDate: widget.day,
        fromPhoto: photo,
        makeThumb: makeMealThumbAny,
        onLogged: widget.onLogged,
      ),
    ));
    if (saved != true || !mounted) return false;
    _line.remove(asset?.id ?? photo.assetId); // the one it ended at
    if (asset == null) _unsentPick = null;
    if (!_hasUnsent) _closeThis();
    return true;
  }

  /// Whether photos of the grid are still in line, waiting for Retry perhaps.
  /// This screen stays open for them, whatever became of another photo. Not
  /// for those that waited on Today when it was opened: they still do.
  bool get _hasUnsent =>
      _line.checking || _line.stopped != null && !_line.waitsOnToday;

  /// A photo of the grid for the line. [apart]: as a meal of its own
  /// (IntakePhoto.separateMeal).
  Future<void> _pick(RecentAsset asset, {bool apart = false}) async {
    // Guard BEFORE the async gap: onTap reads the state of the last BUILD,
    // so two taps in the same frame both get here.
    if (_busy) return;
    // App Store 5.1.2(i): permission for this AI recipient before the
    // photo's bytes are even read. Asked for every photo; it answers at
    // once, with no dialog, while the recipient is allowed.
    _askingConsent = true;
    final allowed = await ensureAiConsent(context, widget.services.settings);
    _askingConsent = false;
    if (!allowed || !mounted || _analyzing) return;
    _add(asset, apart: apart);
  }

  /// [asset] goes into the line, for a user who has just been asked
  /// ([ensureAiConsent]).
  void _add(RecentAsset asset, {required bool apart}) {
    // An original still in iCloud takes seconds to arrive, and its turn may
    // come when this screen is closed: what the message needs is taken now.
    final messenger = ScaffoldMessenger.of(context);
    final unreadable = context.l10n.addPhotoUnreadable;
    _line.add(asset,
        apart: apart,
        day: widget.day,
        onUnreadable: () => messenger.showSnackBar(messageBar(unreadable)));
    _alone = _line.total == 1 ? asset.id : null;
  }

  /// Goes on with the photo the line ended at, for a user who has just been
  /// asked ([ensureAiConsent]).
  void _goOn() {
    if (_line.total == 1) _alone = _line.stopped?.asset.id;
    _line.retry();
  }

  /// Retry on the bar.
  /// [lighter]: the model to send them with, put in use first.
  Future<void> _retry([String? lighter]) async {
    if (_busy) return;
    _askingConsent = true;
    final settings = widget.services.settings;
    final allowed = await ensureAiConsent(context, settings);
    if (allowed && lighter != null && mounted) {
      await useLighterModel(context, settings, lighter);
    }
    _askingConsent = false;
    if (!allowed || !mounted || _analyzing) return;
    _goOn();
  }

  /// Set up AI or Fix on the bar: that page, then on as [_retry].
  Future<void> _fix(AiFix fix) async {
    if (_busy) return;
    _settingUp = true;
    try {
      await openAiFix(context, widget.services, fix);
    } finally {
      _settingUp = false;
    }
    if (!mounted || _popped || _line.stopped == null) return;
    await _retry();
  }

  /// The answer to a photo of the line, as soon as it has one. False when
  /// the user has left: it is said in the app's snackbar then.
  bool _take(PickedPhotoAnswer answer) {
    if (!mounted || _popped) return false;
    final PickedPhotoAnswer(:asset, :outcome, :photo) = answer;
    final alone = _alone == asset.id;
    _alone = null;
    if (outcome.kind == PhotoOutcomeKind.inFlight) {
      _answers.remove(asset.id); // the run that has it will have the answer
    } else if (photo != null) {
      _answers[asset.id] = (
        outcome: outcome,
        note: _oldPhotoNote(photo, outcome),
        apart: photo.separateMeal,
      );
    }
    unawaited(_readMarks());
    // The answer to a photo picked on its own opens by itself, and tells the
    // page as this screen closes.
    if (!alone &&
        (outcome.kind == PhotoOutcomeKind.saved ||
            outcome.kind == PhotoOutcomeKind.leftoverApplied) &&
        outcome.mealId != null) {
      _tellPage(outcome.mealId!, outcome.mealDate);
    }
    if (_line.stopped != null) {
      // Once, and not over what the user has opened meanwhile: the bar says
      // it too, for as long as the line stands still.
      if (!_busy && (ModalRoute.isCurrentOf(context) ?? false)) {
        unawaited(_showStopped());
      }
    } else if (alone) {
      _line.clear(); // no bar under its answer
      unawaited(outcome.kind == PhotoOutcomeKind.duplicate ||
              outcome.kind == PhotoOutcomeKind.alreadyTracked
          ? _showInLog(answer)
          : _showOutcome(outcome, photo: photo, asset: asset, alone: true));
    }
    return true;
  }

  /// A photo picked on its own that is in the log already, by the scan
  /// perhaps, which had it at the same time: its meal, as for a tap on a
  /// photo with that mark. The words of the answer alone are for one whose
  /// meal is not known, or is the meal of another file.
  Future<void> _showInLog(PickedPhotoAnswer answer) async {
    final PickedPhotoAnswer(:asset, :outcome, :photo) = answer;
    if (outcome.reason != otherFileReason) {
      _answering = true;
      final mark = await _markNow(asset);
      final next = mark?.mealId == null || !mounted || _popped
          ? _Next.pick
          : await _showMealOf(asset, mark!);
      _answering = false;
      if (!mounted || _popped) {
        _sayWhenGone(outcome);
        return;
      }
      if (next == _Next.stay) return;
      if (next == _Next.pickApart) return _pick(asset, apart: true);
      // No meal to show.
    }
    await _showOutcome(outcome, photo: photo, asset: asset, alone: true);
  }

  /// Why the line ended, and what to do about it.
  Future<void> _showStopped() async {
    final PickedPhotoAnswer(:asset, :outcome, :photo) = _line.stopped!;
    await _showOutcome(outcome, photo: photo, asset: asset, alone: false);
  }

  /// The AI consent, then the system picker, then the same analysis as a
  /// grid tap. [leaveOnCancel]: opened by the screen itself, so Not now or
  /// a cancelled pick closes it — there is nothing else on it to do.
  Future<void> _openSystemPicker({required bool leaveOnCancel}) async {
    final system = widget.systemPicker;
    if (system == null || !mounted || _busy || _line.checking) return;
    // Not over photos that wait for a Retry: the bar has it.
    if (leaveOnCancel && _line.stopped != null) return;
    // Consent before any photo is chosen, as for a grid tap (5.1.2(i)).
    _askingConsent = true;
    final allowed = await ensureAiConsent(context, widget.services.settings);
    _askingConsent = false;
    if (!mounted || _busy) return;
    if (!allowed) {
      if (leaveOnCancel) _leave();
      return;
    }
    _picking = true;
    final SystemPick pick;
    try {
      pick = await system.pick(max: _mostChosen, forLog: true);
    } finally {
      _picking = false;
    }
    // Nothing else can have started meanwhile ([_busy]); checked again so
    // a second analysis can never run beside one.
    if (!mounted || _busy) {
      for (final copy in pick.copies) {
        unawaited(copy.delete());
      }
      return;
    }
    switch (pick.status) {
      case SystemPickStatus.unavailable:
        // No library request here: on the Play build it could only fail.
        // Over the grid the page note is not on screen: a snackbar says it.
        setState(() => _pickerUnavailable = true);
        if (_pickerRow || _photos.isNotEmpty) {
          ScaffoldMessenger.of(context)
              .showSnackBar(messageBar(context.l10n.addPickerUnavailable));
        }
        return;
      case SystemPickStatus.busy:
        return;
      case SystemPickStatus.cancelled:
        if (leaveOnCancel) _leave();
        return;
      case SystemPickStatus.ok:
        break;
    }
    final unread = pick.tooBig + pick.failed;
    if (pick.photos.length + pick.copies.length > 0 && unread > 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(messageBar(context.l10n.addSomePhotosUnreadable(unread)));
    }
    if (pick.copies.isNotEmpty) {
      for (final photo in _showChosen(pick.copies)) {
        _add(photo, apart: false);
      }
      _alone = null;
      return;
    }
    if (pick.photos.isEmpty) {
      if (unread > 0) {
        ScaffoldMessenger.of(context)
            .showSnackBar(messageBar(context.l10n.addPhotoUnreadable));
      } else if (leaveOnCancel) {
        _leave(); // nothing chosen: a cancel
      }
      return;
    }
    await _analyze(pick.photos.first);
  }

  /// Several photos of the system picker: they stand on the grid, newest
  /// first. Given back in the order they were chosen, in which they go into
  /// the line, as photos tapped one after another do.
  List<ChosenPhoto> _showChosen(List<PickedCopy> copies) {
    // One after another: a picture is made from the whole original.
    var before = Future<void>.value();
    final chosen = <ChosenPhoto>[];
    for (final copy in copies) {
      final photo = ChosenPhoto(
          'chosen:${_chosenSoFar++}', copy.name, copy.takenAt ?? _now,
          read: copy.read, delete: copy.delete);
      chosen.add(photo);
      final picture = before.then((_) => copy.picture());
      _thumbs[photo.id] = picture;
      before = picture.then((_) {}, onError: (Object _) {});
    }
    setState(() {
      _chosen = [
        ...[...chosen]..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        ..._chosen,
      ];
      _photos = _photos;
    });
    return chosen;
  }

  /// Closes this screen (never the route under it: maybePop leaves a lone
  /// root route alone).
  void _leave() => Navigator.of(context).maybePop();

  /// "Choose from all photos…": the picker on request.
  Widget _pickerButton(BuildContext context) => FilledButton.tonalIcon(
        key: const Key('addChooseAllPhotos'),
        // Not while photos of the grid are checked: the answer to its photo
        // closes this screen.
        onPressed: _analyzing || _line.checking
            ? null
            : () => _openSystemPicker(leaveOnCancel: false),
        icon: const Icon(Icons.photo_library_outlined),
        label: Text(context.l10n.addChooseAllPhotos),
      );

  /// The picker-only screen: what the picker is for, the button, and the
  /// scale tip — or why the picker cannot open.
  Widget _pickerPage(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final small = Theme.of(context).textTheme.bodySmall?.copyWith(color: muted);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: _pickerUnavailable
              ? [
                  Text(
                    context.l10n.addPickerUnavailable,
                    key: const Key('addPickerUnavailable'),
                    textAlign: TextAlign.center,
                  ),
                ]
              : [
                  Icon(Icons.photo_library_rounded, size: 48, color: muted),
                  const SizedBox(height: 12),
                  Text(
                    context.l10n.addPickerNoteSeveral(_mostChosen),
                    key: const Key('addPickerNote'),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  _pickerButton(context),
                  const SizedBox(height: 16),
                  Text(context.l10n.addPhotosTip,
                      textAlign: TextAlign.center, style: small),
                ],
        ),
      ),
    );
  }

  /// Popped and still mounted for its exit transition (300–500 ms): the
  /// user has left, and a dialog shown from here lands over the screen
  /// below. Read only while [mounted].
  bool get _popped => !(ModalRoute.of(context)?.isActive ?? true);

  /// Says [outcome] on the app's root snackbar, for a user who left before
  /// it came back (the AppBar back stays live under the overlay). Every
  /// kind, once: what would have shown it is gone with the screen, and
  /// process() says nothing about a photo picked here
  /// ([IntakePhoto.callerAnnounces]).
  /// [waits]: it waits on Today, and need not be picked again.
  void _sayWhenGone(PhotoOutcome outcome, {bool waits = false}) {
    try {
      widget.services.announceOutcome
          ?.call(pickedOutcomeToSay(outcome, waits: waits));
    } catch (_) {}
  }

  /// Through the APP'S ONE pipeline (services.processPhoto → enqueue), not
  /// a private instance: a second analyzer call concurrent with the
  /// watcher self-inflicts rate limits and doubles resident photo bytes.
  Future<PhotoOutcome> _process(IntakePhoto photo) {
    final services = widget.services;
    return processPicked(photo,
        process: services.processPhoto ??
            PhotoPipeline(dao: services.dao, analyzer: services.analyzer)
                .process,
        dao: services.dao,
        hashPhoto: services.hashPhoto);
  }

  /// The system picker's photo, under the overlay until its answer is here.
  Future<void> _analyze(IntakePhoto picked) async {
    setState(() {
      _analyzing = true;
      _shown = picked.bytes;
    });
    // This screen answers for the photo, so the pipeline's snackbar does
    // not repeat it behind the answer. A Retry hands in the same object.
    final deliberate =
        datedForPage(picked, widget.day).withCallerAnnouncing();
    _unsentPick = null;
    final outcome = await _line.outside(() => _process(deliberate));
    final unsent =
        endsPhotoRun(outcome) ? _pickThatWaits(deliberate, outcome) : null;
    // Popped and still mounted for the exit transition counts as gone:
    // the dialog came up over Today with buttons that did nothing once
    // the screen was disposed (h1212 race-2).
    if (!mounted || _popped) {
      if (unsent != null) _line.keepWaiting(unsent);
      _sayWhenGone(outcome, waits: unsent != null);
      return;
    }
    _unsentPick = unsent;
    await _showOutcome(outcome, photo: deliberate, alone: true);
  }

  /// The system picker's [photo] as one of the line, for [PickedPhotoQueue
  /// .keepWaiting]. Its copy on the disk is gone, so it is kept in memory.
  PickedPhotoAnswer _pickThatWaits(IntakePhoto photo, PhotoOutcome outcome) =>
      PickedPhotoAnswer(
          ChosenPhoto('chosen:${_chosenSoFar++}', photo.fileName,
              photo.capturedAt ?? _now,
              read: () async => photo, delete: () async {}),
          outcome,
          photo: photo);

  /// What a photo came to. [asset] is the photo of the grid, null for the
  /// system picker's; [photo] is what was sent, null when that is not in
  /// memory (any more).
  ///
  /// [alone]: the answer to a photo picked on its own, which opens by
  /// itself: this screen is done with it. Otherwise the user goes on among
  /// the photos.
  Future<void> _showOutcome(PhotoOutcome outcome,
      {IntakePhoto? photo, RecentAsset? asset, required bool alone}) async {
    _answering = true;
    final apart = _answers[asset?.id]?.apart ?? false;
    // Logged: the meal itself is the answer. The dialog below says so only
    // when the meal cannot be read back.
    final savedId = alone && outcome.kind == PhotoOutcomeKind.saved
        ? outcome.mealId
        : null;
    if (savedId != null) {
      MealSnapshot? stored;
      try {
        // Nothing else can start meanwhile ([_answering]).
        stored = await widget.services.dao.mealSnapshot(savedId);
      } catch (_) {}
      if (!mounted || _popped) {
        _sayWhenGone(outcome);
        return;
      }
      if (stored != null) {
        await _showResult(stored, photo!, outcome);
        return;
      }
    }
    setState(() => _analyzing = false);
    // A refused photo must not be a dead end: the model saying "not food"
    // (routine for drinks) or failing permanently would otherwise leave the
    // user with no way to log that photo AT ALL — re-picking it just
    // repeats the same verdict.
    // Still analyzing too: the run holding the photo may be one iOS cut
    // off, and until its row goes stale (up to 30 min) OK was the only way
    // out of a meal the user is looking at right now (2026-10-12).
    final canLogManually = outcome.kind == PhotoOutcomeKind.skipped ||
        outcome.kind == PhotoOutcomeKind.failed ||
        outcome.kind == PhotoOutcomeKind.inFlight;
    // A WRONG automatic leftover verdict was a dead end too: the earlier
    // meal stayed cut, and re-picking the photo repeats the verdict. The
    // escape puts that meal back and logs the photo as its own meal.
    final canUndoLeftover =
        outcome.kind == PhotoOutcomeKind.leftoverApplied &&
            outcome.mealId != null &&
            outcome.previousAnalysis != null &&
            outcome.analysis != null;
    // The log counts this file as the meal of another one. That can be
    // wrong, and the user can want a second meal of it: with OK alone, no
    // pick of the photo could ever log it.
    final canLogSeparately =
        outcome.kind == PhotoOutcomeKind.alreadyTracked &&
            outcome.reason == otherFileReason;
    final failed = outcome.kind == PhotoOutcomeKind.failed;
    // No key (or no server) is setup that is missing, not an analysis that
    // failed: the title said "Analysis failed" for a photo nothing ever
    // looked at (U2). The body names where to add it.
    // A saved server address that will not parse (or, with the https
    // switch on, is not https://) also reports noServerKey, but the server
    // IS set up: "AI isn't set up yet" over a body saying
    // the address has a typo contradicted itself. It is not retryable
    // either: Retry fails again at once on the same address.
    final badAddress = failed &&
        outcome.errorKind == AnalysisErrorKind.noServerKey &&
        isUnusableServerAddress(outcome.message);
    final notSetUp = failed &&
        !badAddress &&
        (outcome.errorKind == AnalysisErrorKind.noApiKey ||
            outcome.errorKind == AnalysisErrorKind.noServerKey);
    // The daily-quota pause sends nothing until it lifts (up to 12 h):
    // Retry got the same verdict at once, and the body said "tap Retry"
    // (B8).
    final quotaPaused =
        failed && outcome.errorKind == AnalysisErrorKind.quotaPaused;
    // But the limit is one model's, and the lighter one has its own: with
    // that one the photo can be sent now.
    final settings = widget.services.settings;
    final lighter = lighterModelForPicked(settings, outcome);
    // A transient failure RELEASED the photo, and nothing re-offers a
    // picked photo by itself (the automatic scan is off by default and
    // never looks past its window): the dialog offers the retry instead of
    // promising one. Not for a missing key — Settings is the fix there.
    final canRetry = failed &&
        outcome.retryable &&
        !notSetUp &&
        !quotaPaused &&
        !badAddress;
    // From its tile, a photo that has its answer can be asked about again,
    // where Retry does not say so already. Not while nothing can be sent.
    final canAskAgain = !alone &&
        asset != null &&
        _line.stateOf(asset.id) == null &&
        (outcome.kind == PhotoOutcomeKind.skipped ||
            (failed &&
                !canRetry &&
                !badAddress &&
                widget.services.settings.canAnalyze));
    final l = context.l10n;
    // What only the AI's settings can put right: the key or the server is
    // missing, was refused, or cannot be used, or the service does not answer
    // with it (no credit, no such model). The way there is the main button
    // then, and the photo waits for the user to come back.
    final fix = aiFixFor(outcome);
    final setUpLabel = fix == null
        ? null
        : fix == AiFix.setUp
            ? l.setUpAi
            : l.fixAction;
    final String body;
    if (lighter != null) {
      body = lighterModelPickedText(l, settings, lighter);
    } else if (failed) {
      body = pickedFailureText(l, outcome,
          pausedUntil: settings.quotaPauseUntil);
    } else if (outcome.kind == PhotoOutcomeKind.saved) {
      body = outcomeSavedLine(l, outcome);
    } else {
      body = outcomeBody(l, outcome);
    }
    // "If this IS food" answers a not-food verdict only. A failed photo
    // had no verdict (no key, network, rate limit…), and an in-flight one
    // has not had it yet (U12). The quota body already says to log it.
    final hint = switch (outcome.kind) {
      PhotoOutcomeKind.skipped => l.outcomeLogManuallyHint,
      PhotoOutcomeKind.failed when !quotaPaused =>
        l.outcomeLogManuallyFailedHint,
      PhotoOutcomeKind.saved when photo != null =>
        _oldPhotoNote(photo, outcome),
      _ => null,
    };
    final choice = await showDialog<String>(
      context: context,
      // Scrollable (A1): at the largest text sizes the title and the
      // stacked actions left the body no room.
      builder: (ctx) => appAlertDialog(
        title: Text(switch (outcome.kind) {
          PhotoOutcomeKind.saved => l.outcomeSaved,
          PhotoOutcomeKind.skipped => l.outcomeSkipped,
          PhotoOutcomeKind.duplicate => l.outcomeDuplicate,
          PhotoOutcomeKind.alreadyTracked => l.outcomeAlreadyTracked,
          PhotoOutcomeKind.inFlight => l.outcomeInFlight,
          PhotoOutcomeKind.failed => badAddress
              ? l.outcomeCheckServer
              : (notSetUp ? l.outcomeNotSetUp : l.outcomeFailed),
          // "Updated" when this photo put calories back or changed
          // nothing, as its body says (h1212 r2reports-1).
          PhotoOutcomeKind.leftoverApplied => isLeftoverCut(outcome)
              ? l.outcomeLeftoverApplied
              : l.outcomeLeftoverUpdated,
          // A share's note (share intake), never a picked photo's verdict.
          PhotoOutcomeKind.refusedFiles => l.outcomeFailed,
        }),
        content: unitText(l, hint == null ? body : '$body\n\n$hint'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('ok'),
            child: Text(l.okButton),
          ),
          // Set up AI sends the photo again as well, once the user is back.
          if (canAskAgain && setUpLabel == null)
            TextButton(
              key: const Key('analyzeAgainButton'),
              onPressed: () => Navigator.of(ctx).pop('retry'),
              child: Text(l.covAnalyzeAgain),
            ),
          // Not at large text, where a fourth button left the reason no room:
          // the way back from Fix tries again as well.
          if (canRetry && setUpLabel != null && !isLargeText(ctx))
            TextButton(
              key: const Key('retryAnalysisButton'),
              onPressed: () => Navigator.of(ctx).pop('retry'),
              child: Text(l.retry),
            ),
          if (canLogSeparately)
            TextButton(
              key: const Key('logSeparatelyButton'),
              onPressed: () => Navigator.of(ctx).pop('separate'),
              child: Text(l.editorSimilarLogSeparately),
            ),
          if (setUpLabel != null || lighter != null) ...[
            TextButton(
              key: const Key('logManuallyButton'),
              onPressed: () => Navigator.of(ctx).pop('manual'),
              child: Text(l.logManually),
            ),
            if (setUpLabel != null)
              FilledButton(
                key: const Key('setUpAiButton'),
                onPressed: () => Navigator.of(ctx).pop('setUp'),
                child: Text(setUpLabel),
              )
            else
              FilledButton(
                key: const Key('useLighterModel'),
                onPressed: () => Navigator.of(ctx).pop('lighter'),
                child: Text(l.lighterModelUse),
              ),
          ] else if (canRetry) ...[
            // Trying again can work, and sends the photos still in line too:
            // the form is the way out, not the main one.
            TextButton(
              key: const Key('logManuallyButton'),
              onPressed: () => Navigator.of(ctx).pop('manual'),
              child: Text(l.logManually),
            ),
            FilledButton(
              key: const Key('retryAnalysisButton'),
              onPressed: () => Navigator.of(ctx).pop('retry'),
              child: Text(l.retry),
            ),
          ] else if (canLogManually)
            FilledButton(
              key: const Key('logManuallyButton'),
              onPressed: () => Navigator.of(ctx).pop('manual'),
              child: Text(l.logManually),
            ),
          if (canUndoLeftover)
            FilledButton(
              key: const Key('undoLeftoverButton'),
              onPressed: () => Navigator.of(ctx).pop('undoLeftover'),
              child: Text(l.outcomeUndoLeftover),
            ),
        ],
      ),
    );
    _answering = false;
    if (!mounted) return;
    if (choice == 'setUp') {
      _settingUp = true;
      try {
        await openAiFix(context, widget.services, fix!);
      } finally {
        _settingUp = false;
      }
      if (!mounted || _popped) return;
    }
    if (choice == 'lighter') {
      await useLighterModel(context, widget.services.settings, lighter!);
      if (!mounted || _popped) return;
    }
    if (choice == 'retry' ||
        choice == 'setUp' ||
        choice == 'lighter' ||
        choice == 'separate') {
      // The consent first, as for the pick itself: the recipient may have
      // been stopped or switched since (that is one reason a photo comes
      // back unsent — photo_pipeline.dart AiSendGate), and a Retry that
      // did not ask would only be refused again. Already allowed: no
      // dialog.
      if (!await ensureAiConsent(context, widget.services.settings) ||
          !mounted) {
        return;
      }
      // Same photo, same shared FIFO: the hash was released, so this is a
      // fresh reservation, never a second one. A photo logged by another
      // file gives up that row when it is sent as a meal of its own.
      final separate = choice == 'separate';
      if (asset == null) {
        await _analyze(separate ? photo!.asSeparateMeal() : photo!);
      } else if (_line.stateOf(asset.id) == null) {
        _add(asset, apart: apart || separate);
      } else {
        _goOn();
      }
      return;
    }
    if (choice == 'undoLeftover') {
      final changedAfterClose = widget.onChangedAfterClose;
      final undone = await _undoLeftover(outcome);
      // Backed out while the undo was written: the editor below would open
      // over the screen the user went back to, and a meal saved there pops
      // back to this disposed screen, so Today never reloads for it. As on
      // a disposed screen, the undo stands and nothing more is shown. That
      // Back reloaded Today before the undo landed: it is told again.
      if (!mounted || _popped) {
        if (changedAfterClose != null &&
            undone != _LeftoverUndo.leftAlone) {
          await changedAfterClose();
        }
        return;
      }
      final said = switch (undone) {
        _LeftoverUndo.cutUndone => l.outcomeUndoLeftoverDone,
        _LeftoverUndo.updateUndone => l.outcomeUndoLeftoverUpdateDone,
        _LeftoverUndo.leftAlone => l.outcomeUndoLeftoverStale,
      };
      ScaffoldMessenger.of(context).showSnackBar(messageBar(said));
      // No answer to its photo any more.
      setState(() => _answers.remove(asset?.id));
      // The photo goes to the AI once more, as a meal of its own: with no
      // earlier meal shown, it cannot be taken for that meal's leftovers
      // again. The consent first, as for Retry above; without it nothing
      // is sent, and the form below takes the meal by hand. A try that
      // fails offers that form too (Log manually).
      if (await ensureAiConsent(context, widget.services.settings)) {
        if (!mounted || _popped) return;
        if (asset == null) {
          await _analyze(photo!.asSeparateMeal());
        } else {
          _add(asset, apart: true);
        }
        return;
      }
      if (!mounted || _popped) return;
    }
    if (choice == 'manual' || choice == 'undoLeftover') {
      if (photo == null) return _readAndLogByHand(asset!);
      if (await _logByHand(photo, asset)) return;
    }
    if (!alone || _hasUnsent) return;
    if (outcome.kind == PhotoOutcomeKind.saved) _closeThis();
    // Deducted, and not taken back: done here too. After "Not leftovers"
    // and a Back from the form the photo is not logged yet, and this
    // screen stays.
    if (outcome.kind == PhotoOutcomeKind.leftoverApplied &&
        choice != 'undoLeftover') {
      final cut = revealForMeal(outcome);
      if (cut != null) _leaveWith(cut, outcome.mealDate);
    }
  }

  /// The meal the photo was logged as, on the result sheet. Once that has
  /// closed, whichever way, this screen closes as well, unless photos of the
  /// grid are still in line.
  Future<void> _showResult(
      MealSnapshot stored, IntakePhoto photo, PhotoOutcome outcome) async {
    setState(() => _analyzing = false);
    await showMealResultSheet(context,
        services: widget.services,
        stored: stored,
        photo: photo,
        note: _oldPhotoNote(photo, outcome));
    var meal = stored.meal;
    if (widget.day != null) {
      // Edit on the sheet can have moved it to another day.
      try {
        meal = (await widget.services.dao.mealSnapshot(meal.id))?.meal ?? meal;
      } catch (_) {} // the day it was logged on, then
    }
    _answering = false;
    if (_hasUnsent) {
      _tellPage(meal.id, meal.date);
      return;
    }
    _leaveWith(MealReveal(meal.id), meal.date);
  }

  /// [_leaveFor] a meal of [date]. When the page this was opened from is
  /// that day's, it shows the meal itself, and Back from it leads where it
  /// did.
  void _leaveWith(MealReveal meal, String? date) {
    if (!mounted || _popped) return;
    _leaveFor(_tellPage(meal.mealId!, date) ? null : meal);
  }

  /// Whether the page this was opened from is the one of [date]: it is told
  /// which meal came of a photo then, to ring it.
  bool _tellPage(int mealId, String? date) {
    final here = widget.day != null && date == widget.day;
    if (here) widget.onLogged?.call(mealId);
    return here;
  }

  /// View on the bar: [last] is the last meal that came of the line. As in
  /// [_showResult], the page this was opened from shows its own meals. It is
  /// where the user came from, so also the way back when the meal is gone.
  Future<void> _view(MealReveal last) async {
    final day = widget.day;
    if (day == null) return _leaveFor(last);
    Meal? meal;
    try {
      meal = (await widget.services.dao.mealSnapshot(last.mealId!))?.meal;
    } catch (_) {}
    _leaveFor(meal == null || meal.date == day ? null : last);
  }

  /// Closes this screen, and the app goes to [meal]'s card, as it does for
  /// a tap on a meal's notification. A card the user tapped meanwhile wins.
  /// Null: only closes it.
  ///
  /// Nothing is awaited in here: the shell acts on the request after this
  /// frame and closes what is still open over it, so a wait in between
  /// could close one screen too many.
  void _leaveFor(MealReveal? meal) {
    if (!mounted || _popped) return;
    final reveals = widget.services.mealReveals;
    if (meal != null && reveals != null && reveals.waiting == null) {
      reveals.request(meal);
    }
    _closeThis();
  }

  /// Closes this screen, unless it has closed already, and nothing over it
  /// ([closeOwnRoute]).
  void _closeThis() {
    if (mounted) closeOwnRoute(context);
  }

  /// A photo taken before the dating window (spec §8, 45 days) is logged
  /// for today, and "Choose from all photos…" is there for older photos:
  /// say which day it was taken, so the user can move the meal (review
  /// 2026-11-13). Null when the meal went to the photo's own day, or the
  /// photo's date is unknown.
  String? _oldPhotoNote(IntakePhoto photo, PhotoOutcome outcome) {
    final taken = photo.capture?.createDate;
    final logged = outcome.mealDate;
    if (taken == null || logged == null) return null;
    final now = DateTime.now();
    const window = SharedConstants.capturedAtMaxAgeDaysDefault;
    if (logged != isoDate(now) || isoDate(taken) == logged) return null;
    if (now.difference(taken) <= const Duration(days: window)) return null;
    final locale = Localizations.maybeLocaleOf(context)?.toString();
    return context.l10n.addOldPhotoLoggedToday(
        DateFormat.yMMMd(locale).format(taken), window);
  }

  /// Puts the cut meal back as it was before THIS deduction. Re-reads the
  /// row first and writes only while it still shows that deduction
  /// (revertedLeftover) — a deleted meal or a later fix is left alone —
  /// and compare-and-set against the text it read (design R6a), so a write
  /// landing in between (a restaurant lookup, a chat fix) is never undone
  /// with it. The write keeps corrected=1 (spec §2.4); the photo's ledger
  /// row stays 'skipped', which the photo's own meal, analyzed again or
  /// typed in, turns into 'saved'.
  ///
  /// The snackbar says what the write did: an undo that put calories back
  /// undid a cut, one that lowered or kept the total undid an update (a
  /// later photo of a meal already cut that put calories back or changed
  /// nothing). "Deduction undone" was said of both (h1212 r2reports-1
  /// review). The undo of a repeat of this same photo goes back to before
  /// its first cut (revertedLeftover), so it is a cut undone even when
  /// the repeat itself changed nothing.
  Future<_LeftoverUndo> _undoLeftover(PhotoOutcome outcome) async {
    final dao = widget.services.dao;
    final id = outcome.mealId!;
    final current = await dao.mealSnapshot(id);
    if (current == null) return _LeftoverUndo.leftAlone;
    final restored = revertedLeftover(current.meal.analysis,
        applied: outcome.analysis!, before: outcome.previousAnalysis!);
    if (restored == null) return _LeftoverUndo.leftAlone;
    if (!await dao.updateMealAnalysisIfUnchanged(id,
        expectedRaw: current.rawAnalysis, analysis: restored)) {
      return _LeftoverUndo.leftAlone;
    }
    return safeNumber(restored['total_calories']) >
            safeNumber(current.meal.analysis['total_calories'])
        ? _LeftoverUndo.cutUndone
        : _LeftoverUndo.updateUndone;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: PageTitle(context.l10n.addPhotosTitle)),
      // Not with the overlay, which says the same about its own photo.
      bottomNavigationBar: PickedPhotosBar.isNeeded(_line) && !_analyzing
          ? PickedPhotosBar(
              line: _line,
              onRetry: _retry,
              onFix: _fix,
              onUseLighter: _retry,
              onView: _view)
          : null,
      body: Stack(
        children: [
          FutureBuilder<List<RecentAsset>>(
            future: _assets,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const LoadingState();
              }
              if (snap.hasError) {
                // The user reads one translated sentence and can list the
                // library again; the error (a PlatformException, English)
                // is for the debug log only, and its type is enough there.
                final error = snap.error;
                if (!identical(error, _loggedLoadError)) {
                  _loggedLoadError = error;
                  debugPrint('Recent photos could not be listed: '
                      '${error.runtimeType}');
                }
                return Center(
                  child: InlineError(
                    key: const Key('addPhotosLoadError'),
                    message: context.l10n.addPhotosLoadFailed,
                    // A block: setState refuses a callback that returns
                    // the Future.
                    onRetry: () => setState(() {
                      _assets = _load();
                    }),
                    retryKey: const Key('addPhotosRetry'),
                  ),
                );
              }
              final photos = _photos;
              if ((_pickerOnly || _pickerRow) && photos.isEmpty) {
                return _pickerPage(context);
              }
              if (_permissionDenied) {
                return PhotosDeniedNote(
                    textKey: const Key('photoPermissionDenied'),
                    settingsKey: const Key('openSystemSettings'),
                    openSystemSettings: widget.services.openSystemSettings);
              }
              if (photos.isEmpty) {
                if (_limited) {
                  return SingleChildScrollView(child: _limitedNote(context));
                }
                return EmptyState(
                    icon: Icons.photo_library_rounded,
                    title: context.l10n.addNoPhotos);
              }
              // At large text the tip and the bar left the photos no room.
              final tipLast = isLargeText(context);
              final header = <Widget>[
                if (_limited) _limitedNote(context),
                if (_pickerRow || _pickerOnly)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: _pickerButton(context)),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      context.l10n.addPhotosHint,
                      key: const Key('addPhotosHint'),
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(color: context.colors.label),
                    ),
                  ),
                ),
                if (!tipLast) _tip(context),
              ];
              // One scroll for the page: with a "selected photos" grant the
              // note and the tip take a whole screen at large text, and the
              // photos follow under them.
              return NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: CustomScrollView(
                  key: const Key('addPhotoScroll'),
                  slivers: [
                    SliverToBoxAdapter(child: Column(children: header)),
                    SliverPadding(
                      // The last row scrolls clear of a 3-button bar
                      // (scrollEndInset).
                      padding: EdgeInsets.fromLTRB(
                          8, 8, 8, tipLast ? 0 : scrollEndInset(context, 8)),
                      sliver: SliverPhotoDays(
                        takenAt: [for (final p in photos) p.createdAt],
                        now: _now,
                        photo: _photoTile,
                      ),
                    ),
                    if (tipLast)
                      SliverPadding(
                        padding: EdgeInsets.only(
                            bottom: scrollEndInset(context, 4)),
                        sliver: SliverToBoxAdapter(child: _tip(context)),
                      ),
                  ],
                ),
              );
            },
          ),
          if (_analyzing)
            // Live region inside: a slow round-trip is otherwise silent
            // to a screen reader until the result.
            AnalyzingOverlay(
              label: context.l10n.analyzing,
              labelKey: const Key('photoAnalyzingText'),
              spinnerKey: const Key('photoAnalyzing'),
              picture: PickedPhotoView(bytes: _shown, height: 200),
              note: context.l10n.analyzingLeaveNote,
            ),
          if (_reading)
            ColoredBox(
                color: context.colors.scrim, child: const LoadingState()),
        ],
      ),
    );
  }

  /// Portion accuracy is the model's weakest link, and a scale reference in
  /// frame is the cheapest fix the USER controls.
  Widget _tip(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Row(
        key: const Key('scaleReferenceTip'),
        // Top-aligned: at large text the tip wraps to several lines and a
        // centred icon floated beside the middle.
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.s2),
            child: Icon(Icons.straighten, size: 16, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.l10n.addPhotosTip,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }

  /// Photo [i] of the grid.
  Widget _photoTile(BuildContext context, int i) {
    final l = context.l10n;
    final photo = _photos[i];
    final state = _line.stateOf(photo.id);
    final mark = state == PickedPhotoState.stopped
        ? PhotoMarkKind.failed
        : _markOf(photo.id)?.kind;
    // A number on it: a tap takes it out of the line.
    final (badge, said) = switch (state) {
      PickedPhotoState.checking => (null, l.analyzing),
      PickedPhotoState.arriving || PickedPhotoState.waiting => (
          PhotoPlaceBadge(_line.placeOf(photo.id)),
          l.pickedPhotoWaiting
        ),
      PickedPhotoState.stopped || null => mark == null
          ? (null, null)
          : (PhotoMarkBadge(mark), photoMarkLabel(l, mark)),
    };
    final checking = state == PickedPhotoState.checking;
    final hasTurn = checking || state == PickedPhotoState.arriving;
    return GestureDetector(
      key: Key('recentPhoto$i'),
      onTap: _analyzing || checking ? null : () => _tap(photo),
      // VoiceOver/TalkBack read thirty identical unlabeled 'image's — no
      // way to find the photo of a given meal. Position + shot time name
      // the cell; the label sits INSIDE the gesture widget so the tap
      // action stays on the same node, and covers the placeholder too.
      child: Semantics(
        image: true,
        button: true,
        label: photoTileLabel(context,
            index: i,
            total: _photos.length,
            takenAt: photo.createdAt,
            now: _now,
            state: said),
        child: ExcludeSemantics(
          child: Stack(
            fit: StackFit.expand,
            children: [
              FutureBuilder<Uint8List?>(
                // New photos move the others along: a tile shows no other
                // photo's picture while its own is read.
                key: ValueKey(photo.id),
                future: _thumbFor(photo.id),
                builder: (context, snap) {
                  final bytes = snap.data;
                  final placeholder = ColoredBox(color: context.colors.fill);
                  if (bytes == null || bytes.isEmpty) return placeholder;
                  // The bytes are already a bounded PhotoKit thumbnail,
                  // never the 12 MP original: a cacheWidth cap would only
                  // re-soften it (U28). Bytes that do not decode keep the
                  // placeholder.
                  return Image.memory(bytes,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => placeholder);
                },
              ),
              if (hasTurn) const PhotoCheckingVeil(),
              if (badge != null)
                Positioned(
                  right: AppSpace.s4,
                  bottom: AppSpace.s4,
                  child: badge,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What follows the meal a photo already is.
enum _Next {
  /// Nothing: the user goes on among the photos.
  stay,

  /// The photo is picked, as one without a mark is.
  pick,

  /// It is picked as a meal of its own.
  pickApart,
}

/// What a photo of the grid came to, with the note for one that was logged
/// for today ([_AddPhotoScreenState._oldPhotoNote]), and whether it was
/// picked as a meal of its own.
typedef _Answer = ({PhotoOutcome outcome, String? note, bool apart});

/// Top padding for the Describe and Fix pages: a field's floating label
/// sits on its top border, half above the field, and at the largest text
/// sizes that half (about 20 pt at AX5) is more than the usual 16-pt
/// padding, so the scroll view clipped the label's top.
double _topInset(BuildContext context) =>
    isLargeText(context) ? AppSpace.s24 : AppSpace.gutter;

/// Describe-a-meal entry: free text (any language), put in the line of
/// described meals (ui/described_meals.dart). The page closes at once: the
/// estimate goes on behind it, and the meal comes into the day's list by
/// itself (owner, 2026-12-22; until then the user waited here and saw the
/// estimate before it was saved).
///
/// Nobody looks at the meal before it is logged, so what its words say of the
/// day ("yesterday I had ramen for dinner", core/meal_when.dart) is shown
/// here while they are typed, beside the day the page would log it on
/// ([MealDayChoice]). The meal goes on the one that is chosen there, and only
/// what the page shows is applied.
class AddTextScreen extends StatefulWidget {
  final DescribedMeals line;

  /// For the AI consent before the text leaves the phone (with today's
  /// date only: describeMeal sends no other meals). Required, so a call site
  /// cannot drop the question silently (a merge keeping another branch's
  /// constructor call fails to compile instead); tests that are about
  /// something else pass a FakeSettings, which allows every recipient.
  final SettingsStore settings;

  /// The day of the page this was opened from ('YYYY-MM-DD'), which the meal
  /// is logged on; null from Today's button: today, or the day of the words
  /// put back. It is not part of what is sent.
  final String? initialDate;

  /// The clock that says which day is today; null is the device's (tests
  /// inject).
  final DateTime Function()? now;

  /// Keeps what is typed while the user is in another app, where the phone
  /// may close this one. Null keeps nothing (tests about something else).
  final DescribeDraft? draft;

  /// A description of [line] that could not be estimated, to change its words
  /// and send it again ([editDescription]). It keeps its day and time, unless
  /// the changed words name others. Null: a new one.
  final DescribedMeal? edit;
  const AddTextScreen(
      {super.key,
      required this.line,
      required this.settings,
      this.initialDate,
      this.now,
      this.draft,
      this.edit});

  @override
  State<AddTextScreen> createState() => _AddTextScreenState();
}

/// Opens the words of [entry], which could not be estimated, to be changed
/// and sent again. Back leaves it in [line] as it is.
Future<void> editDescription(
        BuildContext context, DescribedMeals line, DescribedMeal entry,
        {DateTime Function()? now}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AddTextScreen(
            line: line, settings: line.settings, edit: entry, now: now)));

class _AddTextScreenState extends State<AddTextScreen>
    with WidgetsBindingObserver {
  late final TextEditingController _controller =
      TextEditingController(text: widget.edit?.text);

  /// The text is in line: the page is on its way out.
  bool _sent = false;
  bool _askingConsent = false;
  String? _error;

  /// On the error note, to scroll it into view (A15).
  final GlobalKey _errorKey = GlobalKey();

  /// Text typed and not sent (Android push): back asks before it drops it.
  bool get _typed {
    final text = _controller.text.trim();
    return !_sent && text.isNotEmpty && text != widget.edit?.text;
  }

  bool _shownTyped = false;

  /// The day and the clock of the words in the field, from when the user
  /// first left the app over them: last night's are still last night's in
  /// the morning. Null for words typed since.
  String? _wordsDay;
  String? _wordsTime;

  /// When the words in the field were begun, or the day they name was typed:
  /// "yesterday" is counted from then, also once it is past midnight, or the
  /// next morning.
  DateTime? _begun;

  /// What the words say of when the meal was eaten.
  MealWhen _said = const MealWhen();

  /// Of the day they name and the page's own, the one the user did not want;
  /// or [_then] or [_atOnce], the one the user chose where they name an earlier
  /// time of the day.
  String? _setBack;
  static const _then = 'then', _atOnce = 'now';

  /// The field before its last change.
  late TextEditingValue _before;

  /// Words of another day are kept, which this page does not show: they
  /// stay for that day's page and for Today's button.
  bool _othersKept = false;

  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    if (widget.edit case final edit?) _readEdit(edit);
    _before = _controller.value;
    _controller.addListener(() {
      _readWords();
      if (mounted && _typed != _shownTyped) setState(() {});
    });
    WidgetsBinding.instance.addObserver(this);
    unawaited(_putBack());
  }

  /// The words of [edit] are those of the moment they were sent, and it has
  /// the day the page showed then: the one they name, or its own.
  void _readEdit(DescribedMeal edit) {
    final at = DateTime.parse(edit.at);
    _begun = at;
    _said = mealWhen(edit.text, at);
    if (_said.day != edit.day) {
      _setBack = _said.day;
    } else if (!_said.sure && edit.day != edit.own.day) {
      _setBack = edit.own.day;
    }
    if (_said.earlier != null) {
      final sentNow = (day: edit.day, time: edit.time) == edit.own;
      _setBack = sentNow == !_said.earlierSure
          ? null
          : sentNow
              ? _atOnce
              : _then;
    }
  }

  /// Reads the words again after a change. Those that were all deleted, or
  /// typed over in one go, take their day with them: what is typed instead is
  /// another meal.
  void _readWords() {
    final before = _before;
    final now = _before = _controller.value;
    if (now.text == before.text) return;
    final day = _wordsDay;
    if (now.text.trim().isEmpty ||
        (before.selection.isValid &&
            before.selection.textInside(before.text) == before.text)) {
      _wordsDay = _wordsTime = _setBack = null;
      _begun = null;
    }
    var said = mealWhen(now.text, _begun ??= _now());
    if (said.day != null && said.day != _said.day) {
      said = mealWhen(now.text, _begun = _now());
    }
    if (said == _said && said.day == null && day == _wordsDay) return;
    setState(() => _said = said); // what names the day
  }

  /// The words kept when the phone closed the app, unless the user has
  /// typed something since, or this is the page of another day.
  Future<void> _putBack() async {
    final kept = await widget.draft?.words();
    if (kept == null || !mounted) return;
    final page = widget.initialDate;
    if (page != null && kept.day != null && kept.day != page) {
      _othersKept = true;
      return;
    }
    if (_controller.text.isNotEmpty) return;
    final begun = kept.begun ?? _now();
    // No change of the user's: they are read here.
    _controller.value = _before = TextEditingValue(
        text: kept.text,
        selection: TextSelection.collapsed(offset: kept.text.length));
    setState(() {
      _wordsDay = kept.day;
      _wordsTime = kept.time;
      _begun = begun;
      _said = mealWhen(kept.text, begun);
      _setBack = kept.setBack;
    });
  }

  /// Out of view, the app can be closed at any moment. Both phones report
  /// hidden on the way out, before paused.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() {}); // it may be another day: the line that names the meal's
    }
    if (state != AppLifecycleState.hidden) return;
    // Popped: the words are in line, or were discarded.
    if (_popped) return;
    final text = _controller.text;
    final edit = widget.edit;
    if (edit != null) {
      final goes = _goes;
      return widget.line
          .keepEdit(edit, text, day: goes.day, time: goes.time);
    }
    if (text.trim().isNotEmpty) {
      _othersKept = false; // these take their place
      final now = _now();
      _wordsDay ??= widget.initialDate ?? isoDate(now);
      _wordsTime ??= formatClock(now);
    } else if (_othersKept) {
      return;
    }
    unawaited(widget.draft?.keep(text,
        day: _wordsDay, time: _wordsTime, begun: _begun, setBack: _setBack));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // The user has left: sent, discarded or empty, nothing to put back.
    if (widget.edit case final edit?) widget.line.keepEdit(edit, null);
    if (!_othersKept) unawaited(widget.draft?.delete());
    _controller.dispose();
    super.dispose();
  }

  /// The error is inserted where the button was, which with the keyboard
  /// up (and more so at large text) is under the keyboard: only its first
  /// words showed (A15). Scroll its top into view; the scroll clamps, so a
  /// short error on a page that fits moves nothing. Focus stays put — the
  /// fix is often to edit the text.
  void _revealError() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _errorKey.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(target,
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.curve);
    });
  }

  /// Popped and still mounted for its exit transition (300–500 ms): the
  /// user has left (h1213 r3life-2, AddPhotoScreen's twin). Read only while
  /// [mounted].
  bool get _popped => !(ModalRoute.of(context)?.isActive ?? true);

  /// The day and the clock of the meal when its words name none: those of the
  /// page, of words left in the field earlier, or now.
  ({String day, String time}) get _own {
    if (widget.edit case final edit?) return edit.own;
    final now = _now();
    return (
      day: widget.initialDate ?? _wordsDay ?? isoDate(now),
      time: _wordsTime ?? formatClock(now),
    );
  }

  /// The day the words name, when it is another one than [_own]. On the page
  /// of a past day "yesterday" may be counted from today or from that day:
  /// the page's day stays.
  String? get _named {
    final day = _said.day, begun = _begun, own = _own.day;
    if (day == null || begun == null || day == own) return null;
    final pastDaysPage = (widget.initialDate != null || widget.edit != null) &&
        own.compareTo(isoDate(begun)) < 0;
    return _said.counted && pastDaysPage ? null : day;
  }

  /// The time earlier on the day the words were typed on that they name ("an
  /// apple at 3 pm", in the evening), when it is over an hour before that; the
  /// usual time of a meal only when it is over two: "dinner: steak" at 8:15 PM
  /// may well be now. Told from then on, not from now: what is sent is what
  /// the page shows.
  ({String day, String time})? get _earlier {
    final minute = _said.earlier, begun = _begun;
    if (minute == null || begun == null || _named != null) return null;
    final day = isoDate(begun);
    // Past midnight the page's own day is the next one.
    final ownDay = widget.edit == null &&
        widget.initialDate == null &&
        _wordsDay == null;
    if (!ownDay && _own.day != day) return null;
    if (begun.hour * 60 + begun.minute - minute <=
        (_said.earlierClock ? 60 : 120)) {
      return null;
    }
    return (day: day, time: formatClock(DateTime(2000, 1, 1, 0, minute)));
  }

  /// [_earlier], when the meal is logged at that time.
  ({String day, String time})? get _chosenEarlier =>
      (_said.earlierSure ? _setBack != _atOnce : _setBack == _then)
          ? _earlier
          : null;

  /// What the meal is logged with, as the page shows it.
  ({String day, String time}) get _goes {
    if (_chosenEarlier case final earlier?) return earlier;
    final goes = _goesOn(_day);
    return (day: goes.day, time: goes.time);
  }

  /// The day the meal is logged on, as the page shows it.
  String get _day {
    if (_chosenEarlier case final earlier?) return earlier.day;
    final named = _named;
    if (named == null || named == _setBack) return _own.day;
    // One in doubt is only offered.
    return _said.sure || _own.day == _setBack ? named : _own.day;
  }

  /// The times of the meals of [day] in the words, when they name more than
  /// one: each of them gets its own, as the line reads them from the moment it
  /// has for the words (described_meals.dart).
  /// Read once for all that a frame asks of them: long words take a while.
  List<int> _mealsOn(String day) {
    final text = _controller.text, edit = widget.edit;
    final typed = edit != null && text.trim() == edit.text ? edit.typedAt : _now();
    final at =
        DateTime(typed.year, typed.month, typed.day, typed.hour, typed.minute);
    if (_mealsReadOf != text) _mealsRead.clear();
    _mealsReadOf = text;
    return _mealsRead[(day, at)] ??= mealTimes(text, day: day, at: at);
  }

  final Map<(String day, DateTime at), List<int>> _mealsRead = {};
  String? _mealsReadOf;

  /// What the meal is logged with on [day]. For another day than today, or
  /// than the one the words were typed on, the clock is the one they say
  /// ("for dinner"), and the page shows it.
  ({String day, String time, bool said}) _goesOn(String day) {
    final begun = _begun;
    final minute = _said.minute ?? _mealsOn(day).firstOrNull;
    return minute == null ||
            begun == null ||
            day == isoDate(begun) ||
            otherDay(day, _now()) == null
        ? (day: day, time: _own.time, said: false)
        : (
            day: day,
            time: formatClock(DateTime(2000, 1, 1, 0, minute)),
            said: true
          );
  }

  /// [day] as the page names it, with the clock that its words give the meal;
  /// beside a choice of days, with the one it gets on another day than today.
  /// [at]: with that clock.
  String _nameOf(String day, {bool inSentence = false, String? at}) {
    final l = context.l10n;
    final now = _now();
    final goes = _goesOn(day);
    final clock = at ??
        (goes.said || _named != null && otherDay(day, now) != null
            ? goes.time
            : null);
    final name = !inSentence && day == isoDate(addCalendarDays(now, -1))
        ? l.describeYesterday(AppFormats.shortDate(context, day, now: now))
        : dayTitle(context, day, now);
    if (clock == null) return name;
    final meals = [
      for (final minute in goes.said || at != null ? _mealsOn(day) : <int>[])
        formatClock(DateTime(2000, 1, 1, 0, minute)),
    ];
    return l.describeDayTime(
        name,
        meals.firstOrNull != clock
            ? context.clock(clock)
            : [for (final time in meals) context.clock(time)]
                .join(l.localeName.startsWith('zh') ? '、' : ', '));
  }

  /// "Will be logged on Thursday, Dec 24, 7:00 PM."
  String _goesOnLine(String day, {String? at}) =>
      context.l10n.describeOnDay(_nameOf(day, inSentence: true, at: at));

  /// The earlier time the words name, and the page's own.
  Widget _timeChoice(({String day, String time}) earlier) {
    final own = _own, on = _chosenEarlier != null;
    final isNow = widget.edit == null &&
        _wordsTime == null &&
        otherDay(own.day, _now()) == null;
    return MealDayChoice(
      days: [
        (day: _then, label: _nameOf(earlier.day, at: earlier.time)),
        (
          day: _atOnce,
          label: isNow
              ? context.l10n.describeNow
              : _nameOf(own.day, at: own.time)
        ),
      ],
      selected: on ? _then : _atOnce,
      said: on
          ? _goesOnLine(earlier.day, at: earlier.time)
          : isNow
              ? context.l10n.describeOnToday
              : _goesOnLine(own.day, at: own.time),
      several: _mealsOn(earlier.day).isNotEmpty,
      onSelected: (chosen) => setState(() => _setBack = chosen),
    );
  }

  /// Puts the words in line and closes the page: nothing is waited for here.
  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sent || _askingConsent) return;
    // With no key, or past the day's limit, nothing could be sent: said
    // here, while the words are still in front of the user.
    final refusal = widget.line.refusal();
    if (refusal != null) {
      setState(() => _error = refusal);
      _revealError();
      return;
    }
    // App Store 5.1.2(i): the description (and today's date — describeMeal
    // sends no other meals) goes to the AI — permission for this recipient
    // first.
    _askingConsent = true;
    final allowed = await ensureAiConsent(context, widget.settings);
    _askingConsent = false;
    if (!allowed || !mounted || _popped || _sent) return;
    setState(() {
      _sent = true;
      _error = null;
    });
    final edit = widget.edit;
    final goes = _goes;
    if (edit == null) {
      widget.line.add(text, day: goes.day, time: goes.time, own: _own);
    } else {
      widget.line.replace(edit, text, day: goes.day, time: goes.time);
    }
    closeOwnRoute(context);
  }

  /// The day the words name and the page's own, to choose from; nothing when
  /// they name none. Or the two times of one day.
  Widget _dayChoice(BuildContext context) {
    final named = _named, own = _own.day, day = _day, earlier = _earlier;
    final choice = named == null
        ? earlier == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.only(
                    top: AppSpace.s12, bottom: AppSpace.s4),
                child: _timeChoice(earlier),
              )
        : Padding(
            padding: const EdgeInsets.only(
                top: AppSpace.s12, bottom: AppSpace.s4),
            child: MealDayChoice(
              days: [
                for (final day in [named, own])
                  (day: day, label: _nameOf(day)),
              ],
              selected: day,
              several: _mealsOn(named).isNotEmpty,
              said: otherDay(day, _now()) == null
                  ? context.l10n.describeOnToday
                  : _goesOnLine(day),
              onSelected: (day) => setState(() => _setBack = day != named
                  ? named
                  : _said.sure
                      ? null
                      : own),
            ),
          );
    // What is under it slides instead of jumping (described_meals_rows.dart).
    final duration = AppMotion.of(context, AppMotion.standard);
    if (duration == Duration.zero) return choice;
    return AnimatedSize(
      duration: duration,
      curve: AppMotion.curve,
      alignment: Alignment.topCenter,
      child: choice,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = _error;
    final day = otherDay(_day, _now());
    final small = theme.textTheme.bodySmall
        ?.copyWith(color: context.colors.secondaryLabel);
    _shownTyped = _typed;
    return Scaffold(
      appBar: AppBar(title: PageTitle(context.l10n.describeTitle)),
      // SCROLLABLE: the field is autofocused (keyboard up on entry) and the
      // inline messages can run several lines — the quota-pause refusal is
      // four paragraphs. In a fixed Column that pushed the primary button
      // off-screen, where it is not even hit-testable (measured at 390x844
      // and smaller by the review probes).
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(AppSpace.gutter, _topInset(context),
            AppSpace.gutter, scrollEndInset(context, AppSpace.gutter)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Holds this route's pop while typed text would be lost (no
            // size of its own: the guard is for the whole screen).
            DiscardChangesGuard(
                dirty: _shownTyped, child: const SizedBox.shrink()),
            TextField(
              key: const Key('addTextField'),
              controller: _controller,
              maxLines: 4,
              // Scrolls inside itself only once its text runs past its
              // lines; until then a drag from it scrolls the page (iOS).
              scrollPhysics: const OverflowScrollPhysics(),
              autofocus: true,
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                label: fieldLabel(context.l10n.describeLabel),
                hintText: context.l10n.describeHint,
              ),
            ),
            _dayChoice(context),
            const SizedBox(height: AppSpace.s8),
            Text(
                day == null
                    ? context.l10n.describeHelp
                    : context.l10n.describeHelpOtherDay,
                key: const Key('addTextHelp'),
                style: small),
            if (day != null && _named == null && _earlier == null) ...[
              const SizedBox(height: AppSpace.s8),
              unitText(context.l10n, _goesOnLine(day),
                  key: const Key('addTextDay'), style: small),
            ],
            if (error != null) ...[
              const SizedBox(height: AppSpace.s12),
              ReplyNote(
                key: _errorKey,
                message: error,
                textKey: const Key('addTextError'),
              ),
            ],
            const SizedBox(height: AppSpace.s16),
            FilledButton.icon(
              key: const Key('addTextSend'),
              onPressed: _sent ? null : _send,
              icon: const Icon(Icons.auto_awesome),
              label: Text(context.l10n.describeEstimate),
            ),
          ],
        ),
      ),
    );
  }
}

/// How [_AddPhotoScreenState._undoLeftover] ended: the meal back as it
/// was before the photo, with calories put back ([cutUndone]) or not
/// ([updateUndone]), or left as it is (changed or deleted since).
enum _LeftoverUndo { cutUndone, updateUndone, leftAlone }

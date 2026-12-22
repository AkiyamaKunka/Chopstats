/// Add flow (FAB): pick a recent photo (grid → analyzing spinner → meal
/// card, spec §2.3/§3/§6 pipeline with deliberate=true), or DESCRIBE a meal
/// in free text (NlExecutor.describeMeal → estimate → the meal editor as a
/// preview → insert), enter numbers manually, or FIX/delete a logged meal
/// (FixMealScreen → handleText, spec §4). Since 2026-07-31 this sheet is
/// the ONE owner of every meal action — the Today chat bar is gone. The +
/// of a day in History opens it for that day, with the ways in that log on
/// a day.
library;

import 'dart:async' show unawaited;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../core/app_channel.dart' show photoLibraryInBuild;
import '../../core/coerce.dart' show isoDate, otherDay, safeNumber;
import '../../core/contracts.dart';
import '../../core/shared_generated.dart' show SharedConstants;
import '../../core/leftover_logic.dart' show revertedLeftover;
import '../../core/outcome_kind.dart';
import '../../services/analyzer/api_key_chars.dart'
    show isApiKeyUnsendableMessage;
import '../../services/analyzer/platform_decode.dart';
import '../../services/describe_draft.dart';
import '../../services/photo/filename_dates.dart' show capturedAtForDay;
import '../../services/photo/system_photo_picker.dart';
import '../../services/report/notification_permission.dart'
    show holdNotificationAsk;
import '../ai_consent.dart';
import '../ai_setup.dart';
import '../outcome_text.dart';
import '../overflow_scroll_physics.dart';
import '../own_route.dart';
import '../photo_pipeline.dart';
import '../l10n.dart';
import '../unit_text.dart';
import '../large_text.dart';
import '../meal_reveal.dart' show MealReveal, revealForMeal;
import '../theme/app_dialog.dart';
import '../theme/tokens.dart';
import '../widgets/discard_guard.dart';
import '../widgets/grouped.dart';
import '../widgets/meal_result_sheet.dart';
import '../widgets/picked_photo_view.dart';
import '../widgets/reply_note.dart';
import '../widgets/states.dart';
import 'day_detail_screen.dart' show dayTitle;
import 'fix_meal_screen.dart';
import 'leftover_flow.dart';
import 'meal_editor_screen.dart';
import 'usual_foods_screen.dart';
import '../services.dart';
import '../widgets/small_spinner.dart';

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
/// Returns the ids of the meals logged from here, or cut by leftovers, in
/// order: the page of [day] rings the last one it has. Without a photo's
/// meal of another day, which the app goes to by itself.
Future<List<int>> openAddFlow(BuildContext context, UiServices services,
    {String? day,
    DateTime Function()? now,
    Future<void> Function()? onChanged}) async {
  final at = (now ?? DateTime.now)();
  final other = otherDay(day, at);
  // Native-ized in loop cycle 2 (interaction lens #1): drag handle, a
  // title, and the same grouped-row language as Settings — the sheet is
  // the app's single logging entry point and looked stock-Material.
  // Run 7: the shared grouped sheet (title2 heading, #1C1C1E sheet with
  // #2C2C2E cells in dark mode, where the hand-passed page colour put
  // #1C1C1E cells on black) and badge roles that say what each row is:
  // the brand for photos, grey for the plain ways in, indigo for Fix —
  // fixing a meal is not a fault, so not red.
  final choice = await showGroupedSheet<String>(
    context,
    title: other == null
        ? context.l10n.addSheetTitle
        : context.l10n.addSheetDayTitle(dayTitle(context, other, at)),
    // Scrolls inside the sheet since the 5th tile (leftovers, 2026-08-05):
    // on a short viewport the fixed Column overflowed instead of scrolling.
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
            if (services.usualFoods != null) usualFoodsRow(ctx),
            if (other == null)
              GroupedRow(
                key: const Key('addLeftover'),
                icon: Icons.restaurant_outlined,
                iconColor: Theme.of(ctx).colorScheme.secondary,
                title: ctx.l10n.addLeftover,
                value: ctx.l10n.addLeftoverNote,
                onTap: () => Navigator.of(ctx).pop('leftover'),
              ),
            GroupedRow(
              key: const Key('addFromText'),
              icon: Icons.edit_note,
              iconColor: Theme.of(ctx).colorScheme.secondary,
              title: ctx.l10n.addDescribe,
              value: ctx.l10n.addDescribeNote,
              onTap: () => Navigator.of(ctx).pop('text'),
            ),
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
        // actions, adding and fixing alike.
        if (other == null)
          GroupedSection(
            footer: ctx.l10n.addFixFooter,
            children: [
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
  if (!context.mounted) return const [];
  // The meals logged from here, in order; a photo that was analyzed goes to
  // its meal by itself (AddPhotoScreen).
  final logged = <int>[];
  final taken = services.mealReveals?.taken;
  // Completes once the editor opened from here has left the screen.
  Future<void>? editorGone;
  if (choice == 'photos') {
    // Android: the system Photo Picker (Play's photo policy); null on iOS.
    // A write that lands after Back (the undo of a wrong leftover verdict,
    // the deduction) comes after the reload below, so it reloads again.
    final left = Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AddPhotoScreen(
            services: services,
            onLogged: logged.add,
            systemPicker: platformSystemPhotoPicker(),
            onChangedAfterClose: onChanged,
            day: day)));
    // The meal is saved, and its signal sent, before the result is on
    // screen: Android's notifications question waits for Today, where the
    // reload below sends the signal again.
    await holdNotificationAsk(until: left);
  } else if (choice == 'leftover') {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => LeftoverScreen(
            services: services,
            onDeducted: logged.add,
            systemPicker: platformSystemPhotoPicker(),
            onChangedAfterClose: onChanged)));
  } else if (choice == 'text') {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AddTextScreen(
            executor: services.executor,
            onLogged: logged.add,
            dao: services.dao,
            settings: services.settings,
            draft: services.describeDraft,
            initialDate: day,
            now: now)));
  } else if (choice == 'usual') {
    // Logged again with saved numbers: no model, so no AI consent.
    await Navigator.of(context).push(MaterialPageRoute<void>(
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
            inUse: services.mealInUse,
            // A fix sent and left with Back lands after the reload below.
            onChangedAfterClose: onChanged)));
  } else {
    return logged;
  }
  await _showLogged(services, logged, editorGone, day, taken);
  await onChanged?.call();
  return logged;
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

/// Recent-photos grid → tap → analyzing spinner → result card. On Android
/// without full photo access: the system Photo Picker → the same spinner
/// and card.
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

  /// The day of the History page this was opened from ('YYYY-MM-DD'); null
  /// from Today's button. A photo goes under the day it was taken; this one
  /// counts only where the photo has no date the app believes
  /// ([capturedAtForDay]).
  final String? day;
  const AddPhotoScreen(
      {super.key,
      required this.services,
      this.onLogged,
      this.systemPicker,
      this.onChangedAfterClose,
      this.day});

  @override
  State<AddPhotoScreen> createState() => _AddPhotoScreenState();
}

class _AddPhotoScreenState extends State<AddPhotoScreen>
    with IgnoresOpeningTap {
  late Future<List<RecentAsset>> _assets;
  bool _analyzing = false;

  /// The photo on the overlay while [_analyzing]: the library's, by its id,
  /// or the bytes of one with no id (Android's system picker).
  ({String assetId, Uint8List? bytes}) _shown = (assetId: '', bytes: null);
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

  /// One photo at a time, from the grid or the picker: a grid tap while
  /// the picker was opening ran a second analysis beside the picked
  /// photo's, two dialogs stacked (review 2026-11-13).
  bool get _busy => _analyzing || _askingConsent || _picking || _settingUp;

  @override
  void initState() {
    super.initState();
    _assets = _load();
  }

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
      return widget.services.picker.recentAssets();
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
    return widget.services.picker.recentAssets();
  }

  /// Says why photos are missing and where to grant the rest. Shown above
  /// the grid AND in place of "no recent photos": a limited grant with
  /// nothing selected is not an empty camera roll.
  Widget _limitedNote(BuildContext context) {
    final open = widget.services.openSystemSettings;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        key: const Key('addPhotosLimited'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.photo_library_outlined, size: 16, color: muted),
          const SizedBox(width: 8),
          // Button UNDER the text, not beside it: at large text sizes a
          // side-by-side button would squeeze the sentence to nothing.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.addPhotosLimited,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: muted),
                ),
                if (open != null)
                  TextButton(
                    key: const Key('addPhotosLimitedSettings'),
                    style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact),
                    onPressed: () => open(),
                    child: Text(context.l10n.openSystemSettings),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<Uint8List?> _thumbFor(String assetId) => _thumbs.putIfAbsent(
      assetId, () => widget.services.picker.thumbnail(assetId));

  /// Set while the AI consent dialog is up: a second tap in the same frame
  /// must not open a second one (the same race [_analyzing] guards).
  bool _askingConsent = false;

  Future<void> _pick(RecentAsset asset) async {
    // Guard BEFORE the async gap: onTap reads _analyzing from the last
    // BUILD, so two taps in the same frame both pass that check and run
    // two analyses — two model calls, two ledger reservations, for one
    // meal (review 2026-07-31).
    if (_busy || opening) return;
    // App Store 5.1.2(i): permission for this AI recipient before the
    // photo's bytes are even read. Without the spinner: an animating
    // overlay behind a dialog never settles.
    _askingConsent = true;
    final allowed = await ensureAiConsent(context, widget.services.settings);
    _askingConsent = false;
    if (!allowed || !mounted || _analyzing) return;
    setState(() {
      _analyzing = true;
      _shown = (assetId: asset.id, bytes: null);
    });
    // The overlay says that the user can go back, and an original still in
    // iCloud takes seconds to arrive: the photo goes on when this screen is
    // closed, so what the message below needs is taken now.
    final messenger = ScaffoldMessenger.of(context);
    final unreadable = context.l10n.addPhotoUnreadable;
    IntakePhoto? deliberate;
    try {
      // ORIGINAL bytes for THIS photo only — md5 identity (§6.2) needs the
      // original, but only the chosen one.
      deliberate = await widget.services.picker.loadOriginal(asset);
    } catch (_) {} // unreadable, and the overlay must not stay up
    if (deliberate == null) {
      if (mounted) setState(() => _analyzing = false);
      messenger.showSnackBar(SnackBar(content: Text(unreadable)));
      return;
    }
    await _analyze(deliberate);
  }

  /// The AI consent, then the system picker, then the same analysis as a
  /// grid tap. [leaveOnCancel]: opened by the screen itself, so Not now or
  /// a cancelled pick closes it — there is nothing else on it to do.
  Future<void> _openSystemPicker({required bool leaveOnCancel}) async {
    final system = widget.systemPicker;
    if (system == null || !mounted || _busy) return;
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
      pick = await system.pick(max: 1, forLog: true);
    } finally {
      _picking = false;
    }
    // Nothing else can have started meanwhile ([_busy]); checked again so
    // a second analysis can never run beside one.
    if (!mounted || _busy) return;
    switch (pick.status) {
      case SystemPickStatus.unavailable:
        // No library request here: on the Play build it could only fail.
        // Over the grid the page note is not on screen: a snackbar says it.
        setState(() => _pickerUnavailable = true);
        if (_pickerRow) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(context.l10n.addPickerUnavailable)));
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
    if (pick.photos.isEmpty) {
      if (pick.tooBig + pick.failed > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.addPhotoUnreadable)));
      } else if (leaveOnCancel) {
        _leave(); // nothing chosen: a cancel
      }
      return;
    }
    await _analyze(pick.photos.first);
  }

  /// Closes this screen (never the route under it: maybePop leaves a lone
  /// root route alone).
  void _leave() => Navigator.of(context).maybePop();

  /// "Choose from all photos…": the picker on request.
  Widget _pickerButton(BuildContext context) => FilledButton.tonalIcon(
        key: const Key('addChooseAllPhotos'),
        onPressed: _analyzing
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
                    context.l10n.addPickerNote,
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
  void _sayWhenGone(PhotoOutcome outcome) {
    try {
      widget.services.announceOutcome?.call(pickedOutcomeToSay(outcome));
    } catch (_) {}
  }

  /// [notLeftovers]: the user said so of this photo, taken for an earlier
  /// meal's leftovers ([_undoLeftover]). It is sent as a meal of its own.
  Future<void> _analyze(IntakePhoto picked,
      {bool notLeftovers = false}) async {
    // Up already for a grid photo, whose screen may be gone by now ([_pick]).
    if (!_analyzing) {
      setState(() {
        _analyzing = true;
        _shown = (
          assetId: picked.assetId,
          bytes: picked.assetId.isEmpty ? picked.bytes : null
        );
      });
    }
    picked = _datedForPage(picked);
    // This screen answers for the photo, so the pipeline's snackbar does
    // not repeat it behind the answer. A Retry hands in the same object.
    final deliberate = (notLeftovers ? picked.asSeparateMeal() : picked)
        .withCallerAnnouncing();
    // Through the APP'S ONE pipeline (services.processPhoto → enqueue), not
    // a private instance: a second analyzer call concurrent with the
    // watcher self-inflicts rate limits and doubles resident photo bytes.
    final process = widget.services.processPhoto;
    final outcome = process != null
        ? await process(deliberate)
        : await PhotoPipeline(
                dao: widget.services.dao, analyzer: widget.services.analyzer)
            .process(deliberate);
    if (notLeftovers && outcome.retryable) await _keepFromScan(deliberate);
    // Popped and still mounted for the exit transition counts as gone:
    // the dialog came up over Today with buttons that did nothing once
    // the screen was disposed (h1212 race-2).
    if (!mounted || _popped) {
      _sayWhenGone(outcome);
      return;
    }
    // Logged: the meal itself is the answer. The dialog below says so only
    // when the meal cannot be read back.
    final savedId =
        outcome.kind == PhotoOutcomeKind.saved ? outcome.mealId : null;
    if (savedId != null) {
      MealSnapshot? stored;
      try {
        // Under the overlay, so nothing else can start meanwhile.
        stored = await widget.services.dao.mealSnapshot(savedId);
      } catch (_) {}
      if (!mounted || _popped) {
        _sayWhenGone(outcome);
        return;
      }
      if (stored != null) {
        await _showResult(stored, deliberate, outcome);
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
    // A transient failure RELEASED the photo, and nothing re-offers a
    // picked photo by itself (the automatic scan is off by default and
    // never looks past its window): the dialog offers the retry instead of
    // promising one. Not for a missing key — Settings is the fix there.
    final canRetry = failed &&
        outcome.retryable &&
        !notSetUp &&
        !quotaPaused &&
        !badAddress;
    final l = context.l10n;
    // What only the AI's settings can put right: the key or the server is
    // missing, was refused, or cannot be used. The way there is the main
    // button then, and the photo waits for the user to come back.
    final setUpLabel = notSetUp
        ? l.setUpAi
        : failed &&
                (badAddress ||
                    outcome.errorKind == AnalysisErrorKind.rejectedKey ||
                    isApiKeyUnsendableMessage(outcome.message))
            ? l.fixAction
            : null;
    final String body;
    if (quotaPaused) {
      final until = widget.services.settings.quotaPauseUntil;
      body = until == null
          ? l.outcomeQuotaPausedPickMsgNoTime
          : l.outcomeQuotaPausedPickMsg(dayTimeLabel(l, until.toLocal()));
    } else if (outcome.kind == PhotoOutcomeKind.saved) {
      body = outcomeSavedLine(l, outcome);
    } else {
      body = outcomeBody(l, outcome, deliberate: true);
    }
    // "If this IS food" answers a not-food verdict only. A failed photo
    // had no verdict (no key, network, rate limit…), and an in-flight one
    // has not had it yet (U12). The quota body already says to log it.
    final hint = switch (outcome.kind) {
      PhotoOutcomeKind.skipped => l.outcomeLogManuallyHint,
      PhotoOutcomeKind.failed when !quotaPaused =>
        l.outcomeLogManuallyFailedHint,
      PhotoOutcomeKind.saved => _oldPhotoNote(deliberate, outcome),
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
          if (canRetry)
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
          if (setUpLabel != null) ...[
            TextButton(
              key: const Key('logManuallyButton'),
              onPressed: () => Navigator.of(ctx).pop('manual'),
              child: Text(l.logManually),
            ),
            FilledButton(
              key: const Key('setUpAiButton'),
              onPressed: () => Navigator.of(ctx).pop('setUp'),
              child: Text(setUpLabel),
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
    if (!mounted) return;
    if (choice == 'setUp') {
      _settingUp = true;
      try {
        await openAiSetup(context, widget.services);
      } finally {
        _settingUp = false;
      }
      if (!mounted || _popped) return;
    }
    if (choice == 'retry' || choice == 'setUp' || choice == 'separate') {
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
      await _analyze(
          choice == 'separate' ? deliberate.asSeparateMeal() : deliberate,
          notLeftovers: notLeftovers);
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(said)));
      // The photo goes to the AI once more, as a meal of its own: with no
      // earlier meal shown, it cannot be taken for that meal's leftovers
      // again. The consent first, as for Retry above; without it nothing
      // is sent, and the form below takes the meal by hand. A try that
      // fails offers that form too (Log manually).
      if (await ensureAiConsent(context, widget.services.settings)) {
        if (mounted && !_popped) {
          await _analyze(deliberate, notLeftovers: true);
        }
        return;
      }
      if (!mounted || _popped) return;
    }
    if (choice == 'manual' || choice == 'undoLeftover') {
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => MealEditorScreen(
          dao: widget.services.dao,
          initialDate: widget.day,
          fromPhoto: deliberate,
          makeThumb: makeMealThumbAny,
          onLogged: widget.onLogged,
        ),
      ));
      if (saved == true && mounted) {
        _closeThis();
        return;
      }
    }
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

  /// A photo the user said shows no leftovers, let go by a try that failed:
  /// its ledger row goes back to 'skipped', as the leftover verdict had
  /// left it. With no row, the scan of the library would send it with the
  /// day's meals, and the same wrong verdict would cut the meal again with
  /// nobody there to undo it. Retry and Log manually still take it.
  Future<void> _keepFromScan(IntakePhoto photo) async {
    try {
      final dao = widget.services.dao;
      final hash = await widget.services.hashPhoto(photo.bytes);
      if (await dao.photoStatus(hash) != null) return;
      await dao.markPhotoHash(hash, IngestionStatus.skipped);
    } catch (_) {}
  }

  /// The meal the photo was logged as, on the result sheet. Once that has
  /// closed, whichever way, this screen closes as well.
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
    _leaveWith(MealReveal(meal.id), meal.date);
  }

  /// [_leaveFor] a meal of [date]. When the page this was opened from is
  /// that day's, it shows the meal itself, and Back from it leads where it
  /// did: it is only told which meal, to ring it.
  void _leaveWith(MealReveal meal, String? date) {
    final here = widget.day != null && date == widget.day;
    if (here && mounted && !_popped) widget.onLogged?.call(meal.mealId!);
    _leaveFor(here ? null : meal);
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

  /// [photo] with the date the page it was picked from gives it
  /// ([capturedAtForDay]). As it is when it has one already, and from
  /// Today's button.
  IntakePhoto _datedForPage(IntakePhoto photo) {
    final day = widget.day;
    if (day == null || photo.capturedAt != null) return photo;
    final at = capturedAtForDay(day,
        fileName: photo.fileName,
        assetCreateDate: photo.capture?.createDate,
        bytes: photo.bytes,
        now: DateTime.now());
    return at == null ? photo : photo.withCapturedAt(at);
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
      appBar: AppBar(title: Text(context.l10n.addPhotosTitle)),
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
              final assets = snap.data ?? const <RecentAsset>[];
              if (_pickerOnly || (_pickerRow && assets.isEmpty)) {
                return _pickerPage(context);
              }
              if (_permissionDenied) {
                final open = widget.services.openSystemSettings;
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          context.l10n.photoPermissionDenied,
                          key: const Key('photoPermissionDenied'),
                          textAlign: TextAlign.center,
                        ),
                        if (open != null) ...[
                          const SizedBox(height: 12),
                          FilledButton.tonal(
                            key: const Key('openSystemSettings'),
                            onPressed: () => open(),
                            child: Text(context.l10n.openSystemSettings),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }
              if (assets.isEmpty) {
                if (_limited) {
                  return Align(
                      alignment: Alignment.topCenter,
                      child: _limitedNote(context));
                }
                return EmptyState(
                    icon: Icons.photo_library_rounded,
                    title: context.l10n.addNoPhotos);
              }
              final header = <Widget>[
                if (_limited) _limitedNote(context),
                if (_pickerRow)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: _pickerButton(context)),
                  ),
                // Portion accuracy is the model's weakest link, and a scale
                // reference in frame is the cheapest fix the USER controls.
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Row(
                    key: const Key('scaleReferenceTip'),
                    // Top-aligned: at large text the tip wraps to several
                    // lines and a centred icon floated beside the middle.
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpace.s2),
                        child: Icon(Icons.straighten,
                            size: 16,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          context.l10n.addPhotosTip,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ),
              ];
              final grid = GridView.builder(
                // The last row scrolls clear of a 3-button bar
                // (scrollEndInset).
                padding:
                    EdgeInsets.fromLTRB(8, 8, 8, scrollEndInset(context, 8)),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3, crossAxisSpacing: 4, mainAxisSpacing: 4),
                itemCount: assets.length,
                itemBuilder: (context, i) => GestureDetector(
                  key: Key('recentPhoto$i'),
                  onTap: _analyzing ? null : () => _pick(assets[i]),
                  // VoiceOver/TalkBack read thirty identical unlabeled
                  // 'image's — no way to find the photo of a given meal.
                  // Position + shot time name the cell; the label sits
                  // INSIDE the gesture widget so the tap action stays on
                  // the same node, and covers the placeholder too.
                  child: Semantics(
                    image: true,
                    label: context.l10n.photoCellLabel(i + 1, assets.length,
                        context.photoTakenAt(assets[i].createdAt)),
                    child: ExcludeSemantics(
                      child: FutureBuilder<Uint8List?>(
                        future: _thumbFor(assets[i].id),
                        builder: (context, snap) {
                          final bytes = snap.data;
                          final placeholder =
                              ColoredBox(color: context.colors.fill);
                          if (bytes == null || bytes.isEmpty) {
                            return placeholder;
                          }
                          // The bytes are already a bounded PhotoKit
                          // thumbnail, never the 12 MP original: a
                          // cacheWidth cap would only re-soften it (U28).
                          // Bytes that do not decode keep the placeholder.
                          return Image.memory(bytes,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) => placeholder);
                        },
                      ),
                    ),
                  ),
                ),
              );
              // With a "selected photos" grant the note and the tip took the
              // whole height at large text and no photo could be picked
              // (review 1.7.0). There the screen scrolls, and the grid keeps
              // a full screen of its own below them.
              return LayoutBuilder(
                builder: (context, box) => isLargeText(context)
                    ? SingleChildScrollView(
                        key: const Key('addPhotoScroll'),
                        child: Column(children: [
                          ...header,
                          SizedBox(height: box.maxHeight, child: grid),
                        ]),
                      )
                    : Column(children: [...header, Expanded(child: grid)]),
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
              picture: PickedPhotoView(
                assetId: _shown.assetId,
                bytes: _shown.bytes,
                library: widget.services.photoLibrary,
                small: _shown.assetId.isEmpty
                    ? null
                    : _thumbFor(_shown.assetId),
                height: 200,
              ),
              note: context.l10n.analyzingLeaveNote,
            ),
        ],
      ),
    );
  }
}

/// Top padding for the Describe and Fix pages: a field's floating label
/// sits on its top border, half above the field, and at the largest text
/// sizes that half (about 20 pt at AX5) is more than the usual 16-pt
/// padding, so the scroll view clipped the label's top.
double _topInset(BuildContext context) =>
    isLargeText(context) ? AppSpace.s24 : AppSpace.gutter;

/// Describe-a-meal entry: free text (any language) → describeMeal's
/// new-meal-only estimate → the meal editor as a PREVIEW → insert with
/// source 'manual_text' (spec §4.6 parity). Nothing is written until the
/// user saves from the editor, so a model guess about food it never saw
/// cannot silently enter the day's totals.
class AddTextScreen extends StatefulWidget {
  final NlExecutor executor;
  final MealsDao dao;

  /// Told the id of the meal once it is logged.
  final void Function(int mealId)? onLogged;

  /// For the AI consent before the text leaves the phone (with today's
  /// date only: describeMeal sends no other meals). Required, so a call site cannot drop the question
  /// silently (a merge keeping another branch's constructor call fails to
  /// compile instead); tests that are about something else pass a
  /// FakeSettings, which allows every recipient.
  final SettingsStore settings;

  /// The day of the page this was opened from ('YYYY-MM-DD'), which the
  /// preview opens on; null from Today's button: today, or the day of the
  /// words put back. It is not part of what is sent.
  final String? initialDate;

  /// The clock that says which day is today; null is the device's (tests
  /// inject).
  final DateTime Function()? now;

  /// Keeps what is typed while the user is in another app, where the phone
  /// may close this one. Null keeps nothing (tests about something else).
  final DescribeDraft? draft;
  const AddTextScreen(
      {super.key,
      required this.executor,
      this.onLogged,
      required this.dao,
      required this.settings,
      this.initialDate,
      this.now,
      this.draft});

  @override
  State<AddTextScreen> createState() => _AddTextScreenState();
}

class _AddTextScreenState extends State<AddTextScreen>
    with WidgetsBindingObserver {
  final TextEditingController _controller = TextEditingController();
  bool _sending = false;
  bool _askingConsent = false;
  String? _error;

  /// On the error note, to scroll it into view (A15).
  final GlobalKey _errorKey = GlobalKey();

  /// Text typed and not on its way (Android push): back asks before it
  /// drops it. While it is sent, or once the preview is saved, back leaves.
  bool get _typed => !_sending && _controller.text.trim().isNotEmpty;
  bool _shownTyped = false;

  /// The day of the words in the field, from when the user first left the
  /// app over them: last night's are still last night's in the morning.
  /// Null for words typed since.
  String? _wordsDay;

  /// The field before its last change.
  TextEditingValue _before = TextEditingValue.empty;

  /// Words of another day are kept, which this page does not show: they
  /// stay for that day's page and for Today's button.
  bool _othersKept = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      _letGoOfDay();
      if (mounted && _typed != _shownTyped) setState(() {});
    });
    WidgetsBinding.instance.addObserver(this);
    unawaited(_putBack());
  }

  /// Words that were all deleted, or typed over in one go, take their day
  /// with them: what is typed instead is another meal.
  void _letGoOfDay() {
    final before = _before;
    final now = _before = _controller.value;
    if (now.text.trim().isEmpty ||
        (now.text != before.text &&
            before.selection.isValid &&
            before.selection.textInside(before.text) == before.text)) {
      _wordsDay = null;
    }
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
    _controller.value = TextEditingValue(
        text: kept.text,
        selection: TextSelection.collapsed(offset: kept.text.length));
    _wordsDay = kept.day;
  }

  /// Out of view, the app can be closed at any moment. Both phones report
  /// hidden on the way out, before paused.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.hidden) return;
    // Popped: the meal is saved, or the words were discarded.
    if (_popped) return;
    final text = _controller.text;
    if (text.trim().isNotEmpty) {
      _othersKept = false; // these take their place
      _wordsDay ??=
          widget.initialDate ?? isoDate((widget.now ?? DateTime.now)());
    } else if (_othersKept) {
      return;
    }
    unawaited(widget.draft?.keep(text, day: _wordsDay));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // The user has left: saved, discarded or empty, nothing to put back.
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
  /// user has left, and an editor pushed from here lands over the screen
  /// below (h1213 r3life-2, AddPhotoScreen's twin). Read only while
  /// [mounted].
  bool get _popped => !(ModalRoute.of(context)?.isActive ?? true);

  /// Describe → PREVIEW → save. The analysis opens in the meal editor
  /// instead of being written straight to the log: a text estimate is the
  /// model's guess about a meal it never saw, so the numbers deserve a look
  /// before they enter the day's totals (and the editor already owns all the
  /// validation).
  Future<void> _describe() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending || _askingConsent) return;
    // App Store 5.1.2(i): the description (and today's date — describeMeal
    // sends no other meals) goes to the AI — permission for this recipient
    // first.
    _askingConsent = true;
    final allowed = await ensureAiConsent(context, widget.settings);
    _askingConsent = false;
    if (!allowed || !mounted || _popped || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    final outcome = await widget.executor.describeMeal(text);
    // Back stays free while the text is on its way: a reply for a screen
    // the user has left is dropped, also one still mounted for its exit
    // transition, whose editor came up over Today.
    if (!mounted || _popped) return;
    setState(() => _sending = false);
    if (!outcome.ok) {
      setState(() => _error = outcome.error);
      _revealError();
      return;
    }
    final warning = outcome.warning;
    if (warning != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(warning)));
    }
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => MealEditorScreen(
        dao: widget.dao,
        initialAnalysis: outcome.analysis,
        initialDate: widget.initialDate ?? _wordsDay,
        now: widget.now,
        newMealSource: MealSource.manualText, // spec §4.6 parity
        onLogged: widget.onLogged,
      ),
    ));
    if (saved == true && mounted) closeOwnRoute(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = _error;
    _shownTyped = _typed;
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.describeTitle)),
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
                labelText: context.l10n.describeLabel,
                hintText: context.l10n.describeHint,
              ),
            ),
            const SizedBox(height: AppSpace.s8),
            Text(
              context.l10n.describeHelp,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: context.colors.secondaryLabel),
            ),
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
              onPressed: _sending ? null : _describe,
              icon: _sending
                  ? const SmallSpinner()
                  : const Icon(Icons.auto_awesome),
              label: Text(_sending
                  ? context.l10n.describeEstimating
                  : context.l10n.describeEstimate),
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

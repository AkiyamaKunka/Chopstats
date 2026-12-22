/// Add flow (FAB): pick a recent photo (grid → analyzing spinner → meal
/// card, spec §2.3/§3/§6 pipeline with deliberate=true), or DESCRIBE a meal
/// in free text (NlExecutor.describeMeal → estimate → the meal editor as a
/// preview → insert), enter numbers manually, or FIX/delete a logged meal
/// (FixMealScreen → handleText, spec §4). Since 2026-07-31 this sheet is
/// the ONE owner of every meal action — the Today chat bar is gone.
library;

import 'dart:async' show unawaited;
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../core/app_channel.dart' show photoLibraryInBuild;
import '../../core/coerce.dart' show isoDate, safeNumber;
import '../../core/contracts.dart';
import '../../core/photo_marks.dart';
import '../../core/shared_generated.dart' show SharedConstants;
import '../../core/leftover_logic.dart' show revertedLeftover;
import '../../core/outcome_kind.dart';
import '../../services/analyzer/platform_decode.dart';
import '../../services/photo/system_photo_picker.dart';
import '../ai_consent.dart';
import '../outcome_text.dart';
import '../overflow_scroll_physics.dart';
import '../photo_pipeline.dart';
import '../l10n.dart';
import '../unit_text.dart';
import '../large_text.dart';
import '../meal_reveal.dart' show MealReveal, revealForMeal;
import '../refresh_signal.dart';
import '../theme/app_dialog.dart';
import '../theme/tokens.dart';
import '../widgets/discard_guard.dart';
import '../widgets/grouped.dart';
import '../widgets/meal_result_sheet.dart';
import '../widgets/photo_days.dart';
import '../widgets/photo_mark.dart';
import '../widgets/picked_photo_view.dart';
import '../widgets/reply_note.dart';
import '../widgets/states.dart';
import 'fix_meal_screen.dart';
import 'leftover_flow.dart';
import 'meal_editor_screen.dart';
import 'usual_foods_screen.dart';
import '../services.dart';
import '../widgets/small_spinner.dart';

/// Entry point wired to the FAB. [onChanged] refreshes the Today screen.
Future<void> openAddFlow(BuildContext context, UiServices services,
    {Future<void> Function()? onChanged}) async {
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
    title: context.l10n.addSheetTitle,
    // Scrolls inside the sheet since the 5th tile (leftovers, 2026-08-05):
    // on a short viewport the fixed Column overflowed instead of scrolling.
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupedSection(
          children: [
            GroupedRow(
              key: const Key('addFromPhotos'),
              icon: Icons.photo_library_outlined,
              iconColor: Theme.of(ctx).colorScheme.primary,
              title: ctx.l10n.addFromPhotos,
              onTap: () => Navigator.of(ctx).pop('photos'),
            ),
            if (services.usualFoods != null) usualFoodsRow(ctx),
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
  if (!context.mounted) return;
  if (choice == 'photos') {
    // Android: the system Photo Picker (Play's photo policy); null on iOS.
    // A write that lands after Back (the undo of a wrong leftover verdict,
    // the deduction) comes after the reload below, so it reloads again.
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AddPhotoScreen(
            services: services,
            systemPicker: platformSystemPhotoPicker(),
            onChangedAfterClose: onChanged)));
  } else if (choice == 'leftover') {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => LeftoverScreen(
            services: services,
            systemPicker: platformSystemPhotoPicker(),
            onChangedAfterClose: onChanged)));
  } else if (choice == 'text') {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AddTextScreen(
            executor: services.executor,
            dao: services.dao,
            settings: services.settings)));
  } else if (choice == 'usual') {
    // Logged again with saved numbers: no model, so no AI consent.
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => UsualFoodsScreen(usual: services.usualFoods!)));
  } else if (choice == 'manual') {
    // Defaults to today/now inside the editor (MealDraft.blank).
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => MealEditorScreen(dao: services.dao)));
  } else if (choice == 'fix') {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => FixMealScreen(
            executor: services.executor,
            settings: services.settings,
            inUse: services.mealInUse,
            // A fix sent and left with Back lands after the reload below.
            onChangedAfterClose: onChanged)));
  } else {
    return;
  }
  await onChanged?.call();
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
  const AddPhotoScreen(
      {super.key,
      required this.services,
      this.systemPicker,
      this.onChangedAfterClose});

  @override
  State<AddPhotoScreen> createState() => _AddPhotoScreenState();
}

class _AddPhotoScreenState extends State<AddPhotoScreen> {
  late Future<List<RecentAsset>> _assets;

  /// The photos on the grid, newest first: [_assets], and the older ones
  /// listed since ([_listOlder]).
  List<RecentAsset> _photos = const [];

  /// The grid begins with [_firstPhotos], and [_olderPhotos] more follow
  /// each time its end comes near, up to [_mostPhotos]: [_thumbs] keeps the
  /// picture of every photo shown for as long as the screen is open.
  static const int _firstPhotos = 30;
  static const int _olderPhotos = 60;
  static const int _mostPhotos = 600;

  /// How many photos the last listing was asked for, and whether it gave as
  /// many: then there may be older ones.
  int _listed = 0;
  bool _mayHaveOlder = false;
  bool _listingOlder = false;

  /// Listing the older photos failed during this scroll: the next one tries
  /// again.
  bool _olderFailed = false;

  /// What the phone knows about [_photos], by library id, and how many times
  /// it was read: only the newest read is shown.
  Map<String, PhotoMark> _marks = const {};
  int _markReads = 0;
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

  /// The listing error last written to the debug log: once, not at every
  /// rebuild of the error.
  Object? _loggedLoadError;

  /// Set while the answer to a photo with a mark is up, or on its way.
  bool _answering = false;

  /// Set while the original of a photo is read for the form (Log manually).
  bool _reading = false;

  /// One photo at a time, from the grid or the picker: a grid tap while
  /// the picker was opening ran a second analysis beside the picked
  /// photo's, two dialogs stacked (review 2026-11-13).
  bool get _busy =>
      _analyzing || _askingConsent || _picking || _answering || _reading;

  @override
  void initState() {
    super.initState();
    mealsChangedSignal.addListener(_readMarks);
    _assets = _load();
  }

  @override
  void dispose() {
    mealsChangedSignal.removeListener(_readMarks);
    super.dispose();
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
    _mayHaveOlder = photos.length >= _firstPhotos;
    unawaited(_readMarks());
    return photos;
  }

  /// Older photos, put after the ones on the grid. The library lists the
  /// newest ones each time, so a photo taken meanwhile comes along: it is
  /// left out, because its place is not at the end.
  Future<void> _listOlder() async {
    if (!_mayHaveOlder || _listingOlder || _olderFailed) return;
    _listingOlder = true;
    final limit = min(_listed + _olderPhotos, _mostPhotos);
    try {
      final listed = await widget.services.picker.recentAssets(limit: limit);
      if (!mounted) return;
      final shown = {for (final p in _photos) p.id};
      final last = _photos.last.createdAt;
      setState(() {
        _photos = [
          ..._photos,
          for (final p in listed)
            if (!shown.contains(p.id) && !p.createdAt.isAfter(last)) p,
        ];
        _listed = limit;
        _mayHaveOlder = listed.length >= limit && limit < _mostPhotos;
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

  /// A tap on [asset]. What became of it is its answer where that is
  /// settled: nothing is read or sent for it then. Any other photo is
  /// picked. So is one of leftovers, whose answer comes from the pipeline
  /// again: that one can be taken back ("Not leftovers").
  Future<void> _tap(RecentAsset asset) async {
    if (_busy) return;
    _answering = true;
    final _Next next;
    try {
      final mark = _marks[asset.id];
      next = switch (mark?.kind) {
        PhotoMarkKind.logged ||
        PhotoMarkKind.nearCopy =>
          await _showLogged(mark!),
        PhotoMarkKind.noFood => await _showNoFood(),
        PhotoMarkKind.leftovers ||
        PhotoMarkKind.failed ||
        PhotoMarkKind.analyzing ||
        null =>
          _Next.pick,
      };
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
      case _Next.manual:
        await _readAndLogByHand(asset);
    }
  }

  /// The meal a photo already is, or looks the same as ([mark]). The user
  /// stays among the photos.
  Future<_Next> _showLogged(PhotoMark mark) async {
    MealSnapshot? stored;
    try {
      stored = await widget.services.dao.mealSnapshot(mark.mealId!);
    } catch (_) {}
    if (!mounted || _popped) return _Next.stay;
    if (stored == null) {
      // Deleted since the marks were read.
      unawaited(_readMarks());
      return _Next.pick;
    }
    var next = _Next.stay;
    await showMealResultSheet(context,
        services: widget.services,
        stored: stored,
        title: context.l10n.outcomeAlreadyTracked,
        onLogSeparately: mark.kind == PhotoMarkKind.nearCopy
            ? () => next = _Next.pickApart
            : null);
    return next;
  }

  /// A photo the AI found no food on: said again without asking it again.
  Future<_Next> _showNoFood() async {
    final l = context.l10n;
    return await showDialog<_Next>(
          context: context,
          builder: (ctx) => appAlertDialog(
            title: Text(l.outcomeSkipped),
            content: unitText(
                l, '${l.outcomeNotFoodMsg}\n\n${l.outcomeLogManuallyHint}'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(l.okButton),
              ),
              TextButton(
                key: const Key('analyzeAgainButton'),
                onPressed: () => Navigator.of(ctx).pop(_Next.pick),
                child: Text(l.covAnalyzeAgain),
              ),
              FilledButton(
                key: const Key('logManuallyButton'),
                onPressed: () => Navigator.of(ctx).pop(_Next.manual),
                child: Text(l.logManually),
              ),
            ],
          ),
        ) ??
        _Next.stay;
  }

  /// The form with [asset] on it. Its original is read only now, and that
  /// takes seconds for one that is still in iCloud.
  Future<void> _readAndLogByHand(RecentAsset asset) async {
    if (_busy) return;
    setState(() => _reading = true);
    IntakePhoto? photo;
    try {
      photo = await widget.services.picker.loadOriginal(asset);
    } catch (_) {} // unreadable
    if (!mounted) return;
    setState(() => _reading = false);
    if (_popped) return;
    if (photo == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.addPhotoUnreadable)));
      return;
    }
    await _logByHand(photo);
  }

  /// The form with [photo] on it, to type its meal. Once that is saved this
  /// screen is done too: true then.
  Future<bool> _logByHand(IntakePhoto photo) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => MealEditorScreen(
        dao: widget.services.dao,
        fromPhoto: photo,
        makeThumb: makeMealThumbAny,
      ),
    ));
    if (saved != true || !mounted) return false;
    Navigator.of(context).pop();
    return true;
  }

  /// [apart]: as a meal of its own (IntakePhoto.separateMeal).
  Future<void> _pick(RecentAsset asset, {bool apart = false}) async {
    // Guard BEFORE the async gap: onTap reads _analyzing from the last
    // BUILD, so two taps in the same frame both pass that check and run
    // two analyses — two model calls, two ledger reservations, for one
    // meal (review 2026-07-31).
    if (_busy) return;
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
    await _analyze(apart ? deliberate.asSeparateMeal() : deliberate);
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
      pick = await system.pick(max: 1);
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

  Future<void> _analyze(IntakePhoto picked) async {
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
    // This screen answers for the photo, so the pipeline's snackbar does
    // not repeat it behind the answer. A Retry hands in the same object.
    final deliberate = picked.withCallerAnnouncing();
    // Through the APP'S ONE pipeline (services.processPhoto → enqueue), not
    // a private instance: a second analyzer call concurrent with the
    // watcher self-inflicts rate limits and doubles resident photo bytes.
    final process = widget.services.processPhoto;
    final outcome = process != null
        ? await process(deliberate)
        : await PhotoPipeline(
                dao: widget.services.dao, analyzer: widget.services.analyzer)
            .process(deliberate);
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
          if (canLogManually)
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
    if (choice == 'retry') {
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
      // fresh reservation, never a second one.
      await _analyze(deliberate);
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
    }
    if (choice == 'manual' || choice == 'undoLeftover') {
      if (await _logByHand(deliberate)) return;
    }
    if (outcome.kind == PhotoOutcomeKind.saved && mounted && !_popped) {
      Navigator.of(context).pop();
    }
    // Deducted, and not taken back: done here too. After "Not leftovers"
    // the photo is not logged yet, and this screen stays.
    if (outcome.kind == PhotoOutcomeKind.leftoverApplied &&
        choice != 'undoLeftover') {
      final cut = revealForMeal(outcome);
      if (cut != null) _leaveFor(cut);
    }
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
    _leaveFor(MealReveal(stored.meal.id));
  }

  /// Closes this screen, and the app goes to [meal]'s card, as it does for
  /// a tap on a meal's notification. A card the user tapped meanwhile wins.
  ///
  /// Nothing is awaited in here: the shell acts on the request after this
  /// frame and closes what is still open over it, so a wait in between
  /// could close one screen too many.
  void _leaveFor(MealReveal meal) {
    if (!mounted || _popped) return;
    final reveals = widget.services.mealReveals;
    if (reveals != null && reveals.waiting == null) reveals.request(meal);
    Navigator.of(context).pop();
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
  /// row stays 'skipped', which the editor's photo save turns into
  /// 'saved'.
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
              final photos = _photos;
              if (_pickerOnly || (_pickerRow && photos.isEmpty)) {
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
              if (photos.isEmpty) {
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
                          8, 8, 8, scrollEndInset(context, 8)),
                      sliver: SliverPhotoDays(
                        takenAt: [for (final p in photos) p.createdAt],
                        photo: _photoTile,
                      ),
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
          if (_reading)
            ColoredBox(
                color: context.colors.scrim, child: const LoadingState()),
        ],
      ),
    );
  }

  /// Photo [i] of the grid.
  Widget _photoTile(BuildContext context, int i) {
    final photo = _photos[i];
    final mark = _marks[photo.id]?.kind;
    return GestureDetector(
      key: Key('recentPhoto$i'),
      onTap: _analyzing ? null : () => _tap(photo),
      // VoiceOver/TalkBack read thirty identical unlabeled 'image's — no
      // way to find the photo of a given meal. Position + shot time name
      // the cell; the label sits INSIDE the gesture widget so the tap
      // action stays on the same node, and covers the placeholder too.
      child: Semantics(
        image: true,
        label: photoTileLabel(context,
            index: i,
            total: _photos.length,
            takenAt: photo.createdAt,
            kind: mark),
        child: ExcludeSemantics(
          child: Stack(
            fit: StackFit.expand,
            children: [
              FutureBuilder<Uint8List?>(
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
              if (mark != null)
                Positioned(
                  right: AppSpace.s4,
                  bottom: AppSpace.s4,
                  child: PhotoMarkBadge(mark),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What follows the answer to a photo with a mark.
enum _Next {
  /// Nothing: the user goes on among the photos.
  stay,

  /// The photo is picked, as one without a mark is.
  pick,

  /// It is picked as a meal of its own.
  pickApart,

  /// Its meal is typed by hand.
  manual,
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

  /// For the AI consent before the text leaves the phone (with today's
  /// date only: describeMeal sends no other meals). Required, so a call site cannot drop the question
  /// silently (a merge keeping another branch's constructor call fails to
  /// compile instead); tests that are about something else pass a
  /// FakeSettings, which allows every recipient.
  final SettingsStore settings;
  const AddTextScreen(
      {super.key,
      required this.executor,
      required this.dao,
      required this.settings});

  @override
  State<AddTextScreen> createState() => _AddTextScreenState();
}

class _AddTextScreenState extends State<AddTextScreen> {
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

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      if (mounted && _typed != _shownTyped) setState(() {});
    });
  }

  @override
  void dispose() {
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
        newMealSource: MealSource.manualText, // spec §4.6 parity
      ),
    ));
    if (saved == true && mounted) Navigator.of(context).pop();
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

/// Leftover deduction flow (user feature 2026-08-04): photograph what you
/// DIDN'T finish, and the original meal's calories shrink to what you ate.
///
/// Two steps on one screen — pick the meal (today/yesterday), pick the
/// leftover photo — then the model estimates per-item remaining fractions
/// against the original analysis (core/leftover_logic.dart owns all math).
///
/// Or no photo at all: once the meal is chosen, ¼, ½ and ¾ say how much of
/// it was eaten, as Quick check in Edit meal does for a photo meal
/// (core/meal_check_logic.dart), for any meal. No AI is asked, nothing is
/// sent, and the message has Undo.
///
/// The WATCHER COLLISION is handled head-on: the leftover photo usually
/// lands in the camera roll, where the watcher may have already logged it
/// as a brand-new meal (the double-count this feature exists to kill).
/// If the photo's hash maps to a saved meal, the confirm step deletes
/// that duplicate in the same breath as applying the deduction; if the
/// watcher hasn't seen it yet, the hash is marked 'skipped' so it never
/// will. A photo the watcher recorded as a near-copy of another (the
/// second shot of the same leftovers) counts as the photo it copies: the
/// meal logged from that one is the duplicate (h1212 r2leftovers-2).
/// The watcher may take the photo WHILE the confirm is open (the
/// resume catch-up on the photo just taken; h1212 race-1), so its row is
/// read again after Save: a meal logged from it since is named in the
/// confirm shown again; a run still analyzing it loses the photo to the
/// deduction, and drops its answer; and the 'skipped' mark is written
/// with the deduction, in one write, under the flow's own reservation.
///
/// Write safety (design R6a): the selected meal is held in the
/// [MealInUseRegistry] from the moment it is picked, so the restaurant
/// assist leaves it alone; and the deduction is re-based on the meal as
/// stored when the user confirms (the same model fractions) and written
/// compare-and-set, so it always cuts from the meal as it is — a deduction
/// planned on numbers that changed meanwhile is never written over them.
library;

import 'dart:async' show unawaited;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/app_channel.dart' show photoLibraryInBuild;
import '../../core/coerce.dart'
    show addCalendarDays, normalizeImageHash, safeNumber;
import '../../core/contracts.dart';
import '../../core/leftover_logic.dart';
import '../../core/meal_check_logic.dart';
import '../../core/near_copy.dart' show NearCopyStore;
import '../../core/server_transport.dart'
    show serverAddressRefused, serverKeySendable;
import '../../services/analyzer/api_key_chars.dart' show apiKeySendable;
import '../../services/photo/photo_hash.dart' show originalBytesMd5;
import '../../services/photo/system_photo_picker.dart';
import '../ai_consent.dart';
import '../ai_setup.dart';
import '../format.dart';
import '../l10n.dart';
import '../unit_text.dart';
import '../large_text.dart';
import '../meal_in_use.dart';
import '../outcome_text.dart' show leftoverFailureText;
import '../own_route.dart' show closeOwnRoute;
import '../picked_photo_queue.dart' show PickedPhotoQueue;
import '../refresh_signal.dart' show signalMealsChanged;
import '../services.dart';
import '../theme/app_dialog.dart';
import '../theme/tokens.dart';
import '../widgets/grouped.dart';
import '../widgets/headings.dart';
import '../widgets/meal_check_panel.dart' show mealShareSpoken, mealShareText;
import '../widgets/photo_access.dart';
import '../widgets/states.dart';
import '../widgets/usual_offer_card.dart'
    show kUsualUndoSnackDuration, showUsualSnack, usualUndoPersists;
import '../write_failure_text.dart';

class LeftoverScreen extends StatefulWidget {
  const LeftoverScreen(
      {super.key,
      required this.services,
      this.onDeducted,
      this.systemPicker,
      this.onChangedAfterClose});
  final UiServices services;

  /// Told the id of the meal the leftovers were deducted from, before this
  /// screen closes by itself.
  final void Function(int mealId)? onDeducted;

  /// The reload of the screen below (openAddFlow's onChanged), for a
  /// deduction that lands after the user went back: Back completes the
  /// push at once, so the screen below reloaded then, before the write,
  /// and went on showing the meal uncut. Called once the deduction has
  /// landed on a screen that was left; nothing is shown. Null: nothing
  /// to tell.
  final Future<void> Function()? onChangedAfterClose;

  /// Android's system Photo Picker, as on AddPhotoScreen: without full
  /// photo access the photo step never asks for the library — it asks for
  /// the AI consent and opens this picker for one photo, on its button, or
  /// at once for a meal whose share cannot be said without a photo. With
  /// full access the grid stays, plus a row that opens the picker. Null on
  /// iOS.
  final SystemPhotoPicker? systemPicker;

  @override
  State<LeftoverScreen> createState() => _LeftoverScreenState();
}

class _LeftoverScreenState extends State<LeftoverScreen>
    with WidgetsBindingObserver {
  List<Meal> _candidates = const [];
  Meal? _selected;
  bool _loading = true;

  /// The last read of the meals failed: the screen says so and offers
  /// Retry. It was a spinner for good (review 171).
  bool _loadFailed = false;
  bool _analyzing = false;
  bool _permissionDenied = false;

  /// iPhone: Chopstats may see only the photos the user chose, so one of the
  /// leftovers, just taken, is usually not in the grid (LimitedPhotosNote).
  bool _limited = false;

  /// Android without full access: the photo step is the system picker.
  bool _pickerOnly = false;

  /// Android with full access: the grid plus a row that opens the picker.
  bool _pickerRow = false;

  /// The picker could not open on this phone.
  bool _pickerUnavailable = false;
  Future<List<RecentAsset>>? _assets;
  final Map<String, Future<Uint8List?>> _thumbs = {};

  /// The app has been out of view, behind the Camera perhaps ([_listAgain]).
  bool _wasHidden = false;

  /// The selected meal's hold (design R6a), from the pick until the user
  /// changes the meal or leaves.
  MealInUseHold? _hold;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hold?.release();
    super.dispose();
  }

  /// As on Recent photos: hidden, and not only inactive.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden) _wasHidden = true;
    if (state != AppLifecycleState.resumed || !_wasHidden) return;
    _wasHidden = false;
    unawaited(_listAgain());
  }

  Future<void> _load() async {
    final now = DateTime.now();
    final today = isoDate(now);
    // Yesterday as a CALENDAR day: 24 hours back is still today at 23:xx on
    // the day DST ends (yesterday's meals were not offered for that hour),
    // and two days back at 00:xx on the day after it starts.
    final yesterday = isoDate(addCalendarDays(now, -1));
    try {
      final meals = await widget.services.dao.mealsBetween(yesterday, today);
      if (!mounted) return;
      // Newest first: leftovers are almost always from the LAST meal.
      final food = byMealClock(meals.where(isFoodMeal)).reversed.toList();
      setState(() {
        _candidates = food;
        _loading = false;
      });
    } catch (e) {
      // The raw error is for the log; the screen says one sentence and
      // offers Retry, as Today and History do.
      debugPrint('Leftovers: load failed: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    _load();
  }

  Future<List<RecentAsset>> _loadAssets() async {
    final system = widget.systemPicker;
    if (system == null) return _loadGrid();
    // Play's photo policy: full access is read, never asked for (the Play
    // build declares no photo permission; a request was a silent denial
    // and the "isn't allowed" dead end). The Play build does not even read
    // it (core/app_channel.dart): the picker is its one way in.
    final full = photoLibraryInBuild && await system.hasBroadAccess();
    if (!mounted) return const [];
    if (full) {
      _pickerRow = true;
      return widget.services.picker.recentAssets();
    }
    _pickerOnly = true;
    _openPickerAfterFrame();
    return const [];
  }

  /// How much of [meal] was eaten, as far as it can be said without a photo:
  /// nothing for one that a leftovers photo has cut already.
  MealCheck _shareOf(Meal meal) =>
      readMealCheck(meal.analysis, now: DateTime.now());

  /// Opens the picker once the photo step is on screen (the consent
  /// dialog needs the route). Not over the buttons that say the share
  /// without a photo: the user has the choice then.
  void _openPickerAfterFrame() {
    final meal = _selected;
    if (meal != null && _shareOf(meal).canShare) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted && _selected != null) _pickPhoto(null);
      })
      ..ensureVisualUpdate();
  }

  Future<List<RecentAsset>> _loadGrid() async {
    final granted = await widget.services.requestPhotoPermission();
    if (!mounted) return const [];
    if (!granted) {
      setState(() => _permissionDenied = true);
      return const [];
    }
    // As on the add page: unknown counts as full.
    var full = true;
    try {
      full = await widget.services.photoLibrary?.hasFullAccess() ?? true;
    } catch (_) {}
    if (!mounted) return const [];
    setState(() => _limited = !full);
    return widget.services.picker.recentAssets();
  }

  /// The library as it is now. This step asks for a photo that most have
  /// not taken yet, and the app has no camera of its own: the user goes,
  /// takes it and comes back. The photos listed before stay until then, and
  /// also when the library cannot be read.
  Future<void> _listAgain() async {
    if (_assets == null || _pickerOnly || _permissionDenied) return;
    try {
      final photos = await widget.services.picker.recentAssets();
      if (!mounted) return;
      setState(() {
        _assets = Future.value(photos);
      });
    } catch (e) {
      debugPrint('Leftovers: photos not listed again (${e.runtimeType})');
    }
  }

  Future<Uint8List?> _thumbFor(String assetId) => _thumbs.putIfAbsent(
      assetId, () => widget.services.picker.thumbnail(assetId));

  void _selectMeal(Meal m) {
    _hold?.release();
    _hold = widget.services.mealInUse?.acquire(m.id);
    // The picker is the photo step: it opens with each meal chosen (the
    // first choice opens it from _loadAssets, once access is known).
    final reopen = _pickerOnly && _assets != null;
    final again = _assets != null;
    setState(() {
      _selected = m;
      // Without AI no photo is looked at, so none is asked for.
      if (aiSetUp(widget.services.settings)) {
        // Shown by the step, should it fail before that is drawn.
        _assets ??= _loadAssets()..ignore();
      }
    });
    if (again) unawaited(_listAgain());
    if (reopen) _openPickerAfterFrame();
  }

  /// The page where the missing key goes; then the photos.
  Future<void> _setUpAi() async {
    await openAiSetup(context, widget.services);
    if (!mounted) return;
    setState(() {
      if (aiSetUp(widget.services.settings) && _selected != null) {
        _assets ??= _loadAssets()..ignore();
      }
    });
  }

  void _clearSelection() {
    // Not while a photo is estimated against this meal: its hold lasts
    // until the result, and the confirm is for the meal shown.
    if (_busy) return;
    _hold?.release();
    _hold = null;
    setState(() => _selected = null);
  }

  /// Popped and still mounted for its exit transition: the user has
  /// left, and a dialog shown from here lands over Today. Read only while
  /// [mounted].
  bool get _popped => !(ModalRoute.of(context)?.isActive ?? true);

  /// Synchronous re-entry guard: [_analyzing] drives the SPINNER and is
  /// cleared before the confirm dialog, so it cannot also police taps —
  /// two taps in the dialog-open gap stacked two estimates and applied an
  /// unseen one (pressure-test find).
  bool _busy = false;

  /// [asset] from the grid, or null: the system picker, after the consent
  /// (Android).
  Future<void> _pickPhoto(RecentAsset? asset) async {
    if (_busy) return;
    final meal = _selected;
    if (meal == null) return;
    // No key, or the quota pause: nothing can be estimated, and "couldn't
    // estimate the leftovers from that photo" sent the user trying other
    // photos. Say which, before any photo is read (run 7, B7).
    final settings = widget.services.settings;
    if (!settings.canAnalyze) {
      final l = context.l10n;
      _snack(settings.isQuotaPaused
          ? l.leftoverQuotaPaused
          : settings.provider == 'server'
              ? l.errNoServerKey
              : l.errNoApiKey);
      return;
    }
    // The own server at an address the app sends nothing to (not
    // https://): "couldn't estimate" would send the user trying other
    // photos. Said before the consent question and any read.
    if (settings.provider == 'server' &&
        serverAddressRefused(settings.serverBaseUrl)) {
      _snack(context.l10n.errServerNeedsHttps);
      return;
    }
    // Its upload key was saved for another address: sent nowhere else.
    if (serverKeyForOtherAddress(settings)) {
      _snack(context.l10n.errServerKeyOtherHost);
      return;
    }
    // A key with a character no request can carry (a zero-width space from
    // a copy, an accented letter): nothing is sent with it. The own
    // server's upload key goes by its own rule.
    final key = settings.apiKey.trim();
    final ownServer = settings.provider == 'server';
    if (ownServer ? !serverKeySendable(key) : !apiKeySendable(key)) {
      _snack(ownServer
          ? context.l10n.errServerKeyUnsendable
          : context.l10n.errKeyUnsendable);
      return;
    }
    _busy = true;
    // App Store 5.1.2(i): the photo and this meal go to the AI — permission
    // for this recipient before the photo's bytes are read.
    if (!await ensureAiConsent(context, widget.services.settings) ||
        !mounted) {
      _busy = false;
      return;
    }
    final services = widget.services;
    final l = context.l10n;
    try {
      final IntakePhoto? photo;
      if (asset == null) {
        // The spinner only once a photo is chosen: the picker is its own
        // screen, and a cancel analyzed nothing.
        photo = await _systemPick();
        if (photo == null || !mounted) return;
        setState(() => _analyzing = true);
      } else {
        setState(() => _analyzing = true);
        // One still in iCloud may never arrive.
        photo = await services.picker
            .loadOriginal(asset)
            .timeout(PickedPhotoQueue.longestRead, onTimeout: () => null);
        if (!mounted) return;
        if (photo == null) {
          // Nothing was estimated: the add flow's words for the same photo.
          _snack(l.addPhotoUnreadable);
          return;
        }
      }
      // Reading it can take a while (from iCloud, say). The App Store's
      // answer can have put another service in use since the question above
      // (AppSettings.setMainlandStore), and that one was not asked about.
      if (aiConsentNeeded(services.settings)) {
        _snack(l.aiConsentDeclined);
        return;
      }
      final compact = compactOriginalAnalysis(meal.analysis);
      // Android: the estimate keeps the app running until it answers,
      // should the user leave meanwhile (owner decision 9).
      final bytes = photo.bytes;
      // A busy service is asked again after a wait, but not for a screen the
      // user has left: Today shows no sign of an estimate that goes on.
      Future<LeftoverOutcome> estimate() =>
          askLeftover(services.analyzer, bytes, compact,
              stillWanted: () => mounted && !_popped);
      final keepAlive = services.analysisKeepAlive;
      final outcome = keepAlive == null
          ? await estimate()
          : await keepAlive.guard(estimate);
      final reply = outcome.json;
      // Back stays live under the overlay: an answer for a screen the user
      // has left is dropped, also one still mounted for its exit
      // transition, whose dialogs came up over Today (h1212 race-2).
      if (!mounted || _popped) return;
      if (reply == null) {
        // "Couldn't estimate from that photo" only when it is about the
        // photo: said for a missing network or a refused key, it sent the
        // user trying other photos.
        _snack(services.settings.isQuotaPaused
            ? l.leftoverQuotaPaused
            : leftoverFailureText(l, outcome.error));
        return;
      }
      final hash = await _hashOf(bytes);
      // The user may have gone back meanwhile, as during the estimate.
      if (!mounted || _popped) return;
      final appliedAt = DateTime.now().toIso8601String();
      final result = applyLeftover(meal.analysis, reply,
          leftoverPhotoMd5: hash, appliedAtIso: appliedAt);
      if (result == null) {
        _snack(l.leftoverFailed);
        return;
      }
      // The estimation is done — the spinner must stop BEFORE any dialog
      // (an animating overlay behind a dialog never settles).
      setState(() => _analyzing = false);
      if (!result.sameMeal) {
        final useAnyway = await showDialog<bool>(
          context: context,
          builder: (ctx) => appAlertDialog(
            title: Text(ctx.l10n.leftoverNotSame),
            content: Text(result.note ?? ''),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(ctx.l10n.cancel)),
              FilledButton(
                  key: const Key('leftoverUseAnyway'),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(ctx.l10n.leftoverUseAnyway)),
            ],
          ),
        );
        if (useAnyway != true || !mounted) return;
      }
      await _confirmAndApply(meal, hash, result,
          reply: reply, appliedAt: appliedAt);
    } catch (e) {
      // A read or write that threw said nothing, even with the deduction
      // written and the duplicate still there. Picking the photo again
      // finishes it: the deduction is re-based, never applied twice. The
      // log gets the error's type only: sqflite's text carries the
      // statement's arguments, here the meal's analysis.
      debugPrint('Leftovers: deduction failed (${e.runtimeType})');
      _snack(writeFailedText(l, e, l.leftoverSaveFailed));
    } finally {
      _busy = false;
      if (mounted) setState(() => _analyzing = false);
    }
  }

  /// [share] of the chosen meal was eaten. Worked out from the meal as it is
  /// stored now and written only while it is still that one: no AI, nothing
  /// sent, no consent. The message has Undo.
  Future<void> _ate(double share) async {
    final id = _selected?.id;
    if (_busy || id == null) return;
    HapticFeedback.selectionClick();
    _busy = true;
    final l = context.l10n;
    final dao = widget.services.dao;
    final messenger = ScaffoldMessenger.of(context);
    final changedAfterClose = widget.onChangedAfterClose;
    try {
      final before = await dao.mealSnapshot(id);
      if (before == null) {
        _snack(l.leftoverSaveFailed);
        return;
      }
      final after = withMealCheck(before.meal.analysis,
          share: share, now: DateTime.now());
      if (after == null) return; // that share is in use already
      if (!await dao.updateMealAnalysisIfUnchanged(id,
          expectedRaw: before.rawAnalysis, analysis: after)) {
        _snack(l.leftoverConflict);
        return;
      }
      // As stored, for Undo; without it Undo says the meal has changed.
      String? written;
      try {
        written = (await dao.mealSnapshot(id))?.rawAnalysis;
      } catch (_) {}
      final was = safeNumber(before.meal.analysis['total_calories']);
      final now = safeNumber(after['total_calories']);
      // No space after a Chinese full stop.
      final gap = l.localeName.startsWith('zh') ? '' : ' ';
      final said = '${now < was ? l.leftoverApplied : l.leftoverUpdated}$gap'
          '${l.mealNoteTotalChange(formatKcal(was), formatKcal(now))}';
      final left = !mounted || _popped;
      if (left) {
        if (changedAfterClose != null) await changedAfterClose();
      } else {
        widget.onDeducted?.call(id);
      }
      showUsualSnack(messenger, SnackBar(
        key: const Key('leftoverShareSnack'),
        duration: kUsualUndoSnackDuration,
        persist: usualUndoPersists(messenger),
        content: unitText(l, said),
        action: SnackBarAction(
          label: l.assistUndo,
          onPressed: () async {
            var undone = false;
            try {
              undone = written != null &&
                  await dao.updateMealAnalysisIfUnchanged(id,
                      expectedRaw: written, analysis: before.meal.analysis);
            } catch (_) {}
            if (undone) {
              signalMealsChanged();
            } else {
              showUsualSnack(
                  messenger, SnackBar(content: Text(l.usualUndoStale)));
            }
          },
        ),
      ));
      if (!left && mounted) closeOwnRoute(context);
    } catch (e) {
      debugPrint('Leftovers: share not saved (${e.runtimeType})');
      _snack(writeFailedText(l, e, l.leftoverSaveFailed));
    } finally {
      _busy = false;
    }
  }

  /// The photo's md5, its key in the ledger ([UiServices.hashPhoto]). On a
  /// phone too low on memory to start a worker isolate it is worked out
  /// here: the estimate is in by then, and to try again would send the
  /// photo to the AI a second time.
  Future<String> _hashOf(Uint8List original) async {
    try {
      return normalizeImageHash(await widget.services.hashPhoto(original));
    } catch (_) {
      return originalBytesMd5(original);
    }
  }

  Future<void> _confirmAndApply(Meal meal, String hash, LeftoverResult result,
      {required Map<String, dynamic> reply, required String appliedAt}) async {
    final services = widget.services;
    final changedAfterClose = widget.onChangedAfterClose;
    // The watcher-collision check: did this leftover photo already become
    // a meal of its own?
    var claim = await _claimOf(hash, meal.id, reserve: false);
    int? duplicateId = claim.duplicateId;
    num duplicateKcal =
        duplicateId == null ? 0 : await _kcalOf(duplicateId);
    // The dialog is the user's think time, and the automatic scan may
    // take the same photo meanwhile (h1212 race-1). The photo's row is
    // read again after Save, and the write goes by that read: a meal of
    // its own logged from the photo since is named in the dialog shown
    // again; a run analyzing it now loses it to the deduction.
    while (true) {
      if (!mounted || _popped) return;
      if (!await _askToDeduct(meal, result, duplicateId, duplicateKcal) ||
          !mounted) {
        return;
      }
      claim = await _claimOf(hash, meal.id, reserve: true);
      final logged = claim.duplicateId;
      if (logged == null || logged == duplicateId) break;
      duplicateId = logged;
      duplicateKcal = await _kcalOf(logged);
    }
    if (claim.retaken) {
      // Never happens but for a run that reserves the photo again in the
      // instant between letting it go and taking it: nothing is written
      // under a row the flow does not hold.
      if (mounted) _snack(context.l10n.leftoverSaveFailed);
      return;
    }

    // The meal may have been deleted during the model round-trip: a
    // no-op UPDATE reported success and still burned the photo hash
    // (pressure-test find). Nothing else is touched unless the deduction
    // itself landed. Under the flow's own reservation the photo's
    // 'skipped' row lands in the same write; a deduction that does not
    // land gives the row back (_giveBack).
    final stamp = claim.stamp;
    _Written written = (kind: _Deduction.gone, changeKcal: 0);
    try {
      written = await _writeDeduction(meal.id, reply,
          hash: hash, appliedAt: appliedAt, ownerStamp: stamp);
    } finally {
      if (stamp != null && written.kind != _Deduction.written) {
        await _giveBack(hash, stamp, wasFailed: claim.wasFailed);
      }
    }
    if (written.kind != _Deduction.written) {
      if (!mounted) return;
      _snack(written.kind == _Deduction.changed
          ? context.l10n.leftoverConflict
          : context.l10n.leftoverFailed);
      return;
    }
    final dup = claim.duplicateId;
    if (dup != null) {
      // Removes the double-count AND tombstones the photo's ledger row so
      // the backfill scan can never resurrect it (deleteMeal contract).
      await services.dao.deleteMeal(dup);
    }
    // Back during the write (the screen holds no pop): popped, it is left
    // as a disposed one is. Its pop would take the route below, Today
    // (h1213 r3life-1). That Back reloaded Today before the write landed:
    // it is told again, and nothing is shown over it.
    if (!mounted || _popped) {
      if (changedAfterClose != null) await changedAfterClose();
      return;
    }
    widget.onDeducted?.call(meal.id);
    // What the write did, re-based on the meal Save read: a later photo
    // of a meal already cut can put calories back or change nothing, and
    // was still called deducted (h1212 r2reports-1 review).
    _snack(written.changeKcal > 0
        ? context.l10n.leftoverApplied
        : context.l10n.leftoverUpdated);
    closeOwnRoute(context);
  }

  /// What the photo's ledger row lets the deduction do ([_Claim]), read
  /// now. A row that is saved, skipped or deleted is a verdict no
  /// automatic run takes back, read as it is. A row the ledger never had,
  /// one a run left 'failed' (an unsure automatic leftover verdict, whose
  /// repair this flow is) and a 'processing' one may still change under
  /// the flow; with [reserve] the flow takes such a photo for its own
  /// write, as the pipeline does for its own. Marking an existing row
  /// 'skipped' outright rewrote the SELECTED meal's own saved row
  /// (severing meal_id) when the user re-picked its before-photo, and
  /// turned the row of a meal the scan logged during the dialog into a
  /// 'skipped' one with no meal (h1212 race-1).
  ///
  /// A 'processing' row is taken from the run that holds it: the scan, a
  /// background run, or one iOS ended mid-analysis, whose row would hold
  /// the photo for 20 to 30 min. Only a row still 'processing' is let go,
  /// then reserved for the flow. The run's own writes then fail its
  /// ownership stamp, and an automatic run drops its answer without a
  /// word (PhotoPipeline._afterLost), so no meal is logged beside the
  /// deduction. Left alone, the row was settled later by that run's
  /// answer: a meal of its own counted beside the deduction (h1212
  /// race-1). A deliberate run (the photo picked in the add flow, or
  /// shared, at the same time) settles the answer it holds once more, as
  /// it did before: a meal of its own, which picking the photo here
  /// again removes.
  Future<_Claim> _claimOf(String hash, int mealId,
      {required bool reserve}) async {
    if (hash.isEmpty) return const _Claim();
    final dao = widget.services.dao;
    final row = await dao.photoStatus(hash);
    final status = row?.status;
    final unsettled = status == null ||
        status == IngestionStatus.failed ||
        status == IngestionStatus.processing;
    if (!unsettled || !reserve) return _verdict(hash, row, mealId);
    for (var round = 0; round < 2; round++) {
      final held = await dao.reservePhotoHash(hash,
          source: MealSource.appPhoto, reclaimDeliberate: true);
      switch (held.kind) {
        case PhotoReservation.reserved:
          return _Claim(
              stamp: held.stamp,
              wasFailed: status == IngestionStatus.failed);
        case PhotoReservation.claimed:
          // The photo became a meal between the read and the reservation.
          return _verdict(hash, await dao.photoStatus(hash), mealId);
        case PhotoReservation.inFlight:
          // Another run's 'processing' row: let go (only while it is
          // still 'processing'), then reserved on the next round.
          await dao.releasePhotoHash(hash);
      }
    }
    return const _Claim(retaken: true);
  }

  /// The photo's [row] read as a verdict ([_Claim.of]). A photo the scan
  /// recorded as a near-copy of another (core/near_copy.dart: 'skipped',
  /// with no meal of its own) stands for the photo it copies, as Photo
  /// Coverage and Edit meal count it: the second shot of leftovers the
  /// scan logged from the first is that meal's photo too. Picking it left
  /// that meal counted beside the deduction (h1212 r2leftovers-2). Its own
  /// row is still never written. A link that cannot be read is no link.
  Future<_Claim> _verdict(String hash,
      ({IngestionStatus status, int? mealId})? row, int mealId) async {
    final dao = widget.services.dao;
    if (row?.status == IngestionStatus.skipped && dao is NearCopyStore) {
      try {
        final original =
            await (dao as NearCopyStore).nearCopyOriginalOf(hash);
        if (original != null) {
          final copied = _Claim.of(await dao.photoStatus(original), mealId);
          if (copied.duplicateId != null) return copied;
        }
      } catch (e) {
        debugPrint('Leftovers: near-copy link not read (${e.runtimeType})');
      }
    }
    return _Claim.of(row, mealId);
  }

  /// A meal's calories for the duplicate line. A generous window: a
  /// duplicate can be dated BEFORE the selected meal (clock/EXIF skew,
  /// near-midnight capture, an import), and a narrow lookup showed '0
  /// kcal' while deleting a real meal (pressure-test find).
  Future<num> _kcalOf(int mealId) async {
    final now = DateTime.now();
    final rows = await widget.services.dao
        .mealsBetween(isoDate(addCalendarDays(now, -30)), isoDate(now));
    for (final m in rows) {
      if (m.id == mealId) return safeCal(m);
    }
    return 0;
  }

  /// The flow's reservation, given back when its deduction did not land:
  /// a row a run left 'failed' is 'failed' again (Photo Coverage still
  /// offers it), any other is released (one taken from a run that was
  /// analyzing the photo too: the next scan offers it again). Never
  /// throws: the deduction's own verdict is what the user is told, and a
  /// reservation lost meanwhile is another run's row now.
  Future<void> _giveBack(String hash, String stamp,
      {required bool wasFailed}) async {
    final dao = widget.services.dao;
    try {
      if (wasFailed) {
        await dao.markPhotoHash(hash, IngestionStatus.failed,
            ownerStamp: stamp);
      } else {
        await dao.releasePhotoHash(hash, ownerStamp: stamp);
      }
    } catch (e) {
      debugPrint('Leftovers: reservation not given back (${e.runtimeType})');
    }
  }

  /// The "Deduct leftovers?" dialog: true only for Save. Its line says
  /// the change to the meal as the chosen row showed it: a meal already
  /// cut is re-based on its original, so a second photo can put calories
  /// back (more eaten since) or change nothing. "Deducting 150 kcal" was
  /// said under a ~665 kcal row for a meal that went up to 815 (h1212
  /// r2reports-1). Its title asks "Update leftovers?" then.
  Future<bool> _askToDeduct(Meal meal, LeftoverResult result,
      int? duplicateId, num duplicateKcal) async {
    final shownKcal = safeNumber(meal.analysis['total_calories']).round();
    final newKcal = safeNumber(result.adjusted['total_calories']).round();
    final change = result.changeKcal;
    final pct = (result.eatenFraction * 100).round();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => appAlertDialog(
        title: Text(change > 0
            ? ctx.l10n.leftoverResultTitle
            : ctx.l10n.leftoverUpdateTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                mealDescription(meal.analysis,
                    fallback: ctx.l10n.nlUnnamedMeal),
                style: Theme.of(ctx).textTheme.titleSmall),
            const SizedBox(height: 8),
            unitText(
                ctx.l10n,
                change > 0
                    ? ctx.l10n.leftoverResultLine('$pct',
                        formatKcal(change), formatKcal(newKcal))
                    : change < 0
                        ? ctx.l10n.leftoverResultLineRise('$pct',
                            formatKcal(shownKcal), formatKcal(newKcal))
                        : ctx.l10n.leftoverResultLineSame(
                            '$pct', formatKcal(newKcal)),
                key: const Key('leftoverResultLine')),
            if (result.note != null && result.note!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(result.note!,
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
            ],
            if (duplicateId != null) ...[
              const SizedBox(height: 8),
              // A meal is deleted with this Save: the danger colour, as
              // the chat's delete warning. The indigo (tertiary) it had is
              // 4.05:1 on the dark dialog, under the 4.5:1 text needs.
              unitText(
                  ctx.l10n,
                  ctx.l10n
                      .leftoverDupRemoved(formatKcal(duplicateKcal)),
                  key: const Key('leftoverDupLine'),
                  style: TextStyle(color: ctx.colors.danger)),
            ],
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.l10n.cancel)),
          FilledButton(
              key: const Key('leftoverConfirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.l10n.save)),
        ],
      ),
    );
    return ok == true;
  }

  /// One photo from the system picker, or null (cancelled, unreadable or
  /// unavailable, each said or shown here).
  Future<IntakePhoto?> _systemPick() async {
    final system = widget.systemPicker;
    if (system == null) return null;
    final pick = await system.pick(max: 1);
    if (!mounted) return null;
    switch (pick.status) {
      case SystemPickStatus.unavailable:
        // No library request here: on the Play build it could only fail.
        // Over the grid the step's note is not on screen: a snackbar says it.
        setState(() => _pickerUnavailable = true);
        if (_pickerRow) _snack(context.l10n.addPickerUnavailable);
        return null;
      case SystemPickStatus.cancelled:
      case SystemPickStatus.busy:
        return null;
      case SystemPickStatus.ok:
        break;
    }
    if (pick.photos.isEmpty) {
      if (pick.tooBig + pick.failed > 0) {
        _snack(context.l10n.addPhotoUnreadable);
      }
      return null;
    }
    return pick.photos.first;
  }

  /// "Choose from all photos…".
  Widget _pickerButton(AppLocalizations l) => FilledButton.tonalIcon(
        key: const Key('leftoverChooseAllPhotos'),
        onPressed: () => _pickPhoto(null),
        icon: const Icon(Icons.photo_library_outlined),
        label: Text(l.addChooseAllPhotos),
      );

  /// The photo step without the grid: what the picker is for and its
  /// button, or why it cannot open.
  Widget _pickerStep(AppLocalizations l) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: _pickerUnavailable
                ? [
                    Text(l.addPickerUnavailable,
                        key: const Key('leftoverPickerUnavailable'),
                        textAlign: TextAlign.center),
                  ]
                : [
                    Text(l.addPickerNote,
                        key: const Key('leftoverPickerNote'),
                        textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    _pickerButton(l),
                  ],
          ),
        ),
      );

  /// The deduction, compare-and-set (design R6a): the model's fractions
  /// applied to the meal as stored NOW, written only while it still holds
  /// exactly that text. A meal that changes between the read and the write
  /// gets one more re-based try; [_Deduction.changed] after a second miss,
  /// [_Deduction.gone] for a meal deleted meanwhile (or one the reply no
  /// longer fits). With [ownerStamp] (the flow's reservation of the photo)
  /// the photo's 'skipped' row is written in the same transaction, as the
  /// pipeline settles an automatic leftover verdict. A write that landed
  /// comes with its change to the meal it re-read
  /// ([LeftoverResult.changeKcal]).
  Future<_Written> _writeDeduction(int mealId, Map<String, dynamic> reply,
      {required String hash,
      required String appliedAt,
      String? ownerStamp}) async {
    final dao = widget.services.dao;
    for (var attempt = 0; attempt < 2; attempt++) {
      final snap = await dao.mealSnapshot(mealId);
      if (snap == null) return (kind: _Deduction.gone, changeKcal: 0);
      final rebased = applyLeftover(snap.meal.analysis, reply,
          leftoverPhotoMd5: hash, appliedAtIso: appliedAt);
      if (rebased == null) return (kind: _Deduction.gone, changeKcal: 0);
      // corrected=1, as every deduction (spec §2.4).
      final landed = ownerStamp == null
          ? await dao.updateMealAnalysisIfUnchanged(mealId,
              expectedRaw: snap.rawAnalysis, analysis: rebased.adjusted)
          : await dao.applyLeftoverVerdict(hash, mealId, rebased.adjusted,
              ownerStamp: ownerStamp, expectedRaw: snap.rawAnalysis);
      if (landed) {
        return (kind: _Deduction.written, changeKcal: rebased.changeKcal);
      }
    }
    return (kind: _Deduction.changed, changeKcal: 0);
  }

  void _snack(String text) {
    // Popped (Back during an await): nothing is said over the screen the
    // user went back to, whatever finished after (#179's rule).
    if (!mounted || _popped) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: unitText(context.l10n, text)));
  }

  num safeCal(Meal m) => safeNumber(m.analysis['total_calories']);

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: PageTitle(l.leftoverTitle)),
      body: Stack(children: [
        // The scrim stops a finger, not a screen reader: while a photo is
        // analyzed the step is out of its reach too ('Change' under the
        // spinner let go of the meal mid-estimate; review 171).
        ExcludeSemantics(excluding: _analyzing, child: _step(theme, l)),
        if (_analyzing)
          // The shared overlay: its label is a live region, so the round
          // trip is not silent to a screen reader until the result.
          AnalyzingOverlay(label: l.analyzing),
      ]),
    );
  }

  Widget _step(ThemeData theme, AppLocalizations l) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadFailed) {
      return ListView(children: [
        InlineError(
          key: const Key('leftoverLoadError'),
          message: l.leftoverLoadFailed,
          onRetry: _retryLoad,
          retryKey: const Key('leftoverRetry'),
        ),
      ]);
    }
    return _selected == null ? _mealPicker(theme, l) : _photoPicker(theme, l);
  }

  Widget _mealPicker(ThemeData theme, dynamic l) {
    if (_candidates.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(l.leftoverNoMeals,
              key: const Key('leftoverNoMeals'),
              textAlign: TextAlign.center),
        ),
      );
    }
    // No horizontal padding: GroupedSection already insets 16 (ONE
    // gutter); an extra 16 a side here shrank every cell to 326 px.
    return ListView(
      padding: EdgeInsets.only(top: 8, bottom: scrollEndInset(context, 24)),
      children: [
        GroupedSection(
          header: l.leftoverPickMeal,
          separatorInset: 16, // no badges: label-aligned hairlines
          children: [
            for (final m in _candidates)
              _MealPickRow(
                key: Key('leftoverMeal-${m.id}'),
                title: mealDescription(m.analysis,
                    fallback: l.nlUnnamedMeal),
                detail: _pickDetail(m),
                onTap: () => _selectMeal(m),
              ),
          ],
        ),
      ],
    );
  }

  /// A picker row's second line: day + clock + calories. The calories —
  /// the number that tells two 午餐 apart — stay visible, but BELOW the
  /// description: one GroupedRow line held all three and left the
  /// description, the thing that names the meal, 20–90 px (0 px and an
  /// overflow at the largest English text size; loop finds 2026-10-07).
  /// The picker only ever holds today/yesterday.
  String _pickDetail(Meal m) {
    final l = context.l10n;
    final clock = context.clock(m.time);
    final day = m.date == isoDate(DateTime.now())
        ? l.timeToday(clock)
        : l.timeYesterday(clock);
    return '$day · ~${l.kcalAmount(formatKcal(safeCal(m)))}';
  }

  /// ¼, ⅓, ½ and ¾, and All to take a share back: the one in use is filled.
  Widget _shareButtons(double? inUse) {
    final l = context.l10n;
    final height = AppSpace.tapHeightOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.gutter),
      child: Row(
        children: [
          for (final (i, share) in [
            for (final share in kMealCheckShares)
              if (share < 1 || inUse != 1) share,
          ].indexed) ...[
            if (i > 0) const SizedBox(width: AppSpace.s8),
            Expanded(
              child: Semantics(
                container: true,
                button: true,
                selected: share == inUse ? true : null,
                label: mealShareSpoken(l, share),
                onTap: () => _ate(share),
                child: ExcludeSemantics(
                  child: _shareButton(
                      key: Key('leftoverAte-$share'),
                      selected: share == inUse,
                      height: height,
                      text: mealShareText(l, share),
                      onPressed: () => _ate(share)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _shareButton(
      {required Key key,
      required bool selected,
      required double height,
      required String text,
      required VoidCallback onPressed}) {
    final style = FilledButton.styleFrom(
      minimumSize: Size(0, height),
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.s4),
    );
    // Five of them beside each other at the largest text size.
    final label = FittedBox(
        fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, softWrap: false));
    return selected
        ? FilledButton(
            key: key, style: style, onPressed: onPressed, child: label)
        : FilledButton.tonal(
            key: key, style: style, onPressed: onPressed, child: label);
  }

  Widget _photoPicker(ThemeData theme, dynamic l) {
    final meal = _selected!;
    final large = isLargeText(context);
    final share = _shareOf(meal);
    final noAi = !aiSetUp(widget.services.settings);
    final quiet = theme.textTheme.titleSmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final changeMeal = TextButton(
      key: const Key('leftoverChangeMeal'),
      onPressed: _clearSelection,
      child: Text(l.leftoverChangeMeal),
    );
    final header = <Widget>[
      Padding(
        // GroupedSection insets itself (see _mealPicker).
        padding: const EdgeInsets.only(top: 8),
        child: GroupedSection(
          children: [
            GroupedRow(
              key: const Key('leftoverChosenMeal'),
              title: mealDescription(meal.analysis,
                  fallback: l.nlUnnamedMeal),
              // The photos below have the height this row leaves them.
              titleMaxLines: 2,
              value: '~${l.kcalAmount(formatKcal(safeCal(meal)))}',
              // At accessibility sizes the button squeezed the meal's
              // own row; it goes under the section there instead.
              trailing: large ? null : changeMeal,
              showChevron: false,
            ),
          ],
        ),
      ),
      if (large)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: changeMeal),
        ),
      if (share.canShare) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 16, 32, 8),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Semantics(
              header: true,
              headingLevel: sectionHeadingLevel,
              child: Text(l.leftoverShareHeader, style: quiet),
            ),
          ),
        ),
        _shareButtons(share.share),
      ],
      Padding(
        padding: EdgeInsets.fromLTRB(32, share.canShare ? 20 : 12, 32, 4),
        child: noAi
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l.leftoverPhotoNeedsAi,
                      key: const Key('leftoverNoAi'), style: quiet),
                  const SizedBox(height: AppSpace.s12),
                  FilledButton.tonal(
                    key: const Key('leftoverSetUpAi'),
                    onPressed: _setUpAi,
                    child: Text(l.setUpAi),
                  ),
                ],
              )
            : share.canShare
            ? Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(l.leftoverOrPhoto, style: quiet))
            : Text(l.leftoverPickPhoto, style: quiet),
      ),
      if (_limited)
        LimitedPhotosNote(
            key: const Key('leftoverPhotosLimited'),
            padding: const EdgeInsets.symmetric(horizontal: 32),
            onChosen: () => setState(() {
                  _assets = _loadAssets();
                }),
            openSystemSettings: widget.services.openSystemSettings),
    ];
    final photos = FutureBuilder<List<RecentAsset>>(
          future: _assets,
          builder: (context, snap) {
            // A denial is NOT an empty camera roll: 'No recent photos
            // found.' here was the same permanent dead end AddPhotoScreen
            // already fixed (once the OS stops re-prompting, the request
            // above is a silent no-op) — say what is wrong and offer the
            // only way back (loop find 2026-10-07).
            if (_permissionDenied) {
              return PhotosDeniedNote(
                  textKey: const Key('leftoverPhotoPermissionDenied'),
                  settingsKey: const Key('leftoverOpenSystemSettings'),
                  openSystemSettings: widget.services.openSystemSettings);
            }
            if (snap.hasError) {
              return Center(
                child: SingleChildScrollView(
                  child: InlineError(
                    key: const Key('leftoverPhotosError'),
                    message: l.addPhotosLoadFailed,
                    onRetry: () => setState(() {
                      _assets = _loadAssets()..ignore();
                    }),
                    retryKey: const Key('leftoverPhotosRetry'),
                  ),
                ),
              );
            }
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final assets = snap.data!;
            if (_pickerOnly || (_pickerRow && assets.isEmpty)) {
              return _pickerStep(l);
            }
            if (assets.isEmpty) {
              // With none chosen the note above says it, not this.
              return _limited
                  ? const SizedBox.shrink()
                  : Center(child: Text(l.addNoPhotos));
            }
            final grid = GridView.builder(
              padding: EdgeInsets.fromLTRB(
                  16, 16, 16, scrollEndInset(context, 16)),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3, crossAxisSpacing: 6, mainAxisSpacing: 6),
              itemCount: assets.length,
              itemBuilder: (context, i) {
                final asset = assets[i];
                return InkWell(
                  key: Key('leftoverPhoto-${asset.id}'),
                  onTap: () => _pickPhoto(asset),
                  // Same screen-reader label as the add grid: position +
                  // shot time, inside the InkWell so its tap stays on the
                  // node.
                  child: Semantics(
                    image: true,
                    label: context.l10n.photoCellLabel(i + 1, assets.length,
                        context.photoTakenAt(asset.createdAt)),
                    child: ExcludeSemantics(
                      child: FutureBuilder<Uint8List?>(
                        future: _thumbFor(asset.id),
                        builder: (context, thumb) => thumb.data == null
                            ? Container(
                                color:
                                    theme.colorScheme.surfaceContainerHighest)
                            : Image.memory(thumb.data!,
                                fit: BoxFit.cover,
                                // A corrupt thumbnail must stay a tappable
                                // tile, never an error spray.
                                errorBuilder: (_, _, _) => Container(
                                    color: theme
                                        .colorScheme.surfaceContainerHighest,
                                    child: const Icon(Icons.image_outlined))),
                      ),
                    ),
                  ),
                );
              },
            );
            if (!_pickerRow) return grid;
            return Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _pickerButton(l)),
              ),
              Expanded(child: grid),
            ]);
          },
        );
    if (noAi) {
      return ListView(
          padding: EdgeInsets.only(bottom: scrollEndInset(context, 16)),
          children: header);
    }
    // At accessibility text sizes the chosen meal and the heading can take
    // the whole height, which left the grid none and no photo to pick
    // (review 1.7.0). There the step scrolls, and the grid keeps a full
    // screen of its own below them.
    return LayoutBuilder(
      builder: (context, box) => large
          ? SingleChildScrollView(
              key: const Key('leftoverPhotoStepScroll'),
              child: Column(children: [
                ...header,
                SizedBox(height: box.maxHeight, child: photos),
              ]),
            )
          : Column(children: [...header, Expanded(child: photos)]),
    );
  }
}

/// How [_LeftoverScreenState._writeDeduction] ended.
enum _Deduction { written, gone, changed }

/// [_LeftoverScreenState._writeDeduction]'s end, and for a write that
/// landed its change to the meal (0 otherwise).
typedef _Written = ({_Deduction kind, int changeKcal});

/// What the leftover photo's ledger row lets the deduction do
/// ([_LeftoverScreenState._claimOf]).
class _Claim {
  const _Claim(
      {this.duplicateId,
      this.stamp,
      this.wasFailed = false,
      this.retaken = false});

  /// A row that is a verdict: [duplicateId] when the photo became a meal
  /// of its own (not the selected one), which goes with the deduction;
  /// otherwise the row is left as it is.
  factory _Claim.of(
          ({IngestionStatus status, int? mealId})? row, int selectedId) =>
      row?.status == IngestionStatus.saved &&
              row?.mealId != null &&
              row?.mealId != selectedId
          ? _Claim(duplicateId: row!.mealId)
          : const _Claim();

  /// The meal logged from the photo, removed with the deduction.
  final int? duplicateId;

  /// The flow's own reservation of the photo: its 'skipped' row is
  /// written with the deduction, or the row is given back.
  final String? stamp;

  /// The row the reservation took was 'failed'.
  final bool wasFailed;

  /// Another run reserved the photo again each time the flow let it go:
  /// nothing is deducted.
  final bool retaken;
}

/// One meal-picker row: the description on its own line(s) at the FULL
/// cell width, day · clock · calories on a quiet line below. Same cell
/// geometry and selection haptic as a GroupedRow; no chevron — a picker
/// row is self-evidently the thing to tap. Grows with the text size
/// instead of overflowing.
class _MealPickRow extends StatelessWidget {
  const _MealPickRow({
    super.key,
    required this.title,
    required this.detail,
    required this.onTap,
  });

  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // At large text two lines do not hold the calories, by which two meals
    // of one name are told apart: every line is shown then.
    final lines = isLargeText(context) ? null : 2;
    final cut = lines == null ? null : TextOverflow.ellipsis;
    // A bare InkWell only adds a tap action: VoiceOver read the row as
    // text, never 'button' (the A11 class GroupedRow and GroupedCard
    // fixed), and with one meal it took the section header into the
    // row's node. Its own node, read as a button.
    return Semantics(
      button: true,
      container: true,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: ConstrainedBox(
          constraints:
              BoxConstraints(minHeight: AppSpace.tapHeightOf(context)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyLarge,
                  maxLines: lines,
                  overflow: cut,
                ),
                const SizedBox(height: 2),
                unitText(
                  context.l10n,
                  detail,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  maxLines: lines,
                  overflow: cut,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
